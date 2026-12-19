extends RefCounted
class_name ScriptSyncChangeDetector

const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const ManagedFunctionBaseline = preload("res://addons/block_code/script_coexistence/managed_function_baseline.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")

const STATUS_UNCHANGED := "unchanged"
const STATUS_CHANGED := "changed"
const STATUS_NEW := "new"
const STATUS_REMOVED := "removed"


## Detects per-managed-function changes between a saved GDScript source and
## the stored baselines on a BlockScriptSerialization.
##
## This implements Option A (saved-source synchronization): the caller is
## responsible for ensuring the script has been saved before calling this.
## Live Script Editor buffer inspection is intentionally not supported because
## Godot 4.4 does not expose a reliable public signal for unsaved text edits.
##
## Arguments:
##   gdscript_source        - The current saved GDScript source text.
##   block_script           - The BlockScriptSerialization holding baselines.
##   managed_function_names - Explicitly managed custom method names.
##   managed_hook_names     - Explicitly managed hook names (e.g. _flowblocks_on_ready).
##
## Returns a change report dictionary:
##   {
##     "changes_detected": bool,
##     "functions": { function_name: { status, section_id, baseline_source, current_source, baseline_body_hash, current_body_hash } },
##     "summary": { changed_count, new_count, removed_count, unchanged_count, total_managed }
##   }
static func detect_changes(
	gdscript_source: String,
	block_script,
	managed_function_names: Array = [],
	managed_hook_names: Array = [],
) -> Dictionary:
	var managed_function_names_effective := managed_function_names.duplicate()
	var managed_hook_names_effective := managed_hook_names.duplicate()
	var managed_names := _build_managed_name_set(managed_function_names_effective, managed_hook_names_effective, block_script)
	# If the caller did not explicitly list any managed functions, fall back to
	# the existing baselines so removal detection still works and the splitter
	# classifies the right functions.
	if managed_function_names_effective.is_empty() and managed_hook_names_effective.is_empty():
		for baseline in block_script.managed_function_baselines:
			var section_id := str(baseline.section_id)
			if section_id.begins_with("hook:"):
				managed_hook_names_effective.append(baseline.function_name)
			else:
				managed_function_names_effective.append(baseline.function_name)
	var split_result := Splitter.split(gdscript_source, {
		"managed_function_names": managed_function_names_effective,
		"managed_hook_names": managed_hook_names_effective,
	})

	var functions: Dictionary = {}
	var current_managed_names: Array = []

	for segment in split_result.get("managed_functions", []):
		var function_name: String = str(segment.get("name", ""))
		var section_id: String = str(segment.get("section_id", ""))
		var current_source: String = str(segment.get("raw_text", ""))
		var current_body_hash: String = Identity.compute_body_hash(current_source)

		current_managed_names.append(function_name)

		var baseline: ManagedFunctionBaseline = _find_baseline(block_script, function_name)
		if baseline == null:
			functions[function_name] = {
				"status": STATUS_NEW,
				"section_id": section_id,
				"baseline_source": "",
				"baseline_body_hash": "",
				"current_source": current_source,
				"current_body_hash": current_body_hash,
			}
			continue

		var source_equal := baseline.body_hash == current_body_hash
		if source_equal:
			functions[function_name] = {
				"status": STATUS_UNCHANGED,
				"section_id": section_id,
				"baseline_source": str(baseline.source),
				"baseline_body_hash": str(baseline.body_hash),
				"current_source": current_source,
				"current_body_hash": current_body_hash,
			}
			continue

		functions[function_name] = {
			"status": STATUS_CHANGED,
			"section_id": section_id,
			"baseline_source": str(baseline.source),
			"baseline_body_hash": str(baseline.body_hash),
			"current_source": current_source,
			"current_body_hash": current_body_hash,
		}

	# Detect removed functions (in baseline but not in current source).
	for baseline in block_script.managed_function_baselines:
		var function_name: String = str(baseline.function_name)
		if not current_managed_names.has(function_name):
			functions[function_name] = {
				"status": STATUS_REMOVED,
				"section_id": str(baseline.section_id),
				"baseline_source": str(baseline.source),
				"baseline_body_hash": str(baseline.body_hash),
				"current_source": "",
				"current_body_hash": "",
			}

	var summary := _build_summary(functions)
	return {
		"changes_detected": summary["changed_count"] > 0 or summary["new_count"] > 0 or summary["removed_count"] > 0,
		"functions": functions,
		"summary": summary,
	}


## Extracts per-managed-function baselines from a generated script source.
##
## This is called after a successful synchronization to refresh the stored
## baselines so future change detection compares against the latest state.
##
## Arguments:
##   source               - The generated script source text.
##   managed_function_names - Explicitly managed custom method names.
##   managed_hook_names   - Explicitly managed hook names.
##
## Returns an array of ManagedFunctionBaseline resources.
static func extract_baselines(
	source: String,
	managed_function_names: Array = [],
	managed_hook_names: Array = [],
) -> Array[ManagedFunctionBaseline]:
	var split_result := Splitter.split(source, {
		"managed_function_names": managed_function_names,
		"managed_hook_names": managed_hook_names,
	})

	var baselines: Array[ManagedFunctionBaseline] = []
	var order := 0
	for segment in split_result.get("managed_functions", []):
		var function_name: String = str(segment.get("name", ""))
		var section_id: String = str(segment.get("section_id", ""))
		var source_text: String = str(segment.get("raw_text", ""))
		var body_hash: String = Identity.compute_body_hash(source_text)

		baselines.append(ManagedFunctionBaseline.new(
			function_name,
			section_id,
			source_text,
			body_hash,
			order,
		))
		order += 1

	return baselines


## Replaces the block script's managed function baselines with a new array.
##
## Called after a successful import or generation to update the stored
## baselines to the latest synchronized state.
static func replace_baselines(block_script, baselines: Array[ManagedFunctionBaseline]) -> void:
	block_script.managed_function_baselines = baselines.duplicate()


static func _build_managed_name_set(
	managed_function_names: Array,
	managed_hook_names: Array,
	block_script,
) -> Dictionary:
	var names: Dictionary = {}
	for name in managed_function_names:
		names[str(name)] = true
	for name in managed_hook_names:
		names[str(name)] = true
	# If no explicit managed names were provided, fall back to existing
	# baselines so that removal detection still works.
	if names.is_empty():
		for baseline in block_script.managed_function_baselines:
			names[str(baseline.function_name)] = true
	return names


static func _find_baseline(block_script, function_name: String) -> ManagedFunctionBaseline:
	for baseline in block_script.managed_function_baselines:
		if str(baseline.function_name) == function_name:
			return baseline
	return null


static func _build_summary(functions: Dictionary) -> Dictionary:
	var changed_count := 0
	var new_count := 0
	var removed_count := 0
	var unchanged_count := 0

	for key in functions.keys():
		var entry = functions[key]
		var status := str(entry.get("status", ""))
		match status:
			STATUS_CHANGED: changed_count += 1
			STATUS_NEW: new_count += 1
			STATUS_REMOVED: removed_count += 1
			STATUS_UNCHANGED: unchanged_count += 1

	return {
		"changed_count": changed_count,
		"new_count": new_count,
		"removed_count": removed_count,
		"unchanged_count": unchanged_count,
		"total_managed": functions.size(),
	}
