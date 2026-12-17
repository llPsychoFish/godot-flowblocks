@tool
class_name PreservedCodeRegion
extends Resource
## A top-level unmanaged code region kept across block edits.

@export var source: String = ""
@export var previous_section_id: String = ""
@export var next_section_id: String = ""
@export var order: int = 0


func _init(
	p_source: String = "",
	p_previous_section_id: String = "",
	p_next_section_id: String = "",
	p_order: int = 0
) -> void:
	source = p_source
	previous_section_id = p_previous_section_id
	next_section_id = p_next_section_id
	order = p_order


func duplicate_region():
	return duplicate(true)
