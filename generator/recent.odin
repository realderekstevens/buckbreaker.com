package generator

// Home page, above the featured month: the issues whose scans arrived most recently, and the
// articles transcribed most recently. An issue's arrival is the birth time of its page files in
// scans/; an article's is the commit that first added its file (git log), or the file's
// modification time while it is not committed yet.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import "core:time/datetime"
import "core:time/timezone"

import "../archive"

RECENT_ISSUES :: 6
RECENT_GROUPS :: 15 // cards of recent transcriptions: pages and tables
GROUP_HEADLINES :: 6 // headlines on a page's card

// Article path (relative to articles/) -> unix seconds of the commit that first added it.
article_add_times :: proc(root: string) -> map[string]i64 {
	added := make(map[string]i64)
	out, ok := run_capture({"git", "-C", root, "log", "--diff-filter=A", "--format=@%ct", "--name-only", "--relative", "--", "articles"})
	if !ok do return added
	when_ := i64(0)
	for line in strings.split_lines_iterator(&out) {
		if strings.has_prefix(line, "@") {
			when_ = i64(strconv.parse_i64(line[1:]) or_else 0)
			continue
		}
		rel := strings.trim_prefix(strings.trim_space(line), "articles/")
		if rel == "" || rel in added do continue // newest first; a path added again after a delete keeps its latest add
		added[strings.clone(rel)] = when_
	}
	return added
}

// The day in the build machine's time zone (UTC when it cannot be read).
added_date :: proc(unix: i64) -> string {
	@(static) local: ^datetime.TZ_Region
	@(static) tried: bool
	if !tried {
		tried = true
		local, _ = timezone.region_load("local")
	}
	dt, _ := time.time_to_datetime(time.unix(unix, 0))
	if local != nil do dt = timezone.datetime_to_tz(dt, local)
	return fmt.aprintf("%s %d, %d", MONTHS[int(dt.month) - 1][:3], dt.day, dt.year)
}

// The featured security (site.featured_security) goes between uploads and transcriptions.
write_recent :: proc(s: ^Site, b: ^strings.Builder, quotes: []Quote = nil) {
	// Uploads: newest issues first.
	issues := make([dynamic]^Issue)
	for d in s.days do for iss in d.issues do if iss.added > 0 do append(&issues, iss)
	slice.sort_by(issues[:], proc(a, b: ^Issue) -> bool {
		if a.added != b.added do return a.added > b.added
		return a.date.raw > b.date.raw
	})
	if len(issues) > 0 {
		fmt.sbprintln(b, `<section class="recent">`)
		fmt.sbprintln(b, `<p class="kicker">Recent uploads</p>`)
		fmt.sbprintln(b, `<div class="fronts uploads">`)
		for iss in issues[:min(len(issues), RECENT_ISSUES)] {
			first := iss.pages[0]
			name := paper_name(s, iss.code)
			fmt.sbprintln(b, `<article class="front upload">`)
			thumb(s, b, page_url(iss, first.page), first.stem, short_date(iss.date), fmt.aprintf("%s, %s, page %d", name, short_date(iss.date), first.page))
			fmt.sbprintfln(b, `<p class="meta">%s<br>added %s</p>`, plural(len(iss.pages), "page", "pages"), added_date(iss.added))
			fmt.sbprintfln(b, `<h3><a href="%s">%s</a></h3>`, issue_url(iss), esc(name))
			fmt.sbprintln(b, `</article>`)
		}
		fmt.sbprintln(b, `</div></section>`)
	}
	if quotes != nil do write_featured_security(s, b, quotes)

	// Transcriptions: newest first.
	Recent :: struct {
		iss:   ^Issue,
		a:     ^archive.Article,
		added: i64,
	}
	committed := article_add_times(s.cfg.root)
	recent := make([dynamic]Recent)
	for d in s.days do for iss in d.issues do for a in iss.articles {
		t, has := committed[a.path]
		if !has {
			fi, err := os.stat(join_path(s.cfg.root, "articles", a.path), context.temp_allocator)
			if err != nil do continue
			t = time.to_unix_seconds(fi.modification_time)
		}
		append(&recent, Recent{iss, a, t})
	}
	if len(recent) == 0 do return
	slice.sort_by(recent[:], proc(x, y: Recent) -> bool {
		if x.added != y.added do return x.added > y.added
		if x.iss.date.raw != y.iss.date.raw do return x.iss.date.raw > y.iss.date.raw
		return x.a.page < y.a.page
	})
	// Grouped: one card per page of an issue (its stories, newest page first), and one per table.
	Group :: struct {
		iss:   ^Issue,
		page:  int,
		table: ^archive.Article, // a table gets a card of its own
	}
	groups := make([dynamic]Group)
	for r in recent {
		if len(groups) >= RECENT_GROUPS do break
		g := Group{r.iss, r.a.page, r.a if r.a.kind == "table" else nil}
		dup := false
		for o in groups do if o.iss == g.iss && o.page == g.page && o.table == g.table do dup = true
		if !dup do append(&groups, g)
	}
	fmt.sbprintln(b, `<section class="recent">`)
	fmt.sbprintln(b, `<p class="kicker">Recent transcriptions</p>`)
	fmt.sbprintln(b, `<div class="transcribed">`)
	for g in groups {
		name := paper_name(s, g.iss.code)
		if g.table != nil {
			pages := make([dynamic]string, context.temp_allocator)
			for bx in g.table.boxes {
				p := fmt.aprintf("%d", bx.page)
				dup := false
				for o in pages do if o == p do dup = true
				if !dup do append(&pages, p)
			}
			fmt.sbprintfln(b, `<a class="card table-card" href="%s">`, article_url(g.iss, g.table))
			fmt.sbprintfln(b, `<span class="kicker">Stock table · %s %s</span>`, "Pages" if len(pages) > 1 else "Page", strings.join(pages[:], ", "))
			fmt.sbprintfln(b, `<span class="title">%s</span>`, esc(g.table.title))
			fmt.sbprintfln(b, `<span class="meta">%s, %s</span>`, esc(name), short_date(g.iss.date))
			fmt.sbprintln(b, `</a>`)
			continue
		}
		// The front page's lead story first, then stories in reading order (column, then height on
		// the page), then weather and ads.
		lead := lead_story(g.iss) if g.page == 1 else nil
		Placed :: struct {
			a:       ^archive.Article,
			rank:    int,
			col, y:  f64,
		}
		placed := make([dynamic]Placed, context.temp_allocator)
		for a in g.iss.articles {
			if a.page != g.page || a.kind == "table" do continue
			p := Placed{a, -1 if a == lead else (0 if a.kind == "story" else 1), 9, 9}
			for bx in a.boxes do if bx.page == g.page && (bx.x < p.col - 0.05 || (bx.x < p.col + 0.05 && bx.y < p.y)) do p.col, p.y = bx.x, bx.y
			append(&placed, p)
		}
		slice.sort_by(placed[:], proc(x, y: Placed) -> bool {
			if x.rank != y.rank do return x.rank < y.rank
			if abs(x.col - y.col) > 0.05 do return x.col < y.col
			return x.y < y.y
		})
		on_page := make([dynamic]^archive.Article, context.temp_allocator)
		for p in placed do append(&on_page, p.a)
		fmt.sbprintln(b, `<div class="card page-card">`)
		fmt.sbprintfln(b, `<p class="meta">%s · %s · <a href="%s">page %d</a></p>`, esc(name), esc(long_date(g.iss.date)), page_url(g.iss, g.page), g.page)
		fmt.sbprintln(b, `<ul>`)
		for a in on_page[:min(len(on_page), GROUP_HEADLINES)] do fmt.sbprintfln(b, `<li><a href="%s">%s</a></li>`, article_url(g.iss, a), esc(a.title))
		fmt.sbprintln(b, `</ul>`)
		if more := len(on_page) - GROUP_HEADLINES; more > 0 {
			fmt.sbprintfln(b, `<a class="more" href="%s">+ %d more from this page</a>`, page_url(g.iss, g.page), more)
		}
		fmt.sbprintln(b, `</div>`)
	}
	fmt.sbprintln(b, `</div></section>`)
}
