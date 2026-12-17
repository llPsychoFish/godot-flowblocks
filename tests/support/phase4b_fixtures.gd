extends RefCounted
## Shared Phase 4B source fixtures. These fixtures are for analysis tests only.

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")


static func move_with_keys_body() -> String:
	return "\n".join([
		"func _flowblocks_on_physics_process(delta) -> void:",
		"\tvar dir = Vector2()",
		"\tdir.x += float(Input.is_key_pressed(OS.find_keycode_from_string(str('D'))))",
		"\tdir.x -= float(Input.is_key_pressed(OS.find_keycode_from_string(str('A'))))",
		"\tdir.y += float(Input.is_key_pressed(OS.find_keycode_from_string(str('S'))))",
		"\tdir.y -= float(Input.is_key_pressed(OS.find_keycode_from_string(str('W'))))",
		"\tdir = dir.normalized()",
		"\tvelocity = dir*Vector2(100, 100)",
		"\tmove_and_slide()",
	])


static func variable_expressions_body() -> String:
	return "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\thealth = 100.0",
		"\thealth = (50.0 + 50.0)",
	])


static func input_with_raw_child_body() -> String:
	return "\n".join([
		"func _flowblocks_on_physics_process(delta) -> void:",
		"\tif (Input.is_action_just_pressed('jump')):",
		"\t\tvelocity.y = -400.0",
	])


static func function_calls_body() -> String:
	return "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('Ready')",
		"\tadd_to_group('enemies')",
		"\tmove_and_slide()",
		"\tget_tree().change_scene_to_file('res://next.tscn')",
	])


static func if_else_body() -> String:
	return "\n".join([
		"func _flowblocks_on_process(delta) -> void:",
		"\tprint('start')",
		"\tif (1.0 < 2.0):",
		"\t\tprint('inside')",
		"\telse:",
		"\t\tprint('outside')",
	])


static func loops_nested_body() -> String:
	return "\n".join([
		"func _flowblocks_on_process(delta) -> void:",
		"\tfor __i_1 in 3:",
		"\t\tprint('tick')",
		"\twhile (1.0 < 2.0):",
		"\t\tif (2.0 > 1.0):",
		"\t\t\tprint('deep')",
		"\t\tbreak",
	])


static func unsupported_comments_body() -> String:
	return "\n".join([
		"func _flowblocks_on_ready() -> void:",
		"\tprint('before')",
		"\tvar local_value = calculate_something(1, 2)",
		"\tif local_value > 0:",
		"\t\t@warning_ignore(\"unused_variable\")",
		"\t\tlocal_value += 1",
		"\t# keep this comment",
		"",
		"\tprint('after') # trailing comment",
		"\tprint('done')",
	])


static func custom_unmanaged_body() -> String:
	return "\n".join([
		"extends CharacterBody2D",
		"",
		"var health = 100",
		"",
		"func _ready() -> void:",
		"\t_flowblocks_on_ready()",
		"",
		"func custom_helper() -> void:",
		"\tprint(\"Custom code\")",
		"",
		"func _flowblocks_on_ready() -> void:",
		"\tprint('Ready')",
	])


static func custom_unmanaged_generated_source() -> String:
	return Identity.make_source(
		custom_unmanaged_body(),
		"res://scenes/game.tscn::CharacterBody2D"
	)


static func visual_variables_and_managed_methods_source() -> String:
	return "\n".join([
		"extends CharacterBody2D",
		"",
		"var health: float",
		"var score = 1",
		"",
		"func _ready() -> void:",
		"\t_flowblocks_on_ready()",
		"",
		"func _flowblocks_connect_signals() -> void:",
		"\tpass",
		"",
		"func _flowblocks_on_ready() -> void:",
		"\tpass",
		"",
		"func custom_action() -> void:",
		"\tprint('action')",
	])


static func body_fixtures() -> Array:
	return [
		{"name": "move_with_keys", "source": move_with_keys_body()},
		{"name": "variable_expressions", "source": variable_expressions_body()},
		{"name": "input_with_raw_child", "source": input_with_raw_child_body()},
		{"name": "function_calls", "source": function_calls_body()},
		{"name": "if_else", "source": if_else_body()},
		{"name": "loops_nested", "source": loops_nested_body()},
		{"name": "unsupported_comments", "source": unsupported_comments_body()},
	]


static func all_fixtures() -> Array:
	var fixtures := body_fixtures()
	fixtures.append({
		"name": "custom_unmanaged_generated",
		"source": custom_unmanaged_generated_source(),
	})
	fixtures.append({
		"name": "visual_variables_and_managed_methods",
		"source": visual_variables_and_managed_methods_source(),
	})
	return fixtures
