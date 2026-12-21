extends GutTest

const BlockScriptSerializationScript = preload("res://addons/block_code/serialization/block_script_serialization.gd")
const AdoptionProvenanceScript = preload("res://addons/block_code/script_adoption/adoption_provenance.gd")

const TEST_ROOT := "user://phase4ea3_provenance/"


func before_each() -> void:
	_remove_tree(TEST_ROOT)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TEST_ROOT))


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
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path + entry))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _sample_provenance():
	var provenance = AdoptionProvenanceScript.new()
	provenance.state = AdoptionProvenanceScript.STATE_OWNERSHIP_READY
	provenance.original_script_path = "res://example/player.gd"
	provenance.original_script_sha256 = "a".repeat(64)
	provenance.adopted_base_path = "res://generated/flowblocks/example/player/Player_hash_adopted_base.gd"
	provenance.adopted_base_sha256 = "b".repeat(64)
	provenance.generated_source_id = "res://example/player.tscn::Player"
	provenance.scene_path = "res://example/player.tscn"
	provenance.node_path = "Player"
	provenance.selected_functions.assign(["_ready", "_physics_process"])
	provenance.acknowledged_review_items.assign(["external_script_references", "reference_scan_limitations"])
	return provenance


func test_provenance_defaults_are_empty() -> void:
	var provenance = AdoptionProvenanceScript.new()
	assert_eq(provenance.schema_version, AdoptionProvenanceScript.SCHEMA_VERSION)
	assert_eq(provenance.state, "")
	assert_eq(provenance.original_script_path, "")
	assert_eq(provenance.original_script_sha256, "")
	assert_eq(provenance.adopted_base_path, "")
	assert_eq(provenance.adopted_base_sha256, "")
	assert_eq(provenance.generated_source_id, "")
	assert_eq(provenance.scene_path, "")
	assert_eq(provenance.node_path, "")
	assert_true(provenance.selected_functions.is_empty())
	assert_true(provenance.acknowledged_review_items.is_empty())
	assert_true(provenance.is_empty())
	assert_false(provenance.has_ownership_ready())


func test_provenance_records_ownership_ready_state() -> void:
	var provenance = _sample_provenance()
	assert_eq(provenance.state, AdoptionProvenanceScript.STATE_OWNERSHIP_READY)
	assert_true(provenance.has_ownership_ready())
	assert_false(provenance.is_empty())
	assert_eq(provenance.selected_functions, ["_ready", "_physics_process"])
	assert_eq(
		provenance.acknowledged_review_items,
		["external_script_references", "reference_scan_limitations"]
	)


func test_provenance_duplicate_is_independent() -> void:
	var provenance = _sample_provenance()
	var copy = provenance.duplicate_provenance()
	copy.selected_functions.append("_process")
	copy.acknowledged_review_items.clear()
	assert_eq(provenance.selected_functions, ["_ready", "_physics_process"])
	assert_eq(provenance.acknowledged_review_items.size(), 2)


func test_provenance_clear_resets_fields() -> void:
	var provenance = _sample_provenance()
	provenance.clear_provenance()
	assert_eq(provenance.schema_version, AdoptionProvenanceScript.SCHEMA_VERSION)
	assert_true(provenance.is_empty())
	assert_true(provenance.selected_functions.is_empty())
	assert_true(provenance.acknowledged_review_items.is_empty())


func test_block_script_has_optional_provenance_by_default() -> void:
	var block_script = BlockScriptSerializationScript.new()
	assert_null(block_script.adoption_provenance)
	assert_false(block_script.has_adoption_provenance())
	block_script.adoption_provenance = _sample_provenance()
	assert_true(block_script.has_adoption_provenance())
	block_script.clear_adoption_provenance()
	assert_null(block_script.adoption_provenance)
	assert_false(block_script.has_adoption_provenance())


func test_serialization_round_trips_provenance() -> void:
	var block_script = BlockScriptSerializationScript.new("Node2D", [], [], "", 1)
	block_script.adoption_provenance = _sample_provenance()
	var path := TEST_ROOT + "block_script.tres"
	var save_error := ResourceSaver.save(block_script, path)
	assert_eq(save_error, OK)
	var loaded = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_not_null(loaded)
	assert_true(loaded is BlockScriptSerializationScript)
	assert_not_null(loaded.adoption_provenance)
	assert_eq(loaded.adoption_provenance.state, AdoptionProvenanceScript.STATE_OWNERSHIP_READY)
	assert_eq(loaded.adoption_provenance.original_script_path, "res://example/player.gd")
	assert_eq(loaded.adoption_provenance.selected_functions, ["_ready", "_physics_process"])
	assert_eq(
		loaded.adoption_provenance.acknowledged_review_items,
		["external_script_references", "reference_scan_limitations"]
	)


func test_legacy_resource_without_provenance_still_loads() -> void:
	var scene: PackedScene = load("res://tests/data/simple_spawner_compat.tscn")
	assert_not_null(scene)
	var root: Node = scene.instantiate()
	autoqfree(root)
	var block_code := root.get_node("SimpleSpawner/BlockCode")
	assert_not_null(block_code)
	assert_null(block_code.block_script.adoption_provenance)
	assert_false(block_code.block_script.has_adoption_provenance())
