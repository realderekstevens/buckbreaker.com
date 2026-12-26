package generator

// Stock quotes dataset: every row of every article table that has a `Stock` column.
//
// Each row becomes one Quote: the trading date (read from the article's title or first lines,
// e.g. "Monday, October 28, 1929" or "Week Ended October 26, 1929"), whether it is a day's or
// a week's figures, the exchange, the paper and page, the stock name as printed (and with a
// "Do" ditto resolved to the row above), and every price column both as printed and as a
// number. Cells marked [?] keep their text but get no number, and are listed in `unsure`.
//
// The build writes the rows to data/quotes.csv. Design: DESIGN.md, "Stock quotes".

import "core:fmt"
import "core:strings"

import "../archive"

Quote_Field :: enum {
	Year_High,
	Year_Low,
	Open,
	High,
	Low,
	Last,
	Net,
	Bid,
	Ask,
	Sales,
}

QUOTE_FIELD_NAMES := [Quote_Field]string {
	.Year_High = "year_high",
	.Year_Low  = "year_low",
	.Open      = "open",
	.High      = "high",
	.Low       = "low",
	.Last      = "last",
	.Net       = "net",
	.Bid       = "bid",
	.Ask       = "ask",
	.Sales     = "sales",
}

Quote_Cell :: struct {
	text:   string, // as printed; "" when the table has no such column
	value:  f64,
	has:    bool, // value is a number (not blank, not "..", not [?])
	unsure: bool, // marked [?]
}

Quote :: struct {
	trade_date: archive.Date,
	date_found: bool, // false: no date in the title or first lines, trade_date is the paper's date
	period:     string, // "day" | "week" | "year" | "summary" (a table quoted inside a news story)
	exchange:   string, // "NYSE" | "Curb" | ""
	pub_date:   archive.Date,
	paper:      string,
	page:       int, // the article's first page
	article:    string, // path under articles/
	line:       int, // line in the article body (1 = first body line)
	printed:    string, // Stock cell as printed
	resolved:   string, // with "Do" replaced by the stock above
	div:        string,
	security:   string, // securities.toml id, "" when unmapped
	partial:    bool, // the table stops before the close (header "2:20"): Last is that hour's price
	cells:      [Quote_Field]Quote_Cell,
}

// Appends one Quote per row of every table in the article whose header has a `Stock` column.
extract_quotes :: proc(a: ^archive.Article, out: ^[dynamic]Quote) {
	date, found, period, exchange := quote_context(a)
	roles: [Quote_Field]int
	stock_col, div_col := -1, -1
	header: []string
	in_table, quoting := false, false
	base := "" // last stock name that was not a ditto
	for line, i in strings.split_lines(a.body) {
		l := strings.trim_space(line)
		if !strings.has_prefix(l, "|") {
			in_table = false
			continue
		}
		cells := table_cells(l)
		if !in_table {
			in_table = true
			header = cells
			stock_col, div_col = -1, -1
			for h, ci in header {
				switch strings.to_lower(h, context.temp_allocator) {
				case "stock":
					stock_col = ci
				case "div":
					div_col = ci
				}
			}
			quoting = stock_col >= 0
			if quoting {
				c := column_roles(header, date.year if found && period == "day" else 0)
				roles = {
					.Year_High = c.yr_high,
					.Year_Low  = c.yr_low,
					.Open      = c.open,
					.High      = c.high,
					.Low       = c.low,
					.Last      = c.last,
					.Net       = -1,
					.Bid       = c.bid,
					.Ask       = c.ask,
					.Sales     = c.sales,
				}
				for h, ci in header do if strings.to_lower(h, context.temp_allocator) == "net" do roles[.Net] = ci
			}
			base = ""
			continue
		}
		if !quoting || is_separator_row(cells) do continue

		q := Quote {
			trade_date = date,
			date_found = found,
			period     = period,
			exchange   = exchange,
			pub_date   = a.date,
			paper      = a.code,
			page       = a.page,
			article    = a.path,
			line       = i + 1,
		}
		q.printed = cells[stock_col] if stock_col < len(cells) else ""
		q.resolved = q.printed
		if q.printed == "Do" || strings.has_prefix(q.printed, "Do ") {
			if base != "" do q.resolved = strings.concatenate({base, q.printed[2:]})
		} else {
			base = q.printed
		}
		if div_col >= 0 && div_col < len(cells) do q.div = cells[div_col]
		for f in Quote_Field {
			col := roles[f]
			if col < 0 || col >= len(cells) do continue
			q.cells[f] = quote_cell(cells[col], f)
		}
		// The site calls Last the close, so a price from before the close carries its hour.
		if c := roles[.Last]; c >= 0 && c < len(header) && is_clock_time(header[c]) {
			q.partial = true
			if q.cells[.Last].text != "" do q.cells[.Last].text = fmt.aprintf("%s (%s)", q.cells[.Last].text, header[c])
		}
		append(out, q)
	}
}

quote_cell :: proc(text: string, f: Quote_Field) -> (c: Quote_Cell) {
	c.text = strings.trim_space(text)
	if strings.contains(c.text, "[?]") {
		c.unsure = true
		return
	}
	if is_blank_cell(c.text) {
		// ".." in the Net column is "unchanged"; elsewhere it means no figure.
		if f == .Net && c.text != "" {
			c.value, c.has = 0, true
		}
		return
	}
	switch f {
	case .Sales:
		// The Star marks sales given in single shares "7,110s".
		if is_whole_number(sales_figure(c.text)) {
			n := 0
			for ch in transmute([]u8)c.text do if ch >= '0' && ch <= '9' do n = n * 10 + int(ch - '0')
			c.value, c.has = f64(n), true
		}
	case .Net:
		s := c.text
		sign := 1.0
		if strings.has_prefix(s, "-") {
			sign, s = -1, s[1:]
		} else if strings.has_prefix(s, "−") {
			sign, s = -1, s[len("−"):]
		} else if strings.has_prefix(s, "+") {
			s = s[1:]
		}
		if v, ok := parse_price(s); ok do c.value, c.has = sign * v, true
	case .Year_High, .Year_Low, .Open, .High, .Low, .Last, .Bid, .Ask:
		if v, ok := parse_price(c.text); ok do c.value, c.has = v, true
	}
	return
}

// Trading date, period and exchange, read from the title, then the first lines of the body.
quote_context :: proc(a: ^archive.Article) -> (date: archive.Date, found: bool, period, exchange: string) {
	head := a.title
	lines := strings.split_lines(a.body)
	for l, i in lines {
		if i >= 3 do break
		head = strings.concatenate({head, "\n", l})
	}
	lower := strings.to_lower(head)
	period = "week" if strings.contains(lower, "week ended") || strings.contains(lower, "week ending") else "day"
	if strings.contains(lower, "year ended") do period = "year"
	switch {
	case strings.contains(lower, "curb"):
		exchange = "Curb"
	case strings.contains(lower, "new york stock exchange") || strings.contains(lower, "stock exchange"):
		exchange = "NYSE"
	}
	date, found = find_written_date(head)
	if !found do date = a.date
	if a.kind == "story" {
		// A story's table is a selection ("the most drastic changes ... yesterday"), not the day's
		// list: it neither has to map in full nor may clash with the stock-table page's rows. Unless
		// a date is written, it is the previous trading day's (a morning paper; no Sunday trading).
		period = "summary"
		if !found do date = previous_trading_day(a.date)
	}
	return
}

// The day before d that is not a Sunday or Christmas.
previous_trading_day :: proc(d: archive.Date) -> archive.Date {
	p := d
	for {
		p.day -= 1
		if p.day < 1 {
			p.month -= 1
			if p.month < 1 do p.year, p.month = p.year - 1, 12
			p.day = archive.days_in_month(p.year, p.month)
		}
		if p.month == 12 && p.day == 25 do continue
		if weekday(p.year, p.month, p.day) != 0 do return p
	}
}

// Finds the first "October 28, 1929" or "Oct. 26, 1929" in text.
find_written_date :: proc(text: string) -> (d: archive.Date, ok: bool) {
	words := strings.fields(text, context.temp_allocator)
	for w, i in words {
		m := month_number(w)
		if m == 0 || i + 2 >= len(words) do continue
		day, dok := parse_int(strings.trim_right(words[i + 1], ","))
		year, yok := parse_int(strings.trim_right(words[i + 2], ".,:;"))
		if !dok || !yok || day < 1 || day > 31 || year < 1700 || year > 2100 do continue
		return archive.Date{year = year, month = m, day = day}, true
	}
	return {}, false
}

month_number :: proc(word: string) -> int {
	w := strings.to_lower(strings.trim_right(word, ".,"), context.temp_allocator)
	if len(w) < 3 do return 0
	for name, i in MONTHS {
		full := strings.to_lower(name, context.temp_allocator)
		if w == full || (len(w) >= 3 && strings.has_prefix(full, w) && len(w) <= 4) do return i + 1
	}
	if w == "sept" do return 9
	return 0
}

iso_date :: proc(d: archive.Date) -> string {return fmt.aprintf("%04d-%02d-%02d", d.year, d.month, d.day)}

// A number for the CSV: 57.875, 0.0875, 14500.
quote_number :: proc(v: f64) -> string {
	s := fmt.aprintf("%.5f", v)
	s = strings.trim_right(s, "0")
	s = strings.trim_right(s, ".")
	if s == "" || s == "-" do s = "0"
	return s
}

csv_field :: proc(b: ^strings.Builder, s: string) {
	if strings.contains_any(s, ",\"\n") {
		fmt.sbprint(b, `"`)
		for ch in s {
			if ch == '"' do fmt.sbprint(b, `"`)
			fmt.sbprint(b, ch)
		}
		fmt.sbprint(b, `"`)
	} else {
		fmt.sbprint(b, s)
	}
}

quotes_csv :: proc(quotes: []Quote) -> string {
	b := strings.builder_make()
	fmt.sbprint(&b, "trade_date,period,exchange,paper,pub_date,page,article,line,printed,resolved,security,div")
	for f in Quote_Field do fmt.sbprintf(&b, ",%s", QUOTE_FIELD_NAMES[f])
	for f in Quote_Field do fmt.sbprintf(&b, ",%s_printed", QUOTE_FIELD_NAMES[f])
	fmt.sbprint(&b, ",unsure,date_found\n")
	for &q in quotes {
		fmt.sbprintf(&b, "%s,%s,%s,%s,%s,%d,", iso_date(q.trade_date), q.period, q.exchange, q.paper, iso_date(q.pub_date), q.page)
		csv_field(&b, q.article)
		fmt.sbprintf(&b, ",%d,", q.line)
		csv_field(&b, q.printed)
		fmt.sbprint(&b, ",")
		csv_field(&b, q.resolved)
		fmt.sbprint(&b, ",")
		csv_field(&b, q.security)
		fmt.sbprint(&b, ",")
		csv_field(&b, q.div)
		for f in Quote_Field {
			fmt.sbprint(&b, ",")
			if q.cells[f].has do fmt.sbprint(&b, quote_number(q.cells[f].value))
		}
		for f in Quote_Field {
			fmt.sbprint(&b, ",")
			csv_field(&b, q.cells[f].text)
		}
		unsure := make([dynamic]string, context.temp_allocator)
		for f in Quote_Field do if q.cells[f].unsure do append(&unsure, QUOTE_FIELD_NAMES[f])
		fmt.sbprintf(&b, ",%s,%s\n", strings.join(unsure[:], ";", context.temp_allocator), "yes" if q.date_found else "no")
	}
	return strings.to_string(b)
}

// All quotes in the site's articles, in date and article order.
site_quotes :: proc(s: ^Site) -> []Quote {
	out := make([dynamic]Quote)
	for day in s.days {
		for iss in day.issues {
			for a in iss.articles do extract_quotes(a, &out)
		}
	}
	for &q in out do map_quote(&s.securities, &q)
	return out[:]
}

write_quotes :: proc(s: ^Site, quotes: []Quote) -> bool {
	dir := join_path(s.cfg.out, "data")
	ensure_dir(dir) or_return
	return write_text(join_path(dir, "quotes.csv"), quotes_csv(quotes))
}
