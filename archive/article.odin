package archive

// Articles: articles/YYYY/MM/DD/<paper>/<slug>.md
//
// The path gives date, paper and slug. The file starts with TOML frontmatter between
// "+++" lines, followed by the Markdown text:
//
//   +++
//   title          = "President Is Killed by Sniper in Texas"
//   byline         = "Associated Press"
//   summary        = "…"
//   tags           = ["Kennedy"]
//   page           = 1                        # used when there are no boxes
//   boxes          = [{page = 1, x = 0.1, y = 0.2, w = 0.3, h = 0.4}]   # fractions 0–1
//   kind           = "story"                  # story | table | ad | notice | weather | photo | other
//   status         = "corrected"              # ocr | corrected | proofread
//   transcribed_by = "human"                  # human | tesseract | claude-…
//   aliases        = ["/1963/11/22/president-killed/"]   # old URLs, redirected here
//   +++

import "core:fmt"
import "core:strings"

Box :: struct {
	page:       int,
	x, y, w, h: f64,
}

Article :: struct {
	path:           string, // relative to the articles folder
	date:           Date,
	code:           string,
	slug:           string,
	title:          string,
	byline:         string,
	summary:        string,
	tags:           []string,
	page:           int, // first page the article appears on
	boxes:          []Box,
	kind:           string, // one of KINDS; "story" when left out
	status:         string,
	transcribed_by: string,
	aliases:        []string, // old URLs that should redirect here
	body:           string, // Markdown
}

STATUSES :: [3]string{"ocr", "corrected", "proofread"}
KINDS :: [7]string{"story", "table", "ad", "notice", "weather", "photo", "other"}

slug_valid :: proc(slug: string) -> bool {
	return code_valid(slug)
}

// rel is "YYYY/MM/DD/<paper>/<slug>.md".
parse_article :: proc(rel, text: string, allocator := context.allocator) -> (a: Article, err: string) {
	context.allocator = allocator
	a.path = rel
	parts := strings.split(rel, "/")
	if len(parts) != 5 || !strings.has_suffix(parts[4], ".md") {
		return a, "path must be YYYY/MM/DD/<paper>/<slug>.md"
	}
	d, ok := parse_date_prefix(fmt.aprintf("%s-%s-%s", parts[0], parts[1], parts[2]))
	if !ok || !date_valid(d) do return a, "folder names are not a valid date"
	a.date = d
	a.code = parts[3]
	a.slug = parts[4][:len(parts[4]) - 3]
	if !code_valid(a.code) do return a, fmt.aprintf("invalid paper code %q", a.code)
	if !slug_valid(a.slug) do return a, fmt.aprintf("invalid slug %q (use lower-case letters, digits and '-')", a.slug)

	src := strings.trim_prefix(text, "\xef\xbb\xbf")
	if !strings.has_prefix(src, "+++") do return a, "missing +++ frontmatter"
	rest := src[3:]
	end := strings.index(rest, "\n+++")
	if end < 0 do return a, "frontmatter is not closed with +++"
	front := rest[:end]
	body := rest[end + 4:]
	if nl := strings.index_byte(body, '\n'); nl >= 0 do body = body[nl + 1:]
	a.body = strings.trim_space(body)

	t, perr := toml_parse(front)
	if e, has := perr.?; has do return a, fmt.aprintf("frontmatter line %d: %s", e.line, e.message)

	a.title = toml_string(t, "title")
	if a.title == "" do return a, "title is required"
	a.byline = toml_string(t, "byline")
	a.summary = toml_string(t, "summary")
	a.status = toml_string(t, "status", "ocr")
	a.transcribed_by = toml_string(t, "transcribed_by")
	a.kind = toml_string(t, "kind", "story")
	valid_kind := false
	for k in KINDS do if a.kind == k do valid_kind = true
	if !valid_kind do return a, fmt.aprintf("kind must be story, table, ad, notice, weather, photo or other, not %q", a.kind)
	valid_status := false
	for s in STATUSES do if a.status == s do valid_status = true
	if !valid_status do return a, fmt.aprintf("status must be ocr, corrected or proofread, not %q", a.status)

	if v, has := toml_get(t, "tags"); has {
		if arr, is := v.([]Value); is {
			tags := make([dynamic]string)
			for item in arr do if s, sok := item.(string); sok do append(&tags, s)
			a.tags = tags[:]
		}
	}
	if v, has := toml_get(t, "aliases"); has {
		if arr, is := v.([]Value); is {
			al := make([dynamic]string)
			for item in arr do if s, sok := item.(string); sok && strings.has_prefix(s, "/") do append(&al, s)
			a.aliases = al[:]
		}
	}
	if v, has := toml_get(t, "boxes"); has {
		arr, is := v.([]Value)
		if !is do return a, "boxes must be an array of tables"
		boxes := make([dynamic]Box)
		for item in arr {
			bt, bok := item.(^Table)
			if !bok do return a, "each box must be {page, x, y, w, h}"
			bx := Box {
				page = int(toml_int(bt, "page")),
				x    = toml_number(bt, "x"),
				y    = toml_number(bt, "y"),
				w    = toml_number(bt, "w"),
				h    = toml_number(bt, "h"),
			}
			if bx.page <= 0 || bx.w <= 0 || bx.h <= 0 || bx.x < 0 || bx.y < 0 || bx.x + bx.w > 1.0001 || bx.y + bx.h > 1.0001 {
				return a, "box values must be fractions of the page between 0 and 1, with a page number"
			}
			append(&boxes, bx)
		}
		a.boxes = boxes[:]
	}
	a.page = int(toml_int(t, "page"))
	if len(a.boxes) > 0 do a.page = a.boxes[0].page
	if a.page <= 0 do return a, "give page = N or at least one box"
	return a, ""
}

toml_number :: proc(t: ^Table, key: string) -> f64 {
	v, ok := toml_key(t, key)
	if !ok do return 0
	#partial switch x in v {
	case f64:
		return x
	case i64:
		return f64(x)
	}
	return 0
}
