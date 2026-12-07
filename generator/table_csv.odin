package generator

// CSV downloads for the tables in an article: each table of TABLE_CSV_MIN_ROWS rows or more is
// written next to the article page as <slug>.csv (the first such table) or <slug>-N.csv, and a
// link to it is put under the table.
//
// Cells are as printed, except that prices, changes and counts become plain numbers a spreadsheet
// can add up ("48½" -> 48.5, "-4¾" -> -4.75, "2,200" -> 2200, ".." -> empty). A cell marked [?]
// (not read with confidence) loses the mark and its column is named in the last column, "unsure".

import "core:fmt"
import "core:strconv"
import "core:strings"

TABLE_CSV_MIN_ROWS :: 5

Md_Table :: struct {
	head: []string,
	rows: [][]string,
}

// The tables of a markdown body in the order markdown_to_html renders them (a table inside a
// block quote included).
md_tables :: proc(body: string) -> []Md_Table {
	lines := strings.split_lines(body)
	for &l in lines {
		t := strings.trim_space(l)
		for strings.has_prefix(t, ">") do t = strings.trim_space(t[1:])
		l = t
	}
	out := make([dynamic]Md_Table)
	i := 0
	for i < len(lines) {
		if strings.has_prefix(lines[i], "|") && i + 1 < len(lines) && md_separator(lines[i + 1]) {
			t := Md_Table{head = md_cells(lines[i])}
			rows := make([dynamic][]string)
			i += 2
			for i < len(lines) && strings.has_prefix(lines[i], "|") {
				append(&rows, md_cells(lines[i]))
				i += 1
			}
			t.rows = rows[:]
			append(&out, t)
			continue
		}
		i += 1
	}
	return out[:]
}

@(private = "file")
md_separator :: proc(t: string) -> bool {
	if !strings.contains(t, "-") do return false
	for ch in transmute([]u8)t do if ch != '|' && ch != '-' && ch != ':' && ch != ' ' do return false
	return true
}

@(private = "file")
md_cells :: proc(t: string) -> []string {
	s := t
	if strings.has_prefix(s, "|") do s = s[1:]
	if strings.has_suffix(s, "|") do s = s[:len(s) - 1]
	cells := strings.split(s, "|")
	for &c in cells do c = strings.trim_space(c)
	return cells
}

// A printed cell as a CSV value, and whether it was marked [?].
csv_value :: proc(printed: string) -> (value: string, unsure: bool) {
	s := strings.trim_space(printed)
	if strings.contains(s, "[?]") {
		unsure = true
		s, _ = strings.replace_all(s, "[?]", "")
		s = strings.trim_space(s)
	}
	if s == ".." || s == "..." || s == "—" do return "", unsure
	// A count: digits with thousands commas.
	if digits := strings.trim_left(s, "-+"); digits != "" && strings.trim_left(digits, "0123456789,") == "" && strings.contains_any(digits, "0123456789") {
		plain, _ := strings.remove_all(s, ",")
		if strings.has_prefix(plain, "+") do plain = plain[1:]
		return plain, unsure
	}
	// A price or a change: an optional sign, then what parse_price reads.
	sign := 1.0
	body := s
	if strings.has_prefix(body, "-") || strings.has_prefix(body, "−") {
		sign = -1
		body = body[1:] if body[0] == '-' else body[len("−"):]
	} else if strings.has_prefix(body, "+") {
		body = body[1:]
	}
	if body != "" && (body[0] >= '0' && body[0] <= '9' || body[0] == '.' || strings.has_prefix(body, "½") || strings.has_prefix(body, "¼") || strings.has_prefix(body, "¾") || strings.has_prefix(body, "⅛") || strings.has_prefix(body, "⅜") || strings.has_prefix(body, "⅝") || strings.has_prefix(body, "⅞")) {
		if v, ok := parse_price(body); ok {
			return strings.trim_prefix(strconv.write_float(make([]u8, 32), sign * v, 'f', -1, 64), "+"), unsure
		}
	}
	return s, unsure
}

table_csv :: proc(t: Md_Table) -> string {
	b := strings.builder_make()
	for h, i in t.head {
		if i > 0 do strings.write_byte(&b, ',')
		csv_field(&b, h)
	}
	strings.write_string(&b, ",unsure\n")
	for row in t.rows {
		unsure := make([dynamic]string, context.temp_allocator)
		for i in 0 ..< len(t.head) {
			if i > 0 do strings.write_byte(&b, ',')
			cell := row[i] if i < len(row) else ""
			v, u := csv_value(cell)
			if u do append(&unsure, t.head[i])
			csv_field(&b, v)
		}
		strings.write_byte(&b, ',')
		csv_field(&b, strings.join(unsure[:], "; "))
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

// Writes the article's table CSVs into its page folder and returns the body HTML with a download
// link under each of those tables. If the tables found do not line up with the HTML, no links.
add_table_csvs :: proc(s: ^Site, url, slug, body, html: string) -> string {
	tables := md_tables(body)
	CLOSE :: "</table></div>\n"
	if len(tables) == 0 || strings.count(html, CLOSE) != len(tables) do return html
	dir := join_path(s.cfg.out, url)
	ensure_dir(dir)
	out := strings.builder_make()
	rest := html
	n := 0
	for t in tables {
		at := strings.index(rest, CLOSE)
		strings.write_string(&out, rest[:at + len(CLOSE)])
		rest = rest[at + len(CLOSE):]
		if len(t.rows) < TABLE_CSV_MIN_ROWS do continue
		n += 1
		name := fmt.aprintf("%s.csv", slug) if n == 1 else fmt.aprintf("%s-%d.csv", slug, n)
		if !write_text(join_path(dir, name), table_csv(t)) do continue
		fmt.sbprintfln(&out, `<p class="csv"><a class="btn" href="%s%s" download>Download CSV</a> <span class="note">%d rows · prices as decimals (48½ → 48.5) · cells marked [?] listed in the “unsure” column</span></p>`, url, name, len(t.rows))
	}
	strings.write_string(&out, rest)
	return strings.to_string(out)
}
