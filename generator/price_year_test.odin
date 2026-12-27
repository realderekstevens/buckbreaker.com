package generator

import "core:fmt"
import "core:strings"
import "core:testing"

@(test)
test_price_year_days :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	add :: proc(out: ^[dynamic]Quote, paper: string, day, n: int, partial := false) {
		for i in 0 ..< n do append(out, Quote{trade_date = {year = 1929, month = 10, day = day}, period = "day", exchange = "NYSE", paper = paper, partial = partial, security = fmt.aprintf("s%d", i)})
	}
	q := make([dynamic]Quote)
	add(&q, "star", 24, 300)
	add(&q, "nyt", 24, 200) // the NYT wins when its list is full
	add(&q, "nyt", 23, 20) // too short to be the market
	add(&q, "star", 23, 150)
	add(&q, "star", 25, 400, true) // stops before the close
	days := price_year_days(q[:], 1929)
	testing.expect_value(t, len(days), 2)
	if len(days) != 2 do return
	testing.expect(t, days[0].date == "1929-10-23" && days[0].rows[0].paper == "star" && len(days[0].rows) == 150, "short NYT list used")
	testing.expect(t, days[1].date == "1929-10-24" && days[1].rows[0].paper == "nyt" && len(days[1].rows) == 200, "NYT not preferred")
}

@(test)
test_article_changes :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	out := make(map[string]string)
	parse_article_changes("@2026-12-26\n\narticles/a.md\n@2026-12-01\n\narticles/a.md\narticles/b.md\n", &out)
	testing.expect_value(t, out["a.md"], "2026-12-26")
	testing.expect_value(t, out["b.md"], "2026-12-01")
}

@(test)
test_noindex_head :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	s := Site{}
	b := strings.builder_make()
	open_page(&s, &b, {title = "T", url = "/x/", noindex = true})
	testing.expect(t, strings.contains(strings.to_string(b), `content="noindex, follow"`) && s.unlisted["/x/"], "noindex missing")
}

@(test)
test_price_sheets :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	s := Site{}
	s.cfg.base_url = "https://x.test"
	sec := Security{id = "acme", name = "Acme, Inc."}
	s.securities.by_id = make(map[string]^Security)
	s.securities.by_id["acme"] = &sec
	quote :: proc(day: int, high, low, last, net: f64) -> Quote {
		q := Quote{trade_date = {year = 1929, month = 10, day = day}, pub_date = {year = 1929, month = 10, day = day + 1}, paper = "nyt", page = 32, security = "acme", article = "1929/10/25/nyt/list.md"}
		q.cells[.High] = {has = true, value = high}
		q.cells[.Low] = {has = true, value = low}
		q.cells[.Last] = {has = true, value = last}
		q.cells[.Net] = {has = true, value = net}
		q.cells[.Sales] = {has = true, value = 500}
		return q
	}
	a, b: Price_Day_List
	a.date, b.date = "1929-10-24", "1929-10-25"
	append(&a.rows, quote(24, 50, 40, 41.5, -8))
	append(&b.rows, quote(25, 45, 38, 44, 2.5))
	days := []Price_Day_List{a, b}
	all := price_year_csv(&s, days)
	testing.expect(t, strings.contains(all, ",nyt,1929-10-25,32,https://x.test/securities/acme/,https://x.test/1929/10/25/nyt/32/\n"), all)
	stocks := price_stocks_csv(&s, days, {"acme"})
	testing.expect(t, strings.contains(stocks, ",2,1929-10-24,41.5,1929-10-25,44,50,1929-10-24,38,1929-10-25,https://x.test/securities/acme/\n"), stocks)
	by_day := price_days_csv(&s, days)
	testing.expect(t, strings.contains(by_day, "1929-10-24,1,500,0,1,0,,,https://x.test/1929/10/25/nyt/list/,https://x.test/1929/10/25/nyt/32/,nyt,1929-10-25,32\n"), by_day)
}

@(test)
test_dated_form_ends_soonest :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	older := Security{id = "older", until = "1929-01-10"}
	old := Security{id = "old", until = "1929-06-01"}
	secs: Securities
	secs.by_id = make(map[string]^Security)
	secs.by_id["older"], secs.by_id["old"] = &older, &old
	for order in ([][2]string{{"older", "old"}, {"old", "older"}}) {
		list := make([dynamic]string)
		append(&list, order[0], order[1])
		secs.dated = make(map[string][dynamic]string)
		secs.dated["Timken"] = list
		for c in ([][2]string{{"4", "older"}, {"31", "old"}}) {
			q := Quote{resolved = "Timken", date_found = true, trade_date = {year = 1929, month = 1, day = 4 if c[0] == "4" else 31}}
			map_quote(&secs, &q)
			testing.expect_value(t, q.security, c[1])
		}
	}
}
