package generator

// Events (events.toml): themed collections of articles, on /events/ and /events/<id>/.
//
// An article belongs to an event when one of its tags (case ignored) is the event's id, one of
// its tag ids, or a spelling in an `also` list. Each event tag gets a section on the event page,
// with its key dates linked to the day pages that have scans. Format: the comment in events.toml.

import "core:fmt"
import "core:os"
import "core:strings"

import "../archive"

Event :: struct {
	id, title, span, intro: string,
	also:                   []string,
	tags:                   [dynamic]^Event_Tag,
	hits:                   [dynamic]Event_Hit, // every article in the event, by date
}

Event_Tag :: struct {
	id, label, about: string,
	event:            ^Event,
	dates:            []archive.Date,
	also:             []string,
	hits:             [dynamic]Event_Hit,
	page:             Event_Page, // the tag's own page (event_day.odin)
	has_page:         bool,
}

Event_Hit :: struct {
	iss:     ^Issue,
	article: ^archive.Article,
}

Event_Link :: struct {
	label, url: string,
}

event_url :: proc(e: ^Event) -> string {return fmt.aprintf("/events/%s/", e.id)}
// The tag's own page, or its section of the event page.
event_tag_url :: proc(t: ^Event_Tag) -> string {
	return fmt.aprintf("/events/%s/%s/" if t.has_page else "/events/%s/#%s", t.event.id, t.id)
}

load_events :: proc(s: ^Site) -> bool {
	path := join_path(s.cfg.root, "events.toml")
	if !os.exists(path) do return true
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", path, err)
		return false
	}
	t, perr := archive.toml_parse(string(data))
	if e, has := perr.?; has {
		fmt.eprintfln("%s:%d: %s", path, e.line, e.message)
		return false
	}
	ev, _ := archive.toml_get(t, "event")
	list, _ := ev.([]archive.Value)
	seen := make(map[string]string) // lower-case tag -> where it is defined
	claim :: proc(seen: ^map[string]string, tag, where_: string) -> bool {
		key := strings.to_lower(tag)
		if other, dup := seen[key]; dup {
			fmt.eprintfln("events.toml: tag %q is used by both %s and %s", tag, other, where_)
			return false
		}
		seen[key] = where_
		return true
	}
	for v in list {
		et, ok := v.(^archive.Table)
		if !ok do continue
		e := new(Event)
		e.id = archive.toml_string(et, "id")
		e.title = archive.toml_string(et, "title")
		e.span = archive.toml_string(et, "span")
		e.intro = archive.toml_string(et, "intro")
		e.also = toml_strings(et, "also")
		if !archive.slug_valid(e.id) || e.title == "" {
			fmt.eprintfln("events.toml: each [[event]] needs an id (lower-case letters, digits, '-') and a title (got %q)", e.id)
			return false
		}
		claim(&seen, e.id, e.id) or_return
		for a in e.also do claim(&seen, a, e.id) or_return
		tv, _ := archive.toml_get(et, "tag")
		tags, _ := tv.([]archive.Value)
		for x in tags {
			tt, tok := x.(^archive.Table)
			if !tok do continue
			tag := new(Event_Tag)
			tag.event = e
			tag.id = archive.toml_string(tt, "id")
			tag.label = archive.toml_string(tt, "label", tag.id)
			tag.about = archive.toml_string(tt, "about")
			tag.also = toml_strings(tt, "also")
			if !archive.slug_valid(tag.id) {
				fmt.eprintfln("events.toml: [%s]: tag id %q: use lower-case letters, digits and '-'", e.id, tag.id)
				return false
			}
			where_ := fmt.aprintf("%s/%s", e.id, tag.id)
			claim(&seen, tag.id, where_) or_return
			for a in tag.also do claim(&seen, a, where_) or_return
			dates := make([dynamic]archive.Date)
			if dv, has := archive.toml_get(tt, "dates"); has {
				if arr, is := dv.([]archive.Value); is {
					for d in arr do if date, dok := d.(archive.Date); dok do append(&dates, date)
				}
			}
			tag.dates = dates[:]
			tag.page, tag.has_page = load_event_page(tt)
			append(&e.tags, tag)
		}
		append(&s.events, e)
	}
	return true
}

toml_strings :: proc(t: ^archive.Table, key: string) -> []string {
	out := make([dynamic]string)
	if v, has := archive.toml_get(t, key); has {
		if arr, is := v.([]archive.Value); is {
			for item in arr do if str, ok := item.(string); ok && str != "" do append(&out, str)
		}
	}
	return out[:]
}

// Fills the hit lists from every article's tags (days are already in date order).
find_event_hits :: proc(s: ^Site) {
	if len(s.events) == 0 do return
	is_tag :: proc(a: ^archive.Article, id: string, also: []string) -> bool {
		for t in a.tags {
			if strings.equal_fold(t, id) do return true
			for x in also do if strings.equal_fold(t, x) do return true
		}
		return false
	}
	for d in s.days do for iss in d.issues do for a in iss.articles {
		for e in s.events {
			in_event := is_tag(a, e.id, e.also)
			for tag in e.tags {
				if is_tag(a, tag.id, tag.also) {
					append(&tag.hits, Event_Hit{iss, a})
					in_event = true
				}
			}
			if in_event do append(&e.hits, Event_Hit{iss, a})
		}
	}
}

// The event links for an article's tags (for its page), in the article's tag order.
article_event_links :: proc(s: ^Site, a: ^archive.Article) -> []Event_Link {
	out := make([dynamic]Event_Link)
	for t in a.tags {
		found: Event_Link
		for e in s.events {
			if strings.equal_fold(t, e.id) do found = {e.title, event_url(e)}
			for x in e.also do if strings.equal_fold(t, x) do found = {e.title, event_url(e)}
			for tag in e.tags {
				if strings.equal_fold(t, tag.id) do found = {tag.label, event_tag_url(tag)}
				for x in tag.also do if strings.equal_fold(t, x) do found = {tag.label, event_tag_url(tag)}
			}
		}
		if found.url == "" do continue
		dup := false
		for o in out do if o.url == found.url do dup = true
		if !dup do append(&out, found)
	}
	return out[:]
}

// Events with a key date on this day (for the day page).
day_event_tags :: proc(s: ^Site, d: archive.Date) -> []^Event_Tag {
	out := make([dynamic]^Event_Tag)
	for e in s.events do for tag in e.tags do for k in tag.dates {
		if same_day(k, d) do append(&out, tag)
	}
	return out[:]
}

same_day :: proc(a, b: archive.Date) -> bool {return a.year == b.year && a.month == b.month && a.day == b.day}

find_day :: proc(s: ^Site, d: archive.Date) -> ^Day {
	for day in s.days do if same_day(day.date, d) do return day
	return nil
}

write_events :: proc(s: ^Site, quotes: []Quote = nil) -> bool {
	b := strings.builder_make()
	open_page(s, &b, {title = "Events", url = "/events/", description = "Events in the archive: the newspapers' reports, gathered by short tags.", crumbs = {{"Home", "/"}, {"Events", ""}}})
	fmt.sbprintln(&b, `<h1>Events</h1>`)
	fmt.sbprintln(&b, `<p class="lede">Big stories followed through the papers, day by day. Each event is split into short tags; every article carrying one is listed under it.</p>`)
	if len(s.events) == 0 do fmt.sbprintln(&b, `<p class="note">None yet.</p>`)
	fmt.sbprintln(&b, `<div class="events">`)
	for e in s.events {
		fmt.sbprintln(&b, `<article class="event-card">`)
		if e.span != "" do fmt.sbprintfln(&b, `<p class="kicker">%s</p>`, esc(e.span))
		fmt.sbprintfln(&b, `<h2><a href="%s">%s</a></h2>`, event_url(e), esc(e.title))
		if e.intro != "" do fmt.sbprintfln(&b, `<p>%s</p>`, esc(e.intro))
		fmt.sbprintfln(&b, `<p class="meta">%s · %s</p>`, plural(len(e.hits), "article", "articles"), plural(len(e.tags), "tag", "tags"))
		write_tag_chips(&b, e)
		fmt.sbprintln(&b, `</article>`)
	}
	fmt.sbprintln(&b, `</div>`)
	close_page(s, &b)
	emit(s, "/events/", &b) or_return

	days := price_year_days(quotes, PRICE_YEAR)
	for e in s.events {
		write_event(s, e) or_return
		for tag in e.tags do if tag.has_page do write_event_day(s, tag, days) or_return
	}
	return true
}

write_tag_chips :: proc(b: ^strings.Builder, e: ^Event) {
	fmt.sbprintln(b, `<p class="tags">`)
	for tag in e.tags {
		fmt.sbprintf(b, `<a class="tag" href="%s">#%s`, event_tag_url(tag), tag.id)
		if len(tag.hits) > 0 do fmt.sbprintf(b, ` <span>%d</span>`, len(tag.hits))
		fmt.sbprintln(b, `</a>`)
	}
	fmt.sbprintln(b, `</p>`)
}

write_event :: proc(s: ^Site, e: ^Event) -> bool {
	b := strings.builder_make()
	url := event_url(e)
	desc := e.intro if e.intro != "" else e.title
	open_page(s, &b, {title = e.title, url = url, description = desc, crumbs = {{"Home", "/"}, {"Events", "/events/"}, {e.title, ""}}})
	fmt.sbprintln(&b, `<section class="event-head">`)
	if e.span != "" do fmt.sbprintfln(&b, `<p class="kicker">%s</p>`, esc(e.span))
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(e.title))
	if e.intro != "" do fmt.sbprintfln(&b, `<p class="lede">%s</p>`, esc(e.intro))
	fmt.sbprintfln(&b, `<p class="meta">%s transcribed · tag an article <code>%s</code> or one of the tags below to add it here</p>`, plural(len(e.hits), "article", "articles"), e.id)
	write_tag_chips(&b, e)
	fmt.sbprintln(&b, `</section>`)

	for tag in e.tags {
		fmt.sbprintfln(&b, `<section class="event-tag" id="%s">`, tag.id)
		fmt.sbprintfln(&b, `<h2>%s <span class="tag-id">#%s</span></h2>`, esc(tag.label), tag.id)
		if tag.about != "" do fmt.sbprintfln(&b, `<p>%s</p>`, esc(tag.about))
		if tag.has_page do fmt.sbprintfln(&b, `<p><a href="%s">%s: the front pages, the stories and the prices →</a></p>`, event_tag_url(tag), esc(tag.label))
		if len(tag.dates) > 0 {
			fmt.sbprint(&b, `<p class="meta">Key dates: `)
			for k, i in tag.dates {
				if i > 0 do fmt.sbprint(&b, ` · `)
				if day := find_day(s, k); day != nil {
					papers := make([dynamic]string)
					for iss in day.issues do append(&papers, paper_name(s, iss.code))
					fmt.sbprintf(&b, `<a href="%s" title="%s">%s</a>`, day_url(k), esc(strings.join(papers[:], ", ")), esc(short_date(k)))
				} else {
					fmt.sbprintf(&b, `%s (no scans yet)`, esc(short_date(k)))
				}
			}
			fmt.sbprintln(&b, `</p>`)
		}
		write_hits(s, &b, tag.hits[:])
		fmt.sbprintln(&b, `</section>`)
	}

	// Articles tagged with the event only, not with any of its tags.
	rest := make([dynamic]Event_Hit)
	for h in e.hits {
		in_tag := false
		for tag in e.tags do for th in tag.hits do if th.article == h.article do in_tag = true
		if !in_tag do append(&rest, h)
	}
	if len(rest) > 0 {
		fmt.sbprintfln(&b, `<section class="event-tag" id="general">`)
		fmt.sbprintfln(&b, `<h2>General <span class="tag-id">#%s</span></h2>`, e.id)
		fmt.sbprintln(&b, `<p class="note">Tagged with the event but none of its short tags yet.</p>`)
		write_hits(s, &b, rest[:])
		fmt.sbprintln(&b, `</section>`)
	}
	close_page(s, &b)
	return emit(s, url, &b)
}

write_hits :: proc(s: ^Site, b: ^strings.Builder, hits: []Event_Hit) {
	if len(hits) == 0 {
		fmt.sbprintln(b, `<p class="note">No transcribed articles yet.</p>`)
		return
	}
	fmt.sbprintln(b, `<ul class="articles">`)
	for h in hits {
		fmt.sbprintfln(b, `<li><a href="%s">%s</a><span class="meta">%s · %s · page %d · %s</span></li>`, article_url(h.iss, h.article), esc(h.article.title), esc(short_date(h.iss.date)), esc(paper_name(s, h.iss.code)), h.article.page, h.article.kind)
	}
	fmt.sbprintln(b, `</ul>`)
}
