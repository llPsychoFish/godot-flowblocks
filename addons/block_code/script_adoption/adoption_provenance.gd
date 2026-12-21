extends Resource
class_name AdoptionProvenance

## Provenance metadata for a copy-on-adopt script ownership chain.
##
## This resource records why an adopted base copy and generated ownership
## script exist. It does not perform extraction or runtime dispatch. Selected
## functions are stored as pending intent until a later adoption phase moves
## their bodies.

const SCHEMA_VERSION := 1
const STATE_OWNERSHIP_READY := "ownership_ready"

@export var schema_version: int = SCHEMA_VERSION
@export var state: String = ""
@export var original_script_path: String = ""
@export var original_script_sha256: String = ""
@export var adopted_base_path: String = ""
@export var adopted_base_sha256: String = ""
@export var generated_source_id: String = ""
@export var scene_path: String = ""
@export var node_path: String = ""
@export var selected_functions: Array[String] = []
@export var acknowledged_review_items: Array[String] = []


func duplicate_provenance() -> AdoptionProvenance:
	return duplicate(true)


func has_ownership_ready() -> bool:
	return state == STATE_OWNERSHIP_READY


func is_empty() -> bool:
	return (
		state.is_empty()
		and original_script_path.is_empty()
		and adopted_base_path.is_empty()
		and generated_source_id.is_empty()
	)


func clear_provenance() -> void:
	schema_version = SCHEMA_VERSION
	state = ""
	original_script_path = ""
	original_script_sha256 = ""
	adopted_base_path = ""
	adopted_base_sha256 = ""
	generated_source_id = ""
	scene_path = ""
	node_path = ""
	selected_functions.clear()
	acknowledged_review_items.clear()
