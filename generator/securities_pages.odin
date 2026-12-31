package generator

// Security pages: /securities/ lists every security in securities.toml that has quotes;
// /securities/<id>/ shows its prices (for a company with several securities or a report, all of
// them share the page /companies/<id>/, and the old addresses forward there): an SVG chart of the daily figures (weekly figures where
// there are no daily ones), the daily table and the weekly table. When two papers printed the
// same day, each gets a row and the cells where they disagree are marked.

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

// Security id -> company id, for the securities that live on their company's page. Set once by
// build_site before any page is written.
security_home: map[string]string

security_url :: proc(id: string) -> string {
	if company, has := security_home[id]; has do return fmt.aprintf("%s#%s", company_url(company), id)
	return fmt.aprintf("/securities/%s/", id)
}

quotes_by_security :: proc(quotes: []Quote) -> map[string][dynamic]Quote {
	by_sec := make(map[string][dynamic]Quote)
	for q in quotes {
		if q.security == "" do continue
		list := by_sec[q.security]
		append(&list, q)
		by_sec[q.security] = list
	}
	return by_sec
}

quote_article_url :: proc(q: Quote) -> string {
	slug := q.article[strings.last_index(q.article, "/") + 1:]
	slug = strings.trim_suffix(slug, ".md")
	return fmt.aprintf("%s%s/%s/", day_url(q.pub_date), q.paper, slug)
}

// Days since 1970-01-01, for spacing the chart by calendar day.
day_number :: proc(d: archive.Date) -> int {
	y := d.year
	m := d.month
	if m <= 2 do y -= 1
	era := (y if y >= 0 else y - 399) / 400
	yoe := y - era * 400
	mp := (m + 9) % 12
	doy := (153 * mp + 2) / 5 + d.day - 1
	doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
	return era * 146097 + doe - 719468
}

write_securities :: proc(s: ^Site, quotes: []Quote, by_sec: map[string][dynamic]Quote, companies: map[string]^Company) -> bool {
	ids := make([dynamic]string)
	for id in by_sec do append(&ids, id)
	slice.sort_by(ids[:], proc(a, b: string) -> bool {return a < b})

	b := strings.builder_make()
	open_page(s, &b, {title = "Securities", url = "/securities/", description = "Stock prices as the papers printed them, one page per security.", crumbs = {{"Home", "/"}, {"Securities", ""}}})
	fmt.sbprintln(&b, `<h1>Securities</h1>`)
	fmt.sbprintln(&b, `<p class="lede">Stock prices from the transcribed quotation tables. A company's common, preferred and other stocks share one page. All rows, mapped or not, are in <a href="/data/quotes.csv">quotes.csv</a>.</p>`)
	if has_price_year(quotes) do fmt.sbprintfln(&b, `<p><a href="%s">%d stock prices: every NYSE stock, day by day</a></p>`, PRICE_YEAR_URL, PRICE_YEAR)
	if len(ids) == 0 do fmt.sbprintln(&b, `<p class="note">None yet.</p>`)
	fmt.sbprintln(&b, `<ul class="articles">`)
	for id in ids {
		sec := s.securities.by_id[id]
		fmt.sbprintfln(&b, `<li><a href="%s">%s</a><span class="meta">%s · %s</span></li>`, security_url(id), esc(security_title(sec)), esc(sec.exchange), plural(len(by_sec[id]), "quote", "quotes"))
	}
	fmt.sbprintln(&b, `</ul>`)
	close_page(s, &b)
	emit(s, "/securities/", &b) or_return

	if s.has_cpi {
		// Linked from every security page's table in today's dollars.
		dir := join_path(s.cfg.out, "data", "market")
		ensure_dir(dir) or_return
		data, err := os.read_entire_file(join_path(s.cfg.root, CPI_FILE), context.allocator)
		if err == nil do write_text(join_path(dir, "cpi-u.csv"), string(data)) or_return
	}
	market := market_days(quotes)
	for _, c in companies do write_company(s, c, market) or_return
	for id in ids {
		if id in security_home {
			write_forward(s, fmt.aprintf("/securities/%s/", id), security_url(id)) or_return
			continue
		}
		write_security(s, s.securities.by_id[id], by_sec[id][:], market) or_return
	}
	return true
}

security_title :: proc(sec: ^Security) -> string {
	if sec.class == "" || sec.class == "common" do return sec.name
	return fmt.aprintf("%s, %s", sec.name, strings.join(strings.split(sec.class, "-"), " "))
}

// A page at an old address that sends readers and search engines on to the new one.
write_forward :: proc(s: ^Site, from, to: string) -> bool {
	page := to[:strings.index_byte(to, '#')] if strings.contains_rune(to, '#') else to
	dir := join_path(s.cfg.out, from)
	ensure_dir(dir) or_return
	return write_text(join_path(dir, "index.html"), fmt.aprintf(`<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>Moved</title>
<link rel="canonical" href="%s%s"><meta http-equiv="refresh" content="0; url=%s">
<style>body{{background:#10181d;color:#d8dee9;font-family:serif}}a{{color:#88c0d0}}</style></head>
<body><p>This page has moved: <a href="%s">%s%s</a></p></body></html>
`, s.cfg.base_url, page, to, to, s.cfg.base_url, to))
}

// Oldest first; the same day's papers by code.
sort_quotes :: proc(quotes: []Quote) {
	slice.stable_sort_by(quotes, proc(x, y: Quote) -> bool {
		a, b := iso_date(x.trade_date), iso_date(y.trade_date)
		if a != b do return a < b
		return x.paper < y.paper
	})
}

daily_quotes :: proc(quotes: []Quote) -> []Quote {
	out := make([dynamic]Quote)
	for q in quotes do if q.period == "day" do append(&out, q)
	return out[:]
}

// The page of a security that has no company page.
write_security :: proc(s: ^Site, sec: ^Security, quotes: []Quote, market: map[string]Market_Day = nil) -> bool {
	sort_quotes(quotes)
	title := security_title(sec)
	url := security_url(sec.id)
	b := strings.builder_make()
	crumbs := []Crumb{{"Home", "/"}, {"Securities", "/securities/"}, {title, ""}}
	open_page(s, &b, security_head(s, sec, title, url, quotes, daily_quotes(quotes), crumbs))
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(title))
	security_body(s, &b, sec, quotes, market, false) or_return
	close_page(s, &b)
	return emit(s, url, &b)
}

// Everything about one security below its heading. `quotes` are sorted. On a company's page the
// link to the company is left out: the page's heading has it.
security_body :: proc(s: ^Site, b: ^strings.Builder, sec: ^Security, quotes: []Quote, market: map[string]Market_Day, on_company: bool) -> bool {
	daily := make([dynamic]Quote)
	weekly := make([dynamic]Quote)
	yearly := make([dynamic]Quote)
	for q in quotes {
		switch q.period {
		case "day":
			append(&daily, q)
		case "week":
			append(&weekly, q)
		case "year":
			append(&yearly, q)
		}
	}
	div := ""
	for q in (main_year(daily[:]) if len(daily) > 0 else quotes) do if q.div != "" do div = q.div // of the year the page is about
	meta := make([dynamic]string)
	if sec.exchange != "" do append(&meta, sec.exchange)
	if div != "" do append(&meta, fmt.aprintf("dividend %s", div))
	forms := make([dynamic]string)
	for q in quotes do if !slice.contains(forms[:], q.printed) do append(&forms, q.printed)
	append(&meta, fmt.aprintf("printed as %s", strings.join(forms[:], ", ")))
	fmt.sbprintln(b, `<div class="security-body">`)
	fmt.sbprintfln(b, `<p class="meta">%s</p>`, esc(strings.join(meta[:], " · ")))
	if terms := sec.terms if sec.terms != "" else class_terms(sec.class); terms != "" do fmt.sbprintfln(b, `<p class="terms">%s</p>`, esc(terms))
	if sec.company != "" && !on_company {
		if n, has := s.names[sec.company]; has do fmt.sbprintfln(b, `<p>Company: <a href="%s">%s</a></p>`, name_url(n), esc(n.name))
	}
	// The chart, with the crash day by day beside it (above it on a narrow screen).
	chart := main_year(daily[:]) if len(daily) > 0 else main_year(weekly[:])
	fmt.sbprintln(b, `<div class="chart-row">`)
	write_crash_days(b, main_year(daily[:]), market)
	security_chart(b, chart, len(daily) == 0)
	fmt.sbprintln(b, `</div>`)
	if len(chart) > 0 && len(chart) < (len(daily) if len(daily) > 0 else len(weekly)) {
		fmt.sbprintfln(b, `<p class="note">The chart and the statistics cover %s, the year with the most days on file; the tables list every year. Prices of different years are not joined, because the stock may have been split in between.</p>`, quote_year(chart[0]))
	}
	if !sec.checked do fmt.sbprintln(b, `<p class="note">Which security these printed names refer to has not been reviewed yet.</p>`)
	write_security_stats(b, main_year(daily[:]), market)
	write_market_value(s, b, sec, daily[:])

	if len(daily) > 0 {
		fmt.sbprintln(b, `<h2>Daily</h2>`)
		quote_table(b, daily[:], "Date")
		if s.has_cpi do quote_table_real(b, daily[:], s.cpi)
	}
	if len(weekly) > 0 {
		fmt.sbprintln(b, `<h2>Weekly</h2>`)
		quote_table(b, weekly[:], "Week ended")
	}
	if len(yearly) > 0 {
		fmt.sbprintln(b, `<h2>Whole year</h2>`)
		quote_table(b, yearly[:], "Year ended")
	}
	fmt.sbprintln(b, `<p class="note">Figures as printed. A cell marked [?] was hard to read on the scan; a highlighted cell differs from another paper's figure for the same day.</p>`)
	write_modern(s, b, sec, daily[:]) or_return
	fmt.sbprintln(b, `</div>`)
	return true
}

quote_table :: proc(b: ^strings.Builder, quotes: []Quote, date_head: string) {
	cols := [?]Quote_Field{.Open, .High, .Low, .Last, .Net, .Bid, .Ask, .Sales, .Year_High, .Year_Low}
	heads := [?]string{"First", "High", "Low", "Last", "Net", "Bid", "Ask", "Sales", "", ""}
	heads[8], heads[9] = year_heads(quotes)
	// Only columns that some row has.
	show: [len(cols)]bool
	for q in quotes do for f, i in cols do if q.cells[f].text != "" do show[i] = true
	fmt.sbprintln(b, `<div class="table"><table class="quotes"><thead><tr>`)
	fmt.sbprintf(b, `<th>%s</th><th>Paper</th>`, date_head)
	for h, i in heads do if show[i] do fmt.sbprintf(b, `<th>%s</th>`, h)
	fmt.sbprintln(b, `</tr></thead><tbody>`)
	for q, qi in quotes {
		fmt.sbprintf(b, `<tr><td><a href="%s">%s</a></td><td>%s p. %d</td>`, quote_article_url(q), iso_date(q.trade_date), esc(q.paper), q.page)
		for f, i in cols {
			if !show[i] do continue
			differs := false
			for o, oi in quotes {
				if oi != qi && iso_date(o.trade_date) == iso_date(q.trade_date) && o.cells[f].has && q.cells[f].has && o.cells[f].value != q.cells[f].value do differs = true
			}
			fmt.sbprintf(b, `<td%s>%s</td>`, ` class="differs"` if differs else "", esc(q.cells[f].text))
		}
		fmt.sbprintln(b, `</tr>`)
	}
	fmt.sbprintln(b, `</tbody></table></div>`)
}

// One candle per trading day, spaced evenly (a dotted line marks days with no figures): the wick
// runs low to high, the body first to last, green when the stock rose on the day and red when it
// fell. The scale fits the days shown, with the year's range in the corner (and as dashed lines
// when it falls inside the scale). The closing prices are joined by a faint line, sales are in a
// panel underneath, and each day has a tooltip with its figures. Days with an unsure cell are faded.
security_chart :: proc(b: ^strings.Builder, quotes: []Quote, weekly: bool) {
	W, L, R, T :: 720.0, 56.0, 16.0, 26.0
	PB, VT, VB :: 236.0, 250.0, 300.0 // price panel bottom, sales panel top and bottom
	H :: VB + 26

	// One quote per date: when two papers printed the same day, the first is drawn.
	days := make([dynamic]Quote)
	for q in quotes {
		if len(days) > 0 && iso_date(days[len(days) - 1].trade_date) == iso_date(q.trade_date) do continue
		append(&days, q)
	}
	lo, hi := math.INF_F64, -math.INF_F64
	max_sales := 0.0
	yr_hi, yr_lo := 0.0, 0.0
	year := quote_year(days[len(days) - 1]) if len(days) > 0 else ""
	for q in days {
		for f in ([]Quote_Field{.Low, .High, .Last, .Open}) {
			if q.cells[f].has {
				lo = min(lo, q.cells[f].value)
				hi = max(hi, q.cells[f].value)
			}
		}
		if q.cells[.Year_High].has do yr_hi = q.cells[.Year_High].value
		if q.cells[.Year_Low].has do yr_lo = q.cells[.Year_Low].value
		if q.cells[.Sales].has do max_sales = max(max_sales, q.cells[.Sales].value)
	}
	if lo > hi do return // no prices

	// A scale with round gridlines a little outside the day's prices.
	pad := max((hi - lo) * 0.08, 0.25)
	step := 0.125
	for s in ([]f64{0.125, 0.25, 0.5, 1, 2, 2.5, 5, 10, 20, 25, 50, 100}) {
		step = s
		if (hi - lo + 2 * pad) / s <= 5 do break
	}
	axis_lo := math.floor((lo - pad) / step) * step
	axis_hi := math.ceil((hi + pad) / step) * step
	if axis_lo < 0 do axis_lo = 0
	y_of :: proc(v, lo, hi: f64) -> f64 {return T + (PB - T) * (hi - v) / (hi - lo)}

	n := len(days)
	slot := (W - L - R) / f64(n)
	cw := clamp(slot * 0.55, 3, 16) // candle width
	x_of :: proc(i: int, slot: f64) -> f64 {return L + slot * (f64(i) + 0.5)}

	fmt.sbprintfln(b, `<figure class="chart"><svg viewBox="0 0 %d %d" role="img" aria-label="%s prices">`, int(W), int(H), "weekly" if weekly else "daily")
	// Gridlines and price labels.
	for v := axis_lo; v <= axis_hi + step / 2; v += step {
		y := y_of(v, axis_lo, axis_hi)
		fmt.sbprintfln(b, `<line class="grid" x1="%d" x2="%d" y1="%.1f" y2="%.1f"/><text class="axis" x="%d" y="%.1f" text-anchor="end">%s</text>`, int(L), int(W - R), y, y, int(L - 6), y + 4, price_text(v))
	}
	// The year's range: in the corner, and as dashed lines where it is inside the scale.
	if yr_hi > 0 && yr_lo > 0 {
		fmt.sbprintfln(b, `<text class="axis dim" x="%d" y="16" text-anchor="end">%s range %s – %s</text>`, int(W - R), year, price_text(yr_lo), price_text(yr_hi))
	}
	for v, i in ([]f64{yr_hi, yr_lo}) {
		if v <= 0 || v < axis_lo || v > axis_hi do continue
		y := y_of(v, axis_lo, axis_hi)
		fmt.sbprintfln(b, `<line class="range" x1="%d" x2="%d" y1="%.1f" y2="%.1f"/><text class="axis dim" x="%d" y="%.1f" text-anchor="end">%s %s</text>`, int(L), int(W - R), y, y, int(W - R - 4), y - 4, year, "high" if i == 0 else "low")
	}
	// Dotted lines where trading days are missing. Weekdays and Saturday traded; 1970-01-01 was a Thursday.
	for i in 1 ..< n {
		a, c := day_number(days[i - 1].trade_date), day_number(days[i].trade_date)
		saturday := ((a + 4) % 7 + 7) % 7 == 6 // day numbers before 1970 are negative
		gap := c - a > 2 || (c - a == 2 && !saturday)
		if weekly do gap = c - a > 7
		if !gap do continue
		x := L + slot * f64(i)
		fmt.sbprintfln(b, `<line class="gap" x1="%.1f" x2="%.1f" y1="%d" y2="%d"><title>no figures for %s to %s</title></line>`, x, x, int(T), int(VB), iso_date(days[i - 1].trade_date), iso_date(days[i].trade_date))
	}
	// Closing prices joined.
	{
		pts := strings.builder_make()
		count := 0
		for q, i in days {
			if !q.cells[.Last].has do continue
			fmt.sbprintf(&pts, "%.1f,%.1f ", x_of(i, slot), y_of(q.cells[.Last].value, axis_lo, axis_hi))
			count += 1
		}
		if count > 1 do fmt.sbprintfln(b, `<polyline class="close" points="%s"/>`, strings.trim_space(strings.to_string(pts)))
	}
	// The days.
	label_every := max(1, int(math.ceil(40 / slot)))
	for q, i in days {
		x := x_of(i, slot)
		c := q.cells
		dir := "flat"
		if c[.Net].has && c[.Net].value != 0 {
			dir = "up" if c[.Net].value > 0 else "down"
		} else if c[.Open].has && c[.Last].has && c[.Open].value != c[.Last].value {
			dir = "up" if c[.Last].value > c[.Open].value else "down"
		}
		unsure := false
		for f in Quote_Field do if c[f].unsure do unsure = true
		fmt.sbprintf(b, `<g class="day %s%s"><title>%s`, dir, " unsure" if unsure else "", iso_date(q.trade_date))
		tip_names := [?]string{"First", "High", "Low", "Last", "Net", "Sales"}
		for f, fi in ([]Quote_Field{.Open, .High, .Low, .Last, .Net, .Sales}) {
			if c[f].text == "" do continue
			fmt.sbprintf(b, "\n%s %s", tip_names[fi], esc(c[f].text))
		}
		if unsure do fmt.sbprint(b, "\n[?] hard to read on the scan")
		fmt.sbprintfln(b, `</title><rect class="hit" x="%.1f" y="%d" width="%.1f" height="%d"/>`, x - slot / 2, int(T), slot, int(VB - T))
		if c[.Low].has && c[.High].has {
			fmt.sbprintfln(b, `<line class="wick" x1="%.1f" x2="%.1f" y1="%.1f" y2="%.1f"/>`, x, x, y_of(c[.High].value, axis_lo, axis_hi), y_of(c[.Low].value, axis_lo, axis_hi))
		}
		if c[.Open].has && c[.Last].has {
			y1, y2 := y_of(c[.Open].value, axis_lo, axis_hi), y_of(c[.Last].value, axis_lo, axis_hi)
			top, h := min(y1, y2), max(abs(y1 - y2), 1.5)
			fmt.sbprintfln(b, `<rect class="body" x="%.1f" y="%.1f" width="%.1f" height="%.1f"/>`, x - cw / 2, top, cw, h)
		} else if c[.Last].has {
			y := y_of(c[.Last].value, axis_lo, axis_hi)
			fmt.sbprintfln(b, `<line class="wick" x1="%.1f" x2="%.1f" y1="%.1f" y2="%.1f"/>`, x, x + cw / 2, y, y)
		}
		if max_sales > 0 && c[.Sales].has {
			h := max((VB - VT) * c[.Sales].value / max_sales, 1)
			fmt.sbprintfln(b, `<rect class="vol" x="%.1f" y="%.1f" width="%.1f" height="%.1f"/>`, x - cw / 2, VB - h, cw, h)
		}
		fmt.sbprintln(b, `</g>`)
		if i % label_every == 0 || (i == n - 1 && (n - 1) % label_every >= label_every / 2 + 1) {
			fmt.sbprintfln(b, `<text class="axis" x="%.1f" y="%d" text-anchor="middle">%d/%d</text>`, x, int(VB + 16), q.trade_date.month, q.trade_date.day)
		}
	}
	if max_sales > 0 {
		fmt.sbprintfln(b, `<line class="grid" x1="%d" x2="%d" y1="%d" y2="%d"/>`, int(L), int(W - R), int(VB), int(VB))
		fmt.sbprintfln(b, `<text class="axis" x="%d" y="%d" text-anchor="end">%s</text><text class="axis dim" x="%d" y="%d" text-anchor="end">sales</text>`, int(L - 6), int(VT + 14), thousands(int(max_sales)), int(L - 6), int(VB))
	}
	fmt.sbprintln(b, `</svg>`)
	fmt.sbprintfln(b, `<figcaption>%s: each candle runs low to high, its body from the first price to the last; green rose on the day, red fell. The line joins the closing prices; sales are underneath. Faded: a figure that day is uncertain. Dotted line: days with no transcribed figures. Hover a day for its numbers.</figcaption></figure>`, "Weekly figures" if weekly else "Daily figures")
}

// A price as the papers print it: 261.75 -> "261¾"; anything finer than eighths as a decimal.
price_text :: proc(v: f64) -> string {
	whole := math.floor(v)
	eighths := int(math.round((v - whole) * 8))
	if math.abs((v - whole) * 8 - f64(eighths)) > 1e-6 do return quote_number(v)
	if eighths == 8 {
		whole += 1
		eighths = 0
	}
	FRAC := [8]string{"", "⅛", "¼", "⅜", "½", "⅝", "¾", "⅞"}
	if whole == 0 && eighths > 0 do return FRAC[eighths]
	return fmt.aprintf("%d%s", int(whole), FRAC[eighths])
}

// The head of a security page: a title that says what the page answers, a description with the
// figures, the scan of the last stock table as the preview image, and schema.org Dataset data.
security_head :: proc(s: ^Site, sec: ^Security, title, url: string, quotes, daily: []Quote, crumbs: []Crumb) -> Page_Head {
	h := Page_Head{title = title, url = url, crumbs = crumbs}
	year := "1929"
	if len(quotes) > 0 do year = fmt.aprintf("%d", main_year(quotes)[0].trade_date.year)
	daily := main_year(daily) if len(daily) > 0 else daily
	kind := "stock" if sec.class == "" || sec.class == "common" else fmt.aprintf("%s stock", strings.join(strings.split(sec.class, "-", context.temp_allocator), " ", context.temp_allocator))
	h.full_title = fmt.aprintf("%s %s in %s: daily prices and chart — %s", sec.name, kind, year, s.cfg.site_title)
	h.description = fmt.aprintf("%s: %s from the archive's quotation tables.", title, plural(len(quotes), "printed quote", "printed quotes"))
	if q, ok := last_printed_close(daily); ok {
		first := iso_date(daily[0].trade_date)
		h.description = fmt.aprintf("%s %s in %s as the newspapers printed it: %s trading days from %s to %s, last close %s on %s. Daily prices, chart and the same in today's dollars.", sec.name, kind, year, thousands(len(daily)), first, iso_date(q.trade_date), q.cells[.Last].text, iso_date(q.trade_date))
		// The scan of the page that printed the last quote.
		if day := find_day(s, q.pub_date); day != nil {
			for iss in day.issues do if iss.code == q.paper do for p in iss.pages do if p.page == q.page do h.image = share_image(s, p.stem)
		}
	}
	span := ""
	if len(quotes) > 0 do span = fmt.aprintf(`,"temporalCoverage":"%s/%s"`, iso_date(quotes[0].trade_date), iso_date(quotes[len(quotes) - 1].trade_date))
	h.jsonld = fmt.aprintf(`{{"@context":"https://schema.org","@type":"Dataset","name":%s,"description":%s,"url":"%s%s"%s,"creator":{{"@type":"Organization","name":%s,"url":"%s/"}},"license":"https://creativecommons.org/licenses/by-nc/4.0/","isAccessibleForFree":true,"distribution":{{"@type":"DataDownload","encodingFormat":"text/csv","contentUrl":"%s/data/quotes.csv"}}}}`, json_str(h.full_title), json_str(h.description), s.cfg.base_url, url, span, json_str(s.cfg.site_title), s.cfg.base_url, s.cfg.base_url)
	return h
}
