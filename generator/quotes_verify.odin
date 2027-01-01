package generator

// generator verify --quotes: checks the quotes dataset (DESIGN.md, "Stock quotes").
//
//   within a day      Low <= First, Last <= High; the 1929 range includes the day's; Bid <= Ask
//   across days       Last - Net = the previous trading day's Last (same security and paper);
//                     the 1929 High never falls and the 1929 Low never rises
//   across papers     the same security on the same day has the same figures in every paper
//
// Only rows mapped to a security (securities.toml) are compared across days and papers.
// "Previous trading day" is the previous date with a day table in the same paper. The Net check
// needs the day just before (Saturday for a Monday), so it is skipped across a gap in the
// transcriptions; the 1929 range check holds across any gap, except where the paper itself restated
// a stock's range after a split, rights or a stock dividend (RANGE_RESTATED). A stock that went ex-dividend (or ex-rights) that
// day fails the Net check legitimately, since the paper measures Net from the close less the
// dividend: when the printed row carries the mark after the name or after the dividend rate ("x d",
// "xd", "ex d", "x r", "x rts", "ex rts") a Net that disagrees is counted as explained, not as a problem. A seller's-option sale
// ("s. 10 d.") is outside the regular market: the paper leaves it out of the 1929 range and the
// Net change, so it is left out of those checks too; so is a cash sale ("Seaboard Air L., cash"),
// printed beside the regular-way row of the same stock. Other problem lines are things to look at on
// the page, not errors.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

Quote_Problem :: struct {
	q:       ^Quote,
	kind:    string, // "day" | "cross-day" | "cross-paper"
	message: string,
	other:   ^Quote, // the row compared with (previous day, other paper), or nil
}

// Stocks whose printed range for the year was restated by the paper in a gap between two tables, each
// looked up on both pages. The range is not compared from the first date to the second.
Range_Restated :: struct {
	security, from, to: string,
}
RANGE_RESTATED := []Range_Restated {
	{"coca-cola", "1929-01-31", "1929-02-27"},
	{"ludlum-steel", "1929-01-31", "1929-02-27"},
	{"anaconda-copper-mining", "1929-02-28", "1929-07-02"},
	{"calumet-arizona-mining", "1929-02-28", "1929-07-02"},
	{"j-i-case", "1929-02-28", "1929-07-02"},
	{"gotham-silk-hosiery", "1929-02-28", "1929-07-02"},
	{"kelsey-hayes-wheel", "1929-02-28", "1929-07-02"},
	{"rossia-insurance-america", "1929-02-28", "1929-07-02"},
	{"savage-arms", "1929-02-28", "1929-07-02"},
	{"superior-oil", "1929-07-13", "1929-09-03"},
	{"united-states-steel", "1929-02-28", "1929-07-02"},
	{"l-a-young-spring-wire", "1929-07-13", "1929-09-03"},
	{"g-r-kinney", "1929-02-28", "1929-07-02"},
	{"motor-products", "1929-02-28", "1929-07-02"},
	{"chesapeake", "1929-07-03", "1929-07-05"},
	{"borg-warner", "1929-07-13", "1929-09-03"},
}

range_restated :: proc(security, from, to: string) -> bool {
	for r in RANGE_RESTATED do if r.security == security && r.from == from && r.to == to do return true
	return false
}

Quote_Check_Stats :: struct {
	net_checked, net_agree: int, // Last - Net against the previous day's Last
	net_ex:                 int, // of the disagreeing ones, explained by an ex-dividend or ex-rights mark
	range_checked:          int, // 1929 High/Low compared with the previous day's
	paper_pairs:            int, // same security and day in two papers
}

check_quotes :: proc(quotes: []Quote) -> (problems: []Quote_Problem, stats: Quote_Check_Stats) {
	out := make([dynamic]Quote_Problem)
	add :: proc(out: ^[dynamic]Quote_Problem, q: ^Quote, kind: string, format: string, args: ..any, other: ^Quote = nil) {
		append(out, Quote_Problem{q = q, kind = kind, message = fmt.aprintf(format, ..args), other = other})
	}
	val :: proc(q: ^Quote, f: Quote_Field) -> (f64, bool) {return q.cells[f].value, q.cells[f].has}
	EPS :: 1e-6

	// Within a day.
	for &q in quotes {
		if quote_mark(q.resolved) == .Sellers_Option do continue
		lo, has_lo := val(&q, .Low)
		hi, has_hi := val(&q, .High)
		for f in ([]Quote_Field{.Open, .Last}) {
			v, has := val(&q, f)
			if !has do continue
			if has_lo && v < lo - EPS do add(&out, &q, "day", "%s %s is below Low %s", QUOTE_FIELD_NAMES[f], q.cells[f].text, q.cells[.Low].text)
			if has_hi && v > hi + EPS do add(&out, &q, "day", "%s %s is above High %s", QUOTE_FIELD_NAMES[f], q.cells[f].text, q.cells[.High].text)
		}
		if yl, ok := val(&q, .Year_Low); ok && has_lo && yl > lo + EPS do add(&out, &q, "day", "%s Low %s is above Low %s", quote_year(q), q.cells[.Year_Low].text, q.cells[.Low].text)
		if yh, ok := val(&q, .Year_High); ok && has_hi && yh < hi - EPS do add(&out, &q, "day", "%s High %s is below High %s", quote_year(q), q.cells[.Year_High].text, q.cells[.High].text)
		b, has_b := val(&q, .Bid)
		a, has_a := val(&q, .Ask)
		if has_b && has_a && b > a + EPS do add(&out, &q, "day", "Bid %s is above Ask %s", q.cells[.Bid].text, q.cells[.Ask].text)
	}

	// Trading days per paper: the dates that have a day table.
	days := make(map[string][dynamic]string) // paper -> sorted ISO dates
	for &q in quotes {
		if q.period != "day" || !q.date_found do continue
		d := iso_date(q.trade_date)
		list := days[q.paper]
		if !slice.contains(list[:], d) do append(&list, d)
		days[q.paper] = list
	}
	for _, list in days do slice.sort(list[:])
	previous_day :: proc(list: []string, d: string) -> string {
		for x, i in list do if x == d && i > 0 do return list[i - 1]
		return ""
	}

	// Across days: index by paper|security|date.
	by_key := make(map[string]^Quote)
	for &q in quotes {
		if q.period != "day" || q.security == "" || !q.date_found || special_delivery(quote_mark(q.resolved)) do continue
		by_key[fmt.aprintf("%s|%s|%s", q.paper, q.security, iso_date(q.trade_date))] = &q
	}
	for &q in quotes {
		if q.period != "day" || q.security == "" || !q.date_found do continue
		prev_date := previous_day(days[q.paper][:], iso_date(q.trade_date))
		if prev_date == "" do continue
		p, found := by_key[fmt.aprintf("%s|%s|%s", q.paper, q.security, prev_date)]
		if !found do continue // did not trade that day
		mark := row_mark(&q)
		if special_delivery(mark) do continue
		last, has_last := val(&q, .Last)
		net, has_net := val(&q, .Net)
		prev_last, has_prev := val(p, .Last)
		// A table that stops before the close has no closing price to compare the next day's Net with.
		if has_last && has_net && has_prev && !p.partial && next_trading_day(p.trade_date, q.trade_date) {
			stats.net_checked += 1
			if abs(last - net - prev_last) < EPS {
				stats.net_agree += 1
			} else if mark == .Ex_Dividend || mark == .Ex_Rights {
				stats.net_ex += 1
			} else {
				add(&out, &q, "cross-day", "Last %s with Net %s means %s closed at %s, but its Last was %s",
					q.cells[.Last].text, q.cells[.Net].text, prev_date, quote_number(last - net), p.cells[.Last].text, other = p)
			}
		}
		if q.trade_date.year == p.trade_date.year && !range_restated(q.security, prev_date, iso_date(q.trade_date)) {
			yh, h1 := val(&q, .Year_High)
			pyh, h2 := val(p, .Year_High)
			yl, l1 := val(&q, .Year_Low)
			pyl, l2 := val(p, .Year_Low)
			if (h1 && h2) || (l1 && l2) do stats.range_checked += 1
			if h1 && h2 && yh < pyh - EPS do add(&out, &q, "cross-day", "%s High %s is below %s's %s", quote_year(q), q.cells[.Year_High].text, prev_date, p.cells[.Year_High].text, other = p)
			if l1 && l2 && yl > pyl + EPS do add(&out, &q, "cross-day", "%s Low %s is above %s's %s", quote_year(q), q.cells[.Year_Low].text, prev_date, p.cells[.Year_Low].text, other = p)
		}
	}

	// Across papers: the same security, period and trading day.
	groups := make(map[string][dynamic]^Quote)
	for &q in quotes {
		if q.security == "" do continue
		k := fmt.aprintf("%s|%s|%s", q.security, q.period, iso_date(q.trade_date))
		g := groups[k]
		append(&g, &q)
		groups[k] = g
	}
	for _, g in groups {
		for i in 0 ..< len(g) do for j in i + 1 ..< len(g) {
			a, b := g[i], g[j]
			if a.paper == b.paper || a.partial != b.partial do continue
			stats.paper_pairs += 1
			for f in Quote_Field {
				va, ha := val(a, f)
				vb, hb := val(b, f)
				if ha && hb && abs(va - vb) > EPS {
					add(&out, b, "cross-paper", "%s %s, but %s printed %s", QUOTE_FIELD_NAMES[f], b.cells[f].text, a.paper, a.cells[f].text, other = a)
				}
			}
		}
	}
	return out[:], stats
}

Quote_Mark :: enum {
	None,
	Ex_Dividend, // "x d", "xd", "ex d": first day without the dividend
	Ex_Rights, // "x r", "x rts", "ex rts"
	Sellers_Option, // "s. 10 d.", "s 30 d": delivery at the seller's option within N days
	Cash, // ", cash" (or " cash"): delivery the same day, beside the regular-way row
	Odd_Lot, // ", odd lot": a sale of fewer shares than the trading unit
}

// A row outside the regular market (seller's option, cash, odd lot): it sits beside the stock's regular row
// on the same day and stays out of the Net and yearly range checks.
special_delivery :: proc(m: Quote_Mark) -> bool {return m == .Sellers_Option || m == .Cash || m == .Odd_Lot}

// The trading mark printed after a stock's name, if any. "x w" (without warrants) names a
// separate security, not a day's event, so it is no mark here.
quote_mark :: proc(name: string) -> Quote_Mark {
	if strings.has_suffix(strings.to_lower(strings.trim_space(name), context.temp_allocator), " cash") do return .Cash
	if strings.has_suffix(strings.trim_right(strings.to_lower(strings.trim_space(name), context.temp_allocator), ")"), "odd lot") do return .Odd_Lot
	words := make([dynamic]string, context.temp_allocator)
	start := -1
	for i in 0 ..= len(name) {
		c := i < len(name) ? name[i] : ' '
		is_word := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
		if is_word && start < 0 do start = i
		if !is_word && start >= 0 {
			append(&words, strings.to_lower(name[start:i], context.temp_allocator))
			start = -1
		}
	}
	for w, i in words {
		next := i + 1 < len(words) ? words[i + 1] : ""
		if w == "xd" || ((w == "x" || w == "ex") && next == "d") do return .Ex_Dividend
		if w == "xr" || (w == "x" || w == "ex") && (next == "r" || next == "rts" || next == "rights") do return .Ex_Rights
		if (w == "s" || w == "seller") && len(next) > 0 && next[0] >= '0' && next[0] <= '9' {
			// "s. 10 d.", "s-15-days", "s 7d." or "seller 15 days"
			if i + 2 < len(words) && (words[i + 2] == "d" || words[i + 2] == "days") do return .Sellers_Option
			if strings.has_suffix(next, "d") && strings.trim_left(next[:len(next) - 1], "0123456789") == "" do return .Sellers_Option
		}
	}
	return .None
}

// The mark of a whole row. Some tables print "xd" after the dividend rate, "(2.40) xd", and there it
// stands in the Div column; only the ex-dividend and ex-rights marks are looked for there. The Star
// prints a lone "x" before the sales figure instead ("x 15").
row_mark :: proc(q: ^Quote) -> Quote_Mark {
	mark := quote_mark(q.resolved)
	if mark != .None do return mark
	div := quote_mark(q.div)
	if div == .Ex_Dividend || div == .Ex_Rights do return div
	sales := q.cells[.Sales].text
	if strings.has_prefix(sales, "xr") do return .Ex_Rights
	return strings.has_prefix(sales, "x") || strings.has_prefix(sales, "y") ? .Ex_Dividend : .None
}

verify_quotes :: proc(cfg: archive.Config) -> bool {
	quotes, _, ok := load_all_quotes(cfg)
	if !ok do return false
	problems, stats := check_quotes(quotes)
	// Body line -> file line, as in `generator verify`.
	offsets := make(map[string]int)
	file_line :: proc(cfg: archive.Config, offsets: ^map[string]int, q: ^Quote) -> int {
		off, has := offsets[q.article]
		if !has {
			data, err := os.read_entire_file(join_path(cfg.root, "articles", q.article), context.allocator)
			if err == nil {
				text := string(data)
				if a, perr := archive.parse_article(q.article, text); perr == "" {
					if at := strings.index(text, a.body); at >= 0 do off = strings.count(text[:at], "\n")
				}
			}
			offsets[q.article] = off
		}
		return off + q.line
	}
	unmapped := 0
	for q in quotes do if q.security == "" do unmapped += 1
	for p in problems {
		fmt.printf("articles/%s:%d: %s %s: %s", p.q.article, file_line(cfg, &offsets, p.q), iso_date(p.q.trade_date), p.q.resolved, p.message)
		if p.other != nil do fmt.printf(" (articles/%s:%d)", p.other.article, file_line(cfg, &offsets, p.other))
		fmt.println()
	}
	fmt.printfln("checked %s: %d of %d Net changes agree with the previous day's close (%d more explained by an ex-dividend or ex-rights mark), %d yearly ranges compared, %d cross-paper pairs; %s (%d rows unmapped, not compared across days)",
		plural(len(quotes), "quote", "quotes"), stats.net_agree, stats.net_checked, stats.net_ex, stats.range_checked, stats.paper_pairs, plural(len(problems), "problem", "problems"), unmapped)
	return len(problems) == 0
}

// b is the trading day after a: the next calendar day, or the one after a Sunday or Christmas (the
// exchange traded on Saturdays in 1929). Other holidays are not known here, so the day after one
// counts as a gap.
next_trading_day :: proc(a, b: archive.Date) -> bool {
	return previous_trading_day(b) == a
}

// Days since 1970-01-01 (Howard Hinnant's days_from_civil); 1970-01-01 was a Thursday.
days_from_civil :: proc(d: archive.Date) -> int {
	y := d.year - (1 if d.month <= 2 else 0)
	era := (y if y >= 0 else y - 399) / 400
	yoe := y - era * 400
	m := d.month
	doy := (153 * (m + (-3 if m > 2 else 9)) + 2) / 5 + d.day - 1
	doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
	return era * 146097 + doe - 719468
}
