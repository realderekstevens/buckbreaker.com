package generator

// Home page ("/"): the feature (site.feature in newsarchive.toml), then the whole archive (years,
// publications). The feature is either a month ("1929-10": its calendar and a card per transcribed
// front page) or an event id from events.toml ("great-crash": the event, its tags, and the front
// page of each of its key dates).

import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"

import "../archive"

write_home :: proc(s: ^Site, quotes: []Quote = nil) -> bool {
	b := strings.builder_make()
	total_pages := 0
	for d in s.days do for iss in d.issues do total_pages += len(iss.pages)
	head := Page_Head{title = s.cfg.site_title, url = "/", description = "Old newspapers and magazines, page by page: scans, transcriptions and machine text."}
	if s.cfg.home_title != "" {
		head.full_title = s.cfg.home_title
		if s.cfg.hero_lede != "" do head.description = s.cfg.hero_lede
		if d, ok := archive.parse_date_prefix(s.cfg.hero_issue); ok {
			if day := find_day(s, d); day != nil && len(day.issues) > 0 {
				for p in day.issues[0].pages do if p.page == 1 do head.image = publish_image(s, p.stem, "r1600.webp")
			}
		}
		head.jsonld = fmt.aprintf(`{{"@context":"https://schema.org","@type":"WebSite","name":%s,"url":"%s/","description":%s}}`, json_str(s.cfg.site_title), s.cfg.base_url, json_str(head.description))
	}
	open_page(s, &b, head)
	// With a featured month only: the plain home page is a snapshot test, and these lists change with time.
	event := find_event(s, s.cfg.feature)
	featured := false
	if event != nil {
		// The event leads the page with the hero inside it, then the recent lists and the welcome.
		featured = write_feature_event(s, &b, event, quotes)
		write_recent(s, &b, quotes)
		write_welcome(s, &b)
	} else {
		if _, _, ok := parse_feature(s.cfg.feature); ok do write_recent(s, &b)
		featured = write_feature(s, &b)
	}
	if featured {
		fmt.sbprintln(&b, `<h2 class="archive-head">The whole archive</h2>`)
	} else {
		fmt.sbprintln(&b, `<h1>The newspaper archive</h1>`)
	}
	fmt.sbprintfln(&b, `<p class="lede">Old newspapers and magazines, page by page — %d pages from %d publications, %d to %d. Read the scans, zoom into the print, and read the machine text.</p>`, total_pages, len(papers_with_issues(s)), s.years[0], s.years[len(s.years) - 1])
	fmt.sbprintfln(&b, `<%s id="dates">Browse by date</%s>`, "h3" if featured else "h2", "h3" if featured else "h2")
	fmt.sbprintln(&b, `<div class="years">`)
	for y in s.years do fmt.sbprintf(&b, `<a href="/%d/">%d</a>`, y, y)
	fmt.sbprintln(&b, `</div>`)
	fmt.sbprintfln(&b, `<%s>Browse by publication</%s>`, "h3" if featured else "h2", "h3" if featured else "h2")
	write_paper_list(s, &b)
	close_page(s, &b)
	return emit(s, "/", &b)
}

// "1929-10" -> 1929, 10.
parse_feature :: proc(text: string) -> (year, month: int, ok: bool) {
	parts := strings.split(text, "-", context.temp_allocator)
	if len(parts) != 2 do return
	year = strconv.parse_int(parts[0]) or_return
	month = strconv.parse_int(parts[1]) or_return
	return year, month, month >= 1 && month <= 12
}

// The day's lead story: the one whose page-1 box tops the last column (x ≥ 0.8, y ≤ 0.2),
// else the story with the most box area on page 1. nil when page 1 has no stories.
lead_story :: proc(iss: ^Issue) -> ^archive.Article {
	best: ^archive.Article
	best_area := 0.0
	for a in iss.articles {
		if a.kind != "story" do continue
		area := 0.0
		for bx in a.boxes {
			if bx.page != 1 do continue
			if bx.x >= 0.8 && bx.y <= 0.2 do return a
			area += bx.w * bx.h
		}
		if area > best_area do best, best_area = a, area
	}
	return best
}

// Writes the featured month; returns false (and writes nothing) when none is set or it has no scans.
write_feature :: proc(s: ^Site, b: ^strings.Builder) -> bool {
	year, month, ok := parse_feature(s.cfg.feature)
	if !ok do return false
	scanned := make(map[int]bool) // day -> has scans
	transcribed := make(map[int]bool) // day -> has articles
	fronts := make([dynamic]^Issue) // issues with page 1 transcribed, by date
	articles := 0
	for d in s.days {
		if d.date.year != year || d.date.month != month do continue
		scanned[d.date.day] = true
		for iss in d.issues {
			articles += len(iss.articles)
			if len(iss.articles) > 0 do transcribed[d.date.day] = true
			if lead_story(iss) != nil do append(&fronts, iss)
		}
	}
	if len(scanned) == 0 do return false

	title := fmt.aprintf("%s %d", MONTHS[month - 1], year)
	fmt.sbprintln(b, `<section class="feature">`)
	fmt.sbprintln(b, `<p class="kicker">Featured month</p>`)
	fmt.sbprintfln(b, `<h1>%s</h1>`, esc(title))
	if s.cfg.feature_intro != "" do fmt.sbprintfln(b, `<p class="lede">%s</p>`, esc(s.cfg.feature_intro))
	fmt.sbprintf(b, `<p class="meta">%s · %s transcribed · <a href="/%d/">every scanned day of %d</a>`, plural(len(fronts), "front page", "front pages"), plural(articles, "article", "articles"), year, year)
	if len(s.securities.by_id) > 0 do fmt.sbprint(b, ` · <a href="/securities/">stock prices</a>`)
	fmt.sbprintln(b, `</p>`)

	fmt.sbprintln(b, `<div class="feature-body">`)
	fmt.sbprintln(b, `<div class="feature-cal">`)
	write_month_cal(b, year, month, scanned, transcribed)
	fmt.sbprintln(b, `<p class="meta legend"><span class="key t"></span> transcribed <span class="key"></span> scans only</p>`)
	fmt.sbprintln(b, `</div>`)

	one_paper := true // name the paper on each card only when the month has several
	for iss in fronts do if iss.code != fronts[0].code do one_paper = false
	fmt.sbprintln(b, `<div class="fronts">`)
	for iss in fronts {
		lead := lead_story(iss)
		stem := ""
		for p in iss.pages do if p.page == 1 do stem = p.stem
		on_page := 0
		for a in iss.articles do if article_on_page(a, 1) do on_page += 1
		name := paper_name(s, iss.code)
		fmt.sbprintln(b, `<article class="front">`)
		thumb(s, b, page_url(iss, 1), stem, fmt.aprintf("%s %d", WEEKDAYS[weekday(iss.date.year, iss.date.month, iss.date.day)][:3], iss.date.day), fmt.aprintf("%s, %s, front page", name, short_date(iss.date)))
		if one_paper {
			fmt.sbprintfln(b, `<p class="meta">%s on page 1</p>`, plural(on_page, "article", "articles"))
		} else {
			fmt.sbprintfln(b, `<p class="meta">%s · %s</p>`, esc(name), plural(on_page, "article", "articles"))
		}
		fmt.sbprintfln(b, `<h3><a href="%s">%s</a></h3>`, article_url(iss, lead), esc(lead.title))
		fmt.sbprintln(b, `</article>`)
	}
	fmt.sbprintln(b, `</div></div></section>`)
	return true
}

find_event :: proc(s: ^Site, id: string) -> ^Event {
	if id == "" do return nil
	for e in s.events do if e.id == id do return e
	return nil
}

date_before :: proc(a, b: archive.Date) -> bool {
	if a.year != b.year do return a.year < b.year
	if a.month != b.month do return a.month < b.month
	return a.day < b.day
}

// Writes the featured event: its title and intro, its tags, a calendar of the month with the most
// key dates, and the front page of every key date that has scans, labelled with that day's tags.
// Returns false (and writes nothing) when none of its key dates has scans.
write_feature_event :: proc(s: ^Site, b: ^strings.Builder, e: ^Event, quotes: []Quote = nil) -> bool {
	keys := make([dynamic]archive.Date) // key dates with scans, by date, once each
	for tag in e.tags do for k in tag.dates {
		if find_day(s, k) == nil do continue
		dup := false
		for o in keys do if same_day(o, k) do dup = true
		if !dup do append(&keys, k)
	}
	if len(keys) == 0 do return false
	slice.sort_by(keys[:], date_before)

	// The calendar shows the month holding the most key dates (the earliest such month on a tie).
	year, month, most := 0, 0, 0
	for k in keys {
		n := 0
		for o in keys do if o.year == k.year && o.month == k.month do n += 1
		if n > most do year, month, most = k.year, k.month, n
	}
	scanned := make(map[int]bool)
	marked := make(map[int]bool)
	for d in s.days do if d.date.year == year && d.date.month == month do scanned[d.date.day] = true
	for k in keys do if k.year == year && k.month == month do marked[k.day] = true

	fmt.sbprintln(b, `<section class="feature">`)
	span := fmt.aprintf(" · %s", e.span) if e.span != "" else ""
	if s.cfg.hero_title != "" {
		// The hero heads the event: its line is the page's h1 and the event is named above it.
		fmt.sbprintfln(b, `<p class="kicker">Featured event · <a href="%s">%s</a>%s</p>`, event_url(e), esc(e.title), esc(span))
		write_hero(s, b, quotes)
		fmt.sbprintfln(b, `<h2 class="feature-title"><a href="%s">%s</a></h2>`, event_url(e), esc(e.title))
	} else {
		fmt.sbprintfln(b, `<p class="kicker">Featured event%s</p>`, esc(span))
		fmt.sbprintfln(b, `<h1><a href="%s">%s</a></h1>`, event_url(e), esc(e.title))
	}
	intro := s.cfg.feature_intro if s.cfg.feature_intro != "" else e.intro
	if intro != "" do fmt.sbprintfln(b, `<p class="lede">%s</p>`, esc(intro))
	fmt.sbprintf(b, `<p class="meta">%s · %s transcribed · <a href="%s">the whole event</a>`, plural(len(keys), "key day", "key days"), plural(len(e.hits), "article", "articles"), event_url(e))
	if len(s.securities.by_id) > 0 do fmt.sbprint(b, ` · <a href="/securities/">stock prices</a>`)
	fmt.sbprintln(b, `</p>`)
	write_tag_chips(b, e)

	fmt.sbprintln(b, `<div class="feature-body">`)
	fmt.sbprintln(b, `<div class="feature-cal">`)
	write_month_cal(b, year, month, scanned, marked)
	fmt.sbprintfln(b, `<p class="meta legend"><span class="key t"></span> key date <span class="key"></span> scans</p>`)
	fmt.sbprintfln(b, `<p class="meta"><a href="/%d/">every scanned day of %d</a></p>`, year, year)
	fmt.sbprintln(b, `</div>`)

	fmt.sbprintln(b, `<div class="fronts">`)
	shown := 0
	for k in keys {
		if shown >= HOME_FRONTS do break
		day := find_day(s, k)
		labels := make([dynamic]string)
		for tag in day_event_tags(s, k) do if tag.event == e {
			dup := false
			for l in labels do if l == tag.label do dup = true
			if !dup do append(&labels, tag.label)
		}
		for iss in day.issues {
			stem := ""
			for p in iss.pages do if p.page == 1 do stem = p.stem
			if stem == "" do continue
			name := paper_name(s, iss.code)
			if shown >= HOME_FRONTS do break
			shown += 1
			fmt.sbprintln(b, `<article class="front">`)
			thumb(s, b, page_url(iss, 1), stem, fmt.aprintf("%s %s", WEEKDAYS[weekday(k.year, k.month, k.day)][:3], short_date(k)), fmt.aprintf("%s, %s, front page", name, short_date(k)))
			fmt.sbprintfln(b, `<p class="meta">%s</p>`, esc(strings.join(labels[:], " · ")))
			if lead := lead_story(iss); lead != nil {
				fmt.sbprintfln(b, `<h3><a href="%s">%s</a></h3>`, article_url(iss, lead), esc(lead.title))
			} else {
				fmt.sbprintfln(b, `<h3><a href="%s">%s</a></h3>`, issue_url(iss), esc(name))
			}
			fmt.sbprintln(b, `</article>`)
		}
	}
	fmt.sbprintln(b, `</div></div>`)
	total := 0
	for k in keys do if day := find_day(s, k); day != nil do for iss in day.issues do for p in iss.pages do if p.page == 1 do total += 1
	if total > shown do fmt.sbprintfln(b, `<p class="fronts-more"><a class="cta ghost" href="%s">All %d front pages of the %s →</a></p>`, event_url(e), total, esc(e.title))
	fmt.sbprintln(b, `</section>`)
	return true
}

HOME_FRONTS :: 8 // front pages of the featured event's key dates on the home page

// One month's calendar. Days in `linked` link to their day page; days also in `marked` get class "t".
write_month_cal :: proc(b: ^strings.Builder, year, month: int, linked: map[int]bool, marked: map[int]bool = nil) {
	fmt.sbprintfln(b, `<section class="month"><h3>%s</h3><div class="cal">`, MONTHS[month - 1])
	for w in WEEKDAYS do fmt.sbprintf(b, `<span class="dow">%s</span>`, w[:2])
	for _ in 0 ..< weekday(year, month, 1) do fmt.sbprint(b, `<span></span>`)
	for d in 1 ..= archive.days_in_month(year, month) {
		if linked[d] {
			cls := ` class="t"` if marked[d] else ""
			fmt.sbprintf(b, `<a%s href="/%04d/%02d/%02d/">%d</a>`, cls, year, month, d, d)
		} else {
			fmt.sbprintf(b, `<span class="d">%d</span>`, d)
		}
	}
	fmt.sbprintln(b, `</div></section>`)
}

// The welcome at the top of the home page:
// a call to check transcriptions on GitHub when the site has an edit link.
write_welcome :: proc(s: ^Site, b: ^strings.Builder) {
	if !strings.contains(s.cfg.edit_link, "/edit/") do return
	fmt.sbprintln(b, `<section class="welcome recent">`)
	fmt.sbprintln(b, `<p class="kicker">Help us get it right</p>`)
	if i := strings.index(s.cfg.edit_link, "/edit/"); i > 0 {
		repo := s.cfg.edit_link[:i]
		fmt.sbprintfln(b, `<p>Every transcription lives as a plain text file in the <a href="%s">archive on GitHub</a>. When you read an article, check it against the scan: if it matches, let us know it is confirmed; if a word, figure or name is wrong, use the article's "Edit this page" link or <a href="%s/issues">open an issue</a> on GitHub and we will fix it.</p>`, repo, repo)
	}
	fmt.sbprintln(b, `</section>`)
}

// The hero at the top of the home page: hero_title and hero_lede with a button to the hero issue
// and one to the dates beside that issue's front page, large; then one strip with the market of
// that day. Returns false (and writes nothing) when hero_title is not set.
write_hero :: proc(s: ^Site, b: ^strings.Builder, quotes: []Quote) -> bool {
	if s.cfg.hero_title == "" do return false
	iss: ^Issue
	if d, ok := archive.parse_date_prefix(s.cfg.hero_issue); ok {
		if day := find_day(s, d); day != nil && len(day.issues) > 0 do iss = day.issues[0]
	}
	fmt.sbprintln(b, `<div class="hero">`)
	fmt.sbprintln(b, `<div class="hero-text">`)
	fmt.sbprintfln(b, `<h1>%s</h1>`, esc(s.cfg.hero_title))
	if s.cfg.hero_lede != "" do fmt.sbprintfln(b, `<p class="lede">%s</p>`, esc(s.cfg.hero_lede))
	fmt.sbprint(b, `<p class="actions">`)
	if iss != nil do fmt.sbprintf(b, `<a class="cta" href="%s">Start at %s %d, %d</a>`, issue_url(iss), MONTHS[iss.date.month - 1], iss.date.day, iss.date.year)
	fmt.sbprintln(b, `<a class="cta ghost" href="#dates">Browse by date</a></p>`)
	fmt.sbprintln(b, `</div>`)
	if iss != nil do write_hero_front(s, b, iss)
	fmt.sbprintln(b, `</div>`)
	if iss != nil do write_hero_markets(s, b, iss, quotes)
	return true
}

// The hero issue's front page at a readable size, with its date, paper, tags and lead story.
write_hero_front :: proc(s: ^Site, b: ^strings.Builder, iss: ^Issue) {
	name := paper_name(s, iss.code)
	stem := ""
	for p in iss.pages do if p.page == 1 do stem = p.stem
	small := publish_image(s, stem, "t300.webp") if stem != "" else ""
	big := publish_image(s, stem, "r1600.webp") if stem != "" else ""
	fmt.sbprintln(b, `<figure class="hero-front">`)
	if small != "" {
		srcset := fmt.aprintf(` srcset="%s 300w, %s 1600w" sizes="(max-width: 900px) 60vw, 380px"`, small, big) if big != "" else ""
		fmt.sbprintfln(b, `<a class="hero-scan" href="%s"><img src="%s"%s alt="%s, %s, front page" width="300" height="400" fetchpriority="high"></a>`, page_url(iss, 1), small, srcset, esc(name), short_date(iss.date))
	}
	fmt.sbprintln(b, `<figcaption>`)
	labels := make([dynamic]string, context.temp_allocator)
	for tag in day_event_tags(s, iss.date) do if !slice.contains(labels[:], tag.label) do append(&labels, tag.label)
	kicker := "Featured issue"
	if len(labels) > 0 do kicker = fmt.aprintf("Featured issue · %s", strings.join(labels[:], " · "))
	fmt.sbprintfln(b, `<p class="kicker">%s</p>`, esc(kicker))
	fmt.sbprintfln(b, `<p class="hero-date"><a href="%s">%s</a></p>`, issue_url(iss), esc(long_date(iss.date)))
	if lead := lead_story(iss); lead != nil do fmt.sbprintfln(b, `<p class="lead"><a href="%s">%s</a></p>`, article_url(iss, lead), esc(lead.title))
	fmt.sbprintfln(b, `<p class="meta">%s · %s</p>`, esc(name), plural(len(iss.pages), "page", "pages"))
	fmt.sbprintln(b, `</figcaption></figure>`)
}

// Under the hero, one strip: what the market did that day, per exchange (shares, declines,
// gains, unchanged, breadth bar), the biggest declines and the most active stocks of the New York
// Stock Exchange, and a link to the issue's markets page.
write_hero_markets :: proc(s: ^Site, b: ^strings.Builder, iss: ^Issue, quotes: []Quote) {
	m, ok := issue_markets(iss, quotes)
	if !ok || len(m.days) == 0 || len(m.days[0].rows) == 0 do return
	d0 := &m.days[0]
	fmt.sbprintln(b, `<section class="market-strip">`)
	fmt.sbprintfln(b, `<header><p class="kicker">The market on %s, %s %d, %d</p><a class="more" href="%s#summary">Every table from that day →</a></header>`, WEEKDAYS[weekday(d0.trade.year, d0.trade.month, d0.trade.day)], MONTHS[d0.trade.month - 1], d0.trade.day, d0.trade.year, markets_url(iss))
	fmt.sbprintln(b, `<div class="ms-grid">`)
	for &d in m.days {
		if len(d.rows) == 0 do continue
		shares := d.printed if d.printed != "" else thousands(int(d.shares))
		short := "NYSE" if d.exchange == "NYSE" else "Curb Exchange" if d.exchange == "Curb" else d.name
		fmt.sbprintln(b, `<div class="ms-ex">`)
		fmt.sbprintfln(b, `<p class="ms-name">%s</p>`, esc(short))
		fmt.sbprintfln(b, `<p class="ms-big">%s <span>shares</span></p>`, esc(shares))
		fmt.sbprintfln(b, `<p class="ms-counts"><span class="down">%d declined</span><span class="up">%d gained</span><span>%d unchanged</span></p>`, d.down, d.up, d.flat)
		fmt.sbprintfln(b, `<div class="breadth" role="img" aria-label="%d gained, %d declined, %d unchanged"><span class="up" style="flex:%d"></span><span class="flat" style="flex:%d"></span><span class="down" style="flex:%d"></span></div>`, d.up, d.down, d.flat, d.up, d.flat, d.down)
		fmt.sbprintln(b, `</div>`)
	}
	list :: proc(s: ^Site, b: ^strings.Builder, title: string, rows: []Quote, pct: bool) {
		if len(rows) == 0 do return
		fmt.sbprintfln(b, `<div class="ms-list"><p class="ms-name">%s</p><ol>`, title)
		for q in rows {
			if pct {
				p, _ := pct_change(q)
				fmt.sbprintfln(b, `<li>%s <span class="down">%.1f%%</span></li>`, quote_name(s, q), p)
			} else {
				fmt.sbprintfln(b, `<li>%s <span class="dim">%s</span></li>`, quote_name(s, q), esc(q.cells[.Sales].text))
			}
		}
		fmt.sbprintln(b, `</ol></div>`)
	}
	list(s, b, "Biggest declines", top_rows(d0.rows[:], 3, by_loss), true)
	list(s, b, "Most active", top_rows(d0.rows[:], 3, by_sales), false)
	fmt.sbprintln(b, `</div></section>`)
}
