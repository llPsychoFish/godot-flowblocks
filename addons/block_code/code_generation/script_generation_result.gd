extends RefCounted

var source: String = ""
var body: String = ""
var extends_target: String = ""
var declared_variables: Array[String] = []
var declared_methods: Array[String] = []
var lifecycle_wrappers: Array[String] = []
var format_version: int = 2
var signal_hooks: Dictionary = {}
var errors: Array = []


func has_errors() -> bool:
	return not errors.is_empty()
