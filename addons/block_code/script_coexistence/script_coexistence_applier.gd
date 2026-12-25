extends RefCounted

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Store = preload("res://addons/block_code/script_coexistence/generated_script_store.gd")
const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")
const CollisionChecker = preload("res://addons/block_code/script_coexistence/member_collision_checker.gd")
const Generator = preload("res://addons/block_code/code_generation/script_generator.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const GenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const PreservedCodeRegion = preload("res://addons/block_code/script_sync/preserved_code_region.gd")
const ManagedFunctionBaseline = preload("res://addons/block_code/script_coexistence/managed_function_baseline.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const Types = preload("res://addons/block_code/types/types.gd")
const ScriptSyncChangeDetector = preload("res://addons/block_code/script_sync/script_sync_change_detector.gd")

static var _known_disk_sources: Dictionary = {}


static func generate_for_block_code(
	block_code_node,
	block_script = null,
	ast_list = null,
	scene_path: String = "",
	managed_root: String = Identity.GENERATED_ROOT,
	generated_path_override: String = "",
	force_migration: bool = false,
) -> Dictionary:
	var result := _base_result()
	if block_code_node == null:
		return _fail(result, "apply", "missing_block_code", "BlockCode node is missing.")
	if block_script == null:
		block_script = block_code_node.get("block_script")
	if block_script == null:
		return _fail(result, "semantic", "missing_block_script", "BlockScriptSerialization is missing.")
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _fail(result, "apply", "missing_target", "BlockCode has no target parent node.")

	var plan: Dictionary = Planner.plan_for_node(target, block_script, scene_path, force_migration)
	result["plan"] = plan
	if not bool(plan.get("ok", false)):
		result["errors"] = _plan_errors_as_errors(plan)
		result["error_code"] = "inheritance_plan_failed"
		result["error_text"] = _first_error_message(result["errors"])
		return result
	if bool(plan.get("legacy", false)):
		return _fail(
			result,
			"semantic_extends",
			"legacy_not_migrated",
			"Legacy block scripts are not migrated yet. Keep the version-0 runtime path."
		)
	if bool(plan.get("unsaved", false)) or str(plan.get("source_id", "")).is_empty():
		return _fail(
			result,
			"semantic_extends",
			"unsaved_scene",
			"The scene must be saved before generating a script file."
		)

	var generated_path := str(plan.get("generated_script_path", ""))
	if not generated_path_override.is_empty():
		generated_path = generated_path_override.simplify_path()
	if generated_path.is_empty():
		return _fail(
			result,
			"semantic_extends",
			"missing_generated_path",
			"The generated script path could not be resolved."
		)
	if not Identity.is_managed_path(generated_path, managed_root):
		return _fail(
			result,
			"file",
			"outside_managed_root",
			"Generated script path is outside the managed directory: %s" % generated_path
		)

	if ast_list == null:
		ast_list = block_script.generate_ast_list()
	var context = build_generation_context(target, block_script, plan, ast_list)
	var generation = Generator.generate_coexistence_script(ast_list, block_script, context)
	result["context"] = context
	result["generation"] = generation
	var collisions: Array = []
	if not generation.has_errors():
		collisions = CollisionChecker.find_collisions(context, block_script, generation)
	result["collisions"] = collisions
	if not collisions.is_empty():
		var collision_text := _first_error_message(collisions)
		result["validation"] = {
			"ok": false,
			"errors": collisions,
			"warnings": [],
			"error_code": ERR_INVALID_DATA,
			"error_text": collision_text,
			"source": str(generation.source),
		}
		result["errors"] = collisions
		result["error_code"] = "collision_failed"
		result["error_text"] = collision_text
		return result
	var validation: Dictionary = Validator.validate_result(generation, context)
	result["validation"] = validation
	if not bool(validation.get("ok", false)):
		result["errors"] = validation.get("errors", [])
		result["error_code"] = "validation_failed"
		result["error_text"] = _first_error_message(result["errors"])
		return result
	var source := str(validation.get("source", ""))
	if source.is_empty():
		return _fail(result, "semantic", "empty_source", "Generated source is empty.")
	result["ok"] = true
	result["source"] = source
	result["path"] = generated_path
	result["plan"] = plan
	result["metadata"] = {
		"path": generated_path,
		"body_hash": Identity.parse_header(source)["body_hash"],
		"base_script_path": str(plan.get("generated_base_script_path", "")),
	}
	return result


static func commit_editor(
	block_code_node,
	block_script = null,
	ast_list = null,
	scene_path: String = "",
	overwrite_user_modified: bool = false,
	managed_root: String = Identity.GENERATED_ROOT,
	generated_path_override: String = "",
	apply_callback: Callable = Callable(),
	force_migration: bool = false,
) -> Dictionary:
	var result: Dictionary = generate_for_block_code(
		block_code_node,
		block_script,
		ast_list,
		scene_path,
		managed_root,
		generated_path_override,
		force_migration
	)
	if not bool(result.get("ok", false)):
		return result
	if block_script == null:
		block_script = block_code_node.get("block_script")
	var target: Node = block_code_node.get_parent()
	var plan: Dictionary = result["plan"]
	var generated_path := str(result["path"])
	var source := str(result["source"])
	var source_id := str(plan.get("source_id", ""))
	var write_result: Dictionary = Store.write_validated(
		generated_path, source, overwrite_user_modified, managed_root
	)
	result["write_result"] = write_result
	if not bool(write_result.get("ok", false)):
		result["ok"] = false
		result["needs_confirmation"] = bool(write_result.get("needs_confirmation", false))
		result["error_code"] = str(write_result.get("error_code", "write_failed"))
		var message := str(write_result.get("error", "Could not write generated script."))
		result["error_text"] = message
		result["errors"] = result.get("errors", [])
		result["errors"].append(_error("file", result["error_code"], message, generated_path))
		return result

	var write_action := str(write_result.get("action", ""))
	var wrote_file := write_action != "unchanged"
	var previous_existed := bool(write_result.get("previous_existed", false))
	var previous_source := str(write_result.get("previous_source", ""))
	var previous_script = target.get_script()
	var previous_properties := _snapshot_script_properties(target)

	var apply_result: Dictionary
	if apply_callback.is_valid():
		var callback_value = apply_callback.call(target, plan, generated_path, source)
		if callback_value is Dictionary:
			apply_result = callback_value
		elif callback_value is bool:
			apply_result = {
				"ok": bool(callback_value),
				"error": "" if bool(callback_value) else "Injected apply failure.",
			}
		else:
			apply_result = {"ok": true, "error": ""}
	else:
		apply_result = _apply_editor_script(target, plan, generated_path, block_script, source)
	result["apply_result"] = apply_result
	if not bool(apply_result.get("ok", false)):
		var apply_message := str(apply_result.get("error", "Could not attach generated script."))
		_restore_target_script(target, previous_script, previous_properties)
		if wrote_file:
			var rollback_error: Error = Store.restore_previous(
				generated_path,
				previous_existed,
				previous_source,
				source_id,
				source,
				managed_root
			)
			if rollback_error != OK and not str(write_result.get("backup_path", "")).is_empty():
				var current := _read_source(generated_path)
				if current == source:
					rollback_error = Store.write_atomic(generated_path, previous_source)
			result["rollback_error"] = rollback_error
			if rollback_error != OK:
				result["errors"].append(
					_error(
						"apply",
						"rollback_failed",
						"Could not restore the previous generated file after an apply failure.",
						generated_path
					)
				)
		result["ok"] = false
		result["error_code"] = "apply_failed"
		result["error_text"] = apply_message
		result["errors"].append(_error("apply", "apply_failed", apply_message, str(target.name)))
		return result

	block_script.generated_script = source
	block_script.version = 1
	block_script.set_generated_metadata(
		generated_path,
		str(result["metadata"]["body_hash"]),
		str(result["metadata"]["base_script_path"])
	)
	block_script.managed_function_baselines = _baselines_for_generated_source(
		source, block_script, ast_list
	)
	if ast_list != null and block_script.has_method("update_from_ast_list"):
		block_script.update_from_ast_list(ast_list)
	result["ok"] = true
	result["applied"] = true
	result["needs_confirmation"] = false
	return result


static func commit_editor_with_undo(
	block_code_node,
	block_script = null,
	ast_list = null,
	scene_path: String = "",
	undo_redo = null,
	overwrite_user_modified: bool = false,
	managed_root: String = Identity.GENERATED_ROOT,
	generated_path_override: String = "",
	force_migration: bool = false,
) -> Dictionary:
	var result: Dictionary = generate_for_block_code(
		block_code_node,
		block_script,
		ast_list,
		scene_path,
		managed_root,
		generated_path_override,
		force_migration
	)
	if not bool(result.get("ok", false)):
		return result
	if undo_redo == null or not undo_redo.has_method("create_action"):
		return commit_editor(
			block_code_node,
			block_script,
			ast_list,
			scene_path,
			overwrite_user_modified,
			managed_root,
			generated_path_override,
			Callable(),
			force_migration
		)
	if block_script == null:
		block_script = block_code_node.get("block_script")
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _fail(result, "apply", "missing_target", "BlockCode has no target parent node.")
	var plan: Dictionary = result["plan"]
	var generated_path := str(result["path"])
	var source := str(result["source"])
	var source_id := str(plan.get("source_id", ""))
	var preflight := _preflight_undo_write(
		generated_path, source, overwrite_user_modified, managed_root
	)
	if not bool(preflight.get("ok", false)):
		result["ok"] = false
		result["needs_confirmation"] = bool(preflight.get("needs_confirmation", false))
		result["error_code"] = str(preflight.get("error_code", "write_failed"))
		var preflight_message := str(preflight.get("error", "Could not write generated script."))
		result["error_text"] = preflight_message
		result["errors"].append(
			_error("file", result["error_code"], preflight_message, generated_path)
		)
		return result

	var previous_script = target.get_script()
	var previous_properties := _snapshot_script_properties(target)
	var previous_serialization := _snapshot_serialization(block_script)
	var previous_file_exists := FileAccess.file_exists(generated_path)
	var previous_file_source := _read_source(generated_path) if previous_file_exists else ""
	var old_trees = block_script.block_serialization_trees
	var new_trees = old_trees
	if ast_list != null and block_script.has_method("update_from_ast_list"):
		block_script.update_from_ast_list(ast_list)
		new_trees = block_script.block_serialization_trees
		block_script.block_serialization_trees = old_trees

	var previous_script_kind := _script_kind(previous_script)
	var previous_script_path := ""
	if previous_script != null:
		previous_script_path = str(previous_script.resource_path)
	var old_state := _make_transaction_state(
		target,
		block_script,
		generated_path,
		source_id,
		managed_root,
		previous_file_exists,
		previous_file_source,
		previous_script_kind,
		previous_script_path,
		previous_properties,
		previous_serialization,
		false,
		previous_script
	)

	var mode := int(plan.get("mode", Planner.Mode.DIRECT))
	var new_script_kind := "generated"
	var new_script_path := generated_path
	if mode == Planner.Mode.USER_EXTENDS_GENERATED:
		new_script_kind = "user"
		new_script_path = str(plan.get("user_script_path", ""))
		if new_script_path.is_empty() and previous_script != null:
			new_script_path = previous_script_path
	var new_serialization := {
		"generated_script": source,
		"generated_script_path": generated_path,
		"generated_script_body_hash": str(result["metadata"]["body_hash"]),
		"generated_base_script_path": str(result["metadata"]["base_script_path"]),
		"block_serialization_trees": new_trees,
		"preserved_regions": _snapshot_preserved_regions(block_script.get("preserved_regions")),
		"managed_function_baselines": _baselines_for_generated_source(
			source, block_script, ast_list
		),
		"version": 1,
	}
	var new_state := _make_transaction_state(
		target,
		block_script,
		generated_path,
		source_id,
		managed_root,
		true,
		source,
		new_script_kind,
		new_script_path,
		previous_properties,
		new_serialization,
		overwrite_user_modified
	)

	var transaction_result: Dictionary = apply_editor_transaction_state(new_state, old_state)
	result["transaction_result"] = transaction_result
	if not bool(transaction_result.get("ok", false)):
		result["ok"] = false
		result["error_code"] = "apply_failed"
		var tx_message := str(
			transaction_result.get("error", "Could not apply the script transaction.")
		)
		result["error_text"] = tx_message
		result["errors"].append(_error("apply", "apply_failed", tx_message, str(target.name)))
		return result
	var action_name := "Modify %s's block code script" % target.name
	if undo_redo is UndoRedo:
		undo_redo.create_action(action_name, UndoRedo.MERGE_DISABLE)
		undo_redo.add_do_method(
			Callable(block_code_node, "apply_coexistence_transaction").bind(
				new_state, old_state
			)
		)
		undo_redo.add_undo_method(
			Callable(block_code_node, "apply_coexistence_transaction").bind(
				old_state, new_state
			)
		)
	else:
		undo_redo.create_action(action_name, UndoRedo.MERGE_DISABLE, block_code_node)
		undo_redo.add_do_method(
			block_code_node, "apply_coexistence_transaction", new_state, old_state
		)
		undo_redo.add_undo_method(
			block_code_node, "apply_coexistence_transaction", old_state, new_state
		)
	undo_redo.commit_action(false)
	result["ok"] = true
	result["applied"] = true
	result["needs_confirmation"] = false
	if not str(transaction_result.get("backup_path", "")).is_empty():
		result["backup_path"] = str(transaction_result["backup_path"])
	return result


static func apply_editor_transaction_state(
	state: Dictionary, fallback_state: Dictionary = {}
) -> Dictionary:
	var target: Node = state.get("target")
	var block_script = state.get("block_script")
	var path := str(state.get("path", ""))
	var source_id := str(state.get("source_id", ""))
	var managed_root := str(state.get("managed_root", Identity.GENERATED_ROOT))
	if target == null or block_script == null:
		return {"ok": false, "error": "Transaction state is incomplete."}
	var current_exists := FileAccess.file_exists(path)
	var current_source := _read_source(path) if current_exists else ""
	var current_script = target.get_script()
	var current_properties := _snapshot_script_properties(target)
	var current_serialization := _snapshot_serialization(block_script)
	var file_result := _apply_transaction_file_state(state, target.get("name"))
	if not bool(file_result.get("ok", false)):
		return file_result
	var script_result := _apply_transaction_script_state(target, state)
	if not bool(script_result.get("ok", false)):
		_restore_target_script(target, current_script, current_properties)
		_restore_serialization(block_script, current_serialization)
		var restore_error := _restore_transaction_file_snapshot(
			path,
			current_exists,
			current_source,
			str(state.get("source", "")),
			source_id,
			managed_root
		)
		var failure := script_result.duplicate()
		failure["rollback_error"] = restore_error
		return failure
	_restore_serialization(block_script, state.get("serialization", {}))
	var backup_path := ""
	var file_write_result = file_result.get("write_result")
	if file_write_result is Dictionary:
		backup_path = str(file_write_result.get("backup_path", ""))
	return {"ok": true, "error": "", "backup_path": backup_path}


static func _preflight_undo_write(
	path: String, source: String, overwrite_user_modified: bool, managed_root: String
) -> Dictionary:
	var result := {"ok": true, "error": "", "error_code": "", "needs_confirmation": false}
	if path.is_empty() or not Identity.is_managed_path(path.simplify_path(), managed_root):
		result["ok"] = false
		result["error_code"] = Store.ERROR_OUTSIDE_MANAGED_ROOT
		result["error"] = "Path is outside the managed generated-script directory."
		return result
	var parsed := Identity.parse_header(source)
	if not bool(parsed.get("is_generated", false)) or not bool(parsed.get("valid", false)):
		result["ok"] = false
		result["error_code"] = Store.ERROR_INVALID_GENERATED_SOURCE
		result["error"] = "Source is not a valid FlowBlocks generated script."
		return result
	var existing := Store.read(path.simplify_path())
	if not bool(existing.get("exists", false)):
		return result
	if not bool(existing.get("is_generated", false)):
		result["ok"] = false
		result["error_code"] = Store.ERROR_PATH_COLLISION
		result["error"] = "Refusing to overwrite a handwritten or non-generated file: %s" % path
		return result
	if not bool(existing.get("supported", false)) or not bool(existing.get("valid_header", false)):
		result["ok"] = false
		result["error_code"] = Store.ERROR_INVALID_EXISTING_HEADER
		result["error"] = "Existing generated file has an invalid or unsupported header: %s" % path
		return result
	if str(existing.get("source", "")) == source:
		return result
	if bool(existing.get("user_modified", false)):
		if not overwrite_user_modified:
			result["ok"] = false
			result["needs_confirmation"] = true
			result["error_code"] = Store.ERROR_USER_MODIFIED_CONFIRMATION_REQUIRED
			result["error"] = (
				"The generated file contains manual edits and requires confirmation before replacement: %s"
				% path
			)
			return result
		if str(existing.get("source_id", "")) != str(parsed.get("source_id", "")):
			result["ok"] = false
			result["error_code"] = Store.ERROR_SOURCE_ID_MISMATCH
			result["error"] = "Refusing to replace generated file owned by another source ID: %s" % path
			return result
		return result
	if str(existing.get("source_id", "")) != str(parsed.get("source_id", "")):
		result["ok"] = false
		result["error_code"] = Store.ERROR_SOURCE_ID_MISMATCH
		result["error"] = "Refusing to replace generated file owned by another source ID: %s" % path
		return result
	return result


static func _make_transaction_state(
	target: Node,
	block_script,
	path: String,
	source_id: String,
	managed_root: String,
	file_exists: bool,
	source: String,
	script_kind: String,
	script_path: String,
	properties: Dictionary,
	serialization: Dictionary,
	overwrite_user_modified: bool,
	script_object = null
) -> Dictionary:
	return {
		"target": target,
		"block_script": block_script,
		"path": path,
		"source_id": source_id,
		"managed_root": managed_root,
		"file_exists": file_exists,
		"source": source,
		"script_kind": script_kind,
		"script_path": script_path,
		"script_object": script_object,
		"properties": properties.duplicate(),
		"serialization": serialization,
		"overwrite_user_modified": overwrite_user_modified,
	}


static func _snapshot_preserved_regions(regions) -> Array:
	var result: Array = []
	if regions == null:
		return result
	for region in regions:
		if region == null:
			continue
		result.append(PreservedCodeRegion.new(
			str(region.source),
			str(region.previous_section_id),
			str(region.next_section_id),
			int(region.order)
		))
	return result


static func _snapshot_baselines(baselines) -> Array[ManagedFunctionBaseline]:
	var result: Array[ManagedFunctionBaseline] = []
	if baselines == null:
		return result
	for baseline in baselines:
		if baseline == null or not is_instance_valid(baseline):
			continue
		if baseline.has_method("duplicate_baseline"):
			result.append(baseline.duplicate_baseline())
		else:
			result.append(baseline)
	return result


static func _snapshot_provenance(provenance):
	if provenance == null:
		return null
	if provenance.has_method("duplicate_provenance"):
		return provenance.duplicate_provenance()
	return provenance


static func _snapshot_serialization(block_script) -> Dictionary:
	return {
		"generated_script": str(block_script.generated_script),
		"generated_script_path": str(block_script.generated_script_path),
		"generated_script_body_hash": str(block_script.generated_script_body_hash),
		"generated_base_script_path": str(block_script.generated_base_script_path),
		"block_serialization_trees": block_script.block_serialization_trees,
		"preserved_regions": _snapshot_preserved_regions(block_script.get("preserved_regions")),
		"version": int(block_script.get("version")),
		"managed_function_baselines": _snapshot_baselines(
			block_script.get("managed_function_baselines")
		),
		"adoption_provenance": _snapshot_provenance(
			block_script.get("adoption_provenance")
		),
	}


static func _restore_serialization(block_script, serialization: Dictionary) -> void:
	if block_script == null or serialization.is_empty():
		return
	block_script.generated_script = str(serialization.get("generated_script", ""))
	block_script.generated_script_path = str(serialization.get("generated_script_path", ""))
	block_script.generated_script_body_hash = str(
		serialization.get("generated_script_body_hash", "")
	)
	block_script.generated_base_script_path = str(
		serialization.get("generated_base_script_path", "")
	)
	if serialization.has("block_serialization_trees"):
		block_script.block_serialization_trees = serialization["block_serialization_trees"]
	if serialization.has("preserved_regions") and block_script.get("preserved_regions") != null:
		block_script.preserved_regions.clear()
		for region in _snapshot_preserved_regions(serialization["preserved_regions"]):
			block_script.preserved_regions.append(region)
	if serialization.has("version"):
		block_script.version = int(serialization["version"])
	if serialization.has("managed_function_baselines") and block_script.get("managed_function_baselines") != null:
		block_script.managed_function_baselines = serialization["managed_function_baselines"]
	if serialization.has("adoption_provenance"):
		block_script.set("adoption_provenance", serialization.get("adoption_provenance"))


static func _script_kind(script) -> String:
	if script == null:
		return "none"
	if Identity.is_generated_script(script):
		return "generated"
	if Identity.top_generated_script(script) != null:
		return "user"
	return "handwritten"


static func _apply_transaction_file_state(
	state: Dictionary, target_name = ""
) -> Dictionary:
	var path := str(state.get("path", ""))
	var source_id := str(state.get("source_id", ""))
	var managed_root := str(state.get("managed_root", Identity.GENERATED_ROOT))
	var target_exists := bool(state.get("file_exists", false))
	if not target_exists:
		if not FileAccess.file_exists(path):
			return {"ok": true, "error": "", "error_code": ""}
		var current_source := _read_source(path)
		var parsed := Identity.parse_header(current_source)
		if not bool(parsed.get("valid", false)) or not bool(parsed.get("is_generated", false)):
			return {
				"ok": false,
				"error": "Refusing to remove an invalid generated file during transaction rollback.",
				"error_code": "rollback_failed",
			}
		var remove_error := Store.remove_generated(
			path, str(parsed.get("body_hash", "")), source_id, managed_root
		)
		if remove_error != OK:
			return {
				"ok": false,
				"error": "Could not remove generated file during transaction: %s" % path,
				"error_code": "write_failed",
			}
		return {"ok": true, "error": "", "error_code": ""}
	var write_result: Dictionary = Store.write_validated(
		path,
		str(state.get("source", "")),
		bool(state.get("overwrite_user_modified", false)),
		managed_root
	)
	if not bool(write_result.get("ok", false)):
		return {
			"ok": false,
			"error": str(write_result.get("error", "Could not write generated script.")),
			"error_code": str(write_result.get("error_code", "write_failed")),
			"needs_confirmation": bool(write_result.get("needs_confirmation", false)),
			"write_result": write_result,
		}
	return {"ok": true, "error": "", "error_code": "", "write_result": write_result}


static func _apply_transaction_script_state(target: Node, state: Dictionary) -> Dictionary:
	var script_kind := str(state.get("script_kind", "none"))
	var properties: Dictionary = state.get("properties", {})
	if script_kind == "none":
		target.set_script(null)
		_restore_script_properties(target, properties)
		return {"ok": true, "error": ""}
	var path := str(state.get("path", ""))
	var source := str(state.get("source", ""))
	var source_id := str(state.get("source_id", ""))
	var expected_body_hash := _expected_body_hash(source)
	if script_kind == "generated":
		var loaded_script = _load_script_for_apply(path, source)
		if loaded_script == null:
			return {"ok": false, "error": "Could not load generated script: %s" % path}
		if not _generated_script_matches(loaded_script, path, source_id, expected_body_hash):
			return {"ok": false, "error": "Loaded generated script does not match the transaction source."}
		target.set_script(loaded_script)
		_restore_script_properties(target, properties)
		if not _generated_script_matches(target.get_script(), path, source_id, expected_body_hash):
			return {"ok": false, "error": "Attached generated script does not match the transaction source."}
		return {"ok": true, "error": ""}
	if script_kind == "handwritten":
		var handwritten_script = state.get("script_object")
		if (
			handwritten_script == null
			or Identity.is_generated_script(handwritten_script)
			or str(handwritten_script.resource_path) != str(state.get("script_path", ""))
		):
			return {"ok": false, "error": "The previous handwritten script could not be restored."}
		target.set_script(handwritten_script)
		_restore_script_properties(target, properties)
		return {"ok": true, "error": ""}
	if script_kind == "user":
		var user_path := str(state.get("script_path", ""))
		var refresh_result := _refresh_user_script(
			target, user_path, path, source, source_id, expected_body_hash
		)
		if not bool(refresh_result.get("ok", false)):
			return refresh_result
		_restore_script_properties(target, properties)
		var top_script = target.get_script()
		if (
			top_script == null
			or Identity.is_generated_script(top_script)
			or str(top_script.resource_path) != user_path
		):
			return {"ok": false, "error": "The user script is not the top-level script."}
		if not _generated_script_matches(
			Identity.top_generated_script(top_script), path, source_id, expected_body_hash
		):
			return {"ok": false, "error": "The user script does not extend the transaction generated source."}
		return {"ok": true, "error": ""}
	return {"ok": false, "error": "Unknown transaction script kind: %s" % script_kind}


static func _restore_transaction_file_snapshot(
	path: String,
	was_existing: bool,
	previous_source: String,
	expected_current_source: String,
	source_id: String,
	managed_root: String
) -> Error:
	var current_exists := FileAccess.file_exists(path)
	var current_source := _read_source(path) if current_exists else ""
	if not was_existing:
		if not current_exists:
			return OK
		var parsed := Identity.parse_header(current_source)
		if bool(parsed.get("valid", false)) and bool(parsed.get("is_generated", false)):
			var remove_error := Store.remove_generated(
				path, str(parsed.get("body_hash", "")), source_id, managed_root
			)
			if remove_error == OK:
				return OK
		if current_source == expected_current_source:
			return DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return ERR_INVALID_PARAMETER
	if current_exists and current_source == previous_source:
		return OK
	var write_result: Dictionary = Store.write_validated(
		path, previous_source, true, managed_root
	)
	if bool(write_result.get("ok", false)):
		return OK
	if current_exists and current_source == expected_current_source:
		return Store.write_atomic(path, previous_source)
	return ERR_INVALID_PARAMETER


static func apply_runtime(
	block_code_node,
	scene_path: String = "",
	managed_root: String = Identity.GENERATED_ROOT,
	force_migration: bool = false,
) -> Dictionary:
	var result := _base_result()
	if block_code_node == null:
		return _fail(result, "apply", "missing_block_code", "BlockCode node is missing.")
	var block_script = block_code_node.get("block_script")
	if block_script == null:
		return _fail(result, "semantic", "missing_block_script", "BlockScriptSerialization is missing.")
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _fail(result, "apply", "missing_target", "BlockCode has no target parent node.")
	var plan: Dictionary = Planner.plan_for_node(target, block_script, scene_path, force_migration)
	result["plan"] = plan
	if not bool(plan.get("ok", false)):
		result["errors"] = _plan_errors_as_errors(plan)
		result["error_code"] = "inheritance_plan_failed"
		result["error_text"] = _first_error_message(result["errors"])
		return result
	if bool(plan.get("legacy", false)):
		return _fail(
			result,
			"semantic_extends",
			"legacy_not_migrated",
			"Legacy block scripts use the legacy runtime fallback."
		)
	var generated_path := str(plan.get("generated_script_path", ""))
	if generated_path.is_empty():
		return _fail(
			result,
			"file",
			"missing_generated_path",
			"The generated script path is missing."
		)
	var source_id := str(plan.get("source_id", ""))

	var source := ""
	var file_info: Dictionary = Store.read(generated_path)
	if bool(file_info.get("exists", false)):
		if (
			not bool(file_info.get("is_generated", false))
			or not bool(file_info.get("valid_header", false))
			or not bool(file_info.get("supported", false))
		):
			return _fail(
				result,
				"file",
				"invalid_generated_file",
				"Generated script file is invalid: %s" % generated_path
			)
		if not source_id.is_empty() and str(file_info.get("source_id", "")) != source_id:
			return _fail(
				result,
				"file",
				"source_id_mismatch",
				(
					"Generated script source ID '%s' does not match expected '%s' for '%s'. "
					+ "Save the owning scene in FlowBlocks or reattach a matching generated script "
					+ "before deleting or replacing the conflicting file."
				) % [str(file_info.get("source_id", "")), source_id, generated_path]
			)
		source = str(file_info.get("source", ""))
	else:
		var inline_source := str(block_script.get("generated_script"))
		var parsed := Identity.parse_header(inline_source)
		if (
			not bool(parsed.get("is_generated", false))
			or not bool(parsed.get("valid", false))
			or not bool(parsed.get("supported", false))
			or not bool(parsed.get("body_hash_matches", false))
			or not bool(parsed.get("header_hash_matches", false))
		):
			return _fail(
				result,
				"file",
				"missing_generated_file",
				"Generated script file is missing and no valid inline snapshot is available: %s" % generated_path
			)
		if not source_id.is_empty() and str(parsed.get("source_id", "")) != source_id:
			return _fail(
				result,
				"file",
				"source_id_mismatch",
				"Generated snapshot source ID does not match this block script."
			)
		source = inline_source
	var expected_body_hash := _expected_body_hash(source)
	var mode := int(plan.get("mode", Planner.Mode.LEGACY))
	var synced_in_memory := false
	var unsynced_source := source
	var unsynced_body_hash := expected_body_hash
	var warned_user_modified := false

	# Option A1: keep super() calls in sync with the live handwritten base script
	# chain (including external edits made before the editor noticed) by compiling
	# an updated script in memory at runtime without modifying files on disk.
	if mode == Planner.Mode.VISUAL_ON_TOP:
		var base_script = _base_script_for_mode(target, mode)
		if base_script != null:
			_prepare_base_script_chain(base_script, result)
			var live_base_methods: Array[String] = Planner.collect_base_method_names(base_script)
			var synced_source := _sync_super_calls_in_generated_source(
				source, live_base_methods, block_script
			)
			if not synced_source.is_empty() and synced_source != source:
				var is_user_modified := bool(file_info.get("user_modified", false))
				if is_user_modified:
					warned_user_modified = true
					var warning := (
						"FlowBlocks generated script '%s' was manually edited and its super() calls "
						+ "are out of date with the base script. It was left untouched; review and "
						+ "regenerate it in the editor (confirmation and backup required)."
					) % generated_path
					result["warnings"].append(warning)
					push_warning(warning)
				else:
					source = synced_source
					expected_body_hash = _expected_body_hash(source)
					synced_in_memory = true

	if bool(file_info.get("user_modified", false)) and not warned_user_modified:
		_add_runtime_warning(
			result,
			("FlowBlocks generated script '%s' was manually edited. Runtime apply does not "
			+ "overwrite it. Save the blocks in the editor to review the changes before "
			+ "regenerating it.") % generated_path
		)

	var validation: Dictionary = {}
	if synced_in_memory:
		validation = Validator.validate_source(source)
		if not bool(validation.get("ok", false)):
			_add_runtime_warning(
				result,
				("Could not compile the in-memory super() update for generated script '%s'. "
				+ "FlowBlocks kept the previous generated script. Save the handwritten script to update it.") % generated_path
			)
			source = unsynced_source
			expected_body_hash = unsynced_body_hash
			synced_in_memory = false
			validation = {}

	if (not synced_in_memory) and script_matches_mode(target, plan, generated_path, source_id, expected_body_hash):
		result["ok"] = true
		result["skipped"] = true
		result["applied"] = false
		result["path"] = generated_path
		return result

	if validation.is_empty():
		validation = Validator.validate_source(source)
	result["validation"] = validation
	if not bool(validation.get("ok", false)):
		result["errors"] = validation.get("errors", [])
		result["error_code"] = "invalid_generated_source"
		result["error_text"] = _first_error_message(result["errors"])
		return result

	if mode == Planner.Mode.USER_EXTENDS_GENERATED:
		var previous_script = target.get_script()
		var previous_properties := _snapshot_script_properties(target)
		var user_path := str(plan.get("user_script_path", ""))
		if user_path.is_empty() and previous_script != null:
			user_path = str(previous_script.resource_path)
		var refresh_result := _refresh_user_script(
			target, user_path, generated_path, source, source_id, expected_body_hash
		)
		if not bool(refresh_result.get("ok", false)):
			_restore_target_script(target, previous_script, previous_properties)
			return _fail(
				result,
				"apply",
				"user_script_not_attached",
				str(refresh_result.get("error", "The parent node is not using the expected user script that extends the generated script."))
			)
		if not script_matches_mode(target, plan, generated_path, source_id, expected_body_hash):
			_restore_target_script(target, previous_script, previous_properties)
			return _fail(
				result,
				"apply",
				"attach_verification_failed",
				"Generated base script attachment did not match the current source."
			)
		result["ok"] = true
		result["applied"] = true
		result["skipped"] = false
		result["path"] = generated_path
		return result

	var loaded_script = (
		_compile_in_memory_script(source)
		if synced_in_memory
		else _load_script_for_apply(generated_path, source)
	)
	if loaded_script == null:
		return _fail(
			result,
			"apply",
			"script_load_failed",
			"Could not load generated script: %s" % generated_path
		)
	var previous_script = target.get_script()
	var previous_properties := _snapshot_script_properties(target)
	target.set_script(loaded_script)
	_restore_script_properties(target, previous_properties)
	if not script_matches_mode(target, plan, generated_path, source_id, expected_body_hash):
		target.set_script(previous_script)
		_restore_script_properties(target, previous_properties)
		return _fail(
			result,
			"apply",
			"attach_verification_failed",
			"Generated script attachment did not match the planned inheritance mode."
		)
	result["ok"] = true
	result["applied"] = true
	result["skipped"] = false
	result["path"] = generated_path
	return result


static func script_matches_mode(
	target: Node,
	plan: Dictionary,
	generated_path: String = "",
	source_id: String = "",
	expected_body_hash: String = "",
) -> bool:
	if target == null or plan.is_empty():
		return false
	var mode := int(plan.get("mode", Planner.Mode.LEGACY))
	if mode == Planner.Mode.DIRECT or mode == Planner.Mode.VISUAL_ON_TOP:
		return _generated_script_matches(
			target.get_script(), generated_path, source_id, expected_body_hash
		)
	if mode == Planner.Mode.USER_EXTENDS_GENERATED:
		var top_script = target.get_script()
		if top_script == null or Identity.is_generated_script(top_script):
			return false
		return _generated_script_matches(
			Identity.top_generated_script(top_script),
			generated_path,
			source_id,
			expected_body_hash
		)
	return false


static func _baselines_for_generated_source(source: String, block_script, ast_list) -> Array:
	var hooks: Array = []
	var methods: Array = []
	if block_script != null:
		for baseline in block_script.get("managed_function_baselines"):
			if baseline == null:
				continue
			var baseline_name := str(baseline.function_name)
			if str(baseline.section_id).begins_with("hook:"):
				if not hooks.has(baseline_name):
					hooks.append(baseline_name)
			else:
				if not methods.has(baseline_name):
					methods.append(baseline_name)
	if ast_list != null:
		var entry_asts: Array = ast_list.get_top_level_nodes_of_type(Types.BlockType.ENTRY)
		for entry_ast in entry_asts:
			if entry_ast == null or entry_ast.root == null or entry_ast.root.data == null:
				continue
			var block_name := str(entry_ast.root.data.name)
			var signal_name := str(entry_ast.root.data.get("signal_name"))
			if block_name == "ready":
				if not hooks.has("_ready_blocks"):
					hooks.append("_ready_blocks")
			elif block_name == "process":
				if not hooks.has("_process_blocks"):
					hooks.append("_process_blocks")
			elif block_name == "physics_process":
				if not hooks.has("_physics_process_blocks"):
					hooks.append("_physics_process_blocks")
			elif not signal_name.is_empty():
				var hook_name := "_%s_blocks" % signal_name
				if not hooks.has(hook_name):
					hooks.append(hook_name)
			elif block_name == "define_method":
				var raw_name := str(entry_ast.root.arguments.get("method_name", "")).strip_edges()
				if raw_name.length() >= 2 and (
					(raw_name.begins_with("\"") and raw_name.ends_with("\""))
					or (raw_name.begins_with("'") and raw_name.ends_with("'"))
				):
					raw_name = raw_name.substr(1, raw_name.length() - 2)
				if not raw_name.is_empty() and not methods.has(raw_name):
					methods.append(raw_name)
	return ScriptSyncChangeDetector.extract_baselines(source, methods, hooks)


static func _expected_body_hash(source: String) -> String:
	var parsed := Identity.parse_header(source)
	return str(parsed.get("body_hash", ""))


# Record a baseline only when the live source matches the file on disk. Never
# guess a baseline for a script first seen with unsaved edits.
static func _record_base_chain_disk_snapshots(base_script) -> void:
	var current = base_script
	var visited := {}
	while current != null:
		var instance_id: int = current.get_instance_id()
		if visited.has(instance_id):
			break
		visited[instance_id] = true
		if current is GDScript:
			var path := str(current.resource_path).strip_edges()
			if not path.is_empty() and FileAccess.file_exists(path):
				var disk_source := FileAccess.get_file_as_string(path)
				if disk_source == str(current.get_source_code()):
					_known_disk_sources[path] = disk_source
		if current.has_method("get_base_script"):
			current = current.get_base_script()
		else:
			current = null


static func _prepare_base_script_chain(base_script, result: Dictionary = {}) -> void:
	var chain: Array = []
	var current = base_script
	var visited := {}
	while current != null:
		var instance_id: int = current.get_instance_id()
		if visited.has(instance_id):
			break
		visited[instance_id] = true
		chain.append(current)
		if current.has_method("get_base_script"):
			current = current.get_base_script()
		else:
			current = null
	# Process deepest ancestor first so subclasses immediately observe updated methods.
	chain.reverse()
	for script in chain:
		if not (script is GDScript):
			continue
		var path := str(script.resource_path).strip_edges()
		if path.is_empty() or not FileAccess.file_exists(path):
			continue
		var disk_source := FileAccess.get_file_as_string(path)
		var memory_source := str(script.get_source_code())
		if disk_source == memory_source:
			_known_disk_sources[path] = disk_source
			continue
		if not _known_disk_sources.has(path):
			_add_runtime_warning(
				result,
				("Script '%s' differs from the file on disk. FlowBlocks kept the in-memory "
				+ "version because it cannot tell whether the file or the script was edited.") % path
			)
			continue
		var known_source := str(_known_disk_sources[path])
		if disk_source == known_source:
			# The file is unchanged. The in-memory source is an unsaved edit: keep it.
			continue
		if memory_source != known_source:
			_add_runtime_warning(
				result,
				("Script '%s' changed both in memory and on disk. FlowBlocks kept the "
				+ "in-memory version and did not reload the file.") % path
			)
			continue
		if _reload_script_source(script, path, disk_source, memory_source, result):
			_known_disk_sources[path] = disk_source


static func _reload_script_source(
	script, path: String, disk_source: String, previous_source: String, result: Dictionary
) -> bool:
	script.set_source_code(disk_source)
	var reload_error: Error = script.reload(true)
	if reload_error == OK:
		return true
	script.set_source_code(previous_source)
	var restore_error: Error = script.reload(true)
	if restore_error != OK:
		_add_runtime_warning(
			result,
			("External edit to '%s' failed to compile, and restoring the previous "
			+ "in-memory source also failed (%s).") % [path, error_string(restore_error)]
		)
		return false
	_add_runtime_warning(
		result,
		("External edit to '%s' failed to compile and was ignored. FlowBlocks kept the "
		+ "previous in-memory version.") % path
	)
	return false


static func _add_runtime_warning(result: Dictionary, message: String) -> void:
	if result != null:
		var warnings = result.get("warnings")
		if warnings is Array:
			warnings.append(message)
	push_warning(message)


static func _raw_code_leading_dispatches_from_block_script(block_script) -> Dictionary:
	var by_method := {}
	if block_script == null:
		return by_method
	var trees = block_script.get("block_serialization_trees")
	if not (trees is Array):
		return by_method
	for tree in trees:
		if tree == null:
			continue
		var root = tree.get("root")
		if root == null:
			continue
		_collect_raw_leading_dispatch_sequence(root, by_method)
	return by_method


static func _collect_raw_leading_dispatch_sequence(root, by_method: Dictionary) -> void:
	var children = root.get("children")
	if not (children is Array) or children.is_empty():
		return
	var first = children[0]
	if first == null or not RawCode.is_raw_code_name(str(first.get("name"))):
		return
	var raw_lines: PackedStringArray = str(first.get("raw_code")).split("\n")
	if raw_lines.is_empty():
		return
	var first_stripped := raw_lines[0].strip_edges()
	var raw_method := _generated_super_method_name(first_stripped)
	if raw_method.is_empty():
		return
	var method_name := _serialized_entry_hook_method(root)
	if method_name.is_empty():
		method_name = raw_method
	var sequence: Array[String] = []
	for raw_line in raw_lines:
		var stripped := raw_line.strip_edges()
		if _generated_super_method_name(stripped).is_empty():
			break
		sequence.append(stripped)
	if sequence.is_empty():
		return
	if not by_method.has(method_name):
		by_method[method_name] = []
	by_method[method_name].append(sequence)


static func _serialized_entry_hook_method(root) -> String:
	var root_name := str(root.get("name"))
	match root_name:
		"ready":
			return "_flowblocks_on_ready"
		"process":
			return "_flowblocks_on_process"
		"physics_process":
			return "_flowblocks_on_physics_process"
	BlocksCatalog.setup()
	if not BlocksCatalog.has_block(StringName(root_name)):
		return ""
	var definition = BlocksCatalog.get_block(StringName(root_name))
	if definition == null:
		return ""
	var signal_name := str(definition.get("signal_name")).strip_edges()
	if signal_name.is_empty():
		return ""
	return "_flowblocks_on_%s" % signal_name


static func _generated_super_method_name(stripped_line: String) -> String:
	if not stripped_line.ends_with(Identity.GENERATED_SUPER_MARKER):
		return ""
	var marker_length := Identity.GENERATED_SUPER_MARKER.length()
	var call_text := stripped_line.substr(0, stripped_line.length() - marker_length).strip_edges()
	if not call_text.begins_with("super."):
		return ""
	var open_paren := call_text.find("(")
	if open_paren == -1:
		return ""
	return call_text.substr(6, open_paren - 6).strip_edges()


static func _candidate_is_raw_owned(
	raw_sequences, next_stripped: String, lines, next_index: int
) -> bool:
	if not (raw_sequences is Array):
		return false
	var matched_first := false
	for sequence in raw_sequences:
		if not (sequence is Array):
			continue
		if sequence.is_empty() or next_stripped != str(sequence[0]):
			continue
		matched_first = true
		if _lines_follow_raw_leading(lines, next_index + 1, sequence):
			return false
	return matched_first


static func _lines_follow_raw_leading(lines, start_index: int, raw_sequence: Array) -> bool:
	for offset in raw_sequence.size():
		var line_index := start_index + offset
		if line_index >= lines.size():
			return false
		if str(lines[line_index]).strip_edges() != str(raw_sequence[offset]):
			return false
	return true


static func _sync_super_calls_in_generated_source(
	source: String, base_method_names: Array[String], block_script = null
) -> String:
	var parsed := Identity.parse_header(source)
	if not bool(parsed.get("valid", false)):
		return ""
	var source_id := str(parsed.get("source_id", ""))
	var body := str(parsed.get("body", ""))
	var base_methods := {}
	for method_name in base_method_names:
		base_methods[str(method_name)] = true
	var raw_leading_by_method := _raw_code_leading_dispatches_from_block_script(block_script)

	var lines := body.split("\n")
	var out_lines: Array[String] = []
	var changed := false
	var i := 0
	while i < lines.size():
		var line := lines[i]
		out_lines.append(line)
		var managed := _parse_managed_super_target(line)
		if managed.is_empty():
			i += 1
			continue
		var method_name := str(managed["method"])
		var expected_super := "\t" + Identity.generated_super_call(
			method_name, str(managed["args"])
		)
		var should_have := base_methods.has(method_name)
		var raw_leading = raw_leading_by_method.get(method_name, [])
		var next_index := i + 1
		if next_index < lines.size():
			var next_line := lines[next_index]
			var next_stripped := next_line.strip_edges()
			var is_generated_super := (
				_is_generated_super_for(next_stripped, method_name)
				and not _candidate_is_raw_owned(
					raw_leading, next_stripped, lines, next_index
				)
			)
			if is_generated_super:
				if should_have:
					if next_line != expected_super:
						out_lines.append(expected_super)
						changed = true
					else:
						out_lines.append(next_line)
				else:
					changed = true
				i += 2
				continue
			if should_have:
				out_lines.append(expected_super)
				changed = true
		elif should_have:
			out_lines.append(expected_super)
			changed = true
		i += 1

	if not changed:
		return source
	var new_body := "\n".join(out_lines)
	return Identity.make_source(new_body, source_id, int(parsed.get("version", Identity.FORMAT_VERSION)))


static func _is_generated_super_for(stripped_line: String, method_name: String) -> bool:
	if not stripped_line.ends_with(Identity.GENERATED_SUPER_MARKER):
		return false
	var marker_length := Identity.GENERATED_SUPER_MARKER.length()
	var call_text := stripped_line.substr(0, stripped_line.length() - marker_length).strip_edges()
	return call_text.begins_with("super.%s(" % method_name)


static func _parse_managed_super_target(line: String) -> Dictionary:
	if not line.begins_with("func "):
		return {}
	var open_paren := line.find("(")
	var close_paren := line.rfind(")")
	if open_paren == -1 or close_paren <= open_paren:
		return {}
	var method_name := line.substr(5, open_paren - 5).strip_edges()
	var is_lifecycle := (
		method_name == "_ready"
		or method_name == "_process"
		or method_name == "_physics_process"
	)
	var is_flowblocks_hook := method_name.begins_with("_flowblocks_on_")
	if not is_lifecycle and not is_flowblocks_hook:
		return {}
	var raw_args := line.substr(open_paren + 1, close_paren - open_paren - 1).strip_edges()
	var arg_names: Array[String] = []
	if not raw_args.is_empty():
		for part in raw_args.split(","):
			var arg := part.strip_edges()
			var eq_idx := arg.find("=")
			if eq_idx != -1:
				arg = arg.substr(0, eq_idx).strip_edges()
			var colon_idx := arg.find(":")
			if colon_idx != -1:
				arg = arg.substr(0, colon_idx).strip_edges()
			if not arg.is_empty():
				arg_names.append(arg)
	return {
		"method": method_name,
		"args": ", ".join(arg_names),
	}


static func _compile_in_memory_script(source: String):
	var dynamic_script := GDScript.new()
	dynamic_script.set_source_code(source)
	var reload_error := dynamic_script.reload()
	if reload_error != OK:
		return null
	return dynamic_script


static func _generated_script_matches(
	script,
	generated_path: String = "",
	source_id: String = "",
	expected_body_hash: String = "",
) -> bool:
	if script == null or not Identity.is_generated_script(script):
		return false
	if not generated_path.is_empty() and not str(script.resource_path).is_empty() and str(script.resource_path) != generated_path:
		return false
	var parsed := Identity.parse_header(script.get_source_code())
	if not bool(parsed.get("valid", false)) or not bool(parsed.get("supported", false)):
		return false
	if not source_id.is_empty() and str(parsed.get("source_id", "")) != source_id:
		return false
	if not expected_body_hash.is_empty() and str(parsed.get("body_hash", "")) != expected_body_hash:
		return false
	return true


static func build_generation_context(
	target: Node, block_script, plan: Dictionary, ast_list
) -> GenerationContext:
	var mode := int(plan.get("mode", Planner.Mode.DIRECT))
	var base_script = _base_script_for_mode(target, mode)
	_record_base_chain_disk_snapshots(base_script)
	var base_method_names: Array[String] = Planner.collect_base_method_names(base_script)
	var signal_signatures := {}
	for signal_name in _requested_signals(ast_list):
		var metadata := _find_signal_metadata(target, signal_name)
		if metadata.is_empty():
			continue
		var formatted_args: Array = []
		for arg_data in metadata.get("args", []):
			if not (arg_data is Dictionary):
				continue
			formatted_args.append({
				"name": str(arg_data.get("name", "arg%d" % formatted_args.size())),
				"type": _format_signal_arg_type(arg_data),
			})
		signal_signatures[signal_name] = formatted_args
	return GenerationContext.new(
		str(plan.get("extends_target", "")),
		bool(plan.get("extends_target_is_path", false)),
		base_method_names,
		signal_signatures,
		str(plan.get("source_id", ""))
	)


static func _base_script_for_mode(target: Node, mode: int):
	var top_script = target.get_script()
	if mode == Planner.Mode.VISUAL_ON_TOP:
		if top_script != null and Identity.is_generated_script(top_script):
			return top_script.get_base_script()
		return top_script
	if mode == Planner.Mode.USER_EXTENDS_GENERATED:
		var generated_script = Identity.top_generated_script(top_script)
		if generated_script != null:
			return generated_script.get_base_script()
		return null
	if mode == Planner.Mode.DIRECT and top_script != null and Identity.is_generated_script(top_script):
		return top_script.get_base_script()
	return null


static func _requested_signals(ast_list) -> Array[String]:
	var signals: Array[String] = []
	var seen := {}
	if ast_list == null:
		return signals
	var entry_asts: Array = ast_list.get_top_level_nodes_of_type(Types.BlockType.ENTRY)
	for entry_ast in entry_asts:
		if entry_ast.root == null or entry_ast.root.data == null:
			continue
		var signal_name := str(entry_ast.root.data.get("signal_name"))
		if not signal_name.is_empty() and not seen.has(signal_name):
			seen[signal_name] = true
			signals.append(signal_name)
	signals.sort()
	return signals


static func _find_signal_metadata(target: Node, signal_name: String) -> Dictionary:
	var script = target.get_script()
	while script != null:
		if script.has_method("has_script_signal") and script.has_script_signal(signal_name):
			if script.has_method("get_script_signal_list"):
				for metadata in script.get_script_signal_list():
					if str(metadata.get("name", "")) == signal_name:
						return metadata
		if script.has_method("get_base_script"):
			script = script.get_base_script()
		else:
			script = null
	var native_class := String(target.get_class())
	while not native_class.is_empty():
		if ClassDB.class_has_signal(native_class, signal_name):
			return ClassDB.class_get_signal(native_class, signal_name)
		native_class = String(ClassDB.get_parent_class(native_class))
	return {}


static func _format_signal_arg_type(arg_data: Dictionary) -> String:
	var type_id := int(arg_data.get("type", TYPE_NIL))
	if type_id == TYPE_NIL:
		return ""
	if type_id == TYPE_OBJECT:
		var class_name_value := str(arg_data.get("class_name", ""))
		if not class_name_value.is_empty():
			return class_name_value
		return "Object"
	var text := type_string(type_id)
	return text


static func _apply_editor_script(
	target: Node, plan: Dictionary, generated_path: String, block_script, source: String = ""
) -> Dictionary:
	if source.is_empty():
		source = _read_source(generated_path)
	var source_id := str(plan.get("source_id", ""))
	var expected_body_hash := _expected_body_hash(source)
	var mode := int(plan.get("mode", Planner.Mode.DIRECT))
	if mode == Planner.Mode.USER_EXTENDS_GENERATED:
		if script_matches_mode(target, plan, generated_path, source_id, expected_body_hash):
			return {"ok": true, "error": ""}
		var previous_script = target.get_script()
		var previous_properties := _snapshot_script_properties(target)
		var user_path := str(plan.get("user_script_path", ""))
		if user_path.is_empty() and previous_script != null:
			user_path = str(previous_script.resource_path)
		var refresh_result := _refresh_user_script(
			target, user_path, generated_path, source, source_id, expected_body_hash
		)
		if not bool(refresh_result.get("ok", false)):
			_restore_target_script(target, previous_script, previous_properties)
			return {
				"ok": false,
				"error": str(refresh_result.get("error", "The existing user script does not extend the generated script yet.")),
			}
		if not script_matches_mode(target, plan, generated_path, source_id, expected_body_hash):
			_restore_target_script(target, previous_script, previous_properties)
			return {"ok": false, "error": "Attached user script does not use the current generated script."}
		return {"ok": true, "error": ""}
	var loaded_script = _load_script_for_apply(generated_path, source)
	if loaded_script == null:
		return {"ok": false, "error": "Could not load generated script: %s" % generated_path}
	var previous_script = target.get_script()
	var properties := _snapshot_script_properties(target)
	target.set_script(loaded_script)
	_restore_script_properties(target, properties)
	if not script_matches_mode(target, plan, generated_path, source_id, expected_body_hash):
		_restore_target_script(target, previous_script, properties)
		return {"ok": false, "error": "Attached script does not match the planned inheritance mode."}
	return {"ok": true, "error": ""}


static func _refresh_user_script(
	target: Node,
	user_path: String,
	generated_path: String,
	source: String,
	source_id: String,
	expected_body_hash: String,
) -> Dictionary:
	if user_path.is_empty() or user_path == generated_path:
		return {
			"ok": false,
			"error": "The existing user script does not extend the generated script yet. Change the user script explicitly before applying.",
		}
	if not FileAccess.file_exists(user_path):
		return {"ok": false, "error": "Could not load the existing user script: %s" % user_path}
	if FileAccess.file_exists(generated_path):
		_load_script_for_apply(generated_path, source)
	var previous_script = target.get_script()
	var previous_properties := _snapshot_script_properties(target)
	for cache_mode in [ResourceLoader.CACHE_MODE_REPLACE, ResourceLoader.CACHE_MODE_IGNORE]:
		var loaded = ResourceLoader.load(user_path, "", cache_mode)
		if not (loaded is GDScript) or not loaded.can_instantiate():
			continue
		if Identity.is_generated_script(loaded):
			continue
		if str(loaded.resource_path) != user_path:
			continue
		var generated_script = Identity.top_generated_script(loaded)
		if not _generated_script_matches(
			generated_script, generated_path, source_id, expected_body_hash
		):
			continue
		target.set_script(loaded)
		_restore_script_properties(target, previous_properties)
		return {"ok": true, "error": ""}
	_restore_target_script(target, previous_script, previous_properties)
	return {
		"ok": false,
		"error": "The existing user script does not extend the current generated script. Change the user script explicitly before applying.",
	}


static func _load_script_for_apply(path: String, source: String):
	if FileAccess.file_exists(path):
		# Prefer the cached script resource and reload it in place. Replacing a
		# cached GDScript can leave the editor's Script Editor and scene resources
		# pointing at different objects, which is risky during later scene saves.
		var cached = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
		if cached is GDScript:
			if cached.get_source_code() == source:
				return cached
			var previous_source := str(cached.get_source_code())
			cached.set_source_code(source)
			if cached.reload(true) == OK and cached.get_source_code() == source:
				return cached
			cached.set_source_code(previous_source)
			cached.reload(true)
		for cache_mode in [ResourceLoader.CACHE_MODE_REPLACE, ResourceLoader.CACHE_MODE_IGNORE]:
			var loaded = ResourceLoader.load(path, "", cache_mode)
			if loaded is GDScript:
				if loaded.get_source_code() == source:
					return loaded
	var dynamic_script := GDScript.new()
	dynamic_script.set_source_code(source)
	var reload_error := dynamic_script.reload()
	if reload_error != OK:
		return null
	return dynamic_script


static func _snapshot_script_properties(node: Node) -> Dictionary:
	var values := {}
	if node == null:
		return values
	for property in node.get_property_list():
		if int(property.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			values[property.get("name")] = node.get(property.get("name"))
	return values


static func _restore_script_properties(node: Node, values: Dictionary) -> void:
	if node == null:
		return
	for property_name in values:
		node.set(property_name, values[property_name])


static func _restore_target_script(
	target: Node, previous_script, previous_properties: Dictionary
) -> void:
	if target == null:
		return
	target.set_script(previous_script)
	_restore_script_properties(target, previous_properties)


static func _read_source(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


static func _base_result() -> Dictionary:
	return {
		"ok": false,
		"errors": [],
		"warnings": [],
		"error_code": "",
		"error_text": "",
		"source": "",
		"path": "",
		"plan": {},
		"context": null,
		"generation": null,
		"validation": {},
		"metadata": {},
		"needs_confirmation": false,
		"applied": false,
		"skipped": false,
	}


static func _fail(result: Dictionary, category: String, code: String, message: String) -> Dictionary:
	result["ok"] = false
	result["error_code"] = code
	result["error_text"] = message
	result["errors"] = result.get("errors", [])
	result["errors"].append(_error(category, code, message, ""))
	return result


static func _error(category: String, code: String, message: String, symbol: String) -> Dictionary:
	var phase := "semantic"
	if category == "parse":
		phase = "parse"
	elif category == "file":
		phase = "file"
	elif category == "apply":
		phase = "apply"
	return {
		"category": category,
		"code": code,
		"message": message,
		"severity": "error",
		"symbol": symbol,
		"phase": phase,
	}


static func _plan_errors_as_errors(plan: Dictionary) -> Array:
	var errors: Array = []
	for message in plan.get("errors", []):
		errors.append(_error("semantic_extends", "invalid_inheritance_plan", str(message), ""))
	if errors.is_empty():
		errors.append(
			_error(
				"semantic_extends",
				"invalid_inheritance_plan",
				"Could not plan script inheritance for this node.",
				""
			)
		)
	return errors


static func _first_error_message(errors: Array) -> String:
	if errors.is_empty():
		return ""
	var first = errors[0]
	if first is Dictionary:
		return str(first.get("message", ""))
	return str(first)
