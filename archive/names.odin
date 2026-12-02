package archive

// Scan file names.
//
// Old (Hugo-era) names, as found in the originals folder:
//   1929-10-28-01.pdf                    untagged single page (page 1)
//   1929-10-28-nyt-10.pdf                tagged single page
//   1929-10-28-nyt.pdf                   whole issue (many pages, or a single unnumbered page)
//   anything else                        "odd": needs a manual entry in paper-map.toml
//
// Canonical names (the scans folder):
//   1929-10-28_nyt_p10.pdf               one page
//   issues/1929-10-28_nyt.pdf            whole issue, kept for download

import "core:fmt"
import "core:strconv"
import "core:strings"

Original_Kind :: enum {
	Page,
	Issue,
	Odd,
}

Original :: struct {
	file: string, // base name
	kind: Original_Kind,
	date: Date,
	tag:  string, // "" when untagged
	page: int, // Page only
}

is_leap_year :: proc(y: int) -> bool {
	return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
}

days_in_month :: proc(y, m: int) -> int {
	switch m {
	case 1, 3, 5, 7, 8, 10, 12:
		return 31
	case 4, 6, 9, 11:
		return 30
	case 2:
		return 29 if is_leap_year(y) else 28
	}
	return 0
}

date_valid :: proc(d: Date) -> bool {
	return d.year >= 1600 && d.year <= 2100 && d.month >= 1 && d.month <= 12 && d.day >= 1 && d.day <= days_in_month(d.year, d.month)
}

// Parses "YYYY-MM-DD" at the start of s. Does not check the calendar.
parse_date_prefix :: proc(s: string) -> (d: Date, ok: bool) {
	if len(s) < 10 || s[4] != '-' || s[7] != '-' do return {}, false
	for i in 0 ..< 10 {
		if i == 4 || i == 7 do continue
		if s[i] < '0' || s[i] > '9' do return {}, false
	}
	d.year, _ = strconv.parse_int(s[0:4])
	d.month, _ = strconv.parse_int(s[5:7])
	d.day, _ = strconv.parse_int(s[8:10])
	d.raw = s[0:10]
	return d, true
}

format_date :: proc(d: Date, allocator := context.allocator) -> string {
	return fmt.aprintf("%04d-%02d-%02d", d.year, d.month, d.day, allocator = allocator)
}

@(private = "file")
all_digits :: proc(s: string) -> bool {
	if len(s) == 0 do return false
	for c in transmute([]u8)s {
		if c < '0' || c > '9' do return false
	}
	return true
}

parse_original :: proc(name: string) -> Original {
	o := Original {
		file = name,
		kind = .Odd,
	}
	if !strings.has_suffix(name, ".pdf") do return o
	d, ok := parse_date_prefix(name)
	if !ok || len(name) < 16 || name[10] != '-' do return o
	rest := name[11:len(name) - 4]
	o.date = d
	if all_digits(rest) {
		o.kind = .Page
		o.page, _ = strconv.parse_int(rest)
		return o
	}
	dash := strings.last_index_byte(rest, '-')
	if dash > 0 && all_digits(rest[dash + 1:]) {
		o.kind = .Page
		o.tag = rest[:dash]
		o.page, _ = strconv.parse_int(rest[dash + 1:])
		return o
	}
	o.kind = .Issue
	o.tag = rest
	return o
}

// Default paper code for an old tag: lower case, '_' -> '-', archive.org "sim_" prefix dropped.
default_code :: proc(tag: string, allocator := context.allocator) -> string {
	t := tag
	if strings.has_prefix(t, "sim_") do t = t[4:]
	lower := strings.to_lower(t, allocator)
	out, _ := strings.replace_all(lower, "_", "-", allocator)
	return out
}

code_valid :: proc(code: string) -> bool {
	if len(code) == 0 do return false
	for c in transmute([]u8)code {
		if !((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-') do return false
	}
	return true
}

page_name :: proc(d: Date, code: string, page: int, allocator := context.allocator) -> string {
	return fmt.aprintf("%04d-%02d-%02d_%s_p%02d.pdf", d.year, d.month, d.day, code, page, allocator = allocator)
}

issue_name :: proc(d: Date, code: string, allocator := context.allocator) -> string {
	return fmt.aprintf("%04d-%02d-%02d_%s.pdf", d.year, d.month, d.day, code, allocator = allocator)
}

// Stem used for cache folders and URLs: "1929-10-28_nyt_p10".
page_stem :: proc(d: Date, code: string, page: int, allocator := context.allocator) -> string {
	return fmt.aprintf("%04d-%02d-%02d_%s_p%02d", d.year, d.month, d.day, code, page, allocator = allocator)
}

Scan_Page :: struct {
	file: string, // base name
	stem: string,
	date: Date,
	code: string,
	page: int,
}

parse_page_name :: proc(name: string) -> (s: Scan_Page, ok: bool) {
	if !strings.has_suffix(name, ".pdf") do return {}, false
	stem := name[:len(name) - 4]
	d := parse_date_prefix(stem) or_return
	if len(stem) < 14 || stem[10] != '_' do return {}, false
	rest := stem[11:]
	us := strings.last_index(rest, "_p")
	if us <= 0 do return {}, false
	code := rest[:us]
	num := rest[us + 2:]
	if !code_valid(code) || !all_digits(num) do return {}, false
	s.file = name
	s.stem = stem
	s.date = d
	s.code = code
	s.page, _ = strconv.parse_int(num)
	return s, true
}
