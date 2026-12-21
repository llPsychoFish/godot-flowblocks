extends RefCounted
class_name ScriptAdoptionSelection

## Phase 4E-A-2 explicit selection model for adoption preflight results.
##
## This model only records which lifecycle functions the user selected and
## produces a read-only report. It never copies scripts, changes attachments,
## rewrites functions, writes files, or modifies serialization.
##
## Selection rules:
##   eligible        - selectable by default, but not selected automatically
##   review_required - selectable only after explicit review acknowledgement
##   preserved       - not selectable
##   blocked         - not selectable

const Preflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")

const REPORT_STAGE_SELECTION := "selection"
const REPORT_STAGE_SELECTION_CONFIRMED := "selection_confirmed"
const ADOPTION_STATUS_NOT_APPLIED := "not_applied"

var _preflight: Dictionary = {}
var _entries: Array = []
var _entry_by_name: Dictionary = {}
var _confirmed: bool = false


## Resets the selection session for a preflight result.
func setup(preflight_result: Dictionary) -> void:
	_preflight = preflight_result.duplicate(true) if preflight_result != null else {}
	_entries = []
	_entry_by_name = {}
	_confirmed = false
	if not bool(_preflight.get("ok", false)):
		return
	var functions = _preflight.get("functions", [])
	if not (functions is Array):
		return
	for function_entry in functions:
		if not (function_entry is Dictionary):
			continue
		var function_name := str(function_entry.get("name", ""))
		if function_name.is_empty() or _entry_by_name.has(function_name):
			continue
		var classification := str(function_entry.get("classification", ""))
		var entry := {
			"name": function_name,
			"kind": str(function_entry.get("kind", "")),
			"classification": classification,
			"selectable_by_default": classification == Preflight.CLASS_ELIGIBLE,
			"review_required": classification == Preflight.CLASS_REVIEW_REQUIRED,
			"review_acknowledged": false,
			"selectable": classification == Preflight.CLASS_ELIGIBLE,
			"selected": false,
			"reasons": _duplicate_array(function_entry.get("reasons", [])),
			"warnings": _duplicate_array(function_entry.get("warnings", [])),
			"dispatch": _duplicate_dict(function_entry.get("dispatch", {})),
			"conversion": _duplicate_dict(function_entry.get("conversion", {})),
		}
		_entries.append(entry)
		_entry_by_name[function_name] = entry


func has_function(function_name: String) -> bool:
	return _entry_by_name.has(function_name)


func get_function(function_name: String) -> Dictionary:
	if not _entry_by_name.has(function_name):
		return {}
	return _entry_by_name[function_name].duplicate(true)


func get_functions() -> Array:
	return _entries.duplicate(true)


func get_preflight_result() -> Dictionary:
	return _preflight.duplicate(true)


func can_select(function_name: String) -> bool:
	if not _entry_by_name.has(function_name):
		return false
	var entry: Dictionary = _entry_by_name[function_name]
	var classification := str(entry.get("classification", ""))
	if classification == Preflight.CLASS_ELIGIBLE:
		return true
	if classification == Preflight.CLASS_REVIEW_REQUIRED:
		return bool(entry.get("review_acknowledged", false))
	return false


func is_review_acknowledged(function_name: String) -> bool:
	if not _entry_by_name.has(function_name):
		return false
	var entry: Dictionary = _entry_by_name[function_name]
	return bool(entry.get("review_acknowledged", false))


func get_selected_names() -> Array:
	var names: Array = []
	for entry in _entries:
		if bool(entry.get("selected", false)):
			names.append(str(entry.get("name", "")))
	return names


## Selects or clears one function. Review-required functions need explicit
## acknowledgement first. Blocked and preserved functions cannot be selected.
func select_function(function_name: String, selected: bool = true) -> Dictionary:
	if not _entry_by_name.has(function_name):
		return _selection_error("unknown_function", "No function named '%s' exists in the preflight result." % function_name)
	var entry: Dictionary = _entry_by_name[function_name]
	var classification := str(entry.get("classification", ""))
	if classification == Preflight.CLASS_BLOCKED:
		return _selection_error(
			"function_blocked",
			"Function '%s' is blocked and cannot be selected." % function_name,
			function_name
		)
	if classification == Preflight.CLASS_PRESERVED or not (classification in [
		Preflight.CLASS_ELIGIBLE,
		Preflight.CLASS_REVIEW_REQUIRED,
	]):
		return _selection_error(
			"function_not_selectable",
			"Function '%s' is preserved in the base script and cannot be selected." % function_name,
			function_name
		)
	if classification == Preflight.CLASS_REVIEW_REQUIRED and not bool(entry.get("review_acknowledged", false)):
		return _selection_error(
			"review_not_acknowledged",
			"Function '%s' needs explicit review acknowledgement before selection." % function_name,
			function_name
		)
	if selected and not can_select(function_name):
		return _selection_error(
			"function_not_selectable",
			"Function '%s' is not selectable." % function_name,
			function_name
		)
	entry["selected"] = bool(selected)
	_confirmed = false
	return {
		"ok": true,
		"error_code": "",
		"message": "",
		"function": function_name,
		"classification": classification,
		"selected": bool(selected),
		"review_acknowledged": bool(entry.get("review_acknowledged", false)),
	}


## Acknowledges or clears explicit review for a review_required function.
func acknowledge_review(function_name: String, acknowledged: bool = true) -> Dictionary:
	if not _entry_by_name.has(function_name):
		return _selection_error("unknown_function", "No function named '%s' exists in the preflight result." % function_name)
	var entry: Dictionary = _entry_by_name[function_name]
	var classification := str(entry.get("classification", ""))
	if classification != Preflight.CLASS_REVIEW_REQUIRED:
		return _selection_error(
			"review_not_required",
			"Function '%s' does not need review acknowledgement." % function_name,
			function_name
		)
	entry["review_acknowledged"] = bool(acknowledged)
	entry["selectable"] = bool(acknowledged)
	if not acknowledged:
		entry["selected"] = false
	_confirmed = false
	return {
		"ok": true,
		"error_code": "",
		"message": "",
		"function": function_name,
		"classification": classification,
		"review_acknowledged": bool(acknowledged),
		"selectable": can_select(function_name),
		"selected": bool(entry.get("selected", false)),
	}


func can_confirm() -> bool:
	return bool(_preflight.get("ok", false)) and not get_selected_names().is_empty()


## Records confirmation of the current selection and returns a read-only report.
## Confirmation never applies adoption.
func confirm_selection() -> Dictionary:
	var report := build_report()
	if not bool(_preflight.get("ok", false)):
		return {
			"ok": false,
			"error_code": "preflight_unavailable",
			"message": "Adoption selection is not available for this preflight result.",
			"report": report,
		}
	if get_selected_names().is_empty():
		return {
			"ok": false,
			"error_code": "no_selection",
			"message": "Select at least one eligible or reviewed function before confirming.",
			"report": report,
		}
	_confirmed = true
	report = build_report()
	return {
		"ok": true,
		"error_code": "",
		"message": "Selection confirmed. Adoption is not implemented and no changes were applied.",
		"report": report,
	}


func build_report() -> Dictionary:
	var selected_names: Array = []
	var unselected_names: Array = []
	var eligible_names: Array = []
	var review_required_names: Array = []
	var acknowledged_names: Array = []
	var blocked_names: Array = []
	var preserved_names: Array = []
	for entry in _entries:
		var function_name := str(entry.get("name", ""))
		var classification := str(entry.get("classification", ""))
		if bool(entry.get("selected", false)):
			selected_names.append(function_name)
		elif can_select(function_name):
			unselected_names.append(function_name)
		if classification == Preflight.CLASS_ELIGIBLE:
			eligible_names.append(function_name)
		elif classification == Preflight.CLASS_REVIEW_REQUIRED:
			review_required_names.append(function_name)
			if bool(entry.get("review_acknowledged", false)):
				acknowledged_names.append(function_name)
		elif classification == Preflight.CLASS_BLOCKED:
			blocked_names.append(function_name)
		elif classification == Preflight.CLASS_PRESERVED:
			preserved_names.append(function_name)
	var risks: Array = []
	for review_item in _duplicate_array(_preflight.get("review_items", [])):
		risks.append(_normalize_item(review_item, "review_required"))
	for warning in _duplicate_array(_preflight.get("warnings", [])):
		risks.append(_normalize_item(warning, "warning"))
	var limitations: Array = _collect_limitations()
	var script_info = _preflight.get("script", {})
	var script_path := ""
	var script_sha256 := ""
	if script_info is Dictionary:
		script_path = str(script_info.get("path", ""))
		script_sha256 = str(script_info.get("source_sha256", ""))
	var confirmation_allowed := can_confirm()
	var report := {
		"ok": bool(_preflight.get("ok", false)),
		"read_only": true,
		"stage": REPORT_STAGE_SELECTION_CONFIRMED if _confirmed else REPORT_STAGE_SELECTION,
		"confirmed": _confirmed,
		"adoption_applied": false,
		"adoption_status": ADOPTION_STATUS_NOT_APPLIED,
		"adoption_message": "Selection only. No scripts were copied, attached, or changed.",
		"next_step": "The adoption writer is not part of this phase.",
		"preflight_status": str(_preflight.get("status", "")),
		"preflight_message": str(_preflight.get("message", "")),
		"original_script": script_path,
		"source_sha256": script_sha256,
		"selected_functions": selected_names,
		"unselected_selectable_functions": unselected_names,
		"eligible_functions": eligible_names,
		"review_required_functions": review_required_names,
		"review_acknowledged_functions": acknowledged_names,
		"blocked_functions": blocked_names,
		"preserved_functions": preserved_names,
		"functions": _entries.duplicate(true),
		"risks": risks,
		"warnings": _duplicate_array(_preflight.get("warnings", [])),
		"blockers": _duplicate_array(_preflight.get("blockers", [])),
		"reference_scan": _duplicate_dict(_preflight.get("reference_scan", {})),
		"limitations": limitations,
		"can_confirm": confirmation_allowed,
	}
	if _confirmed:
		report["message"] = "Selection confirmed. Adoption was not applied."
	elif confirmation_allowed:
		report["message"] = "Select the functions to adopt, then confirm the selection."
	else:
		report["message"] = "Select at least one eligible or reviewed function to confirm."
	return report


func _collect_limitations() -> Array:
	var limitations: Array = []
	var reference_scan = _preflight.get("reference_scan", {})
	if reference_scan is Dictionary:
		var scan_limitations = reference_scan.get("limitations", [])
		if scan_limitations is Array:
			limitations.append_array(scan_limitations.duplicate(true))
	if limitations.is_empty():
		limitations.append(
			"External reference scanning may not detect every dependency, including UID-only references."
		)
	return limitations


func _selection_error(code: String, message: String, function_name: String = "") -> Dictionary:
	return {
		"ok": false,
		"error_code": code,
		"message": message,
		"function": function_name,
		"selected": false,
	}


static func _normalize_item(item, default_severity: String) -> Dictionary:
	if item is Dictionary:
		var normalized: Dictionary = item.duplicate(true)
		if not normalized.has("severity"):
			normalized["severity"] = default_severity
		return normalized
	return {
		"code": "",
		"message": str(item),
		"severity": default_severity,
	}


static func _duplicate_array(value) -> Array:
	if value is Array:
		return value.duplicate(true)
	return []


static func _duplicate_dict(value) -> Dictionary:
	if value is Dictionary:
		return value.duplicate(true)
	return {}
