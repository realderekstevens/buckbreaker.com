package generator

// "Market value" on a security page (DESIGN.md, X8): the closing price times the shares
// outstanding, and the net change times the shares, which is what the holders as a group gained
// or lost that day. In 1929 dollars and in today's (CPI-U). One share count is used for every day
// of the year it was given for; other years are left out (splits, new issues).
// [?] cells are left out.

import "core:fmt"
import "core:math"
import "core:strings"

// Whole dollars with a sign: 448905162 -> "+$448,905,162".
signed_dollars :: proc(v: f64) -> string {
	n := int(math.round(v))
	if n > 0 do return fmt.aprintf("+$%s", thousands(n))
	if n < 0 do return fmt.aprintf("−$%s", thousands(-n))
	return "$0"
}

whole_dollars :: proc(v: f64) -> string {return fmt.aprintf("$%s", thousands(int(math.round(v))))}

// "$448.9 million", "$2.89 billion": for the tiles.
short_dollars :: proc(v: f64) -> string {
	a := math.abs(v)
	if a >= 1e12 do return fmt.aprintf("$%.2f trillion", a / 1e12)
	if a >= 1e9 do return fmt.aprintf("$%.2f billion", a / 1e9)
	if a >= 1e6 do return fmt.aprintf("$%.1f million", a / 1e6)
	return whole_dollars(a)
}

write_market_value :: proc(s: ^Site, b: ^strings.Builder, sec: ^Security, daily: []Quote) {
	if sec.shares <= 0 do return
	n := f64(sec.shares)
	days := make([dynamic]Quote)
	for q in one_per_day(daily) do if strings.has_prefix(sec.shares_date, quote_year(q)) && q.cells[.Last].has && !q.cells[.Last].unsure do append(&days, q)
	if len(days) == 0 do return

	net_of :: proc(q: Quote) -> (f64, bool) {
		c := q.cells[.Net]
		return c.value, c.has && !c.unsure
	}
	// A dollar of the day's month in the latest month's dollars; 0 without the CPI file.
	real_of :: proc(s: ^Site, q: Quote) -> f64 {
		if !s.has_cpi do return 0
		c, _ := cpi_at(s.cpi, iso_date(q.trade_date))
		return s.cpi.last_value / c if c > 0 else 0
	}
	year := s.cpi.last_month[:4] if s.has_cpi else ""

	last := days[len(days) - 1]
	worst: Quote
	has_worst := false
	peak, fall_from, fall_to := days[0], days[0], days[0]
	fall := 0.0
	for q in days {
		if v, ok := net_of(q); ok && v < 0 {
			w, _ := net_of(worst)
			if !has_worst || v < w do worst, has_worst = q, true
		}
		if q.cells[.Last].value > peak.cells[.Last].value do peak = q
		if d := q.cells[.Last].value - peak.cells[.Last].value; d < fall do fall, fall_from, fall_to = d, peak, q
	}

	fmt.sbprintln(b, `<h2>Market value</h2>`)
	fmt.sbprintfln(b, `<p>What all the shares were worth together: %s shares, the count for %s (%s), times each day's closing price. The same count is used for every day, though companies issued shares during the year, so the figures are close estimates.</p>`, thousands(int(sec.shares)), sec.shares_date, esc(sec.shares_source))

	tile :: proc(s: ^Site, b: ^strings.Builder, class, key: string, v: f64, q: Quote, year: string) {
		today := ""
		if m := real_of(s, q); m > 0 do today = fmt.aprintf(" (%s in %s dollars)", short_dollars(v * m), year)
		fmt.sbprintfln(b, `<div class="tile"><span class="v %s">%s</span><span class="k">%s%s</span></div>`, class, short_dollars(v), key, today)
	}
	fmt.sbprintln(b, `<div class="tiles">`)
	tile(s, b, "", fmt.aprintf("value at the close, %s", iso_date(last.trade_date)), last.cells[.Last].value * n, last, year)
	if has_worst {
		w, _ := net_of(worst)
		tile(s, b, "down", fmt.aprintf("lost on the worst day, %s", iso_date(worst.trade_date)), w * n, worst, year)
	}
	if fall < 0 do tile(s, b, "down", fmt.aprintf("lost from %s to %s", iso_date(fall_from.trade_date), iso_date(fall_to.trade_date)), fall * n, fall_to, year)
	fmt.sbprintln(b, `</div>`)

	fmt.sbprint(b, `<div class="table"><table class="quotes"><thead><tr><th>Date</th><th>Last</th><th>Net</th><th>Value</th><th>Gain or loss</th>`)
	if s.has_cpi do fmt.sbprintf(b, `<th>In %s dollars</th>`, year)
	fmt.sbprintln(b, `</tr></thead><tbody>`)
	for q in days {
		fmt.sbprintf(b, `<tr><td>%s</td><td>%s</td><td>%s</td><td>%s</td>`, day_link(q), esc(q.cells[.Last].text), esc(q.cells[.Net].text), whole_dollars(q.cells[.Last].value * n))
		v, ok := net_of(q)
		if ok {
			fmt.sbprintf(b, `<td class="%s">%s</td>`, up_down(v), signed_dollars(v * n))
			if s.has_cpi do fmt.sbprintf(b, `<td class="%s">%s</td>`, up_down(v), signed_dollars(v * n * real_of(s, q)))
		} else {
			fmt.sbprint(b, `<td></td>`)
			if s.has_cpi do fmt.sbprint(b, `<td></td>`)
		}
		fmt.sbprintln(b, `</tr>`)
	}
	fmt.sbprintln(b, `</tbody></table></div>`)
}
