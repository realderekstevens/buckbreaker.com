package generator

// Benchmark T2 (DESIGN.md, "Transcription benchmark"): the box check.
//   - overlap shares and coverage on hand-made boxes
//   - no two articles' boxes on any page of the real articles/ folder overlap by more than 10%

import "core:fmt"
import "core:testing"

import "../archive"

@(test)
test_box_overlap_share :: proc(t: ^testing.T) {
	a := archive.Box{page = 1, x = 0.0, y = 0.0, w = 0.2, h = 0.2}
	inside := archive.Box{page = 1, x = 0.05, y = 0.05, w = 0.1, h = 0.1}
	half := archive.Box{page = 1, x = 0.1, y = 0.0, w = 0.2, h = 0.2}
	touching := archive.Box{page = 1, x = 0.2, y = 0.0, w = 0.2, h = 0.2}
	other_page := archive.Box{page = 2, x = 0.0, y = 0.0, w = 0.2, h = 0.2}
	near :: proc(x, y: f64) -> bool {return abs(x - y) < 1e-9}
	testing.expect(t, near(box_overlap_share(a, inside), 1.0), "a box inside another overlaps by 100% of the smaller")
	testing.expect(t, near(box_overlap_share(a, half), 0.5), "boxes sharing half their width overlap by 50%")
	testing.expect(t, near(box_overlap_share(a, touching), 0), "boxes that only touch do not overlap")
	testing.expect(t, near(box_overlap_share(a, other_page), 0), "boxes on different pages do not overlap")

	// An article's own boxes are not compared with each other.
	apart := archive.Box{page = 1, x = 0.5, y = 0.5, w = 0.2, h = 0.2}
	list := []Page_Box{{article = "x.md", box = a, index = 1}, {article = "x.md", box = half, index = 2}, {article = "y.md", box = apart, index = 1}}
	testing.expect_value(t, len(page_overlaps(list)), 0)
	list2 := []Page_Box{{article = "x.md", box = a, index = 1}, {article = "y.md", box = half, index = 1}}
	testing.expect_value(t, len(page_overlaps(list2)), 1)

	testing.expect(t, near(boxes_coverage([]archive.Box{a, half}), 0.3 * 0.2), "coverage counts the union once")
}

@(test)
test_repo_boxes_do_not_overlap :: proc(t: ^testing.T) {
	articles := load_repo_articles(t)
	pages := make(map[string][dynamic]Page_Box)
	for a in articles {
		for bx, i in a.boxes {
			key := fmt.aprintf("%04d-%02d-%02d %s p%d", a.date.year, a.date.month, a.date.day, a.code, bx.page)
			list := pages[key]
			append(&list, Page_Box{article = a.path, box = bx, index = i + 1})
			pages[key] = list
		}
	}
	for key, list in pages {
		for o in page_overlaps(list[:]) {
			testing.expectf(t, false,"%s: %s box %d overlaps %s box %d by %d%%", key, o.a.article, o.a.index, o.b.article, o.b.index, int(o.share * 100 + 0.5))
		}
	}
}
