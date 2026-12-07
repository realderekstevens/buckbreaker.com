package generator

// Parts of `build` that are not HTML:
//   build/site/api/v1/...     static JSON for the phone app and other readers

import "core:fmt"
import "core:os"
import "core:strings"

import "../archive"

// ---------------------------------------------------------------------------------------------
// JSON API (version 1). Hand-written JSON keeps the format explicit:
//
//   /api/v1/papers.json            [{code, name, kind, place, issues}]
//   /api/v1/days.json              [{date, issues: [{paper, pages}]}]
//   /api/v1/YYYY/MM/DD.json        {date, issues: [{paper, name, pages: [...], articles: [...]}]}

write_api :: proc(s: ^Site) -> bool {
	root := join_path(s.cfg.out, "api", "v1")
	ensure_dir(root) or_return

	b := strings.builder_make()
	fmt.sbprint(&b, `{"version":1,"papers":[`)
	for p, i in papers_with_issues(s) {
		if i > 0 do fmt.sbprint(&b, ",")
		fmt.sbprintf(&b, `{{"code":%s,"name":%s,"kind":%s,"place":%s,"issues":%d}}`, json_str(p.code), json_str(p.name), json_str(p.kind), json_str(p.place), len(p.issues))
	}
	fmt.sbprintln(&b, "]}")
	write_text(join_path(root, "papers.json"), strings.to_string(b)) or_return

	db := strings.builder_make()
	fmt.sbprint(&db, `{"version":1,"days":[`)
	for d, i in s.days {
		if i > 0 do fmt.sbprint(&db, ",")
		fmt.sbprintf(&db, `{{"date":"%s","issues":[`, d.date.raw)
		for iss, j in d.issues {
			if j > 0 do fmt.sbprint(&db, ",")
			fmt.sbprintf(&db, `{{"paper":%s,"pages":%d,"articles":%d}}`, json_str(iss.code), len(iss.pages), len(iss.articles))
		}
		fmt.sbprint(&db, "]}")
	}
	fmt.sbprintln(&db, "]}")
	write_text(join_path(root, "days.json"), strings.to_string(db)) or_return

	for d in s.days do write_api_day(s, root, d) or_return
	return true
}

write_api_day :: proc(s: ^Site, root: string, d: ^Day) -> bool {
	b := strings.builder_make()
	fmt.sbprintf(&b, `{{"version":1,"date":"%s","issues":[`, d.date.raw)
	for iss, i in d.issues {
		if i > 0 do fmt.sbprint(&b, ",")
		fmt.sbprintf(&b, `{{"paper":%s,"name":%s,"url":%s,"pages":[`, json_str(iss.code), json_str(paper_name(s, iss.code)), json_str(issue_url(iss)))
		for p, j in iss.pages {
			if j > 0 do fmt.sbprint(&b, ",")
			ocr := publish_image(s, p.stem, "ocr.txt")
			fmt.sbprintf(&b, `{{"page":%d,"url":%s,"thumb":%s,"reading":%s,"full":%s,"ocr":%s}}`, p.page, json_str(page_url(iss, p.page)), json_str(publish_image(s, p.stem, "t300.webp")), json_str(publish_image(s, p.stem, "r1600.webp")), json_str(publish_image(s, p.stem, "full.jpg")), json_str(ocr))
		}
		fmt.sbprint(&b, `],"articles":[`)
		for a, j in iss.articles {
			if j > 0 do fmt.sbprint(&b, ",")
			fmt.sbprintf(&b, `{{"slug":%s,"url":%s,"title":%s,"byline":%s,"summary":%s,"page":%d,"status":%s,"transcribed_by":%s,"boxes":[`, json_str(a.slug), json_str(article_url(iss, a)), json_str(a.title), json_str(a.byline), json_str(a.summary), a.page, json_str(a.status), json_str(a.transcribed_by))
			for bx, k in a.boxes {
				if k > 0 do fmt.sbprint(&b, ",")
				fmt.sbprintf(&b, `{{"page":%d,"x":%.4f,"y":%.4f,"w":%.4f,"h":%.4f}}`, bx.page, bx.x, bx.y, bx.w, bx.h)
			}
			fmt.sbprintf(&b, `],"tags":[`)
			for t, k in a.tags {
				if k > 0 do fmt.sbprint(&b, ",")
				fmt.sbprint(&b, json_str(t))
			}
			fmt.sbprintf(&b, `],"markdown":%s}}`, json_str(a.body))
		}
		fmt.sbprint(&b, "]}")
	}
	fmt.sbprintln(&b, "]}")
	dir := join_path(root, fmt.aprintf("%04d", d.date.year), fmt.aprintf("%02d", d.date.month))
	ensure_dir(dir) or_return
	return write_text(join_path(dir, fmt.aprintf("%02d.json", d.date.day)), strings.to_string(b))
}

_ :: os
