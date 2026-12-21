extends RefCounted
class_name ScriptAdoptionPreflight

## Phase 4E-A-1 read-only adoption analysis and preflight.
##
## analyze() inspects an existing handwritten GDScript and its inheritance
## chain and returns a structured report. It never writes files, attaches
## scripts, changes BlockScriptSerialization state, creates undo actions, or
## modifies the scene.
##
## Per-function classifications:
##   eligible        - a supported lifecycle function that can be considered
##                     for adoption after the user confirms the plan
##   preserved       - code that stays in the base script unchanged
##   review_required - a lifecycle function that needs explicit review before
##                     adoption (for example: explicit super calls, inherited
##                     overrides, existing generated wrappers, annotations)
##   blocked         - a lifecycle function or script feature that cannot be
##                     adopted or copied safely yet
##
## Overall statuses:
##   ready           - at least one eligible lifecycle exists and no review or
##                     copy blocker needs attention
##   review_required - no copy blocker, but review items exist
##   no_candidates   - no adoptable lifecycle candidate exists
##   blocked         - script/chain copy or analysis safety blockers exist
##   error           - the preflight could not inspect the input

const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")
const Parser = preload("res://addons/block_code/script_sync/gdscript_statement_parser.gd")
const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const SourceCoverage = preload("res://addons/block_code/script_sync/source_coverage.gd")
const Converter = preload("res://addons/block_code/script_sync/gdscript_to_block_converter.gd")
const Matcher = preload("res://addons/block_code/script_sync/gdscript_block_matcher.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")

const STATUS_READY := "ready"
const STATUS_REVIEW_REQUIRED := "review_required"
const STATUS_NO_CANDIDATES := "no_candidates"
const STATUS_BLOCKED := "blocked"
const STATUS_ERROR := "error"

const CLASS_ELIGIBLE := "eligible"
const CLASS_PRESERVED := "preserved"
const CLASS_REVIEW_REQUIRED := "review_required"
const CLASS_BLOCKED := "blocked"

const ADOPTABLE_LIFECYCLE_FUNCTIONS := ["_ready", "_process", "_physics_process"]
const OTHER_ENGINE_CALLBACKS := [
	"_enter_tree",
	"_exit_tree",
	"_input",
	"_unhandled_input",
	"_unhandled_key_input",
	"_shortcut_input",
	"_input_event",
	"_notification",
	"_draw",
	"_integrate_forces",
]
const MAX_REFERENCE_FILE_BYTES := 1000000
const REFERENCE_EXTENSIONS := ["gd", "tscn", "tres", "godot"]


## Analyzes the target parent node of block_code_node without changing state.
##
## Arguments:
##   block_code_node - BlockCode node in the edited scene.
##   scene_path       - Explicit scene path, or "" to resolve from the node.
##   options          - Optional settings. "scan_references" (default true)
##                      controls the read-only res:// reference scan.
static func analyze(
	block_code_node,
	scene_path: String = "",
	options: Dictionary = {},
) -> Dictionary:
	if block_code_node == null:
		return _error_result("missing_block_code", "BlockCode node is missing.")
	var block_script = block_code_node.get("block_script")
	if block_script == null:
		return _error_result("missing_block_script", "BlockScriptSerialization is missing.")
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _error_result("missing_target", "BlockCode has no target parent node.")

	var plan: Dictionary = Planner.plan_for_node(target, block_script, scene_path)
	var inheritance: Dictionary = _inheritance_info(target, plan)
	var result: Dictionary = _base_result()
	result["inheritance"] = inheritance
	result["read_only"] = true

	if not bool(plan.get("ok", false)):
		var plan_errors: Array = []
		for plan_error in plan.get("errors", []):
			plan_errors.append(_item("inheritance_plan_failed", str(plan_error)))
		result["status"] = STATUS_BLOCKED
		result["blockers"] = plan_errors.duplicate(true)
		result["errors"] = plan_errors
		result["message"] = "The script inheritance plan is ambiguous or invalid. Adoption cannot proceed."
		result["proposed_changes"] = _empty_proposed_changes("")
		return result

	if bool(plan.get("legacy", false)):
		var legacy_item := _item(
			"legacy_not_supported",
			"Legacy block scripts do not have an external generated script to adopt from."
		)
		result["status"] = STATUS_BLOCKED
		result["blockers"] = [legacy_item]
		result["errors"] = [legacy_item]
		result["message"] = "Legacy block scripts are not supported by adoption preflight."
		result["proposed_changes"] = _empty_proposed_changes("")
		return result

	var top_script = target.get_script()
	var developer_path := _resolve_developer_script_path(plan, top_script)
	if developer_path.is_empty():
		if top_script == null or (Identity.is_generated_script(top_script) and top_script.get_base_script() == null):
			result["status"] = STATUS_NO_CANDIDATES
			result["message"] = "The target node has no handwritten GDScript to adopt."
			result["proposed_changes"] = _empty_proposed_changes("")
			return result
		var missing_path_item := _item(
			"script_path_missing",
			"The existing developer script has no resolvable resource path."
		)
		result["status"] = STATUS_BLOCKED
		result["blockers"] = [missing_path_item]
		result["errors"] = [missing_path_item]
		result["message"] = "The existing developer script path could not be resolved."
		result["proposed_changes"] = _empty_proposed_changes("")
		return result

	var source_info: Dictionary = _read_source(developer_path)
	if not bool(source_info.get("ok", false)):
		return _error_result(
			"script_read_failed",
			"The existing script could not be read: %s" % developer_path,
			{"inheritance": inheritance}
		)
	var source := str(source_info.get("source", ""))

	var developer_script = _developer_script_object(top_script)
	var generated_in_chain := bool(plan.get("has_generated_in_chain", false))
	var script_info := {
		"path": developer_path,
		"exists": true,
		"readable": true,
		"source_hash": Identity.compute_body_hash(source),
		"source_sha256": str(source_info.get("bytes_sha256", "")),
		"class_name": "",
		"tool": false,
		"extends": "",
		"is_generated": developer_script != null and Identity.is_generated_script(developer_script),
		"line_count": source.split("\n").size(),
	}

	inheritance = _inheritance_info(target, plan)
	inheritance["developer_script_path"] = developer_path
	for chain_entry in inheritance.get("chain", []):
		chain_entry["is_developer_script"] = str(chain_entry.get("path", "")) == developer_path
	result["inheritance"] = inheritance
	result["script"] = script_info
	result["proposed_changes"] = _empty_proposed_changes(developer_path)

	if bool(plan.get("unsaved", false)) or str(plan.get("source_id", "")).is_empty():
		_add_item(result["blockers"], "unsaved_scene", "The scene must be saved before adoption can be planned.")
	if str(plan.get("mode_name", "")) == "USER_EXTENDS_GENERATED":
		_add_item(
			result["blockers"],
			"user_extends_generated_unsupported",
			"The top script already extends a generated script. Adoption of USER_EXTENDS_GENERATED chains is blocked in this phase."
		)
	if generated_in_chain and str(plan.get("mode_name", "")) == "VISUAL_ON_TOP":
		_add_item(
			result["review_items"],
			"existing_generated_script",
			"An existing generated script is already in the inheritance chain. Its wrapper and ownership must be reviewed before adoption."
		)
	if script_info["is_generated"]:
		_add_item(
			result["blockers"],
			"generated_developer_script",
			"The resolved developer script is itself a FlowBlocks generated script."
		)

	var parser = Parser.new()
	var source_document = parser.parse(source)
	var parse_errors: Array = parser.errors.duplicate(true)
	var parse_ok := parse_errors.is_empty()
	var split_result: Dictionary = Splitter.split(source, {})
	var coverage: Dictionary = SourceCoverage.analyze(source, split_result)
	var coverage_complete: bool = bool(coverage.get("complete", false))
	if not parse_ok:
		for parse_error in parse_errors:
			var parse_message := str(parse_error.get("message", "The existing script has a parse error."))
			_add_item(result["errors"], "parse_error", parse_message)
			_add_item(result["blockers"], "parse_error", parse_message)
	if not coverage_complete:
		_add_item(
			result["blockers"],
			"source_coverage_incomplete",
			"Source analysis did not classify every part of the existing script."
		)

	result["analysis"] = {
		"parse_ok": parse_ok,
		"coverage_complete": coverage_complete,
		"parse_error_count": parse_errors.size(),
		"token_count": int(coverage.get("token_count", 0)),
		"covered_token_count": int(coverage.get("covered_token_count", 0)),
		"source_coverage_errors": coverage.get("errors", []).duplicate(true),
	}
	var conversion_context := _build_conversion_context(target, block_script)
	var parse_state := {
		"source": source,
		"parser": source_document,
		"parse_ok": parse_ok,
		"coverage_complete": coverage_complete,
		"conversion_context": conversion_context,
		"script_blocker_items": _blocker_items_for_script(result["blockers"]),
		"existing_generated_wrapper": generated_in_chain,
		"developer_script": developer_script,
	}
	var parent_lifecycle_definitions := _collect_parent_lifecycle_definitions(developer_script)

	var parsed_content := _parse_top_level_content(
		source,
		source_document,
		script_info,
		parse_state,
		result,
		parent_lifecycle_definitions
	)
	_apply_script_blockers_to_functions(parsed_content["functions"], result["blockers"])

	var references: Array = []
	var reference_scan_performed := bool(options.get("scan_references", true)) and developer_path.begins_with("res://")
	if reference_scan_performed:
		references = _scan_project_references(
			developer_path,
			str(plan.get("scene_path", ""))
		)
	result["references"] = references
	var reference_limitations: Array = []
	if reference_scan_performed:
		reference_limitations.append("Reference scan covers project text files under res:// up to 1 MB.")
	else:
		reference_limitations.append("Reference scan was not performed because the script is not under res:// or scanning is disabled.")
	reference_limitations.append(
		"UID-only references (uid://) are not detected. Check them before copying or rewriting scripts."
	)
	result["reference_scan"] = {
		"performed": reference_scan_performed,
		"complete": false,
		"scope": "res://" if reference_scan_performed else "",
		"reference_count": references.size(),
		"limitations": reference_limitations.duplicate(),
	}
	_add_item(
		result["warnings"],
		"reference_scan_limitations",
		"External reference scan is not exhaustive: %s" % " ".join(reference_limitations),
		"warning"
	)
	var external_references: Array = []
	for reference in references:
		if not bool(reference.get("is_current_scene", false)):
			external_references.append(reference)
	if not external_references.is_empty():
		_add_item(
			result["review_items"],
			"external_script_references",
			"The original script is referenced outside the current scene. Copy-on-adopt will create a separate script copy."
		)

	var functions: Array = parsed_content["functions"]
	var declarations: Array = parsed_content["declarations"]
	var script_features: Array = parsed_content["script_features"]
	var defined_lifecycle_names: Array = []
	for function_entry in functions:
		if function_entry["kind"] == "lifecycle" and ADOPTABLE_LIFECYCLE_FUNCTIONS.has(function_entry["name"]):
			if not defined_lifecycle_names.has(function_entry["name"]):
				defined_lifecycle_names.append(function_entry["name"])
	var inherited_only: Array = []
	var inherited_names: Array = parent_lifecycle_definitions.keys()
	inherited_names.sort()
	for lifecycle_name in inherited_names:
		if not defined_lifecycle_names.has(lifecycle_name):
			inherited_only.append(lifecycle_name)
	result["lifecycle_dispatch"] = {
		"defined_lifecycles": defined_lifecycle_names,
		"inherited_only_lifecycles": inherited_only,
		"parent_lifecycle_definitions": parent_lifecycle_definitions.duplicate(true),
		"existing_generated_wrapper": generated_in_chain and str(plan.get("mode_name", "")) == "VISUAL_ON_TOP",
	}
	result["functions"] = functions
	result["declarations"] = declarations
	result["script_features"] = script_features
	result["function_counts"] = _function_counts(functions)
	result["proposed_changes"] = _build_proposed_changes(developer_path, functions)

	var has_script_blockers: bool = not result["blockers"].is_empty()
	var has_review_items: bool = not result["review_items"].is_empty()
	var counts: Dictionary = result["function_counts"]
	var status: String = STATUS_NO_CANDIDATES
	if has_script_blockers:
		status = STATUS_BLOCKED
	elif int(counts["eligible"]) > 0:
		if int(counts["review_required"]) > 0 or int(counts["blocked"]) > 0 or has_review_items:
			status = STATUS_REVIEW_REQUIRED
		else:
			status = STATUS_READY
	elif int(counts["review_required"]) > 0 or has_review_items:
		status = STATUS_REVIEW_REQUIRED
	elif int(counts["blocked"]) > 0:
		status = STATUS_BLOCKED
	else:
		status = STATUS_NO_CANDIDATES
	result["status"] = status
	if status == STATUS_READY:
		result["message"] = "Adoption preflight found eligible lifecycle functions. No changes were applied."
	elif status == STATUS_REVIEW_REQUIRED:
		result["message"] = "Adoption requires review before any changes can be applied."
	elif status == STATUS_BLOCKED:
		result["message"] = "Adoption is blocked by one or more preflight findings."
	else:
		result["message"] = "No adoptable lifecycle functions were found."
	return result


static func _base_result() -> Dictionary:
	return {
		"ok": true,
		"read_only": true,
		"status": STATUS_ERROR,
		"message": "",
		"error_code": "",
		"error_text": "",
		"errors": [],
		"warnings": [],
		"blockers": [],
		"review_items": [],
		"script": {},
		"inheritance": {},
		"analysis": {},
		"functions": [],
		"function_counts": _empty_function_counts(),
		"declarations": [],
		"script_features": [],
		"references": [],
		"reference_scan": {},
		"lifecycle_dispatch": {},
		"proposed_changes": _empty_proposed_changes(""),
	}


static func _error_result(
	code: String,
	message: String,
	extra: Dictionary = {},
) -> Dictionary:
	var result := _base_result()
	result["ok"] = false
	result["status"] = STATUS_ERROR
	result["error_code"] = code
	result["error_text"] = message
	result["errors"] = [_item(code, message)]
	result["blockers"] = [_item(code, message)]
	result["message"] = message
	for key in extra.keys():
		result[key] = extra[key]
	return result


static func _empty_function_counts() -> Dictionary:
	return {
		"total": 0,
		"eligible": 0,
		"preserved": 0,
		"review_required": 0,
		"blocked": 0,
	}


static func _function_counts(functions: Array) -> Dictionary:
	var counts := _empty_function_counts()
	counts["total"] = functions.size()
	for function_entry in functions:
		var classification := str(function_entry.get("classification", ""))
		if counts.has(classification):
			counts[classification] += 1
	return counts


static func _empty_proposed_changes(developer_path: String) -> Dictionary:
	return {
		"applied": false,
		"strategy": "copy_on_adopt",
		"original_script": developer_path,
		"would_adopt": [],
		"would_preserve": [],
		"would_require_review": [],
		"would_be_blocked": [],
		"actions": [],
	}


static func _build_proposed_changes(developer_path: String, functions: Array) -> Dictionary:
	var proposed := _empty_proposed_changes(developer_path)
	for function_entry in functions:
		var name := str(function_entry.get("name", ""))
		var classification := str(function_entry.get("classification", ""))
		var action := {
			"function": name,
			"classification": classification,
		}
		match classification:
			CLASS_ELIGIBLE:
				proposed["would_adopt"].append(name)
				action["kind"] = "adopt_lifecycle"
				action["hook"] = "_flowblocks_on_%s" % name.trim_prefix("_")
			CLASS_PRESERVED:
				proposed["would_preserve"].append(name)
				action["kind"] = "preserve_in_base"
			CLASS_REVIEW_REQUIRED:
				proposed["would_require_review"].append(name)
				action["kind"] = "review_required"
			CLASS_BLOCKED:
				proposed["would_be_blocked"].append(name)
				action["kind"] = "blocked"
		var reasons: Array = function_entry.get("reasons", [])
		if not reasons.is_empty():
			action["reason_code"] = str(reasons[0].get("code", ""))
		proposed["actions"].append(action)
	return proposed


static func _item(code: String, message: String, severity: String = "error") -> Dictionary:
	return {
		"code": code,
		"message": message,
		"severity": severity,
	}


static func _add_item(items: Array, code: String, message: String, severity: String = "error") -> void:
	for existing in items:
		if existing is Dictionary and str(existing.get("code", "")) == code and str(existing.get("message", "")) == message:
			return
	items.append(_item(code, message, severity))


static func _blocker_items_for_script(blockers: Array) -> Array:
	var result: Array = []
	for blocker in blockers:
		if not (blocker is Dictionary):
			continue
		var code := str(blocker.get("code", ""))
		if code in [
			"class_name_copy_conflict",
			"relative_extends",
			"relative_resource_path",
			"generated_developer_script",
			"unsaved_scene",
			"user_extends_generated_unsupported",
		]:
			result.append(blocker.duplicate(true))
	return result


static func _apply_script_blockers_to_functions(functions: Array, blockers: Array) -> void:
	var relevant := _blocker_items_for_script(blockers)
	if relevant.is_empty():
		return
	for function_entry in functions:
		if function_entry.get("kind", "") != "lifecycle":
			continue
		if not ADOPTABLE_LIFECYCLE_FUNCTIONS.has(str(function_entry.get("name", ""))):
			continue
		if str(function_entry.get("classification", "")) == CLASS_PRESERVED:
			continue
		var reasons: Array = function_entry.get("reasons", [])
		for blocker in relevant:
			var code := str(blocker.get("code", ""))
			var already_present := false
			for reason in reasons:
				if reason is Dictionary and str(reason.get("code", "")) == code:
					already_present = true
					break
			if not already_present:
				reasons.append(blocker.duplicate(true))
		function_entry["reasons"] = reasons
		function_entry["classification"] = CLASS_BLOCKED


## Reads text from a file without writing anything.
static func _read_source(path: String) -> Dictionary:
	if path.is_empty():
		return {"ok": false, "source": "", "error": "Path is empty."}
	if not FileAccess.file_exists(path):
		return {"ok": false, "source": "", "error": "File does not exist."}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "source": "", "error": "File cannot be opened."}
	var source := file.get_as_text()
	file.close()
	if source.begins_with("\ufeff"):
		source = source.substr(1)
	var bytes := FileAccess.get_file_as_bytes(path)
	return {
		"ok": true,
		"source": source,
		"bytes_sha256": Identity.compute_bytes_sha256(bytes),
		"error": "",
	}


static func _resource_path(script) -> String:
	if script == null:
		return ""
	var path = script.get("resource_path")
	if path == null:
		return ""
	return str(path).strip_edges()


static func _resolve_developer_script_path(plan: Dictionary, top_script) -> String:
	var user_path := str(plan.get("user_script_path", "")).strip_edges()
	if not user_path.is_empty():
		return user_path.simplify_path() if user_path.begins_with("res://") or user_path.begins_with("user://") else user_path
	if top_script != null and not Identity.is_generated_script(top_script):
		var top_path := _resource_path(top_script)
		if not top_path.is_empty():
			return top_path
	var base_script = top_script.get_base_script() if top_script != null and top_script.has_method("get_base_script") else null
	if base_script != null and not Identity.is_generated_script(base_script):
		return _resource_path(base_script)
	return ""


static func _developer_script_object(top_script):
	if top_script == null:
		return null
	if Identity.is_generated_script(top_script):
		var base_script = top_script.get_base_script()
		if base_script != null and not Identity.is_generated_script(base_script):
			return base_script
		return null
	return top_script


static func _inheritance_info(target: Node, plan: Dictionary) -> Dictionary:
	var chain: Array = []
	var current = target.get_script()
	var seen := {}
	while current != null and current is GDScript:
		var instance_id: int = current.get_instance_id()
		if seen.has(instance_id):
			break
		seen[instance_id] = true
		var path := _resource_path(current)
		var is_generated := Identity.is_generated_script(current)
		var header_valid := false
		if is_generated and current.has_method("get_source_code"):
			var parsed: Dictionary = Identity.parse_header(current.get_source_code())
			header_valid = bool(parsed.get("valid", false)) and bool(parsed.get("supported", false))
		var base_script = current.get_base_script()
		chain.append({
			"path": path,
			"is_generated": is_generated,
			"is_developer_script": false,
			"extends_path": _resource_path(base_script),
			"header_valid": header_valid,
		})
		current = base_script
	return {
		"mode": int(plan.get("mode", Planner.Mode.DIRECT)),
		"mode_name": str(plan.get("mode_name", Planner.mode_name(int(plan.get("mode", Planner.Mode.DIRECT))))),
		"plan_ok": bool(plan.get("ok", false)),
		"legacy": bool(plan.get("legacy", false)),
		"unsaved": bool(plan.get("unsaved", false)),
		"ambiguous": bool(plan.get("ambiguous", false)),
		"missing": bool(plan.get("missing", false)),
		"scene_path": str(plan.get("scene_path", "")),
		"node_path": str(plan.get("node_path", "")),
		"source_id": str(plan.get("source_id", "")),
		"generated_script_path": str(plan.get("generated_script_path", "")),
		"base_script_path": str(plan.get("base_script_path", "")),
		"user_script_path": str(plan.get("user_script_path", "")),
		"has_generated_in_chain": bool(plan.get("has_generated_in_chain", false)),
		"developer_script_path": "",
		"chain": chain,
		"errors": plan.get("errors", []).duplicate(true),
		"warnings": plan.get("warnings", []).duplicate(true),
	}


static func _build_conversion_context(target: Node, block_script) -> Dictionary:
	BlocksCatalog.setup()
	var managed_variables := {}
	var variable_definitions: Array = []
	if block_script != null:
		for variable in block_script.variables:
			if variable == null:
				continue
			managed_variables[str(variable.var_name)] = int(variable.var_type)
		variable_definitions = BlocksCatalog.get_variable_block_definitions(block_script.variables)
	return {
		"node_class": str(target.get_class()),
		"managed_variables": managed_variables,
		"available_block_definitions": variable_definitions,
	}


static func _collect_parent_lifecycle_definitions(developer_script) -> Dictionary:
	var result := {}
	var current = developer_script.get_base_script() if developer_script != null and developer_script.has_method("get_base_script") else null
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
				if not ADOPTABLE_LIFECYCLE_FUNCTIONS.has(method_name):
					continue
				if not result.has(method_name):
					var path := _resource_path(current)
					if path.is_empty():
						path = "<in-memory base script>"
					result[method_name] = path
		if current.has_method("get_base_script"):
			current = current.get_base_script()
		else:
			current = null
	return result


static func _parse_top_level_content(
	source: String,
	parser,
	script_info: Dictionary,
	parse_state: Dictionary,
	result: Dictionary,
	parent_lifecycle_definitions: Dictionary,
) -> Dictionary:
	var functions: Array = []
	var declarations: Array = []
	var script_features: Array = []
	var pending_annotations: Array = []
	var seen_preload := {}
	var seen_path_sensitive := {}

	var nodes: Array = parser.nodes
	for node in nodes:
		if node.kind != "statement":
			continue
		if node.code_tokens.is_empty():
			continue

		var annotation_info := _split_leading_annotations(node.code_tokens)
		var node_annotations: Array = annotation_info["annotations"]
		var rest: Array = annotation_info["rest"]
		if rest.is_empty():
			for annotation_name in node_annotations:
				if annotation_name == "tool":
					if not bool(script_info["tool"]):
						script_info["tool"] = true
						script_features.append({
							"kind": "tool_script",
							"name": "tool",
							"line": node.start_line,
							"start_offset": node.start_offset,
							"end_offset": node.end_offset,
							"classification": CLASS_REVIEW_REQUIRED,
							"reason": "tool_script_requires_review",
						})
						_add_item(
							result["review_items"],
							"tool_script_requires_review",
							"The script uses @tool. Copying tool-script behavior into an adopted chain needs review."
						)
				else:
					pending_annotations.append(annotation_name)
					script_features.append({
						"kind": "annotation",
						"name": annotation_name,
						"line": node.start_line,
						"start_offset": node.start_offset,
						"end_offset": node.end_offset,
						"classification": CLASS_PRESERVED,
						"reason": "annotation_preserved_in_base",
					})
			continue

		var all_annotations: Array = []
		all_annotations.append_array(pending_annotations)
		all_annotations.append_array(node_annotations)
		pending_annotations.clear()
		var tool_handled := false
		for annotation_name in all_annotations:
			if annotation_name == "tool" and not bool(script_info["tool"]):
				script_info["tool"] = true
				script_features.append({
					"kind": "tool_script",
					"name": "tool",
					"line": node.start_line,
					"start_offset": node.start_offset,
					"end_offset": node.end_offset,
					"classification": CLASS_REVIEW_REQUIRED,
					"reason": "tool_script_requires_review",
				})
				_add_item(
					result["review_items"],
					"tool_script_requires_review",
					"The script uses @tool. Copying tool-script behavior into an adopted chain needs review."
				)
				tool_handled = true
		if tool_handled:
			all_annotations.erase("tool")

		var first_text := str(rest[0].text)
		var keyword_index := 0
		var is_static := false
		if first_text == "static" and rest.size() > 1:
			is_static = true
			keyword_index = 1
		var keyword := str(rest[keyword_index].text)

		var function_name := _function_name_from_tokens(rest, keyword_index)
		if function_name != "":
			var function_entry := _build_function_entry(
				source,
				parser,
				node,
				function_name,
				rest,
				keyword_index,
				is_static,
				all_annotations,
				parent_lifecycle_definitions,
				parse_state,
				script_info,
				script_features
			)
			functions.append(function_entry)
			continue

		if keyword == "class_name":
			var class_name_value := _identifier_after(rest, keyword_index + 1)
			if not class_name_value.is_empty():
				script_info["class_name"] = class_name_value
			var declaration := _build_declaration_entry(
				node, source, all_annotations, "class_name", class_name_value
			)
			declaration["classification"] = CLASS_BLOCKED
			declaration["reasons"] = [_item(
				"class_name_copy_conflict",
				"Script declares class_name '%s'. Copying it unchanged would create a duplicate global class." % class_name_value
			)]
			var global_conflicts := _find_global_class_conflicts(class_name_value, str(script_info["path"]))
			if not global_conflicts.is_empty():
				declaration["global_class_conflicts"] = global_conflicts
			declarations.append(declaration)
			_add_item(
				result["blockers"],
				"class_name_copy_conflict",
				"Script declares class_name '%s'. Copying it unchanged would create a duplicate global class." % class_name_value
			)
			var extends_info := _parse_extends_after(rest, keyword_index + 2)
			if not str(extends_info["target"]).is_empty():
				if str(script_info["extends"]).is_empty():
					script_info["extends"] = str(extends_info["target"])
				_record_extends_declaration(
					node, source, extends_info, declarations, script_features, result
				)
			continue

		if keyword == "extends":
			var extends_info := _parse_extends_after(rest, keyword_index)
			var extends_target := str(extends_info["target"])
			if not extends_target.is_empty() and str(script_info["extends"]).is_empty():
				script_info["extends"] = extends_target
			_record_extends_declaration(
				node, source, extends_info, declarations, script_features, result
			)
			continue

		if keyword in ["var", "const", "signal", "enum", "class"]:
			var declaration_kind := "variable"
			if keyword == "const":
				declaration_kind = "constant"
			elif keyword == "signal":
				declaration_kind = "signal"
			elif keyword == "enum":
				declaration_kind = "enum"
			elif keyword == "class":
				declaration_kind = "inner_class"
			var declared_name := _identifier_after(rest, keyword_index + 1)
			var declaration := _build_declaration_entry(
				node, source, all_annotations, declaration_kind, declared_name
			)
			declaration["classification"] = CLASS_PRESERVED
			declaration["reasons"] = [_item(
				"declaration_preserved_in_base",
				"The current FlowBlocks generator cannot emit this declaration; it stays in the copied base script."
			)]
			if declaration_kind == "variable":
				declaration["is_exported"] = _has_export_annotation(all_annotations)
				declaration["is_onready"] = all_annotations.has("onready")
				declaration["has_initializer"] = _tokens_contain_text(rest, "=") or _tokens_contain_text(rest, ":=")
			declarations.append(declaration)
			continue

	# Scan every node token for resource and path-sensitive usage.
	for scan_node in parser.all_nodes():
		if scan_node.code_tokens.is_empty():
			continue
		var tokens: Array = scan_node.code_tokens
		for index in range(tokens.size()):
			var token = tokens[index]
			if token.type != Tokenizer.TOKEN_IDENTIFIER:
				continue
			var token_text := str(token.text)
			if token_text in ["preload", "load"]:
				var call_path := ""
				var has_string_argument := false
				var has_open_paren := index + 1 < tokens.size() and str(tokens[index + 1].text) == "("
				if has_open_paren and index + 2 < tokens.size() and tokens[index + 2].type == Tokenizer.TOKEN_STRING:
					has_string_argument = true
					call_path = _decode_string_token(tokens[index + 2])
				if has_string_argument:
					var key := "%s:%s:%d" % [token_text, call_path, int(token.line)]
					if not seen_preload.has(key):
						seen_preload[key] = true
						var is_absolute := _is_absolute_resource_path(call_path)
						var feature := {
							"kind": "resource_preload",
							"name": token_text,
							"path": call_path,
							"line": token.line,
							"classification": CLASS_PRESERVED if is_absolute else CLASS_BLOCKED,
							"reason": "absolute_resource_path" if is_absolute else "relative_resource_path",
						}
						script_features.append(feature)
						if not is_absolute:
							_add_item(
								result["blockers"],
								"relative_resource_path",
								"Relative resource path '%s' would resolve from a different folder after copy-on-adopt." % call_path
							)
				elif has_open_paren:
					var dynamic_key := "%s:dynamic:%d" % [token_text, int(token.line)]
					if not seen_preload.has(dynamic_key):
						seen_preload[dynamic_key] = true
						script_features.append({
							"kind": "dynamic_resource_load",
							"name": token_text,
							"line": token.line,
							"classification": CLASS_REVIEW_REQUIRED,
							"reason": "dynamic_resource_path_requires_review",
						})
						_add_item(
							result["review_items"],
							"dynamic_resource_path_requires_review",
							"Dynamic resource path usage needs review before copy-on-adopt."
						)
			if token_text in ["get_script", "resource_path"]:
				var path_key := "%s:%d" % [token_text, int(token.line)]
				if not seen_path_sensitive.has(path_key):
					seen_path_sensitive[path_key] = true
					script_features.append({
						"kind": "script_path_sensitive_code",
						"name": token_text,
						"line": token.line,
						"classification": CLASS_REVIEW_REQUIRED,
						"reason": "script_path_sensitive_code",
					})
					_add_item(
						result["review_items"],
						"script_path_sensitive_code",
						"The script reads script path information (%s). Copy-on-adopt changes the script resource path." % token_text
					)

	return {
		"functions": functions,
		"declarations": declarations,
		"script_features": script_features,
	}


static func _build_function_entry(
	source: String,
	parser,
	node,
	function_name: String,
	rest: Array,
	keyword_index: int,
	is_static: bool,
	annotations: Array,
	parent_lifecycle_definitions: Dictionary,
	parse_state: Dictionary,
	script_info: Dictionary,
	script_features: Array,
) -> Dictionary:
	var body_range: Dictionary = node.body_range()
	var body_start := int(body_range["start"])
	var body_end := int(body_range["end"])
	var body_source := ""
	if body_end > body_start:
		body_source = source.substr(body_start, body_end - body_start)
	var start_offset: int = node.start_offset
	var end_offset: int = node.end_offset
	var header := source.substr(start_offset, node.own_end_offset - start_offset).strip_edges()
	var annotations_copy: Array = annotations.duplicate()
	var kind := "custom"
	if ADOPTABLE_LIFECYCLE_FUNCTIONS.has(function_name):
		kind = "lifecycle"
	elif OTHER_ENGINE_CALLBACKS.has(function_name):
		kind = "lifecycle"

	var body_nodes: Array = []
	for candidate in parser.all_nodes():
		if candidate == node:
			continue
		if candidate.start_offset >= node.own_end_offset and candidate.start_offset < node.end_offset:
			body_nodes.append(candidate)

	var super_calls := _find_super_calls(node, body_nodes)
	var has_super := not super_calls.is_empty()
	var executable_statement_count := _executable_statement_count(body_nodes)
	var inline_tokens: Array = _inline_function_body_tokens(rest, keyword_index)
	var inline_has_executable := false
	for inline_token in inline_tokens:
		if str(inline_token.text) != "pass":
			inline_has_executable = true
			break
	if executable_statement_count == 0 and inline_has_executable:
		executable_statement_count = 1

	var parent_path := str(parent_lifecycle_definitions.get(function_name, ""))
	var existing_generated_wrapper := bool(parse_state["existing_generated_wrapper"])
	var function_entry := {
		"name": function_name,
		"kind": kind,
		"classification": CLASS_PRESERVED,
		"reasons": [],
		"warnings": [],
		"line_start": node.start_line,
		"line_end": node.end_line,
		"start_offset": start_offset,
		"end_offset": end_offset,
		"source": source.substr(start_offset, end_offset - start_offset),
		"header": header,
		"body_source": body_source,
		"annotations": annotations_copy,
		"is_static": is_static,
		"has_super": has_super,
		"super_calls": super_calls,
		"executable_statement_count": executable_statement_count,
		"inline_body_only": inline_has_executable,
		"conversion": {},
		"dispatch": {
			"defined_on_developer_script": true,
			"parent_defines_same_name": not parent_path.is_empty(),
			"parent_script_path": parent_path,
			"existing_generated_wrapper": existing_generated_wrapper,
			"has_super_call": has_super,
			"super_calls": super_calls.duplicate(true),
		},
	}

	if kind != "lifecycle":
		function_entry["reasons"] = [_item(
			"custom_function_not_adopted",
			"Custom functions stay in the copied base script during initial adoption."
		)]
		return function_entry

	if not ADOPTABLE_LIFECYCLE_FUNCTIONS.has(function_name):
		function_entry["reasons"] = [_item(
			"lifecycle_callback_not_supported",
			"This engine callback is not one of the FlowBlocks lifecycle wrappers. It stays in the copied base script."
		)]
		return function_entry

	if executable_statement_count == 0:
		function_entry["classification"] = CLASS_PRESERVED
		function_entry["reasons"] = [_item(
			"empty_lifecycle",
			"The lifecycle contains only comments, blank lines, or pass. Nothing needs to become blocks."
		)]
		return function_entry

	var reasons: Array = []
	var warnings: Array = []
	if not bool(parse_state["parse_ok"]):
		reasons.append(_item("parse_error", "The script has a parse error."))
	if not bool(parse_state["coverage_complete"]):
		reasons.append(_item("source_coverage_incomplete", "Source coverage is incomplete."))
	for blocker in parse_state["script_blocker_items"]:
		reasons.append(blocker.duplicate(true))
	if is_static:
		reasons.append(_item("static_lifecycle", "A static lifecycle function is not safe to adopt."))
	if function_entry["inline_body_only"]:
		reasons.append(_item(
			"inline_function_body",
			"Single-line function bodies need review before adoption."
		))
	if not annotations_copy.is_empty():
		reasons.append(_item(
			"function_annotations",
			"The lifecycle function has annotations that need review before adoption: %s" % ", ".join(annotations_copy)
		))
	if has_super:
		var super_names: Array = []
		for call in super_calls:
			var method_name := str(call.get("method", ""))
			if not method_name.is_empty() and not super_names.has(method_name):
				super_names.append(method_name)
		reasons.append(_item(
			"explicit_super_call",
			"The lifecycle function calls super (%s). Dispatch must be preserved explicitly." % ", ".join(super_names)
		))
	if not parent_path.is_empty():
		reasons.append(_item(
			"inherited_lifecycle_override",
			"The lifecycle overrides an inherited method from %s. Parent dispatch needs explicit review." % parent_path
		))
	if existing_generated_wrapper:
		reasons.append(_item(
			"existing_generated_script",
			"An existing FlowBlocks generated wrapper already manages this lifecycle through super."
		))

	var conversion := {}
	var has_blocking_reason := false
	for reason in reasons:
		if str(reason.get("code", "")) in [
			"parse_error",
			"source_coverage_incomplete",
			"class_name_copy_conflict",
			"relative_extends",
			"relative_resource_path",
			"generated_developer_script",
			"static_lifecycle",
		]:
			has_blocking_reason = true
	if not bool(parse_state["parse_ok"]) or not bool(parse_state["coverage_complete"]) or has_blocking_reason:
		function_entry["classification"] = CLASS_BLOCKED
		function_entry["reasons"] = reasons
		function_entry["warnings"] = warnings
		return function_entry

	if function_entry["inline_body_only"]:
		function_entry["classification"] = CLASS_REVIEW_REQUIRED
		function_entry["reasons"] = reasons
		function_entry["warnings"] = warnings
		return function_entry

	conversion = _conversion_preflight(
		body_source,
		parse_state["conversion_context"]
	)
	function_entry["conversion"] = conversion
	if not bool(conversion.get("ok", false)):
		reasons.append(_item(
			"conversion_failed",
			"The lifecycle body could not be converted to a visual representation."
		))
		function_entry["classification"] = CLASS_BLOCKED
		function_entry["reasons"] = reasons
		function_entry["warnings"] = warnings
		return function_entry
	if not bool(conversion.get("coverage_complete", false)):
		reasons.append(_item(
			"conversion_coverage_incomplete",
			"Conversion did not account for every part of the lifecycle body."
		))
		function_entry["classification"] = CLASS_BLOCKED
		function_entry["reasons"] = reasons
		function_entry["warnings"] = warnings
		return function_entry

	var raw_code_node_count := int(conversion.get("raw_code_node_count", 0))
	if raw_code_node_count > 0:
		reasons.append(_item(
			"unsupported_statements_require_review",
			"%d statement(s) are not supported by block templates and need review before adoption." % raw_code_node_count
		))
		warnings.append(_item(
			"raw_code_required",
			"%d unsupported statement(s) would become raw-code blocks." % raw_code_node_count,
			"warning"
		))
		if str(function_entry["body_source"]).contains("\r"):
			warnings.append(_item(
				"line_endings_normalized",
				"Raw code in this body uses CR line endings. Generated scripts use LF.",
				"warning"
			))
	function_entry["warnings"] = warnings
	if not reasons.is_empty():
		function_entry["classification"] = CLASS_REVIEW_REQUIRED
		function_entry["reasons"] = reasons
		return function_entry
	function_entry["classification"] = CLASS_ELIGIBLE
	function_entry["reasons"] = []
	return function_entry


static func _conversion_preflight(body_source: String, context: Dictionary) -> Dictionary:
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


static func _function_name_from_tokens(rest: Array, keyword_index: int) -> String:
	if rest.size() <= keyword_index + 1:
		return ""
	if str(rest[keyword_index].text) != "func":
		return ""
	var name_token = rest[keyword_index + 1]
	if name_token.type == Tokenizer.TOKEN_IDENTIFIER:
		return str(name_token.text)
	return ""


static func _identifier_after(tokens: Array, start_index: int) -> String:
	for index in range(start_index, tokens.size()):
		var token = tokens[index]
		if token.type == Tokenizer.TOKEN_IDENTIFIER:
			return str(token.text)
		return ""
	return ""


static func _build_declaration_entry(
	node,
	source: String,
	annotations: Array,
	kind: String,
	name: String,
) -> Dictionary:
	return {
		"kind": kind,
		"name": name,
		"annotations": annotations.duplicate(),
		"line": node.start_line,
		"start_offset": node.start_offset,
		"end_offset": node.end_offset,
		"source": source.substr(node.start_offset, node.end_offset - node.start_offset),
		"classification": CLASS_PRESERVED,
		"reasons": [],
	}


static func _parse_extends_after(tokens: Array, start_index: int) -> Dictionary:
	var extends_index := -1
	for index in range(start_index, tokens.size()):
		if tokens[index].type == Tokenizer.TOKEN_IDENTIFIER and str(tokens[index].text) == "extends":
			extends_index = index
			break
	if extends_index == -1 or extends_index + 1 >= tokens.size():
		return {"target": "", "is_path": false, "is_relative": false}
	var target_token = tokens[extends_index + 1]
	if target_token.type == Tokenizer.TOKEN_STRING:
		var target := _decode_string_token(target_token)
		return {
			"target": target,
			"is_path": true,
			"is_relative": not _is_absolute_resource_path(target),
		}
	var parts: Array[String] = []
	for index in range(extends_index + 1, tokens.size()):
		parts.append(str(tokens[index].text))
	return {"target": "".join(parts), "is_path": false, "is_relative": false}


static func _record_extends_declaration(
	node,
	source: String,
	extends_info: Dictionary,
	declarations: Array,
	script_features: Array,
	result: Dictionary,
) -> void:
	var target := str(extends_info.get("target", ""))
	if target.is_empty():
		return
	var declaration := _build_declaration_entry(node, source, [], "extends", target)
	if bool(extends_info.get("is_relative", false)):
		declaration["classification"] = CLASS_BLOCKED
		declaration["reasons"] = [_item(
			"relative_extends",
			"Relative extends path '%s' would resolve from a different folder after copy-on-adopt." % target
		)]
		script_features.append({
			"kind": "relative_extends",
			"name": target,
			"line": node.start_line,
			"classification": CLASS_BLOCKED,
			"reason": "relative_extends",
		})
		_add_item(result["blockers"], "relative_extends", declaration["reasons"][0]["message"])
	else:
		declaration["reasons"] = [_item(
			"extends_preserved_in_base_copy",
			"extends stays as the base class relationship in the copied base script."
		)]
	declarations.append(declaration)


static func _find_global_class_conflicts(class_name_value: String, script_path: String) -> Array:
	var conflicts: Array = []
	if class_name_value.is_empty() or not ProjectSettings.has_method("get_global_class_list"):
		return conflicts
	for entry in ProjectSettings.get_global_class_list():
		if not (entry is Dictionary):
			continue
		if str(entry.get("class", "")) != class_name_value:
			continue
		var path := str(entry.get("path", ""))
		if path != script_path and not path.is_empty():
			conflicts.append(path)
	conflicts.sort()
	return conflicts


static func _has_export_annotation(annotations: Array) -> bool:
	for annotation_name in annotations:
		if str(annotation_name) == "export" or str(annotation_name).begins_with("export_"):
			return true
	return false


static func _tokens_contain_text(tokens: Array, text: String) -> bool:
	for token in tokens:
		if str(token.text) == text:
			return true
	return false


static func _decode_string_token(token) -> String:
	var text := str(token.text)
	while text.begins_with("&") or text.begins_with("^"):
		text = text.substr(1)
	if (text.begins_with("r") or text.begins_with("R")) and text.length() >= 2 and (text[1] == "\"" or text[1] == "'"):
		text = text.substr(1)
	if text.begins_with("\"\"\"") and text.ends_with("\"\"\"") and text.length() >= 6:
		return text.substr(3, text.length() - 6)
	if text.begins_with("'''") and text.ends_with("'''") and text.length() >= 6:
		return text.substr(3, text.length() - 6)
	if text.length() >= 2 and ((text.begins_with("\"") and text.ends_with("\"")) or (text.begins_with("'") and text.ends_with("'"))):
		return text.substr(1, text.length() - 2)
	return text


static func _is_absolute_resource_path(path: String) -> bool:
	var value := str(path).strip_edges()
	if value.is_empty():
		return false
	return value.contains("://") or value.begins_with("/")


static func _find_super_calls(function_node, body_nodes: Array) -> Array:
	var result: Array = []
	var scan_nodes: Array = [function_node]
	scan_nodes.append_array(body_nodes)
	var seen := {}
	for node in scan_nodes:
		var tokens: Array = node.code_tokens
		for index in range(tokens.size()):
			var token = tokens[index]
			if token.type != Tokenizer.TOKEN_IDENTIFIER or str(token.text) != "super":
				continue
			var method_name := ""
			if index + 2 < tokens.size() and str(tokens[index + 1].text) == "." and tokens[index + 2].type == Tokenizer.TOKEN_IDENTIFIER:
				method_name = str(tokens[index + 2].text)
			var key := "%s:%d:%d" % [method_name, int(token.line), int(token.column)]
			if seen.has(key):
				continue
			seen[key] = true
			result.append({
				"method": method_name,
				"line": token.line,
				"column": token.column,
			})
	return result


static func _executable_statement_count(body_nodes: Array) -> int:
	var count := 0
	for node in body_nodes:
		if node.kind != "statement":
			continue
		if node.code_tokens.size() == 1 and str(node.code_tokens[0].text) == "pass":
			continue
		count += 1
	return count


static func _inline_function_body_tokens(rest: Array, keyword_index: int) -> Array:
	if rest.size() <= keyword_index + 2:
		return []
	var paren_depth := 0
	var colon_index := -1
	for index in range(keyword_index + 1, rest.size()):
		var text := str(rest[index].text)
		if text == "(":
			paren_depth += 1
		elif text == ")":
			paren_depth = max(0, paren_depth - 1)
		elif text == ":" and paren_depth == 0:
			colon_index = index
			break
	if colon_index == -1 or colon_index + 1 >= rest.size():
		return []
	return rest.slice(colon_index + 1)


static func _scan_project_references(script_path: String, scene_path: String) -> Array:
	var references: Array = []
	var normalized_scene := scene_path.simplify_path() if not scene_path.is_empty() else ""
	var directories: Array = ["res://"]
	while not directories.is_empty():
		var directory_path := str(directories.pop_back())
		var directory := DirAccess.open(directory_path)
		if directory == null:
			continue
		directory.list_dir_begin()
		var entry := directory.get_next()
		while entry != "":
			if entry == "." or entry == "..":
				entry = directory.get_next()
				continue
			if entry.begins_with("."):
				entry = directory.get_next()
				continue
			var base_path := directory_path if directory_path.ends_with("/") else directory_path + "/"
			var entry_path := base_path + entry
			if directory.current_is_dir():
				directories.append(entry_path)
			else:
				var extension := entry.get_extension().to_lower()
				if REFERENCE_EXTENSIONS.has(extension) and entry_path != script_path:
					var file := FileAccess.open(entry_path, FileAccess.READ)
					if file != null:
						var length := file.get_length()
						if length <= MAX_REFERENCE_FILE_BYTES:
							var text := file.get_as_text()
							file.close()
							var reference_lines := _reference_lines_in_text(
								text,
								extension,
								script_path,
								entry_path
							)
							for line in reference_lines:
								references.append({
									"path": entry_path,
									"line": int(line),
									"kind": _reference_kind(extension),
									"is_current_scene": normalized_scene == entry_path.simplify_path(),
								})
						else:
							file.close()
			entry = directory.get_next()
		directory.list_dir_end()
	references.sort_custom(func(a, b):
		if str(a["path"]) != str(b["path"]):
			return str(a["path"]) < str(b["path"])
		if int(a["line"]) != int(b["line"]):
			return int(a["line"]) < int(b["line"])
		return str(a["kind"]) < str(b["kind"])
	)
	return references


static func _reference_lines_in_text(
	text: String,
	extension: String,
	script_path: String,
	from_file_path: String,
) -> Array:
	var lines: Array = []
	if extension == "gd":
		var tokenizer = Tokenizer.new()
		var tokens: Array = tokenizer.tokenize(text)
		for token in tokens:
			if token.type != Tokenizer.TOKEN_STRING:
				continue
			if _reference_matches_script(
				_decode_string_token(token),
				script_path,
				from_file_path
			):
				lines.append(int(token.line))
		return lines
	var line_number := 0
	for raw_line in text.split("\n"):
		line_number += 1
		var stripped := raw_line.strip_edges()
		if stripped.begins_with(";") or stripped.begins_with("#"):
			continue
		for value in _extract_quoted_strings(raw_line):
			if _reference_matches_script(value, script_path, from_file_path):
				lines.append(line_number)
	return lines


static func _reference_matches_script(
	reference_path: String,
	script_path: String,
	from_file_path: String,
) -> bool:
	var value := str(reference_path).strip_edges()
	if value.is_empty():
		return false
	if value == script_path:
		return true
	if _is_absolute_resource_path(value):
		return false
	var base_dir := from_file_path.get_base_dir()
	if not base_dir.ends_with("/"):
		base_dir += "/"
	return (base_dir + value).simplify_path() == script_path


static func _extract_quoted_strings(line: String) -> Array:
	var values: Array = []
	var index := 0
	while index < line.length():
		var character := line[index]
		if character != "\"" and character != "'":
			index += 1
			continue
		var quote := character
		index += 1
		var value := ""
		while index < line.length():
			var next_character := line[index]
			if next_character == "\\" and index + 1 < line.length():
				value += line[index + 1]
				index += 2
				continue
			if next_character == quote:
				index += 1
				break
			value += next_character
			index += 1
		values.append(value)
	return values


static func _reference_kind(extension: String) -> String:
	match extension:
		"gd":
			return "script_reference"
		"tscn":
			return "scene_reference"
		"tres":
			return "resource_reference"
		_:
			return "project_reference"
