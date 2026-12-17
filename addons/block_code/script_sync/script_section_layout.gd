extends RefCounted
## Places generated sections and preserved top-level regions in a stable order.

const HEADER_SECTION := "header"
const EXTENDS_SECTION := "extends"
const SIGNAL_SETUP_SECTION := "signal_setup"


static func variable_section_id(variable_name: String) -> String:
	return "variable:%s" % variable_name


static func wrapper_section_id(function_name: String) -> String:
	return "wrapper:%s" % function_name


static func hook_section_id(hook_name: String) -> String:
	return "hook:%s" % hook_name


static func method_section_id(method_name: String) -> String:
	return "method:%s" % method_name


static func remove_one_terminal_line_ending(text: String) -> String:
	if text.ends_with("\r\n"):
		return text.substr(0, text.length() - 2)
	if text.ends_with("\n") or text.ends_with("\r"):
		return text.substr(0, text.length() - 1)
	return text


static func preferred_slot(region, section_ids: Array) -> int:
	var section_count := section_ids.size()
	var previous_id := str(region.previous_section_id)
	var next_id := str(region.next_section_id)

	if previous_id == HEADER_SECTION:
		return 0
	if not previous_id.is_empty():
		var previous_index := section_ids.find(previous_id)
		if previous_index >= 0:
			return clampi(previous_index + 1, 0, section_count)

	if next_id == HEADER_SECTION:
		return section_count
	if not next_id.is_empty():
		var next_index := section_ids.find(next_id)
		if next_index >= 0:
			return clampi(next_index, 0, section_count)

	return section_count


static func resolved_placements(section_ids: Array, regions: Array) -> Array:
	var sorted: Array = []
	for index in range(regions.size()):
		var region = regions[index]
		if region == null or str(region.source).is_empty():
			continue
		sorted.append({
			"region": region,
			"source_index": index,
			"order": int(region.order),
		})
	sorted.sort_custom(func(a, b):
		if a["order"] != b["order"]:
			return a["order"] < b["order"]
		return a["source_index"] < b["source_index"]
	)

	var placements: Array = []
	var previous_resolved := 0
	for item in sorted:
		var region = item["region"]
		var slot := maxi(preferred_slot(region, section_ids), previous_resolved)
		slot = clampi(slot, 0, section_ids.size())
		previous_resolved = slot
		placements.append({
			"region": region,
			"slot": slot,
			"source_index": item["source_index"],
		})
	return placements


static func merge_sections(sections: Array, regions: Array = []) -> String:
	var section_ids: Array = []
	for section in sections:
		section_ids.append(str(section.get("id", "")))

	var placements := resolved_placements(section_ids, regions)
	var by_slot: Array = []
	for slot in range(section_ids.size() + 1):
		by_slot.append([])

	for placement in placements:
		var region = placement["region"]
		by_slot[int(placement["slot"])].append({
			"kind": "preserved",
			"id": "",
			"text": str(region.source),
		})

	for index in range(sections.size()):
		var section: Dictionary = sections[index]
		by_slot[index].append({
			"kind": "section",
			"id": str(section.get("id", "")),
			"text": str(section.get("text", "")),
		})

	var entries: Array = []
	for slot in range(by_slot.size()):
		entries.append_array(by_slot[slot])

	var merged := ""
	var previous_entry = null
	for entry in entries:
		if previous_entry != null:
			if _uses_single_newline(previous_entry, entry):
				merged += "\n"
			else:
				merged += "\n\n"
		merged += str(entry["text"])
		previous_entry = entry
	return merged


static func _uses_single_newline(previous_entry: Dictionary, entry: Dictionary) -> bool:
	if previous_entry.get("kind", "") != "section" or entry.get("kind", "") != "section":
		return false
	return (
		str(previous_entry.get("id", "")).begins_with("variable:")
		and str(entry.get("id", "")).begins_with("variable:")
	)
