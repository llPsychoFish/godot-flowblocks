extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Preflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")
const Selection = preload("res://addons/block_code/script_adoption/script_adoption_selection.gd")
const Writer = preload("res://addons/block_code/script_adoption/script_adoption_writer.gd")
const AdoptionProvenanceScript = preload("res://addons/block_code/script_adoption/adoption_provenance.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockSerialization = preload("res://addons/block_code/serialization/block_serialization.gd")
const BlockSerializationTree = preload("res://addons/block_code/serialization/block_serialization_tree.gd")
const ManagedFunctionBaseline = preload("res://addons/block_code/script_coexistence/managed_function_baseline.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")
const ChangeDetector = preload("res://addons/block_code/script_sync/script_sync_change_detector.gd")

const TEST_ROOT := "user://phase4ea3_writer/"
const SOURCE_ROOT := TEST_ROOT + "source/"
const MANAGED_ROOT := TEST_ROOT + "generated/flowblocks/"
const SCENE_PATH := "res://tests/test_scene.tscn"
const DEFAULT_SCRIPT := (
	"extends Node2D\n"
	+ "var ready_count: int = 0\n"
	+ "var visual_ready_count: int = 0\n"
	+ "var health: int = 5\n\n"
	+ "func _ready():\n"
	+ "\tready_count += 1\n"
)

var _setup_counter: int = 0


func before_each() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SOURCE_ROOT))


func after_each() -> void:
	_remove_tree(TEST_ROOT)


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path + entry
			var child_abs := ProjectSettings.globalize_path(child)
			if dir.is_link(child_abs):
				DirAccess.remove_absolute(child_abs)
			elif dir.current_is_dir():
				_remove_tree(child + "/")
			else:
				DirAccess.remove_absolute(child_abs)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	file.store_string(text)
	file.close()


func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file := FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	file.store_buffer(bytes)
	file.close()


func _load_script(path: String):
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)


func _make_symlink(link_path: String, target_path: String) -> Error:
	var link_absolute := ProjectSettings.globalize_path(link_path)
	DirAccess.make_dir_recursive_absolute(link_absolute.get_base_dir())
	var dir_access := DirAccess.open(ProjectSettings.globalize_path("res://"))
	if dir_access == null:
		return ERR_CANT_CREATE
	return dir_access.create_link(ProjectSettings.globalize_path(target_path), link_absolute)


func _make_block_script(version: int = 1, visual_code: String = "visual_ready_count += 5"):
	var block_script = BlockScriptSerializationScript.new("Node2D", [], [], "", version)
	if not visual_code.is_empty():
		var ready_root = BlockSerialization.new(&"ready")
		var raw = BlockSerialization.new(&"raw_code")
		raw.raw_code = visual_code
		ready_root.children.append(raw)
		var tree = BlockSerializationTree.new(ready_root)
		block_script.block_serialization_trees.append(tree)
	return block_script


func _setup(source_text: String = DEFAULT_SCRIPT, visual_code: String = "visual_ready_count += 5", version: int = 1, bytes_override = null) -> Dictionary:
	_setup_counter += 1
	var node_name := "Player%d" % _setup_counter
	var original_path := SOURCE_ROOT + "player_%d.gd" % _setup_counter
	if bytes_override != null:
		_write_bytes(original_path, bytes_override)
	else:
		_write_text(original_path, source_text)
	var original_script = _load_script(original_path)
	assert_not_null(original_script)
	var root := Node.new()
	root.name = "Root"
	var target := Node2D.new()
	target.name = node_name
	root.add_child(target)
	target.owner = root
	target.set_script(original_script)
	var block_script = _make_block_script(version, visual_code)
	var block_code = BlockCode.new()
	block_code.name = "BlockCode"
	target.add_child(block_code)
	block_code.block_script = block_script
	return {
		"root": root,
		"target": target,
		"block_code": block_code,
		"block_script": block_script,
		"original_script": original_script,
		"original_path": original_path,
		"node_name": node_name,
	}


func _confirmed_report(preflight: Dictionary, selected_names: Array = []) -> Dictionary:
	var selection = Selection.new()
	selection.setup(preflight)
	for entry in preflight.get("functions", []):
		if str(entry.get("classification", "")) == Preflight.CLASS_REVIEW_REQUIRED:
			selection.acknowledge_review(str(entry.get("name", "")), true)
	var names: Array = selected_names
	if names.is_empty():
		names = ["_ready"]
	for name in names:
		var select_result: Dictionary = selection.select_function(name, true)
		assert_true(select_result["ok"], str(select_result.get("message", "")))
	var confirm: Dictionary = selection.confirm_selection()
	assert_true(confirm["ok"], str(confirm.get("message", "")))
	return confirm["report"]


func _fresh_preflight(block_code) -> Dictionary:
	return Preflight.analyze(block_code, SCENE_PATH)


func _options(preflight: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var acks: Array = []
	for item in preflight.get("review_items", []):
		var code := str(item.get("code", ""))
		if not code.is_empty() and not acks.has(code):
			acks.append(code)
	for warning in preflight.get("warnings", []):
		var code := str(warning.get("code", ""))
		if not code.is_empty() and not acks.has(code):
			acks.append(code)
	var options := {
		"managed_root": MANAGED_ROOT,
		"acknowledged_review_items": acks,
	}
	for key in extra:
		options[key] = extra[key]
	return options


func _cleanup_scene(setup: Dictionary) -> void:
	var root: Node = setup["root"]
	if is_instance_valid(root):
		if root.is_inside_tree() and root.get_parent() != null:
			root.get_parent().remove_child(root)
		root.free()


func test_prepare_is_read_only_and_reports_pending_ownership() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	var original_bytes_before := FileAccess.get_file_as_bytes(original_path)
	var result: Dictionary = Writer.prepare(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["prepared"])
	assert_false(result["ownership_established"])
	assert_false(result["lifecycle_extraction_completed"])
	assert_eq(result["ownership_state"], AdoptionProvenanceScript.STATE_OWNERSHIP_READY)
	var generated_path := str(result["generated_path"])
	var adopted_base_path := str(result["adopted_base_path"])
	assert_true(generated_path.begins_with(MANAGED_ROOT))
	assert_true(adopted_base_path.begins_with(MANAGED_ROOT))
	assert_ne(generated_path, adopted_base_path)
	assert_false(FileAccess.file_exists(generated_path))
	assert_false(FileAccess.file_exists(adopted_base_path))
	assert_false(
		DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT))
	)
	assert_eq(setup["target"].get_script(), setup["original_script"])
	assert_eq(str(setup["block_script"].generated_script_path), "")
	assert_null(setup["block_script"].adoption_provenance)
	assert_eq(FileAccess.get_file_as_bytes(original_path), original_bytes_before)
	assert_string_contains(str(result["generated_source"]), "extends \"%s\"" % adopted_base_path)
	assert_string_contains(str(result["generated_source"]), "super._ready()")
	assert_false(str(result["generated_source"]).contains("ready_count += 1"))
	assert_false(result["baselines"].is_empty())
	_cleanup_scene(setup)


func test_commit_establishes_ownership_without_extracting_lifecycle() -> void:
	var setup := _setup()
	var target: Node2D = setup["target"]
	target.health = 42
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	var original_bytes := FileAccess.get_file_as_bytes(original_path)
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["ownership_established"])
	assert_false(result["lifecycle_extraction_completed"])
	assert_eq(result["ownership_state"], AdoptionProvenanceScript.STATE_OWNERSHIP_READY)
	assert_string_contains(str(result["message"]), "Ownership established")
	assert_string_contains(str(result["message"]), "Lifecycle extraction is not completed")
	var generated_path := str(result["generated_path"])
	var adopted_base_path := str(result["adopted_base_path"])
	assert_true(FileAccess.file_exists(generated_path))
	assert_true(FileAccess.file_exists(adopted_base_path))
	assert_eq(FileAccess.get_file_as_bytes(adopted_base_path), original_bytes)
	assert_eq(FileAccess.get_file_as_bytes(original_path), original_bytes)
	var generated_source := FileAccess.get_file_as_string(generated_path)
	var parsed := Identity.parse_header(generated_source)
	assert_true(parsed["valid"])
	assert_true(parsed["supported"])
	assert_eq(parsed["source_id"], str(result["source_id"]))
	assert_eq(str(target.get_script().resource_path), generated_path)
	assert_eq(str(target.get_script().get_base_script().resource_path), adopted_base_path)
	assert_eq(target.health, 42)
	assert_true(target.has_method("_ready"))
	assert_eq(str(block_script.generated_script_path), generated_path)
	assert_eq(str(block_script.generated_base_script_path), adopted_base_path)
	assert_eq(block_script.generated_script, generated_source)
	assert_eq(int(block_script.version), 1)
	var provenance = block_script.adoption_provenance
	assert_not_null(provenance)
	assert_eq(provenance.state, AdoptionProvenanceScript.STATE_OWNERSHIP_READY)
	assert_true(provenance.has_ownership_ready())
	assert_eq(provenance.original_script_path, original_path)
	assert_eq(provenance.original_script_sha256, Identity.compute_bytes_sha256(original_bytes))
	assert_eq(provenance.adopted_base_path, adopted_base_path)
	assert_eq(provenance.adopted_base_sha256, Identity.compute_bytes_sha256(original_bytes))
	assert_eq(provenance.generated_source_id, str(result["source_id"]))
	assert_eq(provenance.scene_path, SCENE_PATH)
	assert_eq(provenance.node_path, str(setup["node_name"]))
	assert_eq(Array(provenance.selected_functions), ["_ready"])
	assert_true(Array(provenance.acknowledged_review_items).has("reference_scan_limitations"))
	var adopted_source := FileAccess.get_file_as_string(adopted_base_path)
	assert_string_contains(adopted_source, "ready_count += 1")
	assert_string_contains(generated_source, "super._ready()")
	assert_false(generated_source.contains("ready_count += 1"))
	assert_false(block_script.managed_function_baselines.is_empty())
	assert_eq(Array(result["managed_hooks"]), ["_flowblocks_on_ready"])
	assert_eq(Array(result["managed_functions"]), [])
	var baseline_names: Array = []
	for baseline in block_script.managed_function_baselines:
		baseline_names.append(str(baseline.function_name))
		assert_true(str(baseline.section_id).begins_with("hook:"))
		assert_string_contains(str(baseline.source), "func _flowblocks_on_ready")
		assert_false(str(baseline.source).contains("func _ready"))
	assert_eq(baseline_names, ["_flowblocks_on_ready"])
	assert_false(baseline_names.has("_ready"))
	assert_false(baseline_names.has("_flowblocks_connect_signals"))
	var change_report: Dictionary = ChangeDetector.detect_changes(generated_source, block_script)
	assert_false(change_report["changes_detected"])
	var edited_source := generated_source.replace("visual_ready_count += 5", "visual_ready_count += 6")
	var edited_report: Dictionary = ChangeDetector.detect_changes(edited_source, block_script)
	assert_true(edited_report["changes_detected"])
	_cleanup_scene(setup)


func test_commit_rejects_changed_original_bytes_before_writing() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	_write_text(original_path, DEFAULT_SCRIPT + "\n# changed after selection\n")
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Writer.ERROR_SOURCE_CHANGED)
	assert_eq(setup["target"].get_script(), setup["original_script"])
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	_cleanup_scene(setup)


func test_commit_rejects_selected_function_missing_or_unacceptable() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var missing_report := report.duplicate(true)
	missing_report["selected_functions"] = ["missing_function"]
	var missing_result: Dictionary = Writer.commit(
		block_code, missing_report, SCENE_PATH, _options(preflight)
	)
	assert_false(missing_result["ok"])
	assert_eq(missing_result["error_code"], Writer.ERROR_STALE_PREFLIGHT)
	var blocked_function := ""
	for entry in preflight.get("functions", []):
		if str(entry.get("classification", "")) == Preflight.CLASS_BLOCKED:
			blocked_function = str(entry.get("name", ""))
			break
	if not blocked_function.is_empty():
		var blocked_report := report.duplicate(true)
		blocked_report["selected_functions"] = [blocked_function]
		var blocked_result: Dictionary = Writer.commit(
			block_code, blocked_report, SCENE_PATH, _options(preflight)
		)
		assert_false(blocked_result["ok"])
		assert_eq(blocked_result["error_code"], Writer.ERROR_STALE_PREFLIGHT)
	var failed_setup := _setup(
		DEFAULT_SCRIPT + "\nfunc helper() -> void:\n\tpass\n"
	)
	var failed_block_code = failed_setup["block_code"]
	var failed_preflight := _fresh_preflight(failed_block_code)
	var failed_report := _confirmed_report(failed_preflight)
	failed_report["selected_functions"] = ["helper"]
	var failed_result: Dictionary = Writer.commit(
		failed_block_code, failed_report, SCENE_PATH, _options(failed_preflight)
	)
	assert_false(failed_result["ok"])
	assert_eq(failed_result["error_code"], Writer.ERROR_STALE_PREFLIGHT)
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	_cleanup_scene(failed_setup)
	_cleanup_scene(setup)


func test_commit_rejects_unconfirmed_or_stale_selection_report() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var unconfirmed := report.duplicate(true)
	unconfirmed["confirmed"] = false
	var unconfirmed_result: Dictionary = Writer.commit(
		block_code, unconfirmed, SCENE_PATH, _options(preflight)
	)
	assert_false(unconfirmed_result["ok"])
	assert_eq(unconfirmed_result["error_code"], Writer.ERROR_SELECTION_NOT_CONFIRMED)
	var no_hash := report.duplicate(true)
	no_hash["source_sha256"] = ""
	var no_hash_result: Dictionary = Writer.commit(
		block_code, no_hash, SCENE_PATH, _options(preflight)
	)
	assert_false(no_hash_result["ok"])
	assert_eq(no_hash_result["error_code"], Writer.ERROR_STALE_PREFLIGHT)
	var wrong_path := report.duplicate(true)
	wrong_path["original_script"] = SOURCE_ROOT + "other.gd"
	var wrong_path_result: Dictionary = Writer.commit(
		block_code, wrong_path, SCENE_PATH, _options(preflight)
	)
	assert_false(wrong_path_result["ok"])
	assert_eq(wrong_path_result["error_code"], Writer.ERROR_STALE_PREFLIGHT)
	_cleanup_scene(setup)


func test_acknowledgements_are_validated_against_fresh_findings() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var missing_ack_options := _options(preflight)
	missing_ack_options["acknowledged_review_items"] = []
	var missing_result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, missing_ack_options
	)
	assert_false(missing_result["ok"])
	assert_eq(missing_result["error_code"], Writer.ERROR_ACKNOWLEDGEMENT_REQUIRED)
	var bogus_options := _options(preflight)
	bogus_options["acknowledged_review_items"] = [
		"bogus_not_a_finding",
		"reference_scan_limitations",
	]
	var bogus_result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, bogus_options
	)
	assert_false(bogus_result["ok"])
	assert_eq(bogus_result["error_code"], Writer.ERROR_INVALID_ACKNOWLEDGEMENT)
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	_cleanup_scene(setup)


func test_restricted_features_are_blocked_before_writing() -> void:
	var cases := [
		{
			"name": "tool",
			"source": "@tool\n" + DEFAULT_SCRIPT,
		},
		{
			"name": "dynamic_load",
			"source": (
				"extends Node2D\n"
				+ "var ready_count: int = 0\n"
				+ "var visual_ready_count: int = 0\n"
				+ "func _ready():\n"
				+ "\tvar path = \"user://something.gd\"\n"
				+ "\tload(path)\n"
			),
		},
		{
			"name": "path_sensitive",
			"source": (
				"extends Node2D\n"
				+ "var ready_count: int = 0\n"
				+ "var visual_ready_count: int = 0\n"
				+ "func _ready():\n"
				+ "\tready_count += get_script().resource_path.length()\n"
			),
		},
	]
	for case_data in cases:
		var case_name := str(case_data["name"])
		var case_setup := _setup(str(case_data["source"]))
		var case_block_code = case_setup["block_code"]
		var case_preflight := _fresh_preflight(case_block_code)
		if bool(case_preflight.get("ok", false)):
			var case_report := _confirmed_report(case_preflight)
			var case_result: Dictionary = Writer.commit(
				case_block_code,
				case_report,
				SCENE_PATH,
				_options(case_preflight)
			)
			assert_false(case_result["ok"], case_name)
			assert_eq(case_result["error_code"], Writer.ERROR_BLOCKED_FEATURE, case_name)
			assert_eq(case_setup["target"].get_script(), case_setup["original_script"], case_name)
			_cleanup_scene(case_setup)
		else:
			fail_test("Preflight unexpectedly failed for %s: %s" % [case_name, case_preflight.get("message", "")])
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))


func test_commit_refuses_existing_managed_paths_without_overwrite() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var prepared: Dictionary = Writer.prepare(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_true(prepared["ok"], str(prepared.get("error", "")))
	var existing_path := str(prepared["adopted_base_path"])
	_write_bytes(existing_path, "existing adopted base\n".to_utf8_buffer())
	var existing_bytes := FileAccess.get_file_as_bytes(existing_path)
	var original_bytes := FileAccess.get_file_as_bytes(str(setup["original_path"]))
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Writer.ERROR_PATH_COLLISION)
	assert_eq(FileAccess.get_file_as_bytes(existing_path), existing_bytes)
	assert_eq(FileAccess.get_file_as_bytes(str(setup["original_path"])), original_bytes)
	assert_eq(setup["target"].get_script(), setup["original_script"])
	assert_false(FileAccess.file_exists(str(prepared["generated_path"])))
	_cleanup_scene(setup)


func test_failure_after_adopted_base_write_rolls_back_files_and_dirs() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	var original_bytes := FileAccess.get_file_as_bytes(original_path)
	var hook := func(stage: String, _context):
		if stage == Writer.STAGE_AFTER_ADOPTED_BASE_WRITE:
			return {"ok": false, "error_code": "injected_base_failure", "error": "Injected base failure."}
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], "injected_base_failure")
	assert_eq(result["failed_stage"], Writer.STAGE_AFTER_ADOPTED_BASE_WRITE)
	assert_true(result["rollback_ok"])
	var generated_path := str(result["generated_path"])
	var adopted_base_path := str(result["adopted_base_path"])
	assert_false(FileAccess.file_exists(generated_path))
	assert_false(FileAccess.file_exists(adopted_base_path))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	assert_eq(FileAccess.get_file_as_bytes(original_path), original_bytes)
	assert_eq(setup["target"].get_script(), setup["original_script"])
	assert_eq(str(block_script.generated_script_path), "")
	assert_null(block_script.adoption_provenance)
	assert_true(block_script.managed_function_baselines.is_empty())
	_cleanup_scene(setup)


func test_failure_after_generated_write_cleans_temp_and_created_dirs() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var hook := func(stage: String, _context):
		if stage == Writer.STAGE_AFTER_GENERATED_WRITE:
			return {"ok": false, "error_code": "injected_generated_failure", "error": "Injected generated failure."}
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], "injected_generated_failure")
	assert_eq(result["failed_stage"], Writer.STAGE_AFTER_GENERATED_WRITE)
	assert_true(result["rollback_ok"])
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	_cleanup_scene(setup)


func test_failure_during_generated_write_rolls_back_base_and_temps() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var rename_calls := [0]
	var rename_override := func(from_absolute: String, to_absolute: String) -> int:
		rename_calls[0] += 1
		if rename_calls[0] == 2:
			return ERR_FILE_CANT_WRITE
		return DirAccess.rename_absolute(from_absolute, to_absolute)
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"rename_override": rename_override})
	)
	assert_false(result["ok"])
	assert_eq(result["failed_stage"], Writer.STAGE_AFTER_ADOPTED_BASE_WRITE)
	assert_true(result["rollback_ok"])
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	assert_eq(setup["target"].get_script(), setup["original_script"])
	_cleanup_scene(setup)


func test_failure_after_attach_restores_target_and_serialization() -> void:
	var setup := _setup(DEFAULT_SCRIPT, "visual_ready_count += 5", 3)
	var target: Node2D = setup["target"]
	target.health = 77
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var old_baseline = ManagedFunctionBaseline.new(
		"old_hook", "hook:_flowblocks_on_old", "func old_hook():\n\tpass\n", "old_hash", 0
	)
	block_script.managed_function_baselines.append(old_baseline)
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var hook := func(stage: String, _context):
		if stage == Writer.STAGE_AFTER_ATTACH:
			return {"ok": false, "error_code": "injected_attach_failure", "error": "Injected attach failure."}
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], "injected_attach_failure")
	assert_eq(result["failed_stage"], Writer.STAGE_AFTER_ATTACH)
	assert_true(result["rollback_ok"])
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	assert_eq(target.get_script(), setup["original_script"])
	assert_eq(target.health, 77)
	assert_eq(int(block_script.version), 3)
	assert_eq(str(block_script.generated_script_path), "")
	assert_eq(str(block_script.generated_base_script_path), "")
	assert_eq(block_script.generated_script, "")
	assert_eq(block_script.managed_function_baselines.size(), 1)
	assert_eq(str(block_script.managed_function_baselines[0].function_name), "old_hook")
	assert_null(block_script.adoption_provenance)
	_cleanup_scene(setup)


func test_failure_after_metadata_restores_metadata_baselines_and_provenance() -> void:
	var setup := _setup(DEFAULT_SCRIPT, "visual_ready_count += 5", 3)
	var target: Node2D = setup["target"]
	target.health = 13
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var old_baseline = ManagedFunctionBaseline.new(
		"old_hook", "hook:_flowblocks_on_old", "func old_hook():\n\tpass\n", "old_hash", 0
	)
	block_script.managed_function_baselines.append(old_baseline)
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var hook := func(stage: String, _context):
		if stage == Writer.STAGE_AFTER_METADATA:
			return {"ok": false, "error_code": "injected_metadata_failure", "error": "Injected metadata failure."}
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], "injected_metadata_failure")
	assert_eq(result["failed_stage"], Writer.STAGE_AFTER_METADATA)
	assert_true(result["rollback_ok"])
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	assert_eq(target.get_script(), setup["original_script"])
	assert_eq(target.health, 13)
	assert_eq(int(block_script.version), 3)
	assert_eq(str(block_script.generated_script_path), "")
	assert_eq(str(block_script.generated_base_script_path), "")
	assert_eq(block_script.generated_script, "")
	assert_eq(block_script.managed_function_baselines.size(), 1)
	assert_eq(str(block_script.managed_function_baselines[0].function_name), "old_hook")
	assert_null(block_script.adoption_provenance)
	_cleanup_scene(setup)


func test_commit_rejects_symlinked_managed_root_before_writing() -> void:
	var setup := _setup()
	var target: Node2D = setup["target"]
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	var original_bytes := FileAccess.get_file_as_bytes(original_path)
	var real_root := TEST_ROOT + "real_managed/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(real_root))
	var linked_root := MANAGED_ROOT.trim_suffix("/")
	assert_eq(_make_symlink(linked_root, real_root), OK)
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Writer.ERROR_UNSAFE_MANAGED_PATH)
	assert_eq(FileAccess.get_file_as_bytes(original_path), original_bytes)
	assert_eq(target.get_script(), setup["original_script"])
	assert_eq(str(setup["block_script"].generated_script_path), "")
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(real_root + "tests")))
	_cleanup_scene(setup)


func test_commit_rejects_symlink_introduced_after_prepare_before_copy() -> void:
	var setup := _setup()
	var target: Node2D = setup["target"]
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	var original_bytes := FileAccess.get_file_as_bytes(original_path)
	var outside_dir := TEST_ROOT + "outside/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(outside_dir))
	var link_errors: Array = []
	var hook := func(stage: String, _context):
		if stage == Writer.STAGE_BEFORE_ADOPTED_BASE_WRITE:
			link_errors.append(_make_symlink(MANAGED_ROOT + "tests", outside_dir))
			return {"ok": true}
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Writer.ERROR_UNSAFE_MANAGED_PATH)
	assert_eq(result["failed_stage"], Writer.STAGE_BEFORE_ADOPTED_BASE_WRITE)
	assert_true(result["rollback_ok"])
	assert_null(result.get("base_write_result"))
	assert_eq(link_errors, [OK])
	assert_true(DirAccess.open(ProjectSettings.globalize_path("res://")).is_link(ProjectSettings.globalize_path(MANAGED_ROOT + "tests")))
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	var outside_files: Array = []
	var outside_access := DirAccess.open(outside_dir)
	if outside_access != null:
		outside_access.list_dir_begin()
		var entry := outside_access.get_next()
		while entry != "":
			if entry != "." and entry != "..":
				outside_files.append(entry)
			entry = outside_access.get_next()
		outside_access.list_dir_end()
	assert_true(outside_files.is_empty())
	assert_eq(FileAccess.get_file_as_bytes(original_path), original_bytes)
	assert_eq(target.get_script(), setup["original_script"])
	_cleanup_scene(setup)


func test_commit_rechecks_original_after_adopted_base_write() -> void:
	var setup := _setup()
	var target: Node2D = setup["target"]
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	var changed_bytes := (DEFAULT_SCRIPT + "\n# changed after base copy\n").to_utf8_buffer()
	var hook := func(stage: String, _context):
		if stage == Writer.STAGE_AFTER_ADOPTED_BASE_WRITE:
			_write_bytes(original_path, changed_bytes)
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Writer.ERROR_SOURCE_CHANGED)
	assert_eq(result["failed_stage"], Writer.STAGE_AFTER_ADOPTED_BASE_WRITE)
	assert_true(result["rollback_ok"])
	assert_false(result.has("generated_write_result"))
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	assert_eq(FileAccess.get_file_as_bytes(original_path), changed_bytes)
	assert_eq(target.get_script(), setup["original_script"])
	assert_eq(str(block_script.generated_script_path), "")
	assert_null(block_script.adoption_provenance)
	assert_true(block_script.managed_function_baselines.is_empty())
	_cleanup_scene(setup)


func test_final_verification_rejects_tampered_adopted_base() -> void:
	var setup := _setup()
	var target: Node2D = setup["target"]
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var hook := func(stage: String, context):
		if stage == Writer.STAGE_AFTER_METADATA:
			_write_bytes(str(context["adopted_base_path"]), "tampered base\n".to_utf8_buffer())
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Writer.ERROR_FINAL_VERIFICATION_FAILED)
	assert_eq(result["failed_stage"], Writer.STAGE_AFTER_METADATA)
	assert_false(result["ownership_established"])
	assert_eq(target.get_script(), setup["original_script"])
	assert_null(block_script.adoption_provenance)
	assert_eq(str(block_script.generated_script_path), "")
	_cleanup_scene(setup)


func test_final_verification_rejects_tampered_generated_script() -> void:
	var setup := _setup()
	var target: Node2D = setup["target"]
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var hook := func(stage: String, context):
		if stage == Writer.STAGE_AFTER_METADATA:
			_write_bytes(str(context["generated_path"]), "tampered generated\n".to_utf8_buffer())
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Writer.ERROR_FINAL_VERIFICATION_FAILED)
	assert_eq(result["failed_stage"], Writer.STAGE_AFTER_METADATA)
	assert_false(result["ownership_established"])
	assert_eq(target.get_script(), setup["original_script"])
	assert_null(block_script.adoption_provenance)
	assert_eq(str(block_script.generated_script_path), "")
	_cleanup_scene(setup)


func test_commit_preserves_exact_bytes_for_bom_crlf_non_ascii_and_no_final_newline() -> void:
	var source_without_bom := (
		"extends Node2D\r\n"
		+ "var ready_count: int = 0\r\n"
		+ "var visual_ready_count: int = 0\r\n"
		+ "# café 日本語\r\n"
		+ "func _ready():\r\n"
		+ "\tready_count += 1"
	)
	var raw_bytes := PackedByteArray([0xEF, 0xBB, 0xBF]) + source_without_bom.to_utf8_buffer()
	var setup := _setup(source_without_bom, "visual_ready_count += 5", 1, raw_bytes)
	var target: Node2D = setup["target"]
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_true(result["ok"], str(result.get("error", "")))
	var adopted_base_path := str(result["adopted_base_path"])
	assert_eq(FileAccess.get_file_as_bytes(adopted_base_path), raw_bytes)
	assert_eq(FileAccess.get_file_as_bytes(original_path), raw_bytes)
	assert_eq(str(result["base_write_result"]["original_sha256"]), Identity.compute_bytes_sha256(raw_bytes))
	assert_eq(str(result["base_write_result"]["adopted_sha256"]), Identity.compute_bytes_sha256(raw_bytes))
	assert_eq(
		setup["block_script"].adoption_provenance.adopted_base_sha256,
		Identity.compute_bytes_sha256(raw_bytes)
	)
	assert_true(result["has_bom"])
	target._ready()
	assert_eq(target.ready_count, 1)
	assert_eq(target.visual_ready_count, 5)
	_cleanup_scene(setup)


func test_commit_rejects_invalid_source_bytes_before_writing() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	_write_bytes(original_path, PackedByteArray([0xFF, 0xFE, 0x23, 0x00, 0x00, 0x00]))
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_false(result["ok"])
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	assert_eq(setup["target"].get_script(), setup["original_script"])
	_cleanup_scene(setup)


func test_commit_revalidates_original_bytes_after_prepare_before_copy() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_path := str(setup["original_path"])
	var hook := func(stage: String, _context):
		if stage == Writer.STAGE_BEFORE_ADOPTED_BASE_WRITE:
			var file := FileAccess.open(original_path, FileAccess.WRITE)
			file.store_string(DEFAULT_SCRIPT + "\n# changed after prepare\n")
			file.close()
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Writer.ERROR_SOURCE_CHANGED)
	assert_true(result["rollback_ok"])
	assert_null(result.get("base_write_result"))
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	assert_eq(setup["target"].get_script(), setup["original_script"])
	_cleanup_scene(setup)


func test_rollback_preserves_preexisting_directory_and_unowned_files() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var prepared: Dictionary = Writer.prepare(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_true(prepared["ok"], str(prepared.get("error", "")))
	var original_bytes := FileAccess.get_file_as_bytes(str(setup["original_path"]))
	var parent_dir := str(prepared["adopted_base_path"]).get_base_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(parent_dir))
	var sentinel_path := parent_dir + "/not_owned_by_transaction.txt"
	_write_bytes(sentinel_path, "keep sentinel\n".to_utf8_buffer())
	var hook := func(stage: String, _context):
		if stage == Writer.STAGE_AFTER_GENERATED_WRITE:
			return {"ok": false, "error_code": "injected_cleanup_failure", "error": "Injected cleanup failure."}
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_true(result["rollback_ok"])
	assert_true(FileAccess.file_exists(sentinel_path))
	assert_eq(FileAccess.get_file_as_string(sentinel_path), "keep sentinel\n")
	assert_true(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(parent_dir)))
	assert_eq(FileAccess.get_file_as_bytes(str(setup["original_path"])), original_bytes)
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	var remaining_files: Array = []
	var directory := DirAccess.open(parent_dir)
	if directory != null:
		directory.list_dir_begin()
		var entry := directory.get_next()
		while entry != "":
			if entry != "." and entry != "..":
				remaining_files.append(entry)
			entry = directory.get_next()
		directory.list_dir_end()
	assert_eq(remaining_files, ["not_owned_by_transaction.txt"])
	_cleanup_scene(setup)


func test_rollback_reports_directory_cleanup_failure_and_keeps_unowned_file() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var target: Node2D = setup["target"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_bytes := FileAccess.get_file_as_bytes(str(setup["original_path"]))
	var unowned_paths: Array = []
	var hook := func(stage: String, context):
		if stage == Writer.STAGE_AFTER_GENERATED_WRITE:
			var parent_dir := str(context["adopted_base_path"]).get_base_dir()
			var unowned_path := parent_dir + "/unowned_during_transaction.txt"
			unowned_paths.append(unowned_path)
			_write_bytes(unowned_path, "unowned\n".to_utf8_buffer())
			return {
				"ok": false,
				"error_code": "injected_cleanup_failure",
				"error": "Injected cleanup failure.",
			}
		return {"ok": true}
	var result: Dictionary = Writer.commit(
		block_code,
		report,
		SCENE_PATH,
		_options(preflight, {"failure_hook": hook})
	)
	assert_false(result["ok"])
	assert_false(result["rollback_ok"])
	assert_false(result["rollback_errors"].is_empty())
	var has_directory_error := false
	for rollback_error in result["rollback_errors"]:
		if str(rollback_error.get("code", "")) == "directory_cleanup_failed":
			has_directory_error = true
	assert_true(has_directory_error)
	assert_eq(unowned_paths.size(), 1)
	assert_true(FileAccess.file_exists(str(unowned_paths[0])))
	assert_eq(FileAccess.get_file_as_string(str(unowned_paths[0])), "unowned\n")
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_eq(FileAccess.get_file_as_bytes(str(setup["original_path"])), original_bytes)
	assert_eq(target.get_script(), setup["original_script"])
	_cleanup_scene(setup)


func test_lifecycle_execution_count_with_generated_chain_and_super_dispatch() -> void:
	var parent_path := SOURCE_ROOT + "parent.gd"
	_write_text(
		parent_path,
		(
			"extends Node2D\n"
			+ "var parent_ready_count: int = 0\n"
			+ "func _ready():\n"
			+ "\tparent_ready_count += 1\n"
		)
	)
	var child_source := (
		"extends \"%s\"\n"
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "func _ready():\n"
		+ "\tsuper._ready()\n"
		+ "\tready_count += 1\n"
	) % parent_path
	var setup := _setup(child_source, "visual_ready_count += 5")
	var target: Node2D = setup["target"]
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_bytes := FileAccess.get_file_as_bytes(str(setup["original_path"]))
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["ownership_established"])
	assert_false(result["lifecycle_extraction_completed"])
	assert_eq(FileAccess.get_file_as_bytes(str(setup["original_path"])), original_bytes)
	assert_eq(str(target.get_script().resource_path), str(result["generated_path"]))
	assert_eq(str(target.get_script().get_base_script().resource_path), str(result["adopted_base_path"]))
	var root: Node = setup["root"]
	var scene_tree := Engine.get_main_loop() as SceneTree
	assert_not_null(scene_tree)
	scene_tree.root.add_child(root)
	assert_eq(target.ready_count, 1)
	assert_eq(target.parent_ready_count, 1)
	assert_eq(target.visual_ready_count, 5)
	scene_tree.root.remove_child(root)
	target._ready()
	assert_eq(target.ready_count, 2)
	assert_eq(target.parent_ready_count, 2)
	assert_eq(target.visual_ready_count, 10)
	var adopted_source := FileAccess.get_file_as_string(str(result["adopted_base_path"]))
	var generated_source := FileAccess.get_file_as_string(str(result["generated_path"]))
	assert_eq(adopted_source.count("func _ready()"), 1)
	assert_string_contains(adopted_source, "super._ready()")
	assert_string_contains(adopted_source, "ready_count += 1")
	assert_string_contains(generated_source, "func _ready()")
	assert_string_contains(generated_source, "super._ready()")
	assert_string_contains(generated_source, "func _flowblocks_on_ready()")
	assert_eq(generated_source.count("func _ready()"), 1)
	assert_false(generated_source.contains("parent_ready_count += 1"))
	assert_false(generated_source.contains("ready_count += 1"))
	_cleanup_scene(setup)


func test_collision_validation_failure_rolls_back_written_files() -> void:
	var setup := _setup()
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var collision_variables: Array[VariableDefinition] = [
		VariableDefinition.new("visual_ready_count", TYPE_INT)
	]
	block_script.variables = collision_variables
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight)
	var original_bytes := FileAccess.get_file_as_bytes(str(setup["original_path"]))
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Writer.ERROR_COLLISION_FAILED)
	assert_eq(result["failed_stage"], Writer.STAGE_AFTER_VALIDATION)
	assert_true(result["rollback_ok"])
	assert_false(FileAccess.file_exists(str(result["generated_path"])))
	assert_false(FileAccess.file_exists(str(result["adopted_base_path"])))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)))
	assert_eq(FileAccess.get_file_as_bytes(str(setup["original_path"])), original_bytes)
	assert_eq(setup["target"].get_script(), setup["original_script"])
	assert_eq(str(block_script.generated_script_path), "")
	assert_eq(str(block_script.generated_base_script_path), "")
	assert_eq(block_script.generated_script, "")
	assert_null(block_script.adoption_provenance)
	assert_true(block_script.managed_function_baselines.is_empty())
	assert_eq(block_script.variables.size(), 1)
	_cleanup_scene(setup)


func test_commit_can_retry_after_rollback_at_same_managed_paths() -> void:
	for stage in [Writer.STAGE_AFTER_ATTACH, Writer.STAGE_AFTER_METADATA]:
		_remove_tree(MANAGED_ROOT)
		var setup := _setup()
		var target: Node2D = setup["target"]
		var block_code = setup["block_code"]
		var preflight := _fresh_preflight(block_code)
		var report := _confirmed_report(preflight)
		var original_bytes := FileAccess.get_file_as_bytes(str(setup["original_path"]))
		var hook := func(hook_stage: String, _context):
			if hook_stage == stage:
				return {
					"ok": false,
					"error_code": "injected_retry_failure",
					"error": "Injected retry failure at %s." % stage,
				}
			return {"ok": true}
		var first: Dictionary = Writer.commit(
			block_code,
			report,
			SCENE_PATH,
			_options(preflight, {"failure_hook": hook})
		)
		assert_false(first["ok"], str(stage))
		assert_eq(first["failed_stage"], stage)
		assert_true(first["rollback_ok"], str(stage))
		assert_false(FileAccess.file_exists(str(first["generated_path"])), str(stage))
		assert_false(FileAccess.file_exists(str(first["adopted_base_path"])), str(stage))
		assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)), str(stage))
		assert_eq(FileAccess.get_file_as_bytes(str(setup["original_path"])), original_bytes, str(stage))
		assert_eq(target.get_script(), setup["original_script"], str(stage))
		var second: Dictionary = Writer.commit(
			block_code, report, SCENE_PATH, _options(preflight)
		)
		assert_true(second["ok"], "%s retry: %s" % [stage, str(second.get("error", ""))])
		assert_true(second["ownership_established"], str(stage))
		assert_false(second["lifecycle_extraction_completed"], str(stage))
		assert_eq(str(target.get_script().resource_path), str(second["generated_path"]), str(stage))
		assert_eq(
			str(target.get_script().get_base_script().resource_path),
			str(second["adopted_base_path"]),
			str(stage)
		)
		assert_eq(FileAccess.get_file_as_bytes(str(setup["original_path"])), original_bytes, str(stage))
		target._ready()
		assert_eq(target.ready_count, 1, str(stage))
		assert_eq(target.visual_ready_count, 5, str(stage))
		_cleanup_scene(setup)


func test_original_script_bytes_are_unchanged_for_all_injected_failure_stages() -> void:
	var stages := [
		Writer.STAGE_BEFORE_ADOPTED_BASE_WRITE,
		Writer.STAGE_AFTER_ADOPTED_BASE_WRITE,
		Writer.STAGE_AFTER_GENERATED_WRITE,
		Writer.STAGE_AFTER_VALIDATION,
		Writer.STAGE_AFTER_ATTACH,
		Writer.STAGE_AFTER_METADATA,
	]
	for stage in stages:
		var setup := _setup(DEFAULT_SCRIPT, "visual_ready_count += 5", 3)
		var target: Node2D = setup["target"]
		target.health = 31
		var block_code = setup["block_code"]
		var block_script = setup["block_script"]
		var preflight := _fresh_preflight(block_code)
		var report := _confirmed_report(preflight)
		var original_path := str(setup["original_path"])
		var original_bytes := FileAccess.get_file_as_bytes(original_path)
		var hook := func(hook_stage: String, _context):
			if hook_stage == stage:
				return {
					"ok": false,
					"error_code": "injected_%s" % stage,
					"error": "Injected failure at %s." % stage,
				}
			return {"ok": true}
		var result: Dictionary = Writer.commit(
			block_code,
			report,
			SCENE_PATH,
			_options(preflight, {"failure_hook": hook})
		)
		assert_false(result["ok"], str(stage))
		assert_eq(result["failed_stage"], stage, str(stage))
		assert_true(result["rollback_ok"], str(stage))
		assert_eq(FileAccess.get_file_as_bytes(original_path), original_bytes, str(stage))
		assert_false(FileAccess.file_exists(str(result["generated_path"])), str(stage))
		assert_false(FileAccess.file_exists(str(result["adopted_base_path"])), str(stage))
		assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(MANAGED_ROOT)), str(stage))
		assert_eq(target.get_script(), setup["original_script"], str(stage))
		assert_eq(target.health, 31, str(stage))
		assert_eq(int(block_script.version), 3, str(stage))
		assert_eq(str(block_script.generated_script_path), "", str(stage))
		assert_eq(block_script.generated_script, "", str(stage))
		assert_null(block_script.adoption_provenance, str(stage))
		assert_true(block_script.managed_function_baselines.is_empty(), str(stage))
		_cleanup_scene(setup)
