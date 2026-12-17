@tool
extends Block

@onready var _preview_label: Label = %Label

var raw_code: String = "":
	set(value):
		raw_code = value
		if is_node_ready():
			_update_preview()


func _ready() -> void:
	super()
	_update_preview()


func _update_preview() -> void:
	if _preview_label == null:
		return
	if raw_code.is_empty():
		_preview_label.text = "GDScript code"
	else:
		_preview_label.text = raw_code


func _on_drag_drop_area_drag_started(offset: Vector2) -> void:
	_drag_started(offset)


func _update_template_editor() -> void:
	pass


func set_parameter_values(_raw_values: Dictionary) -> void:
	pass


func set_parameter_values_on_ready(_raw_values: Dictionary) -> void:
	pass


func get_parameter_values() -> Dictionary:
	return {}


func set_raw_code(value: String) -> void:
	raw_code = value


func get_raw_code() -> String:
	return raw_code


func _copy_block_data_to(new_block: Block) -> void:
	if new_block.has_method("set_raw_code"):
		new_block.set_raw_code(raw_code)


static func get_block_class():
	return "RawCodeBlock"


static func get_scene_path():
	return "res://addons/block_code/ui/blocks/raw_code_block/raw_code_block.tscn"
