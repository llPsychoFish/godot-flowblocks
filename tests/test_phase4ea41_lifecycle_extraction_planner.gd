extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Preflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")
const Selection = preload("res://addons/block_code/script_adoption/script_adoption_selection.gd")
const Writer = preload("res://addons/block_code/script_adoption/script_adoption_writer.gd")
const Planner = preload("res://addons/block_code/script_adoption/script_lifecycle_extraction_planner.gd")
const AdoptionProvenanceScript = preload("res://addons/block_code/script_adoption/adoption_provenance.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const BlockSerialization = preload("res://addons/block_code/serialization/block_serialization.gd")
const BlockSerializationTree = preload("res://addons/block_code/serialization/block_serialization_tree.gd")
const Parser = preload("res://addons/block_code/script_sync/gdscript_statement_parser.gd")

const TEST_ROOT := "user://phase4ea41_planner/"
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


func _setup(source_text: String = DEFAULT_SCRIPT, visual_code: String = "visual_ready_count += 5", version: int = 1) -> Dictionary:
	_setup_counter += 1
	var node_name := "Player%d" % _setup_counter
	var original_path := SOURCE_ROOT + "player_%d.gd" % _setup_counter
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


func _commit_setup(source_text: String = DEFAULT_SCRIPT, selected_names: Array = [], visual_code: String = "visual_ready_count += 5") -> Dictionary:
	var setup := _setup(source_text, visual_code)
	var block_code = setup["block_code"]
	var preflight := _fresh_preflight(block_code)
	var report := _confirmed_report(preflight, selected_names)
	var result: Dictionary = Writer.commit(
		block_code, report, SCENE_PATH, _options(preflight)
	)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["ownership_established"])
	setup["preflight"] = preflight
	setup["report"] = report
	setup["commit_result"] = result
	return setup


func _cleanup_scene(setup: Dictionary) -> void:
	var root: Node = setup["root"]
	if is_instance_valid(root):
		if root.is_inside_tree() and root.get_parent() != null:
			root.get_parent().remove_child(root)
		root.free()


func _reason_codes(entry: Dictionary) -> Array:
	var codes: Array = []
	for reason in entry.get("reasons", []):
		codes.append(str(reason.get("code", "")))
	return codes


func _managed_file_list() -> Array:
	var files: Array = []
	var root_abs := ProjectSettings.globalize_path(TEST_ROOT)
	if not DirAccess.dir_exists_absolute(root_abs):
		return files
	_collect_files(TEST_ROOT, files)
	files.sort()
	return files


func _collect_files(path: String, files: Array) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path + entry
			if dir.current_is_dir():
				_collect_files(child + "/", files)
			else:
				files.append(child)
		entry = dir.get_next()
	dir.list_dir_end()


func _snapshot_read_only_state(setup: Dictionary) -> Dictionary:
	var block_script = setup["block_script"]
	var block_code = setup["block_code"]
	var target: Node = setup["target"]
	var block_script_snapshot := {
		"generated_script": str(block_script.generated_script),
		"generated_script_path": str(block_script.generated_script_path),
		"generated_script_body_hash": str(block_script.generated_script_body_hash),
		"generated_base_script_path": str(block_script.generated_base_script_path),
		"version": int(block_script.version),
		"baselines_count": block_script.managed_function_baselines.size(),
		"trees_count": block_script.block_serialization_trees.size(),
		"tree_roots": [],
		"provenance": block_script.adoption_provenance.duplicate_provenance(),
		"provenance_fields": {
			"scene_path": str(block_script.adoption_provenance.scene_path),
			"node_path": str(block_script.adoption_provenance.node_path),
			"managed_bridge_names": block_script.adoption_provenance.get_managed_bridge_names(),
		},
	}
	for tree in block_script.block_serialization_trees:
		var root = tree.root
		var child_names: Array = []
		for child in root.children:
			child_names.append({
				"name": str(child.name),
				"raw_code": str(child.raw_code),
				"children_count": child.children.size(),
			})
		block_script_snapshot["tree_roots"].append({
			"name": str(root.name),
			"children": child_names,
		})
	return {
		"original_bytes": FileAccess.get_file_as_bytes(str(setup["original_path"])),
		"base_bytes": FileAccess.get_file_as_bytes(str(block_script.generated_base_script_path)),
		"generated_bytes": FileAccess.get_file_as_bytes(str(block_script.generated_script_path)),
		"files": _managed_file_list(),
		"block_script": block_script_snapshot,
		"block_code_block_script": block_code.block_script,
		"target_script": target.get_script(),
		"target_script_path": str(target.get_script().resource_path),
	}


func _assert_read_only_unchanged(setup: Dictionary, before: Dictionary) -> void:
	var block_script = setup["block_script"]
	var block_code = setup["block_code"]
	var target: Node = setup["target"]
	assert_eq(FileAccess.get_file_as_bytes(str(setup["original_path"])), before["original_bytes"])
	assert_eq(
		FileAccess.get_file_as_bytes(str(block_script.generated_base_script_path)),
		before["base_bytes"]
	)
	assert_eq(
		FileAccess.get_file_as_bytes(str(block_script.generated_script_path)),
		before["generated_bytes"]
	)
	assert_eq(_managed_file_list(), before["files"])
	var snapshot: Dictionary = before["block_script"]
	assert_eq(str(block_script.generated_script), snapshot["generated_script"])
	assert_eq(str(block_script.generated_script_path), snapshot["generated_script_path"])
	assert_eq(str(block_script.generated_script_body_hash), snapshot["generated_script_body_hash"])
	assert_eq(str(block_script.generated_base_script_path), snapshot["generated_base_script_path"])
	assert_eq(int(block_script.version), snapshot["version"])
	assert_eq(block_script.managed_function_baselines.size(), snapshot["baselines_count"])
	assert_eq(block_script.block_serialization_trees.size(), snapshot["trees_count"])
	var actual_roots: Array = []
	for tree in block_script.block_serialization_trees:
		var root = tree.root
		var child_names: Array = []
		for child in root.children:
			child_names.append({
				"name": str(child.name),
				"raw_code": str(child.raw_code),
				"children_count": child.children.size(),
			})
		actual_roots.append({"name": str(root.name), "children": child_names})
	assert_eq(actual_roots, snapshot["tree_roots"])
	assert_eq(block_code.block_script, before["block_code_block_script"])
	assert_eq(target.get_script(), before["target_script"])
	assert_eq(str(target.get_script().resource_path), before["target_script_path"])
	var provenance_before: AdoptionProvenanceScript = snapshot["provenance"]
	var provenance_after = block_script.adoption_provenance
	assert_eq(provenance_after.state, provenance_before.state)
	assert_eq(provenance_after.original_script_path, provenance_before.original_script_path)
	assert_eq(provenance_after.original_script_sha256, provenance_before.original_script_sha256)
	assert_eq(provenance_after.adopted_base_path, provenance_before.adopted_base_path)
	assert_eq(provenance_after.adopted_base_sha256, provenance_before.adopted_base_sha256)
	assert_eq(provenance_after.selected_functions, provenance_before.selected_functions)
	assert_eq(provenance_after.acknowledged_review_items, provenance_before.acknowledged_review_items)
	var provenance_fields: Dictionary = snapshot["provenance_fields"]
	assert_eq(str(provenance_after.scene_path), str(provenance_fields["scene_path"]))
	assert_eq(str(provenance_after.node_path), str(provenance_fields["node_path"]))
	assert_eq(provenance_after.get_managed_bridge_names(), provenance_fields["managed_bridge_names"])


func test_plan_no_super_extraction_is_read_only() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var commit_result: Dictionary = setup["commit_result"]
	var before := _snapshot_read_only_state(setup)

	var result: Dictionary = Planner.plan(block_code, setup["report"], SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["read_only"])
	assert_false(result["mutations_applied"])
	assert_true(result["complete"])
	assert_true(result["extraction_ready"])
	assert_eq(result["selected_functions"], ["_ready"])
	assert_eq(result["extractable_functions"], ["_ready"])
	assert_true(result["blocked_functions"].is_empty())

	var entry: Dictionary = result["function_by_name"]["_ready"]
	assert_eq(entry["classification"], Planner.CLASS_EXTRACTABLE)
	assert_eq(entry["kind"], "lifecycle")
	assert_true(entry["defined_in_base"])
	assert_true(entry["removed_from_base"])
	assert_true(entry["block_tree_present"])
	assert_true(entry["reasons"].is_empty())
	assert_true(entry["signature"]["ok"])
	assert_eq(entry["signature"]["actual_parameter_count"], 0)
	assert_string_contains(str(entry["transformed_body"]), "ready_count += 1")
	assert_true(entry["bridges"].is_empty())
	assert_true(entry["super_calls"].is_empty())
	assert_true(result["bridges"].is_empty())
	assert_eq(result["bridge_count"], 0)

	var wrapper_plan: Dictionary = result["wrapper_plan"]
	assert_false(wrapper_plan["automatic_parent_calls"])
	assert_false(wrapper_plan["automatic_super_calls"])
	assert_eq(wrapper_plan["parent_dispatch"], "explicit_bridges_only")
	assert_eq(wrapper_plan["wrappers"].size(), 1)
	var wrapper: Dictionary = wrapper_plan["wrappers_by_function"]["_ready"]
	assert_eq(wrapper["hook_name"], "_flowblocks_on_ready")
	assert_false(wrapper["automatic_parent_call"])
	assert_false(wrapper["automatic_super_call"])
	assert_false(wrapper["calls_parent"])
	assert_true(wrapper["existing_wrapper_present"])
	assert_true(wrapper["existing_wrapper_automatic_parent_call"])
	assert_true(wrapper["existing_wrapper_requires_super_removal"])

	var base_edit: Dictionary = result["base_edit"]
	assert_true(base_edit["ok"], str(base_edit.get("errors", "")))
	assert_true(base_edit["changed"])
	assert_true(base_edit["parse_ok"])
	assert_true(base_edit["coverage_complete"])
	assert_eq(base_edit["removed_functions"], ["_ready"])
	assert_true(base_edit["inserted_bridges"].is_empty())
	assert_eq(base_edit["base_sha256"], str(commit_result["adopted_base_sha256"]))
	var proposed_source := str(base_edit["proposed_source"])
	assert_false(proposed_source.contains("func _ready("))
	assert_false(proposed_source.contains("ready_count += 1"))
	assert_ne(str(base_edit["proposed_sha256"]), str(base_edit["base_sha256"]))
	assert_ne(proposed_source, FileAccess.get_file_as_string(block_script.generated_base_script_path))

	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_plan_validates_selection_report() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var report: Dictionary = setup["report"]
	var before := _snapshot_read_only_state(setup)

	var result: Dictionary = Planner.plan(block_code, report, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["complete"])

	block_code.block_script.adoption_provenance.selected_functions.append("_process")
	var before_bad := _snapshot_read_only_state(setup)
	var mismatch: Dictionary = Planner.plan(block_code, report, SCENE_PATH)
	assert_false(mismatch["ok"])
	assert_eq(mismatch["error_code"], Planner.ERROR_SELECTION_MISMATCH)
	_assert_read_only_unchanged(setup, before_bad)

	block_code.block_script.adoption_provenance.selected_functions.assign(["_ready"])
	var unconfirmed_report := report.duplicate(true)
	unconfirmed_report["confirmed"] = false
	var unconfirmed: Dictionary = Planner.plan(block_code, unconfirmed_report, SCENE_PATH)
	assert_false(unconfirmed["ok"])
	assert_eq(unconfirmed["error_code"], Planner.ERROR_SELECTION_MISMATCH)
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_explicit_lifecycle_super_calls_become_base_bridges() -> void:
	var parent_path := SOURCE_ROOT + "parent_lifecycle.gd"
	_write_text(
		parent_path,
		(
			"extends Node2D\n"
			+ "var parent_ready_count: int = 0\n"
			+ "var parent_process_count: int = 0\n"
			+ "func _ready():\n"
			+ "\tparent_ready_count += 1\n"
			+ "func _process(delta):\n"
			+ "\tparent_process_count += int(delta > 0.0)\n"
		)
	)
	var source := (
		"extends \"%s\"\n"
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "var process_count: int = 0\n"
		+ "func _ready():\n"
		+ "\tsuper._ready()\n"
		+ "\tready_count += 1\n"
		+ "func _process(delta):\n"
		+ "\tsuper._process(delta)\n"
		+ "\tprocess_count += 1\n"
	) % parent_path
	var setup := _commit_setup(source, ["_ready", "_process"])
	var block_code = setup["block_code"]
	var before := _snapshot_read_only_state(setup)

	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["complete"])
	assert_eq(result["extractable_functions"], ["_ready", "_process"])
	assert_true(result["blocked_functions"].is_empty())
	assert_eq(result["bridge_count"], 2)

	var ready_entry: Dictionary = result["function_by_name"]["_ready"]
	assert_eq(ready_entry["classification"], Planner.CLASS_EXTRACTABLE)
	assert_eq(ready_entry["super_calls"].size(), 1)
	var ready_call: Dictionary = ready_entry["super_calls"][0]
	assert_eq(ready_call["method"], "_ready")
	assert_eq(ready_call["syntax"], "super_method")
	assert_eq(ready_call["bridge_kind"], "statement")
	assert_eq(ready_call["bridge_name"], "_flowblocks_bridge_ready_1")
	assert_eq(ready_call["argument_count"], 0)
	assert_false(ready_call["expression_context"])
	assert_string_contains(str(ready_entry["transformed_body"]), "_flowblocks_bridge_ready_1()")
	assert_false(str(ready_entry["transformed_body"]).contains("super._ready"))

	var process_entry: Dictionary = result["function_by_name"]["_process"]
	assert_eq(process_entry["classification"], Planner.CLASS_EXTRACTABLE)
	assert_eq(process_entry["super_calls"].size(), 1)
	var process_call: Dictionary = process_entry["super_calls"][0]
	assert_eq(process_call["method"], "_process")
	assert_eq(process_call["bridge_kind"], "statement")
	assert_eq(process_call["bridge_name"], "_flowblocks_bridge_process_1")
	assert_eq(process_call["argument_count"], 1)
	assert_string_contains(str(process_entry["transformed_body"]), "_flowblocks_bridge_process_1(delta)")
	assert_false(str(process_entry["transformed_body"]).contains("super._process"))

	var bridge_by_name := {}
	for bridge in result["bridges"]:
		bridge_by_name[str(bridge["name"])] = bridge
	assert_eq(bridge_by_name.size(), 2)
	assert_string_contains(
		str(bridge_by_name["_flowblocks_bridge_ready_1"]["definition"]),
		"func _flowblocks_bridge_ready_1():"
	)
	assert_string_contains(
		str(bridge_by_name["_flowblocks_bridge_ready_1"]["definition"]),
		"super._ready()"
	)
	assert_string_contains(
		str(bridge_by_name["_flowblocks_bridge_process_1"]["definition"]),
		"func _flowblocks_bridge_process_1(arg0):"
	)
	assert_string_contains(
		str(bridge_by_name["_flowblocks_bridge_process_1"]["definition"]),
		"super._process(arg0)"
	)

	var base_edit: Dictionary = result["base_edit"]
	assert_true(base_edit["ok"], str(base_edit.get("errors", "")))
	assert_true(base_edit["parse_ok"])
	assert_true(base_edit["coverage_complete"])
	assert_eq(base_edit["removed_functions"], ["_ready", "_process"])
	assert_eq(
		base_edit["inserted_bridges"],
		["_flowblocks_bridge_ready_1", "_flowblocks_bridge_process_1"]
	)
	var proposed_source := str(base_edit["proposed_source"])
	assert_false(proposed_source.contains("func _ready("))
	assert_false(proposed_source.contains("func _process("))
	assert_string_contains(proposed_source, "func _flowblocks_bridge_ready_1():")
	assert_string_contains(proposed_source, "func _flowblocks_bridge_process_1(arg0):")
	assert_false(proposed_source.contains("ready_count += 1"))
	assert_false(proposed_source.contains("process_count += 1"))
	assert_true(result["wrapper_plan"]["wrappers"].size() == 2)
	assert_false(result["wrapper_plan"]["automatic_parent_calls"])

	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_custom_super_calls_use_statement_and_expression_bridges() -> void:
	var parent_path := SOURCE_ROOT + "parent_custom.gd"
	_write_text(
		parent_path,
		(
			"extends Node2D\n"
			+ "var parent_ready_count: int = 0\n"
			+ "var parent_total: int = 0\n"
			+ "func _ready():\n"
			+ "\tparent_ready_count += 1\n"
			+ "func add_value(amount: int) -> int:\n"
			+ "\tparent_total += amount\n"
			+ "\treturn parent_total\n"
			+ "func touch_parent() -> void:\n"
			+ "\tparent_total += 1\n"
		)
	)
	var source := (
		"extends \"%s\"\n"
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "var sampled: int = 0\n"
		+ "func _ready():\n"
		+ "\tsuper._ready()\n"
		+ "\tsuper.touch_parent()\n"
		+ "\tsampled = super.add_value(3)\n"
		+ "\tready_count += 1\n"
	) % parent_path
	var setup := _commit_setup(source, ["_ready"])
	var block_code = setup["block_code"]
	var before := _snapshot_read_only_state(setup)

	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["complete"], str(result["function_by_name"]["_ready"].get("reasons", "")))
	var entry: Dictionary = result["function_by_name"]["_ready"]
	assert_eq(entry["classification"], Planner.CLASS_EXTRACTABLE)
	assert_eq(entry["super_calls"].size(), 3)
	assert_eq(result["bridge_count"], 3)

	var kinds_by_target := {}
	var names_by_target := {}
	var defs_by_target := {}
	for call in entry["super_calls"]:
		kinds_by_target[str(call["method"])] = str(call["bridge_kind"])
		names_by_target[str(call["method"])] = str(call["bridge_name"])
	for bridge in result["bridges"]:
		defs_by_target[str(bridge["target_method"])] = str(bridge["definition"])
	assert_eq(kinds_by_target["_ready"], "statement")
	assert_eq(kinds_by_target["touch_parent"], "statement")
	assert_eq(kinds_by_target["add_value"], "expression")
	assert_eq(names_by_target["_ready"], "_flowblocks_bridge_ready_1")
	assert_eq(names_by_target["touch_parent"], "_flowblocks_bridge_touch_parent_1")
	assert_eq(names_by_target["add_value"], "_flowblocks_bridge_add_value_1")
	assert_string_contains(defs_by_target["touch_parent"], "\tsuper.touch_parent()")
	assert_string_contains(defs_by_target["add_value"], "\treturn super.add_value(arg0)")
	assert_string_contains(defs_by_target["add_value"], "func _flowblocks_bridge_add_value_1(arg0):")

	var transformed := str(entry["transformed_body"])
	assert_false(transformed.contains("super."))
	assert_string_contains(transformed, "_flowblocks_bridge_ready_1()")
	assert_string_contains(transformed, "_flowblocks_bridge_touch_parent_1()")
	assert_string_contains(transformed, "sampled = _flowblocks_bridge_add_value_1(3)")

	var base_edit: Dictionary = result["base_edit"]
	assert_true(base_edit["ok"], str(base_edit.get("errors", "")))
	assert_true(base_edit["parse_ok"])
	assert_true(base_edit["coverage_complete"])
	assert_false(str(base_edit["proposed_source"]).contains("func _ready("))
	assert_string_contains(str(base_edit["proposed_source"]), "super.add_value(arg0)")
	assert_string_contains(str(base_edit["proposed_source"]), "return super.add_value(arg0)")

	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_raw_fallback_statements_are_extractable() -> void:
	var source := (
		"extends Node2D\n"
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "func _ready():\n"
		+ "\tprint(\"ready\")\n"
		+ "\tready_count += 1\n"
	)
	var setup := _commit_setup(source, ["_ready"])
	var block_code = setup["block_code"]
	var before := _snapshot_read_only_state(setup)

	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["complete"])
	var entry: Dictionary = result["function_by_name"]["_ready"]
	assert_eq(entry["classification"], Planner.CLASS_EXTRACTABLE)
	assert_true(entry["original_conversion"]["ok"])
	assert_true(entry["original_conversion"]["coverage_complete"])
	assert_true(int(entry["original_conversion"]["raw_code_node_count"]) > 0)
	assert_true(entry["transformed_conversion"]["ok"])
	assert_true(entry["transformed_conversion"]["coverage_complete"])
	assert_string_contains(str(entry["transformed_body"]), "print(\"ready\")")
	var base_edit: Dictionary = result["base_edit"]
	assert_true(base_edit["ok"], str(base_edit.get("errors", "")))
	assert_true(base_edit["parse_ok"])
	assert_true(base_edit["coverage_complete"])
	assert_false(str(base_edit["proposed_source"]).contains("func _ready("))
	assert_false(str(base_edit["proposed_source"]).contains("print(\"ready\")"))

	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_multiple_lifecycles_are_planned_without_automatic_parent_calls() -> void:
	var source := (
		"extends Node2D\n"
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "var process_count: int = 0\n"
		+ "var physics_count: int = 0\n"
		+ "func _ready():\n"
		+ "\tready_count += 1\n"
		+ "func _process(delta):\n"
		+ "\tprocess_count += 1\n"
		+ "func _physics_process(delta):\n"
		+ "\tphysics_count += 1\n"
	)
	var setup := _commit_setup(source, ["_ready", "_process", "_physics_process"])
	var block_code = setup["block_code"]
	var before := _snapshot_read_only_state(setup)

	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["complete"])
	assert_eq(result["extractable_functions"], ["_ready", "_process", "_physics_process"])
	assert_eq(result["function_counts"], {"selected": 3, "extractable": 3, "blocked": 0})
	var base_edit: Dictionary = result["base_edit"]
	assert_true(base_edit["ok"], str(base_edit.get("errors", "")))
	assert_true(base_edit["parse_ok"])
	assert_true(base_edit["coverage_complete"])
	assert_eq(base_edit["removed_functions"], ["_ready", "_process", "_physics_process"])
	var proposed_source := str(base_edit["proposed_source"])
	assert_false(proposed_source.contains("func _ready("))
	assert_false(proposed_source.contains("func _process("))
	assert_false(proposed_source.contains("func _physics_process("))
	assert_false(proposed_source.contains("ready_count += 1"))
	assert_false(proposed_source.contains("process_count += 1"))
	assert_false(proposed_source.contains("physics_count += 1"))
	var wrapper_plan: Dictionary = result["wrapper_plan"]
	assert_false(wrapper_plan["automatic_parent_calls"])
	assert_false(wrapper_plan["automatic_super_calls"])
	assert_eq(wrapper_plan["wrappers"].size(), 3)
	assert_eq(
		wrapper_plan["hook_functions"],
		["_flowblocks_on_ready", "_flowblocks_on_process", "_flowblocks_on_physics_process"]
	)
	var wrappers_by_function: Dictionary = wrapper_plan["wrappers_by_function"]
	assert_true(wrappers_by_function["_ready"]["existing_wrapper_present"])
	assert_true(wrappers_by_function["_ready"]["existing_wrapper_automatic_parent_call"])
	assert_true(wrappers_by_function["_ready"]["existing_wrapper_requires_super_removal"])
	for lifecycle_name in ["_process", "_physics_process"]:
		assert_false(wrappers_by_function[lifecycle_name]["existing_wrapper_present"])
		assert_false(wrappers_by_function[lifecycle_name]["existing_wrapper_automatic_parent_call"])
	for wrapper in wrapper_plan["wrappers"]:
		assert_false(wrapper["automatic_parent_call"])
		assert_false(wrapper["automatic_super_call"])

	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_unsupported_and_blocked_function_bodies_are_reported() -> void:
	var source := (
		"extends Node2D\n"
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "func _ready(): ready_count += 1\n"
	)
	var setup := _commit_setup(source, ["_ready"])
	var block_code = setup["block_code"]
	var before := _snapshot_read_only_state(setup)

	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_false(result["complete"])
	assert_false(result["extraction_ready"])
	assert_true(result["extractable_functions"].is_empty())
	assert_eq(result["blocked_functions"], ["_ready"])
	var entry: Dictionary = result["function_by_name"]["_ready"]
	assert_eq(entry["classification"], Planner.CLASS_BLOCKED)
	assert_true(_reason_codes(entry).has("inline_function_body"))
	assert_false(bool(result["base_edit"]["changed"]))
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)

	var annotated_source := (
		"extends Node2D\n"
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "@warning_ignore(\"unused_parameter\")\n"
		+ "func _ready():\n"
		+ "\tready_count += 1\n"
	)
	var annotated_setup := _commit_setup(annotated_source, ["_ready"])
	var annotated_before := _snapshot_read_only_state(annotated_setup)
	var annotated_result: Dictionary = Planner.plan(annotated_setup["block_code"], null, SCENE_PATH)
	assert_true(annotated_result["ok"])
	assert_false(annotated_result["complete"])
	var annotated_entry: Dictionary = annotated_result["function_by_name"]["_ready"]
	assert_eq(annotated_entry["classification"], Planner.CLASS_BLOCKED)
	assert_true(_reason_codes(annotated_entry).has("function_annotations"))
	_assert_read_only_unchanged(annotated_setup, annotated_before)
	_cleanup_scene(annotated_setup)

	var default_param_source := (
		"extends Node2D\n"
		+ "var process_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "func _process(delta = 0.1):\n"
		+ "\tprocess_count += 1\n"
	)
	var default_param_setup := _commit_setup(default_param_source, ["_process"])
	var default_before := _snapshot_read_only_state(default_param_setup)
	var default_result: Dictionary = Planner.plan(default_param_setup["block_code"], null, SCENE_PATH)
	assert_true(default_result["ok"], str(default_result.get("error", "")))
	assert_false(default_result["complete"])
	var default_entry: Dictionary = default_result["function_by_name"]["_process"]
	assert_eq(default_entry["classification"], Planner.CLASS_BLOCKED)
	var default_codes := _reason_codes(default_entry)
	assert_true(default_codes.has("invalid_lifecycle_signature"))
	assert_eq(default_entry["signature"]["errors"][0]["issue"], "default_parameter")
	_assert_read_only_unchanged(default_param_setup, default_before)
	_cleanup_scene(default_param_setup)


func test_lifecycle_signature_validation_handles_counts_defaults_and_return_types() -> void:
	var valid_ready := _signature_definition("func _ready():\n\tpass\n", "_ready")
	assert_true(Planner._validate_lifecycle_signature("_ready", valid_ready)["ok"])
	var valid_ready_typed := _signature_definition("func _ready() -> void:\n\tpass\n", "_ready")
	assert_true(Planner._validate_lifecycle_signature("_ready", valid_ready_typed)["ok"])
	var valid_process := _signature_definition("func _process(delta):\n\tpass\n", "_process")
	var valid_process_result: Dictionary = Planner._validate_lifecycle_signature("_process", valid_process)
	assert_true(valid_process_result["ok"])
	assert_eq(valid_process_result["actual_parameter_count"], 1)
	var valid_process_typed := _signature_definition("func _process(delta: float) -> void:\n\tpass\n", "_process")
	assert_true(Planner._validate_lifecycle_signature("_process", valid_process_typed)["ok"])

	var missing_param := _signature_definition("func _process():\n\tpass\n", "_process")
	var missing_result: Dictionary = Planner._validate_lifecycle_signature("_process", missing_param)
	assert_false(missing_result["ok"])
	assert_true(_signature_issues(missing_result).has("parameter_count"))
	var extra_param := _signature_definition("func _ready(delta):\n\tpass\n", "_ready")
	var extra_result: Dictionary = Planner._validate_lifecycle_signature("_ready", extra_param)
	assert_false(extra_result["ok"])
	assert_true(_signature_issues(extra_result).has("parameter_count"))
	var default_param := _signature_definition("func _process(delta = 0.0):\n\tpass\n", "_process")
	var default_result: Dictionary = Planner._validate_lifecycle_signature("_process", default_param)
	assert_false(default_result["ok"])
	assert_true(_signature_issues(default_result).has("default_parameter"))
	var bad_return := _signature_definition("func _ready() -> int:\n\tpass\n", "_ready")
	var bad_return_result: Dictionary = Planner._validate_lifecycle_signature("_ready", bad_return)
	assert_false(bad_return_result["ok"])
	assert_true(_signature_issues(bad_return_result).has("return_type"))


func _signature_definition(source: String, function_name: String) -> Dictionary:
	var parser = Parser.new()
	parser.parse(source)
	var discovery: Dictionary = Planner._discover_top_level_functions(source, parser)
	var definitions: Array = discovery["by_name"].get(function_name, [])
	assert_eq(definitions.size(), 1)
	return definitions[0]


func _signature_issues(signature_result: Dictionary) -> Array:
	var issues: Array = []
	for error in signature_result.get("errors", []):
		issues.append(str(error.get("issue", "")))
	return issues


func test_missing_or_unsupported_selected_functions_are_blocked() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var provenance = block_code.block_script.adoption_provenance
	provenance.selected_functions.append("_process")
	provenance.selected_functions.append("_custom_helper")
	var before := _snapshot_read_only_state(setup)

	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_false(result["complete"])
	assert_eq(result["extractable_functions"], ["_ready"])
	assert_eq(result["blocked_functions"], ["_process", "_custom_helper"])
	var missing_entry: Dictionary = result["function_by_name"]["_process"]
	assert_eq(missing_entry["classification"], Planner.CLASS_BLOCKED)
	assert_true(_reason_codes(missing_entry).has("missing_function"))
	assert_false(missing_entry["defined_in_base"])
	var unsupported_entry: Dictionary = result["function_by_name"]["_custom_helper"]
	assert_eq(unsupported_entry["classification"], Planner.CLASS_BLOCKED)
	assert_true(_reason_codes(unsupported_entry).has("unsupported_lifecycle"))
	assert_true(result["base_edit"]["ok"], str(result["base_edit"].get("errors", "")))
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_missing_or_stale_ownership_state_fails() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var block_script = block_code.block_script
	var before := _snapshot_read_only_state(setup)

	var original_provenance = block_script.adoption_provenance
	block_script.adoption_provenance = null
	var missing_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(missing_result["ok"])
	assert_eq(missing_result["error_code"], Planner.ERROR_NOT_ADOPTED)
	block_script.adoption_provenance = original_provenance

	original_provenance.state = "pending"
	var stale_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(stale_result["ok"])
	assert_eq(stale_result["error_code"], Planner.ERROR_OWNERSHIP_NOT_READY)
	original_provenance.state = AdoptionProvenanceScript.STATE_OWNERSHIP_READY

	original_provenance.schema_version = 999
	var schema_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(schema_result["ok"])
	assert_eq(schema_result["error_code"], Planner.ERROR_OWNERSHIP_NOT_READY)
	original_provenance.schema_version = AdoptionProvenanceScript.SCHEMA_VERSION

	original_provenance.selected_functions.assign([])
	var empty_selection: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(empty_selection["ok"])
	assert_eq(empty_selection["error_code"], Planner.ERROR_SELECTION_MISMATCH)
	original_provenance.selected_functions.assign(["_ready"])

	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_changed_or_tampered_files_fail_without_mutation() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var block_script = block_code.block_script
	var provenance = block_script.adoption_provenance
	var base_path := str(provenance.adopted_base_path)
	var original_path := str(provenance.original_script_path)
	var generated_path := str(block_script.generated_script_path)

	_write_text(base_path, FileAccess.get_file_as_string(base_path) + "\n# changed base\n")
	var base_before := FileAccess.get_file_as_bytes(base_path)
	var base_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(base_result["ok"])
	assert_eq(base_result["error_code"], Planner.ERROR_ADOPTED_BASE_CHANGED)
	assert_eq(FileAccess.get_file_as_bytes(base_path), base_before)

	var setup_original := _commit_setup()
	var original_result: Dictionary = Planner.plan(setup_original["block_code"], null, SCENE_PATH)
	assert_true(original_result["ok"])
	_write_text(str(setup_original["original_path"]), DEFAULT_SCRIPT + "\n# changed original\n")
	var original_before := FileAccess.get_file_as_bytes(str(setup_original["original_path"]))
	var changed_original_result: Dictionary = Planner.plan(setup_original["block_code"], null, SCENE_PATH)
	assert_false(changed_original_result["ok"])
	assert_eq(changed_original_result["error_code"], Planner.ERROR_ORIGINAL_CHANGED)
	assert_eq(FileAccess.get_file_as_bytes(str(setup_original["original_path"])), original_before)

	var setup_generated := _commit_setup()
	var generated_result: Dictionary = Planner.plan(setup_generated["block_code"], null, SCENE_PATH)
	assert_true(generated_result["ok"])
	_write_text(str(setup_generated["block_script"].generated_script_path), FileAccess.get_file_as_string(str(setup_generated["block_script"].generated_script_path)) + "\n# changed generated\n")
	var generated_before := FileAccess.get_file_as_bytes(str(setup_generated["block_script"].generated_script_path))
	var changed_generated_result: Dictionary = Planner.plan(setup_generated["block_code"], null, SCENE_PATH)
	assert_false(changed_generated_result["ok"])
	assert_eq(changed_generated_result["error_code"], Planner.ERROR_GENERATED_MISMATCH)
	assert_eq(FileAccess.get_file_as_bytes(str(setup_generated["block_script"].generated_script_path)), generated_before)

	_cleanup_scene(setup)
	_cleanup_scene(setup_original)
	_cleanup_scene(setup_generated)


func test_plan_without_adoption_provenance_or_target_fails() -> void:
	var preflight_setup := _setup()
	var preflight_block_code = preflight_setup["block_code"]
	var not_adopted: Dictionary = Planner.plan(preflight_block_code, null, SCENE_PATH)
	assert_false(not_adopted["ok"])
	assert_eq(not_adopted["error_code"], Planner.ERROR_NOT_ADOPTED)
	assert_eq(preflight_setup["target"].get_script(), preflight_setup["original_script"])
	assert_null(preflight_block_code.block_script.adoption_provenance)
	_cleanup_scene(preflight_setup)

	var null_result: Dictionary = Planner.plan(null)
	assert_false(null_result["ok"])
	assert_eq(null_result["error_code"], Planner.ERROR_MISSING_TARGET)

func test_bridge_name_allocation_is_deterministic_and_collision_safe() -> void:
	var identifiers := {"_flowblocks_bridge_ready_1": true}
	var reserved := {}
	var counters := {}
	var first_name := Planner._allocate_bridge_name(
		"_ready", identifiers, reserved, counters
	)
	assert_eq(first_name, "_flowblocks_bridge_ready_2")
	var second_name := Planner._allocate_bridge_name(
		"_ready", identifiers, reserved, counters
	)
	assert_eq(second_name, "_flowblocks_bridge_ready_3")
	var physics_name := Planner._allocate_bridge_name(
		"_physics_process", identifiers, reserved, counters
	)
	assert_eq(physics_name, "_flowblocks_bridge_physics_process_1")
	var reserved_again := {}
	var counters_again := {}
	var deterministic := Planner._allocate_bridge_name(
		"_ready", identifiers, reserved_again, counters_again
	)
	assert_eq(deterministic, "_flowblocks_bridge_ready_2")


func test_nested_super_calls_are_blocked() -> void:
	var parent_path := SOURCE_ROOT + "parent_nested.gd"
	_write_text(
		parent_path,
		(
			"extends Node2D\n"
			+ "var parent_total: int = 0\n"
			+ "func _ready():\n"
			+ "\tparent_total += 1\n"
			+ "func add_value(amount: int) -> int:\n"
			+ "\tparent_total += amount\n"
			+ "\treturn parent_total\n"
		)
	)
	var source := (
		"extends \"%s\"\n"
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "var sampled: int = 0\n"
		+ "func _ready():\n"
		+ "\tsampled = super.add_value(super.add_value(2))\n"
		+ "\tready_count += 1\n"
	) % parent_path
	var setup := _commit_setup(source, ["_ready"])
	var block_code = setup["block_code"]
	var before := _snapshot_read_only_state(setup)

	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_false(result["complete"])
	var entry: Dictionary = result["function_by_name"]["_ready"]
	assert_eq(entry["classification"], Planner.CLASS_BLOCKED)
	assert_true(_reason_codes(entry).has("unsupported_super_call"))
	assert_false(bool(result["base_edit"]["changed"]))
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_valid_unchanged_ownership_chain_passes_read_only() -> void:
	var setup := _commit_setup()
	var before := _snapshot_read_only_state(setup)
	var result: Dictionary = Planner.plan(setup["block_code"], null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_eq(result["error_code"], "")
	assert_true(result["complete"])
	assert_true(result["read_only"])
	assert_false(result["mutations_applied"])
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_unsaved_in_memory_generated_script_change_is_rejected_read_only() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var target: Node = setup["target"]
	var generated_path := str(block_script.generated_script_path)
	var disk_bytes := FileAccess.get_file_as_bytes(generated_path)
	var disk_source := disk_bytes.get_string_from_utf8()
	var header := Identity.parse_header(disk_source)
	var modified_source := Identity.make_source(
		str(header.get("body", "")) + "var unsaved_generated_marker := 1\n",
		str(header.get("source_id", ""))
	)
	_write_text(generated_path, modified_source)
	var live_script = _load_script(generated_path)
	assert_not_null(live_script)
	assert_true(str(live_script.get_source_code()).contains("unsaved_generated_marker"))
	_write_bytes(generated_path, disk_bytes)
	target.set_script(live_script)
	var before := _snapshot_read_only_state(setup)
	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Planner.ERROR_GENERATED_LIVE_SOURCE_MISMATCH)
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_unsaved_in_memory_adopted_base_change_is_rejected_read_only() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var target: Node = setup["target"]
	var live_base = target.get_script().get_base_script()
	assert_not_null(live_base)
	live_base.source_code = str(live_base.get_source_code()) + "\n# unsaved adopted base marker\n"
	assert_true(str(live_base.get_source_code()).contains("unsaved adopted base marker"))
	var before := _snapshot_read_only_state(setup)
	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Planner.ERROR_ADOPTED_BASE_LIVE_SOURCE_MISMATCH)
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_live_and_disk_generated_sources_changed_differently_are_rejected_read_only() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var target: Node = setup["target"]
	var generated_path := str(block_script.generated_script_path)
	var disk_source := FileAccess.get_file_as_string(generated_path)
	var header := Identity.parse_header(disk_source)
	var live_source := Identity.make_source(
		str(header.get("body", "")) + "var live_only_marker := 1\n",
		str(header.get("source_id", ""))
	)
	_write_text(generated_path, live_source)
	var live_script = _load_script(generated_path)
	assert_not_null(live_script)
	var disk_changed := (disk_source + "\n# disk changed without updating the header\n").to_utf8_buffer()
	_write_bytes(generated_path, disk_changed)
	target.set_script(live_script)
	var before := _snapshot_read_only_state(setup)
	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(result["ok"])
	assert_eq(result["error_code"], Planner.ERROR_GENERATED_MISMATCH)
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_missing_generated_or_adopted_base_files_fail_read_only() -> void:
	var generated_setup := _commit_setup()
	var generated_path := str(generated_setup["block_script"].generated_script_path)
	assert_eq(DirAccess.remove_absolute(ProjectSettings.globalize_path(generated_path)), OK)
	var generated_before := _snapshot_read_only_state(generated_setup)
	var generated_result: Dictionary = Planner.plan(generated_setup["block_code"], null, SCENE_PATH)
	assert_false(generated_result["ok"])
	assert_eq(generated_result["error_code"], Planner.ERROR_GENERATED_READ_FAILED)
	_assert_read_only_unchanged(generated_setup, generated_before)
	_cleanup_scene(generated_setup)

	var base_setup := _commit_setup()
	var base_path := str(base_setup["block_script"].generated_base_script_path)
	assert_eq(DirAccess.remove_absolute(ProjectSettings.globalize_path(base_path)), OK)
	var base_before := _snapshot_read_only_state(base_setup)
	var base_result: Dictionary = Planner.plan(base_setup["block_code"], null, SCENE_PATH)
	assert_false(base_result["ok"])
	assert_eq(base_result["error_code"], Planner.ERROR_ADOPTED_BASE_READ_FAILED)
	_assert_read_only_unchanged(base_setup, base_before)
	_cleanup_scene(base_setup)


func test_invalid_generated_header_or_mismatched_source_id_fails_read_only() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var generated_path := str(block_script.generated_script_path)
	var disk_source := FileAccess.get_file_as_string(generated_path)
	var header := Identity.parse_header(disk_source)

	_write_text(generated_path, "extends Node2D\nvar not_generated := true\n")
	var header_before := _snapshot_read_only_state(setup)
	var header_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(header_result["ok"])
	assert_eq(header_result["error_code"], Planner.ERROR_GENERATED_HEADER_INVALID)
	_assert_read_only_unchanged(setup, header_before)

	var mismatched_source := Identity.make_source(
		str(header.get("body", "")), "res://tests/other_scene.tscn::OtherNode"
	)
	_write_text(generated_path, mismatched_source)
	var source_id_before := _snapshot_read_only_state(setup)
	var source_id_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(source_id_result["ok"])
	assert_eq(source_id_result["error_code"], Planner.ERROR_GENERATED_HEADER_INVALID)
	_assert_read_only_unchanged(setup, source_id_before)
	_cleanup_scene(setup)


func test_scene_and_node_provenance_validate_original_and_omitted_scene_argument() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var before := _snapshot_read_only_state(setup)
	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_eq(result["provenance_scene_path"], SCENE_PATH)
	assert_eq(result["provenance_node_path"], str(setup["node_name"]))
	assert_eq(result["current_node_path"], str(setup["node_name"]))
	var omitted_scene: Dictionary = Planner.plan(block_code, null, "")
	assert_true(omitted_scene["ok"], str(omitted_scene.get("error", "")))
	assert_true(omitted_scene["complete"])
	_assert_read_only_unchanged(setup, before)

	var different_scene: Dictionary = Planner.plan(
		block_code, null, "res://tests/other_scene.tscn"
	)
	assert_false(different_scene["ok"])
	assert_eq(different_scene["error_code"], Planner.ERROR_SCENE_PROVENANCE_MISMATCH)
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_duplicated_node_with_copied_provenance_is_rejected_read_only() -> void:
	var setup := _commit_setup()
	var target: Node = setup["target"]
	var root: Node = setup["root"]
	var before := _snapshot_read_only_state(setup)
	var duplicate: Node = target.duplicate()
	duplicate.name = str(target.name) + "_copy"
	root.add_child(duplicate)
	duplicate.owner = root
	var duplicate_block_code = duplicate.get_node_or_null("BlockCode")
	assert_not_null(duplicate_block_code)
	var duplicate_block_script = duplicate_block_code.block_script
	assert_not_null(duplicate_block_script)
	var duplicate_provenance = duplicate_block_script.adoption_provenance
	assert_not_null(duplicate_provenance)
	var recorded_node_path := str(duplicate_provenance.node_path)
	var recorded_scene_path := str(duplicate_provenance.scene_path)
	var duplicate_result: Dictionary = Planner.plan(duplicate_block_code, null, SCENE_PATH)
	assert_false(duplicate_result["ok"])
	assert_eq(duplicate_result["error_code"], Planner.ERROR_NODE_PROVENANCE_MISMATCH)
	assert_eq(str(duplicate_provenance.node_path), recorded_node_path)
	assert_eq(str(duplicate_provenance.scene_path), recorded_scene_path)
	var duplicate_omitted_scene: Dictionary = Planner.plan(duplicate_block_code, null, "")
	assert_false(duplicate_omitted_scene["ok"])
	assert_eq(duplicate_omitted_scene["error_code"], Planner.ERROR_NODE_PROVENANCE_MISMATCH)
	_assert_read_only_unchanged(setup, before)
	duplicate.free()
	_cleanup_scene(setup)


func test_moved_node_path_is_rejected_read_only() -> void:
	var setup := _commit_setup()
	var target: Node = setup["target"]
	var root: Node = setup["root"]
	var block_code = setup["block_code"]
	var before := _snapshot_read_only_state(setup)
	var holder := Node.new()
	holder.name = "Holder"
	root.add_child(holder)
	holder.owner = root
	target.owner = null
	root.remove_child(target)
	holder.add_child(target)
	target.owner = root
	var moved_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(moved_result["ok"])
	assert_eq(moved_result["error_code"], Planner.ERROR_NODE_PROVENANCE_MISMATCH)
	assert_eq(
		str(block_code.block_script.adoption_provenance.node_path),
		str(before["block_script"]["provenance_fields"]["node_path"])
	)
	_assert_read_only_unchanged(setup, before)
	_cleanup_scene(setup)


func test_missing_scene_or_node_provenance_is_rejected_read_only() -> void:
	var setup := _commit_setup()
	var block_code = setup["block_code"]
	var provenance = setup["block_script"].adoption_provenance
	var original_scene_path := str(provenance.scene_path)
	var original_node_path := str(provenance.node_path)
	assert_false(original_scene_path.is_empty())
	assert_false(original_node_path.is_empty())

	provenance.scene_path = ""
	var scene_before := _snapshot_read_only_state(setup)
	var scene_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(scene_result["ok"])
	assert_eq(scene_result["error_code"], Planner.ERROR_MISSING_SCENE_PROVENANCE)
	assert_eq(str(provenance.scene_path), "")
	_assert_read_only_unchanged(setup, scene_before)

	provenance.scene_path = original_scene_path
	provenance.node_path = ""
	var node_before := _snapshot_read_only_state(setup)
	var node_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(node_result["ok"])
	assert_eq(node_result["error_code"], Planner.ERROR_MISSING_NODE_PROVENANCE)
	assert_eq(str(provenance.node_path), "")
	_assert_read_only_unchanged(setup, node_before)

	provenance.node_path = original_node_path
	_cleanup_scene(setup)
