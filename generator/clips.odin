package generator

// Article clips: every article box cropped from its page's full-size scan, shown beside the
// transcription. Cached in cache/pages/<stem>/clips/<x>-<y>-<w>-<h>.webp (the name is the box, so a
// moved box gets a new clip) and published with the page's other images under /img/<stem>/clips/.
// One ImageMagick run per page makes all of that page's missing clips, so the scan is decoded once.

import "core:fmt"
import "core:os"
import "core:strings"

import "../archive"

CLIP_WIDTH :: 640 // px; narrower boxes (a single column is ~600 px) keep their full resolution
// A clip is cut with this margin around its box (fractions of the page): boxes are drawn tight to
// the column rules, and on a page that leans they are the upright box inside the tilted column, so
// without it the clip loses the ends of the widest lines.
CLIP_PAD_X :: 0.008
CLIP_PAD_Y :: 0.003

clip_file :: proc(bx: archive.Box) -> string {
	return fmt.aprintf("clips/m%.0f-%.3f-%.3f-%.3f-%.3f.webp", CLIP_PAD_X * 1000, bx.x, bx.y, bx.w, bx.h)
}

// Makes the clips that are not cached yet. Pages without a full.jpg are skipped (no clip, the
// article page falls back to the page thumbnail).
make_clips :: proc(s: ^Site) -> bool {
	made := 0
	for d in s.days do for iss in d.issues do for p in iss.pages {
		src := join_path(s.cfg.cache, "pages", p.stem, "full.jpg")
		if !os.exists(src) do continue
		dir := join_path(s.cfg.cache, "pages", p.stem)
		need := make([dynamic]archive.Box, context.temp_allocator)
		seen := make(map[string]bool, context.temp_allocator)
		for a in iss.articles do for bx in a.boxes {
			if bx.page != p.page do continue
			f := clip_file(bx)
			if seen[f] || os.exists(join_path(dir, f)) do continue
			seen[f] = true
			append(&need, bx)
		}
		if len(need) == 0 do continue
		pw, ph := image_size(src) or_continue
		ensure_dir(join_path(dir, "clips")) or_return
		cmd := make([dynamic]string, context.temp_allocator)
		append(&cmd, "magick", src)
		for bx in need {
			x0 := clamp(int((bx.x - CLIP_PAD_X) * f64(pw)), 0, pw - 1)
			y0 := clamp(int((bx.y - CLIP_PAD_Y) * f64(ph)), 0, ph - 1)
			w := clamp(int((bx.w + 2 * CLIP_PAD_X) * f64(pw) + 0.5), 1, pw - x0)
			h := clamp(int((bx.h + 2 * CLIP_PAD_Y) * f64(ph) + 0.5), 1, ph - y0)
			geom := fmt.aprintf("%dx%d+%d+%d", w, h, x0, y0)
			append(&cmd, "(", "+clone", "-crop", geom, "+repage", "-resize", fmt.aprintf("%dx>", CLIP_WIDTH), "-quality", "70", "-write", join_path(dir, clip_file(bx)), "+delete", ")")
		}
		append(&cmd, "null:")
		if _, ok := run_capture(cmd[:]); !ok {
			fmt.eprintfln("cannot make clips for %s", p.stem)
			return false
		}
		made += len(need)
	}
	if made > 0 do fmt.printfln("made %d article clips", made)
	return true
}

// The "Original" panel: the article's clips, page by page in reading order. Returns false (and
// writes nothing) when none of its boxes has a clip.
write_clips :: proc(s: ^Site, b: ^strings.Builder, iss: ^Issue, a: ^archive.Article) -> bool {
	Clip :: struct {
		page: int,
		url:  string,
	}
	clips := make([dynamic]Clip, context.temp_allocator)
	for bx in a.boxes {
		stem := ""
		for p in iss.pages do if p.page == bx.page do stem = p.stem
		if stem == "" do continue
		if url := publish_image(s, stem, clip_file(bx)); url != "" do append(&clips, Clip{bx.page, url})
	}
	if len(clips) == 0 do return false
	name := paper_name(s, iss.code)
	fmt.sbprintln(b, `<div class="panel"><h2>Original</h2><div class="clips">`)
	for c, i in clips {
		if i == 0 || clips[i - 1].page != c.page {
			fmt.sbprintfln(b, `<p class="clip-page"><a href="%s">Page %d</a></p>`, page_url(iss, c.page), c.page)
		}
		fmt.sbprintfln(b, `<a class="clip" href="%s"><img src="%s" alt="%s, %s, page %d: part of the scan with this article" loading="lazy"></a>`, page_url(iss, c.page), c.url, esc(name), short_date(iss.date), c.page)
	}
	fmt.sbprintln(b, `</div></div>`)
	return true
}
