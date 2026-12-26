#+feature dynamic-literals
package generator

// Benchmark for the stock quotes dataset (DESIGN.md, "Stock quotes"), milestone 1: extraction.
// Runs on the real articles/ folder, not testdata/:
//   - every row of every table with a Stock column becomes exactly one quote (none lost)
//   - 25 hand-checked rows come out with exactly these numbers

import "core:log"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:testing"

import "../archive"

load_repo_articles :: proc(t: ^testing.T) -> []^archive.Article {
	testdata, found := find_testdata()
	if !found do testing.fail_now(t, "testdata/ not found from the working directory")
	root := join_path(filepath.dir(testdata), "articles")
	files := make([dynamic]string)
	walk_md(root, "", &files)
	out := make([dynamic]^archive.Article)
	for rel in files {
		data, err := os.read_entire_file(join_path(root, rel), context.allocator)
		if err != nil do testing.fail_now(t, fmt.aprintf("cannot read %s", rel))
		a := new(archive.Article)
		perr: string
		a^, perr = archive.parse_article(rel, string(data))
		if perr != "" do testing.fail_now(t, fmt.aprintf("%s: %s", rel, perr))
		append(&out, a)
	}
	return out[:]
}

// Rows under a header with a Stock cell, counted without the extractor.
count_stock_rows :: proc(body: string) -> int {
	n := 0
	in_table, counting := false, false
	for line in strings.split_lines(body) {
		l := strings.trim_space(line)
		if !strings.has_prefix(l, "|") {
			in_table = false
			continue
		}
		if !in_table {
			in_table = true
			counting = strings.contains(l, "| Stock |") || strings.has_prefix(l, "| Stock |")
			continue
		}
		if counting && !strings.has_prefix(l, "|---") && !strings.has_prefix(l, "|:") do n += 1
	}
	return n
}

// "year_high,year_low,open,high,low,last,net,bid,ask,sales": "?" for [?], "" for no figure.
quote_numbers :: proc(q: Quote) -> string {
	parts := make([dynamic]string)
	for f in Quote_Field {
		c := q.cells[f]
		switch {
		case c.unsure:
			append(&parts, "?")
		case c.has:
			append(&parts, quote_number(c.value))
		case:
			append(&parts, "")
		}
	}
	return strings.join(parts[:], ",")
}

@(test)
test_quotes_benchmark :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	articles := load_repo_articles(t)
	quotes := make([dynamic]Quote)
	expected_rows := 0
	for a in articles {
		before := len(quotes)
		extract_quotes(a, &quotes)
		want := count_stock_rows(a.body)
		expected_rows += want
		testing.expectf(t, len(quotes) - before == want, "%s: %d quotes, %d table rows", a.path, len(quotes) - before, want)
	}
	testing.expectf(t, len(quotes) == expected_rows, "%d quotes for %d table rows", len(quotes), expected_rows)
	testing.expectf(t, len(quotes) >= 709 + 900, "only %d quotes; p41 alone has 709 rows", len(quotes))

	Fixture :: struct {
		date, period, resolved, numbers: string,
	}
	D :: "1929-10-28"
	W :: "1929-10-26"
	fixtures := []Fixture {
		{D, "day", "Hershey Chocolate", "143.875,64,130,130,112,112,-14.5,112,115,2900"},
		{D, "day", "Hershey Choc. pf.", "143.25,80,130,130,114.875,114.875,-14.125,112,115,3700"},
		{D, "day", "Hershey Ch. pr. pf.", "106.375,104,106,106,106,106,0,106,107.25,100"},
		{D, "day", "Am. Can", "184.5,107.75,150,150,135.25,136,-17.5,136,137,69300"},
		{D, "day", "Am. Can pf.", "142,136.5,141.75,141.75,138.25,138.25,-3.75,138,141,1000"},
		{D, "day", "Columbia G. & E.", "140,53.5,91.5,91.5,70,70.75,-22,70.25,71,140500"},
		{D, "day", "Gen. Motors", "91.75,47.5,53.25,53.25,47.5,47.5,-6.75,47.5,47.625,384300"},
		{D, "day", "Int. Nickel of Can.", "72.75,37.625,45.5,?,37.625,38,-7.875,37.75,38,144900"},
		{D, "day", "Int. Tel. & Tel.", "149.25,78,100,100,85,88,-15,87,88,110700"},
		{D, "day", "Johns-Manville", "242.75,130,158.5,158.5,130,132,-28.5,130,134,23400"},
		{D, "day", "Kennecott Copper", "104.875,67,76.125,76.5,70.625,70.625,-6.375,70.625,71,88000"},
		{D, "day", "Lambert Co.", "157.25,101.125,115.625,115.625,101.125,101.125,-14.375,101,105,10300"},
		{D, "day", "Nat. Biscuit", "236.75,166.5,200,200,180,180,-23.25,180,185,15100"},
		{D, "day", "N. Y. Central", "256.5,178.5,208,208.25,186,186,-22.625,186,190,44800"},
		{D, "day", "Otis Elevator", "450,276,350,350,290,290,-60,285,290,2800"},
		{D, "day", "Packard Mot. Car.", "32.5,13.5,21.75,21.75,18,18,-3.625,18,18.5,157900"},
		{D, "day", "Penn. R. R.", "110,72.5,96,96.375,90,90,-6.5,90,90.5,42800"},
		{D, "day", "Pullman Corp.", "99.25,77.5,86.75,86.75,77.5,79,-7.75,79,82,33300"},
		{D, "day", "Mont. Ward", "156.875,50,71.5,72.25,53.5,59.5,-15.375,59,60,197100"},
		{D, "day", "Kreuger & Toll.", "46.375,30.125,33,33,30.125,30.125,-3.25,30.125,30.5,32400"},
		{W, "week", "Hershey Chocolate", "143.875,64,,137.75,109.5,126.5,-4,,,23400"},
		{W, "week", "Hershey Chocolate pf", "143.25,80,,138,115,129,-0.5,,,16300"},
		{W, "week", "Hershey Chocolate pr pf", "106.375,104,,106.375,106,106,1.5,,,800"},
		{"1929-12-31", "year", "Radio Corp pf B", ",,,82.5,62,72.25,,,,498200"},
		{"1929-12-31", "year", "Abraham & Straus pf", ",,,112.5,100.5,102,-9.75,,,7110"},
		{"1929-12-31", "year", "U S Steel", ",,,261.75,150,171,19.75,,,26860700"},
		{W, "week", "RADIO CORP", "114.75,44.5,,83.5,44.5,58.625,?,,,1200000"},
		{W, "week", "ABITIBI POW & P pf", "88.625,76,,81.625,76,80,0,,,1700"},
	}
	for fx in fixtures {
		matches := 0
		for q in quotes {
			if q.resolved != fx.resolved || iso_date(q.trade_date) != fx.date || q.period != fx.period do continue
			matches += 1
			got := quote_numbers(q)
			testing.expectf(t, got == fx.numbers, "%s %s:\n  got  %s\n  want %s", fx.date, fx.resolved, got, fx.numbers)
			testing.expectf(t, q.exchange == "NYSE", "%s: exchange %q", fx.resolved, q.exchange)
		}
		testing.expectf(t, matches == 1, "%s %s %s: %d rows found, want 1", fx.date, fx.period, fx.resolved, matches)
	}
}

@(test)
test_find_written_date :: proc(t: ^testing.T) {
	d, ok := find_written_date("Transactions on the New York Stock Exchange, Monday, October 28, 1929")
	testing.expect(t, ok && d.year == 1929 && d.month == 10 && d.day == 28)
	d, ok = find_written_date("Week Ended Oct. 26, 1929")
	testing.expect(t, ok && d.month == 10 && d.day == 26)
	_, ok = find_written_date("Stocks collapse in record day")
	testing.expect(t, !ok)
}

// Milestone 2: mapping. At least 95% of the shares traded on Oct 28 (page 41) map to a security,
// and the Hershey rows of both days map to the right entries.
@(test)
test_securities_benchmark :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testdata, found := find_testdata()
	if !found do testing.fail_now(t, "testdata/ not found from the working directory")
	root := filepath.dir(testdata)
	s := Site{}
	s.cfg.root = root
	testing.expect(t, load_names(&s), "names.toml does not load")
	secs, ok := load_securities(root, s.names)
	testing.expect(t, ok, "securities.toml does not load")
	testing.expectf(t, len(secs.by_id) >= 1000, "only %d securities", len(secs.by_id))

	quotes := make([dynamic]Quote)
	for a in load_repo_articles(t) do extract_quotes(a, &quotes)
	total, mapped := 0.0, 0.0
	for &q in quotes {
		map_quote(&secs, &q)
		if iso_date(q.trade_date) != "1929-10-28" || q.period != "day" || q.exchange == "Curb" || !q.cells[.Sales].has do continue
		total += q.cells[.Sales].value
		if q.security != "" do mapped += q.cells[.Sales].value
	}
	testing.expectf(t, total > 5_000_000, "Oct 28 sales only %v", total)
	testing.expectf(t, mapped / total >= 0.95, "%.1f%% of Oct 28 shares mapped, want 95%%", 100 * mapped / total)

	// Milestone 6: every daily row of both days maps, and no security has two rows on one day.
	rows, rows_mapped := 0, 0
	seen_day := make(map[string]bool)
	for q in quotes {
		if q.period != "day" || q.exchange == "Curb" do continue
		rows += 1
		if q.security == "" {
			testing.expectf(t, false, "%s %s: %q %q maps to no security", q.paper, iso_date(q.trade_date), q.resolved, q.div)
			continue
		}
		rows_mapped += 1
		if special_delivery(quote_mark(q.resolved)) do continue // beside the regular row
		k := fmt.tprintf("%s|%s|%s", q.paper, iso_date(q.trade_date), q.security)
		testing.expectf(t, !seen_day[k], "%s: two rows map to %s", iso_date(q.trade_date), q.security)
		seen_day[strings.clone(k)] = true
	}
	testing.expectf(t, rows_mapped == rows, "%d of %d daily rows mapped", rows_mapped, rows)

	// Milestone 8: each day runs A to Z (the continuation pages are in), and the Sales column adds
	// up to at least 95% of the day's total printed above the table (cells marked [?] count as 0;
	// Oct 28 95.5%, or 97.3% counting them; Oct 29 97.3%, or 99.7%).
	Day_Total :: struct {
		date:    string,
		printed: f64,
	}
	for d in ([]Day_Total{{"1929-10-28", 9_212_800}, {"1929-10-29", 16_410_030}}) {
		sum := 0.0
		has_a, has_z := false, false
		for q in quotes {
			if q.period != "day" || q.paper != "nyt" || q.exchange == "Curb" || iso_date(q.trade_date) != d.date do continue
			if q.cells[.Sales].has do sum += q.cells[.Sales].value
			has_a ||= q.security == "abitibi-power-paper"
			has_z ||= q.security == "zenith-radio"
		}
		testing.expectf(t, has_a && has_z, "%s: the list does not run from Abitibi to Zenith", d.date)
		testing.expectf(t, sum >= 0.95 * d.printed, "%s: sales add up to %.0f, %.1f%% of the printed %.0f", d.date, sum, 100 * sum / d.printed, d.printed)
	}

	want := map[string]string {
		"1929-10-28|Hershey Chocolate"       = "hershey-chocolate",
		"1929-10-28|Hershey Choc. pf."       = "hershey-chocolate-pf",
		"1929-10-28|Hershey Ch. pr. pf."     = "hershey-chocolate-prior-pf",
		"1929-10-26|Hershey Chocolate"       = "hershey-chocolate",
		"1929-10-26|Hershey Chocolate pf"    = "hershey-chocolate-pf",
		"1929-10-26|Hershey Chocolate pr pf" = "hershey-chocolate-prior-pf",
	}
	seen := 0
	seen_key := make(map[string]bool)
	for q in quotes {
		key := fmt.tprintf("%s|%s", iso_date(q.trade_date), q.resolved)
		id, has := want[key]
		if !has do continue
		if !seen_key[key] do seen += 1
		seen_key[strings.clone(key)] = true
		testing.expectf(t, q.security == id, "%s %s mapped to %q, want %q", iso_date(q.trade_date), q.resolved, q.security, id)
	}
	testing.expectf(t, seen == len(want), "found %d of %d Hershey rows", seen, len(want))
}

// Milestone 3: the Hershey preferred page has a chart and the Oct 28 row.
@(test)
test_security_page_parts :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testdata, _ := find_testdata()
	secs, _ := load_securities(filepath.dir(testdata))
	daily := make([dynamic]Quote)
	for a in load_repo_articles(t) {
		qs := make([dynamic]Quote)
		extract_quotes(a, &qs)
		for &q in qs {
			map_quote(&secs, &q)
			if q.security == "hershey-chocolate-pf" && q.period == "day" do append(&daily, q)
		}
	}
	testing.expect(t, len(daily) >= 1, "no daily Hershey preferred quotes")
	b := strings.builder_make()
	security_chart(&b, daily[:], false)
	quote_table(&b, daily[:], "Date")
	html := strings.to_string(b)
	testing.expect(t, strings.contains(html, "<svg") && strings.contains(html, `class="day `), "no chart")
	testing.expect(t, strings.contains(html, ">1929-10-28</a>") && strings.contains(html, "<td>114⅞</td>") && strings.contains(html, "<td>3,700</td>"), "no Oct 28 row")
}

// Milestones 4 and 7: checks. On the real Oct 28 and Oct 29 tables every Net change that can be
// compared agrees with the previous day's close and no check fails (milestone 7: each problem was
// looked up on the scan and corrected or marked [?]), and planted errors of each kind are found.
@(test)
test_quote_checks :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testdata, _ := find_testdata()
	secs, _ := load_securities(filepath.dir(testdata))
	quotes := make([dynamic]Quote)
	for a in load_repo_articles(t) do extract_quotes(a, &quotes)
	for &q in quotes do map_quote(&secs, &q)

	problems, stats := check_quotes(quotes[:])
	testing.expectf(t, stats.net_checked >= 700, "only %d Net changes compared across days", stats.net_checked)
	testing.expectf(t, stats.net_agree + stats.net_ex == stats.net_checked, "%d of %d Net changes agree (%d ex-dividend)", stats.net_agree, stats.net_checked, stats.net_ex)
	// Two papers may print different figures for the same day (the Evening Star went to press before the
	// close), so those are counted; a problem inside one paper's own tables fails.
	between_papers := 0
	for p in problems {
		if p.kind == "cross-paper" do between_papers += 1
		else do testing.expectf(t, false, "%s %s: %s", iso_date(p.q.trade_date), p.q.resolved, p.message)
	}
	log.infof("%d figures differ in %d rows printed by two papers", between_papers, stats.paper_pairs)
	testing.expectf(t, between_papers * 100 <= stats.paper_pairs * 4 * 15, "%d figures differ in %d rows printed by two papers", between_papers, stats.paper_pairs)

	hershey := -1
	for q, i in quotes do if q.security == "hershey-chocolate" && iso_date(q.trade_date) == "1929-10-29" && q.period == "day" do hershey = i
	if hershey < 0 do testing.fail_now(t, "no Hershey Chocolate quote for Oct 29")
	for p in problems do testing.expectf(t, p.q != &quotes[hershey], "real Hershey row flagged: %s", p.message)

	found :: proc(problems: []Quote_Problem, kind, security: string) -> bool {
		for p in problems do if p.kind == kind && p.q.security == security do return true
		return false
	}
	// Last 87 with Net -26 means Monday closed at 113, but Monday's Last was 112.
	bad := slice.clone(quotes[:])
	bad[hershey].cells[.Last].value = 87
	ps, _ := check_quotes(bad)
	testing.expect(t, found(ps, "cross-day", "hershey-chocolate"), "wrong Last not found across days")

	bad = slice.clone(quotes[:])
	bad[hershey].cells[.Open].value = 99 // above High 95
	ps, _ = check_quotes(bad)
	testing.expect(t, found(ps, "day", "hershey-chocolate"), "First above High not found")

	other := quotes[hershey]
	other.paper = "wsj"
	other.cells[.Last].value = 86.5
	withpaper := make([dynamic]Quote)
	append(&withpaper, ..quotes[:])
	append(&withpaper, other)
	ps, _ = check_quotes(withpaper[:])
	testing.expect(t, found(ps, "cross-paper", "hershey-chocolate"), "papers disagreeing not found")
}

// The trading marks after a stock's name: which rows may fail the Net check legitimately.
@(test)
test_quote_marks :: proc(t: ^testing.T) {
	cases := []struct {
		name: string,
		want: Quote_Mark,
	}{
		{"Penn. R. R., x d.", .Ex_Dividend},
		{"Burns Br., Cl. A xd", .Ex_Dividend},
		{"Comwlth. & So. ex d", .Ex_Dividend},
		{"Loew's pf. x w x d", .Ex_Dividend},
		{"Grigsby Grun. x rts.", .Ex_Rights},
		{"Bang. & Aroos. x r", .Ex_Rights},
		{"Reynolds Spring ex rts.", .Ex_Rights},
		{"Am. Ice pf. s. 10 d.", .Sellers_Option},
		{"M'Graw H. Pub. s 7d.", .Sellers_Option}, {"Colum. Carb. s-15-days", .Sellers_Option},
		{"Seaboard Air L., cash", .Cash},
		{"Tobacco Pr., A cash", .Cash},
		{"E. P. & L. pf., odd lot", .Odd_Lot},
		{"Macy (R. H.) & Co. (odd lot)", .Odd_Lot},
		{"Nat. Cash Reg., A", .None},
		{"Alg. Corp. pf. x w", .None},
		{"Federal Screw Works", .None},
		{"Pub. Svc., N. J. pf.", .None},
	}
	for c in cases do testing.expectf(t, quote_mark(c.name) == c.want, "%q: got %v, want %v", c.name, quote_mark(c.name), c.want)

	// The mark may stand after the dividend rate instead, in the Div column.
	rows := []struct {
		name, div: string,
		want:      Quote_Mark,
	}{
		{"Am. Seating", "(2) xd", .Ex_Dividend},
		{"Am. Tel. & Tel.", "(9) x. d.", .Ex_Dividend},
		{"Web.-Eisen. pf.", "(7) xd*", .Ex_Dividend},
		{"Kroger G. & B.", "x d. (c1)", .Ex_Dividend},
		{"Penn. R. R.", "(4) x rts", .Ex_Rights},
		{"Am. Ice pf. s. 10 d.", "(6)", .Sellers_Option},
		{"Gen. Motors", "(†3.60)", .None},
		{"Radio Corp.", "", .None},
	}
	for r in rows {
		q := Quote{resolved = r.name, div = r.div}
		testing.expectf(t, row_mark(&q) == r.want, "%q %q: got %v, want %v", r.name, r.div, row_mark(&q), r.want)
	}

	// The Star prints an "x" before the sales figure.
	star := Quote{resolved = "Eastman Kodak", div = "(6)"}
	star.cells[.Sales].text = "x 13"
	testing.expect_value(t, row_mark(&star), Quote_Mark.Ex_Dividend)
	star.cells[.Sales].text = "13"
	testing.expect_value(t, row_mark(&star), Quote_Mark.None)
}

@(test)
test_next_trading_day :: proc(t: ^testing.T) {
	d :: proc(y, m, dd: int) -> archive.Date {return archive.Date{year = y, month = m, day = dd}}
	testing.expect(t, next_trading_day(d(1929, 10, 28), d(1929, 10, 29)), "Monday -> Tuesday")
	testing.expect(t, next_trading_day(d(1929, 10, 26), d(1929, 10, 28)), "Saturday -> Monday")
	testing.expect(t, !next_trading_day(d(1929, 10, 25), d(1929, 10, 27)), "Friday -> Sunday is a gap")
	testing.expect(t, !next_trading_day(d(1929, 10, 21), d(1929, 10, 28)), "a week is a gap")
	testing.expect(t, next_trading_day(d(1929, 12, 24), d(1929, 12, 26)), "Christmas Eve -> the day after Christmas")
	testing.expect(t, next_trading_day(d(1929, 12, 31), d(1930, 1, 2)) == false, "New Year's Day is a gap")
	testing.expect(t, days_from_civil(d(1970, 1, 1)) == 0, "epoch")
}

// Charts and statistics stay inside the year with the most days; mixed tables say "Year High".
@(test)
test_main_year :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	day :: proc(y, m, d: int) -> (q: Quote) {
		q.trade_date = {year = y, month = m, day = d}
		return
	}
	quotes := []Quote{day(1929, 12, 30), day(1929, 12, 31), day(1930, 12, 30)}
	got := main_year(quotes)
	testing.expect(t, len(got) == 2 && got[1].trade_date.year == 1929, "1929 has the most days")
	tie := main_year(quotes[1:])
	testing.expect(t, len(tie) == 1 && tie[0].trade_date.year == 1929, "a tie takes the earlier year")
	testing.expect(t, len(main_year(nil)) == 0, "no quotes")
	hi, lo := year_heads(quotes)
	testing.expect(t, hi == "Year High" && lo == "Year Low", "several years")
	hi, lo = year_heads(quotes[2:])
	testing.expect(t, hi == "1930 High" && lo == "1930 Low", "one year")
}

// An afternoon paper's table that stops at 2:20: the hour's price is Last, marked with its hour,
// and the next day's Net is not compared with it.
@(test)
test_partial_day :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	for h in ([]string{"2:20", "2:00", "11:30"}) do testing.expectf(t, is_clock_time(h), "%s is an hour", h)
	for h in ([]string{"close", "2:2", ":20", "2:200", "a:20", ""}) do testing.expectf(t, !is_clock_time(h), "%q is no hour", h)
	for s in ([]string{"x 1", "x31", "xr 17", "z50", "y50", "10s", "1,200"}) do testing.expectf(t, is_whole_number(sales_figure(s)), "sales %q", s)

	table := "New York Stock Exchange, Thursday, November 21, 1963.\n\n| Stock | Div | Sales | High | Low | %s | Net |\n|---|---|---:|---:|---:|---:|---:|\n| Adams Exp | | 5 | 28 | 27 | 27½ | +¼ |"
	for header in ([]string{"2:20", "Close"}) {
		quotes := make([dynamic]Quote)
		first := archive.Article{code = "star", title = "Transactions on the New York Stock Exchange, November 21, 1963", body = fmt.aprintf(table, header), date = {year = 1963, month = 11, day = 21}}
		body, _ := strings.replace_all(fmt.aprintf(table, header), "November 21", "November 22")
		second := first
		second.title, second.body, second.date = "Transactions on the New York Stock Exchange, November 22, 1963", body, {year = 1963, month = 11, day = 22}
		extract_quotes(&first, &quotes)
		extract_quotes(&second, &quotes)
		testing.expect_value(t, len(quotes), 2)
		for &q in quotes do q.security = "adams-express"
		partial := header == "2:20"
		testing.expect_value(t, quotes[0].partial, partial)
		testing.expect_value(t, quotes[0].cells[.Last].value, 27.5)
		testing.expect_value(t, quotes[0].cells[.Last].text, partial ? "27½ (2:20)" : "27½")
		problems, _ := check_quotes(quotes[:])
		testing.expect_value(t, len(problems), partial ? 0 : 1)
	}
}

// The papers of January 1929 still print the 1928 range: it is not the range of the trading year.
@(test)
test_other_year_range :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	head := []string{"1928 High", "1928 Low", "Stock", "High", "Low", "Last"}
	c := column_roles(head, 1929)
	testing.expect(t, c.yr_high == -1 && c.yr_low == -1 && c.high == 3 && c.low == 4, "1928 range in 1929")
	c = column_roles(head, 1928)
	testing.expect(t, c.yr_high == 0 && c.yr_low == 1, "1928 range in 1928")
	c = column_roles([]string{"Year High", "Year Low", "High"}, 1929)
	testing.expect(t, c.yr_high == 0 && c.yr_low == 1, "no year in the heading")
}
