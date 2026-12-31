package generator

import "core:mem/virtual"
import "core:testing"

@(test)
test_filings :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testing.expect_value(t, millions(3275510), "$3,275.5 M")
	testing.expect_value(t, millions(580814), "$580.8 M")
	testing.expect_value(t, class_label("prior-preferred"), "Prior preferred")
	testing.expect(t, class_rank("common") < class_rank("preferred") && class_rank("preferred") < class_rank("prior-preferred"), "class order")

	// market-data/filings.toml (tests run from the repo root).
	filings, ok := load_filings(".")
	testing.expect(t, ok && len(filings) >= 1, "filings.toml not loaded")
	found := false
	for f in filings do if f.id == "hsy-2026-q3-10-q" {
		found = true
		testing.expect(t, f.net_income == 580814 && f.eps_diluted == "2.88" && f.form == "10-Q", "Hershey Q3 2026 figures")
	}
	testing.expect(t, found, "Hershey 10-Q missing")
}

@(test)
test_security_labels :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	secs := []^Security {
		new_clone(Security{id = "h", name = "Hershey Chocolate Corporation", class = "common", printed = {"Hershey Choc."}}),
		new_clone(Security{id = "h-pf", name = "Hershey Chocolate Corporation", class = "preferred", printed = {"Hershey Choc. pf."}}),
		new_clone(Security{id = "h-pf-7", name = "Hershey Chocolate Corporation Preferred, seller 7 days", class = "preferred", printed = {"H'hey Choc. pf."}}),
		new_clone(Security{id = "p-5", name = "Philadelphia Company", class = "prior-preferred", printed = {"Phila. Co. 5% pf."}}),
		new_clone(Security{id = "p-6", name = "Philadelphia Company", class = "prior-preferred", printed = {"Phila. Co. 6% pf."}}),
	}
	labels := security_labels(secs)
	want := [?]string{"Common", "Preferred", "Preferred, seller 7 days", "Prior preferred (Phila. Co. 5% pf.)", "Prior preferred (Phila. Co. 6% pf.)"}
	for w, i in want do testing.expect_value(t, labels[i], w)
}
