package archive

// A small Markdown renderer for article text, with no system dependencies.
//
// Blocks: paragraphs, ATX headings (#..######), blockquotes (>), unordered (- * +) and
// ordered (1.) lists, horizontal rules (--- *** ___), pipe tables (| a | b | with a
// |---|:-:| separator row), blank-line separation. A line ending in two spaces or a
// backslash is a hard break.
// Inline: **strong**, *em* / _em_, `code`, [text](url), backslash escapes. All other
// text is HTML-escaped; raw HTML is not passed through.

import "core:strings"

markdown_to_html :: proc(src: string, allocator := context.allocator) -> string {
	context.allocator = allocator
	b := strings.builder_make()
	lines := strings.split_lines(strings.trim_right_space(src))
	i := 0
	for i < len(lines) {
		line := strings.trim_right(lines[i], "\r")
		t := strings.trim_space(line)
		switch {
		case t == "":
			i += 1
		case is_rule(t):
			strings.write_string(&b, "<hr>\n")
			i += 1
		case strings.has_prefix(t, "#"):
			level := 0
			for level < len(t) && t[level] == '#' do level += 1
			if level <= 6 && (level == len(t) || t[level] == ' ') {
				text := strings.trim(t[level:], " #")
				strings.write_string(&b, "<h")
				strings.write_byte(&b, u8('0' + level))
				strings.write_byte(&b, '>')
				write_inline(&b, text)
				strings.write_string(&b, "</h")
				strings.write_byte(&b, u8('0' + level))
				strings.write_string(&b, ">\n")
				i += 1
			} else {
				i = paragraph(&b, lines, i)
			}
		case strings.has_prefix(t, ">"):
			inner := make([dynamic]string)
			for i < len(lines) {
				lt := strings.trim_space(lines[i])
				if !strings.has_prefix(lt, ">") do break
				lt = lt[1:]
				if strings.has_prefix(lt, " ") do lt = lt[1:]
				append(&inner, lt)
				i += 1
			}
			strings.write_string(&b, "<blockquote>\n")
			strings.write_string(&b, markdown_to_html(strings.join(inner[:], "\n")))
			strings.write_string(&b, "</blockquote>\n")
		case list_item(t) != .None:
			i = list(&b, lines, i)
		case strings.has_prefix(t, "|") && i + 1 < len(lines) && is_table_separator(strings.trim_space(lines[i + 1])):
			i = table(&b, lines, i)
		case:
			i = paragraph(&b, lines, i)
		}
	}
	return strings.to_string(b)
}

@(private = "file")
is_rule :: proc(t: string) -> bool {
	if len(t) < 3 do return false
	c := t[0]
	if c != '-' && c != '*' && c != '_' do return false
	n := 0
	for ch in transmute([]u8)t {
		if ch == c {
			n += 1
		} else if ch != ' ' {
			return false
		}
	}
	return n >= 3
}

@(private = "file")
List_Kind :: enum {
	None,
	Bullet,
	Ordered,
}

@(private = "file")
list_item :: proc(t: string) -> List_Kind {
	if len(t) >= 2 && (t[0] == '-' || t[0] == '*' || t[0] == '+') && t[1] == ' ' do return .Bullet
	i := 0
	for i < len(t) && t[i] >= '0' && t[i] <= '9' do i += 1
	if i > 0 && i + 1 < len(t) && (t[i] == '.' || t[i] == ')') && t[i + 1] == ' ' do return .Ordered
	return .None
}

@(private = "file")
item_text :: proc(t: string) -> string {
	sp := strings.index_byte(t, ' ')
	return strings.trim_space(t[sp + 1:])
}

@(private = "file")
list :: proc(b: ^strings.Builder, lines: []string, start: int) -> int {
	kind := list_item(strings.trim_space(lines[start]))
	tag := "ul" if kind == .Bullet else "ol"
	strings.write_string(b, "<")
	strings.write_string(b, tag)
	strings.write_string(b, ">\n")
	i := start
	for i < len(lines) {
		t := strings.trim_space(lines[i])
		if list_item(t) != kind do break
		text := item_text(t)
		i += 1
		// continuation lines (indented, non-empty, not a new item)
		for i < len(lines) {
			nt := strings.trim_space(lines[i])
			if nt == "" || list_item(nt) != .None || !(strings.has_prefix(lines[i], " ") || strings.has_prefix(lines[i], "\t")) do break
			text = strings.concatenate({text, " ", nt})
			i += 1
		}
		strings.write_string(b, "<li>")
		write_inline(b, text)
		strings.write_string(b, "</li>\n")
	}
	strings.write_string(b, "</")
	strings.write_string(b, tag)
	strings.write_string(b, ">\n")
	return i
}

@(private = "file")
is_table_separator :: proc(t: string) -> bool {
	if !strings.contains(t, "-") do return false
	for ch in transmute([]u8)t {
		if ch != '|' && ch != '-' && ch != ':' && ch != ' ' do return false
	}
	return true
}

@(private = "file")
split_row :: proc(t: string) -> []string {
	s := strings.trim_space(t)
	if strings.has_prefix(s, "|") do s = s[1:]
	if strings.has_suffix(s, "|") do s = s[:len(s) - 1]
	cells := strings.split(s, "|")
	for &c in cells do c = strings.trim_space(c)
	return cells
}

@(private = "file")
table :: proc(b: ^strings.Builder, lines: []string, start: int) -> int {
	head := split_row(lines[start])
	seps := split_row(lines[start + 1])
	align := make([]string, len(head))
	for i in 0 ..< min(len(seps), len(head)) {
		sp := seps[i]
		left := strings.has_prefix(sp, ":")
		right := strings.has_suffix(sp, ":")
		if left && right {
			align[i] = ` style="text-align:center"`
		} else if right {
			align[i] = ` style="text-align:right"`
		}
	}
	strings.write_string(b, "<div class=\"table\"><table>\n<thead><tr>")
	for c, i in head {
		strings.write_string(b, "<th")
		strings.write_string(b, align[i])
		strings.write_string(b, ">")
		write_inline(b, c)
		strings.write_string(b, "</th>")
	}
	strings.write_string(b, "</tr></thead>\n<tbody>\n")
	i := start + 2
	for i < len(lines) {
		t := strings.trim_space(lines[i])
		if !strings.has_prefix(t, "|") do break
		cells := split_row(t)
		strings.write_string(b, "<tr>")
		for col in 0 ..< len(head) {
			strings.write_string(b, "<td")
			strings.write_string(b, align[col])
			strings.write_string(b, ">")
			if col < len(cells) do write_inline(b, cells[col])
			strings.write_string(b, "</td>")
		}
		strings.write_string(b, "</tr>\n")
		i += 1
	}
	strings.write_string(b, "</tbody>\n</table></div>\n")
	return i
}

@(private = "file")
paragraph :: proc(b: ^strings.Builder, lines: []string, start: int) -> int {
	i := start
	strings.write_string(b, "<p>")
	first := true
	for i < len(lines) {
		raw := strings.trim_right(lines[i], "\r")
		t := strings.trim_space(raw)
		if t == "" do break
		if !first && (is_rule(t) || strings.has_prefix(t, "#") || strings.has_prefix(t, ">") || list_item(t) != .None || strings.has_prefix(t, "|")) do break
		hard := strings.has_suffix(raw, "  ") || strings.has_suffix(t, "\\")
		if strings.has_suffix(t, "\\") do t = t[:len(t) - 1]
		if !first do strings.write_byte(b, '\n')
		write_inline(b, t)
		if hard do strings.write_string(b, "<br>")
		first = false
		i += 1
	}
	strings.write_string(b, "</p>\n")
	return i
}

@(private = "file")
write_escaped_byte :: proc(b: ^strings.Builder, c: u8) {
	switch c {
	case '&':
		strings.write_string(b, "&amp;")
	case '<':
		strings.write_string(b, "&lt;")
	case '>':
		strings.write_string(b, "&gt;")
	case '"':
		strings.write_string(b, "&quot;")
	case:
		strings.write_byte(b, c)
	}
}

@(private = "file")
write_escaped :: proc(b: ^strings.Builder, s: string) {
	for c in transmute([]u8)s do write_escaped_byte(b, c)
}

@(private = "file")
safe_url :: proc(url: string) -> bool {
	u := strings.to_lower(strings.trim_space(url), context.temp_allocator)
	return strings.has_prefix(u, "http://") || strings.has_prefix(u, "https://") || strings.has_prefix(u, "/") || strings.has_prefix(u, "#") || strings.has_prefix(u, "mailto:")
}

@(private = "file")
write_inline :: proc(b: ^strings.Builder, s: string) {
	i := 0
	for i < len(s) {
		c := s[i]
		switch {
		case c == '\\' && i + 1 < len(s) && strings.index_byte("\\`*_[]()#+-.!|>", s[i + 1]) >= 0:
			write_escaped_byte(b, s[i + 1])
			i += 2
		case c == '`':
			end := strings.index_byte(s[i + 1:], '`')
			if end < 0 {
				write_escaped_byte(b, c)
				i += 1
			} else {
				strings.write_string(b, "<code>")
				write_escaped(b, s[i + 1:i + 1 + end])
				strings.write_string(b, "</code>")
				i += end + 2
			}
		case c == '*' && i + 1 < len(s) && s[i + 1] == '*':
			end := strings.index(s[i + 2:], "**")
			if end <= 0 {
				write_escaped(b, "**")
				i += 2
			} else {
				strings.write_string(b, "<strong>")
				write_inline(b, s[i + 2:i + 2 + end])
				strings.write_string(b, "</strong>")
				i += end + 4
			}
		case (c == '*' || c == '_') && i + 1 < len(s) && s[i + 1] != ' ' && (c == '*' || i == 0 || !is_word(s[i - 1])):
			end := strings.index_byte(s[i + 1:], c)
			if end <= 0 || (c == '_' && i + 2 + end < len(s) && is_word(s[i + 2 + end])) {
				write_escaped_byte(b, c)
				i += 1
			} else {
				strings.write_string(b, "<em>")
				write_inline(b, s[i + 1:i + 1 + end])
				strings.write_string(b, "</em>")
				i += end + 2
			}
		case c == '[':
			close := strings.index_byte(s[i:], ']')
			if close > 0 && i + close + 1 < len(s) && s[i + close + 1] == '(' {
				paren := strings.index_byte(s[i + close + 1:], ')')
				if paren > 0 {
					text := s[i + 1:i + close]
					url := s[i + close + 2:i + close + 1 + paren]
					if safe_url(url) {
						strings.write_string(b, `<a href="`)
						write_escaped(b, strings.trim_space(url))
						strings.write_string(b, `">`)
						write_inline(b, text)
						strings.write_string(b, "</a>")
					} else {
						write_inline(b, text)
					}
					i += close + 2 + paren
					continue
				}
			}
			write_escaped_byte(b, c)
			i += 1
		case:
			write_escaped_byte(b, c)
			i += 1
		}
	}
}

@(private = "file")
is_word :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
}
