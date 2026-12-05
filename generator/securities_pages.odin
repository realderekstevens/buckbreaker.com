package generator

// Security pages: /securities/ lists every security in securities.toml that has quotes;
// /securities/<id>/ shows its prices: an SVG chart of the daily figures (weekly figures where
// there are no daily ones), the daily table and the weekly table. When two papers printed the
// same day, each gets a row and the cells where they disagree are marked.

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"

import "../archive"

security_url :: proc(id: string) -> string {return fmt.aprintf("/securities/%s/", id)}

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

write_securities :: proc(s: ^Site, quotes: []Quote) -> bool {
	by_sec := make(map[string][dynamic]Quote)
	for q in quotes {
		if q.security == "" do continue
		list := by_sec[q.security]
		append(&list, q)
		by_sec[q.security] = list
	}
	ids := make([dynamic]string)
	for id in by_sec do append(&ids, id)
	slice.sort_by(ids[:], proc(a, b: string) -> bool {return a < b})

	b := strings.builder_make()
	open_page(s, &b, {title = "Securities", url = "/securities/", description = "Stock prices as the papers printed them, one page per security.", crumbs = {{"Home", "/"}, {"Securities", ""}}})
	fmt.sbprintln(&b, `<h1>Securities</h1>`)
	fmt.sbprintln(&b, `<p class="lede">Stock prices from the transcribed quotation tables, one page per security. All rows, mapped or not, are in <a href="/data/quotes.csv">quotes.csv</a>.</p>`)
	if len(ids) == 0 do fmt.sbprintln(&b, `<p class="note">None yet.</p>`)
	fmt.sbprintln(&b, `<ul class="articles">`)
	for id in ids {
		sec := s.securities.by_id[id]
		fmt.sbprintfln(&b, `<li><a href="%s">%s</a><span class="meta">%s · %s</span></li>`, security_url(id), esc(security_title(sec)), esc(sec.exchange), plural(len(by_sec[id]), "quote", "quotes"))
	}
	fmt.sbprintln(&b, `</ul>`)
	close_page(s, &b)
	emit(s, "/securities/", &b) or_return

	for id in ids {
		write_security(s, s.securities.by_id[id], by_sec[id][:]) or_return
	}
	return true
}

security_title :: proc(sec: ^Security) -> string {
	if sec.class == "" || sec.class == "common" do return sec.name
	return fmt.aprintf("%s, %s", sec.name, strings.join(strings.split(sec.class, "-"), " "))
}

write_security :: proc(s: ^Site, sec: ^Security, quotes: []Quote) -> bool {
	slice.stable_sort_by(quotes, proc(x, y: Quote) -> bool {
		a, b := iso_date(x.trade_date), iso_date(y.trade_date)
		if a != b do return a < b
		return x.paper < y.paper
	})
	daily := make([dynamic]Quote)
	weekly := make([dynamic]Quote)
	for q in quotes {
		switch q.period {
		case "day":
			append(&daily, q)
		case "week":
			append(&weekly, q)
		}
	}
	title := security_title(sec)
	url := security_url(sec.id)

	b := strings.builder_make()
	crumbs := []Crumb{{"Home", "/"}, {"Securities", "/securities/"}, {title, ""}}
	open_page(s, &b, {title = title, url = url, description = fmt.aprintf("%s: %s from the archive's quotation tables.", title, plural(len(quotes), "printed quote", "printed quotes")), crumbs = crumbs})
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(title))
	div := ""
	for q in quotes do if q.div != "" do div = q.div
	meta := make([dynamic]string)
	if sec.exchange != "" do append(&meta, sec.exchange)
	if div != "" do append(&meta, fmt.aprintf("dividend %s", div))
	forms := make([dynamic]string)
	for q in quotes do if !slice.contains(forms[:], q.printed) do append(&forms, q.printed)
	append(&meta, fmt.aprintf("printed as %s", strings.join(forms[:], ", ")))
	fmt.sbprintfln(&b, `<p class="meta">%s</p>`, esc(strings.join(meta[:], " · ")))
	if sec.company != "" {
		if n, has := s.names[sec.company]; has do fmt.sbprintfln(&b, `<p>Company: <a href="%s">%s</a></p>`, name_url(n), esc(n.name))
	}
	if !sec.checked do fmt.sbprintln(&b, `<p class="note">Which security these printed names refer to has not been reviewed yet.</p>`)

	chart := daily[:] if len(daily) > 0 else weekly[:]
	security_chart(&b, chart, len(daily) == 0)

	if len(daily) > 0 {
		fmt.sbprintln(&b, `<h2>Daily</h2>`)
		quote_table(&b, daily[:], true)
	}
	if len(weekly) > 0 {
		fmt.sbprintln(&b, `<h2>Weekly</h2>`)
		quote_table(&b, weekly[:], false)
	}
	fmt.sbprintln(&b, `<p class="note">Figures as printed. A cell marked [?] was hard to read on the scan; a highlighted cell differs from another paper's figure for the same day.</p>`)
	close_page(s, &b)
	return emit(s, url, &b)
}

quote_table :: proc(b: ^strings.Builder, quotes: []Quote, daily: bool) {
	cols := [?]Quote_Field{.Open, .High, .Low, .Last, .Net, .Bid, .Ask, .Sales, .Year_High, .Year_Low}
	heads := [?]string{"First", "High", "Low", "Last", "Net", "Bid", "Ask", "Sales", "1929 High", "1929 Low"}
	// Only columns that some row has.
	show: [len(cols)]bool
	for q in quotes do for f, i in cols do if q.cells[f].text != "" do show[i] = true
	fmt.sbprintln(b, `<div class="table"><table class="quotes"><thead><tr>`)
	fmt.sbprintf(b, `<th>%s</th><th>Paper</th>`, "Date" if daily else "Week ended")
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

// Low–high bar per day, a tick left for the first price and right for the last, the latest
// 1929 range as dashed lines, sales as bars underneath. Rows with an unsure cell are dashed.
security_chart :: proc(b: ^strings.Builder, quotes: []Quote, weekly: bool) {
	W, H, VH :: 640.0, 220.0, 50.0
	L, R, T :: 56.0, 12.0, 12.0
	lo, hi := math.INF_F64, -math.INF_F64
	max_sales := 0.0
	yr_hi, yr_lo := 0.0, 0.0
	first_day, last_day := max(int), min(int)
	for q in quotes {
		for f in ([]Quote_Field{.Low, .High, .Last, .Open, .Year_High, .Year_Low}) {
			if q.cells[f].has {
				lo = min(lo, q.cells[f].value)
				hi = max(hi, q.cells[f].value)
			}
		}
		if q.cells[.Year_High].has do yr_hi = q.cells[.Year_High].value
		if q.cells[.Year_Low].has do yr_lo = q.cells[.Year_Low].value
		if q.cells[.Sales].has do max_sales = max(max_sales, q.cells[.Sales].value)
		d := day_number(q.trade_date)
		first_day, last_day = min(first_day, d), max(last_day, d)
	}
	if lo > hi do return // no prices
	if hi - lo < 1 {
		lo -= 0.5
		hi += 0.5
	}
	span := max(last_day - first_day, 1)
	plot_w := W - L - R
	// One day: in the middle. Otherwise first and last day 24 px in from the edges.
	x_of :: proc(d, first, span: int, l, w: f64, only_one: bool) -> f64 {
		if only_one do return l + w / 2
		return l + 24 + (w - 48) * f64(d - first) / f64(span)
	}
	y_of :: proc(v, lo, hi, t, h: f64) -> f64 {return t + (h - t) * (hi - v) / (hi - lo)}
	only_one := first_day == last_day
	fmt.sbprintfln(b, `<figure class="chart"><svg viewBox="0 0 %d %d" role="img" aria-label="%s prices">`, int(W), int(H + VH + 24), "weekly" if weekly else "daily")
	// Price axis labels and the 1929 range.
	fmt.sbprintfln(b, `<text class="axis" x="%d" y="%.1f" text-anchor="end">%s</text>`, int(L - 6), T + 4, quote_number(hi))
	fmt.sbprintfln(b, `<text class="axis" x="%d" y="%.1f" text-anchor="end">%s</text>`, int(L - 6), H, quote_number(lo))
	if yr_hi > 0 {
		y := y_of(yr_hi, lo, hi, T, H)
		fmt.sbprintfln(b, `<line class="range" x1="%d" x2="%d" y1="%.1f" y2="%.1f"/><text class="axis" x="%d" y="%.1f" text-anchor="end">1929 high %s</text>`, int(L), int(W - R), y, y, int(W - R - 4), y + 13, quote_number(yr_hi))
	}
	if yr_lo > 0 {
		y := y_of(yr_lo, lo, hi, T, H)
		fmt.sbprintfln(b, `<line class="range" x1="%d" x2="%d" y1="%.1f" y2="%.1f"/><text class="axis" x="%d" y="%.1f" text-anchor="end">1929 low %s</text>`, int(L), int(W - R), y, y, int(W - R - 4), y - 4, quote_number(yr_lo))
	}
	for q in quotes {
		x := x_of(day_number(q.trade_date), first_day, span, L, plot_w, only_one)
		unsure := false
		for f in Quote_Field do if q.cells[f].unsure do unsure = true
		cls := "bar unsure" if unsure else "bar"
		if q.cells[.Low].has && q.cells[.High].has {
			fmt.sbprintfln(b, `<line class="%s" x1="%.1f" x2="%.1f" y1="%.1f" y2="%.1f"/>`, cls, x, x, y_of(q.cells[.High].value, lo, hi, T, H), y_of(q.cells[.Low].value, lo, hi, T, H))
		}
		if q.cells[.Open].has {
			y := y_of(q.cells[.Open].value, lo, hi, T, H)
			fmt.sbprintfln(b, `<line class="%s" x1="%.1f" x2="%.1f" y1="%.1f" y2="%.1f"/>`, cls, x - 4, x, y, y)
		}
		if q.cells[.Last].has {
			y := y_of(q.cells[.Last].value, lo, hi, T, H)
			fmt.sbprintfln(b, `<line class="%s" x1="%.1f" x2="%.1f" y1="%.1f" y2="%.1f"/>`, cls, x, x + 4, y, y)
		}
		if max_sales > 0 && q.cells[.Sales].has {
			h := (VH - 6) * q.cells[.Sales].value / max_sales
			fmt.sbprintfln(b, `<rect class="sales" x="%.1f" y="%.1f" width="5" height="%.1f"/>`, x - 2.5, H + VH - h, h)
		}
	}
	fmt.sbprintfln(b, `<text class="axis" x="%d" y="%d">%s</text>`, int(L), int(H + VH + 18), iso_date(quotes[0].trade_date))
	if !only_one do fmt.sbprintfln(b, `<text class="axis" x="%d" y="%d" text-anchor="end">%s</text>`, int(W - R), int(H + VH + 18), iso_date(quotes[len(quotes) - 1].trade_date))
	if max_sales > 0 do fmt.sbprintfln(b, `<text class="axis" x="%d" y="%d" text-anchor="end">sales</text>`, int(L - 6), int(H + VH))
	fmt.sbprintln(b, `</svg>`)
	fmt.sbprintfln(b, `<figcaption>%s: low to high, with a tick for the first price (left) and the last (right); sales below. Dashed: a figure on that day is uncertain.</figcaption></figure>`, "Weekly figures" if weekly else "Daily figures")
}
