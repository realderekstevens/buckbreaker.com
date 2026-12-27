package generator

// A page for one day of an event, /events/<event>/<tag>/, for a tag with page_day in events.toml:
// what happened, the day's figures, the front pages, stories to read, the biggest moves in the
// daily stock table, and every article carrying the tag.

import "core:fmt"
import "core:strings"

import "../archive"

Event_Page :: struct {
	day:                    archive.Date,
	title, shares:          string,
	text, fronts, stories:  []string,
}

load_event_page :: proc(tt: ^archive.Table) -> (p: Event_Page, has: bool) {
	v, found := archive.toml_get(tt, "page_day")
	if !found do return
	day, ok := v.(archive.Date)
	if !ok do return
	p.day = day
	p.title = archive.toml_string(tt, "page_title")
	p.shares = archive.toml_string(tt, "page_shares")
	p.text = toml_strings(tt, "page_text")
	p.fronts = toml_strings(tt, "page_fronts")
	p.stories = toml_strings(tt, "page_stories")
	return p, p.title != ""
}

write_event_day :: proc(s: ^Site, tag: ^Event_Tag, days: []Price_Day_List) -> bool {
	p := tag.page
	url := event_tag_url(tag)
	date := long_date(p.day)

	fronts := make([dynamic]^Issue)
	labels := make([dynamic]string)
	for line in p.fronts {
		parts := strings.split_n(line, " ", 3)
		iss := issue_on(s, parts[0], parts[1]) if len(parts) == 3 else nil
		if iss == nil || front_stem(iss) == "" {
			fmt.eprintfln("events.toml: %s: page_fronts: no front page %q", tag.id, line)
			continue
		}
		append(&fronts, iss)
		append(&labels, parts[2])
	}
	image := ""
	for iss in fronts do if image == "" || iss.code == "nyt" do image = share_image(s, front_stem(iss))

	desc := fmt.aprintf("%s, %s, as the newspapers printed it: original front pages, the stories typed out in full, and what every stock on the New York Stock Exchange closed at.", tag.label, date)
	b := strings.builder_make()
	open_page(s, &b, {title = p.title, full_title = p.title, url = url, description = desc, image = image, crumbs = {{"Home", "/"}, {"Events", "/events/"}, {tag.event.title, event_url(tag.event)}, {tag.label, ""}}})
	fmt.sbprintfln(&b, `<p class="kicker">%s</p>`, esc(date))
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(p.title))
	for text, i in p.text do fmt.sbprintfln(&b, `<p%s>%s</p>`, ` class="lede"` if i == 0 else "", esc(text))

	// The day's figures, from its stock table.
	ex: Exchange_Day
	for d in days do if d.date == iso_date(p.day) {
		ex.rows = d.rows
		ex.printed = p.shares
		for q in d.rows {
			if q.cells[.Sales].has do ex.shares += q.cells[.Sales].value
			net := q.cells[.Net].text
			switch {
			case strings.has_prefix(net, "-") || strings.has_prefix(net, "−"):
				ex.down += 1
			case strings.has_prefix(net, "+"):
				ex.up += 1
			case:
				ex.flat += 1
			}
		}
	}
	market_tiles(&b, &ex)

	if len(fronts) > 0 {
		fmt.sbprintln(&b, `<section class="shelf"><h2>The front pages <span>Open one to read the whole paper</span></h2><div class="shelf-row">`)
		for iss, i in fronts {
			name := paper_name(s, iss.code)
			img := publish_image(s, front_stem(iss), "t300.webp")
			if img == "" do continue
			fmt.sbprintfln(&b, `<a class="shelved" href="%s"><img src="%s" alt="%s, %s, front page" width="300" height="400" loading="lazy"><b>%s</b><span class="meta">%s<br>%s</span></a>`, issue_url(iss), img, esc(name), short_date(iss.date), esc(labels[i]), esc(name), short_date(iss.date))
		}
		fmt.sbprintln(&b, `</div></section>`)
	}

	open := false
	for want in p.stories {
		iss, a := find_article(s, want)
		if a == nil {
			fmt.eprintfln("events.toml: %s: page_stories: no article %q", tag.id, want)
			continue
		}
		if !open {
			fmt.sbprintln(&b, `<section class="shelf"><h2>Stories to read <span>Typed out in full beside the scan</span></h2><div class="read-cards">`)
			open = true
		}
		fmt.sbprintfln(&b, `<a class="tile read-card" href="%s"><b>%s</b><span class="snip">%s</span><span class="meta">%s, %s</span></a>`, article_url(iss, a), esc(a.title), esc(a.summary), esc(paper_name(s, iss.code)), short_date(iss.date))
	}
	if open do fmt.sbprintln(&b, `</div></section>`)

	if len(ex.rows) > 0 {
		fmt.sbprintln(&b, `<section class="market-section" id="prices"><h2>Stock prices that day</h2>`)
		fmt.sbprintln(&b, `<div class="movers-grid">`)
		mover_table(s, &b, "Biggest losers", top_rows(ex.rows[:], 15, by_loss))
		mover_table(s, &b, "Most active", top_rows(ex.rows[:], 15, by_sales))
		fmt.sbprintln(&b, `</div>`)
		fmt.sbprintfln(&b, `<p><a href="%s">Every stock's price on %s</a> · <a href="%s">All of %d, day by day</a></p>`, quote_article_url(ex.rows[0]), esc(date), PRICE_YEAR_URL, PRICE_YEAR)
		fmt.sbprintln(&b, `<p class="note">Losers are ranked by percent of the previous close, among stocks that traded 1,000 shares or more. Figures as transcribed, not yet proofread.</p>`)
		fmt.sbprintln(&b, `</section>`)
	}

	fmt.sbprintfln(&b, `<h2>Every article about %s</h2>`, esc(tag.label))
	write_hits(s, &b, tag.hits[:])

	fmt.sbprint(&b, `<p class="tags">`)
	for t in tag.event.tags do if t.has_page && t != tag do fmt.sbprintf(&b, `<a class="tag" href="%s">%s</a>`, event_tag_url(t), esc(t.label))
	fmt.sbprintfln(&b, `<a class="tag" href="%s">%s</a></p>`, event_url(tag.event), esc(tag.event.title))
	close_page(s, &b)
	return emit(s, url, &b)
}
