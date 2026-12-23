#+feature dynamic-literals
package generator

// The NYT printed what sixteen stocks lost on Oct 28, 1929 (page 1, Oct 29). The share counts in
// securities.toml times the Net column of our table must give its figures. Three of its rows do
// not multiply out as printed (Union Carbide, U. S. Steel by a rounded half dollar, Westinghouse).
// Two more are left out because the paper disagrees with itself: page 1 has American Radiator down
// 10⅜ and Commonwealth & Southern 3⅛, its stock table on page 41 has 38¾ to 28 (10¾) and 18¼ to 15
// (3¼); both pages were checked on the scan. Two of the rest have no Net we could read.

import "core:math"
import "core:mem/virtual"
import "core:path/filepath"
import "core:testing"

@(test)
test_market_value_matches_nyt :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testing.expect_value(t, signed_dollars(-448_905_162), "−$448,905,162")
	testing.expect_value(t, signed_dollars(1500.6), "+$1,501")
	testing.expect_value(t, short_dollars(-2_893_520_108), "$2.89 billion")

	testdata, found := find_testdata()
	if !found do testing.fail_now(t, "testdata/ not found from the working directory")
	secs, ok := load_securities(filepath.dir(testdata))
	testing.expect(t, ok, "securities.toml does not load")
	want := map[string]f64 {
		"american-telephone-telegraph"        = 448_905_162,
		"columbia-gas-electric"               = 186_500_754,
		"consolidated-gas-new-york"           = 229_023_760,
		"du-pont"                             = 169_030_625,
		"eastman-kodak"                       = 93_368_813,
		"general-electric"                    = 342_545_490,
		"general-motors"                      = 293_625_000,
		"international-nickel"                = 108_497_088,
		"new-york-central"                    = 104_914_071,
		"standard-oil-new-jersey"             = 198_749_144,
		"united-states-steel"                 = 142_293_446,
		"united-gas-improvement"              = 111_881_010,
	}
	quotes := make([dynamic]Quote)
	for a in load_repo_articles(t) do extract_quotes(a, &quotes)
	seen := 0
	for &q in quotes {
		if iso_date(q.trade_date) != "1929-10-28" || q.period != "day" || q.paper != "nyt" || q.exchange == "Curb" do continue
		map_quote(&secs, &q)
		loss, has := want[q.security]
		if !has || !q.cells[.Net].has do continue
		seen += 1
		got := -q.cells[.Net].value * f64(secs.by_id[q.security].shares)
		// The paper dropped or rounded the odd cents, and once up to $20 (AT&T is exact).
		testing.expectf(t, math.abs(got - loss) <= 20, "%s: %.2f, the NYT printed %.0f", q.security, got, loss)
	}
	testing.expectf(t, seen >= 10, "only %d of the NYT's stocks found", seen)
}
