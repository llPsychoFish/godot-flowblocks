extends GutTest

const Catalog = preload("res://addons/block_code/script_sync/block_template_catalog.gd")
const Matcher = preload("res://addons/block_code/script_sync/gdscript_block_matcher.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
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


func _move_lines() -> Array:
	var template: Catalog.Template = _move_template()
	return template.positive_fixture.split("\n")


func _move_body(lines: Array, trailing_newline: bool = true) -> String:
	var body := "\n".join(lines)
	if trailing_newline:
		body += "\n"
	return body


func _assert_body_item_unsupported(
	body: String,
	context: Dictionary = {}
) -> Matcher.StatementMatchResult:
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
	assert_eq(str(result.status), "ok", body)
	assert_eq(result.items.size(), 1, body)
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "unsupported", body)
	assert_eq(item.source, body, body)
	assert_eq(item.template_id, "", body)
	assert_eq(item.block_name, "", body)
	assert_true(item.bindings.is_empty(), body)
	assert_true(item.children.is_empty(), body)
	assert_false(item.round_trip_verified, body)
	return item


func _assert_item_source_matches_offsets(
	body: String,
	item: Matcher.StatementMatchResult
) -> void:
	assert_eq(
		body.substr(item.start_offset, item.end_offset - item.start_offset),
		item.source,
		"%s offsets" % item.kind
	)


func _assert_binding_offsets(body: String, bindings: Dictionary, label: String) -> void:
	for key in bindings:
		var binding: Catalog.Binding = bindings[key]
		assert_eq(
			body.substr(binding.start_offset, binding.end_offset - binding.start_offset),
			binding.source,
			"%s %s" % [label, key]
		)
		_assert_binding_offsets(body, binding.nested_bindings, label)


func test_matcher_every_template_positive_fixture_matches() -> void:
	for template in Catalog.get_templates():
		var label: String = template.id
		if template.kind == Catalog.KIND_VALUE:
			var value_result: Matcher.StatementMatchResult = Matcher.match_value(
				template.positive_fixture, template.fixture_context
			)
			assert_eq(str(value_result.status), "matched", label)
			assert_eq(value_result.template_id, template.id, label)
			assert_eq(
				value_result.block_name,
				Catalog.resolve_block_name(template, value_result.bindings),
				label
			)
			assert_true(value_result.round_trip_verified, label)
			continue
		var body_result: Matcher.BodyMatchResult = Matcher.match_body(
			template.positive_fixture, template.fixture_context
		)
		assert_eq(str(body_result.status), "ok", label)
		assert_eq(body_result.items.size(), 1, label)
		var item: Matcher.StatementMatchResult = body_result.items[0]
		assert_eq(str(item.status), "matched", label)
		assert_eq(item.template_id, template.id, label)
		assert_eq(
			item.block_name,
			Catalog.resolve_block_name(template, item.bindings),
			label
		)
		assert_true(item.round_trip_verified, label)
		if template.kind == Catalog.KIND_MULTILINE:
			assert_true(item.is_multiline, label)
			assert_eq(item.statement_count, 8, label)
		else:
			assert_false(item.is_multiline, label)


func test_matcher_every_template_negative_fixture_is_unsupported() -> void:
	for template in Catalog.get_templates():
		var label: String = template.id
		if template.kind == Catalog.KIND_VALUE:
			var value_result: Matcher.StatementMatchResult = Matcher.match_value(
				template.negative_fixture, template.fixture_context
			)
			assert_eq(str(value_result.status), "unsupported", label)
			assert_eq(value_result.template_id, "", label)
			assert_true(value_result.bindings.is_empty(), label)
			continue
		var body_result: Matcher.BodyMatchResult = Matcher.match_body(
			template.negative_fixture, template.fixture_context
		)
		assert_eq(str(body_result.status), "ok", label)
		assert_eq(body_result.items.size(), 1, label)
		var item: Matcher.StatementMatchResult = body_result.items[0]
		assert_eq(str(item.status), "unsupported", label)
		assert_eq(item.template_id, "", label)
		assert_eq(item.block_name, "", label)
		assert_true(item.bindings.is_empty(), label)
		assert_true(item.children.is_empty(), label)


func test_matcher_rejects_standalone_value_expressions_as_statements() -> void:
	var body_result: Matcher.BodyMatchResult = Matcher.match_body(
		"is_on_floor()\n", {"node_class": "CharacterBody2D"}
	)
	assert_eq(str(body_result.status), "ok")
	assert_eq(body_result.items.size(), 1)
	assert_eq(str(body_result.items[0].status), "unsupported")
	assert_eq(body_result.items[0].template_id, "")

	var value_result: Matcher.StatementMatchResult = Matcher.match_value("print(\"hello\")")
	assert_eq(str(value_result.status), "unsupported")
	assert_eq(value_result.template_id, "")


func test_matcher_altered_operators_literals_extra_tokens_and_unknown_calls_are_unsupported() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var cases := [
		"1 = 2\n",
		"1 === 2\n",
		"true && false\n",
		"print(\"hello\" + \"world\")\n",
		"for __i in 3.5:\n",
		"print(\"hello\") extra\n",
		"move_and_slide() extra\n",
		"get_tree().change_scene_to_file(\"res://next.tscn\")\n",
		"unknown_method()\n",
		"print(\"x\").foo()\n",
	]
	for source in cases:
		var body_result: Matcher.BodyMatchResult = Matcher.match_body(source, context)
		assert_eq(str(body_result.status), "ok", source)
		assert_eq(body_result.items.size(), 1, source)
		var item: Matcher.StatementMatchResult = body_result.items[0]
		assert_eq(str(item.status), "unsupported", source)
		assert_eq(item.source, source, source)
		assert_true(item.children.is_empty(), source)


func test_matcher_unsupported_expression_inside_supported_statement_is_unsupported() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var cases := [
		"print(unknown_variable)\n",
		"if unknown_flag:\n",
		"if velocity.x > 0:\n",
		"add_to_group(unknown_group)\n",
		"print(get_tree())\n",
		"while is_on_floor() and unknown_flag:\n",
	]
	for source in cases:
		var body_result: Matcher.BodyMatchResult = Matcher.match_body(source, context)
		assert_eq(str(body_result.status), "ok", source)
		assert_eq(body_result.items.size(), 1, source)
		var item: Matcher.StatementMatchResult = body_result.items[0]
		assert_eq(str(item.status), "unsupported", source)
		assert_true(item.children.is_empty(), source)
		assert_eq(item.source, source, source)


func test_matcher_compound_matches_header_and_preserves_mixed_children() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var matched_body := "if true:\n\tprint(\"inside\")\n"
	var matched_result: Matcher.BodyMatchResult = Matcher.match_body(matched_body, context)
	assert_eq(str(matched_result.status), "ok")
	assert_eq(matched_result.items.size(), 1)
	var matched_item: Matcher.StatementMatchResult = matched_result.items[0]
	assert_eq(str(matched_item.status), "matched")
	assert_eq(matched_item.kind, "compound")
	assert_true(matched_item.is_compound)
	assert_eq(matched_item.template_id, "if")
	assert_eq(matched_item.block_name, "if")
	assert_eq(matched_item.statement_count, 2)
	assert_true(matched_item.round_trip_verified)
	assert_eq(matched_item.children.size(), 1)
	assert_eq(str(matched_item.children[0].status), "matched")
	assert_eq(matched_item.children[0].template_id, "print")
	assert_eq(matched_item.source, matched_body)
	_assert_item_source_matches_offsets(matched_body, matched_item)
	_assert_binding_offsets(matched_body, matched_item.bindings, "if header")
	_assert_binding_offsets(matched_body, matched_item.children[0].bindings, "if child")

	var loop_body := "while true:\n\tprint(\"tick\")\n"
	var loop_result: Matcher.BodyMatchResult = Matcher.match_body(loop_body, context)
	assert_eq(str(loop_result.items[0].status), "matched")
	assert_eq(loop_result.items[0].template_id, "while")
	assert_eq(loop_result.items[0].statement_count, 2)

	var for_body := "for __i in 3:\n\tprint(\"tick\")\n"
	var for_result: Matcher.BodyMatchResult = Matcher.match_body(for_body, context)
	assert_eq(str(for_result.items[0].status), "matched")
	assert_eq(for_result.items[0].template_id, "for")
	assert_eq(for_result.items[0].statement_count, 2)

	var nested_body := "if true:\n\twhile true:\n\t\tprint(\"deep\")\n"
	var nested_result: Matcher.BodyMatchResult = Matcher.match_body(nested_body, context)
	assert_eq(str(nested_result.items[0].status), "matched")
	assert_eq(nested_result.items[0].statement_count, 3)
	assert_eq(nested_result.items[0].children.size(), 1)
	assert_eq(str(nested_result.items[0].children[0].status), "matched")
	assert_eq(nested_result.items[0].children[0].template_id, "while")

	var mixed_bodies := [
		"if true:\n\tvelocity.x = 200.0\n",
		"if true:\n\tprint(\"inside\")\n\tvelocity.x = 200.0\n",
		"if true:\n\t# comment\n\tprint(\"inside\")\n",
		"if true:\n\n\tprint(\"inside\")\n",
	]
	for source in mixed_bodies:
		var body_result: Matcher.BodyMatchResult = Matcher.match_body(source, context)
		assert_eq(str(body_result.status), "ok", source)
		assert_eq(body_result.items.size(), 1, source)
		var item: Matcher.StatementMatchResult = body_result.items[0]
		assert_eq(str(item.status), "matched", source)
		assert_eq(item.template_id, "if", source)
		assert_eq(item.kind, "compound", source)
		assert_true(item.is_compound, source)
		assert_false(item.children.is_empty(), source)
		assert_eq(item.source, source, source)
		assert_true(item.round_trip_verified, source)
		_assert_item_source_matches_offsets(source, item)

	var unsupported_headers := [
		"if unknown_flag:\n\tprint(\"inside\")\n",
		"if true and true and true:\n\tprint(\"inside\")\n",
	]
	for source in unsupported_headers:
		var body_result: Matcher.BodyMatchResult = Matcher.match_body(source, context)
		assert_eq(str(body_result.status), "ok", source)
		assert_eq(body_result.items.size(), 1, source)
		var item: Matcher.StatementMatchResult = body_result.items[0]
		assert_eq(str(item.status), "unsupported", source)
		assert_eq(item.kind, "compound", source)
		assert_true(item.is_compound, source)
		assert_true(item.children.is_empty(), source)
		assert_eq(item.source, source, source)
		assert_false(item.round_trip_verified, source)


func test_matcher_compound_with_ambiguous_child_matches_with_raw_child() -> void:
	var body := "if true:\n\tstop()\n"
	var result: Matcher.BodyMatchResult = Matcher.match_body(body)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 1)
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "matched")
	assert_eq(item.kind, "compound")
	assert_eq(item.template_id, "if")
	assert_eq(item.children.size(), 1)
	assert_true(item.children[0].is_raw())
	assert_eq(str(item.children[0].status), "ambiguous")
	assert_eq(item.children[0].source, "\tstop()\n")
	assert_eq(item.source, body)


func test_matcher_compound_preserves_inline_header_and_child_comments() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var body := "if true: # header\n\t# child\n\tprint(\"x\") # inline\n"
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
	assert_eq(str(result.status), "ok")
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "matched")
	assert_eq(item.template_id, "if")
	assert_eq(item.inline_comments, ["# header\n"])
	assert_eq(item.children.size(), 2)
	assert_true(item.children[0].is_raw())
	assert_eq(item.children[0].kind, "comment")
	assert_eq(item.children[0].source, "\t# child\n")
	assert_eq(str(item.children[1].status), "matched")
	assert_eq(item.children[1].inline_comments, ["# inline\n"])
	assert_eq(item.source, body)
	_assert_item_source_matches_offsets(body, item)
	for child in item.children:
		_assert_item_source_matches_offsets(body, child)


func test_matcher_move_with_keys_exact_match() -> void:
	var template: Catalog.Template = _move_template()
	var context := template.fixture_context
	var fixture: String = template.positive_fixture
	var body_result: Matcher.BodyMatchResult = Matcher.match_body(fixture, context)
	assert_eq(str(body_result.status), "ok")
	assert_eq(body_result.items.size(), 1)
	var item: Matcher.StatementMatchResult = body_result.items[0]
	assert_eq(str(item.status), "matched")
	assert_eq(item.kind, "multiline")
	assert_true(item.is_multiline)
	assert_eq(item.template_id, "characterbody2d_move")
	assert_eq(item.block_name, "characterbody2d_move")
	assert_eq(item.statement_count, 8)
	assert_true(item.round_trip_verified)
	assert_eq(item.source, fixture)
	assert_eq(item.bindings.size(), 5)
	var expected := {
		"right": "\"D\"",
		"left": "\"A\"",
		"down": "\"S\"",
		"up": "\"W\"",
		"speed": "Vector2(100, 100)",
	}
	for key in expected:
		assert_true(item.bindings.has(key), key)
		var binding: Catalog.Binding = item.bindings[key]
		assert_eq(binding.source, expected[key], key)
	_assert_binding_offsets(fixture, item.bindings, "move exact")
	var speed_binding: Catalog.Binding = item.bindings["speed"]
	assert_eq(speed_binding.value_template_id, "vector2")
	assert_true(speed_binding.nested_bindings.has("x"))
	assert_true(speed_binding.nested_bindings.has("y"))
	assert_eq(speed_binding.nested_bindings["x"].source, "100")
	assert_eq(speed_binding.nested_bindings["y"].source, "100")

	var indented := "\t" + fixture.replace("\n", "\n\t") + "\n"
	var indented_result: Matcher.BodyMatchResult = Matcher.match_body(indented, context)
	assert_eq(str(indented_result.status), "ok")
	assert_eq(indented_result.items.size(), 1)
	var indented_item: Matcher.StatementMatchResult = indented_result.items[0]
	assert_eq(str(indented_item.status), "matched")
	assert_eq(indented_item.source, indented)
	assert_eq(indented_item.indent_text, "\t")
	assert_eq(indented_item.start_offset, 0)
	assert_eq(indented_item.end_offset, indented.length())
	_assert_binding_offsets(indented, indented_item.bindings, "move indented")


func test_matcher_move_with_keys_crlf_exact_match() -> void:
	var template: Catalog.Template = _move_template()
	var body: String = template.positive_fixture.replace("\n", "\r\n") + "\r\n"
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, template.fixture_context)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 1)
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "matched")
	assert_eq(item.source, body)
	_assert_binding_offsets(body, item.bindings, "move crlf")


func test_matcher_move_with_keys_valid_changed_speed_matches() -> void:
	var template: Catalog.Template = _move_template()
	var lines: Array = _move_lines()
	lines[6] = "velocity = dir*Vector2(200, 50)"
	var body := _move_body(lines)
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, template.fixture_context)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 1)
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "matched")
	assert_eq(item.template_id, "characterbody2d_move")
	assert_eq(item.bindings["speed"].source, "Vector2(200, 50)")
	assert_eq(item.bindings["speed"].nested_bindings["x"].source, "200")
	assert_eq(item.bindings["speed"].nested_bindings["y"].source, "50")
	_assert_binding_offsets(body, item.bindings, "move changed speed")


func test_matcher_move_with_keys_near_matches_keep_window_unsupported() -> void:
	var template: Catalog.Template = _move_template()
	var context := template.fixture_context
	var base_lines: Array = _move_lines()

	var missing_lines: Array = base_lines.duplicate()
	missing_lines.remove_at(2)
	var missing_body := _move_body(missing_lines)
	var missing_item: Matcher.StatementMatchResult = _assert_body_item_unsupported(
		missing_body, context
	)
	assert_eq(missing_item.kind, "multiline")
	assert_true(missing_item.is_multiline)
	assert_eq(missing_item.statement_count, 7)

	var extra_lines: Array = base_lines.duplicate()
	extra_lines.insert(5, "print(\"extra\")")
	var extra_body := _move_body(extra_lines)
	var extra_result: Matcher.BodyMatchResult = Matcher.match_body(extra_body, context)
	assert_eq(str(extra_result.status), "ok")
	assert_eq(extra_result.items.size(), 2)
	var extra_item: Matcher.StatementMatchResult = extra_result.items[0]
	assert_eq(str(extra_item.status), "unsupported")
	assert_eq(extra_item.kind, "multiline")
	assert_eq(extra_item.statement_count, 8)
	assert_true(extra_item.children.is_empty())
	assert_eq(extra_item.source, _move_body(extra_lines.slice(0, 8)))
	assert_eq(str(extra_result.items[1].status), "matched")
	assert_eq(extra_result.items[1].template_id, "move_and_slide")
	assert_eq(extra_result.items[1].block_name, "characterbody2d_move_and_slide")

	var changed_lines: Array = base_lines.duplicate()
	changed_lines[1] = str(changed_lines[1]).replace("dir.x", "direction.x")
	var changed_body := _move_body(changed_lines)
	var changed_item: Matcher.StatementMatchResult = _assert_body_item_unsupported(
		changed_body, context
	)
	assert_eq(changed_item.kind, "multiline")
	assert_eq(changed_item.statement_count, 8)

	var altered_speed_lines: Array = base_lines.duplicate()
	altered_speed_lines[6] = "velocity = dir*Vector2(100)"
	var altered_speed_body := _move_body(altered_speed_lines)
	var altered_speed_item: Matcher.StatementMatchResult = _assert_body_item_unsupported(
		altered_speed_body, context
	)
	assert_eq(altered_speed_item.kind, "multiline")
	assert_eq(altered_speed_item.statement_count, 8)


func test_matcher_move_with_keys_accepts_blank_and_comment_lines_and_inline_comments() -> void:
	var template: Catalog.Template = _move_template()
	var context := template.fixture_context
	var base_lines: Array = _move_lines()

	var blank_lines: Array = base_lines.duplicate()
	blank_lines.insert(5, "")
	var blank_body := _move_body(blank_lines)
	var blank_result: Matcher.BodyMatchResult = Matcher.match_body(blank_body, context)
	assert_eq(str(blank_result.status), "ok")
	assert_eq(blank_result.items.size(), 1)
	var blank_item: Matcher.StatementMatchResult = blank_result.items[0]
	assert_eq(str(blank_item.status), "matched")
	assert_eq(blank_item.template_id, "characterbody2d_move")
	assert_eq(blank_item.kind, "multiline")
	assert_eq(blank_item.statement_count, 8)
	assert_eq(blank_item.source, blank_body)
	assert_true(blank_item.inline_comments.is_empty())
	_assert_binding_offsets(blank_body, blank_item.bindings, "move blank")
	_assert_item_source_matches_offsets(blank_body, blank_item)

	var comment_lines: Array = base_lines.duplicate()
	comment_lines.insert(5, "# comment")
	var comment_body := _move_body(comment_lines)
	var comment_result: Matcher.BodyMatchResult = Matcher.match_body(comment_body, context)
	assert_eq(str(comment_result.status), "ok")
	assert_eq(comment_result.items.size(), 1)
	var comment_item: Matcher.StatementMatchResult = comment_result.items[0]
	assert_eq(str(comment_item.status), "matched")
	assert_eq(comment_item.template_id, "characterbody2d_move")
	assert_eq(comment_item.source, comment_body)
	assert_eq(comment_item.inline_comments, ["# comment\n"])
	assert_eq(comment_item.bindings["speed"].source, "Vector2(100, 100)")
	_assert_binding_offsets(comment_body, comment_item.bindings, "move comment line")

	var inline_lines: Array = base_lines.duplicate()
	inline_lines[2] = str(inline_lines[2]) + " # right key"
	var inline_body := _move_body(inline_lines)
	var inline_result: Matcher.BodyMatchResult = Matcher.match_body(inline_body, context)
	assert_eq(str(inline_result.status), "ok")
	assert_eq(inline_result.items.size(), 1)
	var inline_item: Matcher.StatementMatchResult = inline_result.items[0]
	assert_eq(str(inline_item.status), "matched")
	assert_eq(inline_item.template_id, "characterbody2d_move")
	assert_eq(inline_item.source, inline_body)
	assert_eq(inline_item.inline_comments, ["# right key\n"])
	assert_eq(inline_item.bindings["right"].source, "\"D\"")
	_assert_binding_offsets(inline_body, inline_item.bindings, "move inline comment")


func test_matcher_move_with_keys_surrounding_statements_stay_independent() -> void:
	var template: Catalog.Template = _move_template()
	var context := template.fixture_context
	var fixture: String = template.positive_fixture
	var exact_body := "print(\"before\")\n" + fixture + "\nprint(\"after\")\n"
	var exact_result: Matcher.BodyMatchResult = Matcher.match_body(exact_body, context)
	assert_eq(str(exact_result.status), "ok")
	assert_eq(exact_result.items.size(), 3)
	assert_eq(str(exact_result.items[0].status), "matched")
	assert_eq(exact_result.items[0].template_id, "print")
	assert_eq(str(exact_result.items[1].status), "matched")
	assert_eq(exact_result.items[1].template_id, "characterbody2d_move")
	assert_eq(str(exact_result.items[2].status), "matched")
	assert_eq(exact_result.items[2].template_id, "print")
	for item in exact_result.items:
		_assert_item_source_matches_offsets(exact_body, item)
		_assert_binding_offsets(exact_body, item.bindings, "move surrounding")

	var lines: Array = _move_lines()
	lines.insert(5, "print(\"extra\")")
	var near_body := "print(\"before\")\n" + _move_body(lines) + "print(\"after\")\n"
	var near_result: Matcher.BodyMatchResult = Matcher.match_body(near_body, context)
	assert_eq(str(near_result.status), "ok")
	assert_eq(near_result.items.size(), 4)
	assert_eq(str(near_result.items[0].status), "matched")
	assert_eq(near_result.items[0].template_id, "print")
	assert_eq(str(near_result.items[1].status), "unsupported")
	assert_eq(near_result.items[1].kind, "multiline")
	assert_eq(near_result.items[1].statement_count, 8)
	assert_eq(str(near_result.items[2].status), "matched")
	assert_eq(near_result.items[2].template_id, "move_and_slide")
	assert_eq(near_result.items[2].block_name, "characterbody2d_move_and_slide")
	assert_eq(str(near_result.items[3].status), "matched")
	assert_eq(near_result.items[3].template_id, "print")
	for item in near_result.items:
		_assert_item_source_matches_offsets(near_body, item)


func test_matcher_standalone_move_and_slide_matches() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var body := "move_and_slide()\n"
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 1)
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "matched")
	assert_eq(item.template_id, "move_and_slide")
	assert_eq(item.block_name, "characterbody2d_move_and_slide")
	assert_false(item.is_multiline)
	assert_eq(item.statement_count, 1)
	assert_true(item.round_trip_verified)
	assert_eq(item.source, body)

	var mixed := "print(\"before\")\nmove_and_slide()\nprint(\"after\")\n"
	var mixed_result: Matcher.BodyMatchResult = Matcher.match_body(mixed, context)
	assert_eq(mixed_result.items.size(), 3)
	assert_eq(str(mixed_result.items[1].status), "matched")
	assert_eq(mixed_result.items[1].template_id, "move_and_slide")
	assert_eq(mixed_result.items[1].block_name, "characterbody2d_move_and_slide")


func test_matcher_stop_is_context_sensitive() -> void:
	var audio: Matcher.BodyMatchResult = Matcher.match_body(
		"stop()\n", {"node_class": "AudioStreamPlayer"}
	)
	assert_eq(str(audio.items[0].status), "matched")
	assert_eq(audio.items[0].template_id, "audio_stop")
	assert_eq(audio.items[0].block_name, "audiostreamplayer_stop")

	var animation: Matcher.BodyMatchResult = Matcher.match_body(
		"stop()\n", {"node_class": "AnimationPlayer"}
	)
	assert_eq(str(animation.items[0].status), "matched")
	assert_eq(animation.items[0].template_id, "animation_stop")
	assert_eq(animation.items[0].block_name, "animationplayer_stop")

	var character_body: Matcher.BodyMatchResult = Matcher.match_body(
		"stop()\n", {"node_class": "CharacterBody2D"}
	)
	assert_eq(str(character_body.items[0].status), "unsupported")
	assert_eq(character_body.items[0].candidate_ids.size(), 0)

	for context in [{}, {"node_class": ""}]:
		var unknown: Matcher.BodyMatchResult = Matcher.match_body("stop()\n", context)
		var item: Matcher.StatementMatchResult = unknown.items[0]
		assert_eq(str(item.status), "ambiguous")
		assert_eq(item.template_id, "")
		assert_eq(item.block_name, "")
		assert_eq(item.candidate_ids.size(), 2)
		assert_true("audio_stop" in item.candidate_ids)
		assert_true("animation_stop" in item.candidate_ids)
		assert_eq(item.candidates.size(), 2)
		assert_true(item.bindings.is_empty())


func test_matcher_velocity_subproperty_assignment_is_unsupported() -> void:
	var source := "velocity.x = 200.0\n"
	var result: Matcher.BodyMatchResult = Matcher.match_body(
		source, {"node_class": "CharacterBody2D"}
	)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 1)
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "unsupported")
	assert_eq(item.source, source)
	assert_eq(item.template_id, "")
	assert_eq(item.block_name, "")
	assert_true(item.bindings.is_empty())
	assert_true(item.children.is_empty())
	assert_false(item.round_trip_verified)


func test_matcher_parser_and_tokenizer_errors_return_error_result() -> void:
	var tokenizer_source := "print(\"unterminated)\n"
	var tokenizer_result: Matcher.BodyMatchResult = Matcher.match_body(tokenizer_source)
	assert_eq(str(tokenizer_result.status), "error")
	assert_eq(tokenizer_result.source, tokenizer_source)
	assert_true(tokenizer_result.items.is_empty())
	assert_true(tokenizer_result.ast_nodes.is_empty())
	assert_false(tokenizer_result.errors.is_empty())

	var partial_source := "print(\"ok\")\nprint(\"unterminated)\n"
	var partial_result: Matcher.BodyMatchResult = Matcher.match_body(partial_source)
	assert_eq(str(partial_result.status), "error")
	assert_eq(partial_result.source, partial_source)
	assert_true(partial_result.items.is_empty())
	assert_true(partial_result.ast_nodes.is_empty())
	assert_false(partial_result.errors.is_empty())

	var parser_source := "print(\"ok\")\n\tprint(\"bad\")\n"
	var parser_result: Matcher.BodyMatchResult = Matcher.match_body(parser_source)
	assert_eq(str(parser_result.status), "error")
	assert_eq(parser_result.source, parser_source)
	assert_true(parser_result.items.is_empty())
	assert_true(parser_result.ast_nodes.is_empty())
	assert_false(parser_result.errors.is_empty())

	var nested_parser_source := "if true:\n\tprint(\"ok\")\n\t\tprint(\"bad\")\n"
	var nested_parser_result: Matcher.BodyMatchResult = Matcher.match_body(nested_parser_source)
	assert_eq(str(nested_parser_result.status), "error")
	assert_eq(nested_parser_result.source, nested_parser_source)
	assert_true(nested_parser_result.items.is_empty())
	assert_true(nested_parser_result.ast_nodes.is_empty())
	assert_false(nested_parser_result.errors.is_empty())


func test_matcher_indented_body_maps_offsets_to_original_source() -> void:
	var body := "\tprint(\"hello\")\n\tmove_and_slide()\n"
	var context := {"node_class": "CharacterBody2D"}
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 2)
	var first: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(first.status), "matched")
	assert_eq(first.source, "\tprint(\"hello\")\n")
	assert_eq(first.start_offset, 0)
	assert_eq(first.end_offset, "\tprint(\"hello\")\n".length())
	assert_eq(first.indent_text, "\t")
	assert_eq(first.bindings["text"].source, "\"hello\"")
	_assert_binding_offsets(body, first.bindings, "indented print")
	var second: Matcher.StatementMatchResult = result.items[1]
	assert_eq(str(second.status), "matched")
	assert_eq(second.source, "\tmove_and_slide()\n")
	assert_eq(second.start_offset, "\tprint(\"hello\")\n".length())
	assert_eq(second.end_offset, body.length())
	assert_eq(second.indent_text, "\t")

	var compound_body := "\tif true:\n\t\tprint(\"inside\")\n"
	var compound_result: Matcher.BodyMatchResult = Matcher.match_body(compound_body, context)
	assert_eq(str(compound_result.status), "ok")
	assert_eq(compound_result.items.size(), 1)
	var compound: Matcher.StatementMatchResult = compound_result.items[0]
	assert_eq(str(compound.status), "matched")
	assert_eq(compound.source, compound_body)
	assert_eq(compound.start_offset, 0)
	assert_eq(compound.end_offset, compound_body.length())
	assert_eq(compound.indent_text, "\t")
	assert_eq(compound.children.size(), 1)
	var child: Matcher.StatementMatchResult = compound.children[0]
	assert_eq(str(child.status), "matched")
	assert_eq(child.source, "\t\tprint(\"inside\")\n")
	assert_eq(child.indent_text, "\t\t")
	_assert_binding_offsets(compound_body, compound.bindings, "indented compound header")
	_assert_binding_offsets(compound_body, child.bindings, "indented compound child")


func test_matcher_round_trip_mismatch_rejects_candidate() -> void:
	var prefixed_value: Matcher.StatementMatchResult = Matcher.match_value(
		"Input.is_action_pressed(&\"move_left\")"
	)
	assert_eq(str(prefixed_value.status), "unsupported")
	assert_eq(prefixed_value.template_id, "")
	assert_true(prefixed_value.bindings.is_empty())
	assert_false(prefixed_value.round_trip_verified)

	var raw_string_body: Matcher.BodyMatchResult = Matcher.match_body("print(r\"hello\")\n")
	assert_eq(str(raw_string_body.status), "ok")
	assert_eq(raw_string_body.items.size(), 1)
	assert_eq(str(raw_string_body.items[0].status), "unsupported")
	assert_eq(raw_string_body.items[0].template_id, "")
	assert_false(raw_string_body.items[0].round_trip_verified)
	assert_true(raw_string_body.items[0].is_raw())
	assert_eq(raw_string_body.items[0].raw_code, "print(r\"hello\")\n")
	assert_not_null(raw_string_body.items[0].raw_definition)
	assert_false(prefixed_value.is_raw())


func test_matcher_quote_normalization_passes_round_trip() -> void:
	for source in ["print(\"hello\")\n", "print('hello')\n"]:
		var result: Matcher.BodyMatchResult = Matcher.match_body(source)
		assert_eq(str(result.status), "ok", source)
		assert_eq(str(result.items[0].status), "matched", source)
		assert_eq(result.items[0].template_id, "print", source)
		assert_true(result.items[0].round_trip_verified, source)
	for source in [
		"Input.is_action_pressed(\"move_left\")",
		"Input.is_action_pressed('move_left')",
	]:
		var result: Matcher.StatementMatchResult = Matcher.match_value(source)
		assert_eq(str(result.status), "matched", source)
		assert_eq(result.template_id, "input_action_pressed", source)
		assert_true(result.round_trip_verified, source)


func test_matcher_value_expression_matching_and_round_trip() -> void:
	var floor_result: Matcher.StatementMatchResult = Matcher.match_value(
		"is_on_floor()", {"node_class": "CharacterBody2D"}
	)
	assert_eq(str(floor_result.status), "matched")
	assert_eq(floor_result.template_id, "is_on_floor")
	assert_eq(floor_result.block_name, "characterbody2d_is_on_floor")
	assert_true(floor_result.round_trip_verified)

	var action_source := "Input.is_action_pressed('move_left')"
	var action_result: Matcher.StatementMatchResult = Matcher.match_value(action_source)
	assert_eq(str(action_result.status), "matched")
	assert_eq(action_result.template_id, "input_action_pressed")
	assert_eq(action_result.block_name, "is_input_actioned")
	assert_eq(action_result.fixed_arguments.get("action", ""), "pressed")
	assert_eq(action_result.bindings["action_name"].source, "'move_left'")
	assert_eq(
		action_result.bindings["action_name"].start_offset,
		"Input.is_action_pressed(".length()
	)
	assert_eq(
		action_result.bindings["action_name"].end_offset,
		action_source.length() - 1
	)

	var vector_result: Matcher.StatementMatchResult = Matcher.match_value("Vector2(1, 2)")
	assert_eq(str(vector_result.status), "matched")
	assert_eq(vector_result.template_id, "vector2")
	assert_eq(vector_result.block_name, "vector2")
	assert_eq(vector_result.bindings["x"].source, "1")
	assert_eq(vector_result.bindings["y"].source, "2")

	var compare_result: Matcher.StatementMatchResult = Matcher.match_value("1 == 2")
	assert_eq(str(compare_result.status), "matched")
	assert_eq(compare_result.template_id, "compare_==")
	assert_eq(compare_result.block_name, "compare")
	assert_eq(compare_result.fixed_arguments.get("op", ""), "==")

	var and_result: Matcher.StatementMatchResult = Matcher.match_value("true and false")
	assert_eq(str(and_result.status), "matched")
	assert_eq(and_result.template_id, "and")
	assert_eq(and_result.block_name, "and")

	var not_result: Matcher.StatementMatchResult = Matcher.match_value("not true")
	assert_eq(str(not_result.status), "matched")
	assert_eq(not_result.template_id, "not")
	assert_eq(not_result.block_name, "not")

	var ambiguous_result: Matcher.StatementMatchResult = Matcher.match_value(
		"true and true and true"
	)
	assert_eq(str(ambiguous_result.status), "ambiguous")
	assert_eq(ambiguous_result.candidate_ids, ["and", "and"])
	assert_eq(ambiguous_result.candidates.size(), 2)

	var unsupported_result: Matcher.StatementMatchResult = Matcher.match_value(
		"unknown_variable == 1"
	)
	assert_eq(str(unsupported_result.status), "unsupported")
	assert_eq(unsupported_result.template_id, "")


func test_matcher_supported_compare_operators_match() -> void:
	for operator_text in ["==", "!=", ">", "<", ">=", "<="]:
		var source := "1 %s 2" % operator_text
		var result: Matcher.StatementMatchResult = Matcher.match_value(source)
		assert_eq(str(result.status), "matched", source)
		assert_eq(result.template_id, "compare_%s" % operator_text, source)
		assert_eq(result.block_name, "compare", source)
		assert_eq(result.fixed_arguments.get("op", ""), operator_text, source)


func test_matcher_body_keeps_comments_and_blank_lines_as_unsupported_items() -> void:
	var body := "print(\"a\")\n# comment\n\nprint(\"b\")\n"
	var result: Matcher.BodyMatchResult = Matcher.match_body(body)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 3)
	assert_eq(str(result.items[0].status), "matched")
	assert_eq(result.items[0].template_id, "print")
	assert_eq(str(result.items[1].status), "unsupported")
	assert_eq(result.items[1].kind, "trivia")
	assert_eq(result.items[1].source, "# comment\n\n")
	assert_eq(result.items[1].raw_code, "# comment\n\n")
	assert_true(result.items[1].is_raw())
	assert_eq(result.items[1].statement_count, 0)
	assert_eq(str(result.items[2].status), "matched")
	assert_eq(result.items[2].template_id, "print")
	for item in result.items:
		_assert_item_source_matches_offsets(body, item)


func test_matcher_does_not_convert_function_headers() -> void:
	var body := "func _ready():\n\tprint(\"x\")\n"
	var result: Matcher.BodyMatchResult = Matcher.match_body(body)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 1)
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "unsupported")
	assert_eq(item.kind, "compound")
	assert_true(item.children.is_empty())
	assert_eq(item.source, body)


func test_matcher_dedent_offsets_lf_crlf_and_indentation_levels() -> void:
	var context := {"node_class": "CharacterBody2D"}
	for ending in ["\n", "\r\n"]:
		for indent in ["", "\t", "    ", "\t  "]:
			var lines := [
				indent + "print(\"hello\")",
				indent + "if true:",
				indent + "\tprint(\"inside\")",
				indent + "move_and_slide()",
			]
			var body: String = ending.join(lines) + ending
			var label := "%s indent=%d" % ["LF" if ending == "\n" else "CRLF", indent.length()]
			var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
			assert_eq(str(result.status), "ok", label)
			assert_eq(result.items.size(), 3, label)
			var first: Matcher.StatementMatchResult = result.items[0]
			assert_eq(str(first.status), "matched", label)
			assert_eq(first.template_id, "print", label)
			assert_eq(first.indent_text, indent, label)
			_assert_item_source_matches_offsets(body, first)
			_assert_binding_offsets(body, first.bindings, label + " first")
			var compound: Matcher.StatementMatchResult = result.items[1]
			assert_eq(str(compound.status), "matched", label)
			assert_eq(compound.template_id, "if", label)
			assert_eq(compound.indent_text, indent, label)
			assert_eq(compound.children.size(), 1, label)
			_assert_item_source_matches_offsets(body, compound)
			_assert_binding_offsets(body, compound.bindings, label + " compound")
			var child: Matcher.StatementMatchResult = compound.children[0]
			assert_eq(str(child.status), "matched", label)
			assert_eq(child.template_id, "print", label)
			assert_eq(child.indent_text, indent + "\t", label)
			_assert_item_source_matches_offsets(body, child)
			_assert_binding_offsets(body, child.bindings, label + " child")
			var last: Matcher.StatementMatchResult = result.items[2]
			assert_eq(str(last.status), "matched", label)
			assert_eq(last.template_id, "move_and_slide", label)
			assert_eq(last.indent_text, indent, label)
			_assert_item_source_matches_offsets(body, last)
			_assert_binding_offsets(body, last.bindings, label + " last")
			assert_eq(first.start_offset, 0, label)
			assert_eq(last.end_offset, body.length(), label)
			assert_eq(first.end_offset, compound.start_offset, label)
			assert_eq(compound.end_offset, last.start_offset, label)


func test_matcher_nested_compounds_match_or_fail_atomically() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var nested_body := (
		"if true:\n\twhile true:\n\t\tfor __i in 3:\n\t\t\tprint(\"deep\")\n"
	)
	var nested_result: Matcher.BodyMatchResult = Matcher.match_body(nested_body, context)
	assert_eq(str(nested_result.status), "ok")
	assert_eq(nested_result.items.size(), 1)
	var top: Matcher.StatementMatchResult = nested_result.items[0]
	assert_eq(str(top.status), "matched")
	assert_eq(top.template_id, "if")
	assert_eq(top.statement_count, 4)
	assert_eq(top.children.size(), 1)
	var while_item: Matcher.StatementMatchResult = top.children[0]
	assert_eq(str(while_item.status), "matched")
	assert_eq(while_item.template_id, "while")
	assert_eq(while_item.statement_count, 3)
	assert_eq(while_item.children.size(), 1)
	var for_item: Matcher.StatementMatchResult = while_item.children[0]
	assert_eq(str(for_item.status), "matched")
	assert_eq(for_item.template_id, "for")
	assert_eq(for_item.statement_count, 2)
	assert_eq(for_item.children.size(), 1)
	var print_item: Matcher.StatementMatchResult = for_item.children[0]
	assert_eq(str(print_item.status), "matched")
	assert_eq(print_item.template_id, "print")
	assert_eq(print_item.statement_count, 1)
	_assert_item_source_matches_offsets(nested_body, top)
	_assert_item_source_matches_offsets(nested_body, while_item)
	_assert_item_source_matches_offsets(nested_body, for_item)
	_assert_item_source_matches_offsets(nested_body, print_item)
	_assert_binding_offsets(nested_body, top.bindings, "nested if")
	_assert_binding_offsets(nested_body, while_item.bindings, "nested while")
	_assert_binding_offsets(nested_body, for_item.bindings, "nested for")
	_assert_binding_offsets(nested_body, print_item.bindings, "nested print")

	var mixed_cases := [
		"if true:\n\twhile true:\n\t\tvelocity.x = 200.0\n",
		(
			"if true:\n\twhile true:\n\t\tfor __i in 3:\n"
			+ "\t\t\tprint(\"ok\")\n\t\t\tvelocity.x = 200.0\n"
		),
		"if true:\n\twhile true:\n\t\tprint(\"ok\")\n\t\t# comment\n",
		"if true:\n\twhile true:\n\t\tstop()\n",
	]
	for source in mixed_cases:
		var result: Matcher.BodyMatchResult = Matcher.match_body(source, context)
		assert_eq(str(result.status), "ok", source)
		assert_eq(result.items.size(), 1, source)
		var item: Matcher.StatementMatchResult = result.items[0]
		assert_eq(str(item.status), "matched", source)
		assert_eq(item.kind, "compound", source)
		assert_eq(item.template_id, "if", source)
		assert_true(item.is_compound, source)
		assert_eq(item.children.size(), 1, source)
		assert_eq(str(item.children[0].status), "matched", source)
		assert_eq(item.children[0].template_id, "while", source)
		assert_false(item.children[0].children.is_empty(), source)
		assert_eq(item.source, source, source)
		assert_true(item.round_trip_verified, source)
		_assert_item_source_matches_offsets(source, item)
		_assert_item_source_matches_offsets(source, item.children[0])


func test_matcher_move_with_keys_keeps_surrounding_items_independent() -> void:
	var template: Catalog.Template = _move_template()
	var context := template.fixture_context
	var move_lines: Array = _move_lines()
	for ending in ["\n", "\r\n"]:
		for indent in ["\t", "    "]:
			var lines: Array = []
			lines.append(indent + "print(\"before\")")
			lines.append(indent + "# before")
			lines.append("")
			for move_line in move_lines:
				lines.append(indent + str(move_line))
			lines.append(indent + "# after")
			lines.append("")
			lines.append(indent + "print(\"after\")")
			lines.append(indent + "move_and_slide()")
			var body: String = ending.join(lines) + ending
			var label := "%s indent=%d" % ["LF" if ending == "\n" else "CRLF", indent.length()]
			var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
			assert_eq(str(result.status), "ok", label)
			assert_eq(result.items.size(), 6, label)
			var expected_templates := [
				"print", "", "characterbody2d_move", "", "print", "move_and_slide",
			]
			for index in range(expected_templates.size()):
				var item: Matcher.StatementMatchResult = result.items[index]
				_assert_item_source_matches_offsets(body, item)
				if expected_templates[index].is_empty():
					assert_eq(str(item.status), "unsupported", label)
				else:
					assert_eq(str(item.status), "matched", label)
					assert_eq(item.template_id, expected_templates[index], label)
			var move_item: Matcher.StatementMatchResult = result.items[2]
			assert_eq(move_item.kind, "multiline", label)
			assert_eq(move_item.statement_count, 8, label)
			assert_eq(move_item.indent_text, indent, label)
			_assert_binding_offsets(body, move_item.bindings, label + " move")
			assert_eq(result.items[0].source, indent + "print(\"before\")" + ending, label)
			assert_eq(result.items[1].source, indent + "# before" + ending + ending, label)
			assert_eq(result.items[1].kind, "trivia", label)
			assert_eq(result.items[3].source, indent + "# after" + ending + ending, label)
			assert_eq(result.items[3].kind, "trivia", label)
			assert_eq(result.items[4].source, indent + "print(\"after\")" + ending, label)
			assert_eq(result.items[5].source, indent + "move_and_slide()" + ending, label)
			var expected_move_source := ""
			for move_line in move_lines:
				expected_move_source += indent + str(move_line) + ending
			assert_eq(move_item.source, expected_move_source, label)
			for index in range(result.items.size() - 1):
				assert_eq(result.items[index].end_offset, result.items[index + 1].start_offset, label)


func test_matcher_move_with_inserted_trivia_stays_inside_window() -> void:
	var template: Catalog.Template = _move_template()
	var context := template.fixture_context
	var base_lines: Array = _move_lines()
	for inserted in ["# comment", ""]:
		var lines: Array = []
		lines.append("print(\"before\")")
		var move_lines: Array = base_lines.duplicate()
		move_lines.insert(5, inserted)
		lines.append_array(move_lines)
		lines.append("print(\"after\")")
		lines.append("move_and_slide()")
		var body := _move_body(lines)
		var label := "comment" if inserted != "" else "blank"
		var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
		assert_eq(str(result.status), "ok", label)
		assert_eq(result.items.size(), 4, label)
		var before: Matcher.StatementMatchResult = result.items[0]
		assert_eq(str(before.status), "matched", label)
		assert_eq(before.template_id, "print", label)
		var window: Matcher.StatementMatchResult = result.items[1]
		assert_eq(str(window.status), "matched", label)
		assert_eq(window.template_id, "characterbody2d_move", label)
		assert_eq(window.kind, "multiline", label)
		assert_eq(window.statement_count, 8, label)
		assert_true(window.children.is_empty(), label)
		if inserted.is_empty():
			assert_true(window.inline_comments.is_empty(), label)
		else:
			assert_eq(window.inline_comments, ["# comment\n"], label)
		var after: Matcher.StatementMatchResult = result.items[2]
		assert_eq(str(after.status), "matched", label)
		assert_eq(after.template_id, "print", label)
		var slide: Matcher.StatementMatchResult = result.items[3]
		assert_eq(str(slide.status), "matched", label)
		assert_eq(slide.template_id, "move_and_slide", label)
		for item in result.items:
			_assert_item_source_matches_offsets(body, item)
		assert_eq(before.source, "print(\"before\")\n", label)
		assert_eq(after.source, "print(\"after\")\n", label)
		assert_eq(slide.source, "move_and_slide()\n", label)
		assert_eq(window.source, _move_body(move_lines), label)


func test_matcher_supported_templates_accept_harmless_whitespace_and_inline_comments() -> void:
	for template in Catalog.get_templates():
		if template.kind == Catalog.KIND_VALUE:
			continue
		var context: Dictionary = template.fixture_context.duplicate(true)
		var fixture: String = template.positive_fixture
		var label: String = template.id

		var spaced_lines: Array = []
		for line in fixture.split("\n"):
			var spaced_line := str(line).replace("(", " ( ").replace(")", " ) ").replace(",", " , ")
			spaced_line = spaced_line.replace("var dir", "var  dir")
			spaced_lines.append("    " + spaced_line + "   ")
		var spaced_body := "\n".join(spaced_lines) + "\n"
		var spaced_result: Matcher.BodyMatchResult = Matcher.match_body(spaced_body, context)
		assert_eq(str(spaced_result.status), "ok", label + " whitespace")
		assert_eq(spaced_result.items.size(), 1, label + " whitespace items")
		var spaced_item: Matcher.StatementMatchResult = spaced_result.items[0]
		assert_eq(str(spaced_item.status), "matched", label + " whitespace")
		var expected_block_name: String = template.block_name
		if expected_block_name.is_empty() and template.dynamic_kind == Catalog.DYNAMIC_VARIABLE_SETTER:
			expected_block_name = "set_var_score"
		assert_eq(spaced_item.block_name, expected_block_name, label + " whitespace")
		assert_true(spaced_result.coverage.get("complete", false), label + " whitespace coverage")
		_assert_item_source_matches_offsets(spaced_body, spaced_item)
		_assert_binding_offsets(spaced_body, spaced_item.bindings, label + " whitespace")

		var comment_body := fixture + " # note\n"
		var comment_result: Matcher.BodyMatchResult = Matcher.match_body(comment_body, context)
		assert_eq(str(comment_result.status), "ok", label + " inline comment")
		assert_eq(comment_result.items.size(), 1, label + " inline comment items")
		var comment_item: Matcher.StatementMatchResult = comment_result.items[0]
		assert_eq(str(comment_item.status), "matched", label + " inline comment")
		assert_eq(comment_item.block_name, expected_block_name, label + " inline comment")
		assert_eq(comment_item.source, comment_body, label + " inline comment source")
		assert_eq(comment_item.inline_comments, ["# note\n"], label + " inline comments")
		assert_true(comment_result.coverage.get("complete", false), label + " inline coverage")
		_assert_item_source_matches_offsets(comment_body, comment_item)
		_assert_binding_offsets(comment_body, comment_item.bindings, label + " inline comment")


func test_matcher_negative_numeric_literals_match_supported_value_parameters() -> void:
	var cases := [
		[
			"rotation_degrees = -45\n",
			{"node_class": "Node2D"},
			"Node2D_set_rotation_degrees",
			"Node2D_set_rotation_degrees",
			"value",
			"-45",
		],
		[
			"rotation_degrees = (-45)\n",
			{"node_class": "Node2D"},
			"Node2D_set_rotation_degrees",
			"Node2D_set_rotation_degrees",
			"value",
			"-45",
		],
		[
			"mass = -2.5\n",
			{"node_class": "RigidBody2D"},
			"RigidBody2D_set_mass",
			"RigidBody2D_set_mass",
			"value",
			"-2.5",
		],
		[
			"angular_velocity = -3.0\n",
			{"node_class": "RigidBody2D"},
			"RigidBody2D_set_angular_velocity",
			"RigidBody2D_set_angular_velocity",
			"value",
			"-3.0",
		],
		[
			"score = -1\n",
			{"managed_variables": {"score": TYPE_INT}},
			"variable_setter",
			"set_var_score",
			"value",
			"-1",
		],
		[
			"score = -1.5\n",
			{"managed_variables": {"score": TYPE_FLOAT}},
			"variable_setter",
			"set_var_score",
			"value",
			"-1.5",
		],
		[
			"score = - 5\n",
			{"managed_variables": {"score": TYPE_INT}},
			"variable_setter",
			"set_var_score",
			"value",
			"- 5",
		],
	]
	for case_data in cases:
		var source: String = case_data[0]
		var context: Dictionary = case_data[1]
		var result: Matcher.BodyMatchResult = Matcher.match_body(source, context)
		assert_eq(str(result.status), "ok", source)
		assert_eq(result.items.size(), 1, source)
		assert_true(result.coverage.get("complete", false), source)
		var item: Matcher.StatementMatchResult = result.items[0]
		assert_eq(str(item.status), "matched", source)
		assert_eq(item.template_id, case_data[2], source)
		assert_eq(item.block_name, case_data[3], source)
		assert_true(item.round_trip_verified, source)
		var binding: Catalog.Binding = item.bindings[case_data[4]]
		assert_eq(binding.source, case_data[5], source)
		assert_eq(binding.token_type, "number", source)
		_assert_item_source_matches_offsets(source, item)
		_assert_binding_offsets(source, item.bindings, source)

	var vector_result: Matcher.StatementMatchResult = Matcher.match_value("Vector2(-1, -2)")
	assert_eq(str(vector_result.status), "matched")
	assert_eq(vector_result.template_id, "vector2")
	assert_eq(vector_result.bindings["x"].source, "-1")
	assert_eq(vector_result.bindings["x"].token_type, "number")
	assert_eq(vector_result.bindings["y"].source, "-2")
	assert_eq(vector_result.bindings["y"].token_type, "number")
	assert_true(vector_result.round_trip_verified)

	var compare_result: Matcher.StatementMatchResult = Matcher.match_value("1 < -2")
	assert_eq(str(compare_result.status), "matched")
	assert_eq(compare_result.template_id, "compare_<")
	assert_eq(compare_result.bindings["float1"].source, "1")
	assert_eq(compare_result.bindings["float2"].source, "-2")
	assert_eq(compare_result.bindings["float2"].token_type, "number")
	assert_true(compare_result.round_trip_verified)

	var compound_body := "if (1 < -2):\n\tprint(\"inside\")\n"
	var compound_result: Matcher.BodyMatchResult = Matcher.match_body(compound_body)
	assert_eq(str(compound_result.status), "ok")
	assert_eq(compound_result.items.size(), 1)
	var compound_item: Matcher.StatementMatchResult = compound_result.items[0]
	assert_eq(str(compound_item.status), "matched")
	assert_eq(compound_item.template_id, "if")
	assert_eq(compound_item.children.size(), 1)
	assert_eq(str(compound_item.children[0].status), "matched")
	assert_eq(compound_item.children[0].template_id, "print")
	_assert_binding_offsets(compound_body, compound_item.bindings, "negative compare")
	_assert_binding_offsets(compound_body, compound_item.children[0].bindings, "negative compare child")

	var unsupported_cases := [
		["print(-1)\n", {}],
		["visible = -1\n", {"node_class": "CanvasItem"}],
		["score = -1.5\n", {"managed_variables": {"score": TYPE_INT}}],
		["rotation_degrees = -value\n", {"node_class": "Node2D"}],
		["rotation_degrees = --45\n", {"node_class": "Node2D"}],
	]
	for case_data in unsupported_cases:
		var source: String = case_data[0]
		var result: Matcher.BodyMatchResult = Matcher.match_body(source, case_data[1])
		assert_eq(str(result.status), "ok", source)
		assert_eq(result.items.size(), 1, source)
		_assert_raw_item(source, result.items[0], source, source)
		assert_true(result.coverage.get("complete", false), source)


func test_matcher_line_continuations_match_supported_statements_and_values() -> void:
	var print_body := "print(\\\n \"hello\")\n"
	var print_result: Matcher.BodyMatchResult = Matcher.match_body(print_body)
	assert_eq(str(print_result.status), "ok")
	assert_eq(print_result.items.size(), 1)
	assert_true(print_result.coverage.get("complete", false))
	var print_item: Matcher.StatementMatchResult = print_result.items[0]
	assert_eq(str(print_item.status), "matched")
	assert_eq(print_item.template_id, "print")
	assert_eq(print_item.bindings["text"].source, "\"hello\"")
	assert_true(print_item.round_trip_verified)
	_assert_item_source_matches_offsets(print_body, print_item)
	_assert_binding_offsets(print_body, print_item.bindings, "line continuation print")

	var commented_body := "print(\\\n \"hello\") # note\n"
	var commented_result: Matcher.BodyMatchResult = Matcher.match_body(commented_body)
	assert_eq(str(commented_result.status), "ok")
	var commented_item: Matcher.StatementMatchResult = commented_result.items[0]
	assert_eq(str(commented_item.status), "matched")
	assert_eq(commented_item.template_id, "print")
	assert_eq(commented_item.inline_comments, ["# note\n"])
	assert_eq(commented_item.source, commented_body)

	var if_body := "if \\\n true:\n\tprint(\\\n\t\t\"inside\")\n"
	var if_result: Matcher.BodyMatchResult = Matcher.match_body(if_body)
	assert_eq(str(if_result.status), "ok")
	assert_eq(if_result.items.size(), 1)
	assert_true(if_result.coverage.get("complete", false))
	var if_item: Matcher.StatementMatchResult = if_result.items[0]
	assert_eq(str(if_item.status), "matched")
	assert_eq(if_item.template_id, "if")
	assert_eq(if_item.children.size(), 1)
	assert_eq(str(if_item.children[0].status), "matched")
	assert_eq(if_item.children[0].template_id, "print")
	assert_eq(if_item.children[0].bindings["text"].source, "\"inside\"")
	assert_true(if_item.round_trip_verified)
	_assert_binding_offsets(if_body, if_item.bindings, "line continuation if")
	_assert_binding_offsets(if_body, if_item.children[0].bindings, "line continuation if child")

	var for_body := "for \\\n __i in 3:\n\tprint(\"tick\")\n"
	var for_result: Matcher.BodyMatchResult = Matcher.match_body(for_body)
	assert_eq(str(for_result.status), "ok")
	var for_item: Matcher.StatementMatchResult = for_result.items[0]
	assert_eq(str(for_item.status), "matched")
	assert_eq(for_item.template_id, "for")
	assert_eq(for_item.bindings["number"].source, "3")
	assert_true(for_item.round_trip_verified)

	var and_body := "if true and \\\n false:\n\tprint(\"x\")\n"
	var and_result: Matcher.BodyMatchResult = Matcher.match_body(and_body)
	assert_eq(str(and_result.status), "ok")
	var and_item: Matcher.StatementMatchResult = and_result.items[0]
	assert_eq(str(and_item.status), "matched")
	assert_eq(and_item.template_id, "if")
	assert_eq(and_item.bindings["condition"].value_template_id, "and")
	assert_eq(and_item.bindings["condition"].nested_bindings["bool1"].source, "true")
	assert_eq(and_item.bindings["condition"].nested_bindings["bool2"].source, "false")
	assert_true(and_item.round_trip_verified)
	_assert_binding_offsets(and_body, and_item.bindings, "line continuation and")

	var action_result: Matcher.StatementMatchResult = Matcher.match_value(
		"Input.is_action_pressed(\\\n 'jump')"
	)
	assert_eq(str(action_result.status), "matched")
	assert_eq(action_result.template_id, "input_action_pressed")
	assert_eq(action_result.bindings["action_name"].source, "'jump'")
	assert_true(action_result.round_trip_verified)

	var vector_result: Matcher.StatementMatchResult = Matcher.match_value("Vector2(1, \\\n 2)")
	assert_eq(str(vector_result.status), "matched")
	assert_eq(vector_result.template_id, "vector2")
	assert_eq(vector_result.bindings["x"].source, "1")
	assert_eq(vector_result.bindings["y"].source, "2")
	assert_true(vector_result.round_trip_verified)


func test_matcher_line_continuations_keep_unsupported_syntax_raw_and_preserve_order() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var body := (
		"print(\\\n \"before\") # before note\n"
		+ "velocity.x = \\\n 200.0\n"
		+ "if unknown_flag and \\\n true:\n\tprint(\"blocked\")\n"
	)
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 3)
	assert_true(result.coverage.get("complete", false))
	var print_item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(print_item.status), "matched")
	assert_eq(print_item.template_id, "print")
	assert_eq(print_item.bindings["text"].source, "\"before\"")
	assert_eq(print_item.inline_comments, ["# before note\n"])
	var raw_statement: Matcher.StatementMatchResult = result.items[1]
	_assert_raw_item(body, raw_statement, "velocity.x = \\\n 200.0\n", "line continuation raw")
	assert_eq(str(raw_statement.status), "unsupported")
	var raw_compound: Matcher.StatementMatchResult = result.items[2]
	_assert_raw_item(
		body,
		raw_compound,
		"if unknown_flag and \\\n true:\n\tprint(\"blocked\")\n",
		"line continuation raw compound"
	)
	assert_eq(str(raw_compound.status), "unsupported")
	assert_true(raw_compound.children.is_empty())
	var rebuild := ""
	for item in result.items:
		rebuild += item.source
	assert_eq(rebuild, body)
	_assert_item_source_matches_offsets(body, print_item)
	_assert_binding_offsets(body, print_item.bindings, "line continuation order")


func test_matcher_move_with_keys_accepts_wrapped_statements_and_negative_speed() -> void:
	var body := (
		"var dir = Vector2()\n"
		+ "dir.x += float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"D\"))))\n"
		+ "dir.x -= float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"A\"))))\n"
		+ "dir.y += float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"S\"))))\n"
		+ "dir.y -= float(Input.is_key_pressed(OS.find_keycode_from_string(str(\"W\"))))\n"
		+ "dir = dir.normalized(\n)\n"
		+ "velocity = dir*Vector2(\n\t-100, # x speed\n\t-50\n)\n"
		+ "move_and_slide(\n)\n"
	)
	var context := {"node_class": "CharacterBody2D"}
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 1)
	assert_true(result.coverage.get("complete", false))
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "matched")
	assert_eq(item.template_id, "characterbody2d_move")
	assert_eq(item.kind, "multiline")
	assert_eq(item.statement_count, 8)
	assert_eq(item.source, body)
	assert_eq(item.inline_comments, ["# x speed\n"])
	assert_true(item.round_trip_verified)
	assert_eq(item.bindings["right"].source, "\"D\"")
	assert_eq(item.bindings["left"].source, "\"A\"")
	assert_eq(item.bindings["down"].source, "\"S\"")
	assert_eq(item.bindings["up"].source, "\"W\"")
	assert_eq(item.bindings["speed"].source, "Vector2(\n\t-100, # x speed\n\t-50\n)")
	assert_eq(item.bindings["speed"].value_template_id, "vector2")
	assert_eq(item.bindings["speed"].nested_bindings["x"].source, "-100")
	assert_eq(item.bindings["speed"].nested_bindings["x"].token_type, "number")
	assert_eq(item.bindings["speed"].nested_bindings["y"].source, "-50")
	assert_eq(item.bindings["speed"].nested_bindings["y"].token_type, "number")
	_assert_item_source_matches_offsets(body, item)
	_assert_binding_offsets(body, item.bindings, "wrapped move")

	var lc_lines := _move_lines()
	for index in range(lc_lines.size()):
		if str(lc_lines[index]).begins_with("velocity = dir*Vector2("):
			lc_lines[index] = "velocity = dir* \\\n Vector2(100, 100)"
	var lc_body := _move_body(lc_lines)
	var lc_result: Matcher.BodyMatchResult = Matcher.match_body(lc_body, context)
	assert_eq(str(lc_result.status), "ok")
	assert_eq(lc_result.items.size(), 1)
	var lc_item: Matcher.StatementMatchResult = lc_result.items[0]
	assert_eq(str(lc_item.status), "matched")
	assert_eq(lc_item.template_id, "characterbody2d_move")
	assert_eq(lc_item.statement_count, 8)
	assert_eq(lc_item.source, lc_body)
	assert_eq(lc_item.bindings["speed"].source, "Vector2(100, 100)")
	assert_true(lc_item.round_trip_verified)
	_assert_binding_offsets(lc_body, lc_item.bindings, "line continuation move")

	var invalid_lines := _move_lines()
	invalid_lines[6] = "velocity = dir*Vector2(\n 100\n)"
	var invalid_body := _move_body(invalid_lines)
	var invalid_result: Matcher.BodyMatchResult = Matcher.match_body(invalid_body, context)
	assert_eq(str(invalid_result.status), "ok")
	assert_eq(invalid_result.items.size(), 1)
	_assert_raw_item(invalid_body, invalid_result.items[0], invalid_body, "wrapped move near miss")
	assert_eq(invalid_result.items[0].kind, "multiline")
	assert_eq(invalid_result.items[0].statement_count, 8)
	assert_eq(str(invalid_result.items[0].status), "unsupported")
	assert_true(invalid_result.coverage.get("complete", false))


func test_matcher_round_trip_rejects_changed_operators_literals_identifiers_and_structure() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var statement_cases := [
		"1 = 2\n",
		"true && false\n",
		"print(1)\n",
		"for __i in 3.5:\n",
		"print(unknown_variable)\n",
		"if unknown_flag:\n",
		"print(\"hello\" + \"world\")\n",
		"print(\"hello\", \"world\")\n",
		"print(\"x\").foo()\n",
		"move_and_slide(1)\n",
	]
	for source in statement_cases:
		var result: Matcher.BodyMatchResult = Matcher.match_body(source, context)
		assert_eq(str(result.status), "ok", source)
		assert_eq(result.items.size(), 1, source)
		var item: Matcher.StatementMatchResult = result.items[0]
		assert_eq(str(item.status), "unsupported", source)
		assert_eq(item.template_id, "", source)
		assert_eq(item.block_name, "", source)
		assert_true(item.bindings.is_empty(), source)
		assert_false(item.round_trip_verified, source)
	var value_cases := [
		"Vector2(1, 2, 3)",
		"is_on_floor().foo()",
		"1 == 2 == 3",
		"Input.is_action_pressed(&\"move_left\")",
	]
	for source in value_cases:
		var result: Matcher.StatementMatchResult = Matcher.match_value(source, context)
		assert_eq(str(result.status), "unsupported", source)
		assert_eq(result.template_id, "", source)
		assert_true(result.bindings.is_empty(), source)
		assert_false(result.round_trip_verified, source)


func test_matcher_error_contract_preserves_crlf_indented_source_and_maps_errors() -> void:
	var parser_source := "\tprint(\"ok\")\r\n\t\tprint(\"bad\")\r\n"
	var parser_result: Matcher.BodyMatchResult = Matcher.match_body(parser_source)
	assert_eq(str(parser_result.status), "error")
	assert_eq(parser_result.source, parser_source)
	assert_true(parser_result.items.is_empty())
	assert_true(parser_result.ast_nodes.is_empty())
	assert_false(parser_result.errors.is_empty())
	var expected_offset := parser_source.find("\t\tprint(\"bad\")")
	assert_eq(int(parser_result.errors[0].get("offset", -1)), expected_offset)

	var tokenizer_source := "\tprint(\"unterminated)\r\n"
	var tokenizer_result: Matcher.BodyMatchResult = Matcher.match_body(tokenizer_source)
	assert_eq(str(tokenizer_result.status), "error")
	assert_eq(tokenizer_result.source, tokenizer_source)
	assert_true(tokenizer_result.items.is_empty())
	assert_true(tokenizer_result.ast_nodes.is_empty())
	assert_false(tokenizer_result.errors.is_empty())

	var value_source := "print(\"unterminated)"
	var value_result: Matcher.StatementMatchResult = Matcher.match_value(value_source)
	assert_eq(str(value_result.status), "error")
	assert_eq(value_result.source, value_source)
	assert_true(value_result.bindings.is_empty())
	assert_false(value_result.errors.is_empty())


func test_matcher_preserves_source_order_for_mixed_body() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var body := (
		"print(\"one\")\n# comment\nvelocity.x = 200.0\n"
		+ "if true:\n\tprint(\"two\")\n\nmove_and_slide()\n"
	)
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 6)
	var expected := [
		["matched", "print"],
		["unsupported", ""],
		["unsupported", ""],
		["matched", "if"],
		["unsupported", ""],
		["matched", "move_and_slide"],
	]
	var combined := ""
	var previous_end := 0
	for index in range(result.items.size()):
		var item: Matcher.StatementMatchResult = result.items[index]
		assert_eq(str(item.status), expected[index][0], "item %d" % index)
		assert_eq(item.template_id, expected[index][1], "item %d" % index)
		_assert_item_source_matches_offsets(body, item)
		if index == 0:
			assert_eq(item.start_offset, 0, "first item starts at zero")
		else:
			assert_eq(item.start_offset, previous_end, "item %d order" % index)
		previous_end = item.end_offset
		combined += item.source
	assert_eq(combined, body)
	assert_eq(result.items[5].end_offset, body.length())


func _assert_raw_item(
	body: String,
	item: Matcher.StatementMatchResult,
	expected_source: String,
	label: String
) -> void:
	assert_true(item.is_raw(), label)
	assert_eq(item.source, expected_source, label)
	assert_eq(item.raw_code, expected_source, label)
	assert_not_null(item.raw_definition, label)
	assert_true(RawCode.is_raw_code_definition(item.raw_definition), label)
	assert_true(item.children.is_empty(), label)
	assert_false(item.round_trip_verified, label)
	_assert_item_source_matches_offsets(body, item)


func _assert_matched_item(
	body: String,
	item: Matcher.StatementMatchResult,
	template_id: String,
	label: String
) -> void:
	assert_eq(str(item.status), "matched", label)
	assert_eq(item.template_id, template_id, label)
	assert_false(item.is_raw(), label)
	assert_eq(item.raw_code, "", label)
	assert_true(item.raw_definition == null, label)
	_assert_item_source_matches_offsets(body, item)


func test_matcher_unsupported_and_inline_comment_statements_become_exact_raw_results() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var unsupported_source := "velocity.x = 200.0\n"
	var unsupported_result: Matcher.BodyMatchResult = Matcher.match_body(unsupported_source, context)
	assert_eq(str(unsupported_result.status), "ok")
	assert_eq(unsupported_result.items.size(), 1)
	_assert_raw_item(
		unsupported_source,
		unsupported_result.items[0],
		unsupported_source,
		"unsupported statement"
	)
	assert_true(unsupported_result.coverage.get("complete", false))

	var expression_source := "print(unknown_variable)\n"
	var expression_result: Matcher.BodyMatchResult = Matcher.match_body(expression_source)
	assert_eq(str(expression_result.status), "ok")
	assert_eq(expression_result.items.size(), 1)
	_assert_raw_item(
		expression_source,
		expression_result.items[0],
		expression_source,
		"unsupported embedded expression"
	)
	assert_eq(str(expression_result.items[0].status), "unsupported")

	var ambiguous_source := "stop()\n"
	var ambiguous_result: Matcher.BodyMatchResult = Matcher.match_body(ambiguous_source)
	assert_eq(str(ambiguous_result.status), "ok")
	assert_eq(ambiguous_result.items.size(), 1)
	var ambiguous_item: Matcher.StatementMatchResult = ambiguous_result.items[0]
	_assert_raw_item(ambiguous_source, ambiguous_item, ambiguous_source, "ambiguous statement")
	assert_eq(str(ambiguous_item.status), "ambiguous")
	assert_eq(ambiguous_item.candidate_ids.size(), 2)
	assert_true(ambiguous_item.template_id.is_empty())

	var inline_source := "print(\"hello\") # keep this comment\n"
	var inline_result: Matcher.BodyMatchResult = Matcher.match_body(inline_source)
	assert_eq(str(inline_result.status), "ok")
	assert_eq(inline_result.items.size(), 1)
	var inline_item: Matcher.StatementMatchResult = inline_result.items[0]
	assert_eq(str(inline_item.status), "matched")
	assert_eq(inline_item.template_id, "print")
	assert_eq(inline_item.source, inline_source)
	assert_eq(inline_item.inline_comments, ["# keep this comment\n"])
	assert_true(inline_result.coverage.get("complete", false))
	_assert_item_source_matches_offsets(inline_source, inline_item)
	_assert_binding_offsets(inline_source, inline_item.bindings, "inline comment")

	var unsupported_inline_source := "velocity.x = 200.0 # keep raw\n"
	var unsupported_inline_result: Matcher.BodyMatchResult = Matcher.match_body(
		unsupported_inline_source, context
	)
	assert_eq(str(unsupported_inline_result.status), "ok")
	assert_eq(unsupported_inline_result.items.size(), 1)
	_assert_raw_item(
		unsupported_inline_source,
		unsupported_inline_result.items[0],
		unsupported_inline_source,
		"unsupported inline comment"
	)
	assert_true(unsupported_inline_result.coverage.get("complete", false))


func test_matcher_groups_consecutive_comments_and_blank_lines_in_order() -> void:
	var body := (
		"print(\"a\")\n"
		+ "# first\n# second\n\n# third\n"
		+ "print(\"b\")\n"
	)
	var result: Matcher.BodyMatchResult = Matcher.match_body(body)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 3)
	_assert_matched_item(body, result.items[0], "print", "first print")
	var trivia_item: Matcher.StatementMatchResult = result.items[1]
	_assert_raw_item(body, trivia_item, "# first\n# second\n\n# third\n", "trivia group")
	assert_eq(str(trivia_item.status), "unsupported")
	assert_eq(trivia_item.kind, "trivia")
	assert_eq(trivia_item.statement_count, 0)
	_assert_matched_item(body, result.items[2], "print", "second print")
	assert_true(result.coverage.get("complete", false))

	var comment_body := "print(\"a\")\n# comment\nprint(\"b\")\n"
	var comment_result: Matcher.BodyMatchResult = Matcher.match_body(comment_body)
	assert_eq(comment_result.items.size(), 3)
	_assert_raw_item(comment_body, comment_result.items[1], "# comment\n", "single comment")
	assert_eq(comment_result.items[1].kind, "comment")

	var blank_body := "print(\"a\")\n\nprint(\"b\")\n"
	var blank_result: Matcher.BodyMatchResult = Matcher.match_body(blank_body)
	assert_eq(blank_result.items.size(), 3)
	_assert_raw_item(blank_body, blank_result.items[1], "\n", "single blank")
	assert_eq(blank_result.items[1].kind, "blank")


func test_matcher_compound_header_failures_become_one_raw_result_without_children() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var cases := [
		"if unknown_flag:\n\tprint(\"ok\")\n",
		"while unknown_flag:\n\tprint(\"ok\")\n",
		"for i in 3:\n\tprint(\"ok\")\n",
		"if true and true and true:\n\tprint(\"ok\")\n",
	]
	for source in cases:
		var result: Matcher.BodyMatchResult = Matcher.match_body(source, context)
		assert_eq(str(result.status), "ok", source)
		assert_eq(result.items.size(), 1, source)
		var item: Matcher.StatementMatchResult = result.items[0]
		_assert_raw_item(source, item, source, source)
		assert_eq(str(item.status), "unsupported", source)
		assert_eq(item.kind, "compound", source)
		assert_true(item.is_compound, source)
		assert_true(item.children.is_empty(), source)
		assert_true(result.coverage.get("complete", false), source)

	var branch_body := (
		"if true:\n\tprint(\"a\")\n"
		+ "elif false:\n\tprint(unknown_variable)\n"
		+ "else:\n\tprint(\"c\")\n"
	)
	var branch_result: Matcher.BodyMatchResult = Matcher.match_body(branch_body, context)
	assert_eq(str(branch_result.status), "ok")
	assert_eq(branch_result.items.size(), 3)
	_assert_matched_item(branch_body, branch_result.items[0], "if", "if branch")
	_assert_matched_item(branch_body, branch_result.items[1], "else_if", "elif branch")
	assert_eq(branch_result.items[1].kind, "compound")
	assert_eq(branch_result.items[1].children.size(), 1)
	assert_true(branch_result.items[1].children[0].is_raw())
	assert_eq(
		branch_result.items[1].children[0].source,
		"\tprint(unknown_variable)\n",
		"elif raw child"
	)
	_assert_matched_item(branch_body, branch_result.items[2], "else", "else branch")
	assert_true(branch_result.coverage.get("complete", false))


func test_matcher_raw_results_preserve_crlf_tabs_and_spaces() -> void:
	var context := {"node_class": "CharacterBody2D"}
	for ending in ["\n", "\r\n"]:
		for indent in ["\t", "    "]:
			var lines := [
				indent + "print(\"ok\")",
				indent + "velocity.x = 200.0",
				indent + "# note",
				indent,
				indent + "if true:",
				indent + "\tprint(unknown)",
				indent + "move_and_slide()",
			]
			var body: String = ending.join(lines) + ending
			var label := "%s indent=%d" % ["LF" if ending == "\n" else "CRLF", indent.length()]
			var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
			assert_eq(str(result.status), "ok", label)
			assert_eq(result.items.size(), 5, label)
			_assert_matched_item(body, result.items[0], "print", label + " print")
			_assert_raw_item(
				body,
				result.items[1],
				indent + "velocity.x = 200.0" + ending,
				label + " velocity"
			)
			_assert_raw_item(
				body,
				result.items[2],
				indent + "# note" + ending + indent + ending,
				label + " trivia"
			)
			assert_eq(result.items[2].kind, "trivia", label)
			var compound_item: Matcher.StatementMatchResult = result.items[3]
			assert_eq(str(compound_item.status), "matched", label + " compound")
			assert_eq(compound_item.template_id, "if", label + " compound")
			assert_eq(compound_item.kind, "compound", label + " compound")
			assert_eq(
				compound_item.source,
				indent + "if true:" + ending + indent + "\tprint(unknown)" + ending,
				label + " compound"
			)
			assert_eq(compound_item.children.size(), 1, label + " compound child")
			_assert_raw_item(
				body,
				compound_item.children[0],
				indent + "\tprint(unknown)" + ending,
				label + " compound raw child"
			)
			_assert_matched_item(body, result.items[4], "move_and_slide", label + " slide")
			assert_true(result.coverage.get("complete", false), label)


func test_matcher_source_coverage_detects_removed_comment_or_blank_line() -> void:
	var comment_body := "print(\"a\")\n# comment\nprint(\"b\")\n"
	var comment_result: Matcher.BodyMatchResult = Matcher.match_body(comment_body)
	assert_eq(str(comment_result.status), "ok")
	assert_eq(comment_result.items.size(), 3)
	assert_true(comment_result.coverage.get("complete", false))
	var without_comment: Array = []
	for item in comment_result.items:
		if item.kind != "comment":
			without_comment.append(item)
	var comment_coverage: Dictionary = Matcher.validate_source_coverage(comment_body, without_comment)
	assert_false(comment_coverage["complete"])
	assert_false(comment_coverage["errors"].is_empty())

	var blank_body := "print(\"a\")\n\nprint(\"b\")\n"
	var blank_result: Matcher.BodyMatchResult = Matcher.match_body(blank_body)
	assert_eq(str(blank_result.status), "ok")
	assert_eq(blank_result.items.size(), 3)
	assert_true(blank_result.coverage.get("complete", false))
	var without_blank: Array = []
	for item in blank_result.items:
		if item.kind != "blank":
			without_blank.append(item)
	var blank_coverage: Dictionary = Matcher.validate_source_coverage(blank_body, without_blank)
	assert_false(blank_coverage["complete"])
	assert_false(blank_coverage["errors"].is_empty())
	for error in blank_coverage["errors"]:
		assert_eq(str(error.get("code", "")), "uncovered_span")


func test_matcher_supported_and_raw_results_coexist_with_complete_coverage() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var body := (
		"print(\"start\")\n"
		+ "# note\n\n"
		+ "velocity.x = 200.0\n"
		+ "if true:\n\tprint(unknown_variable)\n"
		+ "move_and_slide()\n"
		+ "print(\"end\") # inline\n"
	)
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, context)
	assert_eq(str(result.status), "ok")
	assert_eq(result.items.size(), 6)
	assert_true(result.ast_nodes.is_empty())
	assert_true(result.coverage.get("complete", false))
	_assert_matched_item(body, result.items[0], "print", "first print")
	_assert_raw_item(body, result.items[1], "# note\n\n", "trivia")
	assert_eq(result.items[1].kind, "trivia")
	_assert_raw_item(body, result.items[2], "velocity.x = 200.0\n", "unsupported")
	assert_eq(str(result.items[2].status), "unsupported")
	var compound_item: Matcher.StatementMatchResult = result.items[3]
	assert_eq(str(compound_item.status), "matched")
	assert_eq(compound_item.template_id, "if")
	assert_eq(compound_item.kind, "compound")
	assert_eq(compound_item.source, "if true:\n\tprint(unknown_variable)\n")
	assert_eq(compound_item.children.size(), 1)
	assert_true(compound_item.children[0].is_raw())
	assert_eq(compound_item.children[0].source, "\tprint(unknown_variable)\n")
	_assert_matched_item(body, result.items[4], "move_and_slide", "slide")
	var inline_item: Matcher.StatementMatchResult = result.items[5]
	assert_eq(str(inline_item.status), "matched")
	assert_eq(inline_item.template_id, "print")
	assert_eq(inline_item.source, "print(\"end\") # inline\n")
	assert_eq(inline_item.inline_comments, ["# inline\n"])
	var combined := ""
	for item in result.items:
		combined += item.source
	assert_eq(combined, body)


func test_matcher_accepts_generated_grouping_parentheses_and_loop_variable_names() -> void:
	var context := {"node_class": "CharacterBody2D"}
	var if_body := "if (is_on_floor()):\n\tprint(\"inside\")\n"
	var if_result: Matcher.BodyMatchResult = Matcher.match_body(if_body, context)
	assert_eq(str(if_result.status), "ok")
	assert_eq(if_result.items.size(), 1)
	var if_item: Matcher.StatementMatchResult = if_result.items[0]
	assert_eq(str(if_item.status), "matched")
	assert_eq(if_item.template_id, "if")
	assert_true(if_item.round_trip_verified)
	assert_eq(if_item.children.size(), 1)
	assert_true(if_item.children[0].is_matched())
	_assert_binding_offsets(if_body, if_item.bindings, "parenthesized if")

	var while_body := "while (is_on_floor()):\n\tprint(\"loop\")\n"
	var while_result: Matcher.BodyMatchResult = Matcher.match_body(while_body, context)
	assert_eq(str(while_result.items[0].status), "matched")
	assert_eq(while_result.items[0].template_id, "while")
	assert_true(while_result.items[0].round_trip_verified)

	var nested_body := (
		"if ((is_on_floor()) or (not (Input.is_action_pressed('ui_accept')))):\n"
		+ "\tprint(\"blocked\")\n"
	)
	var nested_result: Matcher.BodyMatchResult = Matcher.match_body(nested_body, context)
	assert_eq(str(nested_result.status), "ok")
	var nested_item: Matcher.StatementMatchResult = nested_result.items[0]
	assert_eq(str(nested_item.status), "matched")
	assert_eq(nested_item.template_id, "if")
	assert_true(nested_item.round_trip_verified)
	assert_eq(nested_item.bindings["condition"].value_template_id, "or")
	_assert_binding_offsets(nested_body, nested_item.bindings, "nested condition")

	for loop_source in [
		"for __i_1 in 3:\n\tprint(\"tick\")\n",
		"for __i_12 in (3):\n\tprint(\"tick\")\n",
	]:
		var for_result: Matcher.BodyMatchResult = Matcher.match_body(loop_source, context)
		assert_eq(str(for_result.status), "ok", loop_source)
		var for_item: Matcher.StatementMatchResult = for_result.items[0]
		assert_eq(str(for_item.status), "matched", loop_source)
		assert_eq(for_item.template_id, "for", loop_source)
		assert_eq(for_item.bindings["number"].source, "3", loop_source)
		assert_true(for_item.round_trip_verified, loop_source)


func test_matcher_move_with_keys_parenthesized_speed_keeps_exact_bindings() -> void:
	var lines := _move_lines()
	var found_speed_line := false
	for index in range(lines.size()):
		var line := str(lines[index])
		if line.begins_with("velocity = dir*Vector2("):
			lines[index] = line.replace("velocity = dir*Vector2(", "velocity = dir*(Vector2(") + ")"
			found_speed_line = true
	assert_true(found_speed_line)
	var body := _move_body(lines)
	var result: Matcher.BodyMatchResult = Matcher.match_body(body, {
		"node_class": "CharacterBody2D",
	})
	assert_eq(str(result.status), "ok")
	var item: Matcher.StatementMatchResult = result.items[0]
	assert_eq(str(item.status), "matched")
	assert_eq(item.template_id, "characterbody2d_move")
	assert_true(item.round_trip_verified)
	assert_eq(item.bindings["speed"].source, "Vector2(100, 100)")
	assert_eq(item.bindings["speed"].value_template_id, "vector2")
	_assert_binding_offsets(body, item.bindings, "parenthesized move speed")
