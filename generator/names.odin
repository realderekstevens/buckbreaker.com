package generator

// Name reference list (names.toml) and page coverage.
//
// names.toml, one table per person, company or place:
//
//   [north-lily]
//   name    = "North Lily Mining Company"
//   kind    = "company"                       # company | person | place
//   printed = ["Norilly", "North Lily"]       # spellings as the papers printed them
//   notes   = "Tintic district, Utah."
//
// Articles keep the printed spelling. The generator finds each printed form in article text
// (whole words, case-sensitive) and lists every appearance on /names/<id>/. In tables, a row
// whose Stock cell starts with "Do" (ditto) belongs to the name of the row above.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

Name :: struct {
	id, name, kind, notes: string,
	printed:               []string,
	mentions:              [dynamic]Mention,
}

Mention :: struct {
	iss:     ^Issue,
	article: ^archive.Article,
	snippet: string, // the table row or the sentence around it
}

load_names :: proc(s: ^Site) -> bool {
	path := join_path(s.cfg.root, "names.toml")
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
	seen := make(map[string]string) // printed form -> id
	for id, v in t {
		sub, ok := v.(^archive.Table)
		if !ok do continue
		if !archive.slug_valid(id) {
			fmt.eprintfln("names.toml: [%s]: use lower-case letters, digits and '-'", id)
			return false
		}
		n := new(Name)
		n.id = id
		n.name = archive.toml_string(sub, "name")
		n.kind = archive.toml_string(sub, "kind", "company")
		n.notes = archive.toml_string(sub, "notes")
		if n.name == "" {
			fmt.eprintfln("names.toml: [%s] needs a name", id)
			return false
		}
		printed := make([dynamic]string)
		if pv, has := archive.toml_get(sub, "printed"); has {
			if arr, is := pv.([]archive.Value); is {
				for item in arr do if str, sok := item.(string); sok && str != "" do append(&printed, str)
			}
		}
		for p in printed {
			if other, dup := seen[p]; dup {
				fmt.eprintfln("names.toml: %q is listed under both [%s] and [%s]", p, other, id)
				return false
			}
			seen[p] = id
		}
		n.printed = printed[:]
		s.names[id] = n
	}
	return true
}

// Fills Name.mentions from every article.
find_mentions :: proc(s: ^Site) {
	if len(s.names) == 0 do return
	// Longest printed forms first, so "Eureka Lily" wins over "Eureka".
	Form :: struct {
		text: string,
		name: ^Name,
	}
	forms := make([dynamic]Form)
	for _, n in s.names do for p in n.printed do append(&forms, Form{p, n})
	slice.sort_by(forms[:], proc(a, b: Form) -> bool {return len(a.text) > len(b.text)})

	match :: proc(forms: []Form, text: string) -> ^Name {
		for f in forms do if contains_word(text, f.text) do return f.name
		return nil
	}

	for d in s.days do for iss in d.issues do for a in iss.articles {
		found := make(map[^Name]bool)
		stock_col := -1
		prev: ^Name
		for line in strings.split_lines(a.body) {
			l := strings.trim_space(line)
			if strings.has_prefix(l, "|") {
				cells := table_cells(l)
				if is_separator_row(cells) do continue
				// Header row: find the Stock column.
				col := -1
				for c, i in cells do if c == "Stock" || c == "Stock and Dividend Rate" || c == "Name" do col = i
				if col >= 0 {
					stock_col = col
					prev = nil
					continue
				}
				n: ^Name
				if stock_col >= 0 && stock_col < len(cells) {
					cell := cells[stock_col]
					if cell == "Do" || strings.has_prefix(cell, "Do ") {
						n = prev
					} else {
						n = match(forms[:], cell)
					}
				} else {
					n = match(forms[:], l)
				}
				if n != nil {
					append(&n.mentions, Mention{iss, a, strings.join(cells, " · ")})
					found[n] = true
				}
				if stock_col >= 0 && stock_col < len(cells) && !(cells[stock_col] == "Do" || strings.has_prefix(cells[stock_col], "Do ")) do prev = n
				continue
			}
			stock_col = -1
			prev = nil
			if l == "" do continue
			for f in forms {
				if found[f.name] || !contains_word(l, f.text) do continue
				found[f.name] = true
				append(&f.name.mentions, Mention{iss, a, clip_around(l, f.text)})
			}
		}
	}
}

contains_word :: proc(text, word: string) -> bool {
	rest := text
	offset := 0
	for {
		i := strings.index(rest, word)
		if i < 0 do return false
		at := offset + i
		before_ok := at == 0 || !is_word_byte(text[at - 1])
		end := at + len(word)
		after_ok := end >= len(text) || !is_word_byte(text[end])
		if before_ok && after_ok do return true
		rest = rest[i + 1:]
		offset = at + 1
	}
}

is_word_byte :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c >= 0x80
}

table_cells :: proc(row: string) -> []string {
	r := strings.trim_space(row)
	r = strings.trim_prefix(r, "|")
	r = strings.trim_suffix(r, "|")
	parts := strings.split(r, "|")
	for &p in parts do p = strings.trim_space(p)
	return parts
}

is_separator_row :: proc(cells: []string) -> bool {
	for c in cells {
		for ch in transmute([]u8)c do if ch != '-' && ch != ':' && ch != ' ' do return false
	}
	return true
}

// About 160 characters of a paragraph around the first use of word.
clip_around :: proc(text, word: string) -> string {
	if len(text) <= 160 do return text
	i := strings.index(text, word)
	start := max(0, i - 60)
	end := min(len(text), start + 160)
	for start > 0 && !is_rune_start(text[start]) do start -= 1
	for end < len(text) && !is_rune_start(text[end]) do end += 1
	prefix := "…" if start > 0 else ""
	suffix := "…" if end < len(text) else ""
	return fmt.aprintf("%s%s%s", prefix, text[start:end], suffix)
}

is_rune_start :: proc(c: u8) -> bool {return c & 0xC0 != 0x80}

sorted_names :: proc(s: ^Site) -> []^Name {
	out := make([dynamic]^Name)
	for _, n in s.names do append(&out, n)
	slice.sort_by(out[:], proc(a, b: ^Name) -> bool {return strings.to_lower(a.name, context.temp_allocator) < strings.to_lower(b.name, context.temp_allocator)})
	return out[:]
}

name_url :: proc(n: ^Name) -> string {return fmt.aprintf("/names/%s/", n.id)}

write_names :: proc(s: ^Site) -> bool {
	names := sorted_names(s)

	b := strings.builder_make()
	open_page(s, &b, {title = "Names", url = "/names/", description = "Companies, people and places in the archive, with every appearance under any spelling.", crumbs = {{"Home", "/"}, {"Names", ""}}})
	fmt.sbprintln(&b, `<h1>Names</h1>`)
	fmt.sbprintln(&b, `<p class="lede">Companies, people and places, with every appearance under the spellings the papers used.</p>`)
	if len(s.securities.by_id) > 0 do fmt.sbprintln(&b, `<p>Stock prices: <a href="/securities/">securities</a>.</p>`)
	if len(names) == 0 do fmt.sbprintln(&b, `<p class="note">None listed yet.</p>`)
	fmt.sbprintln(&b, `<ul class="articles">`)
	for n in names {
		fmt.sbprintfln(&b, `<li><a href="%s">%s</a><span class="meta">%s · %s</span></li>`, name_url(n), esc(n.name), n.kind, plural(len(n.mentions), "appearance", "appearances"))
	}
	fmt.sbprintln(&b, `</ul>`)
	close_page(s, &b)
	emit(s, "/names/", &b) or_return

	for n in names {
		nb := strings.builder_make()
		url := name_url(n)
		open_page(s, &nb, {title = n.name, url = url, description = fmt.aprintf("%s in the archive: %s.", n.name, plural(len(n.mentions), "appearance", "appearances")), crumbs = {{"Home", "/"}, {"Names", "/names/"}, {n.name, ""}}})
		fmt.sbprintfln(&nb, `<h1>%s</h1>`, esc(n.name))
		fmt.sbprintfln(&nb, `<p class="meta">%s · printed as %s</p>`, n.kind, esc(strings.join(n.printed, ", ")))
		if n.notes != "" do fmt.sbprintfln(&nb, `<p>%s</p>`, esc(n.notes))
		{
			secs := make([dynamic]^Security)
			for _, sec in s.securities.by_id do if sec.company == n.id do append(&secs, sec)
			slice.sort_by(secs[:], proc(a, b: ^Security) -> bool {return a.id < b.id})
			if len(secs) > 0 {
				links := make([dynamic]string)
				for sec in secs do append(&links, fmt.aprintf(`<a href="%s">%s</a>`, security_url(sec.id), esc(sec.class)))
				fmt.sbprintfln(&nb, `<p>Stock prices: %s</p>`, strings.join(links[:], ", "))
			}
		}
		if len(n.mentions) == 0 {
			fmt.sbprintln(&nb, `<p class="note">No transcribed appearances yet.</p>`)
		} else {
			slice.sort_by(n.mentions[:], proc(a, b: Mention) -> bool {
				if a.iss.date.raw != b.iss.date.raw do return a.iss.date.raw < b.iss.date.raw
				return a.article.slug < b.article.slug
			})
			fmt.sbprintln(&nb, `<ul class="articles">`)
			for m in n.mentions {
				fmt.sbprintfln(&nb, `<li><a href="%s">%s</a><span class="meta">%s · %s · page %d</span><span class="note">%s</span></li>`, article_url(m.iss, m.article), esc(m.article.title), esc(short_date(m.iss.date)), esc(paper_name(s, m.iss.code)), m.article.page, esc(m.snippet))
			}
			fmt.sbprintln(&nb, `</ul>`)
		}
		close_page(s, &nb)
		emit(s, url, &nb) or_return
	}
	return true
}

// Names that appear in one article, for its side panel.
article_names :: proc(s: ^Site, a: ^archive.Article) -> []^Name {
	out := make([dynamic]^Name)
	for n in sorted_names(s) {
		for m in n.mentions {
			if m.article == a {
				append(&out, n)
				break
			}
		}
	}
	return out[:]
}

// ---------------------------------------------------------------------------------------------
// Coverage: the share of a page inside any article box, on a 200×200 grid.

COVER_GRID :: 200

page_coverage :: proc(iss: ^Issue, page: int) -> f64 {
	boxes := make([dynamic]archive.Box, context.temp_allocator)
	for a in iss.articles do for bx in a.boxes do if bx.page == page do append(&boxes, bx)
	return boxes_coverage(boxes[:])
}

// Share of the page covered by the union of the boxes (all on one page), on a COVER_GRID grid.
boxes_coverage :: proc(boxes: []archive.Box) -> f64 {
	if len(boxes) == 0 do return 0
	cells := make([]bool, COVER_GRID * COVER_GRID, context.temp_allocator)
	for bx in boxes {
		x0 := clamp(int(bx.x * COVER_GRID), 0, COVER_GRID)
		y0 := clamp(int(bx.y * COVER_GRID), 0, COVER_GRID)
		x1 := clamp(int((bx.x + bx.w) * COVER_GRID + 0.5), 0, COVER_GRID)
		y1 := clamp(int((bx.y + bx.h) * COVER_GRID + 0.5), 0, COVER_GRID)
		for y in y0 ..< y1 do for x in x0 ..< x1 do cells[y * COVER_GRID + x] = true
	}
	n := 0
	for c in cells do if c do n += 1
	return f64(n) / f64(COVER_GRID * COVER_GRID)
}
