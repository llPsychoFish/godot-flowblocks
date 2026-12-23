extends Resource
class_name AdoptionProvenance

## Provenance metadata for a copy-on-adopt script ownership chain.
##
## This resource records why an adopted base copy and generated ownership
## script exist. It does not perform extraction or runtime dispatch. Selected
## functions are stored as pending intent until a later adoption phase moves
## their bodies. Managed super bridges inserted into the adopted base are
## recorded explicitly as LifecycleBridgeRecord entries.

const LifecycleBridgeRecord = preload("res://addons/block_code/script_adoption/lifecycle_bridge_record.gd")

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
@export var managed_bridges: Array[LifecycleBridgeRecord] = []


func duplicate_provenance() -> AdoptionProvenance:
	var copy: AdoptionProvenance = duplicate(true)
	copy.managed_bridges.clear()
	for record in managed_bridges:
		if record != null:
			copy.managed_bridges.append(record.duplicate_record())
	return copy


func has_managed_bridges() -> bool:
	return not managed_bridges.is_empty()


func get_managed_bridge_names() -> Array[String]:
	var names: Array[String] = []
	for record in managed_bridges:
		if record == null:
			continue
		var bridge_name := str(record.get("name"))
		if not bridge_name.is_empty() and not names.has(bridge_name):
			names.append(bridge_name)
	return names


func get_managed_bridge(bridge_name: String) -> LifecycleBridgeRecord:
	for record in managed_bridges:
		if record != null and str(record.get("name")) == bridge_name:
			return record
	return null


func add_managed_bridge(record: LifecycleBridgeRecord) -> bool:
	if record == null or str(record.name).is_empty():
		return false
	for existing in managed_bridges:
		if existing != null and str(existing.name) == record.name:
			return false
	managed_bridges.append(record)
	return true


func replace_managed_bridges(records: Array) -> void:
	managed_bridges.clear()
	for record in records:
		if record is LifecycleBridgeRecord:
			managed_bridges.append(record)


func clear_managed_bridges() -> void:
	managed_bridges.clear()


func has_ownership_ready() -> bool:
	return state == STATE_OWNERSHIP_READY


func is_empty() -> bool:
	return (
		state.is_empty()
		and original_script_path.is_empty()
		and adopted_base_path.is_empty()
		and generated_source_id.is_empty()
		and managed_bridges.is_empty()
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
	managed_bridges.clear()
