extends GutTest

const Catalog = preload("res://addons/block_code/script_sync/block_template_catalog.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")


func before_each() -> void:
	BlocksCatalog.setup()


func _move_template() -> Catalog.Template:
	for candidate in Catalog.get_templates():
		if candidate.id == "characterbody2d_move":
			return candidate
	return null


func _assert_unsupported_without_partial(source: String, context: Dictionary = {}) -> void:
	var result: Catalog.MatchResult = Catalog.match_source(source, context)
	assert_eq(str(result.status), "unsupported", source)
	assert_eq(result.source, source, source)
	assert_eq(result.block_name, "", source)
	assert_eq(result.template_id, "", source)
	assert_eq(result.candidate_ids.size(), 0, source)
	assert_true(result.bindings.is_empty(), source)


func test_every_template_block_exists() -> void:
	var templates: Array = Catalog.get_templates()
	assert_gt(templates.size(), 0, "Catalog should contain templates.")
	for template in templates:
		var positive: Catalog.MatchResult = Catalog.match_source(
			template.positive_fixture, template.fixture_context
		)
		assert_eq(
			str(positive.status),
			"matched",
			"Positive fixture must match for %s" % template.id
		)
		var block_name: String = Catalog.resolve_block_name(template, positive.bindings)
		assert_false(block_name.is_empty(), "Template %s must resolve a block name." % template.id)
		if template.dynamic_kind == Catalog.DYNAMIC_VARIABLE_SETTER:
			var definitions: Array = BlocksCatalog.get_variable_block_definitions([
				VariableDefinition.new("score", TYPE_INT),
			])
			var found := false
			for definition in definitions:
				if String(definition.name) == block_name:
					found = true
					break
			assert_true(
				found,
				"Variable setter block %s from %s must exist." % [block_name, template.id]
			)
		else:
			assert_true(
				BlocksCatalog.has_block(StringName(block_name)),
				"Block %s from template %s must exist." % [block_name, template.id]
			)


func test_every_template_has_positive_fixture_match() -> void:
	for template in Catalog.get_templates():
		var result: Catalog.MatchResult = Catalog.match_source(
			template.positive_fixture, template.fixture_context
		)
		assert_eq(
			str(result.status),
			"matched",
			"%s positive fixture returned %s (%s)" % [template.id, result.status, result.message]
		)
		assert_eq(result.source, template.positive_fixture, template.id)
		assert_eq(result.template_id, template.id, template.id)
		assert_false(result.block_name.is_empty(), template.id)
		if template.dynamic_kind == Catalog.DYNAMIC_VARIABLE_SETTER:
			assert_eq(result.block_name, "set_var_score", template.id)
		else:
			assert_eq(result.block_name, template.block_name, template.id)


func test_every_template_has_negative_near_miss() -> void:
	for template in Catalog.get_templates():
		var result: Catalog.MatchResult = Catalog.match_source(
			template.negative_fixture, template.fixture_context
		)
		assert_eq(
			str(result.status),
			"unsupported",
			"%s negative fixture returned %s (%s)" % [template.id, result.status, result.message]
		)


func test_positive_match_keeps_argument_source_spans() -> void:
	var source := "print(\"hello\")"
	var result: Catalog.MatchResult = Catalog.match_source(source)
	assert_eq(str(result.status), "matched")
	assert_eq(result.template_id, "print")
	assert_eq(result.block_name, "print")
	assert_true(result.bindings.has("text"))
	var binding: Catalog.Binding = result.bindings["text"]
	assert_eq(binding.name, "text")
	assert_eq(binding.source, "\"hello\"")
	assert_eq(source.substr(binding.start_offset, binding.end_offset - binding.start_offset), "\"hello\"")
	assert_eq(result.start_offset, 0)
	assert_eq(result.end_offset, source.length())
	assert_eq(result.source, source)


func test_positive_input_action_keeps_fixed_argument_and_source_span() -> void:
	var source := "Input.is_action_just_pressed('jump')"
	var result: Catalog.MatchResult = Catalog.match_source(source)
	assert_eq(str(result.status), "matched")
	assert_eq(result.template_id, "input_action_just_pressed")
	assert_eq(result.block_name, "is_input_actioned")
	assert_eq(result.fixed_arguments.get("action", ""), "just_pressed")
	var binding: Catalog.Binding = result.bindings["action_name"]
	assert_eq(binding.source, "'jump'")
	assert_eq(source.substr(binding.start_offset, binding.end_offset - binding.start_offset), "'jump'")


func test_multiline_move_with_keys_lf_and_crlf_bindings_match_original_source() -> void:
	var template := _move_template()
	assert_not_null(template)
	for ending in ["\n", "\r\n"]:
		var label := "LF" if ending == "\n" else "CRLF"
		var source: String = template.positive_fixture.replace("\n", ending)
		var result: Catalog.MatchResult = Catalog.match_source(source, template.fixture_context)
		assert_eq(str(result.status), "matched", label)
		assert_eq(result.bindings.size(), 5, label)
		var expected_sources := {
			"right": "\"D\"",
			"left": "\"A\"",
			"down": "\"S\"",
			"up": "\"W\"",
			"speed": "Vector2(100, 100)",
		}
		for parameter_name in expected_sources:
			assert_true(result.bindings.has(parameter_name), "%s %s" % [label, parameter_name])
			var binding: Catalog.Binding = result.bindings[parameter_name]
			assert_eq(binding.source, expected_sources[parameter_name], "%s %s" % [label, parameter_name])
			assert_eq(
				source.substr(binding.start_offset, binding.end_offset - binding.start_offset),
				expected_sources[parameter_name],
				"%s %s span" % [label, parameter_name]
			)


func test_move_with_keys_extra_statement_inside_sequence_is_unsupported() -> void:
	var template := _move_template()
	assert_not_null(template)
	var lines: Array = template.positive_fixture.split("\n")
	lines.insert(6, "print(\"extra\")")
	var source := "\n".join(lines)
	_assert_unsupported_without_partial(source, template.fixture_context)


func test_move_with_keys_intervening_comment_is_unsupported() -> void:
	var template := _move_template()
	assert_not_null(template)
	var lines: Array = template.positive_fixture.split("\n")
	lines.insert(5, "# comment")
	var source := "\n".join(lines)
	_assert_unsupported_without_partial(source, template.fixture_context)


func test_move_with_keys_intervening_blank_line_is_unsupported() -> void:
	var template := _move_template()
	assert_not_null(template)
	var lines: Array = template.positive_fixture.split("\n")
	lines.insert(5, "")
	var source := "\n".join(lines)
	_assert_unsupported_without_partial(source, template.fixture_context)


func test_stop_is_context_sensitive() -> void:
	var audio: Catalog.MatchResult = Catalog.match_source("stop()", {
		"node_class": "AudioStreamPlayer",
	})
	assert_eq(str(audio.status), "matched")
	assert_eq(audio.template_id, "audio_stop")
	assert_eq(audio.block_name, "audiostreamplayer_stop")

	var animation: Catalog.MatchResult = Catalog.match_source("stop()", {
		"node_class": "AnimationPlayer",
	})
	assert_eq(str(animation.status), "matched")
	assert_eq(animation.template_id, "animation_stop")
	assert_eq(animation.block_name, "animationplayer_stop")

	var character_body: Catalog.MatchResult = Catalog.match_source("stop()", {
		"node_class": "CharacterBody2D",
	})
	assert_eq(str(character_body.status), "unsupported")
	assert_eq(character_body.candidate_ids.size(), 0)

	for context in [{}, {"node_class": ""}]:
		var unknown: Catalog.MatchResult = Catalog.match_source("stop()", context)
		assert_eq(str(unknown.status), "ambiguous")
		assert_eq(unknown.template_id, "")
		assert_eq(unknown.block_name, "")
		assert_eq(unknown.candidate_ids.size(), 2)
		assert_true("audio_stop" in unknown.candidate_ids)
		assert_true("animation_stop" in unknown.candidate_ids)
		assert_eq(unknown.candidates.size(), 2)


func test_ambiguous_property_and_variable_setter_returns_ambiguous() -> void:
	var result: Catalog.MatchResult = Catalog.match_source("visible = true", {
		"node_class": "CanvasItem",
		"managed_variables": {"visible": TYPE_BOOL},
	})
	assert_eq(str(result.status), "ambiguous")
	assert_true("CanvasItem_set_visible" in result.candidate_ids)
	assert_true("variable_setter" in result.candidate_ids)


func test_string_and_numeric_conditions_are_unsupported() -> void:
	var context := {"node_class": "CharacterBody2D"}
	for source in ["if \"x\":", "while \"x\":", "not \"x\"", "if 1:"]:
		_assert_unsupported_without_partial(source, context)


func test_loop_count_requires_an_integer() -> void:
	for source in ["for __i in \"a\":", "for __i in 3.5:", "for __i in true:"]:
		_assert_unsupported_without_partial(source)
	var valid: Catalog.MatchResult = Catalog.match_source("for __i in 3:")
	assert_eq(str(valid.status), "matched")
	assert_eq(valid.block_name, "for")


func test_compare_rejects_strings_and_unknown_identifiers() -> void:
	for source in ["\"a\" == \"b\"", "unknown_variable == 1", "true == false"]:
		_assert_unsupported_without_partial(source)
	var valid: Catalog.MatchResult = Catalog.match_source("1 == 2")
	assert_eq(str(valid.status), "matched")
	assert_eq(valid.block_name, "compare")


func test_unknown_identifiers_are_unsupported() -> void:
	_assert_unsupported_without_partial("print(unknown_variable)")
	_assert_unsupported_without_partial("unknown_variable == 1")
	_assert_unsupported_without_partial("if unknown_flag:", {"node_class": "CharacterBody2D"})
	_assert_unsupported_without_partial("visible = unknown_flag", {"node_class": "CanvasItem"})


func test_managed_variable_assignment_checks_type() -> void:
	var int_context := {"managed_variables": {"score": TYPE_INT}}
	var matched: Catalog.MatchResult = Catalog.match_source("score = 1", int_context)
	assert_eq(str(matched.status), "matched")
	assert_eq(matched.block_name, "set_var_score")
	assert_eq(matched.template_id, "variable_setter")
	assert_eq(matched.bindings["var_name"].source, "score")
	assert_eq(matched.bindings["value"].source, "1")
	_assert_unsupported_without_partial("score = \"text\"", int_context)
	_assert_unsupported_without_partial("score = 2.5", int_context)
	_assert_unsupported_without_partial("score = true", int_context)

	var float_context := {"managed_variables": {"speed_value": TYPE_FLOAT}}
	var float_matched: Catalog.MatchResult = Catalog.match_source("speed_value = 0.5", float_context)
	assert_eq(str(float_matched.status), "matched")
	assert_eq(float_matched.block_name, "set_var_speed_value")
	var widened_matched: Catalog.MatchResult = Catalog.match_source("speed_value = 2", float_context)
	assert_eq(str(widened_matched.status), "matched")
	_assert_unsupported_without_partial("speed_value = \"fast\"", float_context)

	var bool_context := {"managed_variables": {"flag": TYPE_BOOL}}
	var bool_matched: Catalog.MatchResult = Catalog.match_source("flag = true", bool_context)
	assert_eq(str(bool_matched.status), "matched")
	assert_eq(bool_matched.block_name, "set_var_flag")
	_assert_unsupported_without_partial("flag = 1", bool_context)

	_assert_unsupported_without_partial("other = 1", int_context)

	var definitions_context := {
		"managed_variables": [VariableDefinition.new("score", TYPE_INT)],
	}
	var definition_matched: Catalog.MatchResult = Catalog.match_source("score = 1", definitions_context)
	assert_eq(str(definition_matched.status), "matched")
	assert_eq(definition_matched.block_name, "set_var_score")


func test_managed_variables_are_allowed_when_type_matches() -> void:
	var score_context := {"managed_variables": {"score": TYPE_INT}}
	var comparison: Catalog.MatchResult = Catalog.match_source("score == 1", score_context)
	assert_eq(str(comparison.status), "matched")
	assert_eq(comparison.block_name, "compare")
	assert_eq(comparison.bindings["float1"].source, "score")
	assert_eq(comparison.bindings["float2"].source, "1")

	var flag_context := {"node_class": "CharacterBody2D", "managed_variables": {"flag": TYPE_BOOL}}
	var condition: Catalog.MatchResult = Catalog.match_source("if flag:", flag_context)
	assert_eq(str(condition.status), "matched")
	assert_eq(condition.block_name, "if")
	assert_eq(condition.bindings["condition"].source, "flag")

	_assert_unsupported_without_partial("flag == 1", flag_context)


func test_block_argument_names_match_block_definitions() -> void:
	var compare_result: Catalog.MatchResult = Catalog.match_source("1 == 2")
	assert_eq(str(compare_result.status), "matched")
	assert_true(compare_result.bindings.has("float1"))
	assert_true(compare_result.bindings.has("float2"))
	assert_false(compare_result.bindings.has("left"))
	assert_false(compare_result.bindings.has("right"))
	assert_eq(compare_result.fixed_arguments.get("op", ""), "==")
	assert_eq(compare_result.bindings["float1"].source, "1")
	assert_eq(compare_result.bindings["float2"].source, "2")

	var and_result: Catalog.MatchResult = Catalog.match_source("true and false")
	assert_eq(str(and_result.status), "matched")
	assert_true(and_result.bindings.has("bool1"))
	assert_true(and_result.bindings.has("bool2"))
	assert_false(and_result.bindings.has("left"))
	assert_false(and_result.bindings.has("right"))

	var or_result: Catalog.MatchResult = Catalog.match_source("true or false")
	assert_eq(str(or_result.status), "matched")
	assert_true(or_result.bindings.has("bool1"))
	assert_true(or_result.bindings.has("bool2"))

	var not_result: Catalog.MatchResult = Catalog.match_source("not true")
	assert_eq(str(not_result.status), "matched")
	assert_true(not_result.bindings.has("bool"))
	assert_false(not_result.bindings.has("value"))

	var for_result: Catalog.MatchResult = Catalog.match_source("for __i in 3:")
	assert_eq(str(for_result.status), "matched")
	assert_true(for_result.bindings.has("number"))
	assert_false(for_result.bindings.has("count"))
	assert_eq(for_result.bindings["number"].source, "3")


func test_unmatched_source_returns_unsupported_result() -> void:
	var source := "velocity.x = 200.0"
	var result: Catalog.MatchResult = Catalog.match_source(source, {
		"node_class": "CharacterBody2D",
	})
	assert_eq(str(result.status), "unsupported")
	assert_eq(result.source, source)
	assert_eq(result.block_name, "")
	assert_eq(result.candidate_ids.size(), 0)
	assert_true(result.bindings.is_empty())


func test_tokenizer_error_returns_error_result_not_unsupported() -> void:
	var source := "print(\"unterminated)"
	var result: Catalog.MatchResult = Catalog.match_source(source)
	assert_eq(str(result.status), "error")
	assert_eq(result.source, source)
	assert_eq(result.block_name, "")
	assert_true(result.bindings.is_empty())
	assert_false(result.errors.is_empty())


func _assert_bindings_equal(left: Dictionary, right: Dictionary, label: String) -> void:
	assert_eq(left.keys(), right.keys(), label)
	for key in left:
		if not right.has(key):
			continue
		var left_binding: Catalog.Binding = left[key]
		var right_binding: Catalog.Binding = right[key]
		assert_eq(left_binding.source, right_binding.source, label)
		assert_eq(left_binding.start_offset, right_binding.start_offset, label)
		assert_eq(left_binding.end_offset, right_binding.end_offset, label)
		assert_eq(left_binding.value_template_id, right_binding.value_template_id, label)
		_assert_bindings_equal(left_binding.nested_bindings, right_binding.nested_bindings, label)


func test_nested_value_templates_return_all_nested_bindings() -> void:
	var context := {"node_class": "CharacterBody2D"}

	var floor_and_true: Catalog.MatchResult = Catalog.match_source("is_on_floor() and true", context)
	assert_eq(str(floor_and_true.status), "matched")
	assert_eq(floor_and_true.block_name, "and")
	var bool1: Catalog.Binding = floor_and_true.bindings["bool1"]
	assert_eq(bool1.value_template_id, "is_on_floor")
	assert_eq(bool1.source, "is_on_floor()")
	assert_eq(
		floor_and_true.source.substr(bool1.start_offset, bool1.end_offset - bool1.start_offset),
		"is_on_floor()"
	)
	assert_eq(floor_and_true.bindings["bool2"].source, "true")
	assert_eq(floor_and_true.bindings["bool2"].value_template_id, "")

	var not_floor: Catalog.MatchResult = Catalog.match_source("not is_on_floor()", context)
	assert_eq(str(not_floor.status), "matched")
	assert_eq(not_floor.template_id, "not")
	var not_bool: Catalog.Binding = not_floor.bindings["bool"]
	assert_eq(not_bool.value_template_id, "is_on_floor")
	assert_eq(not_bool.source, "is_on_floor()")
	assert_eq(
		not_floor.source.substr(not_bool.start_offset, not_bool.end_offset - not_bool.start_offset),
		"is_on_floor()"
	)

	var double_not: Catalog.MatchResult = Catalog.match_source("not not true", context)
	assert_eq(str(double_not.status), "matched")
	assert_eq(double_not.template_id, "not")
	var outer_bool: Catalog.Binding = double_not.bindings["bool"]
	assert_eq(outer_bool.value_template_id, "not")
	assert_eq(outer_bool.source, "not true")
	assert_true(outer_bool.nested_bindings.has("bool"))
	assert_eq(outer_bool.nested_bindings["bool"].source, "true")

	var if_result: Catalog.MatchResult = Catalog.match_source("if is_on_floor() and true:", context)
	assert_eq(str(if_result.status), "matched")
	assert_eq(if_result.block_name, "if")
	var condition: Catalog.Binding = if_result.bindings["condition"]
	assert_eq(condition.value_template_id, "and")
	assert_eq(condition.source, "is_on_floor() and true")
	assert_eq(
		if_result.source.substr(condition.start_offset, condition.end_offset - condition.start_offset),
		"is_on_floor() and true"
	)
	assert_true(condition.nested_bindings.has("bool1"))
	assert_eq(condition.nested_bindings["bool1"].value_template_id, "is_on_floor")
	assert_eq(condition.nested_bindings["bool2"].source, "true")


func test_same_nested_template_on_different_ranges_keeps_distinct_spans() -> void:
	var source := "is_on_floor() and is_on_floor()"
	var result: Catalog.MatchResult = Catalog.match_source(source, {"node_class": "CharacterBody2D"})
	assert_eq(str(result.status), "matched")
	var first: Catalog.Binding = result.bindings["bool1"]
	var second: Catalog.Binding = result.bindings["bool2"]
	assert_eq(first.value_template_id, "is_on_floor")
	assert_eq(second.value_template_id, "is_on_floor")
	assert_eq(first.source, "is_on_floor()")
	assert_eq(second.source, "is_on_floor()")
	assert_eq(source.substr(first.start_offset, first.end_offset - first.start_offset), "is_on_floor()")
	assert_eq(source.substr(second.start_offset, second.end_offset - second.start_offset), "is_on_floor()")
	assert_ne(first.start_offset, second.start_offset)
	assert_lt(first.end_offset, second.start_offset)


func test_memoized_ambiguity_retains_all_binding_splits() -> void:
	var source := "true and true and true"
	for iteration in range(2):
		var result: Catalog.MatchResult = Catalog.match_source(source)
		assert_eq(str(result.status), "ambiguous")
		assert_eq(result.candidate_ids, ["and", "and"])
		assert_eq(result.candidates.size(), 2)
		var combinations: Array = []
		for candidate in result.candidates:
			assert_eq(candidate.template_id, "and")
			var left: Catalog.Binding = candidate.bindings["bool1"]
			var right: Catalog.Binding = candidate.bindings["bool2"]
			assert_eq(source.substr(left.start_offset, left.end_offset - left.start_offset), left.source)
			assert_eq(source.substr(right.start_offset, right.end_offset - right.start_offset), right.source)
			combinations.append("%s|%s" % [left.source, right.source])
		assert_true("true|true and true" in combinations)
		assert_true("true and true|true" in combinations)


func test_cache_separates_templates_with_same_block_and_range() -> void:
	var compare_sources := {
		"==": "1 == 2",
		"!=": "1 != 2",
		">": "1 > 2",
		"<": "1 < 2",
		">=": "1 >= 2",
		"<=": "1 <= 2",
	}
	for operator_text in compare_sources:
		var result: Catalog.MatchResult = Catalog.match_source(compare_sources[operator_text])
		assert_eq(str(result.status), "matched", operator_text)
		assert_eq(result.template_id, "compare_%s" % operator_text, operator_text)
		assert_eq(result.block_name, "compare", operator_text)
		assert_eq(result.fixed_arguments.get("op", ""), operator_text, operator_text)
		assert_eq(result.bindings["float1"].source, "1", operator_text)
		assert_eq(result.bindings["float2"].source, "2", operator_text)

	var action_cases := {
		"Input.is_action_pressed('move_left')": ["input_action_pressed", "pressed"],
		"Input.is_action_just_pressed('jump')": ["input_action_just_pressed", "just_pressed"],
		"Input.is_action_just_released('jump')": ["input_action_just_released", "just_released"],
	}
	for source in action_cases:
		var result: Catalog.MatchResult = Catalog.match_source(source)
		assert_eq(str(result.status), "matched", source)
		assert_eq(result.template_id, action_cases[source][0], source)
		assert_eq(result.block_name, "is_input_actioned", source)
		assert_eq(result.fixed_arguments.get("action", ""), action_cases[source][1], source)


func test_repeated_matching_is_consistent() -> void:
	var cases := [
		["stop()", {}, "ambiguous"],
		[
			"visible = true",
			{"node_class": "CanvasItem", "managed_variables": {"visible": TYPE_BOOL}},
			"ambiguous",
		],
		["true and true and true", {}, "ambiguous"],
		["is_on_floor() and true", {"node_class": "CharacterBody2D"}, "matched"],
		["if is_on_floor() and true:", {"node_class": "CharacterBody2D"}, "matched"],
		["score = 1", {"managed_variables": {"score": TYPE_INT}}, "matched"],
		["unknown_variable == 1", {}, "unsupported"],
		["print(\"unterminated)", {}, "error"],
	]
	for case_data in cases:
		var source: String = case_data[0]
		var context: Dictionary = case_data[1]
		var first: Catalog.MatchResult = Catalog.match_source(source, context)
		assert_eq(str(first.status), case_data[2], source)
		for iteration in range(4):
			var again: Catalog.MatchResult = Catalog.match_source(source, context)
			assert_eq(str(again.status), str(first.status), source)
			assert_eq(again.template_id, first.template_id, source)
			assert_eq(again.block_name, first.block_name, source)
			assert_eq(again.candidate_ids, first.candidate_ids, source)
			assert_eq(again.candidates.size(), first.candidates.size(), source)
			assert_eq(again.errors.size(), first.errors.size(), source)
			_assert_bindings_equal(again.bindings, first.bindings, source)
			for candidate_index in range(first.candidates.size()):
				_assert_bindings_equal(
					again.candidates[candidate_index].bindings,
					first.candidates[candidate_index].bindings,
					source
				)
