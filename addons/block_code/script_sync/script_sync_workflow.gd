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
