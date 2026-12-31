package generator

import "core:mem/virtual"
import "core:strings"
import "core:testing"

@(test)
test_company_profiles :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	// The files in market-data (tests run from the repo root) load without a problem.
	profiles, ok := load_profiles(".")
	testing.expect(t, ok && profiles["hershey-chocolate"] != nil, "companies.toml")
	annuals, aok := load_annuals(".")
	testing.expect(t, aok, "annual-reports.toml")

	hershey := make([dynamic]Annual)
	for a in annuals do if a.company == "hershey-chocolate" do append(&hershey, a)
	testing.expect_value(t, len(hershey), 2)
	known := known_in_october(hershey[:])
	testing.expect(t, known != nil && known.year_end == "1928-12-31", "the accounts known in October 1929")
	eps, _ := earnings_per_share(known)
	testing.expect(t, eps > 6.59 && eps < 6.60, "1928 profit per common share")

	// Accounts that do not add up are caught.
	bad := known^
	bad.v[.Cash] += 1000
	testing.expect(t, strings.contains(annual_problem(&bad), "total_assets"), "assets")
	bad = known^
	bad.v[.Expenses] -= 1000
	testing.expect(t, strings.contains(annual_problem(&bad), "net_income"), "income")

	testing.expect_value(t, cited("A & B [2]"), `A &amp; B<sup><a href="#source-2">2</a></sup>`)
}

@(test)
test_report_files :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	lists, ok := load_report_files(".")
	testing.expect(t, ok && lists["hershey-chocolate"] != nil && len(lists["hershey-chocolate"].files) == 88, "report-files.toml")
	_, bad := parse_report_line("1929 | | ../1929.pdf | 4 | 100 | site | x.pdf")
	testing.expect(t, !bad, "a file outside the company's folder")
	testing.expect_value(t, file_size(2554716), "2.6 MB")
	testing.expect_value(t, file_size(73452), "73 KB")
}
