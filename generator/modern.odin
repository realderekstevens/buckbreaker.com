package generator

// Modern prices and real values on a security page (DESIGN.md, X4 and X5).
// A security with `prices = "market-data/<file>.csv"` (Nasdaq's historical-data columns, prices adjusted for splits) gets
// "Since <first year>": a yearly summary of today's prices under its ticker, and a table of real values,
// each price times CPI-U(latest month) / CPI-U(month of the price), so 1929 and today are in the
// same dollars. Per-share prices are only comparable through the share splits in between
// (`splits`), so the table also gives what one 1929 share became, and says when the splits
// recorded are not all of them.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

import "../archive"

CPI_FILE :: "market-data/cpi-u.csv"

Price_Day :: struct {
	date:                   string, // ISO
	close, open, high, low: f64,
	volume:                 f64,
}

Cpi :: struct {
	by_month:    map[string]f64, // "YYYY-MM" -> index
	last_month:  string,
	last_value:  f64,
}

// "1983-09-15 2:1" -> {"1983-09-15", 2}.
parse_split :: proc(text: string) -> (sp: Split, ok: bool) {
	parts := strings.fields(text)
	if len(parts) != 2 || len(parts[0]) != 10 do return {}, false
	ratio := strings.split(parts[1], ":")
	if len(ratio) != 2 do return {}, false
	n, nok := strconv.parse_f64(ratio[0])
	d, dok := strconv.parse_f64(ratio[1])
	if !nok || !dok || n <= 0 || d <= 0 do return {}, false
	return {parts[0], n / d}, true
}

// FRED CSV: observation_date,CPIAUCNS / 1913-01-01,9.800.
load_cpi :: proc(root: string) -> (cpi: Cpi, ok: bool) {
	data, err := os.read_entire_file(join_path(root, CPI_FILE), context.allocator)
	if err != nil do return {}, false
	for line, i in strings.split_lines(string(data)) {
		if i == 0 || line == "" do continue
		f := strings.split(strings.trim_space(line), ",")
		if len(f) < 2 || len(f[0]) < 7 do continue
		v, vok := strconv.parse_f64(f[1])
		if !vok do continue // FRED writes "." for a missing month
		month := f[0][:7]
		cpi.by_month[month] = v
		if month > cpi.last_month {
			cpi.last_month = month
			cpi.last_value = v
		}
	}
	return cpi, len(cpi.by_month) > 0
}

// CPI for the month of an ISO date; a month not published yet takes the latest one.
cpi_at :: proc(cpi: Cpi, date: string) -> (v: f64, month: string) {
	month = date[:7]
	if x, has := cpi.by_month[month]; has do return x, month
	return cpi.last_value, cpi.last_month
}

// Nasdaq CSV: Date,Close/Last,Volume,Open,High,Low / 12/21/2026,$167.93,2047732,$168.08,...
// Returned oldest first.
load_price_csv :: proc(path: string) -> (days: []Price_Day, ok: bool) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", path, err)
		return nil, false
	}
	money :: proc(s: string) -> (f64, bool) {return strconv.parse_f64(strings.trim_prefix(strings.trim_space(s), "$"))}
	out := make([dynamic]Price_Day)
	for line, i in strings.split_lines(string(data)) {
		if i == 0 || strings.trim_space(line) == "" do continue
		f := strings.split(strings.trim_space(line), ",")
		mdy := strings.split(f[0], "/") if len(f) > 0 else nil
		if len(f) < 6 || len(mdy) != 3 {
			fmt.eprintfln("%s:%d: expected Date,Close/Last,Volume,Open,High,Low", path, i + 1)
			return nil, false
		}
		m, _ := strconv.parse_int(mdy[0])
		d, _ := strconv.parse_int(mdy[1])
		y, _ := strconv.parse_int(mdy[2])
		p := Price_Day{date = fmt.aprintf("%04d-%02d-%02d", y, m, d)}
		c1, a := money(f[1])
		vol, b := strconv.parse_f64(f[2])
		o, c := money(f[3])
		h, e := money(f[4])
		l, g := money(f[5])
		if !(a && b && c && e && g) {
			fmt.eprintfln("%s:%d: a figure is not a number", path, i + 1)
			return nil, false
		}
		p.close, p.volume, p.open, p.high, p.low = c1, vol, o, h, l
		append(&out, p)
	}
	slice.sort_by(out[:], proc(x, y: Price_Day) -> bool {return x.date < y.date})
	return out[:], len(out) > 0
}

// How many shares one share held on `from` had become by `to`.
split_factor :: proc(splits: []Split, from, to: string) -> f64 {
	f := 1.0
	for sp in splits do if sp.date > from && sp.date <= to do f *= sp.ratio
	return f
}

dollars :: proc(v: f64) -> string {
	whole := fmt.aprintf("%.2f", v)
	dot := strings.index_byte(whole, '.')
	n, _ := strconv.parse_int(whole[:dot])
	return fmt.aprintf("$%s%s", thousands(n), whole[dot:])
}

// The last firm closing price printed, preferring the NYT's.
last_printed_close :: proc(daily: []Quote) -> (q: Quote, ok: bool) {
	for i := len(daily) - 1; i >= 0; i -= 1 {
		c := daily[i].cells[.Last]
		if c.has && !c.unsure {
			if ok && iso_date(daily[i].trade_date) < iso_date(q.trade_date) do break
			if !ok || daily[i].paper == "nyt" do q, ok = daily[i], true
		}
	}
	return
}

write_modern :: proc(s: ^Site, b: ^strings.Builder, sec: ^Security, daily: []Quote) -> bool {
	if sec.prices == "" do return true
	days, pok := load_price_csv(join_path(s.cfg.root, sec.prices))
	if !pok do return false
	cpi, cok := load_cpi(s.cfg.root)
	if !cok {
		fmt.eprintfln("%s: %s is missing or empty", sec.id, CPI_FILE)
		return false
	}
	ticker := sec.ticker if sec.ticker != "" else "today's ticker"
	price_file := sec.prices[strings.last_index_byte(sec.prices, '/') + 1:]
	dir := join_path(s.cfg.out, "data", "market")
	ensure_dir(dir) or_return
	for name in ([]string{price_file, "cpi-u.csv"}) {
		data, err := os.read_entire_file(join_path(s.cfg.root, "market-data", name), context.allocator)
		if err != nil do continue
		write_text(join_path(dir, name), string(data)) or_return
	}

	// One row per calendar year.
	Year :: struct {
		year:           string,
		first, last:    Price_Day,
		high, low, vol: f64,
		n:              int,
	}
	years := make([dynamic]Year)
	for d in days {
		y := d.date[:4]
		if len(years) == 0 || years[len(years) - 1].year != y do append(&years, Year{year = y, first = d, high = d.high, low = d.low})
		yr := &years[len(years) - 1]
		yr.last = d
		yr.high = max(yr.high, d.high)
		yr.low = min(yr.low, d.low)
		yr.vol += d.volume
		yr.n += 1
	}

	fmt.sbprintfln(b, `<h2>Since %s</h2>`, days[0].date[:4])
	fmt.sbprintfln(b, `<p>The same stock today trades as <strong>%s</strong>. Daily prices for %s to %s (<a href="/data/market/%s">%s</a>, from %s), one row per year. Prices and volumes are adjusted for share splits up to the last date.</p>`, esc(ticker), days[0].date, days[len(days) - 1].date, price_file, price_file, esc(sec.prices_source if sec.prices_source != "" else "Nasdaq"))
	fmt.sbprintln(b, `<div class="table"><table class="quotes"><thead><tr><th>Year</th><th>Days</th><th>High</th><th>Low</th><th>Last close</th><th>Average volume</th></tr></thead><tbody>`)
	for i := len(years) - 1; i >= 0; i -= 1 {
		yr := years[i]
		span := yr.year
		if i == 0 || i == len(years) - 1 do span = fmt.aprintf("%s (%s to %s)", yr.year, yr.first.date[5:], yr.last.date[5:])
		fmt.sbprintfln(b, `<tr><td>%s</td><td>%d</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>`, span, yr.n, dollars(yr.high), dollars(yr.low), dollars(yr.last.close), thousands(int(yr.vol / f64(yr.n))))
	}
	fmt.sbprintln(b, `</tbody></table></div>`)

	// Real values: every price brought to the latest CPI month.
	base_month := cpi.last_month
	q29, has29 := last_printed_close(main_year(daily))
	date29 := iso_date(q29.trade_date) if has29 else "1929-12-31"
	then := date29[:4]
	fmt.sbprintfln(b, `<h3>In %s dollars</h3>`, base_month[:4])
	fmt.sbprintfln(b, `<p>Each price as paid on the day, before any later split, times the rise in consumer prices since its month: CPI-U for %s divided by CPI-U for the month of the price (U.S. Bureau of Labor Statistics, all items, not seasonally adjusted; <a href="/data/market/cpi-u.csv">cpi-u.csv</a>, from the St. Louis Fed's FRED).</p>`, base_month)
	fmt.sbprintfln(b, `<div class="table"><table class="quotes"><thead><tr><th>Date</th><th>Price</th><th>CPI-U</th><th>Multiplier</th><th>Price in %s dollars</th><th>Shares per %s share</th><th>One %s share, %s dollars</th></tr></thead><tbody>`, base_month[:4], then, then, base_month[:4])
	row :: proc(b: ^strings.Builder, cpi: Cpi, base_month, label, date: string, price, shares: f64) {
		c, month := cpi_at(cpi, date)
		mult := cpi.by_month[base_month] / c
		note := "" if month == date[:7] else fmt.aprintf(" (CPI of %s)", month)
		fmt.sbprintfln(b, `<tr><td>%s</td><td>%s</td><td>%.3f%s</td><td>× %.2f</td><td>%s</td><td>%s</td><td>%s</td></tr>`, label, dollars(price), c, note, mult, dollars(price * mult), quote_number(shares), dollars(price * mult * shares))
	}
	if has29 do row(b, cpi, base_month, fmt.aprintf(`<a href="%s">%s</a> (printed %s)`, quote_article_url(q29), date29, esc(q29.cells[.Last].text)), date29, q29.cells[.Last].value, 1)
	for i in 0 ..< len(years) {
		yr := years[i]
		// The file's prices are adjusted for later splits; undo that, so the price is the one paid
		// that day and matches the shares held that day.
		paid := yr.last.close * split_factor(sec.splits, yr.last.date, days[len(days) - 1].date)
		row(b, cpi, base_month, yr.last.date, yr.last.date, paid, split_factor(sec.splits, date29, yr.last.date))
	}
	fmt.sbprintln(b, `</tbody></table></div>`)

	sp_text := make([dynamic]string)
	for sp in sec.splits do append(&sp_text, fmt.aprintf("%s %s-for-1", sp.date, quote_number(sp.ratio)))
	if len(sp_text) > 0 {
		fmt.sbprintfln(b, `<p class="note">Splits counted: %s (%s).`, strings.join(sp_text[:], ", "), esc(sec.splits_source))
	} else {
		fmt.sbprint(b, `<p class="note">No share splits are recorded for this stock.`)
	}
	if !sec.splits_complete do fmt.sbprintf(b, ` Splits and recapitalisations before the first of these are not yet known, so a %s share may have become more shares than shown, and the last column is a lower bound.`, then)
	fmt.sbprintln(b, ` Dividends are not counted. Real values use consumer prices only; other measures of inflation give other numbers.</p>`)
	return true
}

// The daily table again with every price brought to today's dollars: each figure times
// CPI-U(latest month) / CPI-U(month of the trading day). Sales are shares, so they are left out.
quote_table_real :: proc(b: ^strings.Builder, quotes: []Quote, cpi: Cpi, heading := true) {
	cols := [?]Quote_Field{.Open, .High, .Low, .Last, .Net, .Bid, .Ask, .Year_High, .Year_Low}
	heads := [?]string{"First", "High", "Low", "Last", "Net", "Bid", "Ask", "", ""}
	heads[7], heads[8] = year_heads(quotes)
	show: [len(cols)]bool
	for q in quotes do for f, i in cols do if q.cells[f].has do show[i] = true
	base := cpi.by_month[cpi.last_month]
	year := cpi.last_month[:4]
	if heading do fmt.sbprintfln(b, `<h2>Daily, in %s dollars</h2>`, year)
	if heading do fmt.sbprintfln(b, `<p>The same figures with inflation added: each one times CPI-U for %s divided by CPI-U for the month it was printed (U.S. Bureau of Labor Statistics, all items, not seasonally adjusted; <a href="/data/market/cpi-u.csv">cpi-u.csv</a>).</p>`, cpi.last_month)
	fmt.sbprintln(b, `<div class="table"><table class="quotes"><thead><tr><th>Date</th><th>Paper</th><th>CPI-U</th><th>Multiplier</th>`)
	for h, i in heads do if show[i] do fmt.sbprintf(b, `<th>%s</th>`, h)
	fmt.sbprintln(b, `</tr></thead><tbody>`)
	for q in quotes {
		date := iso_date(q.trade_date)
		c, _ := cpi_at(cpi, date)
		mult := base / c
		fmt.sbprintf(b, `<tr><td><a href="%s">%s</a></td><td>%s p. %d</td><td>%.3f</td><td>× %.2f</td>`, quote_article_url(q), date, esc(q.paper), q.page, c, mult)
		for f, i in cols {
			if !show[i] do continue
			cell := q.cells[f]
			if !cell.has {
				fmt.sbprintf(b, `<td>%s</td>`, esc(cell.text))
				continue
			}
			v := cell.value * mult
			text := dollars(v)
			if f == .Net {
				if v > 0 do text = fmt.aprintf("+%s", dollars(v))
				if v < 0 do text = fmt.aprintf("−%s", dollars(-v))
			}
			fmt.sbprintf(b, `<td%s>%s</td>`, ` class="unsure"` if cell.unsure else "", text)
		}
		fmt.sbprintln(b, `</tr>`)
	}
	fmt.sbprintln(b, `</tbody></table></div>`)
}

// Home page: "Featured securities" (site.featured_securities), one panel each. The panel gives the
// stock's 1929 story in the printed figures (last close, the year's range, its worst day), what
// the last close is in today's dollars and what one 1929 share became, then the chart, the daily
// table and the same in today's dollars (scrolling boxes), and the stories that name the company.
// With `led` the first panel leaves out its figures and chart: the page's lead already shows them.
write_featured_securities :: proc(s: ^Site, b: ^strings.Builder, quotes: []Quote, led := false) {
	if len(s.cfg.featured_securities) == 0 do return
	started := false
	for id in s.cfg.featured_securities {
		sec, has := s.securities.by_id[id]
		if !has do continue
		shown := featured_days(quotes, id)
		q29, ok := last_printed_close(shown)
		if !ok do continue
		head := !led || started
		if !started {
			fmt.sbprintln(b, `<section class="recent featured-securities">`)
			fmt.sbprintfln(b, `<p class="kicker">%s</p>`, "Featured securities" if len(s.cfg.featured_securities) > 1 else "Featured security")
			started = true
		}
		write_featured_panel(s, b, sec, shown, q29, head)
	}
	if started do fmt.sbprintln(b, `</section>`)
}

// The security's daily quotes, oldest first, from its main year only: a chart over every year on
// file would squeeze the crash into a sliver.
featured_days :: proc(quotes: []Quote, id: string) -> []Quote {
	daily := make([dynamic]Quote)
	for q in quotes do if q.security == id && q.period == "day" do append(&daily, q)
	slice.stable_sort_by(daily[:], proc(x, y: Quote) -> bool {
		a, b := iso_date(x.trade_date), iso_date(y.trade_date)
		if a != b do return a < b
		return x.paper < y.paper
	})
	return main_year(daily[:])
}

// Name, printed figures and chart.
write_featured_head :: proc(b: ^strings.Builder, sec: ^Security, daily: []Quote, q29: Quote) {
	date29 := iso_date(q29.trade_date)
	title := security_title(sec)
	fmt.sbprintfln(b, `<h3><a href="%s">%s</a></h3>`, security_url(sec.id), esc(title))
	meta := make([dynamic]string, context.temp_allocator)
	if sec.exchange != "" do append(&meta, fmt.aprintf("%s, %s", sec.exchange, date29[:4]))
	if sec.ticker != "" do append(&meta, fmt.aprintf("today %s", sec.ticker))
	append(&meta, plural(len(daily), "transcribed trading day", "transcribed trading days"))
	fmt.sbprintfln(b, `<p class="meta">%s</p>`, esc(strings.join(meta[:], " · ")))

	// The printed figures.
	first: Quote
	have_first := false
	for q in daily do if q.cells[.Last].has && !q.cells[.Last].unsure {first, have_first = q, true; break}
	worst: Quote
	worst_pct := 0.0
	for q in daily do if p, pok := pct_change(q); pok && !q.cells[.Net].unsure && p < worst_pct do worst, worst_pct = q, p
	fmt.sbprintln(b, `<div class="hero-figures">`)
	if have_first && iso_date(first.trade_date) != date29 {
		fmt.sbprintfln(b, `<div><span class="v">%s → %s</span><span class="k">close %s → %s</span></div>`, esc(first.cells[.Last].text), esc(q29.cells[.Last].text), short_iso(iso_date(first.trade_date)), short_iso(date29))
	} else {
		fmt.sbprintfln(b, `<div><span class="v">%s</span><span class="k">close %s</span></div>`, esc(q29.cells[.Last].text), short_iso(date29))
	}
	hi, lo := q29.cells[.Year_High], q29.cells[.Year_Low]
	if hi.text != "" && lo.text != "" do fmt.sbprintfln(b, `<div><span class="v">%s – %s</span><span class="k">%s low – high</span></div>`, esc(lo.text), esc(hi.text), date29[:4])
	if worst_pct < 0 do fmt.sbprintfln(b, `<div><span class="v down">%s (%.1f%%)</span><span class="k">worst day, %s</span></div>`, esc(worst.cells[.Net].text), worst_pct, short_iso(iso_date(worst.trade_date)))
	fmt.sbprintln(b, `</div>`)
	security_chart(b, daily, false)
}

write_featured_panel :: proc(s: ^Site, b: ^strings.Builder, sec: ^Security, daily: []Quote, q29: Quote, head := true) {
	date29 := iso_date(q29.trade_date)
	fmt.sbprintln(b, `<article class="featured-panel">`)
	if head {
		write_featured_head(b, sec, daily, q29)
	} else {
		fmt.sbprintfln(b, `<h3><a href="%s">%s</a></h3>`, security_url(sec.id), esc(security_title(sec)))
	}

	// Then and now, in one sentence.
	if s.has_cpi {
		c29, _ := cpi_at(s.cpi, date29)
		mult := s.cpi.by_month[s.cpi.last_month] / c29
		year := s.cpi.last_month[:4]
		fmt.sbprintf(b, `<p class="then-now">The last close, %s, is <strong>%s</strong> in %s dollars (prices ×%.1f since then).`, esc(q29.cells[.Last].text), dollars(q29.cells[.Last].value * mult), year, mult)
		if sec.prices != "" {
			if days, pok := load_price_csv(join_path(s.cfg.root, sec.prices)); pok {
				last := days[len(days) - 1]
				shares := split_factor(sec.splits, date29, last.date)
				fmt.sbprintf(b, ` Today %s closed at %s`, esc(sec.ticker), dollars(last.close))
				if shares != 1 do fmt.sbprintf(b, `; one %s share has become %s%s shares, worth %s%s`, date29[:4], "at least " if !sec.splits_complete else "", quote_number(shares), "at least " if !sec.splits_complete else "", dollars(last.close * shares))
				fmt.sbprint(b, `.`)
			}
		}
		fmt.sbprintln(b, `</p>`)
	}

	fmt.sbprintln(b, `<details class="fp-table" open><summary>Daily, as printed</summary><div class="scroll">`)
	quote_table(b, daily, "Date")
	fmt.sbprintln(b, `</div></details>`)
	if s.has_cpi {
		fmt.sbprintfln(b, `<details class="fp-table"><summary>Daily, in %s dollars</summary><div class="scroll">`, s.cpi.last_month[:4])
		quote_table_real(b, daily, s.cpi, false)
		fmt.sbprintln(b, `</div></details>`)
	}

	// Stories that name the company.
	if n, has := s.names[sec.company]; has && sec.company != "" {
		seen := make([dynamic]^archive.Article, context.temp_allocator)
		stories := make([dynamic]Mention, context.temp_allocator)
		for m in n.mentions {
			if m.article.kind == "table" || slice.contains(seen[:], m.article) do continue
			append(&seen, m.article)
			append(&stories, m)
		}
		if len(stories) > 0 {
			fmt.sbprintln(b, `<p class="kicker fp-sub">In the papers</p><ul class="fp-stories">`)
			for m in stories[:min(len(stories), 4)] {
				fmt.sbprintfln(b, `<li><a href="%s">%s</a> <span class="meta">%s, %s</span><br><span class="snip">%s</span></li>`, article_url(m.iss, m.article), esc(m.article.title), esc(paper_name(s, m.iss.code)), short_date(m.iss.date), esc(m.snippet))
			}
			fmt.sbprintln(b, `</ul>`)
		}
	}
	links := fmt.aprintf(`<a href="%s">Full page: every quote and the prices since 1929 →</a>`, security_url(sec.id))
	if sec.company != "" do links = fmt.aprintf(`%s · <a href="%s">all %s securities</a>`, links, company_url(sec.company), esc(sec.name))
	fmt.sbprintfln(b, `<p class="fp-links">%s</p>`, links)
	fmt.sbprintln(b, `</article>`)
}

// "1929-10-29" -> "Oct 29".
short_iso :: proc(date: string) -> string {
	m, _ := strconv.parse_int(date[5:7])
	d, _ := strconv.parse_int(date[8:10])
	return fmt.aprintf("%s %d", MONTHS[m - 1][:3], d)
}
