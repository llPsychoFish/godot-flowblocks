extends RefCounted
## Phase 4D converter from matcher results to BlockAST nodes.
##
## This module converts one managed function body matched by the Phase 4D
## matcher into ordered FlowBlocks AST nodes. Matched statements become nodes
## that use the existing block definitions and argument values. Raw results
## and standalone comments become nodes that use the existing raw-code
## definition with the exact source text. Blank-only trivia is skipped unless
## it belongs to an adjacent raw-code region, where it is kept to preserve the
## exact raw source.

const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const Catalog = preload("res://addons/block_code/script_sync/block_template_catalog.gd")
const Matcher = preload("res://addons/block_code/script_sync/gdscript_block_matcher.gd")
const RawCode = preload("res://addons/block_code/script_sync/raw_code.gd")
const VariableDefinition = preload("res://addons/block_code/code_generation/variable_definition.gd")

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
	var nodes = _nodes_from_items(match_result.items, definitions_by_name)
	if nodes == null:
		result.status = STATUS_ERROR
		result.errors = [{
			"code": "conversion_error",
			"message": "Matched result could not be converted to a block node.",
		}]
		result.nodes = []
		return result
	root.children = nodes
	result.nodes = nodes.duplicate()
	result.ast = ast
	result.ast.root = root
	result.status = STATUS_OK
	return result


static func _nodes_from_items(items: Array, definitions_by_name: Dictionary) -> Variant:
	var nodes: Array[BlockAST.ASTNode] = []
	var pending_blank_source := ""
	for item in items:
		if _is_blank_only_raw(item):
			var blank_source := _strip_item_indent(
				str(item.source), str(item.indent_text)
			)
			if not nodes.is_empty() and RawCode.is_raw_code_definition(nodes[nodes.size() - 1].data):
				nodes[nodes.size() - 1].raw_code += blank_source
			else:
				pending_blank_source += blank_source
			continue
		var node := _item_node(item, definitions_by_name)
		if node == null:
			return null
		if not pending_blank_source.is_empty():
			if RawCode.is_raw_code_definition(node.data):
				node.raw_code = pending_blank_source + str(node.raw_code)
			pending_blank_source = ""
		nodes.append(node)
		if item.is_matched() and not item.is_compound:
			for comment_text in item.inline_comments:
				nodes.append(_raw_comment_node(comment_text))
	return nodes


static func _is_blank_only_raw(item) -> bool:
	return item != null and item.is_raw() and str(item.source).strip_edges().is_empty()


static func _raw_comment_node(comment_text) -> BlockAST.ASTNode:
	var comment_node := BlockAST.ASTNode.new()
	comment_node.data = RawCode.get_definition()
	comment_node.raw_code = str(comment_text)
	return comment_node


static func _strip_item_indent(source: String, indent: String) -> String:
	if indent.is_empty() or source.is_empty():
		return source
	var result := ""
	var index := 0
	var length := source.length()
	while index < length:
		var line_start := index
		while index < length and source[index] != "\r" and source[index] != "\n":
			index += 1
		var content := source.substr(line_start, index - line_start)
		var line_ending := ""
		if index < length:
			if source[index] == "\r":
				if index + 1 < length and source[index + 1] == "\n":
					line_ending = "\r\n"
					index += 2
				else:
					line_ending = "\r"
					index += 1
			else:
				line_ending = "\n"
				index += 1
		if content.begins_with(indent):
			content = content.substr(indent.length())
		elif content.strip_edges().is_empty():
			content = content.substr(mini(content.length(), indent.length()))
		result += content + line_ending
	return result


static func _item_node(item, definitions_by_name: Dictionary) -> BlockAST.ASTNode:
	if item.is_raw():
		var raw_node := BlockAST.ASTNode.new()
		raw_node.data = item.raw_definition
		raw_node.raw_code = _strip_item_indent(str(item.source), str(item.indent_text))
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
	var children = _nodes_from_items(item.children, definitions_by_name)
	if children == null:
		return null
	if item.is_compound and not item.inline_comments.is_empty():
		var compound_children: Array[BlockAST.ASTNode] = []
		for comment_text in item.inline_comments:
			compound_children.append(_raw_comment_node(comment_text))
		compound_children.append_array(children)
		node.children = compound_children
	else:
		node.children = children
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
		var numeric_source := _normalized_numeric_source(source)
		if numeric_source.contains(".") or numeric_source.contains("e") or numeric_source.contains("E"):
			return float(numeric_source)
		return int(numeric_source)
	if token_type == "identifier":
		if source == "true" or source == "false":
			return source == "true"
	return source


static func _normalized_numeric_source(source: String) -> String:
	var result := ""
	for index in range(source.length()):
		var character := source[index]
		if (
			character == " "
			or character == "\t"
			or character == "\n"
			or character == "\r"
			or character == "\f"
			or character == "\\"
		):
			continue
		result += character
	return result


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
	var managed := Catalog._managed_variables(context)
	if not managed.is_empty():
		var variable_definitions: Array[VariableDefinition] = []
		for variable_name in managed:
			var type_id := int(managed[variable_name])
			if Catalog._type_name(type_id).is_empty():
				continue
			variable_definitions.append(
				VariableDefinition.new(str(variable_name), type_id)
			)
		for definition in BlocksCatalog.get_variable_block_definitions(variable_definitions):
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
