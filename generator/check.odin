package generator

// check: crawls the built site (cfg.out) and reports every internal link that leads nowhere.
//
// Looks at:
//   *.html          href, src, data-zoom and content attributes; #fragments must match an id
//   *.css           url(...)
//   *.json          every string value that is a site path ("/...")
//   sitemap.xml     <loc> entries
//   deploy/redirects.map   every redirect target
//
// A link is fine when the file exists, or when it ends in "/" (or names a folder) and that
// folder has index.html — the same rules as nginx's `try_files $uri $uri/`.
// Absolute links to cfg.base_url are checked like site paths; other http(s) links are skipped.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

Link_Checker :: struct {
	cfg:       archive.Config,
	exists:    map[string]bool, // site path -> resolves
	ids:       map[string]map[string]bool, // html file -> ids in it
	broken:    map[string][dynamic]string, // target -> sources
	files:     int,
	links:     int,
	external:  int,
}

check_site :: proc(cfg: archive.Config) -> bool {
	c := Link_Checker {
		cfg = cfg,
	}
	if !os.exists(join_path(cfg.out, "index.html")) {
		fmt.eprintfln("no site in %s — run `generator build` first", cfg.out)
		return false
	}
	check_dir(&c, "")
	check_redirects(&c)

	fmt.printfln("checked %s in %s (%s skipped)", plural(c.links, "link", "links"), plural(c.files, "file", "files"), plural(c.external, "external link", "external links"))
	if len(c.broken) == 0 {
		fmt.println("no broken links")
		return true
	}

	targets := make([dynamic]string)
	for t in c.broken do append(&targets, t)
	slice.sort(targets[:])
	fmt.eprintfln("%s:", plural(len(targets), "broken link target", "broken link targets"))
	for t, i in targets {
		if i == 40 {
			fmt.eprintfln("  … and %d more", len(targets) - 40)
			break
		}
		srcs := c.broken[t]
		if len(srcs) == 1 {
			fmt.eprintfln("  %s  (from %s)", t, srcs[0])
		} else {
			fmt.eprintfln("  %s  (from %s and %d more)", t, srcs[0], len(srcs) - 1)
		}
	}
	return false
}

// Walks the site folder; rel is the path below cfg.out, "" or ending in "/".
check_dir :: proc(c: ^Link_Checker, rel: string) {
	infos, err := os.read_all_directory_by_path(join_path(c.cfg.out, rel), context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", join_path(c.cfg.out, rel), err)
		return
	}
	for fi in infos {
		path := strings.concatenate({rel, fi.name})
		if fi.type == .Directory {
			// Images are leaves: nothing links out of them, skip walking 2,800 folders.
			if path == "img" || path == "fonts" do continue
			check_dir(c, strings.concatenate({path, "/"}))
		} else if fi.type == .Regular {
			switch {
			case strings.has_suffix(path, ".html"):
				check_html(c, path)
			case strings.has_suffix(path, ".css"):
				check_css(c, path)
			case strings.has_suffix(path, ".json"):
				check_json(c, path)
			case path == "sitemap.xml":
				check_sitemap(c, path)
			}
		}
	}
}

read_site_file :: proc(c: ^Link_Checker, path: string) -> (text: string, ok: bool) {
	data, err := os.read_entire_file(join_path(c.cfg.out, path), context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", path, err)
		return "", false
	}
	c.files += 1
	return string(data), true
}

check_html :: proc(c: ^Link_Checker, path: string) {
	text, ok := read_site_file(c, path)
	if !ok do return
	base := strings.concatenate({"/", path[:strings.last_index_byte(path, '/') + 1]}) if strings.contains_rune(path, '/') else "/"
	for attr in ([]string{` href="`, ` src="`, ` data-zoom="`, ` content="`}) {
		rest := text
		for {
			i := strings.index(rest, attr)
			if i < 0 do break
			rest = rest[i + len(attr):]
			j := strings.index_byte(rest, '"')
			if j < 0 do break
			value := html_unescape(rest[:j])
			rest = rest[j:]
			// content="" holds descriptions too; only absolute links to this site count there.
			if attr == ` content="` && !strings.has_prefix(value, c.cfg.base_url) do continue
			check_link(c, path, base, value)
		}
	}
}

check_css :: proc(c: ^Link_Checker, path: string) {
	text, ok := read_site_file(c, path)
	if !ok do return
	rest := text
	for {
		i := strings.index(rest, "url(")
		if i < 0 do break
		rest = rest[i + 4:]
		j := strings.index_byte(rest, ')')
		if j < 0 do break
		value := strings.trim(rest[:j], `"' `)
		rest = rest[j:]
		if strings.has_prefix(value, "#") || strings.has_prefix(value, "data:") do continue // SVG filter, inline data
		check_link(c, path, "/css/", value)
	}
}

check_json :: proc(c: ^Link_Checker, path: string) {
	text, ok := read_site_file(c, path)
	if !ok do return
	rest := text
	for {
		i := strings.index(rest, `:"/`)
		if i < 0 do break
		rest = rest[i + 2:]
		j := strings.index_byte(rest, '"')
		if j < 0 do break
		check_link(c, path, "/", rest[:j])
		rest = rest[j:]
	}
}

check_sitemap :: proc(c: ^Link_Checker, path: string) {
	text, ok := read_site_file(c, path)
	if !ok do return
	rest := text
	for {
		i := strings.index(rest, "<loc>")
		if i < 0 do break
		rest = rest[i + 5:]
		j := strings.index(rest, "</loc>")
		if j < 0 do break
		check_link(c, path, "/", rest[:j])
		rest = rest[j:]
	}
}

check_redirects :: proc(c: ^Link_Checker) {
	data, err := os.read_entire_file(join_path(c.cfg.root, "deploy", "redirects.map"), context.allocator)
	if err != nil do return // no redirects yet
	c.files += 1
	for line in strings.split_lines(string(data)) {
		l := strings.trim_space(line)
		if l == "" || strings.has_prefix(l, "#") do continue
		f := strings.fields(strings.trim_right(l, ";"))
		if len(f) < 2 do continue
		check_link(c, "deploy/redirects.map", "/", strings.trim(f[len(f) - 1], `"`))
	}
}

check_link :: proc(c: ^Link_Checker, from, base, raw: string) {
	link := raw
	if link == "" do return
	if strings.has_prefix(link, c.cfg.base_url) {
		link = link[len(c.cfg.base_url):]
		if link == "" do link = "/"
	} else if strings.contains(link, "://") || strings.has_prefix(link, "//") || strings.has_prefix(link, "mailto:") || strings.has_prefix(link, "tel:") || strings.has_prefix(link, "data:") || strings.has_prefix(link, "javascript:") {
		c.external += 1
		return
	}
	c.links += 1

	frag := ""
	if k := strings.index_byte(link, '#'); k >= 0 {
		frag = link[k + 1:]
		link = link[:k]
	}
	if k := strings.index_byte(link, '?'); k >= 0 do link = link[:k]

	target: string
	switch {
	case link == "":
		target = strings.concatenate({"/", from}) // "#x" on the same page
	case strings.has_prefix(link, "/"):
		target = link
	case:
		target = strings.concatenate({base, link})
	}
	target = clean_site_path(target)

	file, ok := resolve_site_path(c, target)
	if !ok {
		report_broken(c, raw, from)
		return
	}
	if frag != "" && strings.has_suffix(file, ".html") {
		if !html_ids(c, file)[frag] do report_broken(c, raw, from)
	}
}

report_broken :: proc(c: ^Link_Checker, target, from: string) {
	if target not_in c.broken do c.broken[target] = make([dynamic]string)
	srcs := &c.broken[target]
	append(srcs, from)
}

// Resolves a site path to the file nginx would serve, relative to cfg.out.
resolve_site_path :: proc(c: ^Link_Checker, target: string) -> (file: string, ok: bool) {
	rel := target[1:] // drop leading "/"
	candidates: []string
	if rel == "" || strings.has_suffix(rel, "/") {
		candidates = {strings.concatenate({rel, "index.html"})}
	} else {
		candidates = {rel, strings.concatenate({rel, "/index.html"})}
	}
	for cand in candidates {
		found, seen := c.exists[cand]
		if !seen {
			found = os.is_file(join_path(c.cfg.out, cand))
			c.exists[cand] = found
		}
		if found do return cand, true
	}
	return "", false
}

html_ids :: proc(c: ^Link_Checker, file: string) -> map[string]bool {
	if ids, seen := c.ids[file]; seen do return ids
	ids := make(map[string]bool)
	if data, err := os.read_entire_file(join_path(c.cfg.out, file), context.allocator); err == nil {
		rest := string(data)
		for {
			i := strings.index(rest, ` id="`)
			if i < 0 do break
			rest = rest[i + 5:]
			j := strings.index_byte(rest, '"')
			if j < 0 do break
			ids[rest[:j]] = true
			rest = rest[j:]
		}
	}
	c.ids[file] = ids
	return ids
}

// Removes "." and ".." segments and percent-escapes; keeps a trailing slash.
clean_site_path :: proc(p: string) -> string {
	decoded := percent_decode(p)
	parts := strings.split(decoded, "/")
	out := make([dynamic]string)
	for part, i in parts {
		switch part {
		case "", ".":
			if i == len(parts) - 1 do append(&out, "") // trailing slash
		case "..":
			if len(out) > 0 do pop(&out)
		case:
			append(&out, part)
		}
	}
	return strings.concatenate({"/", strings.join(out[:], "/")})
}

percent_decode :: proc(s: string) -> string {
	if !strings.contains_rune(s, '%') do return s
	b := strings.builder_make()
	for i := 0; i < len(s); i += 1 {
		if s[i] == '%' && i + 2 < len(s) {
			hi, lo := hex_val(s[i + 1]), hex_val(s[i + 2])
			if hi >= 0 && lo >= 0 {
				strings.write_byte(&b, u8(hi * 16 + lo))
				i += 2
				continue
			}
		}
		strings.write_byte(&b, s[i])
	}
	return strings.to_string(b)
}

hex_val :: proc(ch: u8) -> int {
	switch ch {
	case '0' ..= '9':
		return int(ch - '0')
	case 'a' ..= 'f':
		return int(ch - 'a' + 10)
	case 'A' ..= 'F':
		return int(ch - 'A' + 10)
	}
	return -1
}

html_unescape :: proc(s: string) -> string {
	if !strings.contains_rune(s, '&') do return s
	r := s
	r, _ = strings.replace_all(r, "&quot;", `"`)
	r, _ = strings.replace_all(r, "&#39;", "'")
	r, _ = strings.replace_all(r, "&lt;", "<")
	r, _ = strings.replace_all(r, "&gt;", ">")
	r, _ = strings.replace_all(r, "&amp;", "&")
	return r
}
