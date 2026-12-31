package generator

// Statistics on a security page: what the transcribed daily figures add up to. One row per
// trading day (the NYT's when two papers printed it), and from those: the change over the days
// on file, the closing and intraday extremes, up and down days and streaks, the best and worst
// days, how much the stock moved on a typical day, the deepest fall from a high, sales, the
// dividend yield, the stock against the market (the median move of every NYSE stock in the same
// table, so it needs no index), the days of the crash, and a summary per month.
// Every figure is computed from cells that were read clearly; [?] cells are left out.

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strconv"
import "core:strings"

// The market on one trading day: the median percent change of the NYSE stocks in that day's table.
Market_Day :: struct {
	median: f64,
	n:      int,
}

MARKET_MIN_ROWS :: 100 // a table with fewer rows is a partial list, not the market

// Median move per trading day, from the paper with the most NYSE rows that day.
market_days :: proc(quotes: []Quote) -> map[string]Market_Day {
	per := make(map[string]map[string][dynamic]f64) // date -> paper -> percent changes
	for q in quotes {
		if q.period != "day" || q.exchange != "NYSE" do continue
		p, ok := pct_change(q)
		if !ok do continue
		d := iso_date(q.trade_date)
		papers := per[d]
		list := papers[q.paper]
		append(&list, p)
		papers[q.paper] = list
		per[d] = papers
	}
	out := make(map[string]Market_Day)
	for d, papers in per {
		best: []f64
		for _, list in papers do if len(list) > len(best) do best = list[:]
		if len(best) < MARKET_MIN_ROWS do continue
		slice.sort(best)
		m := best[len(best) / 2]
		if len(best) % 2 == 0 do m = (best[len(best) / 2 - 1] + best[len(best) / 2]) / 2
		out[d] = {m, len(best)}
	}
	return out
}

// One quote per trading day, oldest first: the NYT's row if it printed one, else the first.
one_per_day :: proc(daily: []Quote) -> []Quote {
	out := make([dynamic]Quote)
	for q in daily {
		n := len(out)
		if n > 0 && iso_date(out[n - 1].trade_date) == iso_date(q.trade_date) {
			if q.paper == "nyt" && out[n - 1].paper != "nyt" do out[n - 1] = q
			continue
		}
		append(&out, q)
	}
	return out[:]
}

quote_year :: proc(q: Quote) -> string {return fmt.aprintf("%d", q.trade_date.year)}

// The quotes of the year with the most of them (the earlier year in a tie). Charts and statistics
// stay inside one year: a split between two years would look like a crash.
main_year :: proc(quotes: []Quote) -> []Quote {
	count := make(map[int]int, context.temp_allocator)
	best := 0
	for q in quotes do count[q.trade_date.year] += 1
	for y, n in count do if best == 0 || n > count[best] || (n == count[best] && y < best) do best = y
	out := make([dynamic]Quote)
	for q in quotes do if q.trade_date.year == best do append(&out, q)
	return out[:]
}

// The headings of the yearly range columns: "1929 High", or "Year High" when the rows are of several years.
year_heads :: proc(quotes: []Quote) -> (high, low: string) {
	year := quote_year(quotes[0]) if len(quotes) > 0 else "Year"
	for q in quotes do if q.trade_date.year != quotes[0].trade_date.year do year = "Year"
	return fmt.aprintf("%s High", year), fmt.aprintf("%s Low", year)
}

// "(4)" or "$2.50" or "6a" -> 4, 2.5, 6.
dividend_rate :: proc(div: string) -> (rate: f64, ok: bool) {
	t := strings.trim(div, "()$ ")
	end := 0
	for end < len(t) && (t[end] == '.' || (t[end] >= '0' && t[end] <= '9')) do end += 1
	if end == 0 do return 0, false
	rate, ok = strconv.parse_f64(t[:end])
	return rate, ok && rate > 0
}

pct_text :: proc(p: f64) -> string {return fmt.aprintf("%+.1f%%", p)}

signed_price :: proc(v: f64) -> string {
	if v > 0 do return fmt.aprintf("+%s", price_text(v))
	if v < 0 do return fmt.aprintf("-%s", price_text(-v))
	return "unchanged"
}

up_down :: proc(v: f64) -> string {return "up" if v > 0 else "down" if v < 0 else ""}

day_link :: proc(q: Quote) -> string {return fmt.aprintf(`<a href="%s">%s</a>`, quote_article_url(q), iso_date(q.trade_date))}

// Key dates of the 1929 market, shown when the stock has figures for them.
CRASH_DAYS := [?][2]string {
	{"1929-09-03", "The market's peak"},
	{"1929-10-23", "The day before Black Thursday"},
	{"1929-10-24", "Black Thursday"},
	{"1929-10-28", "Black Monday"},
	{"1929-10-29", "Black Tuesday"},
	{"1929-10-30", "The rebound"},
	{"1929-11-13", "The 1929 low"},
}

// How the stock did on the key days of 1929: a panel beside the chart, at the top of the page.
write_crash_days :: proc(b: ^strings.Builder, daily: []Quote, market: map[string]Market_Day) {
	days := one_per_day(daily)
	first: Quote
	have_first, have_crash := false, false
	for q in days {
		if !have_first && q.cells[.Last].has do first, have_first = q, true
		for c in CRASH_DAYS do if iso_date(q.trade_date) == c[0] do have_crash = true
	}
	if !have_first || !have_crash do return
	fmt.sbprintln(b, `<div class="crash-days"><h2>The crash, day by day</h2>`)
	fmt.sbprintfln(b, `<div class="table"><table class="quotes compact"><thead><tr><th>Day</th><th>Close</th><th>Net</th><th>Move</th><th>Market</th><th>Since <span class="nb">%s</span></th></tr></thead><tbody>`, short_iso(iso_date(first.trade_date)))
	for c in CRASH_DAYS {
		for q in days {
			if iso_date(q.trade_date) != c[0] do continue
			pct, since := "–", "–"
			cls, scls := "", ""
			if p, ok := pct_change(q); ok do pct, cls = pct_text(p), up_down(p)
			if q.cells[.Last].has {
				v := 100 * (q.cells[.Last].value / first.cells[.Last].value - 1)
				since, scls = pct_text(v), up_down(v)
			}
			m := "–"
			if md, has := market[c[0]]; has do m = fmt.aprintf(`<span class="%s">%s</span>`, up_down(md.median), pct_text(md.median))
			fmt.sbprintfln(b, `<tr><td><a href="%s">%s</a><small>%s</small></td><td class="num">%s</td>%s<td class="num move %s">%s</td><td class="num">%s</td><td class="num %s">%s</td></tr>`, quote_article_url(q), short_iso(c[0]), c[1], esc(q.cells[.Last].text), net_cell(q), cls, pct, m, scls, since)
		}
	}
	fmt.sbprintln(b, `</tbody></table></div>`)
	fmt.sbprintln(b, `<p class="note">Market: the median move of every NYSE stock that day.</p></div>`)
}

write_security_stats :: proc(b: ^strings.Builder, daily: []Quote, market: map[string]Market_Day) {
	days := one_per_day(daily)
	closes := make([dynamic]Quote) // days with a firm close
	for q in days do if q.cells[.Last].has do append(&closes, q)
	if len(closes) < 2 do return

	first, last := closes[0], closes[len(closes) - 1]
	change := last.cells[.Last].value - first.cells[.Last].value
	change_pct := 100 * change / first.cells[.Last].value

	hi_close, lo_close := first, first
	hi_day, lo_day: Quote
	has_hi, has_lo := false, false
	for q in closes {
		if q.cells[.Last].value > hi_close.cells[.Last].value do hi_close = q
		if q.cells[.Last].value < lo_close.cells[.Last].value do lo_close = q
	}
	for q in days {
		if q.cells[.High].has && (!has_hi || q.cells[.High].value > hi_day.cells[.High].value) do hi_day, has_hi = q, true
		if q.cells[.Low].has && (!has_lo || q.cells[.Low].value < lo_day.cells[.Low].value) do lo_day, has_lo = q, true
	}

	// Daily moves.
	up, down, flat := 0, 0, 0
	pcts := make([dynamic]f64)
	movers := make([dynamic]Quote)
	ranges := make([dynamic]f64)
	for q in days {
		if q.cells[.Net].has {
			v := q.cells[.Net].value
			if v > 0 do up += 1
			else if v < 0 do down += 1
			else do flat += 1
		}
		if p, ok := pct_change(q); ok {
			append(&pcts, p)
			append(&movers, q)
		}
		if q.cells[.High].has && q.cells[.Low].has && q.cells[.Last].has && q.cells[.Last].value > 0 {
			append(&ranges, 100 * (q.cells[.High].value - q.cells[.Low].value) / q.cells[.Last].value)
		}
	}
	mean_abs, sd := 0.0, 0.0
	if len(pcts) > 0 {
		mean := 0.0
		for p in pcts {
			mean += p
			mean_abs += math.abs(p)
		}
		mean /= f64(len(pcts))
		mean_abs /= f64(len(pcts))
		for p in pcts do sd += (p - mean) * (p - mean)
		if len(pcts) > 1 do sd = math.sqrt(sd / f64(len(pcts) - 1))
	}
	mean_range := 0.0
	for r in ranges do mean_range += r
	if len(ranges) > 0 do mean_range /= f64(len(ranges))

	// Streaks: rises or falls on consecutive trading days (a gap in the transcriptions ends one).
	best_up, best_down, run := 0, 0, 0
	up_end, down_end: Quote
	prev_date := ""
	for q in days {
		if !q.cells[.Net].has {
			run, prev_date = 0, iso_date(q.trade_date)
			continue
		}
		v := q.cells[.Net].value
		next := prev_date != "" && iso_date(previous_trading_day(q.trade_date)) == prev_date
		if v > 0 {
			run = run + 1 if next && run > 0 else 1
		} else if v < 0 {
			run = run - 1 if next && run < 0 else -1
		} else {
			run = 0
		}
		if run > best_up do best_up, up_end = run, q
		if -run > best_down do best_down, down_end = -run, q
		prev_date = iso_date(q.trade_date)
	}

	// Deepest fall from a closing high to a later close.
	peak := closes[0]
	dd, dd_peak, dd_trough := 0.0, closes[0], closes[0]
	for q in closes {
		if q.cells[.Last].value > peak.cells[.Last].value do peak = q
		fall := 100 * (q.cells[.Last].value - peak.cells[.Last].value) / peak.cells[.Last].value
		if fall < dd do dd, dd_peak, dd_trough = fall, peak, q
	}
	// And the biggest climb from a closing low to a later close.
	trough := closes[0]
	rise, rise_low, rise_high := 0.0, closes[0], closes[0]
	for q in closes {
		if q.cells[.Last].value < trough.cells[.Last].value do trough = q
		gain := 100 * (q.cells[.Last].value - trough.cells[.Last].value) / trough.cells[.Last].value
		if gain > rise do rise, rise_low, rise_high = gain, trough, q
	}

	// Sales.
	total := 0.0
	n_sales := 0
	busiest, quietest: Quote
	for q in days {
		c := q.cells[.Sales]
		if !c.has do continue
		total += c.value
		if n_sales == 0 || c.value > busiest.cells[.Sales].value do busiest = q
		if n_sales == 0 || c.value < quietest.cells[.Sales].value do quietest = q
		n_sales += 1
	}
	dollar_volume := 0.0
	for q in days do if q.cells[.Sales].has && q.cells[.Last].has do dollar_volume += q.cells[.Sales].value * q.cells[.Last].value

	// The year's range as last printed.
	year_hi, year_lo: Quote
	has_year := false
	for q in days do if q.cells[.Year_High].has && q.cells[.Year_Low].has do year_hi, has_year = q, true
	year_lo = year_hi

	fmt.sbprintln(b, `<h2>Statistics</h2>`)
	fmt.sbprintfln(b, `<p>Worked out from the %s with figures in the archive, %s to %s. The NYT's figures are used when two papers printed the same day, and a figure marked [?] is not counted.</p>`, plural(len(days), "trading day", "trading days"), iso_date(days[0].trade_date), iso_date(days[len(days) - 1].trade_date))

	fmt.sbprintln(b, `<div class="tiles">`)
	fmt.sbprintfln(b, `<div class="tile"><span class="v">%s</span><span class="k">last close, %s</span></div>`, esc(last.cells[.Last].text), iso_date(last.trade_date))
	fmt.sbprintfln(b, `<div class="tile"><span class="v %s">%s</span><span class="k">since %s (%s)</span></div>`, up_down(change), pct_text(change_pct), iso_date(first.trade_date), signed_price(change))
	if has_year {
		off := 100 * (last.cells[.Last].value - year_hi.cells[.Year_High].value) / year_hi.cells[.Year_High].value
		fmt.sbprintfln(b, `<div class="tile"><span class="v down">%s</span><span class="k">below the %s high of %s</span></div>`, pct_text(off), quote_year(year_hi), esc(year_hi.cells[.Year_High].text))
	}
	fmt.sbprintfln(b, `<div class="tile"><span class="v down">%s</span><span class="k">deepest fall, close to close</span></div>`, pct_text(dd))
	fmt.sbprintfln(b, `<div class="tile"><span class="v">%.1f%%</span><span class="k">typical daily move</span></div>`, mean_abs)
	fmt.sbprintfln(b, `<div class="tile"><span class="v up">%d</span><span class="k">days up</span></div>`, up)
	fmt.sbprintfln(b, `<div class="tile"><span class="v down">%d</span><span class="k">days down</span></div>`, down)
	if n_sales > 0 do fmt.sbprintfln(b, `<div class="tile"><span class="v">%s</span><span class="k">shares traded</span></div>`, thousands(int(total)))
	fmt.sbprintln(b, `</div>`)
	if up + down + flat > 0 do fmt.sbprintfln(b, `<div class="breadth" role="img" aria-label="%d days up, %d unchanged, %d down"><span class="up" style="flex:%d"></span><span class="flat" style="flex:%d"></span><span class="down" style="flex:%d"></span></div>`, up, flat, down, up, flat, down)

	row :: proc(b: ^strings.Builder, k, v: string) {fmt.sbprintfln(b, `<tr><th scope="row">%s</th><td>%s</td></tr>`, k, v)}
	fmt.sbprintln(b, `<div class="table"><table class="quotes stats"><tbody>`)
	row(b, "First close on file", fmt.aprintf("%s on %s", esc(first.cells[.Last].text), day_link(first)))
	row(b, "Last close on file", fmt.aprintf("%s on %s", esc(last.cells[.Last].text), day_link(last)))
	row(b, "Change", fmt.aprintf(`<span class="%s">%s, %s</span>`, up_down(change), signed_price(change), pct_text(change_pct)))
	row(b, "Highest close", fmt.aprintf("%s on %s", esc(hi_close.cells[.Last].text), day_link(hi_close)))
	row(b, "Lowest close", fmt.aprintf("%s on %s", esc(lo_close.cells[.Last].text), day_link(lo_close)))
	if has_hi do row(b, "Highest price in a day", fmt.aprintf("%s on %s", esc(hi_day.cells[.High].text), day_link(hi_day)))
	if has_lo do row(b, "Lowest price in a day", fmt.aprintf("%s on %s", esc(lo_day.cells[.Low].text), day_link(lo_day)))
	if has_hi && has_lo && lo_day.cells[.Low].value > 0 {
		row(b, "Range of the days on file", fmt.aprintf("%s to %s, the high %.0f%% above the low", price_text(lo_day.cells[.Low].value), price_text(hi_day.cells[.High].value), 100 * (hi_day.cells[.High].value / lo_day.cells[.Low].value - 1)))
	}
	if has_year {
		row(b, fmt.aprintf("%s range as last printed", quote_year(year_hi)), fmt.aprintf("%s to %s (%s)", esc(year_lo.cells[.Year_Low].text), esc(year_hi.cells[.Year_High].text), day_link(year_hi)))
	}
	if dd < 0 do row(b, "Deepest fall", fmt.aprintf(`<span class="down">%s</span>, from %s on %s to %s on %s`, pct_text(dd), esc(dd_peak.cells[.Last].text), day_link(dd_peak), esc(dd_trough.cells[.Last].text), day_link(dd_trough)))
	if rise > 0 do row(b, "Biggest climb", fmt.aprintf(`<span class="up">%s</span>, from %s on %s to %s on %s`, pct_text(rise), esc(rise_low.cells[.Last].text), day_link(rise_low), esc(rise_high.cells[.Last].text), day_link(rise_high)))
	row(b, "Days up, down, unchanged", fmt.aprintf(`<span class="up">%d</span> · <span class="down">%d</span> · %d`, up, down, flat))
	if best_up > 1 do row(b, "Longest run of rises", fmt.aprintf("%d trading days, ending %s", best_up, day_link(up_end)))
	if best_down > 1 do row(b, "Longest run of falls", fmt.aprintf("%d trading days, ending %s", best_down, day_link(down_end)))
	if len(pcts) > 0 {
		row(b, "Average move, up or down", fmt.aprintf("%.2f%% of the previous close", mean_abs))
		if len(pcts) > 2 do row(b, "Standard deviation of daily moves", fmt.aprintf("%.2f%% (about %.0f%% a year at that pace)", sd, sd * math.sqrt(f64(250))))
	}
	if len(ranges) > 0 do row(b, "Average range in a day", fmt.aprintf("%.2f%% of the close, high to low", mean_range))
	if n_sales > 0 {
		row(b, "Shares traded", fmt.aprintf("%s in %s, %s a day on average", thousands(int(total)), plural(n_sales, "day", "days"), thousands(int(total / f64(n_sales)))))
		row(b, "Busiest day", fmt.aprintf("%s shares on %s", esc(busiest.cells[.Sales].text), day_link(busiest)))
		row(b, "Quietest day", fmt.aprintf("%s shares on %s", esc(quietest.cells[.Sales].text), day_link(quietest)))
		if dollar_volume > 0 do row(b, "Value traded", fmt.aprintf("about $%s at each day's closing price", thousands(int(dollar_volume))))
	}
	if rate, ok := dividend_rate(last.div); ok {
		row(b, "Dividend", fmt.aprintf("%s a year as printed (%s), a yield of %.1f%% at the last close", dollars(rate), esc(last.div), 100 * rate / last.cells[.Last].value))
	}
	fmt.sbprintln(b, `</tbody></table></div>`)

	// Best and worst days.
	if len(movers) >= 4 {
		Ranked :: struct {
			q: Quote,
			p: f64,
		}
		r := make([dynamic]Ranked)
		for q in movers {
			p, _ := pct_change(q)
			append(&r, Ranked{q, p})
		}
		slice.sort_by(r[:], proc(x, y: Ranked) -> bool {return x.p > y.p})
		n := min(5, len(r) / 2)
		table :: proc(b: ^strings.Builder, title: string, rows: []Ranked, market: map[string]Market_Day) {
			fmt.sbprintfln(b, `<div class="movers"><h3>%s</h3><table class="quotes compact"><thead><tr><th>Date</th><th>Last</th><th>Net</th><th>%%</th><th>Market</th><th>Sales</th></tr></thead><tbody>`, title)
			for x in rows {
				m := "–"
				if md, has := market[iso_date(x.q.trade_date)]; has do m = fmt.aprintf(`<span class="%s">%s</span>`, up_down(md.median), pct_text(md.median))
				fmt.sbprintfln(b, `<tr><td>%s</td><td class="num">%s</td>%s<td class="num %s">%s</td><td class="num">%s</td><td class="num">%s</td></tr>`, day_link(x.q), esc(x.q.cells[.Last].text), net_cell(x.q), up_down(x.p), pct_text(x.p), m, esc(x.q.cells[.Sales].text))
			}
			fmt.sbprintln(b, `</tbody></table></div>`)
		}
		worst := make([dynamic]Ranked)
		for i := len(r) - 1; i >= len(r) - n; i -= 1 do if r[i].p < 0 do append(&worst, r[i])
		best := make([dynamic]Ranked)
		for i in 0 ..< n do if r[i].p > 0 do append(&best, r[i])
		fmt.sbprintln(b, `<h3>Best and worst days</h3><div class="movers-grid">`)
		if len(best) > 0 do table(b, "Biggest rises", best[:], market)
		if len(worst) > 0 do table(b, "Biggest falls", worst[:], market)
		fmt.sbprintln(b, `</div>`)
		fmt.sbprintln(b, `<p class="note">Market: the median move of every NYSE stock in the same day's table.</p>`)
	}

	// Against the market.
	xs, ys := make([dynamic]f64), make([dynamic]f64)
	beat := 0
	for q in movers {
		md, has := market[iso_date(q.trade_date)]
		if !has do continue
		p, _ := pct_change(q)
		append(&xs, md.median)
		append(&ys, p)
		if p > md.median do beat += 1
	}
	if len(xs) >= 5 {
		mx, my := 0.0, 0.0
		for i in 0 ..< len(xs) {
			mx += xs[i]
			my += ys[i]
		}
		mx /= f64(len(xs))
		my /= f64(len(xs))
		sxx, syy, sxy := 0.0, 0.0, 0.0
		for i in 0 ..< len(xs) {
			sxx += (xs[i] - mx) * (xs[i] - mx)
			syy += (ys[i] - my) * (ys[i] - my)
			sxy += (xs[i] - mx) * (ys[i] - my)
		}
		stock_growth, market_growth := 1.0, 1.0
		for i in 0 ..< len(xs) {
			stock_growth *= 1 + ys[i] / 100
			market_growth *= 1 + xs[i] / 100
		}
		fmt.sbprintln(b, `<h3>Against the market</h3>`)
		fmt.sbprintfln(b, `<p>On the %s that have both this stock's move and a full NYSE table, compared with the median move of all the stocks in that table:</p>`, plural(len(xs), "day", "days"))
		fmt.sbprintln(b, `<div class="table"><table class="quotes stats"><tbody>`)
		row(b, "This stock, those days compounded", fmt.aprintf(`<span class="%s">%s</span>`, up_down(stock_growth - 1), pct_text(100 * (stock_growth - 1))))
		row(b, "The median stock, the same days", fmt.aprintf(`<span class="%s">%s</span>`, up_down(market_growth - 1), pct_text(100 * (market_growth - 1))))
		row(b, "Days it did better than the median", fmt.aprintf("%d of %d", beat, len(xs)))
		if sxx > 0 do row(b, "Beta (move per 1% move of the median)", fmt.aprintf("%.2f", sxy / sxx))
		if sxx > 0 && syy > 0 do row(b, "Correlation with the median", fmt.aprintf("%.2f", sxy / math.sqrt(sxx * syy)))
		fmt.sbprintln(b, `</tbody></table></div>`)
		fmt.sbprintln(b, `<p class="note">The median stock is not an index: every stock in the table counts once, whatever its price or size. Days missing from the archive are not counted, so the compounded figures cover only the days on file.</p>`)
	}

	// Month by month.
	Month :: struct {
		key:              string,
		days:             int,
		first, last:      Quote,
		has_close:        bool,
		high, low, sales: f64,
		has_range:        bool,
	}
	months := make([dynamic]Month)
	for q in days {
		key := iso_date(q.trade_date)[:7]
		if len(months) == 0 || months[len(months) - 1].key != key do append(&months, Month{key = key})
		m := &months[len(months) - 1]
		m.days += 1
		if q.cells[.Last].has {
			if !m.has_close do m.first = q
			m.last, m.has_close = q, true
		}
		if q.cells[.High].has && q.cells[.Low].has {
			if !m.has_range do m.high, m.low = q.cells[.High].value, q.cells[.Low].value
			m.high = max(m.high, q.cells[.High].value)
			m.low = min(m.low, q.cells[.Low].value)
			m.has_range = true
		}
		if q.cells[.Sales].has do m.sales += q.cells[.Sales].value
	}
	if len(months) > 1 {
		fmt.sbprintln(b, `<h3>Month by month</h3>`)
		fmt.sbprintln(b, `<div class="table"><table class="quotes compact"><thead><tr><th>Month</th><th>Days on file</th><th>First close</th><th>Last close</th><th>Change</th><th>High</th><th>Low</th><th>Shares traded</th></tr></thead><tbody>`)
		for m in months {
			change := "–"
			if m.has_close && m.first.cells[.Last].value > 0 {
				p := 100 * (m.last.cells[.Last].value / m.first.cells[.Last].value - 1)
				change = fmt.aprintf(`<span class="%s">%s</span>`, up_down(p), pct_text(p))
			}
			fc, lc, hi, lo := "–", "–", "–", "–"
			if m.has_close do fc, lc = esc(m.first.cells[.Last].text), esc(m.last.cells[.Last].text)
			if m.has_range do hi, lo = price_text(m.high), price_text(m.low)
			mi, _ := strconv.parse_int(m.key[5:])
			fmt.sbprintfln(b, `<tr><td>%s %s</td><td class="num">%d</td><td class="num">%s</td><td class="num">%s</td><td class="num">%s</td><td class="num">%s</td><td class="num">%s</td><td class="num">%s</td></tr>`, MONTHS[mi - 1], m.key[:4], m.days, fc, lc, change, hi, lo, thousands(int(m.sales)))
		}
		fmt.sbprintln(b, `</tbody></table></div>`)
		fmt.sbprintln(b, `<p class="note">Change: from the month's first close on file to its last, so a month with few days on file shows only part of its move.</p>`)
	}
}
