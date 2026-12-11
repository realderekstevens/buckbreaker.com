package generator

// Home page with a featured month (site.feature): builds testdata/ with feature = "1929-10" and
// checks the month's calendar, a front-page card per transcribed page 1, and the archive below.
// Also: parse_feature, and lead_story's choice between the last-column story and the biggest one.

import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"

import "../archive"

// Held by every test that builds testdata/: each build rewrites testdata/out, and tests run on
// parallel threads.
testdata_build_lock: sync.Mutex

@(test)
test_home_feature :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	sync.mutex_lock(&testdata_build_lock)
	defer sync.mutex_unlock(&testdata_build_lock)
	root, found := find_testdata()
	if !found do testing.fail_now(t, "testdata/ not found from the working directory")
	cfg := archive.Config {
		root          = root,
		originals     = join_path(root, "originals"),
		scans         = join_path(root, "scans"),
		cache         = join_path(root, "cache"),
		jobs          = 1,
		site_title    = "BuckBreaker",
		base_url      = "https://buckbreaker.com",
		out           = join_path(root, "out", "feature-site"),
		feature       = "1929-10",
		feature_intro = "The month of the crash.",
	}
	defer os.remove_all(cfg.out)
	testing.expect(t, build_site(cfg), "build failed")
	testing.expect(t, check_site(cfg), "link check found broken links")

	data, err := os.read_entire_file(join_path(cfg.out, "index.html"), context.allocator)
	if err != nil do testing.fail_now(t, "no index.html")
	home := string(data)
	for want in ([]string{
			`<h1>October 1929</h1>`,
			`<p class="lede">The month of the crash.</p>`,
			`<a class="t" href="/1929/10/28/">28</a>`, // transcribed day
			`<a href="/1929/10/29/">29</a>`, // scans only
			`<span class="d">27</span>`, // no scans
			`<article class="front">`,
			`href="/1929/10/28/nyt/stocks-collapse/"`,
			`<h2 class="archive-head">The whole archive</h2>`,
			`<p class="kicker">Recent uploads</p>`,
			`<p class="kicker">Recent transcriptions</p>`,
			`<a href="/papers/`,
		}) {
		testing.expectf(t, strings.contains(home, want), "home page lacks %q", want)
	}
	testing.expect_value(t, strings.count(home, `<article class="front">`), 1)

	// A month without scans falls back to the plain home page.
	cfg.feature = "1931-02"
	cfg.out = join_path(root, "out", "feature-site-2")
	defer os.remove_all(cfg.out)
	testing.expect(t, build_site(cfg), "build failed")
	data2, _ := os.read_entire_file(join_path(cfg.out, "index.html"), context.allocator)
	testing.expect(t, strings.contains(string(data2), `<h1>The newspaper archive</h1>`), "no fallback to the plain home page")
}

@(test)
test_parse_feature_and_lead :: proc(t: ^testing.T) {
	y, m, ok := parse_feature("1929-10")
	testing.expect(t, ok && y == 1929 && m == 10, "1929-10")
	_, _, ok = parse_feature("1929-13")
	testing.expect(t, !ok, "month 13 accepted")
	_, _, ok = parse_feature("")
	testing.expect(t, !ok, "empty accepted")

	big := archive.Article{kind = "story", title = "big", boxes = {{page = 1, x = 0.03, y = 0.12, w = 0.24, h = 0.85}}}
	lead := archive.Article{kind = "story", title = "lead", boxes = {{page = 1, x = 0.61, y = 0.11, w = 0.35, h = 0.08}, {page = 1, x = 0.84, y = 0.19, w = 0.12, h = 0.79}}}
	ad := archive.Article{kind = "ad", title = "ad", boxes = {{page = 1, x = 0.85, y = 0.05, w = 0.1, h = 0.9}}}
	iss := Issue{}
	defer delete(iss.articles)
	append(&iss.articles, &big, &ad)
	testing.expect_value(t, lead_story(&iss).title, "big") // no last-column story: the biggest
	append(&iss.articles, &lead)
	testing.expect_value(t, lead_story(&iss).title, "lead") // the story topping the last column
	empty := Issue{}
	defer delete(empty.articles)
	append(&empty.articles, &ad)
	testing.expect(t, lead_story(&empty) == nil, "an ad chosen as the lead")
}
