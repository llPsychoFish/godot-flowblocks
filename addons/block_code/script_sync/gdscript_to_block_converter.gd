extends RefCounted
## Phase 4D converter from matcher results to BlockAST nodes.
##
## This module converts one managed function body matched by the Phase 4D
## matcher into ordered FlowBlocks AST nodes. Matched statements become nodes
## that use the existing block definitions and argument values. Raw results,
## standalone comments, and blank lines become nodes that use the existing
## raw-code definition with the exact source text.

const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const Catalog = preload("res://addons/block_code/script_sync/block_template_catalog.gd")
const Matcher = preload("res://addons/block_code/script_sync/gdscript_block_matcher.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")

const STATUS_OK := &"ok"
const STATUS_ERROR := &"error"


class ConversionResult:
	extends RefCounted
	var status: StringName = STATUS_ERROR
	var source: String = ""
	var nodes: Array = []
	var ast: BlockAST = null
	var errors: Array = []

	func is_ok() -> bool:
		return status == STATUS_OK


static func convert(body_source: String, context: Dictionary = {}) -> ConversionResult:
	BlocksCatalog.setup()
	var result := ConversionResult.new()
	result.source = body_source
	var match_result := Matcher.match_body(body_source, context)
	if not match_result.is_ok():
		result.status = STATUS_ERROR
		result.errors = match_result.errors.duplicate(true)
		return result
	var ast := BlockAST.new()
	var root := BlockAST.ASTNode.new()
	var definitions_by_name := _definitions_by_name(context)
	for item in match_result.items:
		var node := _item_node(item, definitions_by_name)
		if node == null:
			result.status = STATUS_ERROR
			result.errors = [{
				"code": "conversion_error",
				"message": "Matched result could not be converted to a block node.",
			}]
			result.nodes = []
			return result
		root.children.append(node)
	result.nodes = root.children.duplicate()
	result.ast = ast
	result.ast.root = root
	result.status = STATUS_OK
	return result


static func _item_node(item, definitions_by_name: Dictionary) -> BlockAST.ASTNode:
	if item.is_raw():
		var raw_node := BlockAST.ASTNode.new()
		raw_node.data = item.raw_definition
		raw_node.raw_code = item.source
		return raw_node
	if not item.is_matched():
		return null
	var template: Catalog.Template = _find_template_by_id(item.template_id)
	if template == null:
		return null
	var block_definition: BlockDefinition = _resolve_block_definition(item.block_name, definitions_by_name)
	if block_definition == null:
		return null
	var node := BlockAST.ASTNode.new()
	node.data = block_definition
	var args := _arguments_from_result(item, block_definition, definitions_by_name)
	if args == null:
		return null
	node.arguments = args
	for child in item.children:
		var child_node := _item_node(child, definitions_by_name)
		if child_node == null:
			return null
		node.children.append(child_node)
	return node


static func _arguments_from_result(item, block_definition, definitions_by_name: Dictionary) -> Variant:
	var arguments: Dictionary = {}
	if block_definition == null:
		return null
	for parameter in _display_parameters(block_definition):
		var name: String = str(parameter)
		if item.fixed_arguments.has(name):
			arguments[name] = item.fixed_arguments[name]
		elif item.bindings.has(name):
			var value = _binding_value(item.bindings[name], definitions_by_name)
			if value == null:
				return null
			arguments[name] = value
	return arguments


static func _arguments_from_bindings(bindings: Dictionary, fixed_arguments: Dictionary, definitions_by_name: Dictionary) -> Variant:
	var arguments: Dictionary = {}
	if fixed_arguments != null:
		for name in fixed_arguments.keys():
			arguments[name] = fixed_arguments[name]
	for parameter in _display_parameters_from_bindings(bindings, fixed_arguments):
		var name: String = str(parameter)
		if bindings.has(name):
			var value = _binding_value(bindings[name], definitions_by_name)
			if value == null:
				return null
			arguments[name] = value
	return arguments


static func _display_parameters(block_definition) -> Array:
	if block_definition == null:
		return []
	var parameters: Array = []
	for item in BlockDefinition.parse_display_template(block_definition.display_template):
		if item.has("in_parameter"):
			parameters.append(str(item["in_parameter"]["name"]))
	return parameters


static func _display_parameters_from_bindings(bindings: Dictionary, fixed_arguments: Dictionary) -> Array:
	var names: Array = []
	if fixed_arguments != null:
		for name in fixed_arguments.keys():
			if not names.has(name):
				names.append(name)
	if bindings != null:
		for name in bindings.keys():
			if not names.has(name):
				names.append(name)
	return names


static func _binding_value(binding, definitions_by_name: Dictionary) -> Variant:
	if binding == null:
		return null
	if binding.value_template_id != "":
		return _value_node(binding.value_template_id, binding.nested_bindings, definitions_by_name)
	var source: String = str(binding.source)
	var token_type: String = str(binding.token_type)
	if token_type == "string":
		var decoded := Matcher._decode_string_literal(source)
		if decoded["ok"]:
			return decoded["value"]
		return source
	if token_type == "number":
		if source.contains(".") or source.contains("e") or source.contains("E"):
			return float(source)
		return int(source)
	if token_type == "identifier":
		if source == "true" or source == "false":
			return source == "true"
	return source


static func _value_node(template_id: String, bindings: Dictionary, definitions_by_name: Dictionary) -> Variant:
	var template: Catalog.Template = _find_template_by_id(template_id)
	if template == null:
		return null
	var block_definition: BlockDefinition = _resolve_block_definition(template.block_name, definitions_by_name)
	if block_definition == null:
		return null
	var node := BlockAST.ASTValueNode.new()
	node.data = block_definition
	node.arguments = _arguments_from_bindings(bindings, template.fixed_arguments, definitions_by_name)
	if node.arguments == null:
		return null
	return node


static func _definitions_by_name(context: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	var available = context.get("available_block_definitions", [])
	if available is Array:
		for definition in available:
			if definition is BlockDefinition:
				var name: String = str(definition.name)
				if not name.is_empty() and not result.has(name):
					result[name] = definition
	return result


static func _resolve_block_definition(block_name: String, definitions_by_name: Dictionary) -> BlockDefinition:
	if definitions_by_name.has(block_name):
		return definitions_by_name[block_name]
	return BlocksCatalog.get_block(block_name)


static func _find_template_by_id(template_id: String):
	for template in Catalog.get_templates():
		if template.id == template_id:
			return template
	return null
