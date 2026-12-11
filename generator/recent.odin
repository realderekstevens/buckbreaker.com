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
RECENT_ARTICLES :: 12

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

write_recent :: proc(s: ^Site, b: ^strings.Builder) {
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
	fmt.sbprintln(b, `<section class="recent">`)
	fmt.sbprintln(b, `<p class="kicker">Recent transcriptions</p>`)
	fmt.sbprintln(b, `<ul class="recent-list">`)
	for r in recent[:min(len(recent), RECENT_ARTICLES)] {
		fmt.sbprintfln(b, `<li><a href="%s">%s</a> <span class="meta">%s, %s, page %d · added %s</span></li>`,
			article_url(r.iss, r.a), esc(r.a.title), esc(paper_name(s, r.iss.code)), short_date(r.iss.date), r.a.page, added_date(r.added))
	}
	fmt.sbprintln(b, `</ul></section>`)
}
