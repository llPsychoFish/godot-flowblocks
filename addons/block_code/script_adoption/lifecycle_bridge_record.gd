extends Resource
class_name LifecycleBridgeRecord

## Explicit ownership metadata for a lifecycle super bridge inserted into the
## adopted base script B by Phase 4E-A-4 extraction.
##
## The record is stored in AdoptionProvenance.managed_bridges. It captures the
## exact definition bytes and hash so later cleanup can remove only bridges
## that are still byte-for-byte identical to what extraction inserted.

const KIND_STATEMENT := "statement"
const KIND_EXPRESSION := "expression"

@export var name: String = ""
@export var target_method: String = ""
@export var bridge_kind: String = ""
@export var source_function: String = ""
@export var dependent_functions: Array[String] = []
@export var parameters: Array[String] = []
@export var arguments: String = ""
@export var argument_count: int = 0
@export var definition: String = ""
@export var definition_sha256: String = ""
@export var super_call: String = ""
@export var source_call: String = ""
@export var source_start_offset: int = 0
@export var source_end_offset: int = 0
@export var line: int = 0
@export var column: int = 0
@export var owner_base_path: String = ""
@export var owner_base_sha256_before: String = ""


func duplicate_record():
	var copy = get_script().new()
	copy.name = name
	copy.target_method = target_method
	copy.bridge_kind = bridge_kind
	copy.source_function = source_function
	copy.dependent_functions.assign(dependent_functions)
	copy.parameters.assign(parameters)
	copy.arguments = arguments
	copy.argument_count = argument_count
	copy.definition = definition
	copy.definition_sha256 = definition_sha256
	copy.super_call = super_call
	copy.source_call = source_call
	copy.source_start_offset = source_start_offset
	copy.source_end_offset = source_end_offset
	copy.line = line
	copy.column = column
	copy.owner_base_path = owner_base_path
	copy.owner_base_sha256_before = owner_base_sha256_before
	return copy


func to_dict() -> Dictionary:
	return {
		"name": name,
		"target_method": target_method,
		"bridge_kind": bridge_kind,
		"source_function": source_function,
		"dependent_functions": dependent_functions.duplicate(),
		"parameters": parameters.duplicate(),
		"arguments": arguments,
		"argument_count": argument_count,
		"definition": definition,
		"definition_sha256": definition_sha256,
		"super_call": super_call,
		"source_call": source_call,
		"source_start_offset": source_start_offset,
		"source_end_offset": source_end_offset,
		"line": line,
		"column": column,
		"owner_base_path": owner_base_path,
		"owner_base_sha256_before": owner_base_sha256_before,
	}


func is_empty() -> bool:
	return (
		name.is_empty()
		and target_method.is_empty()
		and bridge_kind.is_empty()
		and definition.is_empty()
	)
