@tool
@icon("res://addons/block_code/block_code_node/block_code_node.svg")
class_name BlockCode
extends Node

const TxUtils := preload("res://addons/block_code/translation/utils.gd")
const ScriptInheritancePlanner := preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const ScriptCoexistenceApplier := preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const Identity := preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")

@export var block_script: BlockScriptSerialization = null:
	set = _set_block_script

var _v2_driver_active := false


func _init():
	TxUtils.set_block_translation_domain(self)
	# BlockCode only processes when it is driving v2 generated hooks.
	set_process(false)
	set_physics_process(false)


func _ready():
	if Engine.is_editor_hint():
		return

	_update_parent_script()

	# Mirror the target's process mode and process priority so blocks run under
	# the same conditions and in the same ordering as the target itself.
	var parent: Node = get_parent()
	if parent != null:
		process_mode = parent.process_mode
		process_priority = parent.process_priority
		_setup_v2_runtime(parent)


func _setup_v2_runtime(parent: Node) -> void:
	_v2_driver_active = false
	if not _is_v2_generated_chain(parent.get_script()):
		set_process(false)
		set_physics_process(false)
		return
	_v2_driver_active = true
	if parent.has_method("_flowblocks_connect_signals"):
		parent.call("_flowblocks_connect_signals")
	var has_process_hook := parent.has_method("_process_blocks")
	var has_physics_hook := parent.has_method("_physics_process_blocks")
	# D6-011: Godot reports is_processing() false for a node without a
	# _process method until set_process(true) is called. Enable the target's
	# flag only when the user's script has no lifecycle method to control it;
	# a handwritten set_process(false) in the user's _ready() still wins.
	if has_process_hook:
		if not parent.has_method("_process"):
			parent.set_process(true)
		set_process(true)
	if has_physics_hook:
		if not parent.has_method("_physics_process"):
			parent.set_physics_process(true)
		set_physics_process(true)
	if parent.has_method("_ready_blocks"):
		# Deferred so the user's handwritten _ready() still runs first.
		parent.call_deferred("_ready_blocks")


func _process(delta):
	if not _v2_driver_active:
		return
	var parent: Node = get_parent()
	if parent == null or not is_instance_valid(parent):
		return
	if parent.is_processing() and parent.has_method("_process_blocks"):
		parent.call("_process_blocks", delta)


func _physics_process(delta):
	if not _v2_driver_active:
		return
	var parent: Node = get_parent()
	if parent == null or not is_instance_valid(parent):
		return
	if parent.is_physics_processing() and parent.has_method("_physics_process_blocks"):
		parent.call("_physics_process_blocks", delta)


func _is_v2_generated_chain(script) -> bool:
	var generated = Identity.top_generated_script(script)
	if generated == null:
		return false
	var parsed: Dictionary = Identity.parse_header(generated.get_source_code())
	return bool(parsed.get("valid", false)) and bool(parsed.get("supported", false)) and int(parsed.get("version", 0)) == 2


func _get_custom_or_native_class(node: Node):
	if node.has_method("get_custom_class"):
		return node.get_custom_class()
	return node.get_class()


func _enter_tree():
	if not Engine.is_editor_hint():
		return

	# Create script
	if block_script == null:
		var new_block_script: BlockScriptSerialization = load("res://addons/block_code/serialization/default_block_script.tres").duplicate(true)
		new_block_script.script_inherits = _get_custom_or_native_class(get_parent())
		new_block_script.generated_script = new_block_script.generated_script.replace("INHERIT_DEFAULT", new_block_script.script_inherits)
		block_script = new_block_script


func _set_block_script(value):
	if value == null:
		# Wipe out the bidirectional link between this block code node and the
		# block script
		if block_script:
			block_script.block_code_node = null
	else:
		value.block_code_node = self
	block_script = value


func _update_parent_script():
	if Engine.is_editor_hint():
		push_error("Updating the parent script must happen in game.")
		return
	if block_script == null:
		push_error("BlockCode has no block script to apply.")
		return
	if ScriptInheritancePlanner.is_legacy(block_script):
		_legacy_update_parent_script()
		return
	var result: Dictionary = ScriptCoexistenceApplier.apply_runtime(self)
	if not bool(result.get("ok", false)):
		push_error(
			"FlowBlocks runtime apply failed: %s" % str(result.get("error_text", "unknown error"))
		)


func apply_coexistence_transaction(state: Dictionary, fallback_state: Dictionary = {}) -> bool:
	var result: Dictionary = ScriptCoexistenceApplier.apply_editor_transaction_state(
		state, fallback_state
	)
	set_meta(&"_flowblocks_last_transaction_result", result)
	var ok := bool(result.get("ok", false))
	if not ok:
		push_error(
			"FlowBlocks undo/redo transaction failed: %s"
			% str(result.get("error", "unknown error"))
		)
	return ok


func _legacy_update_parent_script():
	if Engine.is_editor_hint():
		push_error("Updating the parent script must happen in game.")
		return

	var parent: Node = get_parent()
	var script := GDScript.new()
	script.set_source_code(block_script.generated_script)
	script.reload()

	# Persist export script variables (like SimpleCharacter exported texture)
	var persist_properties = {}
	var old_property_list = parent.get_property_list()
	for property in old_property_list:
		if property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			persist_properties[property.name] = parent.get(property.name)

	parent.set_script(script)
	# FlowBlocks never forces the processing flag on. It reads/observes the
	# flag but never writes a value the user's code may have set, so a
	# handwritten set_process(false) in the user's _ready keeps blocks off
	# and re-enabling processing resumes them.

	# Set persisted script variables in new script
	for property_name in persist_properties:
		parent.set(property_name, persist_properties.get(property_name))

	# Run simple setup after node is ready
	if parent.has_method("simple_setup"):
		parent.call_deferred("simple_setup")


func _get_configuration_warnings():
	var warnings = []
	if self.owner == null:
		warnings.append("A BlockCode must not be a root node.")
	var parent_node: Node = get_parent()
	if parent_node == null:
		return warnings
	if parent_node is BlockCode:
		warnings.append("The parent must not be a BlockCode.")
	var plan: Dictionary = ScriptInheritancePlanner.plan_for_node(
		parent_node, block_script, _get_scene_path_for_plan()
	)
	var has_safe_existing_script_mode := false
	if bool(plan.get("ok", false)):
		var plan_mode: int = int(plan.get("mode", ScriptInheritancePlanner.Mode.LEGACY))
		has_safe_existing_script_mode = (
			plan_mode == ScriptInheritancePlanner.Mode.DIRECT
			or plan_mode == ScriptInheritancePlanner.Mode.VISUAL_ON_TOP
			or plan_mode == ScriptInheritancePlanner.Mode.USER_EXTENDS_GENERATED
		)
	if parent_node.script and not has_safe_existing_script_mode:
		var parent_script_name: StringName = parent_node.script.get_global_name()
		if not (parent_script_name and block_script and parent_script_name == block_script.script_inherits):
			warnings.append("This BlockCode will override the existing script in the parent node.")
	if parent_node.find_children("*", "BlockCode", false).size() > 1:
		warnings.append("The parent should only contain one BlockCode.")
	if block_script and _get_custom_or_native_class(parent_node) != block_script.script_inherits:
		var warning = "The parent is not a %s. Create a new BlockCode node and reattach." % block_script.script_inherits
		warnings.append(warning)
	for plan_warning in plan.get("warnings", []):
		if not warnings.has(plan_warning):
			warnings.append(plan_warning)
	for plan_error in plan.get("errors", []):
		if not warnings.has(plan_error):
			warnings.append(plan_error)
	return warnings


func _get_scene_path_for_plan() -> String:
	var root: Node = self
	while root != null:
		if not root.scene_file_path.is_empty():
			return root.scene_file_path
		if root.owner == null:
			break
		root = root.owner
	return ""
