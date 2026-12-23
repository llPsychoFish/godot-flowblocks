extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const BridgeGenerator = preload("res://addons/block_code/script_adoption/script_lifecycle_bridge_generator.gd")
const LifecycleBridgeRecord = preload("res://addons/block_code/script_adoption/lifecycle_bridge_record.gd")
const AdoptionProvenanceScript = preload("res://addons/block_code/script_adoption/adoption_provenance.gd")
const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const CollisionChecker = preload("res://addons/block_code/script_coexistence/member_collision_checker.gd")
const ScriptGenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const ScriptGenerationResult = preload("res://addons/block_code/code_generation/script_generation_result.gd")
const Preflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")
const Selection = preload("res://addons/block_code/script_adoption/script_adoption_selection.gd")
const Writer = preload("res://addons/block_code/script_adoption/script_adoption_writer.gd")
const Planner = preload("res://addons/block_code/script_adoption/script_lifecycle_extraction_planner.gd")
const BlockSerialization = preload("res://addons/block_code/serialization/block_serialization.gd")
const BlockSerializationTree = preload("res://addons/block_code/serialization/block_serialization_tree.gd")

const TEST_ROOT := "user://phase4ea42_bridge_ownership/"
const SOURCE_ROOT := TEST_ROOT + "source/"
const MANAGED_ROOT := TEST_ROOT + "generated/flowblocks/"
const SCENE_PATH := "res://tests/test_scene.tscn"
const BASE_PATH := "res://generated/flowblocks/example/base.gd"
const BASE_SHA := "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
const DEFAULT_SOURCE := (
	"extends Node2D\n"
	+ "var ready_count: int = 0\n"
	+ "var visual_ready_count: int = 0\n"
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


func _load_script(path: String):
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)


func _record(
	name: String = "_flowblocks_bridge_ready_1",
	target: String = "_ready",
	kind: String = BridgeGenerator.KIND_STATEMENT,
	argument_count: int = 0,
	owner_path: String = BASE_PATH,
	owner_sha256: String = BASE_SHA,
) -> LifecycleBridgeRecord:
	return BridgeGenerator.make_record(
		name,
		target,
		kind,
		argument_count,
		"_ready",
		"super.%s()" % target,
		"",
		0,
		0,
		1,
		1,
		"\n",
		owner_path,
		owner_sha256
	)


func _error_codes(result: Dictionary) -> Array:
	var codes: Array = []
	for error in result.get("errors", []):
		if error is Dictionary:
			codes.append(str(error.get("code", "")))
	return codes


func _has_error(collisions: Array, code: String, symbol: String = "") -> bool:
	for error in collisions:
		if str(error.get("code", "")) != code:
			continue
		if symbol.is_empty() or str(error.get("symbol", "")) == symbol:
			return true
	return false


func test_bridge_record_captures_ownership_and_duplicates_independently() -> void:
	var record := _record()
	assert_eq(record.name, "_flowblocks_bridge_ready_1")
	assert_eq(record.target_method, "_ready")
	assert_eq(record.bridge_kind, BridgeGenerator.KIND_STATEMENT)
	assert_eq(record.source_function, "_ready")
	assert_eq(record.parameters, [])
	assert_eq(record.argument_count, 0)
	assert_eq(record.super_call, "super._ready()")
	assert_eq(record.source_call, "super._ready()")
	assert_eq(record.owner_base_path, BASE_PATH)
	assert_eq(record.owner_base_sha256_before, BASE_SHA)
	assert_eq(record.definition, "func _flowblocks_bridge_ready_1():\n\tsuper._ready()\n")
	assert_eq(record.definition_sha256, BridgeGenerator.definition_hash(record.definition))
	assert_false(record.is_empty())

	var data: Dictionary = record.to_dict()
	assert_eq(data["name"], record.name)
	assert_eq(data["definition"], record.definition)
	assert_eq(data["definition_sha256"], record.definition_sha256)
	assert_eq(data["owner_base_path"], BASE_PATH)
	assert_eq(data["owner_base_sha256_before"], BASE_SHA)

	var copy: LifecycleBridgeRecord = record.duplicate_record()
	copy.name = "_flowblocks_bridge_ready_2"
	copy.owner_base_path = "res://other.gd"
	copy.parameters.append("arg0")
	assert_eq(record.name, "_flowblocks_bridge_ready_1")
	assert_eq(record.owner_base_path, BASE_PATH)
	assert_true(record.parameters.is_empty())
	assert_true(LifecycleBridgeRecord.new().is_empty())

	var expression := _record(
		"_flowblocks_bridge_add_value_1",
		"add_value",
		BridgeGenerator.KIND_EXPRESSION,
		2
	)
	assert_eq(expression.parameters, ["arg0", "arg1"])
	assert_eq(
		expression.definition,
		"func _flowblocks_bridge_add_value_1(arg0, arg1):\n\treturn super.add_value(arg0, arg1)\n"
	)
	assert_eq(expression.argument_count, 2)


func test_provenance_managed_bridge_helpers_and_serialization() -> void:
	var provenance = AdoptionProvenanceScript.new()
	assert_eq(provenance.schema_version, AdoptionProvenanceScript.SCHEMA_VERSION)
	assert_true(provenance.is_empty())
	assert_false(provenance.has_managed_bridges())

	var record := _record()
	assert_true(provenance.add_managed_bridge(record))
	assert_false(provenance.add_managed_bridge(record))
	assert_false(provenance.add_managed_bridge(null))
	assert_true(provenance.has_managed_bridges())
	assert_false(provenance.is_empty())
	assert_eq(provenance.get_managed_bridge_names(), ["_flowblocks_bridge_ready_1"])
	assert_eq(provenance.get_managed_bridge("_flowblocks_bridge_ready_1"), record)
	assert_null(provenance.get_managed_bridge("_flowblocks_bridge_missing_1"))

	var copy = provenance.duplicate_provenance()
	copy.get_managed_bridge("_flowblocks_bridge_ready_1").name = "_flowblocks_bridge_ready_2"
	assert_eq(provenance.get_managed_bridge_names(), ["_flowblocks_bridge_ready_1"])
	assert_eq(copy.get_managed_bridge_names(), ["_flowblocks_bridge_ready_2"])

	var replacement := _record("_flowblocks_bridge_process_1", "_process")
	provenance.replace_managed_bridges([replacement])
	assert_eq(provenance.get_managed_bridge_names(), ["_flowblocks_bridge_process_1"])
	provenance.clear_managed_bridges()
	assert_false(provenance.has_managed_bridges())

	provenance.add_managed_bridge(_record())
	var block_script = BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	block_script.adoption_provenance = provenance
	var path := TEST_ROOT + "bridge_provenance.tres"
	assert_eq(ResourceSaver.save(block_script, path), OK)
	var loaded = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(loaded)
	assert_eq(loaded.adoption_provenance.schema_version, AdoptionProvenanceScript.SCHEMA_VERSION)
	assert_eq(loaded.adoption_provenance.get_managed_bridge_names(), ["_flowblocks_bridge_ready_1"])
	var loaded_record = loaded.adoption_provenance.get_managed_bridge("_flowblocks_bridge_ready_1")
	assert_not_null(loaded_record)
	assert_eq(loaded_record.definition, _record().definition)
	assert_eq(loaded_record.definition_sha256, _record().definition_sha256)
	assert_eq(loaded_record.owner_base_path, BASE_PATH)
	assert_eq(loaded_record.owner_base_sha256_before, BASE_SHA)

	provenance.clear_provenance()
	assert_false(provenance.has_managed_bridges())
	assert_true(provenance.is_empty())


func test_generator_names_and_definitions_are_deterministic() -> void:
	var identifiers := {"_flowblocks_bridge_ready_1": true}
	var reserved := {}
	var counters := {}
	var first := BridgeGenerator.allocate_name("_ready", identifiers, reserved, counters)
	var second := BridgeGenerator.allocate_name("_ready", identifiers, reserved, counters)
	assert_eq(first, "_flowblocks_bridge_ready_2")
	assert_eq(second, "_flowblocks_bridge_ready_3")
	assert_eq(
		BridgeGenerator.allocate_name("_physics_process", identifiers, reserved, counters),
		"_flowblocks_bridge_physics_process_1"
	)
	var fresh_reserved := {}
	var fresh_counters := {}
	assert_eq(
		BridgeGenerator.allocate_name("_ready", identifiers, fresh_reserved, fresh_counters),
		"_flowblocks_bridge_ready_2"
	)
	assert_eq(
		BridgeGenerator.allocate_name("bad.method", {}, {}, {}),
		"_flowblocks_bridge_super_1"
	)
	assert_eq(BridgeGenerator.parameters_for(3), ["arg0", "arg1", "arg2"])
	assert_eq(
		BridgeGenerator.definition_for(
			"_flowblocks_bridge_ready_1", "_ready", BridgeGenerator.KIND_STATEMENT, 0, "\r\n"
		),
		"func _flowblocks_bridge_ready_1():\r\n\tsuper._ready()\r\n"
	)
	assert_eq(
		BridgeGenerator.definition_for(
			"_flowblocks_bridge_add_value_1",
			"add_value",
			BridgeGenerator.KIND_EXPRESSION,
			2,
			"\n"
		),
		"func _flowblocks_bridge_add_value_1(arg0, arg1):\n\treturn super.add_value(arg0, arg1)\n"
	)
	assert_eq(BridgeGenerator.newline_style_for("a\r\nb"), "\r\n")
	assert_eq(BridgeGenerator.newline_style_for("a\nb"), "\n")

	var identifiers_all := BridgeGenerator.collect_forbidden_identifiers(
		"extends Node\nfunc _ready():\n\tpass\n",
		"extends \"base.gd\"\n",
		["extends Node\nfunc parent_only():\n\tpass\n"],
		["_flowblocks_bridge_existing_1"]
	)
	assert_true(identifiers_all.has("_ready"))
	assert_true(identifiers_all.has("parent_only"))
	assert_true(identifiers_all.has("_flowblocks_bridge_existing_1"))
	assert_true(BridgeGenerator.collect_identifiers("var thing := 1").has("thing"))


func _assert_invalid_record(record, expected_code: String, forbidden: Dictionary = {}) -> void:
	var records: Array = [record]
	var result := BridgeGenerator.validate_bridge_records(records, forbidden)
	assert_false(bool(result["ok"]), expected_code)
	assert_true(_error_codes(result).has(expected_code), "%s: %s" % [expected_code, result["errors"]])
	assert_true(BridgeGenerator.find_collisions(records, forbidden).size() > 0, expected_code)


func test_generator_validation_rejects_invalid_metadata() -> void:
	var valid := _record()
	var valid_result := BridgeGenerator.validate_bridge_records([valid], {})
	assert_true(valid_result["ok"], str(valid_result["errors"]))
	assert_eq(valid_result["bridge_names"], ["_flowblocks_bridge_ready_1"])

	var record: LifecycleBridgeRecord = valid.duplicate_record()
	record.name = "bridge_without_reserved_prefix"
	_assert_invalid_record(record, "invalid_bridge_name")

	record = valid.duplicate_record()
	record.target_method = "bad.method"
	_assert_invalid_record(record, "invalid_bridge_target")

	record = valid.duplicate_record()
	record.bridge_kind = "unsupported"
	_assert_invalid_record(record, "invalid_bridge_kind")

	record = valid.duplicate_record()
	record.argument_count = -1
	_assert_invalid_record(record, "invalid_bridge_argument_count")

	record = valid.duplicate_record()
	record.argument_count = 2
	_assert_invalid_record(record, "invalid_bridge_parameters")

	record = valid.duplicate_record()
	record.definition = ""
	_assert_invalid_record(record, "missing_bridge_definition")

	record = valid.duplicate_record()
	record.definition += "# changed\n"
	_assert_invalid_record(record, "bridge_definition_mismatch")

	record = valid.duplicate_record()
	record.definition_sha256 = ""
	_assert_invalid_record(record, "bridge_definition_hash_missing")

	record = valid.duplicate_record()
	record.definition_sha256 = "0".repeat(64)
	_assert_invalid_record(record, "bridge_definition_hash_mismatch")

	record = valid.duplicate_record()
	record.owner_base_path = ""
	_assert_invalid_record(record, "bridge_owner_path_missing")

	record = valid.duplicate_record()
	record.owner_base_sha256_before = ""
	_assert_invalid_record(record, "bridge_owner_hash_missing")

	record = valid.duplicate_record()
	record.owner_base_sha256_before = "not-a-sha"
	_assert_invalid_record(record, "bridge_owner_hash_invalid")

	var duplicate_result := BridgeGenerator.validate_bridge_records(
		[valid.duplicate_record(), valid.duplicate_record()], {}
	)
	assert_false(duplicate_result["ok"])
	assert_true(_error_codes(duplicate_result).has("duplicate_bridge_name"), str(duplicate_result["errors"]))

	var forbidden := {valid.name: true}
	var collision_result := BridgeGenerator.validate_bridge_records([valid.duplicate_record()], forbidden)
	assert_false(collision_result["ok"])
	assert_true(_error_codes(collision_result).has("bridge_name_collision"), str(collision_result["errors"]))


func _write_bridge_parent_script() -> String:
	var parent_path := SOURCE_ROOT + "bridge_parent.gd"
	_write_text(
		parent_path,
		(
			"extends Node2D\n"
			+ "func _ready():\n"
			+ "\tpass\n"
			+ "func add_value(first, second):\n"
			+ "\treturn first\n"
		)
	)
	return parent_path


func _cleanup_base_source() -> String:
	var parent_path := _write_bridge_parent_script()
	return (
		("extends \"%s\"\n" % parent_path)
		+ "\n"
		+ "# keep this declaration\n"
		+ "var health: int = 5\n"
		+ "\n"
		+ "func _flowblocks_bridge_ready_1():\n"
		+ "\tsuper._ready()\n"
		+ "\n"
		+ "# keep this comment\n"
		+ "func helper() -> void:\n"
		+ "\tpass\n"
		+ "\n"
		+ "func _flowblocks_bridge_add_value_1(arg0, arg1):\n"
		+ "\treturn super.add_value(arg0, arg1)\n"
		+ "\n"
		+ "# keep the tail\n"
	)


func _cleanup_records() -> Array:
	return [
		_record("_flowblocks_bridge_ready_1", "_ready", BridgeGenerator.KIND_STATEMENT, 0),
		_record("_flowblocks_bridge_add_value_1", "add_value", BridgeGenerator.KIND_EXPRESSION, 2),
	]


func test_cleanup_removes_only_exact_owned_bridge_ranges() -> void:
	var source := _cleanup_base_source()
	var records := _cleanup_records()
	var base_validation := BridgeGenerator.validate_bridge_against_base(source, records)
	assert_true(base_validation["ok"], str(base_validation["errors"]))

	var result := BridgeGenerator.plan_cleanup(
		source,
		records,
		{
			"base_path": BASE_PATH,
			"expected_source_sha256": BridgeGenerator.definition_hash(source),
		}
	)
	assert_true(result["ok"], str(result["errors"]))
	assert_true(result["changed"])
	assert_true(result["parse_ok"])
	assert_true(result["coverage_complete"])
	assert_eq(
		result["removed_bridge_names"],
		["_flowblocks_bridge_ready_1", "_flowblocks_bridge_add_value_1"]
	)
	assert_eq(result["removed_ranges"].size(), 2)
	var proposed := str(result["proposed_source"])
	assert_eq(result["proposed_sha256"], BridgeGenerator.definition_hash(proposed))
	assert_false(proposed.contains("func _flowblocks_bridge_"))
	assert_false(proposed.contains("super._ready()"))
	assert_false(proposed.contains("super.add_value"))
	assert_true(proposed.contains("# keep this declaration"))
	assert_true(proposed.contains("var health: int = 5"))
	assert_true(proposed.contains("# keep this comment"))
	assert_true(proposed.contains("func helper() -> void:"))
	assert_true(proposed.contains("# keep the tail"))

	var expected := source
	for record in records:
		expected = expected.replace(record.definition, "")
	assert_eq(proposed, expected)

	var wrong_hash := BridgeGenerator.plan_cleanup(
		source, records, {"expected_source_sha256": "0".repeat(64)}
	)
	assert_false(wrong_hash["ok"])
	assert_eq(wrong_hash["error_code"], BridgeGenerator.ERROR_SOURCE_HASH_MISMATCH)

	var wrong_owner := BridgeGenerator.plan_cleanup(
		source, records, {"base_path": "res://other/base.gd"}
	)
	assert_false(wrong_owner["ok"])
	assert_eq(wrong_owner["error_code"], BridgeGenerator.ERROR_OWNER_PATH_MISMATCH)

	var empty_result := BridgeGenerator.plan_cleanup(source, [])
	assert_true(empty_result["ok"])
	assert_false(empty_result["changed"])
	assert_eq(empty_result["proposed_source"], source)

	var invalid_entry := BridgeGenerator.plan_cleanup(source, [null])
	assert_false(invalid_entry["ok"])
	assert_eq(invalid_entry["error_code"], BridgeGenerator.ERROR_INVALID_RECORD)


func test_cleanup_refuses_missing_duplicate_or_modified_bridges() -> void:
	var source := _cleanup_base_source()
	var records := _cleanup_records()

	var modified_source := source.replace("\tsuper._ready()\n", "\tsuper._ready(1)\n")
	var modified := BridgeGenerator.plan_cleanup(modified_source, records)
	assert_false(modified["ok"])
	assert_true(_error_codes(modified).has(BridgeGenerator.ERROR_BRIDGE_MODIFIED), str(modified["errors"]))
	assert_eq(modified["proposed_source"], modified_source)

	var missing_source := source.replace(
		"func _flowblocks_bridge_ready_1():\n\tsuper._ready()\n\n", ""
	)
	var missing := BridgeGenerator.plan_cleanup(missing_source, records)
	assert_false(missing["ok"])
	assert_true(_error_codes(missing).has(BridgeGenerator.ERROR_BRIDGE_MISSING), str(missing["errors"]))

	var duplicate_source: String = source + "\n" + str(records[0].definition)
	var duplicate := BridgeGenerator.plan_cleanup(duplicate_source, [records[0]])
	assert_false(duplicate["ok"])
	assert_true(_error_codes(duplicate).has(BridgeGenerator.ERROR_BRIDGE_DUPLICATE), str(duplicate["errors"]))

	var unowned_record: LifecycleBridgeRecord = records[0].duplicate_record()
	unowned_record.owner_base_path = ""
	var unowned := BridgeGenerator.plan_cleanup(source, [unowned_record])
	assert_false(unowned["ok"])
	assert_true(_error_codes(unowned).has(BridgeGenerator.ERROR_OWNER_PATH_MISSING), str(unowned["errors"]))

	var invalid_source := source + "\nfunc broken(:\n\tpass\n"
	var invalid_result := BridgeGenerator.plan_cleanup(invalid_source, records)
	assert_false(invalid_result["ok"])
	assert_false(invalid_result["parse_ok"])
	assert_false(invalid_result["errors"].is_empty())
	assert_eq(invalid_result["proposed_source"], invalid_source)


func _setup(source_text: String = DEFAULT_SOURCE, visual_code: String = "visual_ready_count += 5") -> Dictionary:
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
	var block_script = BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	var ready_root = BlockSerialization.new(&"ready")
	var raw = BlockSerialization.new(&"raw_code")
	raw.raw_code = visual_code
	ready_root.children.append(raw)
	block_script.block_serialization_trees.append(BlockSerializationTree.new(ready_root))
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


func _options(preflight: Dictionary) -> Dictionary:
	var acks: Array = []
	for item in preflight.get("review_items", []):
		var code := str(item.get("code", ""))
		if not code.is_empty() and not acks.has(code):
			acks.append(code)
	for warning in preflight.get("warnings", []):
		var code := str(warning.get("code", ""))
		if not code.is_empty() and not acks.has(code):
			acks.append(code)
	return {
		"managed_root": MANAGED_ROOT,
		"acknowledged_review_items": acks,
	}


func _commit_setup(source_text: String = DEFAULT_SOURCE, selected_names: Array = []) -> Dictionary:
	var setup := _setup(source_text)
	var block_code = setup["block_code"]
	var preflight: Dictionary = Preflight.analyze(block_code, SCENE_PATH)
	var report := _confirmed_report(preflight, selected_names)
	var result: Dictionary = Writer.commit(block_code, report, SCENE_PATH, _options(preflight))
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["ownership_established"])
	setup["report"] = report
	setup["commit_result"] = result
	return setup


func _cleanup_scene(setup: Dictionary) -> void:
	var root: Node = setup["root"]
	if is_instance_valid(root):
		if root.is_inside_tree() and root.get_parent() != null:
			root.get_parent().remove_child(root)
		root.free()


func _super_source(parent_path: String) -> String:
	return (
		"extends \"%s\"\n"
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "var sampled: int = 0\n"
		+ "func _ready():\n"
		+ "\tsuper._ready()\n"
		+ "\tsampled = super.add_value(3)\n"
		+ "\tready_count += 1\n"
	) % parent_path


func _write_parent_script() -> String:
	var parent_path := SOURCE_ROOT + "parent.gd"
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
		)
	)
	return parent_path


func test_planner_bridges_carry_ownership_metadata() -> void:
	var parent_path := _write_parent_script()
	var setup := _commit_setup(_super_source(parent_path), ["_ready"])
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var provenance = block_script.adoption_provenance
	var base_path := str(provenance.adopted_base_path)
	var base_sha256 := str(provenance.adopted_base_sha256)

	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["complete"], str(result["function_by_name"]["_ready"].get("reasons", "")))
	assert_eq(result["bridge_count"], 2)
	assert_true(result["existing_bridges"].is_empty())
	assert_true(result["existing_bridge_names"].is_empty())

	for bridge in result["bridges"]:
		assert_eq(str(bridge["owner_base_path"]), base_path)
		assert_eq(str(bridge["owner_base_sha256_before"]), base_sha256)
		assert_eq(
			str(bridge["definition_sha256"]),
			BridgeGenerator.definition_hash(str(bridge["definition"]))
		)
		assert_not_null(bridge.get("record"))
		assert_true(bridge["record"] is LifecycleBridgeRecord)
		assert_eq(str(bridge["record"].name), str(bridge["name"]))
		assert_eq(str(bridge["record"].definition), str(bridge["definition"]))
		var validation := BridgeGenerator.validate_bridge_records([bridge["record"]], {})
		assert_true(validation["ok"], str(validation["errors"]))

	var proposed_source := str(result["base_edit"]["proposed_source"])
	var proposed_validation := BridgeGenerator.validate_bridge_against_base(
		proposed_source, result["bridges"]
	)
	assert_true(proposed_validation["ok"], str(proposed_validation["errors"]))
	var cleanup := BridgeGenerator.plan_cleanup(
		proposed_source,
		result["bridges"],
		{"base_path": base_path}
	)
	assert_true(cleanup["ok"], str(cleanup["errors"]))
	assert_eq(cleanup["removed_bridge_names"].size(), 2)

	_cleanup_scene(setup)


func test_planner_reserves_valid_owned_bridges_and_rejects_invalid_ones() -> void:
	var parent_path := _write_parent_script()
	var setup := _commit_setup(_super_source(parent_path), ["_ready"])
	var block_code = setup["block_code"]
	var block_script = setup["block_script"]
	var provenance = block_script.adoption_provenance
	var base_path := str(provenance.adopted_base_path)
	var old_base_source := FileAccess.get_file_as_string(base_path)
	var old_base_sha256 := str(provenance.adopted_base_sha256)
	var existing := BridgeGenerator.make_record(
		"_flowblocks_bridge_ready_1",
		"_ready",
		BridgeGenerator.KIND_STATEMENT,
		0,
		"_ready",
		"super._ready()",
		"",
		0,
		0,
		1,
		1,
		BridgeGenerator.newline_style_for(old_base_source),
		base_path,
		old_base_sha256
	)
	var extended_source := old_base_source + "\n" + existing.definition
	_write_text(base_path, extended_source)
	provenance.adopted_base_sha256 = Identity.compute_bytes_sha256(extended_source.to_utf8_buffer())
	assert_true(provenance.add_managed_bridge(existing))
	var live_base = setup["target"].get_script().get_base_script()
	assert_not_null(live_base)
	live_base.source_code = extended_source

	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["complete"], str(result["function_by_name"]["_ready"].get("reasons", "")))
	assert_eq(result["existing_bridge_names"], ["_flowblocks_bridge_ready_1"])
	assert_eq(result["existing_bridges"].size(), 1)
	assert_eq(result["bridge_count"], 2)
	var bridge_names: Array = []
	var reused_ready_bridge: Dictionary = {}
	for bridge in result["bridges"]:
		bridge_names.append(str(bridge["name"]))
		if str(bridge["name"]) == "_flowblocks_bridge_ready_1":
			reused_ready_bridge = bridge
	assert_true(bridge_names.has("_flowblocks_bridge_ready_1"), str(bridge_names))
	assert_true(bridge_names.has("_flowblocks_bridge_add_value_1"), str(bridge_names))
	assert_false(bridge_names.has("_flowblocks_bridge_ready_2"), str(bridge_names))
	assert_false(reused_ready_bridge.is_empty())
	assert_true(bool(reused_ready_bridge.get("reused", false)))
	assert_true(reused_ready_bridge["record"].dependent_functions.has("_ready"))
	assert_eq(result["base_edit"]["inserted_bridges"], ["_flowblocks_bridge_add_value_1"])
	var proposed_source := str(result["base_edit"]["proposed_source"])
	assert_eq(proposed_source.count(existing.definition), 1)
	assert_true(proposed_source.contains("func _flowblocks_bridge_add_value_1(arg0):"))
	assert_false(proposed_source.contains("func _flowblocks_bridge_ready_2():"))

	var base_bytes_before := FileAccess.get_file_as_bytes(base_path)
	var tampered_record = provenance.get_managed_bridge("_flowblocks_bridge_ready_1")
	tampered_record.definition = tampered_record.definition.replace(
		"super._ready()", "super._ready(1)"
	)
	tampered_record.definition_sha256 = BridgeGenerator.definition_hash(tampered_record.definition)
	var tampered_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(tampered_result["ok"])
	assert_eq(tampered_result["error_code"], Planner.ERROR_BRIDGE_OWNERSHIP_INVALID)
	assert_true(
		_error_codes(tampered_result).has(BridgeGenerator.ERROR_DEFINITION_MISMATCH)
		or _error_codes(tampered_result).has(BridgeGenerator.ERROR_BRIDGE_MODIFIED),
		str(tampered_result["errors"])
	)
	assert_eq(FileAccess.get_file_as_bytes(base_path), base_bytes_before)

	tampered_record.definition = existing.definition
	tampered_record.definition_sha256 = existing.definition_sha256
	tampered_record.owner_base_path = "res://other/base.gd"
	var wrong_owner_result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_false(wrong_owner_result["ok"])
	assert_eq(wrong_owner_result["error_code"], Planner.ERROR_BRIDGE_OWNERSHIP_INVALID)
	assert_true(
		_error_codes(wrong_owner_result).has(BridgeGenerator.ERROR_OWNER_PATH_MISMATCH),
		str(wrong_owner_result["errors"])
	)
	assert_eq(FileAccess.get_file_as_bytes(base_path), base_bytes_before)

	_cleanup_scene(setup)


func _collision_context(base_path: String) -> ScriptGenerationContext:
	return ScriptGenerationContext.new(
		base_path,
		true,
		[],
		{},
		"res://tests/test_scene.tscn::Player"
	)


func _collision_result(base_path: String) -> ScriptGenerationResult:
	var result := ScriptGenerationResult.new()
	result.extends_target = base_path
	result.signal_hooks = {}
	result.declared_variables = []
	result.declared_methods = []
	return result


func _write_base_script(path: String, bridge_definition: String, extra: String = "") -> void:
	var parent_path := _write_bridge_parent_script()
	_write_text(path, "extends \"%s\"\n" % parent_path + extra + "\n" + bridge_definition)


func test_collision_checker_allows_only_provenance_owned_bridges() -> void:
	var base_path := SOURCE_ROOT + "owned_bridge.gd"
	var bridge := _record("_flowblocks_bridge_ready_1", "_ready", BridgeGenerator.KIND_STATEMENT, 0, base_path)
	_write_base_script(base_path, bridge.definition)
	var block_script = BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	var provenance = AdoptionProvenanceScript.new()
	provenance.state = AdoptionProvenanceScript.STATE_OWNERSHIP_READY
	assert_true(provenance.add_managed_bridge(bridge))
	block_script.adoption_provenance = provenance

	var collisions: Array = CollisionChecker.find_collisions(
		_collision_context(base_path), block_script, _collision_result(base_path)
	)
	assert_false(_has_error(collisions, "reserved_namespace", bridge.name), str(collisions))
	assert_false(_has_error(collisions, "unowned_bridge", bridge.name), str(collisions))
	assert_false(_has_error(collisions, "invalid_managed_bridge", bridge.name), str(collisions))
	assert_true(collisions.is_empty(), str(collisions))

	var unowned_path := SOURCE_ROOT + "unowned_bridge.gd"
	_write_base_script(unowned_path, bridge.definition)
	var unowned_collisions: Array = CollisionChecker.find_collisions(
		_collision_context(unowned_path),
		BlockScriptSerializationScript.new("Node2D", [], [], "", 1),
		_collision_result(unowned_path)
	)
	assert_true(
		_has_error(unowned_collisions, "unowned_bridge", bridge.name),
		str(unowned_collisions)
	)
	assert_false(
		_has_error(unowned_collisions, "reserved_namespace", bridge.name),
		str(unowned_collisions)
	)

	var reserved_path := SOURCE_ROOT + "reserved_bridge.gd"
	_write_base_script(
		reserved_path,
		"",
		"func _flowblocks_custom() -> void:\n\tpass\n"
	)
	var reserved_collisions: Array = CollisionChecker.find_collisions(
		_collision_context(reserved_path),
		BlockScriptSerializationScript.new("Node2D", [], [], "", 1),
		_collision_result(reserved_path)
	)
	assert_true(
		_has_error(reserved_collisions, "reserved_namespace", "_flowblocks_custom"),
		str(reserved_collisions)
	)


func test_collision_checker_rejects_invalid_managed_bridge_ownership() -> void:
	var modified_path := SOURCE_ROOT + "modified_bridge.gd"
	var modified_bridge := _record(
		"_flowblocks_bridge_ready_1", "_ready", BridgeGenerator.KIND_STATEMENT, 0, modified_path
	)
	_write_base_script(
		modified_path,
		"func _flowblocks_bridge_ready_1():\n\tsuper._ready()\n\tpass\n"
	)
	var block_script = BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	var provenance = AdoptionProvenanceScript.new()
	provenance.state = AdoptionProvenanceScript.STATE_OWNERSHIP_READY
	assert_true(provenance.add_managed_bridge(modified_bridge))
	block_script.adoption_provenance = provenance
	var modified_collisions: Array = CollisionChecker.find_collisions(
		_collision_context(modified_path), block_script, _collision_result(modified_path)
	)
	assert_true(
		_has_error(modified_collisions, "invalid_managed_bridge", modified_bridge.name),
		str(modified_collisions)
	)
	assert_false(
		_has_error(modified_collisions, "reserved_namespace", modified_bridge.name),
		str(modified_collisions)
	)

	var missing_path := SOURCE_ROOT + "missing_bridge.gd"
	var missing_bridge := _record(
		"_flowblocks_bridge_ready_1", "_ready", BridgeGenerator.KIND_STATEMENT, 0, missing_path
	)
	_write_base_script(missing_path, "")
	var missing_script = BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	var missing_provenance = AdoptionProvenanceScript.new()
	missing_provenance.state = AdoptionProvenanceScript.STATE_OWNERSHIP_READY
	assert_true(missing_provenance.add_managed_bridge(missing_bridge))
	missing_script.adoption_provenance = missing_provenance
	var missing_collisions: Array = CollisionChecker.find_collisions(
		_collision_context(missing_path), missing_script, _collision_result(missing_path)
	)
	assert_true(
		_has_error(missing_collisions, "invalid_managed_bridge", missing_bridge.name),
		str(missing_collisions)
	)

	var wrong_owner_path := SOURCE_ROOT + "wrong_owner_bridge.gd"
	var wrong_owner_bridge := _record(
		"_flowblocks_bridge_ready_1", "_ready", BridgeGenerator.KIND_STATEMENT, 0, "res://other/base.gd"
	)
	_write_base_script(wrong_owner_path, wrong_owner_bridge.definition)
	var wrong_owner_script = BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	var wrong_owner_provenance = AdoptionProvenanceScript.new()
	wrong_owner_provenance.state = AdoptionProvenanceScript.STATE_OWNERSHIP_READY
	assert_true(wrong_owner_provenance.add_managed_bridge(wrong_owner_bridge))
	wrong_owner_script.adoption_provenance = wrong_owner_provenance
	var wrong_owner_collisions: Array = CollisionChecker.find_collisions(
		_collision_context(wrong_owner_path),
		wrong_owner_script,
		_collision_result(wrong_owner_path)
	)
	assert_true(
		_has_error(wrong_owner_collisions, "invalid_managed_bridge", wrong_owner_bridge.name),
		str(wrong_owner_collisions)
	)

	var invalid_record_path := SOURCE_ROOT + "invalid_record_bridge.gd"
	var invalid_record := _record(
		"_flowblocks_bridge_ready_1", "_ready", BridgeGenerator.KIND_STATEMENT, 0, invalid_record_path
	)
	_write_base_script(invalid_record_path, invalid_record.definition)
	var invalid_record_script = BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	var invalid_record_provenance = AdoptionProvenanceScript.new()
	invalid_record_provenance.state = AdoptionProvenanceScript.STATE_OWNERSHIP_READY
	invalid_record.definition_sha256 = "0".repeat(64)
	assert_true(invalid_record_provenance.add_managed_bridge(invalid_record))
	invalid_record_script.adoption_provenance = invalid_record_provenance
	var invalid_record_collisions: Array = CollisionChecker.find_collisions(
		_collision_context(invalid_record_path),
		invalid_record_script,
		_collision_result(invalid_record_path)
	)
	assert_true(
		_has_error(invalid_record_collisions, "invalid_managed_bridge", invalid_record.name),
		str(invalid_record_collisions)
	)


func test_shared_bridge_stays_while_any_dependent_function_remains() -> void:
	var parent_path := _write_parent_script()
	var source := (
		("extends \"%s\"\n" % parent_path)
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "var process_count: int = 0\n"
		+ "func _ready():\n"
		+ "\tsuper._ready()\n"
		+ "\tready_count += 1\n"
		+ "func _process(delta):\n"
		+ "\tsuper._ready()\n"
		+ "\tprocess_count += 1\n"
	)
	var setup := _commit_setup(source, ["_ready", "_process"])
	var block_code = setup["block_code"]
	var provenance = setup["block_script"].adoption_provenance
	var base_path := str(provenance.adopted_base_path)
	var result: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(result["ok"], str(result.get("error", "")))
	assert_true(result["complete"], str(result["function_by_name"]["_ready"].get("reasons", "")))
	assert_eq(result["bridge_count"], 1)
	assert_eq(result["bridges"].size(), 1)
	var bridge: Dictionary = result["bridges"][0]
	assert_eq(str(bridge["name"]), "_flowblocks_bridge_ready_1")
	var record: LifecycleBridgeRecord = bridge["record"]
	assert_true(record.dependent_functions.has("_ready"))
	assert_true(record.dependent_functions.has("_process"))
	assert_eq(
		result["function_by_name"]["_ready"]["super_calls"][0]["bridge_name"],
		"_flowblocks_bridge_ready_1"
	)
	assert_eq(
		result["function_by_name"]["_process"]["super_calls"][0]["bridge_name"],
		"_flowblocks_bridge_ready_1"
	)
	assert_eq(result["base_edit"]["inserted_bridges"], ["_flowblocks_bridge_ready_1"])
	var proposed_source := str(result["base_edit"]["proposed_source"])
	assert_eq(proposed_source.count(str(bridge["definition"])), 1)

	var retained := BridgeGenerator.plan_cleanup(
		proposed_source,
		result["bridges"],
		{"base_path": base_path, "active_functions": ["_process"]}
	)
	assert_false(retained["ok"])
	assert_eq(retained["error_code"], BridgeGenerator.ERROR_BRIDGE_REFERENCED)
	assert_eq(retained["referenced_bridge_names"], ["_flowblocks_bridge_ready_1"])
	assert_eq(retained["proposed_source"], proposed_source)
	assert_false(retained["changed"])
	assert_true(retained["removed_bridge_names"].is_empty())

	var retained_by_source := BridgeGenerator.plan_cleanup(
		proposed_source,
		result["bridges"],
		{
			"base_path": base_path,
			"generated_source": (
				"func _process_blocks(delta):\n"
				+ "\t_flowblocks_bridge_ready_1()\n"
			),
		}
	)
	assert_false(retained_by_source["ok"])
	assert_eq(retained_by_source["error_code"], BridgeGenerator.ERROR_BRIDGE_REFERENCED)
	assert_eq(retained_by_source["proposed_source"], proposed_source)

	var retained_by_named_source := BridgeGenerator.plan_cleanup(
		proposed_source,
		result["bridges"],
		{
			"base_path": base_path,
			"active_function_sources": {"_process": "_flowblocks_bridge_ready_1()"},
		}
	)
	assert_false(retained_by_named_source["ok"])
	assert_eq(retained_by_named_source["error_code"], BridgeGenerator.ERROR_BRIDGE_REFERENCED)

	var removed := BridgeGenerator.plan_cleanup(
		proposed_source,
		result["bridges"],
		{"base_path": base_path, "active_functions": []}
	)
	assert_true(removed["ok"], str(removed["errors"]))
	assert_true(removed["changed"])
	assert_eq(removed["removed_bridge_names"], ["_flowblocks_bridge_ready_1"])
	assert_false(str(removed["proposed_source"]).contains("func _flowblocks_bridge_ready_1"))
	_cleanup_scene(setup)


func test_cleanup_retry_and_repeated_planning_do_not_duplicate_bridges() -> void:
	var parent_path := _write_parent_script()
	var source := (
		("extends \"%s\"\n" % parent_path)
		+ "var ready_count: int = 0\n"
		+ "var visual_ready_count: int = 0\n"
		+ "func _ready():\n"
		+ "\tsuper._ready()\n"
		+ "\tready_count += 1\n"
	)
	var setup := _commit_setup(source, ["_ready"])
	var block_code = setup["block_code"]
	var provenance = setup["block_script"].adoption_provenance
	var base_path := str(provenance.adopted_base_path)
	var first_plan: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(first_plan["ok"], str(first_plan.get("error", "")))
	assert_true(first_plan["complete"], str(first_plan["function_by_name"]["_ready"].get("reasons", "")))
	assert_eq(first_plan["bridge_count"], 1)
	var second_plan: Dictionary = Planner.plan(block_code, null, SCENE_PATH)
	assert_true(second_plan["ok"], str(second_plan.get("error", "")))
	assert_eq(second_plan["bridges"].size(), first_plan["bridges"].size())
	assert_eq(
		second_plan["base_edit"]["proposed_source"],
		first_plan["base_edit"]["proposed_source"]
	)
	var proposed_source := str(first_plan["base_edit"]["proposed_source"])
	var definition := str(first_plan["bridges"][0]["definition"])
	assert_eq(proposed_source.count(definition), 1)

	var failed := BridgeGenerator.plan_cleanup(
		proposed_source,
		first_plan["bridges"],
		{"base_path": base_path, "expected_source_sha256": "0".repeat(64)}
	)
	assert_false(failed["ok"])
	assert_eq(failed["error_code"], BridgeGenerator.ERROR_SOURCE_HASH_MISMATCH)
	assert_eq(failed["proposed_source"], proposed_source)
	assert_false(failed["changed"])

	var cleanup_options := {
		"base_path": base_path,
		"expected_source_sha256": BridgeGenerator.definition_hash(proposed_source),
		"active_functions": [],
	}
	var retried := BridgeGenerator.plan_cleanup(
		proposed_source, first_plan["bridges"], cleanup_options
	)
	assert_true(retried["ok"], str(retried["errors"]))
	assert_true(retried["changed"])
	assert_eq(retried["removed_bridge_names"], ["_flowblocks_bridge_ready_1"])
	assert_false(str(retried["proposed_source"]).contains("_flowblocks_bridge_ready_1"))
	var repeated := BridgeGenerator.plan_cleanup(
		proposed_source, first_plan["bridges"], cleanup_options
	)
	assert_true(repeated["ok"], str(repeated["errors"]))
	assert_eq(repeated["proposed_source"], retried["proposed_source"])

	var cleanup_again := BridgeGenerator.plan_cleanup(
		str(retried["proposed_source"]),
		first_plan["bridges"],
		{"base_path": base_path, "active_functions": []}
	)
	assert_false(cleanup_again["ok"])
	assert_true(
		_error_codes(cleanup_again).has(BridgeGenerator.ERROR_BRIDGE_MISSING),
		str(cleanup_again["errors"])
	)
	_cleanup_scene(setup)


func test_developer_bridge_like_method_is_not_owned_and_collisions_are_avoided() -> void:
	var path := SOURCE_ROOT + "developer_bridge_like.gd"
	_write_base_script(
		path,
		"",
		"func _flowblocks_bridge_custom_99():\n\tpass\n"
	)
	var collisions: Array = CollisionChecker.find_collisions(
		_collision_context(path),
		BlockScriptSerializationScript.new("Node2D", [], [], "", 1),
		_collision_result(path)
	)
	assert_true(
		_has_error(collisions, "unowned_bridge", "_flowblocks_bridge_custom_99"),
		str(collisions)
	)
	assert_false(
		_has_error(collisions, "reserved_namespace", "_flowblocks_bridge_custom_99"),
		str(collisions)
	)

	var forbidden := BridgeGenerator.collect_forbidden_identifiers(
		"extends Node\nfunc _flowblocks_bridge_ready_1():\n\tpass\n",
		"extends \"base.gd\"\nvar _flowblocks_bridge_ready_2 = 0\n",
		["extends Node\nfunc _flowblocks_bridge_ready_3():\n\tpass\n"],
		[]
	)
	var allocated := BridgeGenerator.allocate_name("_ready", forbidden, {}, {})
	assert_eq(allocated, "_flowblocks_bridge_ready_4")


func test_ambiguous_owned_bridge_definitions_are_rejected() -> void:
	var parent_path := _write_bridge_parent_script()
	var first := _record("_flowblocks_bridge_ready_1", "_ready", BridgeGenerator.KIND_STATEMENT, 0)
	var second := _record("_flowblocks_bridge_ready_2", "_ready", BridgeGenerator.KIND_STATEMENT, 0)
	var source := (
		("extends \"%s\"\n" % parent_path)
		+ first.definition
		+ "\n"
		+ second.definition
	)
	var provenance = AdoptionProvenanceScript.new()
	provenance.state = AdoptionProvenanceScript.STATE_OWNERSHIP_READY
	assert_true(provenance.add_managed_bridge(first))
	assert_true(provenance.add_managed_bridge(second))
	var validation: Dictionary = BridgeGenerator.validate_owned_bridges(
		provenance, source, {"base_path": BASE_PATH}
	)
	assert_false(validation["ok"])
	assert_true(
		_error_codes(validation).has(BridgeGenerator.ERROR_AMBIGUOUS_DEFINITION),
		str(validation["errors"])
	)
	var cleanup := BridgeGenerator.plan_cleanup(
		source, [first, second], {"base_path": BASE_PATH, "active_functions": []}
	)
	assert_true(cleanup["ok"], str(cleanup["errors"]))
	assert_eq(cleanup["removed_bridge_names"].size(), 2)
