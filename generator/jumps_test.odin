package generator

// Benchmark T3 (DESIGN.md, "Transcription benchmark"): `generator jumps`.
//   - printed page numbers are read ("Twenty-four" -> 24, "8" -> 8)
//   - every jump line in the real articles/ folder is found and has a readable page number

import "core:strings"
import "core:testing"

@(test)
test_page_number :: proc(t: ^testing.T) {
	testing.expect_value(t, page_number("Three"), 3)
	testing.expect_value(t, page_number("Twelve"), 12)
	testing.expect_value(t, page_number("Twenty"), 20)
	testing.expect_value(t, page_number("Twenty-four"), 24)
	testing.expect_value(t, page_number("Thirty-one"), 31)
	testing.expect_value(t, page_number("34"), 34)
	testing.expect_value(t, page_number("Twenty-twelve"), 0)
	testing.expect_value(t, page_number("Page"), 0)

	body := "Text.\n\n*Continued on Page Eight, Column 3.*\n\n*The \"Continued on Page\" line is not legible.*\n*Continued on page 34.*"
	js := find_jumps("x.md", body, 10)
	testing.expect_value(t, len(js), 2)
	if len(js) == 2 {
		testing.expect_value(t, js[0].page, 8)
		testing.expect_value(t, js[0].line, 12)
		testing.expect_value(t, js[1].page, 34)
	}
}

@(test)
test_repo_jumps_found :: proc(t: ^testing.T) {
	articles := load_repo_articles(t)
	for a in articles {
		// Every line that is only a jump (any case, in italics) must be found, with a page number.
		want := 0
		for line in strings.split_lines(a.body, context.temp_allocator) {
			l := strings.to_lower(strings.trim_space(line), context.temp_allocator)
			if strings.has_prefix(l, "*continued on page ") && strings.has_suffix(l, ".*") do want += 1
		}
		js := find_jumps(a.path, a.body, 1)
		testing.expectf(t, len(js) == want, "%s: %d jump lines, found %d", a.path, want, len(js))
		for j in js do testing.expectf(t, j.page > 0, "%s:%d: page \"%s\" not read", a.path, j.line, j.printed)
	}
}
