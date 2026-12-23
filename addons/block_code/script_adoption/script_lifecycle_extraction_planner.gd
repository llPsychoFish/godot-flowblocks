extends RefCounted
class_name ScriptLifecycleExtractionPlanner

## Phase 4E-A-4.1 read-only lifecycle extraction planner.
##
## The planner inspects an already-adopted ownership chain established by the
## Phase 4E-A-3 writer:
##   O = original developer script (never modified)
##   B = adopted base copy (extends the original parent chain)
##   G = generated FlowBlocks script (extends B, attached to the target node)
##
## It produces a complete extraction plan without writing files, changing
## serialization, mutating block trees, or attaching/detaching scripts.
##
## Semantic rule:
##   - Selected lifecycle wrappers in G must not introduce automatic parent
##     calls. After extraction B no longer defines the selected lifecycle, so
##     any automatic super call would either fail to parse or double-dispatch.
##   - Explicit parent calls in the selected body are preserved through bridge
##     methods inserted into B. Extracted bodies call those bridges instead of
##     calling super directly from G.

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Store = preload("res://addons/block_code/script_adoption/adopted_base_store.gd")
const Preflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")
const AdoptionProvenance = preload("res://addons/block_code/script_adoption/adoption_provenance.gd")
const LifecycleBridgeRecord = preload("res://addons/block_code/script_adoption/lifecycle_bridge_record.gd")
const BridgeGenerator = preload("res://addons/block_code/script_adoption/script_lifecycle_bridge_generator.gd")
const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")
const Parser = preload("res://addons/block_code/script_sync/gdscript_statement_parser.gd")
const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const SourceCoverage = preload("res://addons/block_code/script_sync/source_coverage.gd")
const Matcher = preload("res://addons/block_code/script_sync/gdscript_block_matcher.gd")
const Converter = preload("res://addons/block_code/script_sync/gdscript_to_block_converter.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")

const CLASS_EXTRACTABLE := "extractable"
const CLASS_BLOCKED := "blocked"

const ERROR_MISSING_TARGET := "missing_target"
const ERROR_MISSING_BLOCK_SCRIPT := "missing_block_script"
const ERROR_NOT_ADOPTED := "not_adopted"
const ERROR_OWNERSHIP_NOT_READY := "ownership_not_ready"
const ERROR_SELECTION_MISMATCH := "selection_mismatch"
const ERROR_ORIGINAL_READ_FAILED := "original_read_failed"
const ERROR_ORIGINAL_CHANGED := "original_changed"
const ERROR_ADOPTED_BASE_READ_FAILED := "adopted_base_read_failed"
const ERROR_ADOPTED_BASE_CHANGED := "adopted_base_changed"
const ERROR_ADOPTED_BASE_INVALID := "adopted_base_invalid"
const ERROR_ADOPTED_BASE_LIVE_SOURCE_MISMATCH := "adopted_base_live_source_mismatch"
const ERROR_GENERATED_READ_FAILED := "generated_read_failed"
const ERROR_GENERATED_HEADER_INVALID := "generated_header_invalid"
const ERROR_GENERATED_LIVE_SOURCE_MISMATCH := "generated_live_source_mismatch"
const ERROR_GENERATED_MISMATCH := "generated_mismatch"
const ERROR_OWNERSHIP_CHAIN_MISMATCH := "ownership_chain_mismatch"
const ERROR_SCENE_PROVENANCE_MISMATCH := "scene_provenance_mismatch"
const ERROR_NODE_PROVENANCE_MISMATCH := "node_provenance_mismatch"
const ERROR_MISSING_SCENE_PROVENANCE := "missing_scene_provenance"
const ERROR_MISSING_NODE_PROVENANCE := "missing_node_provenance"
const ERROR_SOURCE_COVERAGE_INCOMPLETE := "source_coverage_incomplete"
const ERROR_BRIDGE_OWNERSHIP_INVALID := "bridge_ownership_invalid"

const LIFECYCLE_SPECS := {
	"_ready": {
		"parameter_count": 0,
		"parameter_names": [],
		"wrapper_header": "func _ready() -> void:",
		"hook_name": "_flowblocks_on_ready",
		"hook_header": "func _flowblocks_on_ready() -> void:",
		"hook_call": "_flowblocks_on_ready()",
		"block_tree_name": "ready",
	},
	"_process": {
		"parameter_count": 1,
		"parameter_names": ["delta"],
		"wrapper_header": "func _process(delta) -> void:",
		"hook_name": "_flowblocks_on_process",
		"hook_header": "func _flowblocks_on_process(delta) -> void:",
		"hook_call": "_flowblocks_on_process(delta)",
		"block_tree_name": "process",
	},
	"_physics_process": {
		"parameter_count": 1,
		"parameter_names": ["delta"],
		"wrapper_header": "func _physics_process(delta) -> void:",
		"hook_name": "_flowblocks_on_physics_process",
		"hook_header": "func _flowblocks_on_physics_process(delta) -> void:",
		"hook_call": "_flowblocks_on_physics_process(delta)",
		"block_tree_name": "physics_process",
	},
}


## Builds a read-only lifecycle extraction plan for an already-adopted target.
##
## Arguments:
##   block_code_node - BlockCode node whose parent is the adopted target node.
##   selection_report - Optional confirmed A-2 selection report. When provided
##                      it must match provenance path, hash, and selection.
##   scene_path - Optional scene path. When non-empty, it must match the scene
##                path recorded in adoption provenance. When empty, the scene
##                path comparison is skipped, but provenance must still record
##                a scene path. The recorded node path is always compared with
##                the target node's current path; provenance is never rewritten.
##   options - Reserved for future read-only planner options.
static func plan(
	block_code_node,
	selection_report = null,
	scene_path: String = "",
	options: Dictionary = {},
) -> Dictionary:
	var result := _base_result()
	BlocksCatalog.setup()
	result["scene_path"] = scene_path
	result["options"] = options.duplicate(true)
	if block_code_node == null:
		return _fail_result(result, ERROR_MISSING_TARGET, "BlockCode node is missing.")
	var block_script = block_code_node.get("block_script")
	if block_script == null:
		return _fail_result(result, ERROR_MISSING_BLOCK_SCRIPT, "BlockScriptSerialization is missing.")
	result["block_script"] = block_script
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _fail_result(result, ERROR_MISSING_TARGET, "BlockCode node has no target parent node.")
	result["target"] = target

	var provenance = block_script.get("adoption_provenance")
	result["provenance"] = provenance
	if provenance == null:
		return _fail_result(
			result,
			ERROR_NOT_ADOPTED,
			"This BlockCode target has no adoption provenance. Run Phase 4E-A-3 ownership adoption first."
		)
	if provenance.has_method("is_empty") and bool(provenance.is_empty()):
		return _fail_result(
			result,
			ERROR_NOT_ADOPTED,
			"This BlockCode target has no adoption provenance. Run Phase 4E-A-3 ownership adoption first."
		)
	var ownership_state := str(provenance.get("state"))
	result["ownership_state"] = ownership_state
	if (
		not provenance.has_method("has_ownership_ready")
		or not bool(provenance.has_ownership_ready())
	):
		return _fail_result(
			result,
			ERROR_OWNERSHIP_NOT_READY,
			"Adoption provenance is not in the ownership_ready state (state: '%s')." % ownership_state
		)
	if int(provenance.get("schema_version")) != AdoptionProvenance.SCHEMA_VERSION:
		return _fail_result(
			result,
			ERROR_OWNERSHIP_NOT_READY,
			"Unsupported adoption provenance schema version: %d." % int(provenance.get("schema_version"))
		)

	var provenance_scene_path := _normalize_scene_path(provenance.get("scene_path"))
	var provenance_node_path := _normalize_node_path(provenance.get("node_path"))
	result["provenance_scene_path"] = provenance_scene_path
	result["provenance_node_path"] = provenance_node_path
	if provenance_scene_path.is_empty():
		return _fail_result(
			result,
			ERROR_MISSING_SCENE_PROVENANCE,
			"Adoption provenance has no recorded scene path."
		)
	if provenance_node_path.is_empty():
		return _fail_result(
			result,
			ERROR_MISSING_NODE_PROVENANCE,
			"Adoption provenance has no recorded node path."
		)
	var supplied_scene_path := _normalize_scene_path(scene_path)
	if not supplied_scene_path.is_empty() and supplied_scene_path != provenance_scene_path:
		return _fail_result(
			result,
			ERROR_SCENE_PROVENANCE_MISMATCH,
			"The supplied scene path '%s' does not match the scene path recorded in adoption provenance ('%s')." % [
				supplied_scene_path, provenance_scene_path
			]
		)
	var current_node_path := _current_node_path(target)
	result["current_node_path"] = current_node_path
	if current_node_path != provenance_node_path:
		return _fail_result(
			result,
			ERROR_NODE_PROVENANCE_MISMATCH,
			"The target node path '%s' does not match the node path recorded in adoption provenance ('%s')." % [
				current_node_path, provenance_node_path
			]
		)

	var original_path := str(provenance.get("original_script_path")).strip_edges().simplify_path()
	var original_sha256 := str(provenance.get("original_script_sha256")).strip_edges()
	var base_path := str(provenance.get("adopted_base_path")).strip_edges().simplify_path()
	var base_sha256 := str(provenance.get("adopted_base_sha256")).strip_edges()
	var source_id := str(provenance.get("generated_source_id")).strip_edges()
	result["original_script_path"] = original_path
	result["original_sha256"] = original_sha256
	result["adopted_base_path"] = base_path
	result["adopted_base_sha256"] = base_sha256
	result["source_id"] = source_id
	if original_path.is_empty() or original_sha256.is_empty() or base_path.is_empty() or base_sha256.is_empty() or source_id.is_empty():
		return _fail_result(
			result,
			ERROR_OWNERSHIP_NOT_READY,
			"Adoption provenance is incomplete. Re-run Phase 4E-A-3 ownership adoption."
		)

	var generated_path := str(block_script.get("generated_script_path")).strip_edges().simplify_path()
	var metadata_base_path := str(block_script.get("generated_base_script_path")).strip_edges().simplify_path()
	result["generated_path"] = generated_path
	if generated_path.is_empty() or metadata_base_path.is_empty():
		return _fail_result(
			result,
			ERROR_GENERATED_MISMATCH,
			"Generated ownership script metadata is missing."
		)
	if metadata_base_path != base_path:
		return _fail_result(
			result,
			ERROR_GENERATED_MISMATCH,
			"Generated metadata base path does not match adoption provenance."
		)

	var provenance_selected := _normalize_selected_names(provenance.get("selected_functions"))
	if provenance_selected.is_empty():
		return _fail_result(
			result,
			ERROR_SELECTION_MISMATCH,
			"Adoption provenance has no selected lifecycle functions."
		)
	result["selected_functions"] = provenance_selected

	if selection_report != null:
		var report := _normalize_selection_report(selection_report)
		result["selection_report"] = report
		var report_check := _validate_selection_report(
			report,
			provenance,
			original_path,
			original_sha256,
			provenance_selected
		)
		if not bool(report_check.get("ok", false)):
			return _fail_result(
				result,
				ERROR_SELECTION_MISMATCH,
				str(report_check.get("error", "The selection report does not match adoption provenance."))
			)

	var original_read := Store.read_bytes(original_path)
	if not bool(original_read.get("ok", false)):
		return _fail_result(
			result,
			ERROR_ORIGINAL_READ_FAILED,
			str(original_read.get("error", "The original script could not be read."))
		)
	if str(original_read.get("sha256", "")) != original_sha256:
		return _fail_result(
			result,
			ERROR_ORIGINAL_CHANGED,
			"The original script bytes changed after adoption."
		)

	var base_read := Store.read_bytes(base_path)
	if not bool(base_read.get("ok", false)):
		return _fail_result(
			result,
			ERROR_ADOPTED_BASE_READ_FAILED,
			str(base_read.get("error", "The adopted base script could not be read."))
		)
	var actual_base_sha256 := str(base_read.get("sha256", ""))
	result["adopted_base_sha256"] = actual_base_sha256
	if actual_base_sha256 != base_sha256:
		return _fail_result(
			result,
			ERROR_ADOPTED_BASE_CHANGED,
			"The adopted base script bytes changed after ownership adoption."
		)
	var base_encoding := Store.validate_utf8_bytes(base_read.get("bytes", PackedByteArray()))
	if not bool(base_encoding.get("ok", false)):
		return _fail_result(
			result,
			ERROR_ADOPTED_BASE_INVALID,
			str(base_encoding.get("error", "The adopted base script is not valid UTF-8."))
		)
	var base_source := str(base_encoding.get("text", ""))
	var base_has_bom := bool(base_encoding.get("has_bom", false))
	result["base_has_bom"] = base_has_bom

	var generated_read := Store.read_bytes(generated_path)
	if not bool(generated_read.get("ok", false)):
		return _fail_result(
			result,
			ERROR_GENERATED_READ_FAILED,
			str(generated_read.get("error", "The generated ownership script could not be read."))
		)
	var generated_encoding := Store.validate_utf8_bytes(generated_read.get("bytes", PackedByteArray()))
	if not bool(generated_encoding.get("ok", false)):
		return _fail_result(
			result,
			ERROR_GENERATED_MISMATCH,
			str(generated_encoding.get("error", "The generated ownership script is not valid UTF-8."))
		)
	var generated_source := str(generated_encoding.get("text", ""))
	result["generated_sha256"] = str(generated_read.get("sha256", ""))
	var generated_header := Identity.parse_header(generated_source)
	if (
		not bool(generated_header.get("is_generated", false))
		or not bool(generated_header.get("valid", false))
		or not bool(generated_header.get("supported", false))
		or str(generated_header.get("source_id", "")) != source_id
	):
		return _fail_result(
			result,
			ERROR_GENERATED_HEADER_INVALID,
			"The generated ownership script header is invalid or does not match adoption provenance."
		)
	if (
		not bool(generated_header.get("body_hash_matches", false))
		or not bool(generated_header.get("header_hash_matches", false))
	):
		return _fail_result(
			result,
			ERROR_GENERATED_MISMATCH,
			"The generated ownership script body or header hash does not match its header metadata."
		)
	var metadata_generated_source := str(block_script.get("generated_script"))
	if not metadata_generated_source.is_empty() and metadata_generated_source != generated_source:
		return _fail_result(
			result,
			ERROR_GENERATED_MISMATCH,
			"BlockScriptSerialization generated_script does not match the generated ownership file."
		)
	var metadata_body_hash := str(block_script.get("generated_script_body_hash"))
	if not metadata_body_hash.is_empty() and metadata_body_hash != str(generated_header.get("stored_body_hash", "")):
		return _fail_result(
			result,
			ERROR_GENERATED_MISMATCH,
			"BlockScriptSerialization generated body hash does not match the generated ownership script."
		)
	var generated_parse := Validator.validate_source(generated_source)
	if not bool(generated_parse.get("ok", false)):
		return _fail_result(
			result,
			ERROR_GENERATED_MISMATCH,
			"The generated ownership script failed GDScript parse validation: %s"
			% str(generated_parse.get("error_text", "parse error"))
		)

	var chain_check := _validate_ownership_chain(
		target,
		generated_path,
		base_path,
		source_id,
		generated_source,
		base_source
	)
	if not bool(chain_check.get("ok", false)):
		return _fail_result(
			result,
			str(chain_check.get("error_code", ERROR_OWNERSHIP_CHAIN_MISMATCH)),
			str(chain_check.get("error", "The target node is not attached to the recorded ownership chain."))
		)
	var base_script_obj = chain_check.get("base_script", null)

	var parser = Parser.new()
	parser.parse(base_source)
	var parser_errors: Array = parser.errors.duplicate(true)
	if not parser_errors.is_empty():
		return _fail_result(
			result,
			ERROR_ADOPTED_BASE_INVALID,
			"The adopted base script has parse/analysis errors: %s"
			% str(parser_errors[0].get("message", "parse error"))
		)
	var split_result: Dictionary = Splitter.split(base_source, {})
	var coverage: Dictionary = SourceCoverage.analyze(base_source, split_result)
	result["source_analysis"] = {
		"parse_ok": parser_errors.is_empty(),
		"coverage_complete": bool(coverage.get("complete", false)),
		"token_count": int(coverage.get("token_count", 0)),
		"covered_token_count": int(coverage.get("covered_token_count", 0)),
		"coverage_errors": coverage.get("errors", []).duplicate(true),
	}
	if not bool(coverage.get("complete", false)):
		return _fail_result(
			result,
			ERROR_SOURCE_COVERAGE_INCOMPLETE,
			"Whole-script source coverage is incomplete for the adopted base script."
		)

	var bridge_validation := BridgeGenerator.validate_owned_bridges(
		provenance, base_source, {"base_path": base_path}
	)
	if not bool(bridge_validation.get("ok", false)):
		for bridge_error in bridge_validation.get("errors", []):
			result["errors"].append(
				bridge_error.duplicate(true) if bridge_error is Dictionary else bridge_error
			)
		var bridge_error_message := "Existing managed bridge ownership is invalid."
		var validation_errors: Array = bridge_validation.get("errors", [])
		if not validation_errors.is_empty() and validation_errors[0] is Dictionary:
			bridge_error_message = str(validation_errors[0].get("message", bridge_error_message))
		return _fail_result(result, ERROR_BRIDGE_OWNERSHIP_INVALID, bridge_error_message)
	var existing_bridge_records: Array = bridge_validation.get("records", [])
	var existing_bridge_names: Array = bridge_validation.get("bridge_names", []).duplicate()
	result["existing_bridges"] = []
	for record in existing_bridge_records:
		if record is LifecycleBridgeRecord:
			result["existing_bridges"].append(record.to_dict())
	result["existing_bridge_names"] = existing_bridge_names.duplicate()

	var discovery := _discover_top_level_functions(base_source, parser)
	var conversion_context := _build_conversion_context(target, block_script)
	var parent_methods := _collect_parent_script_methods(base_script_obj)
	var identifiers := _collect_identifiers(base_source)
	for identifier in _collect_identifiers(generated_source):
		identifiers[identifier] = true
	for parent_method in parent_methods.keys():
		identifiers[str(parent_method)] = true
	for identifier in _collect_parent_identifiers(base_script_obj):
		identifiers[identifier] = true
	var bridge_reserved := {}
	for existing_bridge_name in existing_bridge_names:
		var existing_name := str(existing_bridge_name)
		if not existing_name.is_empty():
			identifiers[existing_name] = true
			bridge_reserved[existing_name] = true
	var bridge_counters := {}
	var bridge_registry := {}
	for existing_record in existing_bridge_records:
		if not (existing_record is LifecycleBridgeRecord):
			continue
		var existing_newline := BridgeGenerator.newline_style_for(existing_record.definition)
		var existing_key := BridgeGenerator.signature_key(
			existing_record.target_method,
			existing_record.bridge_kind,
			existing_record.argument_count,
			existing_newline
		)
		bridge_registry[existing_key] = {
			"name": existing_record.name,
			"target_method": existing_record.target_method,
			"bridge_kind": existing_record.bridge_kind,
			"argument_count": existing_record.argument_count,
			"definition": existing_record.definition,
			"definition_sha256": existing_record.definition_sha256,
			"newline_style": existing_newline,
			"record": existing_record.duplicate_record(),
			"new": false,
			"reused": true,
			"used": false,
		}

	var functions: Array = []
	for selected_name in provenance_selected:
		var entry := _plan_function(
			selected_name,
			base_source,
			parser,
			discovery,
			conversion_context,
			parent_methods,
			base_script_obj,
			block_script,
			identifiers,
			bridge_reserved,
			bridge_counters,
			bridge_registry,
			base_path,
			actual_base_sha256
		)
		functions.append(entry)

	result["functions"] = functions
	result["function_by_name"] = _index_function_entries(functions)

	var base_edit := _finalize_base_edit(
		base_source,
		base_path,
		actual_base_sha256,
		base_has_bom,
		functions
	)
	result["base_edit"] = base_edit

	var extractable_entries: Array = []
	for entry in functions:
		if str(entry.get("classification", "")) == CLASS_EXTRACTABLE:
			extractable_entries.append(entry)
	extractable_entries.sort_custom(func(a, b): return int(a["start_offset"]) < int(b["start_offset"]))
	var extractable_names: Array = []
	for entry in extractable_entries:
		extractable_names.append(str(entry["name"]))
	result["extractable_functions"] = extractable_names
	var blocked_names: Array = []
	for entry in functions:
		if str(entry.get("classification", "")) != CLASS_EXTRACTABLE:
			blocked_names.append(str(entry["name"]))
	result["blocked_functions"] = blocked_names
	result["function_counts"] = {
		"selected": functions.size(),
		"extractable": extractable_names.size(),
		"blocked": blocked_names.size(),
	}

	var global_bridges: Array = []
	for key in bridge_registry.keys():
		var registry_entry: Dictionary = bridge_registry[key]
		if bool(registry_entry.get("used", false)):
			global_bridges.append(_bridge_dict_from_registry_entry(registry_entry))
	global_bridges.sort_custom(func(a, b):
		if int(a.get("source_start_offset", 0)) != int(b.get("source_start_offset", 0)):
			return int(a.get("source_start_offset", 0)) < int(b.get("source_start_offset", 0))
		return str(a.get("name", "")) < str(b.get("name", ""))
	)
	result["bridges"] = global_bridges
	result["bridge_count"] = global_bridges.size()

	result["wrapper_plan"] = _build_wrapper_plan(
		extractable_entries, generated_source, block_script
	)
	result["complete"] = (
		not extractable_entries.is_empty()
		and blocked_names.is_empty()
		and bool(base_edit.get("ok", false))
		and bool(base_edit.get("changed", false))
	)
	result["extraction_ready"] = bool(result["complete"])
	result["ok"] = true
	if result["complete"]:
		result["message"] = "Lifecycle extraction plan is complete and read-only. No files or blocks were modified."
	elif blocked_names.is_empty() and extractable_entries.is_empty():
		result["message"] = "No selected lifecycle functions are extractable. No files or blocks were modified."
	else:
		result["message"] = "Lifecycle extraction plan contains blocked or unextractable functions. No files or blocks were modified."
	return result


static func _base_result() -> Dictionary:
	return {
		"ok": false,
		"read_only": true,
		"mutations_applied": false,
		"message": "",
		"error_code": "",
		"error": "",
		"errors": [],
		"warnings": [],
		"scene_path": "",
		"options": {},
		"ownership_state": "",
		"provenance": null,
		"provenance_scene_path": "",
		"provenance_node_path": "",
		"current_node_path": "",
		"selection_report": {},
		"block_script": null,
		"target": null,
		"original_script_path": "",
		"original_sha256": "",
		"adopted_base_path": "",
		"adopted_base_sha256": "",
		"generated_path": "",
		"generated_sha256": "",
		"source_id": "",
		"base_has_bom": false,
		"selected_functions": [],
		"existing_bridges": [],
		"existing_bridge_names": [],
		"functions": [],
		"function_by_name": {},
		"extractable_functions": [],
		"blocked_functions": [],
		"function_counts": {"selected": 0, "extractable": 0, "blocked": 0},
		"bridges": [],
		"bridge_count": 0,
		"wrapper_plan": {
			"automatic_parent_calls": false,
			"automatic_super_calls": false,
			"parent_dispatch": "explicit_bridges_only",
			"wrappers": [],
			"wrappers_by_function": {},
			"hook_functions": [],
		},
		"base_edit": {
			"ok": false,
			"changed": false,
			"base_path": "",
			"base_sha256": "",
			"proposed_source": "",
			"proposed_sha256": "",
			"removed_functions": [],
			"inserted_bridges": [],
			"parse_ok": false,
			"coverage_complete": false,
			"errors": [],
		},
		"source_analysis": {},
		"complete": false,
		"extraction_ready": false,
	}


static func _fail_result(result: Dictionary, code: String, message: String) -> Dictionary:
	result["ok"] = false
	result["read_only"] = true
	result["mutations_applied"] = false
	result["error_code"] = code
	result["error"] = message
	result["message"] = message
	var errors: Array = result.get("errors", [])
	errors.append({"code": code, "message": message, "severity": "error"})
	result["errors"] = errors
	result["complete"] = false
	result["extraction_ready"] = false
	return result


static func _normalize_scene_path(value) -> String:
	var path := str(value).strip_edges()
	if path.is_empty():
		return ""
	return path.simplify_path()


static func _normalize_node_path(value) -> String:
	var raw := str(value).strip_edges()
	if raw.is_empty():
		return ""
	raw = raw.replace("\\", "/")
	while raw.begins_with("./"):
		raw = raw.trim_prefix("./")
	if raw.is_empty() or raw == ".":
		return "."
	var segments: Array[String] = []
	for segment in raw.split("/", true):
		if segment.is_empty() or segment == ".":
			continue
		segments.append(segment)
	if segments.is_empty():
		return "."
	return "/".join(segments)


static func _current_node_path(target: Node) -> String:
	var root: Node = target
	while root != null and root.owner != null:
		root = root.owner
	if root == null or root == target:
		return "."
	return _normalize_node_path(root.get_path_to(target))


static func _normalize_selection_report(selection_report) -> Dictionary:
	if selection_report is Dictionary:
		return selection_report
	if selection_report != null and selection_report.has_method("build_report"):
		var report_value = selection_report.build_report()
		if report_value is Dictionary:
			return report_value
	return {}


static func _normalize_selected_names(value) -> Array:
	var names: Array = []
	if not (value is Array):
		return names
	var seen := {}
	for entry in value:
		var function_name := str(entry).strip_edges()
		if function_name.is_empty() or seen.has(function_name):
			continue
		seen[function_name] = true
		names.append(function_name)
	return names


static func _validate_selection_report(
	report: Dictionary,
	provenance,
	original_path: String,
	original_sha256: String,
	provenance_selected: Array,
) -> Dictionary:
	if report.is_empty():
		return {"ok": false, "error": "The selection report is empty or invalid."}
	if not bool(report.get("confirmed", false)):
		return {"ok": false, "error": "The selection report is not confirmed."}
	if not bool(report.get("ok", false)):
		return {"ok": false, "error": "The selection report is not valid."}
	var report_path := str(report.get("original_script", "")).strip_edges().simplify_path()
	if report_path != original_path:
		return {"ok": false, "error": "The selection report original script path does not match adoption provenance."}
	var report_sha256 := str(report.get("source_sha256", "")).strip_edges()
	if report_sha256.is_empty() or report_sha256 != original_sha256:
		return {"ok": false, "error": "The selection report source hash does not match adoption provenance."}
	var report_selected := _normalize_selected_names(report.get("selected_functions", []))
	if report_selected != provenance_selected:
		return {"ok": false, "error": "The selection report selected functions do not match adoption provenance."}
	var report_scene := str(report.get("scene_path", "")).strip_edges().simplify_path()
	var provenance_scene := str(provenance.get("scene_path")).strip_edges().simplify_path()
	if not report_scene.is_empty() and not provenance_scene.is_empty() and report_scene != provenance_scene:
		return {"ok": false, "error": "The selection report scene path does not match adoption provenance."}
	return {"ok": true, "error": ""}


static func _validate_ownership_chain(
	target: Node,
	generated_path: String,
	base_path: String,
	source_id: String,
	verified_generated_source: String,
	verified_base_source: String,
) -> Dictionary:
	var target_script = target.get_script()
	if target_script == null or not (target_script is GDScript):
		return {
			"ok": false,
			"error_code": ERROR_OWNERSHIP_CHAIN_MISMATCH,
			"error": "The target node has no attached GDScript.",
		}
	if str(target_script.resource_path).simplify_path() != generated_path:
		return {
			"ok": false,
			"error_code": ERROR_OWNERSHIP_CHAIN_MISMATCH,
			"error": "The target node is not attached to the recorded generated script.",
		}
	var live_generated_source := str(target_script.get_source_code())
	var attached_header := Identity.parse_header(live_generated_source)
	if (
		not bool(attached_header.get("is_generated", false))
		or not bool(attached_header.get("valid", false))
		or not bool(attached_header.get("supported", false))
		or str(attached_header.get("source_id", "")) != source_id
	):
		return {
			"ok": false,
			"error_code": ERROR_GENERATED_HEADER_INVALID,
			"error": "The attached generated script header is invalid.",
		}
	if Identity._normalize_newlines(live_generated_source) != Identity._normalize_newlines(verified_generated_source):
		return {
			"ok": false,
			"error_code": ERROR_GENERATED_LIVE_SOURCE_MISMATCH,
			"error": "The attached generated script has unsaved in-memory changes that do not match the verified generated file on disk.",
		}
	var base_script = target_script.get_base_script()
	if base_script == null or not (base_script is GDScript):
		return {
			"ok": false,
			"error_code": ERROR_OWNERSHIP_CHAIN_MISMATCH,
			"error": "The attached generated script has no recorded adopted base script.",
		}
	if str(base_script.resource_path).simplify_path() != base_path:
		return {
			"ok": false,
			"error_code": ERROR_OWNERSHIP_CHAIN_MISMATCH,
			"error": "The attached generated script does not extend the recorded adopted base script.",
		}
	var live_base_source := str(base_script.get_source_code())
	if Identity._normalize_newlines(live_base_source) != Identity._normalize_newlines(verified_base_source):
		return {
			"ok": false,
			"error_code": ERROR_ADOPTED_BASE_LIVE_SOURCE_MISMATCH,
			"error": "The attached adopted base script has unsaved in-memory changes that do not match the verified adopted base file on disk.",
		}
	return {"ok": true, "error_code": "", "error": "", "base_script": base_script}


static func _discover_top_level_functions(source: String, parser) -> Dictionary:
	var definitions: Array = []
	var by_name := {}
	var pending_annotations: Array = []
	for node in parser.nodes:
		if node.kind != "statement" or node.code_tokens.is_empty():
			continue
		var annotation_info := _split_leading_annotations(node.code_tokens)
		var annotations: Array = []
		annotations.append_array(pending_annotations)
		annotations.append_array(annotation_info["annotations"])
		var rest: Array = annotation_info["rest"]
		if rest.is_empty():
			for annotation_name in annotation_info["annotations"]:
				pending_annotations.append(str(annotation_name))
			continue
		pending_annotations.clear()
		var keyword_index := 0
		var is_static := false
		if str(rest[0].text) == "static" and rest.size() > 1:
			is_static = true
			keyword_index = 1
		if keyword_index >= rest.size() or str(rest[keyword_index].text) != "func":
			continue
		if keyword_index + 1 >= rest.size() or rest[keyword_index + 1].type != Tokenizer.TOKEN_IDENTIFIER:
			continue
		var function_name := str(rest[keyword_index + 1].text)
		var definition := _describe_function(
			source,
			node,
			function_name,
			rest,
			keyword_index,
			is_static,
			annotations
		)
		definitions.append(definition)
		if not by_name.has(function_name):
			by_name[function_name] = []
		by_name[function_name].append(definition)
	return {"definitions": definitions, "by_name": by_name}


static func _describe_function(
	source: String,
	node,
	function_name: String,
	rest: Array,
	keyword_index: int,
	is_static: bool,
	annotations: Array,
) -> Dictionary:
	var body_range: Dictionary = node.body_range()
	var body_start := int(body_range.get("start", node.own_end_offset))
	var body_end := int(body_range.get("end", node.own_end_offset))
	var body_source := ""
	if body_end > body_start:
		body_source = source.substr(body_start, body_end - body_start)
	var header := source.substr(node.start_offset, node.own_end_offset - node.start_offset).strip_edges()
	var header_info := _parse_function_header(rest, keyword_index)
	var body_nodes := _body_nodes_below(node)
	var executable_statement_count := 0
	for body_node in body_nodes:
		if body_node.kind != "statement":
			continue
		if body_node.code_tokens.size() == 1 and str(body_node.code_tokens[0].text) == "pass":
			continue
		executable_statement_count += 1
	return {
		"name": function_name,
		"node": node,
		"annotations": annotations.duplicate(),
		"is_static": is_static,
		"start_offset": int(node.start_offset),
		"end_offset": int(node.end_offset),
		"own_end_offset": int(node.own_end_offset),
		"line_start": int(node.start_line),
		"line_end": int(node.end_line),
		"source": source.substr(node.start_offset, node.end_offset - node.start_offset),
		"header": header,
		"body_start_offset": body_start,
		"body_end_offset": body_end,
		"body_source": body_source,
		"executable_statement_count": executable_statement_count,
		"header_info": header_info,
	}


static func _body_nodes_below(node) -> Array:
	var result: Array = []
	_collect_child_statement_nodes(node, result)
	return result


static func _collect_child_statement_nodes(node, result: Array) -> void:
	for child in node.children:
		if child.kind == "statement":
			result.append(child)
		_collect_child_statement_nodes(child, result)


static func _parse_function_header(rest: Array, keyword_index: int) -> Dictionary:
	var result := {
		"valid": false,
		"error_code": "",
		"error_message": "",
		"open_paren_index": -1,
		"close_paren_index": -1,
		"colon_index": -1,
		"parameter_tokens": [],
		"return_type": "",
		"has_return_type": false,
		"inline_tokens": [],
	}
	var open_index := keyword_index + 2
	if open_index >= rest.size() or str(rest[open_index].text) != "(":
		result.error_code = "malformed_header"
		result.error_message = "The function header has no parameter list."
		return result
	result.open_paren_index = open_index
	var depth := 0
	var close_index := -1
	for index in range(open_index, rest.size()):
		var text := str(rest[index].text)
		if text == "(":
			depth += 1
		elif text == ")":
			depth -= 1
			if depth == 0:
				close_index = index
				break
	if close_index == -1:
		result.error_code = "malformed_header"
		result.error_message = "The function parameter list is not closed."
		return result
	result.close_paren_index = close_index
	result.parameter_tokens = rest.slice(open_index + 1, close_index)
	var cursor := close_index + 1
	if cursor < rest.size() and str(rest[cursor].text) == "->":
		result.has_return_type = true
		cursor += 1
		var return_tokens: Array = []
		while cursor < rest.size() and str(rest[cursor].text) != ":":
			return_tokens.append(rest[cursor])
			cursor += 1
		var return_parts: Array = []
		for token in return_tokens:
			return_parts.append(str(token.text))
		result.return_type = "".join(return_parts)
	if cursor >= rest.size() or str(rest[cursor].text) != ":":
		result.error_code = "malformed_header"
		result.error_message = "The function header has no terminating colon."
		return result
	result.colon_index = cursor
	result.inline_tokens = rest.slice(cursor + 1)
	result.valid = true
	return result


static func _split_leading_annotations(code_tokens: Array) -> Dictionary:
	var annotations: Array = []
	var rest: Array = code_tokens.duplicate()
	while not rest.is_empty() and str(rest[0].text) == "@":
		if rest.size() < 2:
			break
		var annotation_name := str(rest[1].text)
		annotations.append(annotation_name)
		var consumed := 2
		if rest.size() > consumed and str(rest[consumed].text) == "(":
			var depth := 0
			while consumed < rest.size():
				var token_text := str(rest[consumed].text)
				if token_text == "(":
					depth += 1
				elif token_text == ")":
					depth -= 1
					consumed += 1
					if depth <= 0:
						break
					continue
				consumed += 1
		rest = rest.slice(consumed)
	return {"annotations": annotations, "rest": rest}


static func _parse_parameters(parameter_tokens: Array) -> Dictionary:
	var result := {
		"ok": true,
		"count": 0,
		"parameters": [],
		"error_code": "",
		"error_message": "",
	}
	if parameter_tokens.is_empty():
		return result
	var groups: Array = []
	var current: Array = []
	var depth := 0
	for token in parameter_tokens:
		var text := str(token.text)
		if text == "(" or text == "[" or text == "{":
			depth += 1
		elif text == ")" or text == "]" or text == "}":
			depth = max(0, depth - 1)
		if text == "," and depth == 0:
			if current.is_empty():
				result.ok = false
				result.error_code = "malformed_parameters"
				result.error_message = "The parameter list contains an empty parameter."
				return result
			groups.append(current)
			current = []
			continue
		current.append(token)
	if not current.is_empty():
		groups.append(current)
	for group in groups:
		var parameter := _parse_parameter_group(group)
		if not bool(parameter.get("ok", false)):
			result.ok = false
			result.error_code = str(parameter.get("error_code", "malformed_parameters"))
			result.error_message = str(parameter.get("error_message", "Malformed function parameter."))
			return result
		result.parameters.append(parameter)
	result.count = result.parameters.size()
	return result


static func _parse_parameter_group(tokens: Array) -> Dictionary:
	var result := {
		"ok": false,
		"name": "",
		"type": "",
		"has_default": false,
		"error_code": "",
		"error_message": "",
	}
	if tokens.is_empty() or tokens[0].type != Tokenizer.TOKEN_IDENTIFIER:
		result.error_code = "malformed_parameters"
		result.error_message = "Each function parameter must begin with an identifier."
		return result
	result.name = str(tokens[0].text)
	var depth := 0
	var type_parts: Array = []
	var in_type := false
	for index in range(1, tokens.size()):
		var text := str(tokens[index].text)
		if text == "(" or text == "[" or text == "{":
			depth += 1
		elif text == ")" or text == "]" or text == "}":
			depth = max(0, depth - 1)
		if text == "=" and depth == 0:
			result.has_default = true
			break
		if text == ":" and depth == 0 and not in_type:
			in_type = true
			continue
		if in_type:
			type_parts.append(text)
		else:
			result.error_code = "malformed_parameters"
			result.error_message = "Unexpected token '%s' in function parameter '%s'." % [text, result.name]
			return result
	result.type = "".join(type_parts)
	result.ok = true
	return result


static func _validate_lifecycle_signature(name: String, definition: Dictionary) -> Dictionary:
	var spec: Dictionary = LIFECYCLE_SPECS.get(name, {})
	var header_info: Dictionary = definition.get("header_info", {})
	var result := {
		"ok": false,
		"valid": false,
		"expected_parameter_count": int(spec.get("parameter_count", -1)),
		"actual_parameter_count": -1,
		"parameters": [],
		"return_type": "",
		"has_return_type": false,
		"errors": [],
	}
	if not bool(header_info.get("valid", false)):
		result["errors"].append({
			"code": "invalid_lifecycle_signature",
			"message": str(header_info.get("error_message", "Malformed lifecycle function header.")),
			"issue": "malformed_header",
		})
		return result
	var parameter_result := _parse_parameters(header_info.get("parameter_tokens", []))
	result["actual_parameter_count"] = int(parameter_result.get("count", 0))
	result["parameters"] = parameter_result.get("parameters", []).duplicate(true)
	result["return_type"] = str(header_info.get("return_type", ""))
	result["has_return_type"] = bool(header_info.get("has_return_type", false))
	if not bool(parameter_result.get("ok", false)):
		result["errors"].append({
			"code": "invalid_lifecycle_signature",
			"message": str(parameter_result.get("error_message", "Malformed lifecycle parameters.")),
			"issue": "malformed_parameters",
		})
		return result
	var expected_count := int(spec.get("parameter_count", -1))
	if int(parameter_result.get("count", 0)) != expected_count:
		result["errors"].append({
			"code": "invalid_lifecycle_signature",
			"message": "Lifecycle '%s' expects %d parameter(s), but defines %d." % [
				name, expected_count, int(parameter_result.get("count", 0))
			],
			"issue": "parameter_count",
		})
	for parameter in parameter_result.get("parameters", []):
		if bool(parameter.get("has_default", false)):
			result["errors"].append({
				"code": "invalid_lifecycle_signature",
				"message": "Lifecycle '%s' parameter '%s' must not have a default value." % [
					name, str(parameter.get("name", ""))
				],
				"issue": "default_parameter",
			})
	if bool(header_info.get("has_return_type", false)):
		var return_type := str(header_info.get("return_type", ""))
		if return_type != "void":
			result["errors"].append({
				"code": "invalid_lifecycle_signature",
				"message": "Lifecycle '%s' must return void or have no return type annotation (found '%s')." % [
					name, return_type
				],
				"issue": "return_type",
			})
	result["ok"] = result["errors"].is_empty()
	result["valid"] = result["ok"]
	return result


static func _plan_function(
	name: String,
	base_source: String,
	parser,
	discovery: Dictionary,
	conversion_context: Dictionary,
	parent_methods: Dictionary,
	base_script_obj,
	block_script,
	identifiers: Dictionary,
	bridge_reserved: Dictionary,
	bridge_counters: Dictionary,
	bridge_registry: Dictionary,
	base_path: String = "",
	base_sha256_before: String = "",
) -> Dictionary:
	var spec: Dictionary = LIFECYCLE_SPECS.get(name, {})
	var entry := {
		"name": name,
		"kind": "lifecycle" if not spec.is_empty() else "unsupported",
		"classification": CLASS_BLOCKED,
		"reasons": [],
		"warnings": [],
		"supported_lifecycle": not spec.is_empty(),
		"definition_count": 0,
		"defined_in_base": false,
		"line_start": 0,
		"line_end": 0,
		"start_offset": 0,
		"end_offset": 0,
		"source": "",
		"header": "",
		"annotations": [],
		"is_static": false,
		"signature": {},
		"body_start_offset": 0,
		"body_end_offset": 0,
		"body_source": "",
		"original_body": "",
		"transformed_body": "",
		"executable_statement_count": 0,
		"parent_defines_same_name": parent_methods.has(name),
		"super_calls": [],
		"bridges": [],
		"original_conversion": {},
		"transformed_conversion": {},
		"conversion": {},
		"hook_name": str(spec.get("hook_name", "")),
		"block_tree_present": false,
		"removed_from_base": false,
		"base_replacement": "",
	}
	if spec.is_empty():
		entry["reasons"] = [_reason(
			"unsupported_lifecycle",
			"Function '%s' is not one of the supported lifecycle functions (%s)." % [
				name, ", ".join(Preflight.ADOPTABLE_LIFECYCLE_FUNCTIONS)
			]
		)]
		return entry

	var by_name: Dictionary = discovery.get("by_name", {})
	var definitions: Array = by_name.get(name, [])
	entry["definition_count"] = definitions.size()
	if definitions.is_empty():
		entry["reasons"] = [_reason(
			"missing_function",
			"Selected lifecycle '%s' is not defined directly in the adopted base script." % name
		)]
		return entry
	if definitions.size() > 1:
		entry["reasons"] = [_reason(
			"duplicate_function",
			"Selected lifecycle '%s' is defined %d times directly in the adopted base script." % [
				name, definitions.size()
			]
		)]
		return entry

	var definition: Dictionary = definitions[0]
	var node = definition.get("node")
	entry["defined_in_base"] = true
	entry["line_start"] = int(definition.get("line_start", 0))
	entry["line_end"] = int(definition.get("line_end", 0))
	entry["start_offset"] = int(definition.get("start_offset", 0))
	entry["end_offset"] = int(definition.get("end_offset", 0))
	entry["source"] = str(definition.get("source", ""))
	entry["header"] = str(definition.get("header", ""))
	entry["annotations"] = _duplicate_array(definition.get("annotations", []))
	entry["is_static"] = bool(definition.get("is_static", false))
	entry["body_start_offset"] = int(definition.get("body_start_offset", 0))
	entry["body_end_offset"] = int(definition.get("body_end_offset", 0))
	entry["body_source"] = str(definition.get("body_source", ""))
	entry["original_body"] = str(definition.get("body_source", ""))
	entry["transformed_body"] = str(definition.get("body_source", ""))
	entry["executable_statement_count"] = int(definition.get("executable_statement_count", 0))

	var reasons: Array = []
	var signature := _validate_lifecycle_signature(name, definition)
	entry["signature"] = signature
	if not bool(signature.get("ok", false)):
		for signature_error in signature.get("errors", []):
			reasons.append(signature_error.duplicate(true))
	if bool(definition.get("is_static", false)):
		reasons.append(_reason("static_lifecycle", "A static lifecycle function is not safe to extract."))
	if not entry["annotations"].is_empty():
		reasons.append(_reason(
			"function_annotations",
			"The lifecycle function has annotations that cannot be extracted safely: %s"
			% ", ".join(entry["annotations"])
		))
	var header_info: Dictionary = definition.get("header_info", {})
	var inline_tokens: Array = header_info.get("inline_tokens", [])
	if not inline_tokens.is_empty():
		reasons.append(_reason(
			"inline_function_body",
			"Single-line function bodies are not supported by lifecycle extraction."
		))
	var body_source := str(entry["body_source"])
	if inline_tokens.is_empty() and int(entry["executable_statement_count"]) == 0:
		reasons.append(_reason(
			"empty_lifecycle",
			"The lifecycle contains only comments, blank lines, or pass. Nothing can be extracted."
		))

	if inline_tokens.is_empty():
		var original_conversion := _conversion_info(body_source, conversion_context)
		entry["original_conversion"] = original_conversion
		if not bool(original_conversion.get("ok", false)):
			reasons.append(_reason(
				"conversion_failed",
				"The original lifecycle body could not be analyzed by the matcher/converter."
			))
		elif not bool(original_conversion.get("coverage_complete", false)):
			reasons.append(_reason(
				"conversion_coverage_incomplete",
				"The original lifecycle body coverage is incomplete."
			))

		var super_scan := _scan_super_calls(
			body_source,
			int(entry["body_start_offset"]),
			name,
			node,
			parser,
			base_source
		)
		var super_calls: Array = super_scan.get("calls", [])
		entry["super_calls"] = super_calls
		for scan_error in super_scan.get("errors", []):
			reasons.append(scan_error.duplicate(true))
		for call in super_calls:
			var target_method := str(call.get("method", ""))
			if not _parent_defines_super_target(parent_methods, base_script_obj, target_method):
				reasons.append(_reason(
					"super_target_missing",
					"Explicit super call target '%s' is not defined by the adopted base parent chain." % target_method
				))
			if bool(call.get("expression_context", false)) and LIFECYCLE_SPECS.has(target_method):
				reasons.append(_reason(
					"invalid_super_context",
					"Lifecycle super call '%s' must be used as a standalone statement." % target_method
				))

		if reasons.is_empty():
			var local_counters: Dictionary = bridge_counters.duplicate(true)
			var local_reserved: Dictionary = bridge_reserved.duplicate(true)
			var local_registry: Dictionary = _clone_bridge_registry(bridge_registry)
			var planned_bridges: Array = []
			var newline_style := BridgeGenerator.newline_style_for(base_source)
			for call_index in range(super_calls.size()):
				var call: Dictionary = super_calls[call_index]
				var target_method := str(call.get("method", ""))
				var bridge_kind := (
					BridgeGenerator.KIND_EXPRESSION
					if bool(call.get("expression_context", false))
					else BridgeGenerator.KIND_STATEMENT
				)
				var argument_count := int(call.get("argument_count", 0))
				var signature_key := BridgeGenerator.signature_key(
					target_method, bridge_kind, argument_count, newline_style
				)
				var registry_entry: Dictionary = local_registry.get(signature_key, {})
				var bridge_name := ""
				if registry_entry.is_empty():
					bridge_name = BridgeGenerator.allocate_name(
						target_method, identifiers, local_reserved, local_counters
					)
					var record := BridgeGenerator.make_record(
						bridge_name,
						target_method,
						bridge_kind,
						argument_count,
						name,
						str(call.get("call_text", "")),
						str(call.get("arguments", "")),
						int(call.get("start_offset", 0)),
						int(call.get("end_offset", 0)),
						int(call.get("line", 0)),
						int(call.get("column", 0)),
						newline_style,
						base_path,
						base_sha256_before
					)
					_ensure_dependent_function(record, name)
					registry_entry = {
						"name": bridge_name,
						"target_method": target_method,
						"bridge_kind": bridge_kind,
						"argument_count": argument_count,
						"definition": record.definition,
						"definition_sha256": record.definition_sha256,
						"newline_style": newline_style,
						"record": record,
						"new": true,
						"reused": false,
						"used": true,
					}
					local_registry[signature_key] = registry_entry
					planned_bridges.append(_bridge_dict_from_registry_entry(registry_entry))
				else:
					bridge_name = str(registry_entry.get("name", ""))
					var existing_record = registry_entry.get("record", null)
					if existing_record is LifecycleBridgeRecord:
						var updated_record: LifecycleBridgeRecord = existing_record.duplicate_record()
						_ensure_dependent_function(updated_record, name)
						registry_entry["record"] = updated_record
					registry_entry["used"] = true
					if not bool(registry_entry.get("new", false)):
						registry_entry["reused"] = true
					local_registry[signature_key] = registry_entry
				call["bridge_kind"] = bridge_kind
				call["bridge_name"] = bridge_name
				call["bridge_definition"] = str(registry_entry.get("definition", ""))
				call["bridge_reused"] = bool(registry_entry.get("reused", false))
			var transformed_body := _replace_super_calls(body_source, super_calls)
			entry["transformed_body"] = transformed_body
			var transformed_conversion := _conversion_info(transformed_body, conversion_context)
			entry["transformed_conversion"] = transformed_conversion
			entry["conversion"] = transformed_conversion
			if not bool(transformed_conversion.get("ok", false)):
				reasons.append(_reason(
					"conversion_failed",
					"The transformed lifecycle body (with bridge calls) could not be converted."
				))
			elif not bool(transformed_conversion.get("coverage_complete", false)):
				reasons.append(_reason(
					"conversion_coverage_incomplete",
					"The transformed lifecycle body coverage is incomplete."
				))
			if reasons.is_empty():
				entry["bridges"] = planned_bridges
				entry["base_replacement"] = BridgeGenerator.bridges_source(
					planned_bridges, newline_style
				)
				bridge_counters.clear()
				for key in local_counters.keys():
					bridge_counters[key] = local_counters[key]
				bridge_reserved.clear()
				for key in local_reserved.keys():
					bridge_reserved[key] = local_reserved[key]
				bridge_registry.clear()
				for key in local_registry.keys():
					bridge_registry[key] = local_registry[key]
	if not entry["original_conversion"].is_empty() and entry["transformed_conversion"].is_empty():
		entry["transformed_conversion"] = entry["original_conversion"].duplicate(true)
	if entry["conversion"].is_empty():
		entry["conversion"] = entry["original_conversion"].duplicate(true)
	entry["reasons"] = reasons
	if reasons.is_empty():
		entry["classification"] = CLASS_EXTRACTABLE
		entry["removed_from_base"] = true
		entry["block_tree_present"] = _has_lifecycle_block_tree(block_script, name)
	else:
		entry["classification"] = CLASS_BLOCKED
		entry["removed_from_base"] = false
		entry["base_replacement"] = ""
		for call in entry["super_calls"]:
			call["bridge_kind"] = ""
			call["bridge_name"] = ""
			call["bridge_definition"] = ""
		entry["bridges"] = []
	return entry


static func _clone_bridge_registry(registry: Dictionary) -> Dictionary:
	var clone := {}
	for key in registry.keys():
		var source_entry: Dictionary = registry[key]
		var entry: Dictionary = source_entry.duplicate(false)
		var record = source_entry.get("record", null)
		if record is LifecycleBridgeRecord:
			entry["record"] = record.duplicate_record()
		clone[key] = entry
	return clone


static func _ensure_dependent_function(record, function_name: String) -> void:
	if record == null or not (record is LifecycleBridgeRecord):
		return
	var clean_name := function_name.strip_edges()
	if clean_name.is_empty():
		return
	if record.source_function.strip_edges().is_empty():
		record.source_function = clean_name
	if not record.dependent_functions.has(clean_name):
		record.dependent_functions.append(clean_name)


static func _bridge_dict_from_registry_entry(entry: Dictionary) -> Dictionary:
	var record = entry.get("record", null)
	var result: Dictionary = record.to_dict() if record is LifecycleBridgeRecord else {}
	result["name"] = str(entry.get("name", ""))
	result["target_method"] = str(entry.get("target_method", ""))
	result["bridge_kind"] = str(entry.get("bridge_kind", ""))
	result["argument_count"] = int(entry.get("argument_count", 0))
	result["definition"] = str(entry.get("definition", ""))
	result["definition_sha256"] = str(entry.get("definition_sha256", ""))
	result["record"] = record
	result["reused"] = bool(entry.get("reused", false))
	result["new"] = bool(entry.get("new", false))
	return result


static func _reason(code: String, message: String) -> Dictionary:
	return {"code": code, "message": message, "severity": "error"}


static func _duplicate_array(value) -> Array:
	if value is Array:
		return value.duplicate(true)
	return []


static func _conversion_info(body_source: String, context: Dictionary) -> Dictionary:
	var conversion_result = Converter.convert(body_source, context)
	if not conversion_result.is_ok():
		return {
			"ok": false,
			"matched_node_count": 0,
			"raw_code_node_count": 0,
			"coverage_complete": false,
			"errors": conversion_result.errors.duplicate(true),
		}
	var counts := _count_conversion_nodes(conversion_result.nodes)
	var match_result = Matcher.match_body(body_source, context)
	var coverage_complete := match_result.is_ok() and bool(match_result.coverage.get("complete", false))
	var conversion_errors: Array = []
	if not match_result.is_ok():
		conversion_errors = match_result.errors.duplicate(true)
	return {
		"ok": true,
		"matched_node_count": int(counts["matched"]),
		"raw_code_node_count": int(counts["raw"]),
		"coverage_complete": coverage_complete,
		"errors": conversion_errors,
	}


static func _count_conversion_nodes(nodes: Array) -> Dictionary:
	var matched := 0
	var raw := 0
	var stack: Array = nodes.duplicate()
	while not stack.is_empty():
		var node = stack.pop_back()
		if node == null:
			continue
		if RawCode.is_raw_code_definition(node.data):
			raw += 1
		else:
			matched += 1
		for child in node.children:
			stack.append(child)
	return {"matched": matched, "raw": raw}


static func _build_conversion_context(target: Node, block_script) -> Dictionary:
	BlocksCatalog.setup()
	var managed_variables := {}
	var variable_definitions: Array = []
	if block_script != null:
		var variables = block_script.get("variables")
		if variables is Array:
			for variable in variables:
				if variable == null:
					continue
				managed_variables[str(variable.var_name)] = int(variable.var_type)
			variable_definitions = BlocksCatalog.get_variable_block_definitions(variables)
	return {
		"node_class": str(target.get_class()),
		"managed_variables": managed_variables,
		"available_block_definitions": variable_definitions,
	}


static func _collect_parent_script_methods(base_script_obj) -> Dictionary:
	var methods := {}
	var current = null
	if base_script_obj != null and base_script_obj.has_method("get_base_script"):
		current = base_script_obj.get_base_script()
	var seen := {}
	while current != null and current is GDScript:
		var instance_id: int = current.get_instance_id()
		if seen.has(instance_id):
			break
		seen[instance_id] = true
		if current.has_method("get_script_method_list"):
			for method in current.get_script_method_list():
				if not (method is Dictionary):
					continue
				var method_name := str(method.get("name", ""))
				if not method_name.is_empty() and not methods.has(method_name):
					methods[method_name] = str(current.resource_path)
		if current.has_method("get_base_script"):
			current = current.get_base_script()
		else:
			current = null
	return methods


static func _collect_parent_identifiers(base_script_obj) -> Dictionary:
	var identifiers := {}
	var current = null
	if base_script_obj != null and base_script_obj.has_method("get_base_script"):
		current = base_script_obj.get_base_script()
	var seen := {}
	while current != null and current is GDScript:
		var instance_id: int = current.get_instance_id()
		if seen.has(instance_id):
			break
		seen[instance_id] = true
		var parent_source := ""
		if current.has_method("get_source_code"):
			parent_source = str(current.get_source_code())
		if not parent_source.is_empty():
			for identifier in _collect_identifiers(parent_source):
				identifiers[identifier] = true
		if current.has_method("get_base_script"):
			current = current.get_base_script()
		else:
			current = null
	return identifiers


static func _parent_defines_super_target(parent_methods: Dictionary, base_script_obj, target_method: String) -> bool:
	if target_method.is_empty():
		return false
	if parent_methods.has(target_method):
		return true
	if base_script_obj != null and base_script_obj.has_method("get_instance_base_type"):
		var native_type := str(base_script_obj.get_instance_base_type())
		if not native_type.is_empty() and ClassDB.class_has_method(native_type, target_method):
			return true
	return false


static func _collect_identifiers(source: String) -> Dictionary:
	var identifiers := {}
	var tokenizer = Tokenizer.new()
	for token in tokenizer.tokenize(source):
		if token.type == Tokenizer.TOKEN_IDENTIFIER:
			identifiers[str(token.text)] = true
	return identifiers


static func _allocate_bridge_name(
	target_method: String,
	identifiers: Dictionary,
	reserved: Dictionary,
	counters: Dictionary,
) -> String:
	return BridgeGenerator.allocate_name(target_method, identifiers, reserved, counters)


static func _bridges_source(bridges: Array, newline_style: String) -> String:
	return BridgeGenerator.bridges_source(bridges, newline_style)


static func _scan_super_calls(
	body_source: String,
	body_start_absolute: int,
	current_function_name: String,
	function_node,
	parser,
	base_source: String,
) -> Dictionary:
	var result := {"calls": [], "errors": []}
	var tokenizer = Tokenizer.new()
	var raw_tokens: Array = tokenizer.tokenize(body_source)
	var code_tokens: Array = []
	for token in raw_tokens:
		if token.type == Tokenizer.TOKEN_COMMENT or token.type == Tokenizer.TOKEN_NEWLINE:
			continue
		code_tokens.append(token)
	var body_statement_nodes: Array = []
	for candidate in _all_parser_nodes(parser):
		if candidate == function_node:
			continue
		if int(candidate.start_offset) >= int(function_node.own_end_offset) and int(candidate.start_offset) < int(function_node.end_offset):
			if candidate.kind == "statement" and not candidate.code_tokens.is_empty():
				body_statement_nodes.append(candidate)
	var body_line_base := 1 + base_source.substr(0, max(0, body_start_absolute)).count("\n")
	var index := 0
	while index < code_tokens.size():
		var token = code_tokens[index]
		if token.type != Tokenizer.TOKEN_IDENTIFIER or str(token.text) != "super":
			index += 1
			continue
		if index > 0 and str(code_tokens[index - 1].text) == ".":
			index += 1
			continue
		var call_start_relative: int = int(token.start_offset)
		var cursor := index + 1
		var target_method := ""
		var syntax := ""
		if cursor + 1 < code_tokens.size() and str(code_tokens[cursor].text) == ".":
			if code_tokens[cursor + 1].type != Tokenizer.TOKEN_IDENTIFIER:
				result["errors"].append(_reason(
					"unsupported_super_call",
					"Explicit super call has no method name after '.'."
				))
				index = cursor + 1
				continue
			target_method = str(code_tokens[cursor + 1].text)
			syntax = "super_method"
			cursor += 2
		elif cursor < code_tokens.size() and str(code_tokens[cursor].text) == "(":
			target_method = current_function_name
			syntax = "bare_super"
		else:
			result["errors"].append(_reason(
				"unsupported_super_call",
				"Unsupported super usage in lifecycle '%s'. Only super.method(...) or super(...) calls are supported."
				% current_function_name
			))
			index += 1
			continue
		if cursor >= code_tokens.size() or str(code_tokens[cursor].text) != "(":
			result["errors"].append(_reason(
				"unsupported_super_call",
				"Super call to '%s' must be an explicit function call." % target_method
			))
			index = cursor
			continue
		var open_token = code_tokens[cursor]
		var depth := 0
		var close_index := -1
		for scan_index in range(cursor, code_tokens.size()):
			var scan_text := str(code_tokens[scan_index].text)
			if scan_text == "(" or scan_text == "[" or scan_text == "{":
				depth += 1
			elif scan_text == ")" or scan_text == "]" or scan_text == "}":
				depth -= 1
				if depth == 0:
					close_index = scan_index
					break
		if close_index == -1:
			result["errors"].append(_reason(
				"unsupported_super_call",
				"Super call to '%s' has no matching closing parenthesis." % target_method
			))
			index += 1
			continue
		var has_nested_super := false
		for inner_index in range(cursor + 1, close_index):
			var inner_token = code_tokens[inner_index]
			if inner_token.type == Tokenizer.TOKEN_IDENTIFIER and str(inner_token.text) == "super":
				has_nested_super = true
				break
		if has_nested_super:
			result["errors"].append(_reason(
				"unsupported_super_call",
				"Nested super calls inside the arguments of '%s' are not supported." % target_method
			))
			index = close_index + 1
			continue
		var close_token = code_tokens[close_index]
		var arguments := body_source.substr(
			int(open_token.end_offset),
			int(close_token.start_offset) - int(open_token.end_offset)
		)
		var argument_count := _count_call_arguments(arguments)
		var call_end_relative: int = int(close_token.end_offset)
		var absolute_start := body_start_absolute + call_start_relative
		var absolute_end := body_start_absolute + call_end_relative
		var statement_node = _statement_node_for_offset(body_statement_nodes, absolute_start)
		var expression_context := _is_expression_context(
			statement_node, absolute_start, absolute_end
		)
		var line_number := body_line_base + int(token.line) - 1
		result["calls"].append({
			"method": target_method,
			"syntax": syntax,
			"call_text": body_source.substr(call_start_relative, call_end_relative - call_start_relative),
			"arguments": arguments,
			"argument_count": argument_count,
			"line": line_number,
			"column": int(token.column),
			"start_offset": absolute_start,
			"end_offset": absolute_end,
			"body_start_offset": call_start_relative,
			"body_end_offset": call_end_relative,
			"expression_context": expression_context,
			"bridge_kind": "",
			"bridge_name": "",
			"bridge_definition": "",
		})
		index = close_index + 1
	return result


static func _all_parser_nodes(parser) -> Array:
	if parser != null and parser.has_method("all_nodes"):
		return parser.all_nodes()
	return []


static func _statement_node_for_offset(statement_nodes: Array, absolute_offset: int):
	for node in statement_nodes:
		for token in node.code_tokens:
			if int(token.start_offset) == absolute_offset:
				return node
	return null


static func _is_expression_context(statement_node, absolute_start: int, absolute_end: int) -> bool:
	if statement_node == null:
		return false
	var tokens: Array = statement_node.code_tokens
	if tokens.is_empty():
		return false
	var first_offset := int(tokens[0].start_offset)
	var last_end_offset := int(tokens[tokens.size() - 1].end_offset)
	return first_offset < absolute_start or last_end_offset > absolute_end


static func _count_call_arguments(arguments: String) -> int:
	if arguments.strip_edges().is_empty():
		return 0
	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(arguments)
	var depth := 0
	var count := 0
	var segment_has_token := false
	for token in tokens:
		if token.type == Tokenizer.TOKEN_COMMENT or token.type == Tokenizer.TOKEN_NEWLINE:
			continue
		var text := str(token.text)
		if token.type == Tokenizer.TOKEN_PUNCTUATION:
			if text == "(" or text == "[" or text == "{":
				depth += 1
			elif text == ")" or text == "]" or text == "}":
				depth = max(0, depth - 1)
			elif text == "," and depth == 0:
				if segment_has_token:
					count += 1
				segment_has_token = false
				continue
		segment_has_token = true
	if segment_has_token:
		count += 1
	return count


static func _replace_super_calls(body_source: String, super_calls: Array) -> String:
	if super_calls.is_empty():
		return body_source
	var sorted_calls: Array = super_calls.duplicate()
	sorted_calls.sort_custom(func(a, b): return int(a["body_start_offset"]) < int(b["body_start_offset"]))
	var parts: Array = []
	var cursor := 0
	for call in sorted_calls:
		var start_offset := int(call.get("body_start_offset", 0))
		var end_offset := int(call.get("body_end_offset", 0))
		if start_offset < cursor or end_offset > body_source.length() or end_offset < start_offset:
			continue
		parts.append(body_source.substr(cursor, start_offset - cursor))
		parts.append("%s(%s)" % [str(call.get("bridge_name", "")), str(call.get("arguments", ""))])
		cursor = end_offset
	parts.append(body_source.substr(cursor))
	return "".join(parts)


static func _index_function_entries(functions: Array) -> Dictionary:
	var result := {}
	for entry in functions:
		result[str(entry.get("name", ""))] = entry
	return result


static func _has_lifecycle_block_tree(block_script, lifecycle_name: String) -> bool:
	if block_script == null:
		return false
	var spec: Dictionary = LIFECYCLE_SPECS.get(lifecycle_name, {})
	var block_tree_name := str(spec.get("block_tree_name", lifecycle_name.trim_prefix("_")))
	var trees = block_script.get("block_serialization_trees")
	if not (trees is Array):
		return false
	for tree in trees:
		if tree == null:
			continue
		var root = tree.get("root")
		if root == null:
			continue
		if str(root.get("name")) == block_tree_name:
			return true
	return false


static func _finalize_base_edit(
	base_source: String,
	base_path: String,
	base_sha256: String,
	base_has_bom: bool,
	functions: Array,
) -> Dictionary:
	var extractable: Array = []
	for entry in functions:
		if str(entry.get("classification", "")) == CLASS_EXTRACTABLE:
			extractable.append(entry)
	extractable.sort_custom(func(a, b): return int(a["start_offset"]) < int(b["start_offset"]))
	var proposed_source := _build_proposed_source(base_source, extractable)
	var validation := _validate_base_source(proposed_source)

	if not bool(validation.get("ok", false)):
		var attribution_changed := true
		while attribution_changed:
			attribution_changed = false
			for entry in extractable:
				if str(entry.get("classification", "")) != CLASS_EXTRACTABLE:
					continue
				var single_source := _build_proposed_source(base_source, [entry])
				var single_validation := _validate_base_source(single_source)
				if not bool(single_validation.get("ok", false)):
					_mark_extraction_blocked(
						entry,
						"base_rewrite_parse_failed",
						"Replacing lifecycle '%s' with its bridges does not produce a parseable adopted base: %s"
						% [str(entry.get("name", "")), _validation_summary(single_validation)]
					)
					attribution_changed = true
			if attribution_changed:
				extractable.clear()
				for entry in functions:
					if str(entry.get("classification", "")) == CLASS_EXTRACTABLE:
						extractable.append(entry)
				extractable.sort_custom(func(a, b): return int(a["start_offset"]) < int(b["start_offset"]))
				proposed_source = _build_proposed_source(base_source, extractable)
				validation = _validate_base_source(proposed_source)
				if bool(validation.get("ok", false)):
					break

	var removed_functions: Array = []
	var inserted_bridges: Array = []
	for entry in extractable:
		if str(entry.get("classification", "")) != CLASS_EXTRACTABLE:
			continue
		removed_functions.append(str(entry.get("name", "")))
		for bridge in entry.get("bridges", []):
			inserted_bridges.append(str(bridge.get("name", "")))

	var proposed_bytes := proposed_source.to_utf8_buffer()
	if base_has_bom:
		var bom := PackedByteArray([0xEF, 0xBB, 0xBF])
		bom.append_array(proposed_bytes)
		proposed_bytes = bom
	var proposed_sha256 := Identity.compute_bytes_sha256(proposed_bytes)
	var parse_validation: Dictionary = validation.get("parse_validation", {})
	return {
		"ok": bool(validation.get("ok", false)),
		"changed": proposed_source != base_source,
		"base_path": base_path,
		"base_sha256": base_sha256,
		"proposed_source": proposed_source,
		"proposed_sha256": proposed_sha256,
		"removed_functions": removed_functions,
		"inserted_bridges": inserted_bridges,
		"parse_ok": bool(parse_validation.get("ok", false))
		and bool(validation.get("parser_ok", false)),
		"coverage_complete": bool(validation.get("coverage_complete", false)),
		"errors": validation.get("errors", []).duplicate(true),
	}


static func _mark_extraction_blocked(entry: Dictionary, code: String, message: String) -> void:
	entry["classification"] = CLASS_BLOCKED
	entry["removed_from_base"] = false
	entry["base_replacement"] = ""
	var reasons: Array = entry.get("reasons", [])
	reasons.append(_reason(code, message))
	entry["reasons"] = reasons
	for call in entry.get("super_calls", []):
		call["bridge_kind"] = ""
		call["bridge_name"] = ""
		call["bridge_definition"] = ""
	entry["bridges"] = []


static func _build_proposed_source(base_source: String, extractable_entries: Array) -> String:
	if extractable_entries.is_empty():
		return base_source
	var ranges: Array = []
	for entry in extractable_entries:
		ranges.append({
			"start": int(entry.get("start_offset", 0)),
			"end": int(entry.get("end_offset", 0)),
			"replacement": str(entry.get("base_replacement", "")),
		})
	ranges.sort_custom(func(a, b):
		if int(a["start"]) == int(b["start"]):
			return int(a["end"]) < int(b["end"])
		return int(a["start"]) < int(b["start"])
	)
	var parts: Array = []
	var cursor := 0
	for range_entry in ranges:
		var start_offset := int(range_entry["start"])
		var end_offset := int(range_entry["end"])
		if start_offset < cursor or end_offset > base_source.length() or end_offset < start_offset:
			continue
		parts.append(base_source.substr(cursor, start_offset - cursor))
		parts.append(str(range_entry.get("replacement", "")))
		cursor = end_offset
	parts.append(base_source.substr(cursor))
	return "".join(parts)


static func _validate_base_source(source: String) -> Dictionary:
	var errors: Array = []
	var parser = Parser.new()
	parser.parse(source)
	var parser_errors: Array = parser.errors.duplicate(true)
	for parser_error in parser_errors:
		errors.append(parser_error.duplicate(true))
	var split_result: Dictionary = Splitter.split(source, {})
	var coverage: Dictionary = SourceCoverage.analyze(source, split_result)
	var coverage_complete := bool(coverage.get("complete", false))
	if not coverage_complete:
		for coverage_error in coverage.get("errors", []):
			errors.append(coverage_error.duplicate(true))
	var parse_validation: Dictionary = Validator.validate_source(source)
	if not bool(parse_validation.get("ok", false)):
		for parse_error in parse_validation.get("errors", []):
			errors.append(parse_error.duplicate(true))
	return {
		"ok": parser_errors.is_empty() and coverage_complete and bool(parse_validation.get("ok", false)),
		"parser_ok": parser_errors.is_empty(),
		"coverage_complete": coverage_complete,
		"parse_validation": parse_validation,
		"errors": errors,
	}


static func _validation_summary(validation: Dictionary) -> String:
	var errors: Array = validation.get("errors", [])
	if not errors.is_empty():
		var first = errors[0]
		if first is Dictionary:
			return str(first.get("message", first.get("code", "parse error")))
		return str(first)
	if not bool(validation.get("parser_ok", false)):
		return "statement parser error"
	if not bool(validation.get("coverage_complete", false)):
		return "source coverage is incomplete"
	return "parse error"


static func _build_wrapper_plan(
	extractable_entries: Array,
	generated_source: String,
	block_script,
) -> Dictionary:
	var wrappers: Array = []
	var wrappers_by_function := {}
	var hook_functions: Array = []
	var generated_parser = Parser.new()
	generated_parser.parse(generated_source)
	var generated_discovery := _discover_top_level_functions(generated_source, generated_parser)
	var generated_by_name: Dictionary = generated_discovery.get("by_name", {})
	for entry in extractable_entries:
		var name := str(entry.get("name", ""))
		var spec: Dictionary = LIFECYCLE_SPECS.get(name, {})
		if spec.is_empty():
			continue
		var existing_definitions: Array = generated_by_name.get(name, [])
		var existing_wrapper_present := not existing_definitions.is_empty()
		var existing_wrapper_automatic_parent_call := false
		if existing_wrapper_present:
			var wrapper_body := str(existing_definitions[0].get("body_source", ""))
			existing_wrapper_automatic_parent_call = (
				wrapper_body.contains("super.%s(" % name)
				or wrapper_body.contains(Identity.GENERATED_SUPER_MARKER)
			)
		var hook_name := str(spec.get("hook_name", ""))
		var wrapper_entry := {
			"function": name,
			"signature": str(spec.get("wrapper_header", "")),
			"header": str(spec.get("wrapper_header", "")),
			"hook_name": hook_name,
			"hook_signature": str(spec.get("hook_header", "")),
			"hook_header": str(spec.get("hook_header", "")),
			"hook_call": str(spec.get("hook_call", "")),
			"wrapper_arguments": _duplicate_array(spec.get("parameter_names", [])),
			"hook_arguments": _duplicate_array(spec.get("parameter_names", [])),
			"block_tree_present": _has_lifecycle_block_tree(block_script, name),
			"existing_wrapper_present": existing_wrapper_present,
			"existing_wrapper_automatic_parent_call": existing_wrapper_automatic_parent_call,
			"existing_wrapper_requires_super_removal": existing_wrapper_automatic_parent_call,
			"requires_wrapper_rewrite": true,
			"automatic_parent_call": false,
			"automatic_super_call": false,
			"calls_parent": false,
			"parent_dispatch": "explicit_bridges_only",
		}
		wrappers.append(wrapper_entry)
		wrappers_by_function[name] = wrapper_entry
		hook_functions.append(hook_name)
	return {
		"automatic_parent_calls": false,
		"automatic_super_calls": false,
		"parent_dispatch": "explicit_bridges_only",
		"wrappers": wrappers,
		"wrappers_by_function": wrappers_by_function,
		"hook_functions": hook_functions,
		"note": "Extracted lifecycle wrappers call only their FlowBlocks hook. Explicit parent calls are preserved through bridges in the adopted base.",
	}
