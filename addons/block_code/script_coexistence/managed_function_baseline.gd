@tool
extends Resource
class_name ManagedFunctionBaseline

## A baseline snapshot of a single managed function's source text.
##
## Used for three-way change detection: comparing the last synchronized
## version of a managed function against its current GDScript source and the
## current visual graph.

@export var function_name: String = ""
@export var section_id: String = ""
@export var source: String = ""
@export var body_hash: String = ""
@export var order: int = 0

func _init(
	p_function_name: String = "",
	p_section_id: String = "",
	p_source: String = "",
	p_body_hash: String = "",
	p_order: int = 0,
) -> void:
	function_name = p_function_name
	section_id = p_section_id
	source = p_source
	body_hash = p_body_hash
	order = p_order

func duplicate_baseline() -> ManagedFunctionBaseline:
	return duplicate(true)
