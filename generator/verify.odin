package generator

// verify: checks transcribed tables for misreadings (see TRANSCRIBING.md).
//
//   generator verify [<article.md> ...]      default: every article
//
// For each Markdown table it reads the header and checks every row:
//   - Year Low <= Low <= Last <= High <= Year High   (columns that are present)
//   - Low <= Close/Last <= High, Bid <= Ask
//   - Sales are whole numbers ("14,500"); a trailing "s" (full shares) or a leading "x" (ex-dividend) is fine
//   - prices parse ("57⅞", ".08¾", "*112½", "1.15")
// and lists every cell marked [?]. Then checks the boxes of every page those articles are on
// (overlaps, coverage per page; boxes_verify.odin). Prints one line per problem; fails if any.

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

import "../archive"

verify_articles :: proc(cfg: archive.Config, args: []string) -> bool {
	root := join_path(cfg.root, "articles")
	files := make([dynamic]string)
	if len(args) == 0 {
		walk_md(root, "", &files)
	} else {
		for a in args {
			rel := a
			if i := strings.index(a, "articles/"); i >= 0 do rel = a[i + len("articles/"):]
			append(&files, rel)
		}
	}
	problems, unsure, rows := 0, 0, 0
	for rel in files {
		data, err := os.read_entire_file(join_path(root, rel), context.allocator)
		if err != nil {
			fmt.eprintfln("articles/%s: cannot read: %v", rel, err)
			problems += 1
			continue
		}
		a, perr := archive.parse_article(rel, string(data))
		if perr != "" {
			fmt.eprintfln("articles/%s: %s", rel, perr)
			problems += 1
			continue
		}
		// Line numbers in the file: the body starts after the frontmatter.
		text := string(data)
		body_at := strings.index(text, a.body)
		first_line := strings.count(text[:max(body_at, 0)], "\n") + 1
		p, u, r := verify_body(fmt.aprintf("articles/%s", rel), a.body, first_line, trading_year(&a))
		problems += p
		unsure += u
		rows += r
	}
	overlaps := verify_boxes(root, files[:])
	problems += overlaps
	fmt.printfln("checked %s in %s: %s, %s marked [?], %s", plural(rows, "table row", "table rows"), plural(len(files), "article", "articles"), plural(problems, "problem", "problems"), plural(unsure, "cell", "cells"), plural(overlaps, "box overlap", "box overlaps"))
	return problems == 0
}

Columns :: struct {
	yr_high, yr_low, high, low, last, open, sales, bid, ask: int,
}

verify_body :: proc(name, body: string, first_line: int, year := 0) -> (problems, unsure, rows: int) {
	cols := Columns{-1, -1, -1, -1, -1, -1, -1, -1, -1}
	header: []string
	in_table := false
	for line, i in strings.split_lines(body) {
		lno := first_line + i
		l := strings.trim_space(line)
		if !strings.has_prefix(l, "|") {
			in_table = false
			continue
		}
		cells := table_cells(l)
		if !in_table {
			in_table = true
			header = cells
			cols = column_roles(cells, year)
			continue
		}
		if is_separator_row(cells) do continue
		rows += 1
		for c, ci in cells {
			if strings.contains(c, "[?]") {
				unsure += 1
				col := header[ci] if ci < len(header) else "?"
				fmt.printfln("%s:%d: unsure %s: \"%s\"", name, lno, col, c)
			}
		}
		if len(cells) != len(header) {
			fmt.printfln("%s:%d: %d cells, header has %d", name, lno, len(cells), len(header))
			problems += 1
			continue
		}
		get :: proc(cells: []string, col: int) -> (v: f64, present: bool, ok: bool) {
			if col < 0 || col >= len(cells) do return 0, false, true
			c := strings.trim_left(cells[col], "*")
			if is_blank_cell(c) || strings.contains(c, "[?]") do return 0, false, true
			v, ok = parse_price(c)
			return v, true, ok
		}
		vals: [6]f64
		have: [6]bool
		price_cols := [6]int{cols.yr_low, cols.low, cols.last, cols.high, cols.yr_high, cols.open}
		bad := false
		for col, k in price_cols {
			v, present, ok := get(cells, col)
			if !ok {
				fmt.printfln("%s:%d: %s \"%s\" is not a price", name, lno, header[col], cells[col])
				problems += 1
				bad = true
			}
			vals[k], have[k] = v, present && ok
		}
		if bad do continue
		// A seller's-option sale ("s. 10 d.") is left out of the 1929 range by the paper itself.
		sellers_option := false
		for h, i in header do if strings.to_lower(h, context.temp_allocator) == "stock" do sellers_option = quote_mark(cells[i]) == .Sellers_Option
		// Chain: yr_low <= low <= last <= high <= yr_high
		order := [5]int{0, 1, 2, 3, 4}
		for a in 0 ..< 5 do for b in a + 1 ..< 5 {
			ia, ib := order[a], order[b]
			if sellers_option && (ia == 0 || ib == 4) do continue
			if have[ia] && have[ib] && vals[ia] > vals[ib] + 1e-9 {
				fmt.printfln("%s:%d: %s %s is above %s %s", name, lno, header[price_cols[ia]], cells[price_cols[ia]], header[price_cols[ib]], cells[price_cols[ib]])
				problems += 1
			}
		}
		if have[5] {
			if have[1] && vals[5] < vals[1] - 1e-9 do problems += report(name, lno, header, cells, cols.open, cols.low, "below")
			if have[3] && vals[5] > vals[3] + 1e-9 do problems += report(name, lno, header, cells, cols.open, cols.high, "above")
		}
		bv, bp, bok := get(cells, cols.bid)
		av, ap, aok := get(cells, cols.ask)
		if bp && ap && bok && aok && bv > av + 1e-9 do problems += report(name, lno, header, cells, cols.bid, cols.ask, "above")
		if cols.sales >= 0 {
			s := cells[cols.sales]
			if !is_blank_cell(s) && !strings.contains(s, "[?]") && !is_whole_number(sales_figure(s)) {
				fmt.printfln("%s:%d: Sales \"%s\" is not a whole number", name, lno, s)
				problems += 1
			}
		}
	}
	return
}

report :: proc(name: string, lno: int, header, cells: []string, a, b: int, rel: string) -> int {
	fmt.printfln("%s:%d: %s %s is %s %s %s", name, lno, header[a], cells[a], rel, header[b], cells[b])
	return 1
}

// Header names -> roles. Names are listed in TRANSCRIBING.md. With the trading year given, a range of
// another year ("1928 High" in the tables of January 1929) gets no role: the day may pass it.
column_roles :: proc(header: []string, year := 0) -> Columns {
	c := Columns{-1, -1, -1, -1, -1, -1, -1, -1, -1}
	for h, i in header {
		l := strings.to_lower(h, context.temp_allocator)
		switch {
		case year != 0 && other_year_range(l, year):
		case strings.has_prefix(l, "prev"):
		// "Prev. 1929 High", "Prev. Close" (Evening Star): figures from before the day, no role
		case strings.has_suffix(l, " high") && l != "high":
			c.yr_high = i // "1929 High", "Year High"
		case strings.has_suffix(l, " low") && l != "low":
			c.yr_low = i
		case l == "high":
			c.high = i
		case l == "low":
			c.low = i
		case l == "last" || l == "close" || is_clock_time(l):
			c.last = i
		case l == "open" || l == "first":
			c.open = i
		case l == "sales":
			c.sales = i
		case l == "bid":
			c.bid = i
		case l == "ask" || l == "asked":
			c.ask = i
		}
	}
	return c
}

// The year of a day's table, 0 for any other table (a yearly review in January is about the year before).
trading_year :: proc(a: ^archive.Article) -> int {
	date, found, period, _ := quote_context(a)
	return date.year if found && period == "day" else 0
}

// "1928 high" or "1928 low" when the table's trading year is not 1928.
other_year_range :: proc(l: string, year: int) -> bool {
	if len(l) < 5 || l[4] != ' ' do return false
	if tail := l[5:]; tail != "high" && tail != "low" do return false
	y, ok := strconv.parse_int(l[:4], 10)
	return ok && y != year
}

// "2:20", "2:30": an afternoon paper that went to press before the Exchange closed heads its last
// price with the hour instead of "Close".
is_clock_time :: proc(h: string) -> bool {
	colon := strings.index_byte(h, ':')
	if colon < 1 || colon > 2 || len(h) != colon + 3 do return false
	for ch, i in transmute([]u8)h do if i != colon && (ch < '0' || ch > '9') do return false
	return true
}

// "", "..", "....", "…": the paper printed no figure.
is_blank_cell :: proc(c: string) -> bool {
	s := strings.trim_space(c)
	if s == "…" do return true
	for ch in transmute([]u8)s do if ch != '.' do return false
	return true
}

is_whole_number :: proc(s: string) -> bool {
	digits := 0
	for ch in transmute([]u8)s {
		switch ch {
		case '0' ..= '9':
			digits += 1
		case ',':
		case:
			return false
		}
	}
	return digits > 0
}

// "57⅞" -> 57.875, ".08¾" -> 0.0875, "*112½" -> 112.5, "1.15" -> 1.15.
// Leading marks (*, †, ‡, §) are footnote signs and are ignored.
parse_price :: proc(text: string) -> (v: f64, ok: bool) {
	s := strings.trim_space(text)
	for {
		trimmed := false
		for mark in ([]string{"*", "†", "‡", "§", "xr", "x", "a", "b"}) {
			if strings.has_prefix(s, mark) && len(s) > len(mark) {
				s = s[len(mark):]
				trimmed = true
			}
		}
		if !trimmed do break
	}
	// Sixteenths and thirty-seconds have no glyph: "7/16", "2 7/16" (whole part before a space).
	if slash := strings.index_byte(s, '/'); slash > 0 {
		whole := 0.0
		f := s
		if sp := strings.last_index_byte(s, ' '); sp > 0 {
			w, wok := strconv.parse_int(strings.trim_space(s[:sp]))
			if !wok do return 0, false
			whole, f = f64(w), s[sp + 1:]
			slash = strings.index_byte(f, '/')
		}
		num, nok := strconv.parse_int(f[:slash])
		den, dok := strconv.parse_int(f[slash + 1:])
		if !nok || !dok || den <= 0 || num < 0 || num >= den do return 0, false
		return whole + f64(num) / f64(den), true
	}
	FRACTIONS := [?]struct {
		glyph: string,
		value: f64,
	}{{"½", 0.5}, {"¼", 0.25}, {"¾", 0.75}, {"⅛", 0.125}, {"⅜", 0.375}, {"⅝", 0.625}, {"⅞", 0.875}, {"1/16", 0.0625}, {"1/32", 0.03125}}
	frac := 0.0
	for f in FRACTIONS {
		if strings.has_suffix(s, f.glyph) {
			frac = f.value
			s = s[:len(s) - len(f.glyph)]
			break
		}
	}
	s = strings.trim_space(s)
	if s == "" do return frac, frac > 0
	// Decimal prices with a fraction: ".08¾" means 0.08 + ¾ of a cent.
	if strings.contains(s, ".") {
		base, bok := strconv.parse_f64(s)
		if !bok do return 0, false
		decimals := len(s) - strings.index(s, ".") - 1
		unit := 1.0
		for _ in 0 ..< decimals do unit /= 10
		return base + frac * unit, true
	}
	n, nok := strconv.parse_int(s)
	if !nok do return 0, false
	return f64(n) + frac, true
}

// The digits of a Sales cell: the Star prints "4313s" for a count of single shares and "x 15" for a stock that went ex-dividend.
sales_figure :: proc(s: string) -> string {
	// Letters before the figure: xr ex rights, x ex dividend; in 1963 also z (sales in full) and
	// y (ex dividend and sales in full).
	t := s
	for mark in ([]string{"xr", "x", "z", "y"}) do if strings.has_prefix(t, mark) {
		t = t[len(mark):]
		break
	}
	return strings.trim_space(strings.trim_suffix(t, "s"))
}
