extends GutTest

const Catalog = preload("res://addons/block_code/script_sync/block_template_catalog.gd")
const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")


func before_each() -> void:
	BlocksCatalog.setup()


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


func test_multiline_move_with_keys_binds_arguments() -> void:
	var template: Catalog.Template = null
	for candidate in Catalog.get_templates():
		if candidate.id == "characterbody2d_move":
			template = candidate
			break
	assert_not_null(template)
	var source: String = template.positive_fixture
	var result: Catalog.MatchResult = Catalog.match_source(source, template.fixture_context)
	assert_eq(str(result.status), "matched")
	assert_eq(result.block_name, "characterbody2d_move")
	assert_eq(result.bindings.size(), 5)
	for parameter_name in ["right", "left", "down", "up", "speed"]:
		assert_true(result.bindings.has(parameter_name), parameter_name)
	var right_binding: Catalog.Binding = result.bindings["right"]
	assert_eq(right_binding.source, "\"D\"")
	assert_eq(source.substr(right_binding.start_offset, right_binding.end_offset - right_binding.start_offset), "\"D\"")
	var speed_binding: Catalog.Binding = result.bindings["speed"]
	assert_eq(speed_binding.source, "Vector2(100, 100)")


func test_ambiguous_stop_returns_ambiguous_without_choosing() -> void:
	var result: Catalog.MatchResult = Catalog.match_source("stop()")
	assert_eq(str(result.status), "ambiguous")
	assert_eq(result.template_id, "")
	assert_eq(result.block_name, "")
	assert_eq(result.candidate_ids.size(), 2)
	assert_true("audio_stop" in result.candidate_ids)
	assert_true("animation_stop" in result.candidate_ids)
	assert_eq(result.candidates.size(), 2)


func test_ambiguous_property_and_variable_setter_returns_ambiguous() -> void:
	var result: Catalog.MatchResult = Catalog.match_source("visible = true", {
		"node_class": "CanvasItem",
		"managed_variables": ["visible"],
	})
	assert_eq(str(result.status), "ambiguous")
	assert_true("CanvasItem_set_visible" in result.candidate_ids)
	assert_true("variable_setter" in result.candidate_ids)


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
