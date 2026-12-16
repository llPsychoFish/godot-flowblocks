extends RefCounted

var extends_target: String = ""
var extends_target_is_path: bool = false
var base_method_names: Array[String] = []
var signal_signatures: Dictionary = {}
var source_id: String = ""


func _init(
	p_extends_target: String = "",
	p_extends_target_is_path: bool = false,
	p_base_method_names: Array[String] = [],
	p_signal_signatures: Dictionary = {},
	p_source_id: String = "",
):
	extends_target = p_extends_target
	extends_target_is_path = p_extends_target_is_path
	base_method_names = p_base_method_names
	signal_signatures = p_signal_signatures
	source_id = p_source_id
