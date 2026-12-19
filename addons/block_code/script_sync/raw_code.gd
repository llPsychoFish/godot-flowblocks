extends RefCounted
## Helpers for the opaque raw-code block representation.

const BlockDefinition = preload("res://addons/block_code/code_generation/block_definition.gd")
const Types = preload("res://addons/block_code/types/types.gd")

const RAW_CODE_BLOCK_NAME := &"raw_code"

static var _cached_definition: BlockDefinition


static func is_raw_code_name(block_name: String) -> bool:
	return block_name == str(RAW_CODE_BLOCK_NAME)


static func is_raw_code_definition(definition) -> bool:
	return definition != null and str(definition.name) == str(RAW_CODE_BLOCK_NAME)


static func get_definition() -> BlockDefinition:
	if _cached_definition == null:
		var definition := BlockDefinition.new()
		definition.name = RAW_CODE_BLOCK_NAME
		definition.type = Types.BlockType.STATEMENT
		definition.display_template = "GDScript code"
		definition.code_template = ""
		definition.description = "Preserved GDScript code that FlowBlocks cannot edit yet."
		definition.defaults = {}
		_cached_definition = definition
	return _cached_definition


static func indent_source(source: String, depth: int) -> String:
	if source.is_empty():
		return ""
	var prefix := "\t".repeat(maxi(depth, 0))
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
		if not content.is_empty():
			result += prefix + content
		result += line_ending
	return result
