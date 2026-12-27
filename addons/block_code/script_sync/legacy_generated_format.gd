extends RefCounted

## Normalizes obsolete formatting emitted by older FlowBlocks generators.
##
## Older generators appended an extra newline after a block statement whose
## code_template ended with a newline. The current generator trims that
## newline. Legacy compatibility is only applied when the stored baseline of a
## managed function shows this artifact. The artifact positions come from that
## baseline: a blank line is removed only directly after the same legacy
## statement that has an artifact in the baseline, and only up to the number
## of artifacts in the baseline. All other blank lines, comments, and code
## changes stay significant.

const BlocksCatalog = preload("res://addons/block_code/code_generation/blocks_catalog.gd")

const REGEX_SPECIAL := "\\.^$*+?()[]{}|"

static var _template_regexes: Array = []
static var _regexes_ready: bool = false


## Returns counts of legacy template statements that are directly followed by
## an empty line in the given source. Empty means the stored baseline has no
## evidence of the old generator's blank-line format.
static func collect_legacy_artifacts(source: String) -> Dictionary:
	var artifacts: Dictionary = {}
	if source.is_empty():
		return artifacts
	var normalized := _normalize_newlines(source)
	var regexes := _get_template_regexes()
	if regexes.is_empty():
		return artifacts
	var seen_matches: Dictionary = {}
	for regex in regexes:
		for regex_match in regex.search_all(normalized):
			var match_end: int = regex_match.get_end()
			if match_end >= normalized.length() or normalized[match_end] != "\n":
				continue
			var blank_start := match_end + 1
			if blank_start >= normalized.length():
				continue
			var blank_end := normalized.find("\n", blank_start)
			var blank_text := ""
			if blank_end == -1:
				blank_text = normalized.substr(blank_start)
			else:
				blank_text = normalized.substr(blank_start, blank_end - blank_start)
			if not blank_text.is_empty():
				continue
			var match_start: int = regex_match.get_start()
			var match_id := "%d:%d" % [match_start, match_end]
			if seen_matches.has(match_id):
				continue
			seen_matches[match_id] = true
			var key := normalized.substr(match_start, match_end - match_start)
			artifacts[key] = int(artifacts.get(key, 0)) + 1
	return artifacts


## Removes only the legacy artifact blank lines that are allowed by the given
## baseline artifact counts. Without baseline artifacts, only line endings are
## normalized.
static func canonicalize_source(source: String, allowed_artifacts: Dictionary = {}) -> String:
	if source.is_empty():
		return source
	var normalized := _normalize_newlines(source)
	if allowed_artifacts.is_empty():
		return normalized
	var regexes := _get_template_regexes()
	if regexes.is_empty():
		return normalized
	var remaining := allowed_artifacts.duplicate()
	var ranges: Array = []
	var seen_matches: Dictionary = {}
	for regex in regexes:
		for regex_match in regex.search_all(normalized):
			var match_end: int = regex_match.get_end()
			if match_end >= normalized.length() or normalized[match_end] != "\n":
				continue
			var match_start: int = regex_match.get_start()
			var match_id := "%d:%d" % [match_start, match_end]
			if seen_matches.has(match_id):
				continue
			seen_matches[match_id] = true
			var key := normalized.substr(match_start, match_end - match_start)
			var remaining_count := int(remaining.get(key, 0))
			if remaining_count <= 0:
				continue
			var blank_start := match_end + 1
			if blank_start >= normalized.length():
				continue
			var blank_end := normalized.find("\n", blank_start)
			var blank_text := ""
			if blank_end == -1:
				blank_text = normalized.substr(blank_start)
			else:
				blank_text = normalized.substr(blank_start, blank_end - blank_start)
			if not blank_text.is_empty():
				continue
			remaining[key] = remaining_count - 1
			var remove_end := normalized.length() if blank_end == -1 else blank_end + 1
			ranges.append([blank_start, remove_end])
	if ranges.is_empty():
		return normalized
	ranges.sort_custom(func(a, b): return int(a[0]) < int(b[0]))
	var result := ""
	var cursor := 0
	for remove_range in ranges:
		var remove_start := int(remove_range[0])
		var remove_stop := int(remove_range[1])
		if remove_start < cursor:
			continue
		result += normalized.substr(cursor, remove_start - cursor)
		cursor = remove_stop
	result += normalized.substr(cursor)
	return result


static func _normalize_newlines(source: String) -> String:
	return source.replace("\r\n", "\n").replace("\r", "\n")


static func _get_template_regexes() -> Array:
	if _regexes_ready:
		return _template_regexes
	_regexes_ready = true
	BlocksCatalog.setup()
	for definition in BlocksCatalog.get_all_blocks():
		if definition == null:
			continue
		var code_template := str(definition.code_template)
		if not code_template.ends_with("\n"):
			continue
		var regex := _build_template_regex(code_template)
		if regex != null:
			_template_regexes.append(regex)
	return _template_regexes


static func _build_template_regex(code_template: String) -> RegEx:
	var body := code_template
	while body.ends_with("\n") or body.ends_with("\r"):
		body = body.substr(0, body.length() - 1)
	if body.is_empty():
		return null
	var template_lines: PackedStringArray = body.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var parts := PackedStringArray()
	for raw_line in template_lines:
		var line := str(raw_line)
		if line.strip_edges().is_empty():
			parts.append("[ \\t]*")
			continue
		parts.append("[ \\t]*" + _template_line_pattern(line))
	if parts.is_empty():
		return null
	var pattern := "(?m)^" + "\n".join(parts)
	return RegEx.create_from_string(pattern)


static func _template_line_pattern(line: String) -> String:
	var stripped := line.strip_edges()
	var pattern := ""
	var index := 0
	var length := stripped.length()
	while index < length:
		var character := stripped[index]
		if character == "{":
			var close_index := -1
			if index + 1 < length and stripped[index + 1] == "{":
				close_index = stripped.find("}}", index + 2)
				if close_index != -1:
					close_index += 2
			else:
				close_index = stripped.find("}", index + 1)
				if close_index != -1:
					close_index += 1
			if close_index != -1:
				pattern += ".*"
				index = close_index
				continue
		if REGEX_SPECIAL.find(character) != -1:
			pattern += "\\" + character
		else:
			pattern += character
		index += 1
	return pattern
