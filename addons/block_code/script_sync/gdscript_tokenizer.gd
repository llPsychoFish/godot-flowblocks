extends RefCounted
## Small, lossless GDScript tokenizer for Phase 4 synchronization primitives.
##
## The tokenizer does not validate GDScript semantics. It records exact source
## spans so later stages can reconstruct the input without losing whitespace,
## comments, strings, or unsupported syntax.

const TOKEN_IDENTIFIER := "identifier"
const TOKEN_NUMBER := "number"
const TOKEN_STRING := "string"
const TOKEN_COMMENT := "comment"
const TOKEN_NEWLINE := "newline"
const TOKEN_OPERATOR := "operator"
const TOKEN_PUNCTUATION := "punctuation"
const TOKEN_UNKNOWN := "unknown"

const PUNCTUATION_CHARS := "()[]{},.:;"
const MULTI_CHAR_OPERATORS := [
	"**=",
	"<<=",
	">>=",
	"==",
	"!=",
	"<=",
	">=",
	"+=",
	"-=",
	"*=",
	"/=",
	"%=",
	"&=",
	"|=",
	"^=",
	"**",
	"&&",
	"||",
	"<<",
	">>",
	"->",
	":=",
	"..",
]
const SINGLE_CHAR_OPERATORS := "+-*/%=<>!&|^~?@$\\"


class Token:
	var type: String
	var text: String
	var start_offset: int
	var end_offset: int
	var line: int
	var column: int
	var end_line: int
	var end_column: int

	func _init(
		p_type: String,
		p_text: String,
		p_start_offset: int,
		p_end_offset: int,
		p_line: int,
		p_column: int,
		p_end_line: int,
		p_end_column: int
	) -> void:
		type = p_type
		text = p_text
		start_offset = p_start_offset
		end_offset = p_end_offset
		line = p_line
		column = p_column
		end_line = p_end_line
		end_column = p_end_column

	func _to_string() -> String:
		return "%s(%s)@%d:%d" % [type, text.c_escape(), line, column]


var tokens: Array = []
var errors: Array = []
var source: String = ""

var _position: int = 0
var _line: int = 1
var _column: int = 1


func tokenize(p_source: String) -> Array:
	source = p_source
	tokens = []
	errors = []
	_position = 0
	_line = 1
	_column = 1

	var length := source.length()
	while _position < length:
		var character := source[_position]

		if character == "\n" or character == "\r":
			var start := _position
			var start_line := _line
			var start_column := _column
			var newline_end := _position + 1
			if character == "\r" and newline_end < length and source[newline_end] == "\n":
				newline_end += 1
			_emit(TOKEN_NEWLINE, start, newline_end, start_line, start_column)
			continue

		if character == " " or character == "\t" or character == "\f":
			var whitespace_end := _position + 1
			while whitespace_end < length:
				var next_character := source[whitespace_end]
				if next_character != " " and next_character != "\t" and next_character != "\f":
					break
				whitespace_end += 1
			_advance_to(whitespace_end)
			continue

		if character == "#":
			var start := _position
			var start_line := _line
			var start_column := _column
			var comment_end := _position + 1
			while comment_end < length:
				var comment_character := source[comment_end]
				if comment_character == "\n" or comment_character == "\r":
					break
				comment_end += 1
			_emit(TOKEN_COMMENT, start, comment_end, start_line, start_column)
			continue

		var string_prefix := _string_prefix_at(_position)
		if string_prefix != "" or _is_quote(character):
			var start := _position
			var start_line := _line
			var start_column := _column
			var prefix_length := string_prefix.length()
			var is_raw := string_prefix == "r" or string_prefix == "R"
			var string_end := _scan_string(_position, prefix_length, is_raw)
			_emit(TOKEN_STRING, start, string_end, start_line, start_column)
			continue

		if _is_identifier_start(character):
			var start := _position
			var start_line := _line
			var start_column := _column
			var identifier_end := _position + 1
			while identifier_end < length and _is_identifier_part(source[identifier_end]):
				identifier_end += 1
			_emit(TOKEN_IDENTIFIER, start, identifier_end, start_line, start_column)
			continue

		if _is_digit(character):
			var start := _position
			var start_line := _line
			var start_column := _column
			var number_end := _scan_number(_position)
			_emit(TOKEN_NUMBER, start, number_end, start_line, start_column)
			continue

		var operator_text := _match_operator(_position)
		if operator_text != "":
			var start := _position
			var start_line := _line
			var start_column := _column
			_emit(TOKEN_OPERATOR, start, _position + operator_text.length(), start_line, start_column)
			continue

		if PUNCTUATION_CHARS.contains(character):
			var start := _position
			var start_line := _line
			var start_column := _column
			_emit(TOKEN_PUNCTUATION, start, _position + 1, start_line, start_column)
			continue

		var start := _position
		var start_line := _line
		var start_column := _column
		_emit(TOKEN_UNKNOWN, start, _position + 1, start_line, start_column)

	return tokens


func _emit(p_type: String, p_start: int, p_end: int, p_line: int, p_column: int) -> void:
	_advance_to(p_end)
	var token := Token.new(
		p_type,
		source.substr(p_start, p_end - p_start),
		p_start,
		p_end,
		p_line,
		p_column,
		_line,
		_column
	)
	tokens.append(token)


func _advance_to(p_target: int) -> void:
	while _position < p_target:
		var character := source[_position]
		if character == "\r":
			if _position + 1 < source.length() and source[_position + 1] == "\n":
				_position += 2
				_line += 1
				_column = 1
				continue
			_position += 1
			_line += 1
			_column = 1
		elif character == "\n":
			_position += 1
			_line += 1
			_column = 1
		else:
			_position += 1
			_column += 1


func _string_prefix_at(p_position: int) -> String:
	if p_position + 1 >= source.length():
		return ""
	var character := source[p_position]
	if not (character == "&" or character == "^" or character == "r" or character == "R"):
		return ""
	if not _is_quote(source[p_position + 1]):
		return ""
	# Raw string prefix is r/R. StringName and NodePath prefixes are not raw.
	if character == "r" or character == "R":
		return character
	return character


func _scan_string(p_start: int, p_prefix_length: int, p_raw: bool) -> int:
	var length := source.length()
	var quote_position := p_start + p_prefix_length
	var quote := source[quote_position]
	var triple := (
		quote_position + 2 < length
		and source[quote_position + 1] == quote
		and source[quote_position + 2] == quote
	)
	var cursor := quote_position + (3 if triple else 1)
	while cursor < length:
		var character := source[cursor]
		if not p_raw and character == "\\":
			if cursor + 1 >= length:
				cursor += 1
				break
			var escaped := source[cursor + 1]
			if escaped == "\r" and cursor + 2 < length and source[cursor + 2] == "\n":
				cursor += 3
			else:
				cursor += 2
			continue
		if triple:
			if (
				character == quote
				and cursor + 2 < length
				and source[cursor + 1] == quote
				and source[cursor + 2] == quote
			):
				return cursor + 3
			cursor += 1
			continue
		if character == quote:
			return cursor + 1
		if character == "\n" or character == "\r":
			errors.append({
				"code": "unterminated_string",
				"message": "Unterminated string literal.",
				"offset": p_start,
				"line": _line,
			})
			return cursor
		cursor += 1
	errors.append({
		"code": "unterminated_string",
		"message": "Unterminated string literal.",
		"offset": p_start,
		"line": _line,
	})
	return cursor


func _scan_number(p_start: int) -> int:
	var length := source.length()
	var cursor := p_start
	if cursor + 1 < length and source[cursor] == "0":
		var marker := source[cursor + 1].to_lower()
		if marker == "x" or marker == "b" or marker == "o":
			cursor += 2
			while cursor < length and _is_number_part(source[cursor]):
				cursor += 1
			return cursor
	while cursor < length and (_is_digit(source[cursor]) or source[cursor] == "_"):
		cursor += 1
	if (
		cursor < length
		and source[cursor] == "."
		and not (cursor + 1 < length and source[cursor + 1] == ".")
	):
		cursor += 1
		while cursor < length and (_is_digit(source[cursor]) or source[cursor] == "_"):
			cursor += 1
	if cursor < length and (source[cursor] == "e" or source[cursor] == "E"):
		var exponent_cursor := cursor + 1
		if (
			exponent_cursor < length
			and (source[exponent_cursor] == "+" or source[exponent_cursor] == "-")
		):
			exponent_cursor += 1
		if exponent_cursor < length and _is_digit(source[exponent_cursor]):
			cursor = exponent_cursor
			while cursor < length and (_is_digit(source[cursor]) or source[cursor] == "_"):
				cursor += 1
	return cursor


func _match_operator(p_position: int) -> String:
	for operator_text in MULTI_CHAR_OPERATORS:
		if source.substr(p_position, operator_text.length()) == operator_text:
			return operator_text
	var character := source[p_position]
	if SINGLE_CHAR_OPERATORS.contains(character):
		return character
	return ""


func _is_quote(character: String) -> bool:
	return character == "\"" or character == "'"


func _is_digit(character: String) -> bool:
	return character >= "0" and character <= "9"


func _is_number_part(character: String) -> bool:
	if _is_digit(character):
		return true
	var lower := character.to_lower()
	return (
		(lower >= "a" and lower <= "f")
		or lower == "x"
		or lower == "b"
		or lower == "o"
		or character == "_"
	)


func _is_identifier_start(character: String) -> bool:
	if character == "_":
		return true
	if (character >= "a" and character <= "z") or (character >= "A" and character <= "Z"):
		return true
	if character.is_empty():
		return false
	return character.unicode_at(0) >= 128


func _is_identifier_part(character: String) -> bool:
	if _is_identifier_start(character):
		return true
	return _is_digit(character)
