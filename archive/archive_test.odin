package archive

import "core:strings"
import "core:testing"

@(test)
test_parse_original :: proc(t: ^testing.T) {
	o := parse_original("1929-10-28-01.pdf")
	testing.expect_value(t, o.kind, Original_Kind.Page)
	testing.expect_value(t, o.tag, "")
	testing.expect_value(t, o.page, 1)
	testing.expect_value(t, o.date.day, 28)

	o = parse_original("1929-10-28-nyt-10.pdf")
	testing.expect_value(t, o.kind, Original_Kind.Page)
	testing.expect_value(t, o.tag, "nyt")
	testing.expect_value(t, o.page, 10)

	o = parse_original("1929-10-28-american-dyestuff-reporter-3.pdf")
	testing.expect_value(t, o.tag, "american-dyestuff-reporter")
	testing.expect_value(t, o.page, 3)

	o = parse_original("1929-10-28-irish_times.pdf")
	testing.expect_value(t, o.kind, Original_Kind.Issue)
	testing.expect_value(t, o.tag, "irish_times")

	testing.expect_value(t, parse_original("1929-10-lindsay-daily-post").kind, Original_Kind.Odd)
	testing.expect_value(t, parse_original("chicago-daily-tribune_1929-10-01.pdf").kind, Original_Kind.Odd)
	testing.expect_value(t, parse_original("place_.pdf_files_here.md").kind, Original_Kind.Odd)
}

@(test)
test_codes_and_names :: proc(t: ^testing.T) {
	testing.expect_value(t, default_code("irish_times", context.temp_allocator), "irish-times")
	testing.expect_value(t, default_code("sim_classical-world", context.temp_allocator), "classical-world")
	testing.expect(t, code_valid("los-angeles-times"))
	testing.expect(t, !code_valid("Irish_Times"))

	d := Date{year = 1929, month = 10, day = 28}
	testing.expect_value(t, page_name(d, "nyt", 3, context.temp_allocator), "1929-10-28_nyt_p03.pdf")
	testing.expect_value(t, page_name(d, "lat", 120, context.temp_allocator), "1929-10-28_lat_p120.pdf")
	testing.expect_value(t, issue_name(d, "nyt", context.temp_allocator), "1929-10-28_nyt.pdf")

	s, ok := parse_page_name("1929-10-28_los-angeles-times_p120.pdf")
	testing.expect(t, ok)
	testing.expect_value(t, s.code, "los-angeles-times")
	testing.expect_value(t, s.page, 120)
	testing.expect_value(t, s.stem, "1929-10-28_los-angeles-times_p120")
	_, ok = parse_page_name("1929-10-28_nyt.pdf")
	testing.expect(t, !ok)
}

@(test)
test_dates :: proc(t: ^testing.T) {
	testing.expect(t, date_valid({year = 1929, month = 10, day = 31}))
	testing.expect(t, !date_valid({year = 1923, month = 11, day = 31}))
	testing.expect(t, date_valid({year = 1928, month = 2, day = 29}))
	testing.expect(t, !date_valid({year = 1929, month = 2, day = 29}))
	testing.expect(t, !date_valid({year = 1900, month = 2, day = 29}))
}

@(test)
test_toml :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	src := `
# comment
approved = false
jobs = 8

[paths]
originals = "~/newsarchive-data/originals" # trailing comment

[untagged]
"1929-10-28" = "wsj"

[odd]
"chicago-daily-tribune_1929-10-01.pdf" = {date = "1929-10-01", paper = "chicago-daily-tribune"}

[papers.nyt]
name = 'The New York Times'
kind = "newspaper"

[[box]]
page = 1
x = 0.25
[[box]]
page = 12

[article]
date = 1963-11-22T13:00:00-06:00
tags = [
  "1963",
  "Kennedy",   # comment inside array
]
summary = """
Line one
Line "two"é"""
`
	root, err := toml_parse(src)
	if e, has := err.?; has {
		testing.fail_now(t, e.message)
	}
	testing.expect_value(t, toml_bool(root, "approved", true), false)
	testing.expect_value(t, toml_int(root, "jobs"), 8)
	testing.expect_value(t, toml_string(root, "paths.originals"), "~/newsarchive-data/originals")
	testing.expect_value(t, toml_string(toml_table(root, "untagged"), "1929-10-28"), "wsj")
	odd := toml_table(root, "odd")
	entry_v, found := toml_key(odd, "chicago-daily-tribune_1929-10-01.pdf")
	testing.expect(t, found)
	entry := entry_v.(^Table)
	testing.expect_value(t, toml_string(entry, "paper"), "chicago-daily-tribune")
	testing.expect_value(t, toml_string(root, "papers.nyt.name"), "The New York Times")

	boxes := root["box"].([]Value)
	testing.expect_value(t, len(boxes), 2)
	testing.expect_value(t, boxes[0].(^Table)["x"].(f64), 0.25)
	testing.expect_value(t, boxes[1].(^Table)["page"].(i64), 12)

	d := toml_table(root, "article")["date"].(Date)
	testing.expect_value(t, d.year, 1963)
	testing.expect_value(t, d.day, 22)
	testing.expect_value(t, d.raw, "1963-11-22T13:00:00-06:00")
	tags := toml_table(root, "article")["tags"].([]Value)
	testing.expect_value(t, len(tags), 2)
	testing.expect_value(t, toml_string(root, "article.summary"), "Line one\nLine \"two\"é")

	_, bad := toml_parse("a = 1\na = 2\n")
	testing.expect(t, bad != nil)
}

@(test)
test_markdown :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	html := markdown_to_html("# Head\n\nOne *em* and **strong** <b>x</b>\nsecond line\n\n- a\n- b\n\n| Stock | Close |\n|---|--:|\n| U.S. Steel | 204 |\n\n> quoted\n\n[link](https://x.org) [bad](javascript:alert(1))")
	testing.expect(t, strings.contains(html, "<h1>Head</h1>"))
	testing.expect(t, strings.contains(html, "<p>One <em>em</em> and <strong>strong</strong> &lt;b&gt;x&lt;/b&gt;\nsecond line</p>"))
	testing.expect(t, strings.contains(html, "<ul>\n<li>a</li>\n<li>b</li>\n</ul>"))
	testing.expect(t, strings.contains(html, `<th style="text-align:right">Close</th>`))
	testing.expect(t, strings.contains(html, `<td>U.S. Steel</td><td style="text-align:right">204</td>`))
	testing.expect(t, strings.contains(html, "<blockquote>\n<p>quoted</p>\n</blockquote>"))
	testing.expect(t, strings.contains(html, `<a href="https://x.org">link</a>`))
	testing.expect(t, !strings.contains(html, "javascript"))
	testing.expect(t, strings.contains(markdown_to_html("snake_case_word"), "snake_case_word"))
}

@(test)
test_article :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	src := "+++\ntitle = \"President Is Killed\"\nbyline = \"AP\"\npage = 1\nstatus = \"corrected\"\nboxes = [{page = 1, x = 0.1, y = 0.2, w = 0.3, h = 0.4}, {page = 12, x = 0, y = 0, w = 0.5, h = 0.5}]\n+++\n\nDALLAS, Nov. 22 (AP).\n"
	a, err := parse_article("1963/11/22/star/president-killed.md", src)
	testing.expect_value(t, err, "")
	testing.expect_value(t, a.code, "star")
	testing.expect_value(t, a.slug, "president-killed")
	testing.expect_value(t, a.date.day, 22)
	testing.expect_value(t, len(a.boxes), 2)
	testing.expect_value(t, a.boxes[1].page, 12)
	testing.expect_value(t, a.body, "DALLAS, Nov. 22 (AP).")
	testing.expect_value(t, a.kind, "story") // default

	_, err = parse_article("1963/11/31/star/x.md", src)
	testing.expect(t, err != "")
	_, err = parse_article("1963/11/22/star/Bad_Slug.md", src)
	testing.expect(t, err != "")
	_, err = parse_article("1963/11/22/star/x.md", "+++\ntitle = \"x\"\nstatus = \"done\"\npage = 1\n+++\n")
	testing.expect(t, err != "")
	a, err = parse_article("1963/11/22/star/x.md", "+++\ntitle = \"x\"\nkind = \"table\"\npage = 1\n+++\n")
	testing.expect_value(t, err, "")
	testing.expect_value(t, a.kind, "table")
	_, err = parse_article("1963/11/22/star/x.md", "+++\ntitle = \"x\"\nkind = \"advert\"\npage = 1\n+++\n")
	testing.expect(t, err != "")
}

@(test)
test_offline_years :: proc(t: ^testing.T) {
	r := []string{"1851-1865", "1900"}
	testing.expect(t, is_offline(r, "1851-01-01"))
	testing.expect(t, is_offline(r, "1865-08-31"))
	testing.expect(t, is_offline(r, "1900-01-01"))
	testing.expect(t, !is_offline(r, "1866-01-01"))
	testing.expect(t, !is_offline(r, "1912-04-16"))
	testing.expect(t, !is_offline({}, "1865-08-31"))
	_, _, ok := year_range("1865-1851")
	testing.expect(t, !ok)
}
