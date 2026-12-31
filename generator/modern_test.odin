package generator

import "core:math"
import "core:mem/virtual"
import "core:testing"

@(test)
test_modern_prices :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	sp, ok := parse_split("1986-09-15 3:1")
	testing.expect(t, ok && sp.date == "1986-09-15" && sp.ratio == 3, "split not parsed")
	_, bad := parse_split("1986 3-for-1")
	testing.expect(t, !bad, "bad split accepted")

	splits := []Split{{"1983-09-15", 2}, {"1986-09-15", 3}, {"1996-09-13", 2}, {"2004-06-15", 2}}
	testing.expect_value(t, split_factor(splits, "1929-10-28", "2026-12-21"), 24.0)
	testing.expect_value(t, split_factor(splits, "1929-10-28", "1990-01-01"), 6.0)

	testing.expect_value(t, dollars(1234567.5), "$1,234,567.50")
	testing.expect_value(t, dollars(17.3), "$17.30")

	// The files in market-data/ (tests run from the repo root).
	cpi, cok := load_cpi(".")
	testing.expect(t, cok, "cpi-u.csv not loaded")
	v, m := cpi_at(cpi, "1929-10-28")
	testing.expect(t, v == 17.3 && m == "1929-10", "CPI for Oct 1929")
	_, later := cpi_at(cpi, "2099-01-01")
	testing.expect_value(t, later, cpi.last_month)

	days, pok := load_price_csv("market-data/hsy-nasdaq.csv")
	testing.expect(t, pok && len(days) == 2513, "hsy-nasdaq.csv rows")
	if len(days) > 0 {
		testing.expect(t, days[0].date == "2016-12-21" && math.abs(days[0].close - 103.17) < 1e-9, "oldest row")
		testing.expect(t, days[len(days) - 1].date == "2026-12-21" && math.abs(days[len(days) - 1].close - 167.93) < 1e-9, "newest row")
	}
	long, lok := load_price_csv("market-data/hsy-yahoo.csv")
	testing.expect(t, lok && len(long) > 11000 && long[0].date == "1980-03-17", "hsy-yahoo.csv rows")
	// Adjusted $0.84375 on the first day was $20.25 paid, for each share of the time.
	if len(long) > 0 do testing.expect(t, math.abs(long[0].close * split_factor(splits, long[0].date, "2026-12-21") - 20.25) < 0.01, "price as paid")
}

// The home page's chart keeps to the crash year however many other years are transcribed.
@(test)
test_featured_days_one_year :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	day :: proc(year, month, day: int, security := "hershey") -> Quote {
		q := Quote{security = security, period = "day"}
		q.trade_date.year, q.trade_date.month, q.trade_date.day = year, month, day
		return q
	}
	days := featured_days({day(1939, 10, 6), day(1929, 10, 29), day(1929, 10, 28), day(1932, 12, 31), day(1929, 10, 30, "other")}, "hershey")
	testing.expect_value(t, len(days), 2)
	if len(days) == 2 do testing.expect(t, days[0].trade_date.day == 28 && days[1].trade_date.day == 29, "days out of order")
}
