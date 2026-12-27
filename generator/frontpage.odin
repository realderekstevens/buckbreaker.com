package generator

// The front page ("/") when site.hero_title is set and site.feature is an event, top to bottom:
//   a newspaper nameplate over the menu bar,
//   the lead: the first featured security's figures and daily chart, beside the newest posts and the
//     newest transcriptions (stock tables included),
//   tiles: the market on the hero issue's day and the month's calendar,
//   price cards for the big stocks (site.home_stocks) and the newest daily stock tables,
//   shelves of front pages (site.shelves) and stories to read (site.home_stories),
//   the microfilm reader: one large front page and a film strip of days (site.reel); site.js swaps
//     the page in place, and without it each frame is a link,
//   a card per event,
//   the featured securities: daily tables and stories (figures and chart too, after the first).
// Every part whose scans, prices or settings are missing is left out.

import "core:fmt"
import "core:slice"
import "core:strings"

import "../archive"

write_front_page :: proc(s: ^Site, b: ^strings.Builder, e: ^Event, quotes: []Quote, posts: []Post) {
	iss := issue_on(s, s.cfg.hero_issue, "")
	fmt.sbprintln(b, `<section class="lead">`)
	fmt.sbprintln(b, `<div class="lead-main">`)
	fmt.sbprintfln(b, `<p class="kicker"><a href="%s">%s</a>, day by day</p>`, event_url(e), esc(e.title))
	fmt.sbprintfln(b, `<h1>%s</h1>`, esc(s.cfg.hero_title))
	if !write_lead_security(s, b, quotes) && s.cfg.hero_lede != "" do fmt.sbprintfln(b, `<p class="lede">%s</p>`, esc(s.cfg.hero_lede))
	fmt.sbprintln(b, `</div>`)
	fmt.sbprintln(b, `<div class="lead-side">`)
	write_latest(s, b, posts)
	fmt.sbprintln(b, `</div>`)
	fmt.sbprintln(b, `</section>`)

	fmt.sbprintln(b, `<section class="tiles">`)
	if iss != nil do write_market_tile(s, b, iss, quotes)
	if iss != nil do write_calendar_tile(s, b, e, iss.date)
	fmt.sbprintln(b, `</section>`)

	write_stock_cards(s, b, quotes)
	write_newest_tables(s, b)
	write_shelves(s, b)
	write_home_stories(s, b)
	write_reel(s, b)
	write_event_cards(s, b)
	write_featured_securities(s, b, quotes, true)
}

// The issue of "YYYY-MM-DD" from the paper `code` ("" for the day's first paper), or nil.
issue_on :: proc(s: ^Site, date, code: string) -> ^Issue {
	d, ok := archive.parse_date_prefix(date)
	if !ok do return nil
	day := find_day(s, d)
	if day == nil do return nil
	for iss in day.issues do if code == "" || iss.code == code do return iss
	return nil
}

front_stem :: proc(iss: ^Issue) -> string {
	for p in iss.pages do if p.page == 1 do return p.stem
	return ""
}

// The New York Stock Exchange on the day the hero issue reported, and its biggest losers.
write_market_tile :: proc(s: ^Site, b: ^strings.Builder, iss: ^Issue, quotes: []Quote) {
	m, ok := issue_markets(iss, quotes)
	if !ok || len(m.days) == 0 || len(m.days[0].rows) == 0 do return
	d := &m.days[0]
	shares := d.printed if d.printed != "" else thousands(int(d.shares))
	fmt.sbprintln(b, `<div class="tile wide3 split"><div>`)
	fmt.sbprintfln(b, `<p class="kicker">The market, %s</p>`, short_date(d.trade))
	fmt.sbprintfln(b, `<p class="big">%s</p><p class="sub">shares, %s</p>`, esc(shares), esc(d.name))
	fmt.sbprintfln(b, `<div class="breadth" role="img" aria-label="%d losers, %d even, %d winners"><span class="down" style="flex:%d"></span><span class="flat" style="flex:%d"></span><span class="up" style="flex:%d"></span></div>`, d.down, d.flat, d.up, d.down, d.flat, d.up)
	fmt.sbprintfln(b, `<p class="counts"><span class="down">%d losers</span> · %d even · <span class="up">%d winners</span></p>`, d.down, d.flat, d.up)
	fmt.sbprintln(b, `</div><div>`)
	fmt.sbprintln(b, `<p class="kicker">Biggest losers</p><ol class="rows">`)
	for q in top_rows(d.rows[:], 3, by_loss) {
		p, _ := pct_change(q)
		fmt.sbprintfln(b, `<li>%s <span class="down">%.1f%%</span></li>`, quote_name(s, q), p)
	}
	fmt.sbprintfln(b, `</ol><p class="more"><a href="%s#summary">Every table from that day →</a></p>`, markets_url(iss))
	fmt.sbprintln(b, `</div></div>`)
}

// The hero issue's month: days with scans are links, the event's key dates are lit.
write_calendar_tile :: proc(s: ^Site, b: ^strings.Builder, e: ^Event, d: archive.Date) {
	scanned, marked := make(map[int]bool), make(map[int]bool)
	for day in s.days do if day.date.year == d.year && day.date.month == d.month do scanned[day.date.day] = true
	for tag in e.tags do for k in tag.dates do if k.year == d.year && k.month == d.month do marked[k.day] = true
	fmt.sbprintln(b, `<div class="tile tile-cal">`)
	write_month_cal(b, d.year, d.month, scanned, marked)
	fmt.sbprintfln(b, `<p class="more"><a href="/%d/">All of %d →</a></p>`, d.year, d.year)
	fmt.sbprintln(b, `</div>`)
}

LATEST_POSTS :: 4
LATEST_ARTICLES :: 4

// The newest posts, then the newest transcriptions of every kind.
write_latest :: proc(s: ^Site, b: ^strings.Builder, posts: []Post) {
	if len(posts) > 0 {
		fmt.sbprintln(b, `<div class="tile"><p class="kicker">Recent changes</p><ul class="latest">`)
		for p in posts[:min(len(posts), LATEST_POSTS)] do fmt.sbprintfln(b, `<li><a href="/GitHub/%s/">%s</a><span class="meta">%s</span></li>`, p.slug, esc(p.title), esc(post_when(p)))
		fmt.sbprintln(b, `</ul></div>`)
	}
	recent := recent_articles(s)
	if len(recent) > 0 {
		fmt.sbprintln(b, `<div class="tile"><p class="kicker">New articles and tables</p><ul class="latest">`)
		for r in recent[:min(len(recent), LATEST_ARTICLES)] do fmt.sbprintfln(b, `<li><a href="%s">%s</a><span class="meta">%s, %s</span></li>`, article_url(r.iss, r.a), esc(r.a.title), esc(paper_name(s, r.iss.code)), short_date(r.iss.date))
		fmt.sbprintln(b, `</ul></div>`)
	}
}

// The first featured security with prices: name, figures and chart. False when there is none.
write_lead_security :: proc(s: ^Site, b: ^strings.Builder, quotes: []Quote) -> bool {
	for id in s.cfg.featured_securities {
		sec, has := s.securities.by_id[id]
		if !has do continue
		daily := featured_days(quotes, id)
		q29, ok := last_printed_close(daily)
		if !ok do continue
		fmt.sbprintln(b, `<div class="featured-panel lead-security">`)
		write_featured_head(b, sec, daily, q29)
		fmt.sbprintln(b, `</div>`)
		return true
	}
	return false
}

// site.shelves, a flat list: "# Title | note" starts a shelf and "YYYY-MM-DD paper Label" puts a
// front page on it. Front pages without a scan are skipped, and so is a shelf left empty.
write_shelves :: proc(s: ^Site, b: ^strings.Builder) {
	open := false
	title, note := "", ""
	for line in s.cfg.shelves {
		if strings.has_prefix(line, "#") {
			if open do fmt.sbprintln(b, `</div></section>`)
			open = false
			head, _, rest := strings.partition(line[1:], "|")
			title, note = strings.trim_space(head), strings.trim_space(rest)
			continue
		}
		parts := strings.split_n(line, " ", 3)
		if len(parts) != 3 do continue
		iss := issue_on(s, parts[0], parts[1])
		if iss == nil || front_stem(iss) == "" do continue
		img := publish_image(s, front_stem(iss), "t300.webp")
		if img == "" do continue
		if !open {
			fmt.sbprintfln(b, `<section class="shelf"><h2>%s <span>%s</span></h2><div class="shelf-row">`, esc(title), esc(note))
			open = true
		}
		fmt.sbprintfln(b, `<a class="shelved" href="%s"><img src="%s" alt="%s, %s, front page" width="300" height="400" loading="lazy"><b>%s</b><span class="meta">%s<br>%s</span></a>`, issue_url(iss), img, esc(paper_name(s, iss.code)), short_date(iss.date), esc(parts[2]), esc(paper_name(s, iss.code)), short_date(iss.date))
	}
	if open do fmt.sbprintln(b, `</div></section>`)
}

// The microfilm reader over site.reel ("YYYY-MM-DD paper", or the date alone for the day's first
// paper). It opens on the hero issue when that is on the reel.
write_reel :: proc(s: ^Site, b: ^strings.Builder) {
	reel := make([dynamic]^Issue)
	start := 0
	for date in s.cfg.reel {
		day, _, code := strings.partition(date, " ")
		iss := issue_on(s, day, code)
		if iss == nil || front_stem(iss) == "" || publish_image(s, front_stem(iss), "r1600.webp") == "" do continue
		if day == s.cfg.hero_issue do start = len(reel)
		append(&reel, iss)
	}
	if len(reel) == 0 do return
	headline :: proc(s: ^Site, iss: ^Issue) -> string {
		if lead := lead_story(iss); lead != nil do return lead.title
		return paper_name(s, iss.code)
	}
	now := reel[start]
	fmt.sbprintln(b, `<section class="reel" data-reel>`)
	fmt.sbprintln(b, `<h2>The microfilm reader</h2>`)
	fmt.sbprintln(b, `<div class="reader">`)
	fmt.sbprintfln(b, `<a class="reader-page thumb" href="%s"><img src="%s" alt="%s, %s, front page" width="1600" height="2133" loading="lazy"></a>`, issue_url(now), publish_image(s, front_stem(now), "r1600.webp"), esc(paper_name(s, now.code)), short_date(now.date))
	fmt.sbprintfln(b, `<div class="reader-text" aria-live="polite"><p class="kicker">%s</p><h3>%s</h3><p class="meta">%s</p><p class="actions"><a class="cta" href="%s">Open this paper</a></p><p class="turn"><button type="button" class="btn" data-turn="-1">← Earlier</button> <button type="button" class="btn" data-turn="1">Later →</button></p></div>`, esc(long_date(now.date)), esc(headline(s, now)), esc(paper_name(s, now.code)), issue_url(now))
	fmt.sbprintln(b, `</div>`)
	fmt.sbprintln(b, `<div class="film">`)
	for iss, i in reel {
		cur := ` aria-current="true"` if i == start else ""
		fmt.sbprintfln(b, `<a class="frame thumb" href="%s"%s data-page="%s" data-date="%s" data-title="%s" data-paper="%s"><img src="%s" alt="" width="300" height="400" loading="lazy"><span class="label">%s %d</span></a>`, issue_url(iss), cur, publish_image(s, front_stem(iss), "r1600.webp"), esc(long_date(iss.date)), esc(headline(s, iss)), esc(paper_name(s, iss.code)), publish_image(s, front_stem(iss), "t300.webp"), MONTHS[iss.date.month - 1][:3], iss.date.day)
	}
	fmt.sbprintln(b, `</div></section>`)
}

// site.home_stocks: a small card per security with its line of closes, the year's printed high and
// low, and how far the low was under the high.
write_stock_cards :: proc(s: ^Site, b: ^strings.Builder, quotes: []Quote) {
	open := false
	for id in s.cfg.home_stocks {
		sec, has := s.securities.by_id[id]
		if !has do continue
		daily := one_per_day(featured_days(quotes, id))
		last, ok := last_printed_close(daily)
		if !ok do continue
		hi, lo := last.cells[.Year_High], last.cells[.Year_Low]
		if !hi.has || !lo.has || hi.unsure || lo.unsure || hi.value <= 0 do continue
		year := iso_date(last.trade_date)[:4]
		if !open {
			fmt.sbprintfln(b, `<section class="shelf"><h2>The big stocks in %s <span>From the year's high to its low, as printed</span></h2><div class="stock-cards">`, year)
			open = true
		}
		fmt.sbprintfln(b, `<a class="tile stock-card" href="%s"><b>%s</b>`, security_url(id), esc(sec.name))
		sparkline(b, daily)
		fmt.sbprintfln(b, `<span class="fall"><span>%s → %s</span> <span class="down">%.0f%%</span></span><span class="meta">Last close %s, %s</span></a>`, esc(hi.text), esc(lo.text), (lo.value - hi.value) / hi.value * 100, esc(last.cells[.Last].text), short_iso(iso_date(last.trade_date)))
	}
	if !open do return
	href := string(PRICE_YEAR_URL) if has_price_year(quotes) else "/securities/"
	fmt.sbprintfln(b, `</div><p class="more-link"><a href="%s">Every stock and its prices →</a></p></section>`, href)
}

// The firm closes as one line, evenly spaced by trading day on file.
sparkline :: proc(b: ^strings.Builder, daily: []Quote) {
	W :: 240.0
	H :: 56.0
	v := make([dynamic]f64, context.temp_allocator)
	for q in daily do if c := q.cells[.Last]; c.has && !c.unsure do append(&v, c.value)
	if len(v) < 2 do return
	lo, hi := slice.min(v[:]), slice.max(v[:])
	if hi == lo do hi = lo + 1
	fmt.sbprintf(b, `<svg class="spark" viewBox="0 0 %.0f %.0f" preserveAspectRatio="none" aria-hidden="true"><polyline points="`, W, H)
	for x, i in v do fmt.sbprintf(b, "%.1f,%.1f ", f64(i) / f64(len(v) - 1) * W, 3 + (hi - x) / (hi - lo) * (H - 6))
	fmt.sbprintln(b, `"/></svg>`)
}

NEWEST_TABLES :: 8

// The newest daily stock tables, with their summaries.
write_newest_tables :: proc(s: ^Site, b: ^strings.Builder) {
	n := 0
	for r in recent_articles(s) {
		if n >= NEWEST_TABLES do break
		if r.a.kind != "table" || r.a.summary == "" || !strings.has_prefix(r.a.title, "Transactions on the New York Stock Exchange") do continue
		if n == 0 do fmt.sbprintln(b, `<section class="shelf"><h2>Newest stock tables <span>Every stock traded that day, typed out from the scan</span></h2><div class="read-cards">`)
		n += 1
		// The closing prices say more on a card than the sentence every table's summary opens with.
		text := r.a.summary
		if i := strings.index(text, "Closes: "); i >= 0 do text = text[i:]
		fmt.sbprintfln(b, `<a class="tile read-card" href="%s"><b>%s</b><span class="snip">%s</span><span class="meta">%s</span></a>`, article_url(r.iss, r.a), esc(long_date(r.iss.date)), esc(text), esc(paper_name(s, r.iss.code)))
	}
	if n > 0 do fmt.sbprintln(b, `</div></section>`)
}

// site.home_stories: a card per story, in the order given.
write_home_stories :: proc(s: ^Site, b: ^strings.Builder) {
	open := false
	for want in s.cfg.home_stories {
		iss, a := find_article(s, want)
		if a == nil {
			fmt.eprintfln("newsarchive.toml: site.home_stories: no article %q", want)
			continue
		}
		if !open {
			fmt.sbprintln(b, `<section class="shelf"><h2>Stories worth reading <span>Typed out in full beside the scan</span></h2><div class="read-cards">`)
			open = true
		}
		fmt.sbprintfln(b, `<a class="tile read-card" href="%s"><b>%s</b><span class="snip">%s</span><span class="meta">%s, %s</span></a>`, article_url(iss, a), esc(a.title), esc(a.summary), esc(paper_name(s, iss.code)), short_date(iss.date))
	}
	if open do fmt.sbprintln(b, `</div></section>`)
}

// The article "YYYY/MM/DD/paper/slug", or nil.
find_article :: proc(s: ^Site, path: string) -> (^Issue, ^archive.Article) {
	for d in s.days do for iss in d.issues do for a in iss.articles do if strings.trim_suffix(a.path, ".md") == path do return iss, a
	return nil, nil
}

// A card per event: what it is and how many articles it holds.
write_event_cards :: proc(s: ^Site, b: ^strings.Builder) {
	if len(s.events) == 0 do return
	fmt.sbprintln(b, `<section class="shelf"><h2>Big events <span>Every article about each one, in order</span></h2><div class="read-cards events">`)
	for e in s.events do fmt.sbprintfln(b, `<a class="tile read-card" href="%s"><b>%s</b><span class="snip">%s</span><span class="meta">%s · %s</span></a>`, event_url(e), esc(e.title), esc(e.intro), esc(e.span), plural(len(e.hits), "article", "articles"))
	fmt.sbprintln(b, `</div></section>`)
}
