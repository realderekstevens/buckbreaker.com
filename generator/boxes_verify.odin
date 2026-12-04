package generator

// Part of `generator verify`: checks the article boxes of every page the given articles are on.
//
//   overlap    two boxes on one page share more than BOX_OVERLAP_MAX of the smaller box's area
//              (a box drawn too long runs into the item below it, and coverage is overstated)
//   coverage   one line per page: share of the page covered by boxes, and the number of articles
//
// All articles in the same issue folder are read, so checking one file still compares it with
// its neighbours on the page. Design: DESIGN.md, "Transcription benchmark", T2.

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

import "../archive"

BOX_OVERLAP_MAX :: 0.10

Page_Box :: struct {
	article: string, // path under articles/
	box:     archive.Box,
	index:   int, // which of the article's boxes, from 1
}

Box_Overlap :: struct {
	a, b:  Page_Box,
	share: f64, // overlap area / smaller box area
}

// Overlap area of two boxes as a share of the smaller one's area.
box_overlap_share :: proc(a, b: archive.Box) -> f64 {
	if a.page != b.page do return 0
	w := min(a.x + a.w, b.x + b.w) - max(a.x, b.x)
	h := min(a.y + a.h, b.y + b.h) - max(a.y, b.y)
	if w <= 0 || h <= 0 do return 0
	smaller := min(a.w * a.h, b.w * b.h)
	if smaller <= 0 do return 0
	return w * h / smaller
}

// Pairs of boxes of different articles on one page that overlap by more than BOX_OVERLAP_MAX.
// An article's own boxes may overlap (blocks of a skewed table): coverage counts their union.
page_overlaps :: proc(boxes: []Page_Box) -> []Box_Overlap {
	out := make([dynamic]Box_Overlap)
	for i in 0 ..< len(boxes) do for j in i + 1 ..< len(boxes) {
		if boxes[i].article == boxes[j].article do continue
		s := box_overlap_share(boxes[i].box, boxes[j].box)
		if s > BOX_OVERLAP_MAX do append(&out, Box_Overlap{boxes[i], boxes[j], s})
	}
	return out[:]
}

// Checks the pages of the issue folders that hold `files` (paths under articles/).
// Prints overlaps and per-page coverage; returns the number of overlaps.
verify_boxes :: proc(root: string, files: []string) -> (problems: int) {
	dirs := make([dynamic]string)
	for rel in files {
		d := filepath.dir(rel)
		if !slice.contains(dirs[:], d) do append(&dirs, d)
	}
	slice.sort(dirs[:])
	for dir in dirs {
		infos, err := os.read_all_directory_by_path(join_path(root, dir), context.allocator)
		if err != nil do continue
		by_page := make(map[int][dynamic]Page_Box)
		articles := make(map[int]int)
		for info in infos {
			if !strings.has_suffix(info.name, ".md") do continue
			rel := fmt.aprintf("%s/%s", dir, info.name)
			data, rerr := os.read_entire_file(join_path(root, rel), context.allocator)
			if rerr != nil do continue
			a, perr := archive.parse_article(rel, string(data))
			if perr != "" do continue // reported by the table check
			seen := make(map[int]bool, context.temp_allocator)
			for bx, i in a.boxes {
				list := by_page[bx.page]
				append(&list, Page_Box{article = rel, box = bx, index = i + 1})
				by_page[bx.page] = list
				if !seen[bx.page] do articles[bx.page] += 1
				seen[bx.page] = true
			}
		}
		pages := make([dynamic]int)
		for p in by_page do append(&pages, p)
		slice.sort(pages[:])
		for p in pages {
			list := by_page[p]
			for o in page_overlaps(list[:]) {
				fmt.printfln("articles/%s: box %d overlaps articles/%s box %d on page %d by %d%% of the smaller box",
					o.a.article, o.a.index, o.b.article, o.b.index, p, int(o.share * 100 + 0.5))
				problems += 1
			}
			boxes := make([dynamic]archive.Box, context.temp_allocator)
			for pb in list do append(&boxes, pb.box)
			fmt.printfln("articles/%s page %d: %d%% covered by %s", dir, p, int(boxes_coverage(boxes[:]) * 100 + 0.5), plural(articles[p], "article", "articles"))
		}
	}
	return
}
