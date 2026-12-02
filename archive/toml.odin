package archive

// A small TOML-subset parser: enough for newsarchive.toml, papers.toml,
// paper-map.toml and article frontmatter.
//
// Supported: comments, bare/quoted/dotted keys, [table] and [[array.of.tables]] headers,
// basic "..." / literal '...' / multi-line """...""" strings, integers, floats, booleans,
// dates and date-times (kept as Date with the raw text), arrays (multi-line, trailing comma)
// and inline tables.
//
// Everything is allocated with the allocator passed in; free the whole document by freeing
// that allocator (use an arena).

import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

Date :: struct {
	year, month, day: int,
	raw:              string, // full text as written, e.g. "1963-11-22T13:00:00-06:00"
}

Table :: map[string]Value

Value :: union {
	string,
	i64,
	f64,
	bool,
	Date,
	[]Value,
	^Table,
}

Toml_Error :: struct {
	line:    int,
	message: string,
}

@(private = "file")
Parser :: struct {
	src:       string,
	pos:       int,
	line:      int,
	root:      ^Table,
	current:   ^Table,
	err:       Maybe(Toml_Error),
}

toml_parse :: proc(src: string, allocator := context.allocator) -> (root: ^Table, err: Maybe(Toml_Error)) {
	context.allocator = allocator
	p := Parser {
		src       = src,
		line      = 1,
	}
	p.root = new(Table)
	p.root^ = make(Table)
	p.current = p.root

	for p.err == nil {
		skip_ws_comments_newlines(&p)
		if at_end(&p) do break
		c := peek(&p)
		if c == '[' {
			parse_table_header(&p)
		} else {
			parse_keyval(&p, p.current)
			if p.err != nil do break
			skip_ws(&p)
			skip_comment(&p)
			if !at_end(&p) && peek(&p) != '\n' && peek(&p) != '\r' {
				fail(&p, "expected end of line after value")
			}
		}
	}
	return p.root, p.err
}

// ---------------------------------------------------------------------------------------------
// Lookup helpers

toml_get :: proc(t: ^Table, path: string) -> (v: Value, ok: bool) {
	if t == nil do return nil, false
	cur := t
	rest := path
	for {
		dot := strings.index_byte(rest, '.')
		key := rest if dot < 0 else rest[:dot]
		val, found := cur[key]
		if !found do return nil, false
		if dot < 0 do return val, true
		sub, is_table := val.(^Table)
		if !is_table do return nil, false
		cur = sub
		rest = rest[dot + 1:]
	}
}

// Looks up one key without splitting on dots (for keys like file names).
toml_key :: proc(t: ^Table, key: string) -> (v: Value, ok: bool) {
	if t == nil do return nil, false
	return t[key]
}

toml_key_string :: proc(t: ^Table, key: string) -> string {
	v, ok := toml_key(t, key)
	if !ok do return ""
	if s, is := v.(string); is do return s
	return ""
}

toml_string :: proc(t: ^Table, path: string, default := "") -> string {
	v, ok := toml_get(t, path)
	if !ok do return default
	if s, is := v.(string); is do return s
	return default
}

toml_int :: proc(t: ^Table, path: string, default: i64 = 0) -> i64 {
	v, ok := toml_get(t, path)
	if !ok do return default
	#partial switch x in v {
	case i64:
		return x
	case f64:
		return i64(x)
	}
	return default
}

toml_bool :: proc(t: ^Table, path: string, default := false) -> bool {
	v, ok := toml_get(t, path)
	if !ok do return default
	if b, is := v.(bool); is do return b
	return default
}

toml_table :: proc(t: ^Table, path: string) -> ^Table {
	v, ok := toml_get(t, path)
	if !ok do return nil
	if sub, is := v.(^Table); is do return sub
	return nil
}

// Quote a string for writing TOML.
toml_quote :: proc(s: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_byte(&b, '"')
	for r in s {
		switch r {
		case '"':
			strings.write_string(&b, `\"`)
		case '\\':
			strings.write_string(&b, `\\`)
		case '\n':
			strings.write_string(&b, `\n`)
		case '\t':
			strings.write_string(&b, `\t`)
		case '\r':
			strings.write_string(&b, `\r`)
		case:
			strings.write_rune(&b, r)
		}
	}
	strings.write_byte(&b, '"')
	return strings.to_string(b)
}

// ---------------------------------------------------------------------------------------------
// Lexing helpers

@(private = "file")
at_end :: proc(p: ^Parser) -> bool {return p.pos >= len(p.src)}

@(private = "file")
peek :: proc(p: ^Parser, offset := 0) -> u8 {
	i := p.pos + offset
	return p.src[i] if i < len(p.src) else 0
}

@(private = "file")
fail :: proc(p: ^Parser, format: string, args: ..any) {
	if p.err == nil {
		p.err = Toml_Error{p.line, fmt.aprintf(format, ..args)}
	}
}

@(private = "file")
skip_ws :: proc(p: ^Parser) {
	for !at_end(p) && (peek(p) == ' ' || peek(p) == '\t') do p.pos += 1
}

@(private = "file")
skip_comment :: proc(p: ^Parser) {
	if !at_end(p) && peek(p) == '#' {
		for !at_end(p) && peek(p) != '\n' do p.pos += 1
	}
}

@(private = "file")
skip_ws_comments_newlines :: proc(p: ^Parser) {
	for !at_end(p) {
		c := peek(p)
		switch c {
		case ' ', '\t', '\r':
			p.pos += 1
		case '\n':
			p.pos += 1
			p.line += 1
		case '#':
			skip_comment(p)
		case:
			return
		}
	}
}

@(private = "file")
is_bare_key_char :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-'
}

// ---------------------------------------------------------------------------------------------
// Grammar

@(private = "file")
parse_key :: proc(p: ^Parser) -> (parts: [dynamic]string) {
	parts = make([dynamic]string)
	for {
		skip_ws(p)
		if at_end(p) {
			fail(p, "unexpected end of input in key")
			return
		}
		c := peek(p)
		if c == '"' || c == '\'' {
			s, ok := parse_string(p)
			if !ok do return
			append(&parts, s)
		} else {
			start := p.pos
			for !at_end(p) && is_bare_key_char(peek(p)) do p.pos += 1
			if p.pos == start {
				fail(p, "invalid key character %q", rune(c))
				return
			}
			append(&parts, p.src[start:p.pos])
		}
		skip_ws(p)
		if !at_end(p) && peek(p) == '.' {
			p.pos += 1
			continue
		}
		return
	}
}

// Walk/create nested tables for all but the last key part.
@(private = "file")
descend :: proc(p: ^Parser, t: ^Table, parts: []string) -> ^Table {
	cur := t
	for part in parts {
		existing, found := cur[part]
		if !found {
			sub := new(Table)
			sub^ = make(Table)
			cur[part] = sub
			cur = sub
			continue
		}
		switch x in existing {
		case ^Table:
			cur = x
		case []Value:
			// array of tables: continue into the last element
			if len(x) > 0 {
				if last, is := x[len(x) - 1].(^Table); is {
					cur = last
					continue
				}
			}
			fail(p, "key %q is not a table", part)
			return cur
		case string, i64, f64, bool, Date:
			fail(p, "key %q is not a table", part)
			return cur
		}
	}
	return cur
}

@(private = "file")
parse_table_header :: proc(p: ^Parser) {
	p.pos += 1 // [
	is_array := false
	if peek(p) == '[' {
		is_array = true
		p.pos += 1
	}
	parts := parse_key(p)
	if p.err != nil do return
	if peek(p) != ']' {
		fail(p, "expected ']' after table name")
		return
	}
	p.pos += 1
	if is_array {
		if peek(p) != ']' {
			fail(p, "expected ']]' after array-of-tables name")
			return
		}
		p.pos += 1
	}
	skip_ws(p)
	skip_comment(p)

	parent := descend(p, p.root, parts[:len(parts) - 1])
	last := parts[len(parts) - 1]
	if is_array {
		sub := new(Table)
		sub^ = make(Table)
		existing, found := parent[last]
		arr: [dynamic]Value
		if found {
			old, is := existing.([]Value)
			if !is {
				fail(p, "key %q is not an array of tables", last)
				return
			}
			arr = make([dynamic]Value, 0, len(old) + 1)
			append(&arr, ..old)
		}
		append(&arr, sub)
		parent[last] = arr[:]
		p.current = sub
	} else {
		existing, found := parent[last]
		if found {
			sub, is := existing.(^Table)
			if !is {
				fail(p, "key %q already defined as a value", last)
				return
			}
			p.current = sub
		} else {
			sub := new(Table)
			sub^ = make(Table)
			parent[last] = sub
			p.current = sub
		}
	}
}

@(private = "file")
parse_keyval :: proc(p: ^Parser, t: ^Table) {
	parts := parse_key(p)
	if p.err != nil do return
	skip_ws(p)
	if peek(p) != '=' {
		fail(p, "expected '=' after key")
		return
	}
	p.pos += 1
	skip_ws(p)
	v := parse_value(p)
	if p.err != nil do return
	target := descend(p, t, parts[:len(parts) - 1])
	last := parts[len(parts) - 1]
	if last in target {
		fail(p, "duplicate key %q", last)
		return
	}
	target[last] = v
}

@(private = "file")
parse_value :: proc(p: ^Parser) -> Value {
	if at_end(p) {
		fail(p, "expected a value")
		return nil
	}
	c := peek(p)
	switch {
	case c == '"' || c == '\'':
		s, ok := parse_string(p)
		if !ok do return nil
		return s
	case c == '[':
		return parse_array(p)
	case c == '{':
		return parse_inline_table(p)
	case strings.has_prefix(p.src[p.pos:], "true"):
		p.pos += 4
		return true
	case strings.has_prefix(p.src[p.pos:], "false"):
		p.pos += 5
		return false
	case looks_like_date(p.src[p.pos:]):
		return parse_date(p)
	case c == '+' || c == '-' || (c >= '0' && c <= '9'):
		return parse_number(p)
	}
	fail(p, "unexpected character %q at start of value", rune(c))
	return nil
}

@(private = "file")
looks_like_date :: proc(s: string) -> bool {
	if len(s) < 10 do return false
	for i in 0 ..< 10 {
		c := s[i]
		if i == 4 || i == 7 {
			if c != '-' do return false
		} else if c < '0' || c > '9' {
			return false
		}
	}
	return true
}

@(private = "file")
parse_date :: proc(p: ^Parser) -> Value {
	start := p.pos
	s := p.src[start:]
	d: Date
	d.year, _ = strconv.parse_int(s[0:4])
	d.month, _ = strconv.parse_int(s[5:7])
	d.day, _ = strconv.parse_int(s[8:10])
	p.pos += 10
	// optional time part: T or space followed by a digit
	if !at_end(p) && (peek(p) == 'T' || (peek(p) == ' ' && peek(p, 1) >= '0' && peek(p, 1) <= '9')) {
		p.pos += 1
		for !at_end(p) {
			c := peek(p)
			if (c >= '0' && c <= '9') || c == ':' || c == '.' || c == '-' || c == '+' || c == 'Z' {
				p.pos += 1
			} else {
				break
			}
		}
	}
	d.raw = p.src[start:p.pos]
	return d
}

@(private = "file")
parse_number :: proc(p: ^Parser) -> Value {
	start := p.pos
	is_float := false
	for !at_end(p) {
		c := peek(p)
		if (c >= '0' && c <= '9') || c == '_' || c == '+' || c == '-' {
			p.pos += 1
		} else if c == '.' || c == 'e' || c == 'E' {
			is_float = true
			p.pos += 1
		} else {
			break
		}
	}
	text, _ := strings.remove_all(p.src[start:p.pos], "_")
	if is_float {
		f, ok := strconv.parse_f64(text)
		if !ok {
			fail(p, "invalid float %q", text)
			return nil
		}
		return f
	}
	n, ok := strconv.parse_i64(text)
	if !ok {
		fail(p, "invalid integer %q", text)
		return nil
	}
	return n
}

@(private = "file")
parse_array :: proc(p: ^Parser) -> Value {
	p.pos += 1 // [
	items := make([dynamic]Value)
	for {
		skip_ws_comments_newlines(p)
		if at_end(p) {
			fail(p, "unterminated array")
			return nil
		}
		if peek(p) == ']' {
			p.pos += 1
			return items[:]
		}
		v := parse_value(p)
		if p.err != nil do return nil
		append(&items, v)
		skip_ws_comments_newlines(p)
		if peek(p) == ',' {
			p.pos += 1
		} else if peek(p) != ']' {
			fail(p, "expected ',' or ']' in array")
			return nil
		}
	}
}

@(private = "file")
parse_inline_table :: proc(p: ^Parser) -> Value {
	p.pos += 1 // {
	t := new(Table)
	t^ = make(Table)
	skip_ws(p)
	if peek(p) == '}' {
		p.pos += 1
		return t
	}
	for {
		skip_ws(p)
		parse_keyval(p, t)
		if p.err != nil do return nil
		skip_ws(p)
		if peek(p) == ',' {
			p.pos += 1
			continue
		}
		if peek(p) == '}' {
			p.pos += 1
			return t
		}
		fail(p, "expected ',' or '}' in inline table")
		return nil
	}
}

@(private = "file")
parse_string :: proc(p: ^Parser) -> (s: string, ok: bool) {
	quote := peek(p)
	multi := peek(p, 1) == quote && peek(p, 2) == quote
	if multi {
		p.pos += 3
		// a newline right after the opening delimiter is trimmed
		if peek(p) == '\r' do p.pos += 1
		if peek(p) == '\n' {
			p.pos += 1
			p.line += 1
		}
	} else {
		p.pos += 1
	}

	b := strings.builder_make()
	for {
		if at_end(p) {
			fail(p, "unterminated string")
			return "", false
		}
		c := peek(p)
		if c == quote {
			if !multi {
				p.pos += 1
				return strings.to_string(b), true
			}
			if peek(p, 1) == quote && peek(p, 2) == quote {
				p.pos += 3
				return strings.to_string(b), true
			}
		}
		if c == '\n' {
			if !multi {
				fail(p, "newline in single-line string")
				return "", false
			}
			p.line += 1
		}
		if c == '\\' && quote == '"' {
			p.pos += 1
			e := peek(p)
			p.pos += 1
			switch e {
			case 'n':
				strings.write_byte(&b, '\n')
			case 't':
				strings.write_byte(&b, '\t')
			case 'r':
				strings.write_byte(&b, '\r')
			case '"':
				strings.write_byte(&b, '"')
			case '\\':
				strings.write_byte(&b, '\\')
			case 'u', 'U':
				n := 4 if e == 'u' else 8
				if p.pos + n > len(p.src) {
					fail(p, "bad unicode escape")
					return "", false
				}
				code, cok := strconv.parse_u64_of_base(p.src[p.pos:p.pos + n], 16)
				if !cok {
					fail(p, "bad unicode escape")
					return "", false
				}
				p.pos += n
				buf, w := utf8.encode_rune(rune(code))
				strings.write_bytes(&b, buf[:w])
			case '\n':
				// line-ending backslash in multi-line strings: trim following whitespace
				p.line += 1
				for !at_end(p) && (peek(p) == ' ' || peek(p) == '\t' || peek(p) == '\n' || peek(p) == '\r') {
					if peek(p) == '\n' do p.line += 1
					p.pos += 1
				}
			case:
				fail(p, "unknown escape \\%c", rune(e))
				return "", false
			}
			continue
		}
		strings.write_byte(&b, c)
		p.pos += 1
	}
}
