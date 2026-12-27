package generator

// The site's own pages: /about/ from about.md and /GitHub/ (the updates) from blog/*.md, both at the repo root.
// Each file starts with +++ TOML frontmatter like an article: title, and for a blog post
// date = "YYYY-MM-DD", an optional time = "HH:MM" and an optional summary. The post's address is its file name:
// blog/first-post.md -> /GitHub/first-post/. Both pages are always written, so the menu's links
// hold even with no about.md and no posts.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

import "../archive"

Post :: struct {
	slug, title, date, time, summary, html: string,
}

// Splits "+++\n<toml>\n+++\n<markdown>"; ok is false when the frontmatter is missing or bad.
read_md_page :: proc(path: string) -> (front: ^archive.Table, body: string, ok: bool) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return nil, "", false
	src := strings.trim_prefix(string(data), "\xef\xbb\xbf")
	if !strings.has_prefix(src, "+++") {
		fmt.eprintfln("%s: missing +++ frontmatter", path)
		return nil, "", false
	}
	rest := src[3:]
	end := strings.index(rest, "\n+++")
	if end < 0 {
		fmt.eprintfln("%s: frontmatter is not closed with +++", path)
		return nil, "", false
	}
	t, perr := archive.toml_parse(rest[:end])
	if e, has := perr.?; has {
		fmt.eprintfln("%s: frontmatter line %d: %s", path, e.line, e.message)
		return nil, "", false
	}
	body = rest[end + 4:]
	if nl := strings.index_byte(body, '\n'); nl >= 0 do body = body[nl + 1:]
	return t, strings.trim_space(body), true
}

// "2026-12-11" -> "December 11, 2026"; the text as given when it is not a date.
post_date :: proc(iso: string) -> string {
	d, ok := archive.parse_date_prefix(iso)
	if !ok || !archive.date_valid(d) do return iso
	return fmt.aprintf("%s %d, %d", MONTHS[d.month - 1], d.day, d.year)
}

// "December 11, 2026, 6:23 AM", or the date alone for a post without a time.
post_when :: proc(p: Post) -> string {
	if len(p.time) != 5 do return post_date(p.date)
	h, ok := strconv.parse_int(p.time[:2], 10)
	if !ok || h > 23 do return post_date(p.date)
	return fmt.aprintf("%s, %d:%s %s", post_date(p.date), (h + 11) % 12 + 1, p.time[3:], "AM" if h < 12 else "PM")
}

load_posts :: proc(root: string) -> (posts: [dynamic]Post, ok: bool) {
	dir := join_path(root, "blog")
	if !os.exists(dir) do return posts, true
	names := list_files(dir) or_return
	for name in names {
		if !strings.has_suffix(name, ".md") || strings.has_prefix(name, "_") do continue
		slug := name[:len(name) - 3]
		if !archive.slug_valid(slug) {
			fmt.eprintfln("blog/%s: use lower-case letters, digits and '-' in the file name", name)
			return posts, false
		}
		t, body := read_md_page(join_path(dir, name)) or_return
		p := Post{slug = slug, title = archive.toml_string(t, "title"), date = archive.toml_string(t, "date"), time = archive.toml_string(t, "time"), summary = archive.toml_string(t, "summary")}
		if p.title == "" || p.date == "" {
			fmt.eprintfln("blog/%s: needs a title and a date", name)
			return posts, false
		}
		p.html = archive.markdown_to_html(body)
		append(&posts, p)
	}
	// Newest first. Posts of the same minute are numbered in order, so the higher name is newer.
	slice.sort_by(posts[:], proc(a, b: Post) -> bool {
		if a.date != b.date do return a.date > b.date
		if a.time != b.time do return a.time > b.time
		return a.slug > b.slug
	})
	return posts, true
}

write_blog :: proc(s: ^Site) -> bool {
	posts := load_posts(s.cfg.root) or_return
	b := strings.builder_make()
	open_page(s, &b, {title = "GitHub", url = "/GitHub/", description = "News from the archive: what has been added and how it is made."})
	fmt.sbprintln(&b, `<h1>GitHub</h1>`)
	if len(posts) == 0 do fmt.sbprintln(&b, `<p class="lede">No posts yet.</p>`)
	fmt.sbprintln(&b, `<ul class="posts">`)
	for p in posts {
		fmt.sbprintfln(&b, `<li><p class="meta">%s</p><h2><a href="/GitHub/%s/">%s</a></h2>`, esc(post_when(p)), p.slug, esc(p.title))
		if p.summary != "" do fmt.sbprintfln(&b, `<p>%s</p>`, esc(p.summary))
		fmt.sbprintln(&b, `</li>`)
	}
	fmt.sbprintln(&b, `</ul>`)
	close_page(s, &b)
	emit(s, "/GitHub/", &b) or_return

	for p in posts {
		pb := strings.builder_make()
		url := fmt.aprintf("/GitHub/%s/", p.slug)
		open_page(s, &pb, {title = p.title, url = url, description = p.summary, noindex = strings.has_prefix(p.slug, "update-"), crumbs = {{"GitHub", "/GitHub/"}, {post_date(p.date), ""}}})
		fmt.sbprintfln(&pb, `<h1>%s</h1>`, esc(p.title))
		fmt.sbprintfln(&pb, `<p class="meta">%s</p>`, esc(post_when(p)))
		fmt.sbprintfln(&pb, `<div class="article-body">%s</div>`, p.html)
		close_page(s, &pb)
		emit(s, url, &pb) or_return
	}
	return true
}

write_about :: proc(s: ^Site) -> bool {
	title := "About"
	html := fmt.aprintf(`<p>%s is an archive of old newspapers and magazines, page by page.</p>`, esc(s.cfg.site_title))
	path := join_path(s.cfg.root, "about.md")
	if os.exists(path) {
		t, body := read_md_page(path) or_return
		title = archive.toml_string(t, "title", "About")
		html = archive.markdown_to_html(body)
	}
	b := strings.builder_make()
	open_page(s, &b, {title = title, url = "/about/", description = fmt.aprintf("About %s.", s.cfg.site_title)})
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(title))
	fmt.sbprintfln(&b, `<div class="article-body">%s</div>`, html)
	close_page(s, &b)
	return emit(s, "/about/", &b)
}
