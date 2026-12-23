extends GutTest

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const TEST_ROOT := "user://m3a_identity_tests/"

var _temp_root := TEST_ROOT


func before_each() -> void:
	_remove_tree(_temp_root)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_temp_root))


func after_each() -> void:
	_remove_tree(_temp_root)


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry == "." or entry == "..":
			entry = dir.get_next()
			continue
		var child := path + "/" + entry
		if dir.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(child))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func test_make_source_round_trip() -> void:
	var body := "extends Node\n\nfunc _ready():\n\tpass\n"
	var source_id := "res://levels/level_1.tscn::Player"
	var source := Identity.make_source(body, source_id)
	assert_true(Identity.is_generated_source(source))
	var parsed: Dictionary = Identity.parse_header(source)
	assert_true(parsed["is_generated"])
	assert_true(parsed["valid"])
	assert_true(parsed["supported"])
	assert_eq(parsed["version"], Identity.FORMAT_VERSION)
	assert_eq(parsed["source_id"], source_id)
	assert_eq(parsed["body"], body)
	assert_eq(parsed["body_hash"], Identity.compute_body_hash(body))
	assert_true(parsed["body_hash_matches"])
	assert_eq(parsed["header_hash"].length(), 64)
	assert_eq(parsed["stored_header_hash"], parsed["header_hash"])
	assert_true(parsed["header_hash_matches"])
	assert_eq(parsed["error"], "")
	assert_true(not Identity.is_body_modified(source))
	assert_true(not Identity.is_header_modified(source))
	assert_true(not Identity.is_modified(source))


func test_format_version_is_two_and_v1_remains_supported() -> void:
	assert_eq(Identity.FORMAT_VERSION, 2)
	var body := "extends Node\n\nfunc _ready_blocks() -> void:\n\tpass\n"
	var source_id := "res://scene.tscn::Player"
	var v2_source := Identity.make_source(body, source_id)
	assert_true(v2_source.begins_with("# @flowblocks-generated v2\n"))
	var v2_parsed: Dictionary = Identity.parse_header(v2_source)
	assert_true(v2_parsed["valid"])
	assert_true(v2_parsed["supported"])
	assert_eq(v2_parsed["version"], 2)

	var v1_source := Identity.make_source(body, source_id, 1)
	assert_true(v1_source.begins_with("# @flowblocks-generated v1\n"))
	var v1_parsed: Dictionary = Identity.parse_header(v1_source)
	assert_true(v1_parsed["is_generated"])
	assert_true(v1_parsed["valid"])
	assert_true(v1_parsed["supported"])
	assert_eq(v1_parsed["version"], 1)
	assert_true(v1_parsed["body_hash_matches"])
	assert_true(v1_parsed["header_hash_matches"])
	assert_true(not Identity.is_modified(v1_source))

	var v3_source := Identity.make_source(body, source_id, 3)
	var v3_parsed: Dictionary = Identity.parse_header(v3_source)
	assert_true(v3_parsed["is_generated"])
	assert_false(v3_parsed["valid"])
	assert_false(v3_parsed["supported"])
	assert_eq(v3_parsed["version"], 3)


func test_handwritten_source_is_not_generated() -> void:
	var source := "extends Node\n\nfunc _ready():\n\tpass\n"
	assert_true(not Identity.is_generated_source(source))
	var parsed: Dictionary = Identity.parse_header(source)
	assert_true(not parsed["is_generated"])
	assert_true(not parsed["valid"])
	assert_true(not parsed["error"].is_empty())
	assert_true(not Identity.is_body_modified(source))


func test_body_modified_detection() -> void:
	var source := Identity.make_source("extends Node\n\nfunc _ready():\n\tpass\n", "res://scene.tscn::A")
	var edited := source.replace("pass", "print('edited')")
	assert_true(Identity.is_generated_source(edited))
	var parsed: Dictionary = Identity.parse_header(edited)
	assert_true(parsed["valid"])
	assert_true(not parsed["body_hash_matches"])
	assert_true(parsed["header_hash_matches"])
	assert_true(Identity.is_body_modified(edited))
	assert_true(not Identity.is_header_modified(edited))
	assert_true(Identity.is_modified(edited))


func test_header_metadata_edit_is_detected() -> void:
	var source := Identity.make_source("extends Node\n", "res://scene.tscn::Player")
	var edited := source.replace(
		"# @flowblocks-source: res://scene.tscn::Player",
		"# @flowblocks-source: res://scene.tscn::Other"
	)
	assert_true(Identity.is_generated_source(edited))
	var parsed: Dictionary = Identity.parse_header(edited)
	assert_true(parsed["valid"])
	assert_true(parsed["body_hash_matches"])
	assert_true(not parsed["header_hash_matches"])
	assert_true(Identity.is_header_modified(edited))
	assert_true(not Identity.is_body_modified(edited))
	assert_true(Identity.is_modified(edited))


func test_malformed_hash_metadata_is_invalid() -> void:
	var malformed := (
		"# @flowblocks-generated v1\n"
		+ "# @flowblocks-source: res://scene.tscn::Player\n"
		+ "# @flowblocks-body-sha256: not-a-sha256\n"
		+ "# @flowblocks-header-sha256: also-not-a-sha256\n"
		+ "extends Node\n"
	)
	assert_true(Identity.is_generated_source(malformed))
	var parsed: Dictionary = Identity.parse_header(malformed)
	assert_true(parsed["is_generated"])
	assert_true(not parsed["valid"])
	assert_true(parsed["error"].contains("hash"))
	assert_true(Identity.is_modified(malformed))


func _legacy_source(body: String, source_id: String) -> String:
	var normalized := body.replace("\r\n", "\n").replace("\r", "\n")
	var stored := normalized.sha256_text()
	var header_hash := Identity.compute_header_hash(Identity.FORMAT_VERSION, source_id, stored)
	return (
		"# @flowblocks-generated v%d\n# @flowblocks-source: %s\n"
		+ "# @flowblocks-body-sha256: %s\n# @flowblocks-header-sha256: %s\n%s"
	) % [Identity.FORMAT_VERSION, source_id, stored, header_hash, normalized]


func test_trailing_newline_counts_share_canonical_identity() -> void:
	var base := "extends Node\n\nfunc _ready():\n\tpass"
	var canonical := base + "\n"
	var expected_hash := Identity.compute_body_hash(canonical)
	for count in [0, 1, 2]:
		var body: String = base + "\n".repeat(count)
		assert_eq(Identity.canonicalize_body(body), canonical)
		assert_eq(Identity.compute_body_hash(body), expected_hash)
		var source := Identity.make_source(body, "res://scene.tscn::A")
		var parsed: Dictionary = Identity.parse_header(source)
		assert_true(parsed["valid"])
		assert_true(parsed["body_hash_matches"])
		assert_eq(parsed["body"], canonical)
		assert_true(not Identity.is_modified(source))


func test_trailing_newline_edits_do_not_mark_file_modified() -> void:
	var source := Identity.make_source(
		"extends Node\n\nfunc _ready():\n\tpass\n", "res://scene.tscn::A"
	)
	var stripped := source.substr(0, source.length() - 1)
	assert_true(not Identity.is_modified(stripped))
	assert_true(Identity.parse_header(stripped)["body_hash_matches"])
	var extra := source + "\n"
	assert_true(not Identity.is_modified(extra))
	assert_true(Identity.parse_header(extra)["body_hash_matches"])
	var code_edit := stripped.replace("pass", "print('edited')")
	assert_true(Identity.is_modified(code_edit))
	assert_true(not Identity.parse_header(code_edit)["body_hash_matches"])


func test_legacy_exact_hash_headers_remain_valid() -> void:
	var base := "extends Node\n\nfunc _ready():\n\tpass"
	var source_id := "res://scene.tscn::Player"
	var exact_legacy := _legacy_source(base + "\n\n", source_id)
	var parsed_exact: Dictionary = Identity.parse_header(exact_legacy)
	assert_true(parsed_exact["valid"])
	assert_true(parsed_exact["body_hash_matches"])
	assert_true(not Identity.is_modified(exact_legacy))
	# A later editor save can trim the trailing newlines of an old file.
	var header := exact_legacy.substr(0, exact_legacy.find(base + "\n\n"))
	for count in [0, 1]:
		var trimmed_source := header + base + "\n".repeat(count)
		assert_true(trimmed_source != exact_legacy)
		var parsed_trimmed: Dictionary = Identity.parse_header(trimmed_source)
		assert_true(parsed_trimmed["valid"])
		assert_true(parsed_trimmed["body_hash_matches"])
		assert_true(parsed_trimmed["header_hash_matches"])
		assert_true(not Identity.is_modified(trimmed_source))


func test_comment_edits_fail_hash_verification() -> void:
	var source := Identity.make_source(
		"extends Node\n\n# first comment\nfunc _ready():\n\tpass\n", "res://scene.tscn::A"
	)
	var edited := source.replace("# first comment", "# second comment")
	var parsed: Dictionary = Identity.parse_header(edited)
	assert_true(parsed["valid"])
	assert_true(not parsed["body_hash_matches"])
	assert_true(Identity.is_body_modified(edited))
	assert_true(Identity.is_modified(edited))


func test_interior_whitespace_edits_fail_hash_verification() -> void:
	var source := Identity.make_source(
		"extends Node\n\nfunc _ready():\n\tpass\n", "res://scene.tscn::A"
	)
	var edited := source.replace("\tpass", "  pass")
	assert_true(edited != source)
	var parsed: Dictionary = Identity.parse_header(edited)
	assert_true(parsed["valid"])
	assert_true(not parsed["body_hash_matches"])
	assert_true(Identity.is_body_modified(edited))
	assert_true(Identity.is_modified(edited))


func test_crlf_header_and_body_are_normalized() -> void:
	var source := Identity.make_source("extends Node\n\nfunc _ready():\n\tpass\n", "res://scene.tscn::A")
	var crlf_source := source.replace("\n", "\r\n")
	assert_true(Identity.is_generated_source(crlf_source))
	var parsed: Dictionary = Identity.parse_header(crlf_source)
	assert_true(parsed["valid"])
	assert_true(parsed["body_hash_matches"])
	assert_true(parsed["header_hash_matches"])
	assert_true(not Identity.is_modified(crlf_source))


func test_unsupported_and_incomplete_headers() -> void:
	var unsupported := "# @flowblocks-generated v99\n# @flowblocks-source: x\n# @flowblocks-body-sha256: y\n"
	assert_true(Identity.is_generated_source(unsupported))
	var parsed_unsupported: Dictionary = Identity.parse_header(unsupported)
	assert_true(parsed_unsupported["is_generated"])
	assert_true(not parsed_unsupported["valid"])
	assert_true(not parsed_unsupported["supported"])
	assert_eq(parsed_unsupported["version"], 99)
	assert_true(Identity.is_body_modified(unsupported))

	var incomplete := "# @flowblocks-generated v1\n"
	assert_true(Identity.is_generated_source(incomplete))
	var parsed_incomplete: Dictionary = Identity.parse_header(incomplete)
	assert_true(parsed_incomplete["is_generated"])
	assert_true(not parsed_incomplete["valid"])


func test_dynamic_scripts_detected() -> void:
	var generated := GDScript.new()
	generated.set_source_code(Identity.make_source("extends Node\n", "res://scene.tscn::A"))
	generated.reload()
	assert_true(Identity.is_generated_script(generated))
	var handwritten := GDScript.new()
	handwritten.set_source_code("extends Node\n")
	handwritten.reload()
	assert_true(not Identity.is_generated_script(handwritten))
	assert_true(not Identity.is_generated_script(null))


func test_generated_chain_detection() -> void:
	var base_path := _temp_root + "base.gd"
	var generated_path := _temp_root + "generated.gd"
	var leaf_path := _temp_root + "leaf.gd"
	_write_text(base_path, "extends Node\n\nvar base_value: int = 1\n")
	_write_text(
		generated_path,
		Identity.make_source("extends \"%s\"\n" % base_path, "res://scene.tscn::A")
	)
	_write_text(leaf_path, "extends \"%s\"\n" % generated_path)
	var base_script = load(base_path)
	var generated_script = load(generated_path)
	var leaf_script = load(leaf_path)
	assert_not_null(base_script)
	assert_not_null(generated_script)
	assert_not_null(leaf_script)
	assert_true(not Identity.chain_contains_generated(base_script))
	assert_true(Identity.chain_contains_generated(generated_script))
	assert_true(Identity.chain_contains_generated(leaf_script))
	assert_eq(Identity.top_generated_script(leaf_script), generated_script)
	assert_eq(Identity.top_generated_script(generated_script), generated_script)
	assert_null(Identity.top_generated_script(base_script))
	assert_eq(Identity.find_generated_scripts_in_chain(leaf_script).size(), 1)


func test_generated_path_is_deterministic() -> void:
	var first: Dictionary = Identity.generated_path_for("res://levels/level_1.tscn", NodePath("Player/Hitbox"))
	var second: Dictionary = Identity.generated_path_for("res://levels/level_1.tscn", NodePath("Player/Hitbox"))
	assert_true(first["ok"])
	assert_eq(first["path"], second["path"])
	var hitbox_source_id := "res://levels/level_1.tscn::Player/Hitbox"
	assert_eq(first["source_id"], hitbox_source_id)
	assert_eq(
		first["path"],
		(
			"res://generated/flowblocks/levels/level_1/level_1_Player__Hitbox_%s_blocks.gd"
			% hitbox_source_id.sha256_text().substr(0, 12)
		)
	)

	var root_result: Dictionary = Identity.generated_path_for("res://levels/level_1.tscn", NodePath("."))
	assert_true(root_result["ok"])
	var root_source_id := "res://levels/level_1.tscn::."
	assert_eq(root_result["source_id"], root_source_id)
	assert_eq(
		root_result["path"],
		(
			"res://generated/flowblocks/levels/level_1/level_1_root_%s_blocks.gd"
			% root_source_id.sha256_text().substr(0, 12)
		)
	)

	var top_level: Dictionary = Identity.generated_path_for("res://player.tscn", NodePath("Player"))
	var top_level_source_id := "res://player.tscn::Player"
	assert_eq(
		top_level["path"],
		(
			"res://generated/flowblocks/player/player_Player_%s_blocks.gd"
			% top_level_source_id.sha256_text().substr(0, 12)
		)
	)


func test_sanitized_paths_do_not_collide() -> void:
	var spaced: Dictionary = Identity.generated_path_for("res://scene.tscn", NodePath("My Node@1"))
	assert_true(spaced["ok"])
	assert_true(spaced["path"].contains("My_Node_1_"))
	assert_true(not spaced["path"].contains(" "))
	assert_true(not spaced["path"].contains("@"))

	var slash_path: String = Identity.generated_path_for("res://scene.tscn", NodePath("A/B"))["path"]
	var double_underscore_path: String = Identity.generated_path_for("res://scene.tscn", NodePath("A__B"))["path"]
	assert_true(slash_path != double_underscore_path)

	var space_path: String = Identity.generated_path_for("res://scene.tscn", NodePath("A B"))["path"]
	var underscore_path: String = Identity.generated_path_for("res://scene.tscn", NodePath("A_B"))["path"]
	assert_true(space_path != underscore_path)

	var upper_node: String = Identity.generated_path_for("res://scene.tscn", NodePath("Player"))["path"]
	var lower_node: String = Identity.generated_path_for("res://scene.tscn", NodePath("player"))["path"]
	assert_true(upper_node != lower_node)
	assert_true(upper_node.to_lower() != lower_node.to_lower())

	var upper_scene: String = Identity.generated_path_for("res://Level.tscn", NodePath("Player"))["path"]
	var lower_scene: String = Identity.generated_path_for("res://level.tscn", NodePath("Player"))["path"]
	assert_true(upper_scene.to_lower() != lower_scene.to_lower())


func test_invalid_scene_and_node_paths() -> void:
	assert_true(not Identity.generated_path_for("", NodePath("Player"))["ok"])
	assert_true(not Identity.generated_path_for("user://scene.tscn", NodePath("Player"))["ok"])
	assert_true(not Identity.generated_path_for("res://", NodePath("Player"))["ok"])
	assert_true(not Identity.generated_path_for("res://scene.tscn", NodePath("../Bad"))["ok"])
	assert_true(not Identity.generated_path_for("res://scene.tscn", NodePath("/Absolute"))["ok"])
	assert_true(not Identity.generated_path_for("res://scene.tscn", "A//B")["ok"])


func test_managed_path_checks() -> void:
	assert_true(Identity.is_managed_path("res://generated/flowblocks/scene/Player_blocks.gd"))
	assert_true(not Identity.is_managed_path("res://generated/flowblocks/"))
	assert_true(not Identity.is_managed_path("res://generated/flowblocks/../evil.gd"))
	assert_true(not Identity.is_managed_path("res://user_script.gd"))
	assert_true(Identity.is_managed_path("user://custom_root/a/b.gd", "user://custom_root/"))
	assert_true(not Identity.is_managed_path("user://other/b.gd", "user://custom_root/"))
