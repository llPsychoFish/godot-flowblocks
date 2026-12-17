extends RefCounted
## Verifies that source analysis classified every part of a script.
##
## Coverage has two checks:
## 1. Every non-whitespace character belongs to exactly one classified range.
## 2. The statement tree reconstructs the exact input source.

const Tokenizer = preload("res://addons/block_code/script_sync/gdscript_tokenizer.gd")


static func analyze(source: String, split_result: Dictionary) -> Dictionary:
	var segments: Array = split_result.get("ordered_segments", [])
	var ranges: Array = []
	for segment in segments:
		ranges.append({
			"start_offset": int(segment.get("start_offset", 0)),
			"end_offset": int(segment.get("end_offset", 0)),
			"kind": str(segment.get("kind", "")),
			"section_id": str(segment.get("section_id", "")),
		})

	var range_result := validate_ranges(source, ranges)
	var errors: Array = range_result["errors"].duplicate(true)

	var tokenizer = Tokenizer.new()
	var tokens: Array = tokenizer.tokenize(source)
	var uncovered_tokens: Array = []
	var covered_token_count := 0
	for token in tokens:
		var covered := _token_is_covered(token, ranges)
		if covered:
			covered_token_count += 1
		else:
			uncovered_tokens.append({
				"type": token.type,
				"text": token.text,
				"start_offset": token.start_offset,
				"end_offset": token.end_offset,
				"line": token.line,
			})
	if not uncovered_tokens.is_empty():
		errors.append({
			"code": "uncovered_tokens",
			"message": "%d token(s) are not inside any classified range." % uncovered_tokens.size(),
			"tokens": uncovered_tokens,
		})

	var document = split_result.get("document")
	var reconstructed_exact := false
	if document != null and document.has_method("reconstruct_source"):
		reconstructed_exact = document.reconstruct_source() == source
	if not reconstructed_exact:
		errors.append({
			"code": "reconstruction_mismatch",
			"message": "Statement tree reconstruction does not match the input source exactly.",
			"offset": 0,
		})

	return {
		"complete": errors.is_empty(),
		"errors": errors,
		"token_count": tokens.size(),
		"covered_token_count": covered_token_count,
		"uncovered_tokens": uncovered_tokens,
		"uncovered_ranges": range_result["uncovered_ranges"],
		"overlapping_ranges": range_result["overlapping_ranges"],
		"reconstructed_exact": reconstructed_exact,
		"range_count": ranges.size(),
	}


static func validate_ranges(source: String, ranges: Array) -> Dictionary:
	var errors: Array = []
	var uncovered_ranges: Array = []
	var overlapping_ranges: Array = []
	var normalized: Array = []

	for index in range(ranges.size()):
		var entry = ranges[index]
		if not (entry is Dictionary):
			errors.append({
				"code": "invalid_range",
				"message": "Range %d is not a dictionary." % index,
				"range_index": index,
			})
			continue
		var start_offset := int(entry.get("start_offset", 0))
		var end_offset := int(entry.get("end_offset", 0))
		if start_offset < 0 or end_offset < start_offset or end_offset > source.length():
			errors.append({
				"code": "invalid_range",
				"message": "Range %d has invalid offsets %d..%d." % [index, start_offset, end_offset],
				"range_index": index,
				"start_offset": start_offset,
				"end_offset": end_offset,
			})
			continue
		normalized.append({
			"start_offset": start_offset,
			"end_offset": end_offset,
			"kind": str(entry.get("kind", "")),
			"range_index": index,
		})

	normalized.sort_custom(func(a, b):
		if a["start_offset"] == b["start_offset"]:
			return a["end_offset"] < b["end_offset"]
		return a["start_offset"] < b["start_offset"]
	)

	var cursor := 0
	var previous_end := 0
	var previous_range: Dictionary = {}
	for range_entry in normalized:
		var start_offset: int = range_entry["start_offset"]
		var end_offset: int = range_entry["end_offset"]
		if not previous_range.is_empty() and start_offset < previous_end:
			overlapping_ranges.append({
				"first": previous_range.duplicate(),
				"second": range_entry.duplicate(),
			})
			errors.append({
				"code": "overlapping_ranges",
				"message": "Classified ranges overlap at offset %d." % start_offset,
				"start_offset": start_offset,
				"end_offset": previous_end,
			})
		if start_offset > cursor:
			_check_gap(source, cursor, start_offset, uncovered_ranges, errors)
		cursor = max(cursor, end_offset)
		if end_offset > previous_end:
			previous_end = end_offset
			previous_range = range_entry
		elif previous_range.is_empty():
			previous_range = range_entry

	if cursor < source.length():
		_check_gap(source, cursor, source.length(), uncovered_ranges, errors)

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"uncovered_ranges": uncovered_ranges,
		"overlapping_ranges": overlapping_ranges,
	}


static func _check_gap(
	source: String,
	start_offset: int,
	end_offset: int,
	uncovered_ranges: Array,
	errors: Array
) -> void:
	if start_offset >= end_offset:
		return
	var gap := source.substr(start_offset, end_offset - start_offset)
	if gap.strip_edges().is_empty():
		return
	uncovered_ranges.append({
		"start_offset": start_offset,
		"end_offset": end_offset,
		"text": gap,
	})
	errors.append({
		"code": "uncovered_source",
		"message": "Source between offsets %d..%d is not classified." % [start_offset, end_offset],
		"start_offset": start_offset,
		"end_offset": end_offset,
		"text": gap,
	})


static func _token_is_covered(token, ranges: Array) -> bool:
	for range_entry in ranges:
		if (
			token.start_offset >= int(range_entry.get("start_offset", 0))
			and token.end_offset <= int(range_entry.get("end_offset", 0))
		):
			return true
	return false
