package generator

// The front page ("/") when site.hero_title is set and site.feature is an event, top to bottom:
//   a newspaper nameplate over the menu bar,
//   the lead: the closing price of one stock through the crash (site.crash_chart), every day a link
//     to the paper that printed it, beside the hero issue's front page,
//   tiles: that day's market, the first featured security, the month's calendar, the newest
//     articles and the newest posts,
//   shelves of front pages (site.shelves),
//   the microfilm reader: one large front page and a film strip of days (site.reel); site.js swaps
//     the page in place, and without it each frame is a link,
//   the featured securities in full: figures, chart, daily tables and stories.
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
	if !write_crash_chart(s, b, quotes) && s.cfg.hero_lede != "" do fmt.sbprintfln(b, `<p class="lede">%s</p>`, esc(s.cfg.hero_lede))
	fmt.sbprintln(b, `</div>`)
	if iss != nil do write_lead_paper(s, b, iss)
	fmt.sbprintln(b, `</section>`)

	fmt.sbprintln(b, `<section class="tiles">`)
	if iss != nil do write_market_tile(s, b, iss, quotes)
	write_security_tile(s, b, quotes)
	if iss != nil do write_calendar_tile(s, b, e, iss.date)
	write_latest_tiles(s, b, posts)
	fmt.sbprintln(b, `</section>`)

	write_shelves(s, b)
	write_reel(s, b)
	write_featured_securities(s, b, quotes)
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

// The lead's front page, at a readable size, with its date and lead story.
write_lead_paper :: proc(s: ^Site, b: ^strings.Builder, iss: ^Issue) {
	stem := front_stem(iss)
	if stem == "" do return
	small, big := publish_image(s, stem, "t300.webp"), publish_image(s, stem, "r1600.webp")
	if small == "" do return
	srcset := fmt.aprintf(` srcset="%s 300w, %s 1600w" sizes="(max-width: 900px) 92vw, 400px"`, small, big) if big != "" else ""
	fmt.sbprintln(b, `<figure class="lead-paper">`)
	fmt.sbprintfln(b, `<a class="paper-scan" href="%s"><img src="%s"%s alt="%s, %s, front page" width="300" height="400" fetchpriority="high"></a>`, issue_url(iss), small, srcset, esc(paper_name(s, iss.code)), short_date(iss.date))
	fmt.sbprintfln(b, `<figcaption><p class="kicker"><a href="%s">%s</a></p>`, issue_url(iss), esc(long_date(iss.date)))
	if lead := lead_story(iss); lead != nil do fmt.sbprintfln(b, `<h2><a href="%s">%s</a></h2>`, article_url(iss, lead), esc(lead.title))
	fmt.sbprintln(b, `</figcaption></figure>`)
}

Close :: struct {
	q:   Quote,
	day: int, // day_number, for the x axis
}

// One security's daily closes, oldest first, one per day.
daily_closes :: proc(quotes: []Quote, security: string) -> []Close {
	out := make([dynamic]Close)
	for q in quotes {
		if q.security != security || q.period != "day" || !q.cells[.Last].has do continue
		dup := false
		for c in out do if same_day(c.q.trade_date, q.trade_date) do dup = true
		if !dup do append(&out, Close{q, day_number(q.trade_date)})
	}
	slice.sort_by(out[:], proc(a, b: Close) -> bool {return a.day < b.day})
	return out[:]
}

CHART_GAP :: 6 // a longer run of days without a price is drawn dotted

// The line of `closes` in a w×h box: solid through days with prices, dotted over gaps.
write_close_line :: proc(b: ^strings.Builder, closes: []Close, x, y: proc(c: Close, f: Chart_Frame) -> f64, f: Chart_Frame) {
	open := false
	for c, i in closes {
		gap := i > 0 && c.day - closes[i - 1].day > CHART_GAP
		if gap {
			p := closes[i - 1]
			if open do fmt.sbprint(b, `"/>`)
			open = false
			fmt.sbprintf(b, `<line class="gap" x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f"/>`, x(p, f), y(p, f), x(c, f), y(c, f))
		}
		if !open do fmt.sbprint(b, `<polyline class="close" points="`)
		fmt.sbprintf(b, "%s%.1f,%.1f", " " if open else "", x(c, f), y(c, f))
		open = true
	}
	if open do fmt.sbprintln(b, `"/>`)
}

Chart_Frame :: struct {
	w, h, top, bottom: f64,
	first, last:       int, // days
	lo, hi:            f64, // prices
}

chart_frame :: proc(closes: []Close, w, h, top, bottom: f64) -> Chart_Frame {
	f := Chart_Frame{w = w, h = h, top = top, bottom = bottom, first = closes[0].day, last = closes[len(closes) - 1].day, lo = max(f64), hi = 0}
	for c in closes {
		v := c.q.cells[.Last].value
		f.lo, f.hi = min(f.lo, v), max(f.hi, v)
	}
	span := max(f.hi - f.lo, 1)
	f.lo -= span * 0.12
	f.hi += span * 0.08
	return f
}

chart_x :: proc(c: Close, f: Chart_Frame) -> f64 {return day_x(c.day, f)}
day_x :: proc(day: int, f: Chart_Frame) -> f64 {return 8 + f64(day - f.first) / f64(max(f.last - f.first, 1)) * (f.w - 16)}
chart_y :: proc(c: Close, f: Chart_Frame) -> f64 {return price_y(c.q.cells[.Last].value, f)}
price_y :: proc(v: f64, f: Chart_Frame) -> f64 {return f.top + (f.hi - v) / (f.hi - f.lo) * (f.h - f.top - f.bottom)}

// The lead chart. Returns false (and writes nothing) without a security or with too few prices.
write_crash_chart :: proc(s: ^Site, b: ^strings.Builder, quotes: []Quote) -> bool {
	sec, has := s.securities.by_id[s.cfg.crash_chart]
	if !has do return false
	closes := daily_closes(quotes, sec.id)
	if len(closes) < 5 do return false
	f := chart_frame(closes, 860, 420, 16, 44)
	low := 0
	for c, i in closes do if c.q.cells[.Last].value < closes[low].q.cells[.Last].value do low = i

	fmt.sbprintfln(b, `<p class="chart-note"><a href="%s">%s</a>, closing price. Pick a day to open the paper that printed it.</p>`, security_url(sec.id), esc(sec.name))
	fmt.sbprintfln(b, `<svg class="crash" viewBox="0 0 %.0f %.0f" role="img" aria-label="%s closing prices, %s to %s">`, f.w, f.h, esc(sec.name), short_date(closes[0].q.trade_date), short_date(closes[len(closes) - 1].q.trade_date))
	step := 100.0 if f.hi - f.lo > 200 else 50.0 if f.hi - f.lo > 90 else 25.0
	for v := f64(int(f.lo / step) + 1) * step; v < f.hi; v += step {
		fmt.sbprintf(b, `<line class="grid" x1="0" x2="%.0f" y1="%.1f" y2="%.1f"/><text class="tick" x="%.0f" y="%.1f" text-anchor="end" dominant-baseline="hanging">$%.0f</text>`, f.w, price_y(v, f), price_y(v, f), f.w - 4, price_y(v, f) + 6, v)
	}
	// A label at each first of the month, and at both ends.
	first, last := closes[0].q.trade_date, closes[len(closes) - 1].q.trade_date
	fmt.sbprintf(b, `<text class="tick" x="0" y="%.0f">%s %d</text>`, f.h - 10, MONTHS[first.month - 1][:3], first.day)
	fmt.sbprintf(b, `<text class="tick" x="%.0f" y="%.0f" text-anchor="end">%s %d</text>`, f.w, f.h - 10, MONTHS[last.month - 1][:3], last.day)
	for c, i in closes {
		if i == 0 || c.q.trade_date.month == closes[i - 1].q.trade_date.month do continue
		x := chart_x(c, f)
		if x < 120 || x > f.w - 120 do continue
		fmt.sbprintf(b, `<text class="tick" x="%.1f" y="%.0f" text-anchor="middle">%s %d</text>`, x, f.h - 10, MONTHS[c.q.trade_date.month - 1][:3], c.q.trade_date.day)
	}
	fmt.sbprintln(b)
	write_close_line(b, closes, chart_x, chart_y, f)

	mark :: proc(b: ^strings.Builder, c: Close, f: Chart_Frame, label: string, left: bool) {
		x, y := chart_x(c, f), chart_y(c, f)
		fmt.sbprintfln(b, `<circle class="mark" cx="%.1f" cy="%.1f" r="6"/><text class="event" x="%.1f" y="%.1f" text-anchor="%s">%s</text>`, x, y, x - 14 if left else x + 14, y + 6, "end" if left else "start", label)
	}
	for c, i in closes {
		d := c.q.trade_date
		switch {
		case d.year == 1929 && d.month == 10 && d.day == 24:
			mark(b, c, f, "Black Thursday", false)
		case d.year == 1929 && d.month == 10 && d.day == 29:
			mark(b, c, f, "Black Tuesday", true)
		case i == low:
			mark(b, c, f, "The bottom", false)
		}
	}
	// Over the line, one tall strip per day: hover shows the day, a click opens its paper.
	for c, i in closes {
		iss := issue_on(s, iso_date(c.q.pub_date), c.q.paper)
		if iss == nil do continue
		x := chart_x(c, f)
		x0 := (x + chart_x(closes[i - 1], f)) / 2 if i > 0 else 0
		x1 := (x + chart_x(closes[i + 1], f)) / 2 if i + 1 < len(closes) else f.w
		x0, x1 = max(x0, x - 14), min(x1, x + 14)
		fmt.sbprintf(b, `<a class="day" href="%s"><title>%s: closed at %s. Open the paper of %s.</title><rect x="%.1f" y="0" width="%.1f" height="%.0f"/><circle cx="%.1f" cy="%.1f" r="5"/></a>`, issue_url(iss), long_date(c.q.trade_date), esc(c.q.cells[.Last].text), short_date(iss.date), x0, x1 - x0, f.h - f.bottom, x, chart_y(c, f))
	}
	fmt.sbprintln(b, `</svg>`)
	return true
}

// The New York Stock Exchange on the day the hero issue reported, and its biggest losers.
write_market_tile :: proc(s: ^Site, b: ^strings.Builder, iss: ^Issue, quotes: []Quote) {
	m, ok := issue_markets(iss, quotes)
	if !ok || len(m.days) == 0 || len(m.days[0].rows) == 0 do return
	d := &m.days[0]
	shares := d.printed if d.printed != "" else thousands(int(d.shares))
	fmt.sbprintln(b, `<div class="tile wide split"><div>`)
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

// The first of site.featured_securities: first and last close, the change, and its line.
write_security_tile :: proc(s: ^Site, b: ^strings.Builder, quotes: []Quote) {
	for id in s.cfg.featured_securities {
		sec, has := s.securities.by_id[id]
		if !has do continue
		closes := daily_closes(quotes, id)
		if len(closes) < 5 do continue
		first, last := closes[0].q, closes[len(closes) - 1].q
		a, z := first.cells[.Last].value, last.cells[.Last].value
		fmt.sbprintfln(b, `<a class="tile" href="%s">`, security_url(id))
		fmt.sbprintfln(b, `<p class="kicker">%s</p>`, esc(sec.name))
		fmt.sbprintfln(b, `<p class="mid">%s → %s</p>`, esc(first.cells[.Last].text), esc(last.cells[.Last].text))
		fmt.sbprintfln(b, `<p class="sub %s">%s %.1f%%, %s %d to %s</p>`, "down" if z < a else "up", "down" if z < a else "up", abs(z - a) / a * 100, MONTHS[first.trade_date.month - 1][:3], first.trade_date.day, short_date(last.trade_date))
		f := chart_frame(closes, 300, 90, 4, 4)
		fmt.sbprintf(b, `<svg class="spark" viewBox="0 0 300 90" aria-hidden="true">`)
		write_close_line(b, closes, chart_x, chart_y, f)
		fmt.sbprintln(b, `</svg></a>`)
		return
	}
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

write_latest_tiles :: proc(s: ^Site, b: ^strings.Builder, posts: []Post) {
	recent := recent_articles(s)
	if len(recent) > 0 {
		fmt.sbprintln(b, `<div class="tile wide"><p class="kicker">Just transcribed</p><ul class="latest">`)
		n := 0
		for r in recent {
			if r.a.kind != "story" do continue
			if n >= 3 do break
			n += 1
			fmt.sbprintfln(b, `<li><a href="%s">%s</a><span class="meta">%s, %s</span></li>`, article_url(r.iss, r.a), esc(r.a.title), esc(paper_name(s, r.iss.code)), short_date(r.iss.date))
		}
		fmt.sbprintln(b, `</ul></div>`)
	}
	if len(posts) > 0 {
		fmt.sbprintln(b, `<div class="tile wide"><p class="kicker">Latest updates</p><ul class="latest">`)
		for p in posts[:min(len(posts), 3)] do fmt.sbprintfln(b, `<li><a href="/GitHub/%s/">%s</a><span class="meta">%s</span></li>`, p.slug, esc(p.title), esc(post_when(p)))
		fmt.sbprintln(b, `</ul></div>`)
	}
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
