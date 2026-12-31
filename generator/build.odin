package generator

// build: scans + cache (+ later articles) -> static site in cfg.out.
//
// URLs:
//   /                         home: years, papers
//   /1929/                    year: month calendars
//   /1929/10/29/              day: every paper that day
//   /1929/10/29/nyt/          issue: page thumbnails
//   /1929/10/29/nyt/3/        page: scan, raw OCR, downloads
//   /papers/ and /papers/nyt/ browse by publication
//   /img/<stem>/...           derived images (hard links into the cache)
//
// PDFs are not published: each scan PDF only wraps the JPEG that full.jpg already is, byte for byte.
// They stay on the local disk (originals/, scans/).

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

import "../archive"

Paper :: struct {
	code, name, kind, place: string,
	issues:                  [dynamic]^Issue,
}

Issue :: struct {
	date:      archive.Date,
	code:      string,
	pages:     [dynamic]archive.Scan_Page,
	articles:  [dynamic]^archive.Article,
	added:     i64, // unix seconds: when the newest of its page scans entered the archive (file birth time)
}

Day :: struct {
	date:   archive.Date,
	issues: [dynamic]^Issue,
}

Site :: struct {
	cfg:       archive.Config,
	papers:    map[string]^Paper,
	days:      [dynamic]^Day, // sorted
	years:     [dynamic]int,
	names:     map[string]^Name, // names.toml
	securities: Securities, // securities.toml
	events:    [dynamic]^Event, // events.toml
	urls:      [dynamic]string, // for the sitemap
	unlisted:  map[string]bool, // urls kept out of search engines and the sitemap (Page_Head.noindex)
	written:   int,
	no_images: int,
	cpi:       Cpi, // market-data/cpi-u.csv, for prices in today's dollars
	has_cpi:   bool,
}

MONTHS := [12]string{"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"}
WEEKDAYS := [7]string{"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"}

build_site :: proc(cfg: archive.Config) -> bool {
	s := Site {
		cfg = cfg,
	}
	load_papers(&s) or_return
	load_scans(&s) or_return
	load_articles(&s) or_return
	load_names(&s) or_return
	load_events(&s) or_return
	s.securities = load_securities(cfg.root, s.names) or_return
	s.cpi, s.has_cpi = load_cpi(cfg.root)
	find_mentions(&s)
	find_event_hits(&s)
	make_clips(&s) or_return

	os.remove_all(cfg.out)
	ensure_dir(cfg.out) or_return
	copy_tree(join_path(cfg.root, "site", "static"), cfg.out) or_return

	quotes := site_quotes(&s)
	by_sec := quotes_by_security(quotes)
	companies := gather_companies(&s, by_sec) or_return
	security_home = make(map[string]string)
	for id, c in companies do for sec in c.securities do security_home[sec.id] = id
	write_home(&s, quotes) or_return
	write_blog(&s) or_return
	write_about(&s) or_return
	for y in s.years do write_year(&s, y) or_return
	for d in s.days {
		write_day(&s, d, quotes) or_return
		for iss in d.issues {
			m, has_markets := issue_markets(iss, quotes)
			write_issue(&s, iss, &m if has_markets else nil) or_return
			if has_markets do write_markets(&s, iss, &m) or_return
			tape := issue_tape(&s, iss, &m) if has_markets else ""
			for p, i in iss.pages do write_page(&s, iss, i, tape) or_return
			for a in iss.articles do write_article(&s, iss, a, tape) or_return
		}
	}
	write_papers(&s) or_return
	write_names(&s) or_return
	write_events(&s, quotes) or_return
	write_not_found(&s) or_return
	write_api(&s) or_return
	write_search(&s) or_return
	write_quotes(&s, quotes) or_return
	write_securities(&s, quotes, by_sec, companies) or_return
	write_price_year(&s, quotes) or_return
	write_sitemap(&s) or_return // last, so it lists every page

	fmt.printfln("wrote %d pages to %s", s.written, cfg.out)
	if s.no_images > 0 do fmt.printfln("%d scan pages have no images yet (run `generator derive`)", s.no_images)
	return true
}

// ---------------------------------------------------------------------------------------------
// Loading

load_papers :: proc(s: ^Site) -> bool {
	path := join_path(s.cfg.root, "papers.toml")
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
	if papers := archive.toml_table(t, "papers"); papers != nil {
		for code, v in papers {
			sub, ok := v.(^archive.Table)
			if !ok do continue
			p := new(Paper)
			p.code = code
			p.name = archive.toml_string(sub, "name")
			if p.name == "" do p.name = code
			p.kind = archive.toml_string(sub, "kind", "newspaper")
			p.place = archive.toml_string(sub, "place")
			s.papers[code] = p
		}
	}
	return true
}

load_scans :: proc(s: ^Site) -> bool {
	names := list_files(s.cfg.scans) or_return

	issues := make(map[string]^Issue) // "date|code"
	days := make(map[string]^Day)
	for name in names {
		pg, ok := archive.parse_page_name(name)
		if !ok || archive.is_offline(s.cfg.offline_years, pg.date.raw) do continue
		key := fmt.aprintf("%s|%s", pg.date.raw, pg.code)
		iss, found := issues[key]
		if !found {
			iss = new(Issue)
			iss.date = pg.date
			iss.code = pg.code
			issues[key] = iss
			day, dfound := days[pg.date.raw]
			if !dfound {
				day = new(Day)
				day.date = pg.date
				days[pg.date.raw] = day
				append(&s.days, day)
			}
			append(&day.issues, iss)
			paper, pfound := s.papers[pg.code]
			if !pfound {
				fmt.eprintfln("warning: paper code %q is not in papers.toml", pg.code)
				paper = new(Paper)
				paper.code = pg.code
				paper.name = pg.code
				s.papers[pg.code] = paper
			}
			append(&paper.issues, iss)
		}
		append(&iss.pages, pg)
		if fi, err := os.stat(join_path(s.cfg.scans, name), context.temp_allocator); err == nil {
			born := fi.creation_time if time.to_unix_nanoseconds(fi.creation_time) > 0 else fi.modification_time
			iss.added = max(iss.added, time.to_unix_seconds(born))
		}
	}

	slice.sort_by(s.days[:], proc(a, b: ^Day) -> bool {return a.date.raw < b.date.raw})
	for d in s.days {
		slice.sort_by(d.issues[:], proc(a, b: ^Issue) -> bool {return a.code < b.code})
		for iss in d.issues {
			slice.sort_by(iss.pages[:], proc(a, b: archive.Scan_Page) -> bool {return a.page < b.page})
		}
		if len(s.years) == 0 || s.years[len(s.years) - 1] != d.date.year do append(&s.years, d.date.year)
	}
	for _, p in s.papers {
		slice.sort_by(p.issues[:], proc(a, b: ^Issue) -> bool {return a.date.raw < b.date.raw})
	}
	return true
}

load_articles :: proc(s: ^Site) -> bool {
	root := join_path(s.cfg.root, "articles")
	files := make([dynamic]string)
	walk_md(root, "", &files)
	issues := make(map[string]^Issue)
	for d in s.days do for iss in d.issues do issues[fmt.aprintf("%s|%s", iss.date.raw, iss.code)] = iss
	errors := 0
	for rel in files {
		data, err := os.read_entire_file(join_path(root, rel), context.allocator)
		if err != nil {
			fmt.eprintfln("articles/%s: cannot read: %v", rel, err)
			errors += 1
			continue
		}
		a := new(archive.Article)
		perr: string
		a^, perr = archive.parse_article(rel, string(data))
		if perr != "" {
			fmt.eprintfln("articles/%s: %s", rel, perr)
			errors += 1
			continue
		}
		iss, ok := issues[fmt.aprintf("%s|%s", a.date.raw, a.code)]
		if !ok {
			fmt.eprintfln("articles/%s: there are no scans for %s %s", rel, a.code, a.date.raw)
			errors += 1
			continue
		}
		append(&iss.articles, a)
	}
	for d in s.days do for iss in d.issues {
		slice.sort_by(iss.articles[:], proc(x, y: ^archive.Article) -> bool {
			if x.page != y.page do return x.page < y.page
			return x.slug < y.slug
		})
	}
	if errors > 0 {
		fmt.eprintfln("%d article problem(s); fix them and build again", errors)
		return false
	}
	return true
}

walk_md :: proc(root, rel: string, out: ^[dynamic]string) {
	dir := join_path(root, rel) if rel != "" else root
	infos, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil do return
	for fi in infos {
		r := join_path(rel, fi.name) if rel != "" else fi.name
		if fi.type == .Directory {
			walk_md(root, r, out)
		} else if fi.type == .Regular && strings.has_suffix(fi.name, ".md") {
			append(out, r)
		}
	}
}

article_url :: proc(iss: ^Issue, a: ^archive.Article) -> string {return fmt.aprintf("%s%s/", issue_url(iss), a.slug)}

// edit_url fills site.edit_link for an article, like hugo-book's BookEditLink:
// "https://github.com/<user>/<repo>/edit/main/{path}" -> ".../edit/main/articles/1929/10/28/nyt/slug.md".
edit_url :: proc(s: ^Site, a: ^archive.Article) -> string {
	if s.cfg.edit_link == "" do return ""
	path := strings.concatenate({"articles/", a.path})
	url, _ := strings.replace_all(s.cfg.edit_link, "{path}", path)
	return url
}

article_on_page :: proc(a: ^archive.Article, page: int) -> bool {
	if len(a.boxes) == 0 do return a.page == page
	for bx in a.boxes do if bx.page == page do return true
	return false
}

status_label :: proc(a: ^archive.Article) -> string {
	switch a.status {
	case "proofread":
		return "Proofread by a person"
	case "corrected":
		return "Corrected by a person"
	}
	if strings.has_prefix(a.transcribed_by, "claude") do return "AI transcription, unverified"
	return "Machine transcription, unverified"
}

article_list :: proc(s: ^Site, b: ^strings.Builder, iss: ^Issue, only_page := 0) {
	fmt.sbprintln(b, `<ul class="articles">`)
	for a in iss.articles {
		if only_page > 0 && !article_on_page(a, only_page) do continue
		fmt.sbprintf(b, `<li data-article="%s"><a href="%s">%s</a>`, a.slug, article_url(iss, a), esc(a.title))
		fmt.sbprintf(b, `<span class="meta">%s · Page %d · <span class="status %s">%s</span></span>`, capitalize(a.kind), a.page, a.status, a.status)
		fmt.sbprintln(b, `</li>`)
	}
	fmt.sbprintln(b, `</ul>`)
}

// ---------------------------------------------------------------------------------------------
// URLs and names

day_url :: proc(d: archive.Date) -> string {return fmt.aprintf("/%04d/%02d/%02d/", d.year, d.month, d.day)}
issue_url :: proc(iss: ^Issue) -> string {return fmt.aprintf("%s%s/", day_url(iss.date), iss.code)}
page_url :: proc(iss: ^Issue, n: int) -> string {return fmt.aprintf("%s%d/", issue_url(iss), n)}

long_date :: proc(d: archive.Date) -> string {
	return fmt.aprintf("%s, %s %d, %d", WEEKDAYS[weekday(d.year, d.month, d.day)], MONTHS[d.month - 1], d.day, d.year)
}

short_date :: proc(d: archive.Date) -> string {
	return fmt.aprintf("%s %d, %d", MONTHS[d.month - 1][:3], d.day, d.year)
}

// 0 = Sunday (Sakamoto's method).
weekday :: proc(y, m, d: int) -> int {
	t := [12]int{0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4}
	yy := y - 1 if m < 3 else y
	return (yy + yy / 4 - yy / 100 + yy / 400 + t[m - 1] + d) % 7
}

paper_name :: proc(s: ^Site, code: string) -> string {
	if p, ok := s.papers[code]; ok do return p.name
	return code
}

// ---------------------------------------------------------------------------------------------
// HTML helpers

esc :: proc(text: string) -> string {
	b := strings.builder_make()
	for r in text {
		switch r {
		case '&':
			strings.write_string(&b, "&amp;")
		case '<':
			strings.write_string(&b, "&lt;")
		case '>':
			strings.write_string(&b, "&gt;")
		case '"':
			strings.write_string(&b, "&quot;")
		case:
			strings.write_rune(&b, r)
		}
	}
	return strings.to_string(b)
}

Page_Head :: struct {
	title:       string,
	description: string,
	url:         string, // path, e.g. /1929/10/29/
	image:       string, // path to an Open Graph image, optional
	crumbs:      []Crumb,
	tape:        string, // the day's stock tape under the header (issue_tape), optional
	full_title:  string, // the whole <title>, instead of "<title> — <site title>"; optional
	jsonld:      string, // a schema.org JSON-LD object for the head, optional
	noindex:     bool, // keep the page out of search results and the sitemap
	nameplate:   bool, // the front page: the site's name large over the menu bar
}

Crumb :: struct {
	label, url: string,
}

MICROFILM_FILTER :: `<svg width="0" height="0" style="position:absolute" aria-hidden="true" focusable="false"><filter id="microfilm" color-interpolation-filters="sRGB"><feColorMatrix type="saturate" values="0"/><feComponentTransfer><feFuncR type="table" tableValues="0.706 0.063"/><feFuncG type="table" tableValues="0.894 0.106"/><feFuncB type="table" tableValues="0.965 0.129"/></feComponentTransfer></filter><filter id="microfilm-green" color-interpolation-filters="sRGB"><feColorMatrix type="saturate" values="0"/><feComponentTransfer><feFuncR type="table" tableValues="0.722 0.027"/><feFuncG type="table" tableValues="0.941 0.067"/><feFuncB type="table" tableValues="0.831 0.055"/></feComponentTransfer></filter><filter id="microfilm-black" color-interpolation-filters="sRGB"><feColorMatrix type="saturate" values="0"/><feComponentTransfer><feFuncR type="table" tableValues="0.902 0.020"/><feFuncG type="table" tableValues="0.918 0.027"/><feFuncB type="table" tableValues="0.925 0.031"/></feComponentTransfer></filter></svg>`

open_page :: proc(s: ^Site, b: ^strings.Builder, h: Page_Head) {
	full_title := h.title if h.title == s.cfg.site_title else fmt.aprintf("%s — %s", h.title, s.cfg.site_title)
	if h.full_title != "" do full_title = h.full_title
	fmt.sbprintln(b, `<!DOCTYPE html>`)
	fmt.sbprintln(b, `<html lang="en" class="mf">`)
	fmt.sbprintln(b, `<head>`)
	fmt.sbprintln(b, `<meta charset="utf-8">`)
	fmt.sbprintln(b, `<meta name="viewport" content="width=device-width, initial-scale=1">`)
	fmt.sbprintfln(b, `<title>%s</title>`, esc(full_title))
	if h.description != "" do fmt.sbprintfln(b, `<meta name="description" content="%s">`, esc(h.description))
	if h.noindex {
		fmt.sbprintln(b, `<meta name="robots" content="noindex, follow">`)
		s.unlisted[h.url] = true
	}
	fmt.sbprintfln(b, `<link rel="canonical" href="%s%s">`, s.cfg.base_url, h.url)
	fmt.sbprintfln(b, `<meta property="og:title" content="%s">`, esc(h.title))
	fmt.sbprintfln(b, `<meta property="og:url" content="%s%s">`, s.cfg.base_url, h.url)
	fmt.sbprintfln(b, `<meta property="og:site_name" content="%s">`, esc(s.cfg.site_title))
	if h.description != "" do fmt.sbprintfln(b, `<meta property="og:description" content="%s">`, esc(h.description))
	fmt.sbprintln(b, `<meta property="og:type" content="website">`)
	if h.image != "" do fmt.sbprintfln(b, `<meta property="og:image" content="%s%s">`, s.cfg.base_url, h.image)
	// Link previews on X/Twitter and the apps that read its tags.
	fmt.sbprintfln(b, `<meta name="twitter:card" content="%s">`, "summary_large_image" if h.image != "" else "summary")
	fmt.sbprintfln(b, `<meta name="twitter:title" content="%s">`, esc(h.title))
	if h.description != "" do fmt.sbprintfln(b, `<meta name="twitter:description" content="%s">`, esc(h.description))
	if h.image != "" do fmt.sbprintfln(b, `<meta name="twitter:image" content="%s%s">`, s.cfg.base_url, h.image)
	if h.jsonld != "" {
		strings.write_string(b, `<script type="application/ld+json">`)
		strings.write_string(b, h.jsonld)
		strings.write_string(b, "</script>\n")
	}
	fmt.sbprintln(b, `<meta name="theme-color" content="#16242d">`)
	fmt.sbprintln(b, `<link rel="icon" href="/favicon.svg" type="image/svg+xml">`)
	fmt.sbprintln(b, `<link rel="preload" href="/fonts/IBMPlexSerif-Regular-Latin1.woff2" as="font" type="font/woff2" crossorigin>`)
	fmt.sbprintln(b, `<link rel="stylesheet" href="/css/site.css">`)
	// The colour mode is set before the first paint, so a green or black page never flashes blue.
	strings.write_string(b, `<script>try{var m=localStorage.getItem("mode");if(m)document.documentElement.setAttribute("data-mode",m)}catch(e){}</script>`+"\n")
	fmt.sbprintln(b, `<script src="/js/site.js" defer></script>`)
	if s.cfg.analytics != "" {
		id := esc(s.cfg.analytics)
		fmt.sbprintfln(b, `<script async src="https://www.googletagmanager.com/gtag/js?id=%s"></script>`, id)
		// Written without a format string: fmt reads the JavaScript braces as argument
		// placeholders and garbles the snippet (a syntax error, so nothing is ever sent).
		strings.write_string(b, `<script>window.dataLayer=window.dataLayer||[];function gtag(){dataLayer.push(arguments);}gtag('js',new Date());gtag('config','`)
		strings.write_string(b, id)
		strings.write_string(b, "');</script>\n")
	}
	fmt.sbprintln(b, `</head>`)
	fmt.sbprintln(b, `<body>`)
	fmt.sbprintln(b, MICROFILM_FILTER)
	if h.nameplate {
		issues, pages := 0, 0
		for d in s.days do for iss in d.issues do issues, pages = issues + 1, pages + len(iss.pages)
		fmt.sbprintln(b, `<header class="site-header front"><div class="nameplate">`)
		fmt.sbprintfln(b, `<p>%s issues<br>%s pages</p>`, thousands(issues), thousands(pages))
		fmt.sbprintfln(b, `<a class="brand" href="/">%s</a>`, esc(s.cfg.site_title))
		fmt.sbprintfln(b, `<div><p data-today>Old newspapers,<br>page by page</p></div>`)
		fmt.sbprintln(b, `</div><div class="inner">`)
	} else {
		fmt.sbprintln(b, `<header class="site-header"><div class="inner">`)
		fmt.sbprintfln(b, `<a class="brand" href="/">%s</a>`, esc(s.cfg.site_title))
	}
	fmt.sbprintln(b, `<nav class="nav"><a href="/#dates">Dates</a><a href="/papers/">Papers</a><a href="/events/">Events</a><a href="/names/">Names</a><a href="/GitHub/">GitHub</a><a href="/about/">About</a></nav>`)
	fmt.sbprintln(b, `<div class="modes" role="group" aria-label="Colour"><button type="button" data-mode="blue">Nord</button><button type="button" data-mode="green">Green</button><button type="button" data-mode="black">Black</button></div>`)
	fmt.sbprintln(b, SEARCH_BOX)
	fmt.sbprintln(b, `</div></header>`)
	if h.tape != "" do strings.write_string(b, h.tape)
	fmt.sbprintln(b, `<main>`)
	if len(h.crumbs) > 0 {
		fmt.sbprint(b, `<p class="crumbs">`)
		for c in h.crumbs {
			if c.url != "" {
				fmt.sbprintf(b, `<span><a href="%s">%s</a></span>`, c.url, esc(c.label))
			} else {
				fmt.sbprintf(b, `<span>%s</span>`, esc(c.label))
			}
		}
		fmt.sbprintln(b, `</p>`)
	}
}

close_page :: proc(s: ^Site, b: ^strings.Builder) {
	fmt.sbprintln(b, `</main>`)
	fmt.sbprintln(b, `<footer class="site-footer"><div class="inner">`)
	fmt.sbprintfln(b, `%s — a newspaper archive. No ads, trackers or cookies.<br>`, esc(s.cfg.site_title))
	fmt.sbprintln(b, `Scans are shown in microfilm mode; use “Original paper” on a page to see the scan as printed.`)
	fmt.sbprintln(b, `</div></footer>`)
	fmt.sbprintln(b, `</body>`)
	fmt.sbprintln(b, `</html>`)
}

emit :: proc(s: ^Site, url: string, b: ^strings.Builder) -> bool {
	dir := join_path(s.cfg.out, url)
	ensure_dir(dir) or_return
	write_text(join_path(dir, "index.html"), strings.to_string(b^)) or_return
	append(&s.urls, url)
	s.written += 1
	return true
}

// Links a derived file into the site; returns its URL, or "" if it does not exist yet.
publish_image :: proc(s: ^Site, stem, file: string) -> string {
	src := join_path(s.cfg.cache, "pages", stem, file)
	if !os.exists(src) do return ""
	dst := join_path(s.cfg.out, "img", stem, file)
	ensure_dir(parent_dir(dst))
	if !os.exists(dst) {
		if err := os.link(src, dst); err != nil do os.copy_file(dst, src)
	}
	return fmt.aprintf("/img/%s/%s", stem, file)
}

thumb :: proc(s: ^Site, b: ^strings.Builder, href, stem, label, alt: string) {
	t := publish_image(s, stem, "t300.webp")
	fmt.sbprintf(b, `<a class="thumb" href="%s">`, href)
	if t != "" {
		fmt.sbprintf(b, `<img src="%s" alt="%s" width="300" height="400" loading="lazy">`, t, esc(alt))
	} else {
		fmt.sbprint(b, `<span class="missing">image pending</span>`)
	}
	fmt.sbprintfln(b, `<span class="label">%s</span></a>`, esc(label))
}

// ---------------------------------------------------------------------------------------------
// Pages

// Method-style helper used by write_home.
papers_with_issues :: proc(s: ^Site) -> []^Paper {
	out := make([dynamic]^Paper)
	for _, p in s.papers do if len(p.issues) > 0 do append(&out, p)
	slice.sort_by(out[:], proc(a, b: ^Paper) -> bool {return strings.to_lower(strip_the(a.name)) < strings.to_lower(strip_the(b.name))})
	return out[:]
}

strip_the :: proc(name: string) -> string {
	return name[4:] if strings.has_prefix(name, "The ") else name
}

write_paper_list :: proc(s: ^Site, b: ^strings.Builder) {
	fmt.sbprintln(b, `<ul class="paper-list">`)
	for p in papers_with_issues(s) {
		pages := 0
		for iss in p.issues do pages += len(iss.pages)
		first := p.issues[0].date
		last := p.issues[len(p.issues) - 1].date
		span := fmt.aprintf("%d", first.year) if first.year == last.year else fmt.aprintf("%d–%d", first.year, last.year)
		place := fmt.aprintf(" · %s", p.place) if p.place != "" else ""
		fmt.sbprintfln(b, `<li><a href="/papers/%s/">%s</a><span class="meta">%s%s · %s, %d pages · %s</span></li>`, p.code, esc(p.name), p.kind, esc(place), plural(len(p.issues), "issue", "issues"), pages, span)
	}
	fmt.sbprintln(b, `</ul>`)
}

write_year :: proc(s: ^Site, year: int) -> bool {
	b := strings.builder_make()
	url := fmt.aprintf("/%d/", year)
	open_page(s, &b, {title = fmt.aprintf("%d", year), url = url, description = fmt.aprintf("Newspapers and magazines from %d.", year), crumbs = {{"Home", "/"}, {fmt.aprintf("%d", year), ""}}})
	fmt.sbprintfln(&b, `<h1>%d</h1>`, year)

	has := make(map[int]map[int]bool) // month -> day set
	for d in s.days {
		if d.date.year != year do continue
		if d.date.month not_in has do has[d.date.month] = make(map[int]bool)
		days := has[d.date.month]
		days[d.date.day] = true
		has[d.date.month] = days
	}
	fmt.sbprintln(&b, `<div class="months">`)
	for m in 1 ..= 12 {
		if days, ok := has[m]; ok do write_month_cal(&b, year, m, days)
	}
	fmt.sbprintln(&b, `</div>`)
	close_page(s, &b)
	return emit(s, url, &b)
}

write_day :: proc(s: ^Site, d: ^Day, quotes: []Quote = nil) -> bool {
	b := strings.builder_make()
	url := day_url(d.date)
	title := long_date(d.date)
	names := make([dynamic]string)
	for iss in d.issues do append(&names, paper_name(s, iss.code))
	open_page(s, &b, {title = title, url = url, description = fmt.aprintf("%s: %s.", title, strings.join(names[:], ", ")), crumbs = {{"Home", "/"}, {fmt.aprintf("%d", d.date.year), fmt.aprintf("/%d/", d.date.year)}, {short_date(d.date), ""}}})
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(title))
	if tags := day_event_tags(s, d.date); len(tags) > 0 {
		fmt.sbprint(&b, `<p class="tags">Events: `)
		for t in tags do fmt.sbprintf(&b, `<a class="tag" href="%s">%s · %s</a>`, event_tag_url(t), esc(t.event.title), esc(t.label))
		fmt.sbprintln(&b, `</p>`)
	}
	for iss in d.issues {
		fmt.sbprintln(&b, `<section class="issue-block">`)
		fmt.sbprintfln(&b, `<h2><a href="%s">%s</a></h2>`, issue_url(iss), esc(paper_name(s, iss.code)))
		if _, has := issue_markets(iss, quotes); has do fmt.sbprintfln(&b, `<p><a class="chip" href="%s">Markets: the financial pages →</a></p>`, markets_url(iss))
		fmt.sbprintln(&b, `<div class="thumbs">`)
		for p in iss.pages {
			thumb(s, &b, page_url(iss, p.page), p.stem, fmt.aprintf("Page %d", p.page), fmt.aprintf("%s, %s, page %d", paper_name(s, iss.code), short_date(iss.date), p.page))
		}
		fmt.sbprintln(&b, `</div>`)
		if len(iss.articles) > 0 do article_list(s, &b, iss)
		fmt.sbprintln(&b, `</section>`)
	}
	close_page(s, &b)
	return emit(s, url, &b)
}

page_summary :: proc(iss: ^Issue) -> string {
	if len(iss.pages) == 1 do return fmt.aprintf("page %d", iss.pages[0].page)
	parts := make([dynamic]string)
	i := 0
	for i < len(iss.pages) {
		j := i
		for j + 1 < len(iss.pages) && iss.pages[j + 1].page == iss.pages[j].page + 1 do j += 1
		if j == i {
			append(&parts, fmt.aprintf("%d", iss.pages[i].page))
		} else {
			append(&parts, fmt.aprintf("%d–%d", iss.pages[i].page, iss.pages[j].page))
		}
		i = j + 1
	}
	return fmt.aprintf("pages %s", strings.join(parts[:], ", "))
}

write_issue :: proc(s: ^Site, iss: ^Issue, markets: ^Issue_Markets = nil) -> bool {
	b := strings.builder_make()
	url := issue_url(iss)
	name := paper_name(s, iss.code)
	title := fmt.aprintf("%s, %s", name, short_date(iss.date))
	og := ""
	if len(iss.pages) > 0 do og = share_image(s, iss.pages[0].stem)
	open_page(s, &b, {title = title, url = url, image = og, description = fmt.aprintf("%s, %s — %s.", name, long_date(iss.date), page_summary(iss)), crumbs = {{"Home", "/"}, {fmt.aprintf("%d", iss.date.year), fmt.aprintf("/%d/", iss.date.year)}, {short_date(iss.date), day_url(iss.date)}, {name, ""}}, tape = issue_tape(s, iss, markets) if markets != nil else ""})
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(name))
	fmt.sbprintfln(&b, `<p class="meta">%s · %s</p>`, esc(long_date(iss.date)), page_summary(iss))
	if markets != nil do write_markets_panel(s, &b, iss, markets)
	if len(iss.articles) > 0 do fmt.sbprintln(&b, `<h2>Pages</h2>`)
	fmt.sbprintln(&b, `<div class="thumbs">`)
	for p in iss.pages {
		thumb(s, &b, page_url(iss, p.page), p.stem, fmt.aprintf("Page %d", p.page), fmt.aprintf("%s, %s, page %d", name, short_date(iss.date), p.page))
	}
	fmt.sbprintln(&b, `</div>`)
	if len(iss.articles) > 0 {
		fmt.sbprintln(&b, `<h2>Transcribed articles</h2>`)
		article_list(s, &b, iss)
	}
	close_page(s, &b)
	return emit(s, url, &b)
}

write_page :: proc(s: ^Site, iss: ^Issue, idx: int, tape := "") -> bool {
	p := iss.pages[idx]
	b := strings.builder_make()
	url := page_url(iss, p.page)
	name := paper_name(s, iss.code)
	title := fmt.aprintf("%s, %s, page %d", name, short_date(iss.date), p.page)
	reading := publish_image(s, p.stem, "r1600.webp")
	full := publish_image(s, p.stem, "full.jpg")
	small := publish_image(s, p.stem, "t300.webp")
	share := reading if reading != "" else small
	if reading == "" do s.no_images += 1

	ocr_text := ""
	if data, err := os.read_entire_file(join_path(s.cfg.cache, "pages", p.stem, "ocr.txt"), context.allocator); err == nil {
		ocr_text = strings.trim_space(string(data))
	}
	// The OCR text is too garbled to show in search results: the description names the page and
	// the transcribed articles on it.
	description := page_description(iss, name, p.page)

	open_page(s, &b, {title = title, url = url, image = share, description = description, crumbs = {{"Home", "/"}, {fmt.aprintf("%d", iss.date.year), fmt.aprintf("/%d/", iss.date.year)}, {short_date(iss.date), day_url(iss.date)}, {name, issue_url(iss)}, {fmt.aprintf("Page %d", p.page), ""}}, tape = tape})

	fmt.sbprintln(&b, `<div class="page-view">`)
	fmt.sbprintln(&b, `<div>`)
	// pager
	fmt.sbprintln(&b, `<nav class="pager" aria-label="Pages">`)
	if idx > 0 {
		fmt.sbprintfln(&b, `<a rel="prev" href="%s">← Page %d</a>`, page_url(iss, iss.pages[idx - 1].page), iss.pages[idx - 1].page)
	} else {
		fmt.sbprintln(&b, `<span class="off">← Prev</span>`)
	}
	fmt.sbprintfln(&b, `<span class="num">Page %d · %d of %d</span>`, p.page, idx + 1, len(iss.pages))
	if idx + 1 < len(iss.pages) {
		fmt.sbprintfln(&b, `<a rel="next" href="%s">Page %d →</a>`, page_url(iss, iss.pages[idx + 1].page), iss.pages[idx + 1].page)
	} else {
		fmt.sbprintln(&b, `<span class="off">Next →</span>`)
	}
	fmt.sbprintln(&b, `</nav>`)
	// scan
	alt := fmt.aprintf("Scan of %s, %s, page %d", name, long_date(iss.date), p.page)
	fmt.sbprintln(&b, `<div class="scan">`)
	if reading != "" {
		zoom := full if full != "" else reading
		fmt.sbprintfln(&b, `<a href="%s" data-zoom="%s"><img src="%s" alt="%s" width="1600" height="2000"></a>`, zoom, zoom, reading, esc(alt))
		for a in iss.articles {
			for bx in a.boxes {
				if bx.page != p.page do continue
				fmt.sbprintfln(&b, `<a class="box" data-article="%s" href="%s" title="%s" style="left:%.3f%%;top:%.3f%%;width:%.3f%%;height:%.3f%%"></a>`, a.slug, article_url(iss, a), esc(a.title), bx.x * 100, bx.y * 100, bx.w * 100, bx.h * 100)
			}
		}
	} else {
		fmt.sbprintln(&b, `<p class="missing">Image is being prepared.</p>`)
	}
	fmt.sbprintln(&b, `</div>`)
	fmt.sbprintln(&b, `</div>`)

	// side panel
	fmt.sbprintln(&b, `<aside class="side">`)
	fmt.sbprintln(&b, `<div class="panel">`)
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(name))
	fmt.sbprintfln(&b, `<p class="meta">%s · page %d</p>`, esc(long_date(iss.date)), p.page)
	fmt.sbprintln(&b, `<div class="tools"><button class="btn js-only" type="button" data-film>Original paper / microfilm</button></div>`)
	fmt.sbprintln(&b, `</div>`)

	on_page := 0
	for a in iss.articles do if article_on_page(a, p.page) do on_page += 1
	fmt.sbprintln(&b, `<div class="panel"><h2>Articles</h2>`)
	if on_page > 0 do fmt.sbprintfln(&b, `<p class="note">%d%% of this page is transcribed.</p>`, int(page_coverage(iss, p.page) * 100 + 0.5))
	if on_page > 0 {
		article_list(s, &b, iss, p.page)
	} else {
		fmt.sbprintln(&b, `<p class="note">No articles on this page have been transcribed yet.</p>`)
	}
	fmt.sbprintln(&b, `</div>`)

	if full != "" {
		fmt.sbprintln(&b, `<div class="panel"><h2>Download</h2><ul class="downloads">`)
		fmt.sbprintfln(&b, `<li><a href="%s" download>Full-resolution scan (JPEG, 300 dpi)</a></li>`, full)
		fmt.sbprintln(&b, `</ul></div>`)
	}

	if ocr_text != "" {
		fmt.sbprintln(&b, `<div class="panel"><details class="ocr"><summary>Uncorrected machine text (OCR)</summary>`)
		fmt.sbprintln(&b, `<p class="note">Read automatically by Tesseract. Expect errors and mixed-up columns.</p>`)
		fmt.sbprintfln(&b, `<pre>%s</pre></details></div>`, esc(ocr_text))
	}
	fmt.sbprintln(&b, `</aside>`)
	fmt.sbprintln(&b, `</div>`)
	close_page(s, &b)
	return emit(s, url, &b)
}

write_article :: proc(s: ^Site, iss: ^Issue, a: ^archive.Article, tape := "") -> bool {
	b := strings.builder_make()
	url := article_url(iss, a)
	name := paper_name(s, iss.code)
	stem := ""
	for p in iss.pages do if p.page == a.page do stem = p.stem
	og := share_image(s, stem)
	desc := a.summary if a.summary != "" else fmt.aprintf("%s, %s, page %d.", name, long_date(iss.date), a.page)
	// Search results show the paper and the date: many papers ran the same story.
	open_page(s, &b, {title = a.title, full_title = fmt.aprintf("%s — %s, %s", a.title, name, short_date(iss.date)), url = url, image = og, description = desc, crumbs = {{"Home", "/"}, {fmt.aprintf("%d", iss.date.year), fmt.aprintf("/%d/", iss.date.year)}, {short_date(iss.date), day_url(iss.date)}, {name, issue_url(iss)}, {fmt.aprintf("Page %d", a.page), page_url(iss, a.page)}}, tape = tape})

	// schema.org data for search engines
	fmt.sbprintf(&b, `<script type="application/ld+json">{{"@context":"https://schema.org","@type":"NewsArticle","headline":%s,"datePublished":"%s","isPartOf":{{"@type":"PublicationIssue","datePublished":"%s","isPartOf":{{"@type":"Periodical","name":%s}}}}`, json_str(a.title), iss.date.raw, iss.date.raw, json_str(name))
	if a.byline != "" do fmt.sbprintf(&b, `,"author":{{"@type":"Organization","name":%s}}`, json_str(strings.trim_prefix(strings.trim_prefix(a.byline, "By "), "by ")))
	if og != "" do fmt.sbprintf(&b, `,"image":"%s%s"`, s.cfg.base_url, og)
	fmt.sbprintln(&b, `}</script>`)

	// A table article takes the full width, with the original scan and the other panels below it,
	// so no column of the table is hidden.
	fmt.sbprintln(&b, `<div class="page-view wide">` if a.kind == "table" else `<div class="page-view">`)
	fmt.sbprintln(&b, `<article class="article">`)
	fmt.sbprintfln(&b, `<p class="meta">%s · %s · Page %d · %s</p>`, esc(name), esc(long_date(iss.date)), a.page, capitalize(a.kind))
	fmt.sbprintfln(&b, `<h1 class="headline">%s</h1>`, esc(a.title))
	if a.byline != "" do fmt.sbprintfln(&b, `<p class="byline">%s</p>`, esc(a.byline))
	fmt.sbprintfln(&b, `<p><span class="status %s">%s</span></p>`, a.status, status_label(a))
	fmt.sbprintln(&b, `<div class="article-body">`)
	html := archive.markdown_to_html(a.body)
	if a.kind != "table" do html = style_decks(html)
	fmt.sbprint(&b, add_table_csvs(s, url, a.slug, a.body, html))
	fmt.sbprintln(&b, `</div>`)
	if links := article_event_links(s, a); len(links) > 0 {
		fmt.sbprint(&b, `<p class="tags">`)
		for l in links do fmt.sbprintf(&b, `<a class="tag" href="%s">%s</a>`, l.url, esc(l.label))
		fmt.sbprintln(&b, `</p>`)
	}
	if len(a.tags) > 0 {
		fmt.sbprintf(&b, `<p class="meta">Tags: %s</p>`, esc(strings.join(a.tags, ", ")))
	}
	if edit := edit_url(s, a); edit != "" {
		fmt.sbprintfln(&b, `<p class="edit-link"><a href="%s" target="_blank" rel="noopener edit">Edit this page</a></p>`, esc(edit))
	}
	fmt.sbprintln(&b, `</article>`)

	fmt.sbprintln(&b, `<aside class="side">`)
	write_clips(s, &b, iss, a)
	fmt.sbprintln(&b, `<div class="panel"><h2>On the page</h2>`)
	if stem != "" do thumb(s, &b, page_url(iss, a.page), stem, fmt.aprintf("Page %d", a.page), fmt.aprintf("%s, %s, page %d", name, short_date(iss.date), a.page))
	pages_seen := make(map[int]bool)
	for bx in a.boxes {
		if bx.page == a.page || pages_seen[bx.page] do continue
		pages_seen[bx.page] = true
		fmt.sbprintfln(&b, `<p class="note">Continued on <a href="%s">Page %d</a>.</p>`, page_url(iss, bx.page), bx.page)
	}
	fmt.sbprintln(&b, `</div>`)
	if names := article_names(s, a); len(names) > 0 {
		fmt.sbprintln(&b, `<div class="panel"><h2>Names</h2><ul class="articles">`)
		for n in names do fmt.sbprintfln(&b, `<li><a href="%s">%s</a></li>`, name_url(n), esc(n.name))
		fmt.sbprintln(&b, `</ul></div>`)
	}
	others := 0
	for o in iss.articles do if o != a do others += 1
	if others > 0 {
		fmt.sbprintln(&b, `<div class="panel"><h2>More from this issue</h2><ul class="articles">`)
		for o in iss.articles {
			if o == a do continue
			fmt.sbprintfln(&b, `<li><a href="%s">%s</a><span class="meta">Page %d</span></li>`, article_url(iss, o), esc(o.title), o.page)
		}
		fmt.sbprintln(&b, `</ul></div>`)
	}
	fmt.sbprintln(&b, `</aside>`)
	fmt.sbprintln(&b, `</div>`)
	close_page(s, &b)
	return emit(s, url, &b)
}

// A story's deck, the bold paragraphs that open its body (the headline's lower banks), becomes one
// centred block, its all-capitals banks set apart; later bold-only paragraphs are subheads.
style_decks :: proc(html: string) -> string {
	OPEN :: "<p><strong>"
	CLOSE :: "</strong></p>"
	// The text of a bold-only paragraph at the start of rest, and its length in rest.
	bold_para :: proc(rest: string) -> (text: string, n: int, ok: bool) {
		if !strings.has_prefix(rest, OPEN) do return
		end := strings.index(rest, "</p>")
		if end < 0 do return
		inner := rest[len(OPEN):end + len("</p>") - len(CLOSE)]
		if !strings.has_suffix(rest[:end + len("</p>")], CLOSE) || strings.contains(inner, "<strong>") || strings.contains(inner, "</strong>") do return
		return inner, end + len("</p>"), true
	}
	caps :: proc(text: string) -> bool {
		in_entity := false // &amp; and the like are not lower-case words
		for r in text {
			if r == '&' do in_entity = true
			if r == ';' do in_entity = false
			if !in_entity && r >= 'a' && r <= 'z' do return false
		}
		return true
	}
	b := strings.builder_make()
	rest := html
	in_deck := false
	for {
		rest = strings.trim_left(rest, "\n")
		text, n, ok := bold_para(rest)
		if !ok do break
		if !in_deck do strings.write_string(&b, `<div class="deck">`)
		in_deck = true
		fmt.sbprintf(&b, `<p class="caps">%s</p>` if caps(text) else `<p>%s</p>`, text)
		rest = rest[n:]
	}
	if in_deck do strings.write_string(&b, "</div>\n")
	for len(rest) > 0 {
		i := strings.index(rest, OPEN)
		if i < 0 {
			strings.write_string(&b, rest)
			break
		}
		strings.write_string(&b, rest[:i])
		rest = rest[i:]
		if text, n, ok := bold_para(rest); ok {
			fmt.sbprintf(&b, `<p class="sub">%s</p>`, text)
			rest = rest[n:]
		} else {
			strings.write_string(&b, OPEN)
			rest = rest[len(OPEN):]
		}
	}
	return strings.to_string(b)
}

json_str :: proc(text: string) -> string {
	b := strings.builder_make()
	strings.write_byte(&b, '"')
	for r in text {
		switch r {
		case '"':
			strings.write_string(&b, `\"`)
		case '\\':
			strings.write_string(&b, `\\`)
		case '<':
			strings.write_string(&b, `\u003c`)
		case '\n':
			strings.write_string(&b, `\n`)
		case '\t':
			strings.write_string(&b, `\t`)
		case:
			if r < 0x20 do continue
			strings.write_rune(&b, r)
		}
	}
	strings.write_byte(&b, '"')
	return strings.to_string(b)
}

write_papers :: proc(s: ^Site) -> bool {
	b := strings.builder_make()
	open_page(s, &b, {title = "Publications", url = "/papers/", description = "Every newspaper and magazine in the archive.", crumbs = {{"Home", "/"}, {"Publications", ""}}})
	fmt.sbprintln(&b, `<h1>Publications</h1>`)
	write_paper_list(s, &b)
	close_page(s, &b)
	emit(s, "/papers/", &b) or_return

	for p in papers_with_issues(s) {
		pb := strings.builder_make()
		url := fmt.aprintf("/papers/%s/", p.code)
		open_page(s, &pb, {title = p.name, url = url, description = fmt.aprintf("%s in the archive: %s.", p.name, plural(len(p.issues), "issue", "issues")), crumbs = {{"Home", "/"}, {"Publications", "/papers/"}, {p.name, ""}}})
		fmt.sbprintfln(&pb, `<h1>%s</h1>`, esc(p.name))
		place := fmt.aprintf(" · %s", p.place) if p.place != "" else ""
		fmt.sbprintfln(&pb, `<p class="meta">%s%s · %s</p>`, p.kind, esc(place), plural(len(p.issues), "issue", "issues"))
		year := 0
		for iss in p.issues {
			if iss.date.year != year {
				if year != 0 do fmt.sbprintln(&pb, `</ul>`)
				year = iss.date.year
				fmt.sbprintfln(&pb, `<h2>%d</h2><ul class="issue-list">`, year)
			}
			fmt.sbprintfln(&pb, `<li><a href="%s">%s</a> <span class="meta">%dp</span></li>`, issue_url(iss), short_date(iss.date), len(iss.pages))
		}
		if year != 0 do fmt.sbprintln(&pb, `</ul>`)
		close_page(s, &pb)
		emit(s, url, &pb) or_return
	}
	return true
}

write_not_found :: proc(s: ^Site) -> bool {
	b := strings.builder_make()
	open_page(s, &b, {title = "Page not found", url = "/404.html"})
	fmt.sbprintln(&b, `<h1>Page not found</h1><p class="lede">That page isn’t in the archive. Try <a href="/#dates">browsing by date</a> or <a href="/papers/">by publication</a>.</p>`)
	close_page(s, &b)
	return write_text(join_path(s.cfg.out, "404.html"), strings.to_string(b))
}

// Last change of the article pages, and of the issue and day pages that list them.
page_changes :: proc(s: ^Site) -> map[string]string {
	out := make(map[string]string)
	files := article_changes(s.cfg.root)
	for d in s.days do for iss in d.issues do for a in iss.articles {
		path := fmt.aprintf("%04d/%02d/%02d/%s/%s.md", iss.date.year, iss.date.month, iss.date.day, iss.code, a.slug)
		date, has := files[path]
		if !has do continue
		for u in ([]string{article_url(iss, a), issue_url(iss), day_url(d.date)}) do if date > out[u] do out[u] = date
	}
	return out
}

write_sitemap :: proc(s: ^Site) -> bool {
	b := strings.builder_make()
	fmt.sbprintln(&b, `<?xml version="1.0" encoding="UTF-8"?>`)
	fmt.sbprintln(&b, `<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">`)
	changed := page_changes(s)
	for u in s.urls {
		if s.unlisted[u] do continue
		fmt.sbprintf(&b, `<url><loc>%s%s</loc>`, s.cfg.base_url, u)
		if d, has := changed[u]; has do fmt.sbprintf(&b, `<lastmod>%s</lastmod>`, d)
		fmt.sbprintln(&b, `</url>`)
	}
	fmt.sbprintln(&b, `</urlset>`)
	write_text(join_path(s.cfg.out, "sitemap.xml"), strings.to_string(b)) or_return
	robots := fmt.aprintf("User-agent: *\nAllow: /\nSitemap: %s/sitemap.xml\n", s.cfg.base_url)
	return write_text(join_path(s.cfg.out, "robots.txt"), robots)
}

// ---------------------------------------------------------------------------------------------

copy_tree :: proc(src, dst: string) -> bool {
	infos, err := os.read_all_directory_by_path(src, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", src, err)
		return false
	}
	ensure_dir(dst) or_return
	for fi in infos {
		from := join_path(src, fi.name)
		to := join_path(dst, fi.name)
		if fi.type == .Directory {
			copy_tree(from, to) or_return
		} else if fi.type == .Regular {
			if cerr := os.copy_file(to, from); cerr != nil {
				fmt.eprintfln("cannot copy %s: %v", from, cerr)
				return false
			}
		}
	}
	return true
}

// "story" -> "Story".
capitalize :: proc(word: string) -> string {
	if word == "" do return word
	return strings.concatenate({strings.to_upper(word[:1]), word[1:]})
}

parent_dir :: proc(path: string) -> string {
	i := strings.last_index_byte(path, '/')
	return path[:i] if i > 0 else path
}

plural :: proc(n: int, one, many: string) -> string {
	return fmt.aprintf("%d %s", n, one if n == 1 else many)
}

// "The New York Times, Tuesday, October 29, 1929, page 3: Title; Title; Title." for a page with
// transcribed articles (stories first), else a plain line saying what the page is.
page_description :: proc(iss: ^Issue, name: string, page: int) -> string {
	titles := make([dynamic]string, context.temp_allocator)
	if page == 1 {
		if lead := lead_story(iss); lead != nil && lead.title != "" do append(&titles, lead.title)
	}
	for pass in 0 ..< 2 {
		for a in iss.articles {
			if !article_on_page(a, page) || a.title == "" do continue
			if (pass == 0) != (a.kind == "story") do continue
			if !slice.contains(titles[:], a.title) do append(&titles, a.title)
		}
	}
	head := fmt.aprintf("%s, %s, page %d", name, long_date(iss.date), page)
	if len(titles) == 0 do return fmt.aprintf("%s: the full page as printed, scanned at full size. Zoom into the print and read the machine text.", head)
	text := fmt.aprintf("%s: %s", head, strings.join(titles[:], "; "))
	if len(text) > 300 {
		cut := strings.last_index(text[:297], "; ")
		text = fmt.aprintf("%s; …", text[:cut]) if cut > 0 else fmt.aprintf("%s…", text[:297])
	}
	return fmt.aprintf("%s.", text) if !strings.has_suffix(text, "…") else text
}
