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
