extends RefCounted
class_name ScriptSyncWorkflow

## Entry workflow for explicit Script -> Blocks synchronization (Phase 4E-4).
##
## prepare_sync() validates the managed workspace, reads the saved generated
## GDScript, and runs the read-only three-way comparison. It returns a status
## and the comparison result for a later import task to consume.
##
## It does not import blocks, write files, attach scripts, update baselines,
## or modify the visual serialization.

const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Store = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const ScriptSyncCompare = preload("res://addons/block_code/script_sync/script_sync_compare.gd")
const Converter = preload("res://addons/block_code/script_sync/gdscript_to_block_converter.gd")
const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const Coverage = preload("res://addons/block_code/script_sync/source_coverage.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const Types = preload("res://addons/block_code/types/types.gd")

const STATUS_NO_CHANGES := "no_changes"
const STATUS_READY_FOR_IMPORT := "ready_for_import"
const STATUS_VISUAL_ONLY_CHANGES := "visual_only_changes"
const STATUS_REQUIRES_REVIEW := "requires_review"
const STATUS_ALREADY_ALIGNED := "already_aligned"
const STATUS_NO_MANAGED_FUNCTIONS := "no_managed_functions"
const STATUS_ERROR := "error"


## Prepares synchronization from the saved generated GDScript.
##
## Arguments:
##   block_code_node        - BlockCode node in the edited scene.
##   scene_path             - Explicit scene path, or "" to resolve from node.
##   managed_function_names - Optional explicit managed custom method names.
##   managed_hook_names     - Optional explicit managed hook names.
##
## Returns:
##   {
##     "ok": bool,
##     "status": String,
##     "source": String,
##     "source_path": String,
##     "source_origin": "file" | "inline_snapshot" | "",
##     "plan": Dictionary,
##     "comparison": Dictionary,
##     "errors": Array,
##     "error_code": String,
##     "error_text": String,
##   }
static func prepare_sync(
	block_code_node,
	scene_path: String = "",
	managed_function_names: Array = [],
	managed_hook_names: Array = [],
) -> Dictionary:
	if block_code_node == null:
		return _error_result(
			"missing_block_code",
			"BlockCode node is missing."
		)
	var block_script = block_code_node.get("block_script")
	if block_script == null:
		return _error_result(
			"missing_block_script",
			"BlockScriptSerialization is missing."
		)
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _error_result(
			"missing_target",
			"BlockCode has no target parent node."
		)

	var plan: Dictionary = Planner.plan_for_node(target, block_script, scene_path)
	if not bool(plan.get("ok", false)):
		var plan_errors: Array = []
		for plan_error in plan.get("errors", []):
			plan_errors.append(_string_error("inheritance_plan_failed", str(plan_error)))
		if plan_errors.is_empty():
			plan_errors.append(_string_error(
				"inheritance_plan_failed",
				"Could not resolve the script inheritance plan."
			))
		return _error_result(
			"inheritance_plan_failed",
			str(plan_errors[0].get("message", "Could not resolve the script inheritance plan.")),
			plan_errors,
			{"plan": plan}
		)
	if bool(plan.get("legacy", false)):
		return _error_result(
			"legacy_not_supported",
			"Legacy block scripts do not have a saved generated script to synchronize.",
			[],
			{"plan": plan}
		)
	if bool(plan.get("unsaved", false)) or str(plan.get("source_id", "")).is_empty():
		return _error_result(
			"unsaved_scene",
			"The scene must be saved before synchronizing with GDScript.",
			[],
			{"plan": plan}
		)

	var generated_path := str(plan.get("generated_script_path", ""))
	if generated_path.is_empty():
		return _error_result(
			"missing_generated_path",
			"The generated script path could not be resolved.",
			[],
			{"plan": plan}
		)

	var source_result := _read_saved_source(block_script, plan, generated_path)
	if not bool(source_result.get("ok", false)):
		var source_result_copy := source_result.duplicate()
		source_result_copy["plan"] = plan
		return source_result_copy

	var saved_source := str(source_result.get("source", ""))
	var saved_header := Identity.parse_header(saved_source)
	var saved_version := int(saved_header.get("version", 0))
	if saved_version != 2:
		return _error_result(
			"unsupported_format_version",
			format_version_message(saved_version),
			[],
			{"plan": plan, "source_path": generated_path}
		)
	var ast_list = block_script.generate_ast_list()
	var context = Applier.build_generation_context(target, block_script, plan, ast_list)
	var comparison: Dictionary = ScriptSyncCompare.compare_with_workspace(
		saved_source,
		block_script,
		context,
		managed_function_names,
		managed_hook_names,
		ast_list,
	)
	if not bool(comparison.get("ok", false)):
		var comparison_errors: Array = []
		for comparison_error in comparison.get("errors", []):
			if comparison_error is Dictionary:
				comparison_errors.append(comparison_error.duplicate(true))
			else:
				comparison_errors.append(_string_error("comparison_failed", str(comparison_error)))
		if comparison_errors.is_empty():
			comparison_errors.append(_string_error(
				"comparison_failed",
				"Could not compare the saved script with the visual graph."
			))
		return _error_result(
			"comparison_failed",
			str(comparison_errors[0].get("message", "Comparison failed.")),
			comparison_errors,
			{
				"plan": plan,
				"comparison": comparison,
				"source": saved_source,
				"source_path": generated_path,
				"source_origin": str(source_result.get("source_origin", "")),
			}
		)

	var status := classify_status(comparison)
	return {
		"ok": true,
		"status": status,
		"source": saved_source,
		"source_path": generated_path,
		"source_origin": str(source_result.get("source_origin", "")),
		"plan": plan,
		"comparison": comparison,
		"errors": [],
		"error_code": "",
		"error_text": "",
	}


## Maps a comparison summary to a workflow status for the entry point.
static func classify_status(comparison: Dictionary) -> String:
	var summary: Dictionary = comparison.get("summary", {})
	if int(summary.get("total_functions", 0)) == 0:
		return STATUS_NO_MANAGED_FUNCTIONS
	if int(summary.get("conflict_count", 0)) > 0:
		return STATUS_REQUIRES_REVIEW
	var script_change_count := (
		int(summary.get("script_only_changed_count", 0))
		+ int(summary.get("script_only_added_count", 0))
		+ int(summary.get("script_only_removed_count", 0))
	)
	if script_change_count > 0:
		return STATUS_READY_FOR_IMPORT
	var visual_change_count := (
		int(summary.get("visual_only_changed_count", 0))
		+ int(summary.get("visual_only_added_count", 0))
		+ int(summary.get("visual_only_removed_count", 0))
	)
	if visual_change_count > 0:
		return STATUS_VISUAL_ONLY_CHANGES
	if (
		int(summary.get("converged_count", 0)) > 0
		or int(summary.get("removed_both_count", 0)) > 0
	):
		return STATUS_ALREADY_ALIGNED
	return STATUS_NO_CHANGES


## Returns a plain message for a generated file with a version that Sync does
## not support. Version 1 lists the exact steps to regenerate the file as v2.
static func format_version_message(version: int) -> String:
	if version == 1:
		return (
			"This generated script is format version 1. Sync from GDScript needs format version 2.\n"
			+ "To regenerate it as format version 2:\n"
			+ "1. Back up the generated file. FlowBlocks also keeps a backup before it replaces the file.\n"
			+ "2. Edit or move one block and save the scene. FlowBlocks rewrites the generated file as format version 2.\n"
			+ "3. If the first line still says '# @flowblocks-generated v1' after saving, the file extends an adopted base from the experimental adoption flow. Copy the logic you need, remove the BlockCode node and both generated files, then add FlowBlocks again so a format version 2 file is created.\n"
			+ "4. Click Sync from GDScript."
		)
	return (
		"Sync from GDScript needs format version 2, but this generated script is format version %d."
		% version
	)


static func _read_saved_source(
	block_script,
	plan: Dictionary,
	generated_path: String,
) -> Dictionary:
	var file_info: Dictionary = Store.read(generated_path)
	if bool(file_info.get("exists", false)):
		if (
			not bool(file_info.get("is_generated", false))
			or not bool(file_info.get("valid_header", false))
			or not bool(file_info.get("supported", false))
		):
			return _error_result(
				"invalid_generated_file",
				"The saved generated script is invalid: %s" % generated_path
			)
		var expected_source_id := str(plan.get("source_id", ""))
		if (
			not expected_source_id.is_empty()
			and str(file_info.get("source_id", "")) != expected_source_id
		):
			return _error_result(
				"source_id_mismatch",
				"The saved generated script belongs to a different source: %s" % generated_path
			)
		return {
			"ok": true,
			"source": str(file_info.get("source", "")),
			"source_origin": "file",
		}

	var inline_source := str(block_script.get("generated_script"))
	var parsed := Identity.parse_header(inline_source)
	var expected_id := str(plan.get("source_id", ""))
	if (
		not bool(parsed.get("is_generated", false))
		or not bool(parsed.get("valid", false))
		or not bool(parsed.get("supported", false))
		or not bool(parsed.get("body_hash_matches", false))
		or not bool(parsed.get("header_hash_matches", false))
	):
		return _error_result(
			"missing_generated_file",
			"The saved generated script file is missing: %s" % generated_path
		)
	if not expected_id.is_empty() and str(parsed.get("source_id", "")) != expected_id:
		return _error_result(
			"source_id_mismatch",
			"The inline generated snapshot belongs to a different source."
		)
	return {
		"ok": true,
		"source": inline_source,
		"source_origin": "inline_snapshot",
	}


static func _error_result(
	code: String,
	message: String,
	errors: Array = [],
	extra: Dictionary = {},
) -> Dictionary:
	var result := {
		"ok": false,
		"status": STATUS_ERROR,
		"source": "",
		"source_path": "",
		"source_origin": "",
		"plan": {},
		"comparison": {},
		"errors": [],
		"error_code": code,
		"error_text": message,
	}
	for key in extra.keys():
		result[key] = extra[key]
	if errors.is_empty():
		result["errors"] = [_string_error(code, message)]
	else:
		result["errors"] = errors
	return result


static func _string_error(code: String, message: String) -> Dictionary:
	return {
		"code": code,
		"message": message,
		"severity": "error",
		"category": "sync",
	}


## Builds a new visual AST list from the saved generated GDScript.
##
## This function is read-only. It runs prepare_sync(), converts every managed
## function body with the Phase 4D converter, and validates the resulting
## source with the normal coexistence generator. It does not write files or
## change the block script. Apply the returned ast_list with
## apply_sync_commit().
static func apply_sync(
	block_code_node,
	scene_path: String = "",
	options: Dictionary = {},
) -> Dictionary:
	var managed_root := str(options.get("managed_root", Identity.GENERATED_ROOT))
	var generated_path_override := str(options.get("generated_path_override", ""))
	if block_code_node == null:
		return _apply_error("missing_block_code", "BlockCode node is missing.")
	var block_script = block_code_node.get("block_script")
	if block_script == null:
		return _apply_error("missing_block_script", "BlockScriptSerialization is missing.")
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _apply_error("missing_target", "BlockCode has no target parent node.")
	if block_script.has_method("initialize"):
		block_script.initialize()

	var ast_list = block_script.generate_ast_list()
	var names := _managed_names(block_script, ast_list)
	var prepare := prepare_sync(
		block_code_node, scene_path, names["methods"], names["hooks"]
	)
	if not bool(prepare.get("ok", false)):
		return _apply_error(
			str(prepare.get("error_code", "prepare_failed")),
			str(prepare.get("error_text", "Could not prepare synchronization.")),
			prepare.get("errors", []),
			{"prepare": prepare}
		)
	var source := str(prepare.get("source", ""))
	var parsed := Identity.parse_header(source)
	var format_version := int(parsed.get("version", 0))
	if format_version != 2:
		return _apply_error(
			"unsupported_format_version",
			format_version_message(format_version),
			[],
			{"prepare": prepare}
		)
	var status := str(prepare.get("status", ""))
	if status == STATUS_REQUIRES_REVIEW:
		return _apply_error(
			"conflict",
			"The generated script and the blocks contain conflicting changes. Resolve them before syncing.",
			[],
			{"prepare": prepare}
		)
	if status == STATUS_VISUAL_ONLY_CHANGES:
		return _apply_error(
			"visual_changes_pending",
			"The blocks contain changes that are not in the generated script. Save the blocks before syncing from GDScript.",
			[],
			{"prepare": prepare}
		)
	if status == STATUS_NO_MANAGED_FUNCTIONS:
		return _apply_error(
			"no_managed_functions",
			"The generated script has no managed FlowBlocks functions.",
			[],
			{"prepare": prepare}
		)
	if status != STATUS_READY_FOR_IMPORT and status != STATUS_NO_CHANGES and status != STATUS_ALREADY_ALIGNED:
		return _apply_error(
			"unsupported_sync_status",
			"The generated script cannot be applied in status: %s" % status,
			[],
			{"prepare": prepare}
		)

	var split_options := {
		"managed_variables": _managed_variable_names(block_script),
		"managed_function_names": names["methods"],
		"managed_hook_names": names["hooks"],
	}
	var split: Dictionary = Splitter.split(source, split_options)
	if not split.get("errors", []).is_empty():
		return _apply_error(
			"syntax_error",
			"The generated script has a syntax error: %s" % str(split["errors"][0].get("message", "parse error")),
			split["errors"].duplicate(true),
			{"prepare": prepare}
		)
	var coverage: Dictionary = Coverage.analyze(source, split)
	if not bool(coverage.get("complete", false)):
		var coverage_errors: Array = coverage.get("errors", []).duplicate(true)
		var coverage_message := "The generated script could not be fully analyzed."
		if not coverage_errors.is_empty():
			coverage_message = str(coverage_errors[0].get("message", coverage_message))
		return _apply_error(
			"coverage_failed",
			coverage_message,
			coverage_errors,
			{"prepare": prepare, "coverage": coverage}
		)

	var unrecognized: Array = []
	for region in split.get("unmanaged_regions", []):
		var text := str(region.get("raw_text", ""))
		var member_names: Array = _member_names(text)
		if member_names.is_empty():
			member_names.append(_member_name(text))
		for member_name in member_names:
			unrecognized.append({
				"name": str(member_name),
				"source": text,
			})
	if not unrecognized.is_empty():
		var member_names: Array[String] = []
		for member in unrecognized:
			member_names.append(str(member.get("name", "")))
		return _apply_error(
			"unrecognized_members",
			"The generated script contains members the blocks do not own: %s" % ", ".join(member_names),
			[],
			{
				"prepare": prepare,
				"unrecognized_members": unrecognized,
			}
		)

	var conversion_context := {
		"node_class": _node_class(target, block_script),
		"managed_variables": block_script.variables.duplicate(),
		"available_block_definitions": _available_definitions(block_script),
	}
	var existing_positions := _entry_positions(block_script)
	var segments_by_name := {}
	for segment in split.get("managed_functions", []):
		var segment_name := str(segment.get("name", ""))
		if not segments_by_name.has(segment_name):
			segments_by_name[segment_name] = segment

	var expected_descriptors: Array = []
	var expected_by_name := {}
	var entry_asts: Array = ast_list.get_top_level_nodes_of_type(Types.BlockType.ENTRY)
	for entry_ast in entry_asts:
		var descriptor := _descriptor_for_entry_root(entry_ast.root)
		if descriptor.is_empty():
			continue
		expected_descriptors.append(descriptor)
		expected_by_name[str(descriptor["function_name"])] = descriptor
		if not segments_by_name.has(str(descriptor["function_name"])):
			return _apply_error(
				"managed_function_missing",
				"Managed function '%s' is missing from the generated script." % str(descriptor["function_name"]),
				[],
				{"prepare": prepare}
			)

	var counts := {"matched_blocks": 0, "raw_code_blocks": 0}
	var new_ast_list := ASTList.new()
	var index := 0
	for segment in split.get("managed_functions", []):
		var function_name := str(segment.get("name", ""))
		var descriptor: Dictionary = expected_by_name.get(function_name, {})
		if descriptor.is_empty():
			descriptor = _descriptor_for_managed_segment(segment)
		if descriptor.is_empty():
			return _apply_error(
				"unsupported_managed_function",
				"Managed function '%s' cannot be mapped to a block entry." % function_name,
				[],
				{"prepare": prepare}
			)
		var body := _function_body(segment, descriptor)
		var children: Array = []
		if not body.strip_edges().is_empty():
			var conversion = Converter.convert(body, conversion_context)
			if not conversion.is_ok():
				var conversion_errors: Array = conversion.errors.duplicate(true)
				var conversion_message := "Could not convert function '%s'." % function_name
				if not conversion_errors.is_empty():
					conversion_message = "%s: %s" % [
						conversion_message,
						str(conversion_errors[0].get("message", "conversion error")),
					]
				return _apply_error(
					"conversion_failed",
					conversion_message,
					conversion_errors,
					{"prepare": prepare}
				)
			children = conversion.nodes.duplicate()
			for child in children:
				_normalise_raw_nodes(child)
				_count_nodes(child, counts)
		var root_node := BlockAST.ASTNode.new()
		root_node.data = _entry_definition_for_descriptor(descriptor, block_script)
		if str(descriptor.get("kind", "")) == "method":
			root_node.arguments = {"method_name": str(descriptor.get("method_name", ""))}
		root_node.children = children
		var ast := BlockAST.new()
		ast.root = root_node
		var key := str(descriptor.get("key", ""))
		var position: Vector2 = existing_positions.get(key, Vector2(0, 200 * index))
		new_ast_list.append(ast, position)
		index += 1

	var preview: Dictionary = Applier.generate_for_block_code(
		block_code_node,
		block_script,
		new_ast_list,
		scene_path,
		managed_root,
		generated_path_override,
		false
	)
	if not bool(preview.get("ok", false)):
		return _apply_error(
			str(preview.get("error_code", "generation_failed")),
			str(preview.get("error_text", "Could not generate the script for the synchronized blocks.")),
			preview.get("errors", []),
			{"prepare": prepare, "preview": preview}
		)

	return {
		"ok": true,
		"status": status,
		"source": source,
		"source_path": str(prepare.get("source_path", "")),
		"source_origin": str(prepare.get("source_origin", "")),
		"ast_list": new_ast_list,
		"matched_blocks": int(counts["matched_blocks"]),
		"raw_code_blocks": int(counts["raw_code_blocks"]),
		"unrecognized_members": [],
		"errors": [],
		"error_code": "",
		"error_text": "",
		"prepare": prepare,
		"generated_source": str(preview.get("source", "")),
		"plan": preview.get("plan", {}),
	}


## Applies a sync result as one undoable editor action.
##
## It re-runs apply_sync(), then commits the new AST list through the normal
## coexistence commit pipeline with overwrite confirmation and backup of a
## hand-edited generated file. Undo restores the previous block data and the
## previous generated file contents.
static func apply_sync_commit(
	block_code_node,
	scene_path: String = "",
	undo_redo = null,
	options: Dictionary = {},
) -> Dictionary:
	var managed_root := str(options.get("managed_root", Identity.GENERATED_ROOT))
	var generated_path_override := str(options.get("generated_path_override", ""))
	var sync_result: Dictionary = apply_sync(block_code_node, scene_path, options)
	if not bool(sync_result.get("ok", false)):
		return sync_result
	var block_script = block_code_node.get("block_script")
	var generated_path := str(sync_result.get("source_path", ""))
	var existing: Dictionary = Store.read(generated_path)
	if bool(options.get("require_confirmation", false)) and bool(existing.get("user_modified", false)) and not bool(options.get("confirmed", false)):
		var refused := _apply_error(
			"needs_confirmation",
			"The generated script contains manual edits. Confirm to replace it and keep a backup.",
			[],
			{"sync": sync_result}
		)
		refused["needs_confirmation"] = true
		return refused
	var commit: Dictionary = Applier.commit_editor_with_undo(
		block_code_node,
		block_script,
		sync_result["ast_list"],
		scene_path,
		undo_redo,
		true,
		managed_root,
		generated_path_override,
		false
	)
	if not bool(commit.get("ok", false)):
		var failed := _apply_error(
			str(commit.get("error_code", "commit_failed")),
			str(commit.get("error_text", "Could not apply the synchronized blocks.")),
			commit.get("errors", []),
			{"sync": sync_result, "commit": commit}
		)
		failed["needs_confirmation"] = bool(commit.get("needs_confirmation", false))
		return failed
	commit["sync"] = sync_result
	commit["matched_blocks"] = int(sync_result.get("matched_blocks", 0))
	commit["raw_code_blocks"] = int(sync_result.get("raw_code_blocks", 0))
	commit["unrecognized_members"] = sync_result.get("unrecognized_members", [])
	commit["ast_list"] = sync_result["ast_list"]
	return commit


static func _apply_error(
	code: String,
	message: String,
	errors: Array = [],
	extra: Dictionary = {},
) -> Dictionary:
	var result := {
		"ok": false,
		"status": STATUS_ERROR,
		"source": "",
		"source_path": "",
		"source_origin": "",
		"ast_list": null,
		"matched_blocks": 0,
		"raw_code_blocks": 0,
		"unrecognized_members": [],
		"errors": [],
		"error_code": code,
		"error_text": message,
		"needs_confirmation": false,
	}
	for key in extra.keys():
		result[key] = extra[key]
	if errors.is_empty():
		result["errors"] = [_string_error(code, message)]
	else:
		result["errors"] = errors
	return result


static func _managed_names(block_script, ast_list) -> Dictionary:
	var hooks: Array = []
	var methods: Array = []
	var entry_asts: Array = ast_list.get_top_level_nodes_of_type(Types.BlockType.ENTRY)
	for entry_ast in entry_asts:
		var descriptor := _descriptor_for_entry_root(entry_ast.root)
		if descriptor.is_empty():
			continue
		if str(descriptor.get("kind", "")) == "method":
			_append_unique(methods, str(descriptor.get("method_name", "")))
		else:
			_append_unique(hooks, str(descriptor.get("function_name", "")))
	for baseline in block_script.managed_function_baselines:
		var baseline_name := str(baseline.function_name)
		if str(baseline.section_id).begins_with("hook:"):
			_append_unique(hooks, baseline_name)
		else:
			_append_unique(methods, baseline_name)
	return {"hooks": hooks, "methods": methods}


static func _managed_variable_names(block_script) -> Array:
	var names: Array = []
	for variable in block_script.variables:
		if variable == null:
			continue
		_append_unique(names, str(variable.var_name))
	return names


static func _available_definitions(block_script) -> Array:
	var definitions: Array = []
	if block_script.has_method("get_available_blocks"):
		definitions.append_array(block_script.get_available_blocks())
	if not block_script.variables.is_empty():
		definitions.append_array(
			BlocksCatalog.get_variable_block_definitions(block_script.variables)
		)
	return definitions


static func _node_class(target: Node, block_script) -> String:
	var inherits := str(block_script.get("script_inherits"))
	var native_class := inherits
	if not ClassDB.class_exists(native_class):
		native_class = target.get_class()
	var script = target.get_script()
	while script != null:
		if script.has_method("get_instance_base_type"):
			var base_type := str(script.get_instance_base_type())
			if not base_type.is_empty() and ClassDB.class_exists(base_type):
				return base_type
		if script.has_method("get_base_script"):
			script = script.get_base_script()
		else:
			script = null
	return native_class


static func _descriptor_for_entry_root(root) -> Dictionary:
	if root == null or root.data == null:
		return {}
	var block_name := str(root.data.name)
	match block_name:
		"ready":
			return {
				"kind": "ready",
				"function_name": "_ready_blocks",
				"user_hook": "_flowblocks_on_ready",
				"key": "entry:ready",
			}
		"process":
			return {
				"kind": "process",
				"function_name": "_process_blocks",
				"user_hook": "_flowblocks_on_process",
				"key": "entry:process",
			}
		"physics_process":
			return {
				"kind": "physics_process",
				"function_name": "_physics_process_blocks",
				"user_hook": "_flowblocks_on_physics_process",
				"key": "entry:physics_process",
			}
	var signal_name := str(root.data.get("signal_name"))
	if not signal_name.is_empty():
		return {
			"kind": "signal",
			"signal_name": signal_name,
			"function_name": "_%s_blocks" % signal_name,
			"user_hook": "_flowblocks_on_%s" % signal_name,
			"key": "signal:%s" % signal_name,
		}
	if block_name == "define_method":
		var method_name := _raw_method_name(root.arguments.get("method_name", ""))
		if method_name.is_empty():
			return {}
		return {
			"kind": "method",
			"method_name": method_name,
			"function_name": method_name,
			"key": "method:%s" % method_name,
		}
	return {}


static func _descriptor_for_managed_segment(segment: Dictionary) -> Dictionary:
	var function_name := str(segment.get("name", ""))
	var section_id := str(segment.get("section_id", ""))
	if section_id.begins_with("method:"):
		return {
			"kind": "method",
			"method_name": function_name,
			"function_name": function_name,
			"key": "method:%s" % function_name,
		}
	match function_name:
		"_ready_blocks":
			return _descriptor_for_entry_root_name("ready")
		"_process_blocks":
			return _descriptor_for_entry_root_name("process")
		"_physics_process_blocks":
			return _descriptor_for_entry_root_name("physics_process")
	if function_name.begins_with("_") and function_name.ends_with("_blocks"):
		var signal_name := function_name.substr(1, function_name.length() - 8)
		if not signal_name.is_empty():
			return {
				"kind": "signal",
				"signal_name": signal_name,
				"function_name": function_name,
				"user_hook": "_flowblocks_on_%s" % signal_name,
				"key": "signal:%s" % signal_name,
			}
	return {}


static func _descriptor_for_entry_root_name(entry_name: String) -> Dictionary:
	var definition = BlocksCatalog.get_block(StringName(entry_name))
	if definition == null:
		return {}
	var root := BlockAST.ASTNode.new()
	root.data = definition
	return _descriptor_for_entry_root(root)


static func _entry_definition_for_descriptor(descriptor: Dictionary, block_script):
	var kind := str(descriptor.get("kind", ""))
	match kind:
		"ready":
			return BlocksCatalog.get_block(&"ready")
		"process":
			return BlocksCatalog.get_block(&"process")
		"physics_process":
			return BlocksCatalog.get_block(&"physics_process")
		"method":
			return BlocksCatalog.get_block(&"define_method")
		"signal":
			var signal_name := str(descriptor.get("signal_name", ""))
			for definition in _available_definitions(block_script):
				if definition != null and str(definition.get("signal_name")) == signal_name:
					return definition
			var synthetic := BlockDefinition.new()
			synthetic.name = StringName("signal_%s" % signal_name)
			synthetic.type = Types.BlockType.ENTRY
			synthetic.category = "Lifecycle"
			synthetic.display_template = "when %s is emitted" % signal_name
			synthetic.code_template = "func _on_%s():" % signal_name
			synthetic.signal_name = signal_name
			return synthetic
	return null


static func _function_body(segment: Dictionary, descriptor: Dictionary) -> String:
	var body := str(segment.get("body_raw_text", ""))
	if body.is_empty():
		return ""
	var lines: Array = Array(body.split("\n"))
	if str(descriptor.get("kind", "")) != "method":
		var user_hook := str(descriptor.get("user_hook", ""))
		if lines.size() >= 2:
			var first := str(lines[0]).strip_edges()
			var second := str(lines[1]).strip_edges()
			if first == 'if has_method("%s"):' % user_hook and second.begins_with('call("%s"' % user_hook):
				lines = lines.slice(2)
	var has_content := false
	var pass_only := true
	for line in lines:
		var stripped := str(line).strip_edges()
		if stripped.is_empty():
			continue
		has_content = true
		if stripped != "pass":
			pass_only = false
	if not has_content or pass_only:
		return ""
	return _dedent_lines(lines)


static func _dedent_lines(lines: Array) -> String:
	var common := ""
	var has_common := false
	for line in lines:
		var text := str(line)
		if text.strip_edges().is_empty():
			continue
		var leading := _leading_whitespace(text)
		if not has_common:
			common = leading
			has_common = true
		else:
			var limit := mini(common.length(), leading.length())
			var prefix_end := 0
			while prefix_end < limit and common[prefix_end] == leading[prefix_end]:
				prefix_end += 1
			common = common.substr(0, prefix_end)
	var output: Array = []
	for line in lines:
		var text := str(line)
		if common.is_empty():
			output.append(text)
		elif text.strip_edges().is_empty():
			output.append(text.substr(mini(common.length(), text.length())))
		elif text.begins_with(common):
			output.append(text.substr(common.length()))
		else:
			output.append(text)
	return "\n".join(output)


static func _leading_whitespace(text: String) -> String:
	var index := 0
	while index < text.length() and (text[index] == " " or text[index] == "\t"):
		index += 1
	return text.substr(0, index)


static func _normalise_raw_nodes(node) -> void:
	if node == null:
		return
	if RawCode.is_raw_code_definition(node.data):
		var raw := str(node.raw_code)
		if raw.ends_with("\r\n"):
			node.raw_code = raw.substr(0, raw.length() - 2)
		elif raw.ends_with("\n") or raw.ends_with("\r"):
			node.raw_code = raw.substr(0, raw.length() - 1)
	for child in node.children:
		_normalise_raw_nodes(child)


static func _count_nodes(node, counts: Dictionary) -> void:
	if node == null:
		return
	if RawCode.is_raw_code_definition(node.data):
		counts["raw_code_blocks"] = int(counts["raw_code_blocks"]) + 1
	else:
		counts["matched_blocks"] = int(counts["matched_blocks"]) + 1
	for child in node.children:
		_count_nodes(child, counts)


static func _entry_positions(block_script) -> Dictionary:
	var positions := {}
	var trees = block_script.get("block_serialization_trees")
	if not (trees is Array):
		return positions
	for tree in trees:
		if tree == null or tree.root == null:
			continue
		var root = tree.root
		var key := ""
		if RawCode.is_raw_code_name(str(root.name)):
			continue
		if str(root.name) == "define_method":
			var method_name := _raw_method_name(root.arguments.get("method_name", ""))
			if not method_name.is_empty():
				key = "method:%s" % method_name
		else:
			var signal_name := ""
			var definition = block_script.get_block_definition(str(root.name), {})
			if definition != null:
				signal_name = str(definition.get("signal_name"))
			if not signal_name.is_empty():
				key = "signal:%s" % signal_name
			else:
				key = "entry:%s" % str(root.name)
		if not key.is_empty() and not positions.has(key):
			positions[key] = tree.canvas_position
	return positions


static func _member_names(text: String) -> Array:
	var names: Array = []
	for raw_line in text.split("\n"):
		var line := str(raw_line)
		if line.is_empty() or line.begins_with(" ") or line.begins_with("\t") or line.begins_with("#"):
			continue
		var name := _member_name(line)
		if not name.is_empty() and not names.has(name):
			names.append(name)
	return names


static func _member_name(text: String) -> String:
	for raw_line in text.split("\n"):
		var line := str(raw_line).strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		if line.begins_with("func "):
			var rest := line.substr(5).strip_edges()
			var paren := rest.find("(")
			return rest.substr(0, paren).strip_edges() if paren > 0 else rest
		if line.begins_with("var ") or line.begins_with("const ") or line.begins_with("class "):
			var parts := line.split(" ", false)
			if parts.size() >= 2:
				return str(parts[1]).split(":")[0].split("=")[0].strip_edges()
		return line.substr(0, 60)
	return "(comment)"


static func _raw_method_name(value) -> String:
	var raw := str(value).strip_edges()
	if raw.length() >= 2 and (
		(raw.begins_with("\"") and raw.ends_with("\""))
		or (raw.begins_with("'") and raw.ends_with("'"))
	):
		raw = raw.substr(1, raw.length() - 2)
	return raw


static func _append_unique(array: Array, value: String) -> void:
	if value.is_empty() or array.has(value):
		return
	array.append(value)
