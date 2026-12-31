package generator

// Search: the box in the header sends ?q= to /search/, where site.js looks the words up in
// /search.json: article titles and summaries, names with their printed spellings, securities, and
// the days with papers. The machine text of the pages is not in it.
//
//   {"papers":{code: name}, "days":["YYYY-MM-DD",…],
//    "names":[[title, url, spellings]], "articles":[[title, url, summary, date, code]]}

import "core:fmt"
import "core:slice"
import "core:strings"

SEARCH_BOX :: `<form class="search" action="/search/" role="search"><input type="search" name="q" placeholder="Search the archive" aria-label="Search the archive"><button type="submit">Search</button></form>`

write_search :: proc(s: ^Site) -> bool {
	b := strings.builder_make()
	open_page(s, &b, {title = "Search", url = "/search/", description = "Search the archive's headlines, names, companies and dates.", noindex = true}) // empty until someone types: search engines call it a soft 404
	fmt.sbprintln(&b, `<h1>Search</h1>`)
	fmt.sbprintln(&b, `<p class="lede" id="search-note">Type a name, a company or a date, like <a href="/search/?q=Hershey">Hershey</a> or <a href="/search/?q=October+29%2C+1929">October 29, 1929</a>.</p>`)
	fmt.sbprintln(&b, `<noscript><p class="note">Search needs JavaScript. Without it, try the <a href="/names/">list of names</a> or <a href="/#dates">browse by date</a>.</p></noscript>`)
	fmt.sbprintln(&b, `<div id="search-results"></div>`)
	close_page(s, &b)
	emit(s, "/search/", &b) or_return

	j := strings.builder_make()
	fmt.sbprint(&j, `{"papers":{`)
	for p, i in papers_with_issues(s) do fmt.sbprintf(&j, "%s%s:%s", "," if i > 0 else "", json_str(p.code), json_str(p.name))
	fmt.sbprint(&j, `},"days":[`)
	for d, i in s.days do fmt.sbprintf(&j, `%s"%s"`, "," if i > 0 else "", d.date.raw)
	fmt.sbprint(&j, `],"names":[`)
	n := 0
	for name in sorted_names(s) {
		fmt.sbprintf(&j, "%s[%s,%s,%s]", "," if n > 0 else "", json_str(name.name), json_str(name_url(name)), json_str(strings.join(name.printed, ", ")))
		n += 1
	}
	ids := make([dynamic]string)
	for id in s.securities.by_id do append(&ids, id)
	slice.sort(ids[:])
	for id in ids {
		sec := s.securities.by_id[id]
		fmt.sbprintf(&j, "%s[%s,%s,%s]", "," if n > 0 else "", json_str(fmt.aprintf("%s, %s: stock prices", sec.name, sec.class) if sec.class != "" else fmt.aprintf("%s: stock prices", sec.name)), json_str(security_url(id)), json_str(strings.join(sec.printed, ", ")))
		n += 1
	}
	fmt.sbprint(&j, `],"articles":[`)
	n = 0
	for d in s.days do for iss in d.issues do for a in iss.articles {
		fmt.sbprintf(&j, "%s[%s,%s,%s,%s,%s]", "," if n > 0 else "", json_str(a.title), json_str(article_url(iss, a)), json_str(a.summary), json_str(d.date.raw), json_str(iss.code))
		n += 1
	}
	fmt.sbprintln(&j, "]}")
	return write_text(join_path(s.cfg.out, "search.json"), strings.to_string(j))
}
