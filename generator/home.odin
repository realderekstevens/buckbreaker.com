package generator

// Home page ("/"): the featured month (site.feature in newsarchive.toml) with its calendar and
// a card per transcribed front page, then the whole archive (years, publications).

import "core:fmt"
import "core:strconv"
import "core:strings"

import "../archive"

write_home :: proc(s: ^Site) -> bool {
	b := strings.builder_make()
	total_pages := 0
	for d in s.days do for iss in d.issues do total_pages += len(iss.pages)
	open_page(s, &b, {title = s.cfg.site_title, url = "/", description = "Old newspapers and magazines, page by page: scans, transcriptions and machine text."})
	// With a featured month only: the plain home page is a snapshot test, and these lists change with time.
	if _, _, ok := parse_feature(s.cfg.feature); ok do write_recent(s, &b)
	featured := write_feature(s, &b)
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
