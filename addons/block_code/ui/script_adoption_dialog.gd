@tool
extends AcceptDialog

signal selection_confirmed(report: Dictionary)

const Preflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")
const Selection = preload("res://addons/block_code/script_adoption/script_adoption_selection.gd")

var _selection
var _preflight_result: Dictionary = {}
var _report: Dictionary = {}
var _last_action_message: String = ""

var _analysis_label: Label
var _functions_container: VBoxContainer
var _risks_label: Label
var _adoption_label: Label
var _report_label: Label
var _confirm_button: Button
var _function_select_checks: Dictionary = {}
var _function_review_checks: Dictionary = {}


func _init() -> void:
	title = "Review Script Adoption (Read-Only)"
	ok_button_text = "Close"
	min_size = Vector2i(860, 640)
	size = Vector2i(860, 640)
	_build_ui()


func _build_ui() -> void:
	var scroll := ScrollContainer.new()
	scroll.name = "AdoptionScroll"
	scroll.custom_minimum_size = Vector2(820, 560)
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)

	var margin := MarginContainer.new()
	margin.name = "AdoptionMargin"
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	scroll.add_child(margin)

	var content := VBoxContainer.new()
	content.name = "AdoptionContent"
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(content)

	content.add_child(_make_heading("AnalysisSectionLabel", "1. Analysis"))
	_analysis_label = _make_label("AnalysisReportLabel")
	content.add_child(_analysis_label)
	content.add_child(HSeparator.new())

	content.add_child(_make_heading("SelectionSectionLabel", "2. Selection"))
	var help_label := _make_label(
		"SelectionHelpLabel",
		"Only eligible functions are selectable by default. Review-required functions need explicit review acknowledgement. Blocked and preserved functions cannot be selected."
	)
	content.add_child(help_label)
	_functions_container = VBoxContainer.new()
	_functions_container.name = "FunctionsContainer"
	content.add_child(_functions_container)
	content.add_child(HSeparator.new())

	content.add_child(_make_heading("RisksSectionLabel", "Copy-on-adopt risks and warnings"))
	_risks_label = _make_label("RisksReportLabel")
	content.add_child(_risks_label)
	content.add_child(HSeparator.new())

	content.add_child(_make_heading("AdoptionSectionLabel", "3. Adoption"))
	_adoption_label = _make_label("AdoptionStateLabel")
	content.add_child(_adoption_label)
	_report_label = _make_label("AdoptionReportLabel")
	content.add_child(_report_label)

	_confirm_button = Button.new()
	_confirm_button.name = "ConfirmSelectionButton"
	_confirm_button.text = "Confirm Selection (Read-Only)"
	_confirm_button.disabled = true
	_confirm_button.pressed.connect(_on_confirm_selection_pressed)
	content.add_child(_confirm_button)


func _make_heading(label_name: String, text: String) -> Label:
	var label := Label.new()
	label.name = label_name
	label.text = text
	return label


func _make_label(label_name: String, text: String = "") -> Label:
	var label := Label.new()
	label.name = label_name
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func setup(preflight_result: Dictionary) -> void:
	_preflight_result = preflight_result.duplicate(true) if preflight_result != null else {}
	_selection = Selection.new()
	_selection.setup(_preflight_result)
	_report = _selection.build_report()
	_last_action_message = ""
	_rebuild_function_rows()
	_update_ui()


func get_selection():
	return _selection


func get_report() -> Dictionary:
	return _report.duplicate(true)


func get_function_select_checkbox(function_name: String) -> CheckBox:
	return _function_select_checks.get(function_name)


func get_review_ack_checkbox(function_name: String) -> CheckBox:
	return _function_review_checks.get(function_name)


func get_confirm_button() -> Button:
	return _confirm_button


func get_analysis_text() -> String:
	return _analysis_label.text


func get_risks_text() -> String:
	return _risks_label.text


func get_adoption_text() -> String:
	return _adoption_label.text


func get_report_text() -> String:
	return _report_label.text


func is_adoption_applied() -> bool:
	return bool(_report.get("adoption_applied", false))


func _rebuild_function_rows() -> void:
	for child in _functions_container.get_children():
		_functions_container.remove_child(child)
		child.free()
	_function_select_checks = {}
	_function_review_checks = {}
	if _selection == null:
		return
	var functions: Array = _selection.get_functions()
	if functions.is_empty():
		_functions_container.add_child(_make_label(
			"NoFunctionsNote",
			"No functions are available for selection. See the analysis and blocking findings above."
		))
		return
	for entry in functions:
		_build_function_row(entry)


func _build_function_row(entry: Dictionary) -> void:
	var function_name := str(entry.get("name", ""))
	var classification := str(entry.get("classification", ""))
	var row := VBoxContainer.new()
	row.name = "FunctionRow_%s" % function_name
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var heading := Label.new()
	heading.name = "FunctionHeading_%s" % function_name
	heading.text = "Function: %s [%s]" % [function_name, _classification_label(classification)]
	row.add_child(heading)

	var details := Label.new()
	details.name = "FunctionDetails_%s" % function_name
	details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.text = _function_details(entry)
	row.add_child(details)

	var select_check := CheckBox.new()
	select_check.name = "Select_%s" % function_name
	select_check.text = "Select %s for adoption" % function_name
	select_check.button_pressed = bool(entry.get("selected", false))
	select_check.disabled = not _selection.can_select(function_name)
	select_check.toggled.connect(_on_function_select_toggled.bind(function_name))
	row.add_child(select_check)
	_function_select_checks[function_name] = select_check

	if classification == Preflight.CLASS_REVIEW_REQUIRED:
		var review_check := CheckBox.new()
		review_check.name = "AcknowledgeReview_%s" % function_name
		review_check.text = "I reviewed the risks for %s" % function_name
		review_check.button_pressed = bool(entry.get("review_acknowledged", false))
		review_check.toggled.connect(_on_review_ack_toggled.bind(function_name))
		row.add_child(review_check)
		_function_review_checks[function_name] = review_check
	elif classification == Preflight.CLASS_BLOCKED:
		row.add_child(_make_label("BlockedNote_%s" % function_name, "Blocked functions cannot be selected."))
	elif classification == Preflight.CLASS_PRESERVED:
		row.add_child(_make_label("PreservedNote_%s" % function_name, "Preserved functions stay in the base script and cannot be selected."))
	row.add_child(HSeparator.new())
	_functions_container.add_child(row)


func _classification_label(classification: String) -> String:
	match classification:
		Preflight.CLASS_ELIGIBLE:
			return "eligible"
		Preflight.CLASS_REVIEW_REQUIRED:
			return "review required"
		Preflight.CLASS_BLOCKED:
			return "blocked"
		Preflight.CLASS_PRESERVED:
			return "preserved"
	return classification


func _function_details(entry: Dictionary) -> String:
	var lines: Array = []
	var reasons := _format_items(entry.get("reasons", []))
	if reasons.is_empty():
		if str(entry.get("classification", "")) == Preflight.CLASS_ELIGIBLE:
			lines.append("No findings. Select this function to include it in the adoption selection.")
	else:
		lines.append("Reasons:")
		for reason in reasons:
			lines.append("  - %s" % reason)
	var warnings := _format_items(entry.get("warnings", []))
	if not warnings.is_empty():
		lines.append("Warnings:")
		for warning in warnings:
			lines.append("  - %s" % warning)
	return "\n".join(lines)


func _format_items(items) -> Array:
	var lines: Array = []
	if not (items is Array):
		return lines
	for item in items:
		if item is Dictionary:
			var code := str(item.get("code", ""))
			var message := str(item.get("message", ""))
			if code.is_empty():
				lines.append(message)
			elif message.is_empty():
				lines.append(code)
			else:
				lines.append("%s: %s" % [code, message])
		else:
			lines.append(str(item))
	return lines


func _update_ui() -> void:
	if _selection == null:
		return
	_report = _selection.build_report()
	_update_analysis_label()
	_update_risks_label()
	_update_adoption_label()
	_update_report_label()
	_update_confirm_button()
	_sync_function_controls()


func _sync_function_controls() -> void:
	if _selection == null:
		return
	for function_name in _function_select_checks.keys():
		var check: CheckBox = _function_select_checks[function_name]
		var entry: Dictionary = _selection.get_function(str(function_name))
		check.set_pressed_no_signal(bool(entry.get("selected", false)))
		check.disabled = not _selection.can_select(str(function_name))
	for function_name in _function_review_checks.keys():
		var review_check: CheckBox = _function_review_checks[function_name]
		var entry: Dictionary = _selection.get_function(str(function_name))
		review_check.set_pressed_no_signal(bool(entry.get("review_acknowledged", false)))


func _update_analysis_label() -> void:
	var lines: Array = []
	lines.append("Preflight status: %s" % str(_preflight_result.get("status", "unknown")))
	var message := str(_preflight_result.get("message", ""))
	if not message.is_empty():
		lines.append(message)
	var script_info = _preflight_result.get("script", {})
	if script_info is Dictionary:
		var script_path := str(script_info.get("path", ""))
		if not script_path.is_empty():
			lines.append("Original script (untouched): %s" % script_path)
		var extends_value := str(script_info.get("extends", ""))
		if not extends_value.is_empty():
			lines.append("Extends: %s" % extends_value)
	var counts = _preflight_result.get("function_counts", {})
	if counts is Dictionary:
		lines.append(
			"Functions: %d total | eligible: %d | preserved: %d | review required: %d | blocked: %d"
			% [
				int(counts.get("total", 0)),
				int(counts.get("eligible", 0)),
				int(counts.get("preserved", 0)),
				int(counts.get("review_required", 0)),
				int(counts.get("blocked", 0)),
			]
		)
	lines.append("Analysis is read-only. Selection is read-only. Adoption is not applied by this screen.")
	_analysis_label.text = "\n".join(lines)


func _update_risks_label() -> void:
	var lines: Array = []
	lines.append(
		"Copy-on-adopt would keep the original script unchanged and create a separate base copy in a later phase. A copy can diverge from the original and can affect external references."
	)
	var blockers := _format_items(_preflight_result.get("blockers", []))
	if not blockers.is_empty():
		lines.append("Blocking findings:")
		for blocker in blockers:
			lines.append("  - %s" % blocker)
	var review_items := _format_items(_preflight_result.get("review_items", []))
	if not review_items.is_empty():
		lines.append("Review items:")
		for review_item in review_items:
			lines.append("  - %s" % review_item)
	var warnings := _format_items(_preflight_result.get("warnings", []))
	if not warnings.is_empty():
		lines.append("Warnings:")
		for warning in warnings:
			lines.append("  - %s" % warning)
	var limitations := _format_items(_report.get("limitations", []))
	if not limitations.is_empty():
		lines.append("Reference scan limitations:")
		for limitation in limitations:
			lines.append("  - %s" % limitation)
	_risks_label.text = "\n".join(lines)


func _update_adoption_label() -> void:
	var confirmed := bool(_report.get("confirmed", false))
	if confirmed:
		_adoption_label.text = (
			"Selection confirmed. Adoption is NOT applied. No scripts were copied, attached, or changed in this read-only phase."
		)
	else:
		_adoption_label.text = (
			"Adoption is not started. This phase is read-only. Confirming a selection only creates a report; nothing is copied, attached, or rewritten."
		)


func _update_report_label() -> void:
	var lines: Array = []
	if not _last_action_message.is_empty():
		lines.append(_last_action_message)
	lines.append("Stage: %s" % str(_report.get("stage", "")))
	lines.append("Selection confirmed: %s" % ("yes" if bool(_report.get("confirmed", false)) else "no"))
	lines.append("Adoption applied: no")
	var selected := _format_name_list(_report.get("selected_functions", []))
	lines.append("Selected functions: %s" % selected)
	var unselected := _format_name_list(_report.get("unselected_selectable_functions", []))
	lines.append("Unselected selectable functions: %s" % unselected)
	var acknowledged := _format_name_list(_report.get("review_acknowledged_functions", []))
	lines.append("Reviewed functions: %s" % acknowledged)
	var preserved := _format_name_list(_report.get("preserved_functions", []))
	lines.append("Preserved in base: %s" % preserved)
	var blocked := _format_name_list(_report.get("blocked_functions", []))
	lines.append("Blocked: %s" % blocked)
	lines.append("Next step: %s" % str(_report.get("next_step", "")))
	_report_label.text = "\n".join(lines)


func _format_name_list(names) -> String:
	if not (names is Array) or names.is_empty():
		return "(none)"
	var result: Array = []
	for name in names:
		result.append(str(name))
	return ", ".join(result)


func _update_confirm_button() -> void:
	if _confirm_button == null:
		return
	_confirm_button.disabled = not bool(_report.get("can_confirm", false))


func _on_function_select_toggled(pressed: bool, function_name: String) -> void:
	if _selection == null:
		return
	var result: Dictionary = _selection.select_function(function_name, pressed)
	if not bool(result.get("ok", false)):
		_last_action_message = str(result.get("message", "Selection was rejected."))
	else:
		_last_action_message = ""
	_update_ui()


func _on_review_ack_toggled(pressed: bool, function_name: String) -> void:
	if _selection == null:
		return
	var result: Dictionary = _selection.acknowledge_review(function_name, pressed)
	if not bool(result.get("ok", false)):
		_last_action_message = str(result.get("message", "Review acknowledgement was rejected."))
	else:
		_last_action_message = ""
	_update_ui()


func _on_confirm_selection_pressed() -> Dictionary:
	if _selection == null:
		return {}
	var result: Dictionary = _selection.confirm_selection()
	_last_action_message = str(result.get("message", ""))
	var report = result.get("report", _selection.build_report())
	if report is Dictionary:
		_report = report.duplicate(true)
	_update_ui()
	if bool(result.get("ok", false)):
		selection_confirmed.emit(_report.duplicate(true))
	return result
