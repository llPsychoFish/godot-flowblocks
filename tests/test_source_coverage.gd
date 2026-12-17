extends GutTest

const Splitter = preload("res://addons/block_code/script_sync/managed_function_splitter.gd")
const SourceCoverage = preload("res://addons/block_code/script_sync/source_coverage.gd")
const Fixtures = preload("res://tests/support/phase4b_fixtures.gd")


func test_coverage_is_complete_for_all_fixtures() -> void:
	for fixture in Fixtures.all_fixtures():
		var source: String = fixture["source"]
		var split_result: Dictionary = Splitter.split(source, {})
		var report: Dictionary = SourceCoverage.analyze(source, split_result)
		assert_true(report["complete"], "%s: %s" % [fixture["name"], str(report["errors"])])
		assert_true(report["reconstructed_exact"], fixture["name"])
		assert_eq(report["covered_token_count"], report["token_count"], fixture["name"])
		assert_true(report["uncovered_ranges"].is_empty(), fixture["name"])
		assert_true(report["overlapping_ranges"].is_empty(), fixture["name"])
		assert_true(report["errors"].is_empty(), "%s: %s" % [fixture["name"], str(report["errors"])])


func test_coverage_reports_counts_and_ranges() -> void:
	var source := Fixtures.custom_unmanaged_generated_source()
	var split_result: Dictionary = Splitter.split(source, {})
	var report: Dictionary = SourceCoverage.analyze(source, split_result)
	assert_true(report["complete"], str(report["errors"]))
	assert_eq(report["range_count"], split_result["ordered_segments"].size())
	assert_true(report["token_count"] > 0)
	assert_eq(report["uncovered_tokens"], [])


func test_validate_ranges_detects_uncovered_non_whitespace() -> void:
	var source := "extends Node\n\nfunc test():\n\tprint('x')\n"
	var ranges := [
		{"start_offset": 0, "end_offset": 12, "kind": "scaffolding"},
	]
	var result: Dictionary = SourceCoverage.validate_ranges(source, ranges)
	assert_false(result["ok"])
	assert_false(result["uncovered_ranges"].is_empty())
	var found := false
	for error in result["errors"]:
		if error.get("code", "") == "uncovered_source":
			found = true
	assert_true(found, str(result["errors"]))


func test_validate_ranges_allows_uncovered_whitespace_gaps() -> void:
	var source := "func a():\n\tpass\n\nfunc b():\n\tpass\n"
	var second_start := source.find("func b")
	var ranges := [
		{"start_offset": 0, "end_offset": second_start - 1, "kind": "function"},
		{"start_offset": second_start, "end_offset": source.length(), "kind": "function"},
	]
	var result: Dictionary = SourceCoverage.validate_ranges(source, ranges)
	assert_true(result["ok"], str(result["errors"]))
	assert_true(result["uncovered_ranges"].is_empty())


func test_validate_ranges_detects_overlap_and_invalid_bounds() -> void:
	var source := "abcdef"
	var overlap: Dictionary = SourceCoverage.validate_ranges(source, [
		{"start_offset": 0, "end_offset": 4, "kind": "one"},
		{"start_offset": 2, "end_offset": 6, "kind": "two"},
	])
	assert_false(overlap["ok"])
	assert_false(overlap["overlapping_ranges"].is_empty())

	var invalid: Dictionary = SourceCoverage.validate_ranges(source, [
		{"start_offset": 0, "end_offset": 99, "kind": "bad"},
	])
	assert_false(invalid["ok"])
	var found_invalid := false
	for error in invalid["errors"]:
		if error.get("code", "") == "invalid_range":
			found_invalid = true
	assert_true(found_invalid, str(invalid["errors"]))
