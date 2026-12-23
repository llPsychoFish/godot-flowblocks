extends Object

const Types = preload("res://addons/block_code/types/types.gd")
const ASTList = preload("res://addons/block_code/code_generation/ast_list.gd")
const BlockAST = preload("res://addons/block_code/code_generation/block_ast.gd")
const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const ScriptGenerationContext = preload("res://addons/block_code/code_generation/script_generation_context.gd")
const ScriptGenerationResult = preload("res://addons/block_code/code_generation/script_generation_result.gd")
const ScriptSectionLayout = preload("res://addons/block_code/script_sync/script_section_layout.gd")


static func generate_script(ast_list: ASTList, block_script: BlockScriptSerialization) -> String:
	var entry_asts: Array[BlockAST] = ast_list.get_top_level_nodes_of_type(Types.BlockType.ENTRY)

	var init_ast := BlockAST.new()
	init_ast.root = BlockAST.ASTNode.new()
	init_ast.root.data = BlockDefinition.new()
	init_ast.root.data.type = Types.BlockType.ENTRY
	init_ast.root.data.code_template = "func _init():"

	var combined_entry_asts = {}

	# Combine entry asts with same root statement
	for entry_ast in entry_asts:
		var statement = entry_ast.root.get_code(0)
		if not statement in combined_entry_asts:
			var new_ast := BlockAST.new()
			var root = BlockAST.ASTNode.new()
			root.data = entry_ast.root.data
			root.arguments = entry_ast.root.arguments
			root.children = entry_ast.root.children.duplicate()
			new_ast.root = root
			combined_entry_asts[statement] = new_ast
		else:
			combined_entry_asts[statement].root.children.append_array(entry_ast.root.children)

	# Connect signals on _init
	for entry_statement in combined_entry_asts:
		var entry_ast: BlockAST = combined_entry_asts[entry_statement]
		var signal_name = entry_ast.root.data.signal_name
		if signal_name != "":
			var signal_node := BlockAST.ASTNode.new()
			signal_node.data = BlockDefinition.new()
			signal_node.data.code_template = "{0}.connect(_on_{0})".format([signal_name])
			init_ast.root.children.append(signal_node)

	# Generate script extends statement
	var script := "extends %s\n\n" % block_script.script_inherits

	# Generate variables
	for variable in block_script.variables:
		script += "var %s: %s\n\n" % [variable.var_name, type_string(variable.var_type)]

	script += "\n"

	# Generate _init
	if not init_ast.root.children.is_empty():
		script += init_ast.get_code() + "\n"

	# Generate other entry methods
	for entry_statement in combined_entry_asts:
		var entry_ast: BlockAST = combined_entry_asts[entry_statement]
		script += entry_ast.get_code()
		script += "\n"

	return script


static func generate_coexistence_script(
	ast_list: ASTList, block_script: BlockScriptSerialization, context, format_version: int = 0
) -> ScriptGenerationResult:
	var result := ScriptGenerationResult.new()
	result.extends_target = str(context.extends_target)
	var selected_format := format_version
	if selected_format == 0:
		selected_format = 1 if result.extends_target.ends_with(Identity.ADOPTED_BASE_SUFFIX) else Identity.FORMAT_VERSION
	result.format_version = selected_format
	if result.extends_target.is_empty():
		result.errors.append(
			_error(
				"semantic_extends",
				"missing_extends_target",
				"The generated script has no extends target.",
				""
			)
		)
		return result

	var base_methods := {}
	for method_name in context.base_method_names:
		base_methods[str(method_name)] = true

	var ready_children: Array = []
	var process_children: Array = []
	var physics_children: Array = []
	var signal_children := {}
	var custom_methods: Array = []
	var custom_by_name := {}
	var has_ready := false
	var has_process := false
	var has_physics := false

	var entry_asts: Array[BlockAST] = ast_list.get_top_level_nodes_of_type(Types.BlockType.ENTRY)
	for entry_ast in entry_asts:
		var root = entry_ast.root
		if root == null or root.data == null:
			continue
		var signal_name := str(root.data.get("signal_name"))
		if not signal_name.is_empty():
			if not signal_children.has(signal_name):
				signal_children[signal_name] = []
			signal_children[signal_name].append_array(root.children)
			continue
		var root_code := BlockAST.format_code_template(root.data.code_template, root.arguments)
		if root_code.begins_with("func _ready(") or str(root.data.name) == "ready":
			has_ready = true
			ready_children.append_array(root.children)
		elif root_code.begins_with("func _process(") or str(root.data.name) == "process":
			has_process = true
			process_children.append_array(root.children)
		elif root_code.begins_with("func _physics_process(") or str(root.data.name) == "physics_process":
			has_physics = true
			physics_children.append_array(root.children)
		else:
			var method_name := _extract_function_name(root_code)
			var method_header := root_code
			if str(root.data.name) == "define_method":
				method_name = _raw_method_name(root.arguments.get("method_name", ""))
				method_header = "func %s():" % method_name
			if method_name.is_empty():
				result.errors.append(
					_error(
						"semantic",
						"unsupported_entry",
						"Unsupported entry block: %s" % root_code,
						str(root.data.name)
					)
				)
				continue
			if not custom_by_name.has(method_name):
				var method_entry := {
					"name": method_name,
					"header": method_header,
					"children": [],
				}
				custom_by_name[method_name] = method_entry
				custom_methods.append(method_entry)
			custom_by_name[method_name]["children"].append_array(root.children)

	var signal_hooks := {}
	var sorted_signals: Array = signal_children.keys()
	sorted_signals.sort()
	for signal_name in sorted_signals:
		if not context.signal_signatures.has(signal_name):
			result.errors.append(
				_error(
					"semantic_signal",
					"missing_signal",
					"%s has no signal '%s'." % [result.extends_target, signal_name],
					signal_name
				)
			)
			continue
		var args: Array = context.signal_signatures[signal_name]
		signal_hooks[signal_name] = args
		result.signal_hooks[signal_name] = args

	if not result.errors.is_empty():
		return result

	BlockAST.IDHandler.reset()
	var sections: Array = []
	var extends_text := ""
	if bool(context.extends_target_is_path):
		extends_text = "extends \"%s\"" % result.extends_target
	else:
		extends_text = "extends %s" % result.extends_target
	sections.append({"id": ScriptSectionLayout.EXTENDS_SECTION, "text": extends_text})

	for variable in block_script.variables:
		var variable_name := str(variable.var_name)
		result.declared_variables.append(variable_name)
		sections.append({
			"id": ScriptSectionLayout.variable_section_id(variable_name),
			"text": "var %s: %s" % [variable_name, type_string(variable.var_type)],
		})

	if result.format_version >= 2:
		if has_ready:
			result.declared_methods.append("_ready_blocks")
			var ready_body := _user_hook_dispatch("_flowblocks_on_ready", "")
			ready_body = _append_children(ready_body, ready_children)
			sections.append({
				"id": ScriptSectionLayout.hook_section_id("_ready_blocks"),
				"text": _function_section("func _ready_blocks() -> void:", ready_body),
			})
		if has_process:
			result.declared_methods.append("_process_blocks")
			var process_body := _user_hook_dispatch("_flowblocks_on_process", "delta")
			process_body = _append_children(process_body, process_children)
			sections.append({
				"id": ScriptSectionLayout.hook_section_id("_process_blocks"),
				"text": _function_section("func _process_blocks(delta) -> void:", process_body),
			})
		if has_physics:
			result.declared_methods.append("_physics_process_blocks")
			var physics_body := _user_hook_dispatch("_flowblocks_on_physics_process", "delta")
			physics_body = _append_children(physics_body, physics_children)
			sections.append({
				"id": ScriptSectionLayout.hook_section_id("_physics_process_blocks"),
				"text": _function_section(
					"func _physics_process_blocks(delta) -> void:", physics_body
				),
			})
	else:
		if has_ready or not signal_hooks.is_empty():
			result.lifecycle_wrappers.append("_ready")
			var ready_body := ""
			if base_methods.has("_ready"):
				ready_body += "\t%s\n" % Identity.generated_super_call("_ready", "")
			if not signal_hooks.is_empty():
				ready_body += "\t_flowblocks_connect_signals()\n"
			if has_ready:
				ready_body += "\t_flowblocks_on_ready()\n"
			sections.append({
				"id": ScriptSectionLayout.wrapper_section_id("_ready"),
				"text": _function_section("func _ready() -> void:", ready_body),
			})

		if has_process:
			result.lifecycle_wrappers.append("_process")
			var process_body := ""
			if base_methods.has("_process"):
				process_body += "\t%s\n" % Identity.generated_super_call("_process", "delta")
			process_body += "\t_flowblocks_on_process(delta)\n"
			sections.append({
				"id": ScriptSectionLayout.wrapper_section_id("_process"),
				"text": _function_section("func _process(delta) -> void:", process_body),
			})

		if has_physics:
			result.lifecycle_wrappers.append("_physics_process")
			var physics_body := ""
			if base_methods.has("_physics_process"):
				physics_body += "\t%s\n" % Identity.generated_super_call("_physics_process", "delta")
			physics_body += "\t_flowblocks_on_physics_process(delta)\n"
			sections.append({
				"id": ScriptSectionLayout.wrapper_section_id("_physics_process"),
				"text": _function_section("func _physics_process(delta) -> void:", physics_body),
			})

	if not signal_hooks.is_empty():
		result.declared_methods.append("_flowblocks_connect_signals")
		var connect_body := ""
		for signal_name in sorted_signals:
			if not signal_hooks.has(signal_name):
				continue
			var hook_name := "_%s_blocks" % signal_name
			connect_body += "\tif has_signal(\"%s\") and not is_connected(\"%s\", %s):\n" % [
				signal_name, signal_name, hook_name
			]
			connect_body += "\t\tconnect(\"%s\", %s)\n" % [signal_name, hook_name]
		sections.append({
			"id": ScriptSectionLayout.SIGNAL_SETUP_SECTION,
			"text": _function_section("func _flowblocks_connect_signals() -> void:", connect_body),
		})

	if result.format_version == 1:
		if has_ready:
			result.declared_methods.append("_flowblocks_on_ready")
			var ready_super := ""
			if base_methods.has("_flowblocks_on_ready"):
				ready_super = Identity.generated_super_call("_flowblocks_on_ready", "")
			sections.append({
				"id": ScriptSectionLayout.hook_section_id("_flowblocks_on_ready"),
				"text": _function_section(
					"func _flowblocks_on_ready() -> void:",
					_hook_body(ready_children, ready_super)
				),
			})

		if has_process:
			result.declared_methods.append("_flowblocks_on_process")
			var process_super := ""
			if base_methods.has("_flowblocks_on_process"):
				process_super = Identity.generated_super_call("_flowblocks_on_process", "delta")
			sections.append({
				"id": ScriptSectionLayout.hook_section_id("_flowblocks_on_process"),
				"text": _function_section(
					"func _flowblocks_on_process(delta) -> void:",
					_hook_body(process_children, process_super)
				),
			})

		if has_physics:
			result.declared_methods.append("_flowblocks_on_physics_process")
			var physics_super := ""
			if base_methods.has("_flowblocks_on_physics_process"):
				physics_super = Identity.generated_super_call("_flowblocks_on_physics_process", "delta")
			sections.append({
				"id": ScriptSectionLayout.hook_section_id("_flowblocks_on_physics_process"),
				"text": _function_section(
					"func _flowblocks_on_physics_process(delta) -> void:",
					_hook_body(physics_children, physics_super)
				),
			})

	for signal_name in sorted_signals:
		if not signal_hooks.has(signal_name):
			continue
		var args: Array = signal_hooks[signal_name]
		var args_declaration := _format_arguments_declaration(args)
		var hook_name := "_%s_blocks" % signal_name
		var user_hook_name := "_flowblocks_on_%s" % signal_name
		result.declared_methods.append(hook_name)
		# Call the user's base hook through has_method()/call() so the engine
		# handles signal arity and the generated method compiles whatever the
		# base defines, even when the user adds the hook later.
		var call_args := _format_arguments_names(args)
		var header := "func %s(%s) -> void:" % [hook_name, args_declaration]
		var hook_body := _user_hook_dispatch(user_hook_name, call_args)
		for child in signal_children[signal_name]:
			hook_body += child.get_code(1)
		if hook_body.is_empty():
			hook_body = "\tpass\n"
		sections.append({
			"id": ScriptSectionLayout.hook_section_id(hook_name),
			"text": _function_section(header, hook_body),
		})

	for method_entry in custom_methods:
		var method_name := str(method_entry["name"])
		result.declared_methods.append(method_name)
		var header := str(method_entry["header"])
		sections.append({
			"id": ScriptSectionLayout.method_section_id(method_name),
			"text": _function_section(header, _hook_body(method_entry["children"], "")),
		})

	var preserved_regions = block_script.get("preserved_regions")
	if preserved_regions == null:
		preserved_regions = []
	var body := ScriptSectionLayout.merge_sections(sections, preserved_regions)
	if not body.is_empty():
		body += "\n\n"
	result.body = body
	if not str(context.source_id).is_empty():
		result.source = Identity.make_source(body, context.source_id, result.format_version)
	else:
		result.source = body
	return result


static func _function(header: String, body: String) -> String:
	if not header.ends_with(":"):
		header += ":"
	return "%s\n%s\n" % [header, body]


static func _function_section(header: String, body: String) -> String:
	if not header.ends_with(":"):
		header += ":"
	var trimmed_body := ScriptSectionLayout.remove_one_terminal_line_ending(body)
	if trimmed_body.is_empty():
		return header
	return "%s\n%s" % [header, trimmed_body]


static func _user_hook_dispatch(user_hook_name: String, call_args: String) -> String:
	var call_line := "\t\tcall(\"%s\")\n" % user_hook_name
	if not call_args.is_empty():
		call_line = "\t\tcall(\"%s\", %s)\n" % [user_hook_name, call_args]
	return "\tif has_method(\"%s\"):\n%s" % [user_hook_name, call_line]


static func _append_children(body: String, children: Array) -> String:
	for child in children:
		body += child.get_code(1)
	if body.is_empty():
		body = "\tpass\n"
	return body


static func _hook_body(children: Array, super_call: String) -> String:
	var body := ""
	if not super_call.is_empty():
		body += "\t%s\n" % super_call
	if children.is_empty():
		if body.is_empty():
			body = "\tpass\n"
		return body
	for child in children:
		body += child.get_code(1)
	if body.is_empty():
		body = "\tpass\n"
	return body


static func _extract_function_name(code: String) -> String:
	var stripped := code.strip_edges()
	if not stripped.begins_with("func "):
		return ""
	var rest := stripped.substr(5)
	var paren := rest.find("(")
	if paren <= 0:
		return ""
	return rest.substr(0, paren).strip_edges()


static func _raw_method_name(value) -> String:
	var raw := str(value).strip_edges()
	if raw.length() >= 2 and (
		(raw.begins_with("\"") and raw.ends_with("\""))
		or (raw.begins_with("'") and raw.ends_with("'"))
	):
		raw = raw.substr(1, raw.length() - 2)
	return raw


static func _format_arguments_declaration(args: Array) -> String:
	var parts: Array[String] = []
	for index in range(args.size()):
		var arg_data = args[index]
		var arg_name := "arg%d" % index
		var arg_type := ""
		if arg_data is Dictionary:
			arg_name = str(arg_data.get("name", arg_name))
			if arg_name.is_empty():
				arg_name = "arg%d" % index
			arg_type = str(arg_data.get("type", ""))
		if arg_type.is_empty():
			parts.append(arg_name)
		else:
			parts.append("%s: %s" % [arg_name, arg_type])
	return ", ".join(parts)


static func _format_arguments_names(args: Array) -> String:
	var names: Array[String] = []
	for index in range(args.size()):
		var arg_data = args[index]
		var arg_name := "arg%d" % index
		if arg_data is Dictionary:
			arg_name = str(arg_data.get("name", arg_name))
			if arg_name.is_empty():
				arg_name = "arg%d" % index
		names.append(arg_name)
	return ", ".join(names)


static func _error(category: String, code: String, message: String, symbol: String) -> Dictionary:
	return {
		"category": category,
		"code": code,
		"message": message,
		"severity": "error",
		"symbol": symbol,
		"phase": "semantic",
	}
