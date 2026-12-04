package generator

// jumps: lists every story still ending "Continued on Page N" (see TRANSCRIBING.md, "Jumps").
//
//   generator jumps [--date YYYY-MM-DD] [--paper <code>]
//
// One line per open jump: the article, the target page, whether that page's scan exists and how
// many articles already have a box on it. A jump is followed by merging the continuation into the
// article and removing its jump line, so a followed jump no longer appears here.
// Design: DESIGN.md, "Transcription benchmark", T3.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

Jump :: struct {
	article: string, // path under articles/
	line:    int, // line number in the file
	printed: string, // the page as printed: "Twenty-four", "8"
	page:    int, // 0 when the printed page cannot be read as a number
}

// Number words as printed in page jumps, one to ninety-nine ("Twenty-four", "Thirty-one", "8").
page_number :: proc(printed: string) -> int {
	s := strings.to_lower(strings.trim_space(printed), context.temp_allocator)
	if n, ok := parse_int(s); ok do return n
	ONES :: [?]string{"one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"}
	TENS :: [?]string{"twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"}
	ones := ONES
	tens := TENS
	word_value :: proc(w: string, ones, tens: []string) -> (int, bool) {
		for o, i in ones do if w == o do return i + 1, true
		for t, i in tens do if w == t do return (i + 2) * 10, true
		return 0, false
	}
	parts := strings.split(s, "-", context.temp_allocator)
	if len(parts) == 1 {
		v, _ := word_value(parts[0], ones[:], tens[:])
		return v
	}
	if len(parts) == 2 {
		t, tok := word_value(parts[0], ones[:], tens[:])
		o, ook := word_value(parts[1], ones[:], tens[:])
		if tok && ook && t >= 20 && t % 10 == 0 && o < 10 do return t + o
	}
	return 0
}

// The open jumps in one article body. first_line is the file line the body starts on.
find_jumps :: proc(rel, body: string, first_line: int) -> []Jump {
	out := make([dynamic]Jump)
	PREFIX :: "continued on page "
	for line, i in strings.split_lines(body, context.temp_allocator) {
		l := strings.trim(strings.trim_space(line), "*")
		low := strings.to_lower(l, context.temp_allocator)
		if !strings.has_prefix(low, PREFIX) do continue
		printed := l[len(PREFIX):]
		if c := strings.index_any(printed, ",."); c >= 0 do printed = printed[:c] // ", Column 3."
		append(&out, Jump{article = rel, line = first_line + i, printed = printed, page = page_number(printed)})
	}
	return out[:]
}

jumps_command :: proc(cfg: archive.Config, args: []string) -> bool {
	only_date := flag_value(args, "--date")
	only_paper := flag_value(args, "--paper")
	root := join_path(cfg.root, "articles")
	files := make([dynamic]string)
	walk_md(root, "", &files)
	slice.sort(files[:])

	// Pages that already have article boxes, per issue folder ("1929/10/07/nyt" -> page -> count).
	boxed := make(map[string]map[int]int)
	jumps := make([dynamic]Jump)
	unreadable := 0
	for rel in files {
		data, err := os.read_entire_file(join_path(root, rel), context.allocator)
		if err != nil do continue
		a, perr := archive.parse_article(rel, string(data))
		if perr != "" do continue
		dir := rel[:strings.last_index(rel, "/")]
		m := boxed[dir]
		seen := make(map[int]bool, context.temp_allocator)
		for bx in a.boxes do if !seen[bx.page] {
			m[bx.page] += 1
			seen[bx.page] = true
		}
		boxed[dir] = m
		if only_date != "" && a.date.raw != only_date do continue
		if only_paper != "" && a.code != only_paper do continue
		text := string(data)
		body_at := strings.index(text, a.body)
		first_line := strings.count(text[:max(body_at, 0)], "\n") + 1
		for j in find_jumps(rel, a.body, first_line) do append(&jumps, j)
	}

	missing := 0
	for j in jumps {
		parts := strings.split(j.article, "/", context.temp_allocator) // YYYY/MM/DD/code/slug.md
		dir := j.article[:strings.last_index(j.article, "/")]
		if j.page == 0 {
			fmt.printfln("articles/%s:%d: cannot read page \"%s\"", j.article, j.line, j.printed)
			unreadable += 1
			continue
		}
		stem := fmt.aprintf("%s-%s-%s_%s_p%02d", parts[0], parts[1], parts[2], parts[3], j.page)
		scan := "scan ok"
		if !os.exists(join_path(cfg.scans, fmt.aprintf("%s.pdf", stem))) {
			scan = "NO SCAN"
			missing += 1
		}
		on := boxed[dir][j.page]
		fmt.printfln("articles/%s:%d: page %d (%s), %s, %s on it", j.article, j.line, j.page, stem, scan, plural(on, "article", "articles"))
	}
	fmt.printfln("%s open, %d without a scan, %d unreadable", plural(len(jumps), "jump", "jumps"), missing, unreadable)
	return unreadable == 0
}
