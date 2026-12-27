extends RefCounted
class_name ScriptSyncCompare

## Three-way, per-managed-function comparison for Phase 4E-3.
##
## Compares:
##   B (baseline) - last synchronized function source stored on block_script
##   S (script)   - current saved GDScript source
##   V (visual)   - function source generated in memory from the workspace
##
## The comparison is read-only. It does not write files, attach scripts,
## replace baselines, or change the visual serialization.

const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Generator = preload("res://addons/block_code/code_generation/script_generator.gd")
const LegacyFormat = preload("res://addons/block_code/script_sync/legacy_generated_format.gd")

const CLASS_UNCHANGED := "unchanged"
const CLASS_SCRIPT_ONLY_CHANGED := "script_only_changed"
const CLASS_VISUAL_ONLY_CHANGED := "visual_only_changed"
const CLASS_CONVERGED := "converged"
const CLASS_CONFLICT := "conflict"
const CLASS_SCRIPT_ONLY_ADDED := "script_only_added"
const CLASS_VISUAL_ONLY_ADDED := "visual_only_added"
const CLASS_SCRIPT_ONLY_REMOVED := "script_only_removed"
const CLASS_VISUAL_ONLY_REMOVED := "visual_only_removed"
const CLASS_REMOVED_BOTH := "removed_both"

const ALL_CLASSIFICATIONS := [
	CLASS_UNCHANGED,
	CLASS_SCRIPT_ONLY_CHANGED,
	CLASS_VISUAL_ONLY_CHANGED,
	CLASS_CONVERGED,
	CLASS_CONFLICT,
	CLASS_SCRIPT_ONLY_ADDED,
	CLASS_VISUAL_ONLY_ADDED,
	CLASS_SCRIPT_ONLY_REMOVED,
	CLASS_VISUAL_ONLY_REMOVED,
	CLASS_REMOVED_BOTH,
]


## Generates the visual-side source in memory only.
##
## This calls the existing coexistence generator with the current AST list and
## generation context. It does not write files, attach scripts, or change
## block_script or its serialization trees.
##
## Returns:
##   { "ok": bool, "source": String, "errors": Array }
static func generate_visual_source(
	block_script,
	context,
	ast_list = null,
) -> Dictionary:
	if block_script == null:
		return {
			"ok": false,
			"source": "",
			"errors": [_error("missing_block_script", "BlockScriptSerialization is missing.")],
		}
	if context == null:
		return {
			"ok": false,
			"source": "",
			"errors": [_error("missing_context", "ScriptGenerationContext is missing.")],
		}
	var source_ast_list = ast_list
	if source_ast_list == null:
		source_ast_list = block_script.generate_ast_list()
	var generation = Generator.generate_coexistence_script(source_ast_list, block_script, context)
	if generation.has_errors():
		return {
			"ok": false,
			"source": "",
			"errors": generation.errors.duplicate(true),
		}
	return {
		"ok": true,
		"source": str(generation.source),
		"errors": [],
	}


## Generates the visual source read-only and compares it with the saved script.
##
## Returns the same result structure as compare(). If visual generation fails,
## the result has ok = false and no function classifications.
static func compare_with_workspace(
	gdscript_source: String,
	block_script,
	context,
	managed_function_names: Array = [],
	managed_hook_names: Array = [],
	ast_list = null,
) -> Dictionary:
	var visual := generate_visual_source(block_script, context, ast_list)
	if not bool(visual.get("ok", false)):
		return {
			"ok": false,
			"functions": {},
			"function_order": [],
			"summary": _empty_summary(),
			"diagnostics": [],
			"errors": visual.get("errors", []).duplicate(true),
		}
	return compare(
		gdscript_source,
		str(visual.get("source", "")),
		block_script,
		managed_function_names,
		managed_hook_names,
	)


## Compares baseline, current script, and visual sources per managed function.
##
## Arguments:
##   gdscript_source        - Current saved GDScript source (S).
##   visual_source          - Source generated from the visual workspace (V).
##   block_script           - BlockScriptSerialization holding baselines (B).
##   managed_function_names - Explicitly managed custom method names.
##   managed_hook_names     - Explicitly managed hook names.
##
## Returns:
##   {
##     "ok": bool,
##     "functions": { function_name: entry },
##     "function_order": Array[String],
##     "summary": Dictionary,
##     "diagnostics": Array,
##     "errors": Array,
##   }
##
## Each function entry contains:
##   function_name, section_id, classification,
##   baseline_source, baseline_hash, baseline_stored_hash,
##   script_source, script_hash, visual_source, visual_hash,
##   present_in_baseline, present_in_script, present_in_visual,
##   diagnostics
static func compare(
	gdscript_source: String,
	visual_source: String,
	block_script,
	managed_function_names: Array = [],
	managed_hook_names: Array = [],
) -> Dictionary:
	if block_script == null:
		return {
			"ok": false,
			"functions": {},
			"function_order": [],
			"summary": _empty_summary(),
			"diagnostics": [],
			"errors": [_error("missing_block_script", "BlockScriptSerialization is missing.")],
		}

	var effective_function_names := managed_function_names.duplicate()
	var effective_hook_names := managed_hook_names.duplicate()
	if effective_function_names.is_empty() and effective_hook_names.is_empty():
		for baseline in block_script.managed_function_baselines:
			if str(baseline.section_id).begins_with("hook:"):
				effective_hook_names.append(str(baseline.function_name))
			else:
				effective_function_names.append(str(baseline.function_name))

	var split_options := {
		"managed_function_names": effective_function_names,
		"managed_hook_names": effective_hook_names,
	}
	var script_split := Splitter.split(gdscript_source, split_options)
	var visual_split := Splitter.split(visual_source, split_options)

	var diagnostics: Array = []
	for parse_error in script_split.get("errors", []):
		diagnostics.append(_diagnostic(
			"script_parse_error",
			str(parse_error.get("message", "The saved script has a parse error.")),
			"warning"
		))
	for parse_error in visual_split.get("errors", []):
		diagnostics.append(_diagnostic(
			"visual_parse_error",
			str(parse_error.get("message", "The visual source has a parse error.")),
			"warning"
		))

	var script_map := _managed_map(script_split)
	var visual_map := _managed_map(visual_split)
	var baseline_entries := _ordered_baselines(block_script)
	var baseline_map := {}
	var baseline_order: Array = []
	for baseline in baseline_entries:
		var baseline_name := str(baseline.function_name)
		if baseline_name.is_empty() or baseline_map.has(baseline_name):
			continue
		baseline_map[baseline_name] = baseline
		baseline_order.append(baseline_name)

	var function_order: Array = []
	var seen := {}
	for name in baseline_order:
		if not seen.has(name):
			seen[name] = true
			function_order.append(name)
	for name in _managed_order(script_split):
		if not seen.has(name):
			seen[name] = true
			function_order.append(name)
	for name in _managed_order(visual_split):
		if not seen.has(name):
			seen[name] = true
			function_order.append(name)

	var functions := {}
	for function_name in function_order:
		functions[function_name] = _classify_function(
			function_name,
			baseline_map.get(function_name),
			script_map.get(function_name),
			visual_map.get(function_name),
		)

	var summary := _build_summary(functions)
	return {
		"ok": true,
		"functions": functions,
		"function_order": function_order,
		"summary": summary,
		"diagnostics": diagnostics,
		"errors": [],
	}


static func _classify_function(
	function_name: String,
	baseline,
	script_entry,
	visual_entry,
) -> Dictionary:
	var has_baseline: bool = baseline != null
	var has_script: bool = script_entry != null
	var has_visual: bool = visual_entry != null

	var baseline_source := str(baseline.source) if has_baseline else ""
	var baseline_stored_hash := str(baseline.body_hash) if has_baseline else ""
	var legacy_artifacts: Dictionary = {}
	if has_baseline:
		legacy_artifacts = LegacyFormat.collect_legacy_artifacts(baseline_source)
	var baseline_hash := _comparison_hash(baseline_source, legacy_artifacts) if has_baseline else ""
	var baseline_raw_hash := Identity.compute_body_hash(baseline_source) if has_baseline else ""
	var script_source := str(script_entry.get("source", "")) if has_script else ""
	var script_hash := _comparison_hash(script_source, legacy_artifacts) if has_script else ""
	var visual_source := str(visual_entry.get("source", "")) if has_visual else ""
	var visual_hash := _comparison_hash(visual_source, legacy_artifacts) if has_visual else ""

	var section_id := ""
	if has_script:
		section_id = str(script_entry.get("section_id", ""))
	if section_id.is_empty() and has_visual:
		section_id = str(visual_entry.get("section_id", ""))
	if section_id.is_empty() and has_baseline:
		section_id = str(baseline.section_id)

	var diagnostics: Array = []
	var classification := CLASS_UNCHANGED

	if not has_baseline:
		diagnostics.append(_diagnostic(
			"baseline_missing",
			"No stored baseline exists for this managed function.",
			"warning"
		))
	else:
		if baseline_stored_hash.is_empty() or (
			baseline_stored_hash != baseline_hash
			and baseline_stored_hash != baseline_raw_hash
		):
			diagnostics.append(_diagnostic(
				"baseline_stale",
				"The stored baseline hash does not match the baseline source.",
				"warning"
			))

	if has_baseline:
		if has_script and has_visual:
			var script_matches_baseline := script_hash == baseline_hash
			var visual_matches_baseline := visual_hash == baseline_hash
			if script_matches_baseline and visual_matches_baseline:
				classification = CLASS_UNCHANGED
			elif not script_matches_baseline and visual_matches_baseline:
				classification = CLASS_SCRIPT_ONLY_CHANGED
			elif script_matches_baseline and not visual_matches_baseline:
				classification = CLASS_VISUAL_ONLY_CHANGED
			elif script_hash == visual_hash:
				classification = CLASS_CONVERGED
			else:
				classification = CLASS_CONFLICT
				diagnostics.append(_diagnostic(
					"both_modified_differently",
					"Both the script and the visual graph changed the function differently.",
					"error"
				))
		elif not has_script and has_visual:
			if visual_hash == baseline_hash:
				classification = CLASS_SCRIPT_ONLY_REMOVED
				diagnostics.append(_diagnostic(
					"removed_on_script_side",
					"The function is absent from the script and unchanged in the visual graph.",
					"info"
				))
			else:
				classification = CLASS_CONFLICT
				diagnostics.append(_diagnostic(
					"removed_on_script_modified_on_visual",
					"The function was removed from the script but modified in the visual graph.",
					"error"
				))
		elif has_script and not has_visual:
			if script_hash == baseline_hash:
				classification = CLASS_VISUAL_ONLY_REMOVED
				diagnostics.append(_diagnostic(
					"removed_on_visual_side",
					"The function is absent from the visual graph and unchanged in the script.",
					"info"
				))
			else:
				classification = CLASS_CONFLICT
				diagnostics.append(_diagnostic(
					"modified_on_script_removed_on_visual",
					"The function was modified in the script but removed from the visual graph.",
					"error"
				))
		else:
			classification = CLASS_REMOVED_BOTH
			diagnostics.append(_diagnostic(
				"removed_on_both_sides",
				"The function is absent from both the script and the visual graph.",
				"info"
			))
	else:
		if has_script and has_visual:
			if script_hash == visual_hash:
				classification = CLASS_CONVERGED
				diagnostics.append(_diagnostic(
					"new_on_both_sides",
					"The function is new on both sides with the same source.",
					"info"
				))
			else:
				classification = CLASS_CONFLICT
				diagnostics.append(_diagnostic(
					"new_on_both_sides_different",
					"The function is new on both sides with different sources.",
					"error"
				))
		elif has_script:
			classification = CLASS_SCRIPT_ONLY_ADDED
			diagnostics.append(_diagnostic(
				"new_on_script_side",
				"The function is new in the script only.",
				"info"
			))
		elif has_visual:
			classification = CLASS_VISUAL_ONLY_ADDED
			diagnostics.append(_diagnostic(
				"new_on_visual_side",
				"The function is new in the visual graph only.",
				"info"
			))

	return {
		"function_name": function_name,
		"section_id": section_id,
		"classification": classification,
		"baseline_source": baseline_source,
		"baseline_hash": baseline_hash,
		"baseline_stored_hash": baseline_stored_hash,
		"script_source": script_source,
		"script_hash": script_hash,
		"visual_source": visual_source,
		"visual_hash": visual_hash,
		"present_in_baseline": has_baseline,
		"present_in_script": has_script,
		"present_in_visual": has_visual,
		"diagnostics": diagnostics,
	}


static func _comparison_hash(source: String, legacy_artifacts: Dictionary) -> String:
	return Identity.compute_body_hash(LegacyFormat.canonicalize_source(source, legacy_artifacts))


static func _managed_map(split_result: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for segment in split_result.get("managed_functions", []):
		var name := str(segment.get("name", ""))
		if name.is_empty() or result.has(name):
			continue
		result[name] = {
			"source": str(segment.get("raw_text", "")),
			"section_id": str(segment.get("section_id", "")),
		}
	return result


static func _managed_order(split_result: Dictionary) -> Array:
	var order: Array = []
	for segment in split_result.get("managed_functions", []):
		var name := str(segment.get("name", ""))
		if not name.is_empty() and not order.has(name):
			order.append(name)
	return order


static func _ordered_baselines(block_script) -> Array:
	var indexed: Array = []
	var index := 0
	for baseline in block_script.managed_function_baselines:
		indexed.append({"baseline": baseline, "index": index})
		index += 1
	indexed.sort_custom(func(a, b):
		if int(a["baseline"].order) != int(b["baseline"].order):
			return int(a["baseline"].order) < int(b["baseline"].order)
		return int(a["index"]) < int(b["index"])
	)
	var result: Array = []
	for item in indexed:
		result.append(item["baseline"])
	return result


static func _build_summary(functions: Dictionary) -> Dictionary:
	var counts := {}
	for classification in ALL_CLASSIFICATIONS:
		counts[classification] = 0
	for function_name in functions.keys():
		var classification := str(functions[function_name].get("classification", ""))
		if counts.has(classification):
			counts[classification] += 1
	return {
		"total_functions": functions.size(),
		"unchanged_count": counts[CLASS_UNCHANGED],
		"script_only_changed_count": counts[CLASS_SCRIPT_ONLY_CHANGED],
		"visual_only_changed_count": counts[CLASS_VISUAL_ONLY_CHANGED],
		"converged_count": counts[CLASS_CONVERGED],
		"conflict_count": counts[CLASS_CONFLICT],
		"script_only_added_count": counts[CLASS_SCRIPT_ONLY_ADDED],
		"visual_only_added_count": counts[CLASS_VISUAL_ONLY_ADDED],
		"script_only_removed_count": counts[CLASS_SCRIPT_ONLY_REMOVED],
		"visual_only_removed_count": counts[CLASS_VISUAL_ONLY_REMOVED],
		"removed_both_count": counts[CLASS_REMOVED_BOTH],
		"has_conflicts": counts[CLASS_CONFLICT] > 0,
	}


static func _empty_summary() -> Dictionary:
	return _build_summary({})


static func _diagnostic(code: String, message: String, severity: String) -> Dictionary:
	return {
		"code": code,
		"message": message,
		"severity": severity,
	}


static func _error(code: String, message: String) -> Dictionary:
	return {
		"code": code,
		"message": message,
		"severity": "error",
		"category": "semantic",
	}
