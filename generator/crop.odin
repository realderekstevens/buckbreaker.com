package generator

// crop: cuts readable pieces out of a page's full.jpg for transcription (see TRANSCRIBING.md).
//
//   generator crop <page> --overview             1000 px wide view with a 5% grid, for drawing boxes
//   generator crop <page> --plan [--from Y]      the tiles a whole page needs (every column, the
//                                                weather ear), with the commands and the total
//   generator crop <page> --column N             column N (1-8, NYT news layout) in tall tiles;
//                                                --from Y / --to Y limit it (default 0.04 to 1);
//                                                --column A-B cuts columns A to B as one wide
//                                                strip (a banner, a two-column measure)
//   generator crop <page> --weather              the front-page weather ear, enlarged, in one tile
//   generator crop <page> --box x,y,w,h          that box (fractions 0–1) at full resolution,
//                                                in overlapping tiles no larger than --tile WxH
//   generator crop <page> --to-scan x,y,w,h      a box read off the crops, as a box on the scan;
//                                                with --snap its sides go to the nearest gutters
//   generator crop <page> --to-scan A-B,Y0,Y1    the article box for columns A to B (or N) from
//                                                Y0 to Y1, sides on the gutters
//   generator crop <page> --tally [--reset]      tiles and megapixels cut for this page so far
//   options: --tile 1200x640 (default; 640x1560 with --column)  --zoom 2 (enlarge each tile)
//            --skew DEG or COLS,LINES (default: measured once and kept in skew.txt; 0 = as scanned;
//            COLS,LINES for a sheared page whose columns and lines lean by different angles)
//            --out <folder> (default ~/newsarchive-data/crops)
//
// Every crop is cut from the page turned upright (the skew taken out), so columns are straight
// and a column crop never clips letters. All fractions given and printed refer to that upright
// page; each tile also prints its box on the scan, which is what article boxes use.
//
// <page> is a page name such as 1929-10-28_nyt_p32. Prints the path of every file written.

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

import "../archive"

CROP_OVERLAP :: 60 // pixels shared by neighbouring tiles (a line and a half), so no line is cut unseen
TILE_PIXELS :: 1_150_000 // what a model reads at full size; wide strips get shorter tiles to stay under it
WEATHER_EAR :: [4]f64{0.780, 0.045, 0.150, 0.050} // NYT front page, 1929, on the upright page
FRONT_NEWS_TOP :: 0.095 // below the front-page masthead and ears

// Where the nine gutters of the NYT news layout (front and news pages, 1929) usually are, as
// fractions of the page width: left of column 1, between each pair, right of column 8. Each page's
// own gutters are found near these (find_gutters) and kept in columns.txt.
COLUMN_GUTTERS :: [9]f64{0.030, 0.146, 0.261, 0.376, 0.491, 0.606, 0.721, 0.838, 0.957}
COLUMN_REACH :: 0.015 // how far from the usual place a gutter is looked for
COLUMN_PAD :: 0.002 // added either side of a column, so a letter on the rule is not cut
COLUMN_TILE :: [2]int{640, 1560} // one column wide; tall, but under the ~1568 px a model reads at full size

crop_page :: proc(cfg: archive.Config, args: []string) -> bool {
	if len(args) == 0 || strings.has_prefix(args[0], "--") {
		fmt.eprintln("usage: generator crop <page> --overview | --plan | --column N|A-B | --weather | --box x,y,w,h | --to-scan x,y,w,h|A-B,Y0,Y1 | --tally [options]")
		return false
	}
	stem := strings.trim_suffix(args[0], ".pdf")
	src := join_path(cfg.cache, "pages", stem, "full.jpg")
	if !os.exists(src) {
		fmt.eprintfln("no image for %s (looked for %s)", stem, src)
		return false
	}
	out := flag_value(args, "--out")
	if out == "" do out = join_path(archive.expand_home("~/newsarchive-data"), "crops")
	out = join_path(out, stem)
	ensure_dir(out) or_return

	if has_flag(args, "--tally") do return print_tally(out, has_flag(args, "--reset"))

	pw, ph, iok := image_size(src)
	if !iok do return false
	sk := page_skew(src, out, flag_value(args, "--skew")) or_return

	img := straight_image(src, out, sk) or_return

	if b := flag_value(args, "--to-scan"); b != "" {
		parts := strings.split(b, ",")
		if len(parts) == 3 {
			// Columns A-B from Y0 to Y1: sides just inside the gutters, so boxes in neighbouring
			// columns never overlap, and the inner box on the scan, so a lean does not widen it.
			a, z := parse_columns(parts[0], "--to-scan") or_return
			y0 := parse_fraction(parts[1], "--to-scan") or_return
			y1 := parse_fraction(parts[2], "--to-scan") or_return
			if y1 <= y0 {
				fmt.eprintln("--to-scan A-B,Y0,Y1: Y1 must be below Y0")
				return false
			}
			edges := page_columns(img, out, sk) or_return
			f := [4]f64{edges[a - 1] + COLUMN_PAD, y0, edges[z] - edges[a - 1] - 2 * COLUMN_PAD, y1 - y0}
			fmt.printfln("scan box %s  (columns %d-%d, skew %s)", format_box(box_to_scan_inner(f, sk, pw, ph)), a, z, skew_string(sk))
			return true
		}
		f := parse_box(b, "--to-scan") or_return
		if has_flag(args, "--snap") {
			edges := page_columns(img, out, sk) or_return
			f = snap_box(f, edges[:])
			fmt.printfln("scan box %s  (snapped to gutters, skew %s)", format_box(box_to_scan_inner(f, sk, pw, ph)), skew_string(sk))
			return true
		}
		fmt.printfln("scan box %s  (skew %s)", format_box(box_to_scan(f, sk, pw, ph)), skew_string(sk))
		return true
	}

	fmt.printfln("page upright (skew %s taken out; fractions below are on the upright page)", skew_string(sk))

	if has_flag(args, "--plan") {
		y0 := FRONT_NEWS_TOP if strings.has_suffix(stem, "_p01") else 0.04
		if v := flag_value(args, "--from"); v != "" do y0 = parse_fraction(v, "--from") or_return
		edges := page_columns(img, out, sk) or_return
		return print_plan(stem, edges, y0, pw, ph)
	}

	if has_flag(args, "--overview") {
		dst := join_path(out, "overview.jpg")
		// 5% grid: lines every 50 px on a 1000 px wide image; labels every 10%.
		scale := 1000.0 / f64(pw)
		h := int(f64(ph) * scale + 0.5)
		draw := strings.builder_make()
		for i in 1 ..< 20 {
			x := i * 50
			y := int(f64(h) * f64(i) / 20)
			strong := i % 2 == 0
			colour := "#ff3030a0" if strong else "#ff303050"
			fmt.sbprintf(&draw, "stroke %s line %d,0 %d,%d line 0,%d 1000,%d ", colour, x, x, h, y, y)
		}
		labels := strings.builder_make()
		for i := 2; i < 20; i += 2 {
			fmt.sbprintf(&labels, "text %d,12 '%d' text 2,%d '%d' ", i * 50 + 2, i * 5, int(f64(h) * f64(i) / 20) - 2, i * 5)
		}
		cmd := []string{"magick", img, "-resize", "1000x", "-colorspace", "sRGB", "-fill", "none", "-strokewidth", "1", "-draw", strings.to_string(draw), "-fill", "#ff3030", "-stroke", "none", "-pointsize", "13", "-draw", strings.to_string(labels), "-quality", "85", dst}
		if _, ok := run_capture(cmd); !ok {
			fmt.eprintln("magick failed")
			return false
		}
		tally_add(out, "overview.jpg", 1000, h)
		fmt.println(dst)
		return true
	}

	f: [4]f64
	tw, th := 1200, 640
	column := false
	if has_flag(args, "--weather") {
		f = WEATHER_EAR
		tw, th = 4000, 4000 // one tile; --zoom 2 below unless given
	} else if c := flag_value(args, "--column"); c != "" {
		column = true
		n, z := parse_columns(c, "--column") or_return
		y0, y1 := 0.04, 1.0
		if v := flag_value(args, "--from"); v != "" do y0 = parse_fraction(v, "--from") or_return
		if v := flag_value(args, "--to"); v != "" do y1 = parse_fraction(v, "--to") or_return
		if y1 <= y0 {
			fmt.eprintln("--to must be below --from")
			return false
		}
		edges := page_columns(img, out, sk) or_return
		x0 := max(edges[n - 1] - COLUMN_PAD, 0)
		f = {x0, y0, min(edges[z] + COLUMN_PAD, 1) - x0, y1 - y0}
		tw, th = COLUMN_TILE[0], COLUMN_TILE[1]
	} else if box := flag_value(args, "--box"); box != "" {
		f = parse_box(box, "--box") or_return
	} else {
		fmt.eprintln("give --overview, --column N, --box x,y,w,h, --to-scan x,y,w,h or --tally")
		return false
	}

	if t := flag_value(args, "--tile"); t != "" {
		wh := strings.split(t, "x")
		w, hh: int
		wok, hok: bool
		if len(wh) == 2 {
			w, wok = strconv.parse_int(wh[0])
			hh, hok = strconv.parse_int(wh[1])
		}
		if !wok || !hok || w < 200 || hh < 200 {
			fmt.eprintln("--tile needs WIDTHxHEIGHT, each at least 200, e.g. 1200x640")
			return false
		}
		tw, th = w, hh
	}

	zoom := 2.0 if has_flag(args, "--weather") else 1.0
	if z := flag_value(args, "--zoom"); z != "" {
		zv, zok := strconv.parse_f64(z)
		if !zok || zv < 1 || zv > 4 {
			fmt.eprintln("--zoom needs a number from 1 to 4")
			return false
		}
		zoom = zv
	}

	x0 := int(f[0] * f64(pw))
	y0 := int(f[1] * f64(ph))
	bw := min(int(f[2] * f64(pw) + 0.5), pw - x0)
	bh := min(int(f[3] * f64(ph) + 0.5), ph - y0)
	if bw <= 0 || bh <= 0 {
		fmt.eprintln("the box is empty or off the page")
		return false
	}
	if column && flag_value(args, "--tile") == "" {
		tw = bw // one tile across the column or columns, however wide
		th = clamp(TILE_PIXELS / bw, 400, COLUMN_TILE[1]) // a wide strip gets shorter tiles
	}
	cols := tiles_needed(bw, tw)
	rows := tiles_needed(bh, th)
	n := 0
	pixels := 0
	for r in 0 ..< rows {
		for c in 0 ..< cols {
			cx, cw := tile_span(x0, bw, tw, cols, c)
			cy, ch := tile_span(y0, bh, th, rows, r)
			n += 1
			name := fmt.aprintf("box-%.3f-%.3f-%02d.jpg", f[0], f[1], n)
			dst := join_path(out, name)
			geom := fmt.aprintf("%dx%d+%d+%d", cw, ch, cx, cy)
			cmd := []string{"magick", img, "-crop", geom, "+repage", "-quality", "92", dst}
			if zoom > 1 do cmd = {"magick", img, "-crop", geom, "+repage", "-resize", fmt.aprintf("%d%%", int(zoom * 100)), "-quality", "92", dst}
			if _, ok := run_capture(cmd); !ok {
				fmt.eprintln("magick failed")
				return false
			}
			ow, oh := int(f64(cw) * zoom + 0.5), int(f64(ch) * zoom + 0.5)
			tally_add(out, name, ow, oh)
			pixels += ow * oh
			t := [4]f64{f64(cx) / f64(pw), f64(cy) / f64(ph), f64(cw) / f64(pw), f64(ch) / f64(ph)}
			fmt.printfln("%s  (x %.3f–%.3f, y %.3f–%.3f; scan box %s)", dst, t[0], t[0] + t[2], t[1], t[1] + t[3], format_box(box_to_scan(t, sk, pw, ph)))
		}
	}
	fmt.printfln("%d tiles, %.1f megapixels", n, f64(pixels) / 1e6)
	return true
}

// The page's nine gutters on the upright image: read from columns.txt, or found and written there.
page_columns :: proc(img, out: string, sk: Skew) -> (edges: [9]f64, ok: bool) {
	path := join_path(out, "columns.txt")
	if data, err := os.read_entire_file(path, context.allocator); err == nil {
		f := strings.fields(string(data))
		// First field is the skew the gutters were found at; a different skew means find them again.
		if len(f) == 10 {
			good := f[0] == skew_string(sk)
			for i in 0 ..< 9 {
				v, vok := strconv.parse_f64(f[i + 1])
				good = good && vok
				edges[i] = v
			}
			if good do return edges, true
		}
	}
	g := load_gray(img, SKEW_SAMPLE_WIDTH * 2, join_path(out, "columns-sample.pgm")) or_return
	expected := COLUMN_GUTTERS
	found := find_gutters(g, expected[:], COLUMN_REACH)
	b := strings.builder_make()
	fmt.sbprintf(&b, "%s", skew_string(sk))
	for v, i in found {
		edges[i] = v
		fmt.sbprintf(&b, " %.4f", v)
	}
	strings.write_byte(&b, '\n')
	write_text(path, strings.to_string(b)) or_return
	fmt.printfln("column gutters %v", found)
	return edges, true
}

parse_fraction :: proc(s, flag: string) -> (v: f64, ok: bool) {
	v, ok = strconv.parse_f64(strings.trim_space(s))
	if !ok || v < 0 || v > 1 {
		fmt.eprintfln("%s: %q is not a fraction between 0 and 1", flag, s)
		return 0, false
	}
	return v, true
}

parse_box :: proc(s, flag: string) -> (f: [4]f64, ok: bool) {
	parts := strings.split(s, ",")
	if len(parts) != 4 {
		fmt.eprintfln("%s needs four fractions: x,y,w,h", flag)
		return {}, false
	}
	for p, i in parts do f[i] = parse_fraction(p, flag) or_return
	return f, true
}

// tally.tsv in a page's crops folder: one line per image cut (name, width, height), so a session
// can report what it read ("34 tiles, 24 megapixels") in the transcription commit.
tally_add :: proc(out, name: string, w, h: int) {
	path := join_path(out, "tally.tsv")
	f, err := os.open(path, {.Write, .Create, .Append})
	if err != nil {
		fmt.eprintfln("cannot write %s: %v", path, err)
		return
	}
	defer os.close(f)
	fmt.fprintf(f, "%s\t%d\t%d\n", name, w, h)
}

print_tally :: proc(out: string, reset: bool) -> bool {
	path := join_path(out, "tally.tsv")
	n, pixels := 0, 0
	if data, err := os.read_entire_file(path, context.allocator); err == nil {
		text := string(data)
		for line in strings.split_lines_iterator(&text) {
			f := strings.split(line, "\t")
			if len(f) != 3 do continue
			w, _ := strconv.parse_int(f[1])
			h, _ := strconv.parse_int(f[2])
			n += 1
			pixels += w * h
		}
	}
	fmt.printfln("%d tiles, %.1f megapixels", n, f64(pixels) / 1e6)
	if reset && os.exists(path) {
		if err := os.remove(path); err != nil {
			fmt.eprintfln("cannot remove %s: %v", path, err)
			return false
		}
		fmt.println("tally reset")
	}
	return true
}

tiles_needed :: proc(length, tile: int) -> int {
	if length <= tile do return 1
	step := tile - CROP_OVERLAP
	return (length - CROP_OVERLAP + step - 1) / step
}

// Start and length of tile i of n covering [start, start+length): each tile starts CROP_OVERLAP
// before the last one ended, and the last tile is only as long as what is left, so no text is
// read twice beyond the overlap.
tile_span :: proc(start, length, tile, n, i: int) -> (int, int) {
	if n == 1 do return start, length
	s := start + i * (tile - CROP_OVERLAP)
	return s, min(tile, start + length - s)
}

// "N" or "A-B": columns of the NYT news layout, 1 to 8.
parse_columns :: proc(s, flag: string) -> (a, b: int, ok: bool) {
	parts := strings.split(strings.trim_space(s), "-")
	aok, bok := false, false
	a, aok = parse_int(parts[0])
	b, bok = a, aok
	if len(parts) == 2 do b, bok = parse_int(parts[1])
	if len(parts) > 2 || !aok || !bok || a < 1 || b > 8 || b < a {
		fmt.eprintfln("%s needs a column from 1 to 8, or a range such as 2-3", flag)
		return 0, 0, false
	}
	return a, b, true
}

// Moves each side of a box on the upright page to just inside the nearest gutter (within 0.02).
snap_box :: proc(f: [4]f64, edges: []f64) -> [4]f64 {
	near :: proc(x: f64, edges: []f64) -> (int, bool) {
		best, d := -1, 0.02
		for e, i in edges do if abs(e - x) < d {best, d = i, abs(e - x)}
		return best, best >= 0
	}
	x0, x1 := f[0], f[0] + f[2]
	if i, ok := near(x0, edges); ok do x0 = edges[i] + COLUMN_PAD
	if i, ok := near(x1, edges); ok do x1 = edges[i] - COLUMN_PAD
	return {x0, f[1], x1 - x0, f[3]}
}

// The tiles cutting every column from y0 to the foot of the page would take, plus the weather
// ear on a front page: a budget to read the page by (T5: 35 tiles), and the commands.
print_plan :: proc(stem: string, edges: [9]f64, y0: f64, pw, ph: int) -> bool {
	front := strings.has_suffix(stem, "_p01")
	fmt.printfln("plan for %s: news from y %.3f, tiles overlapping by %d px", stem, y0, CROP_OVERLAP)
	n, pixels := 0, 0
	if front {
		e := WEATHER_EAR
		w, h := int(e[2] * f64(pw) * 2 + 0.5), int(e[3] * f64(ph) * 2 + 0.5)
		n += 1
		pixels += w * h
		fmt.printfln("  weather ear  1 tile    crop %s --weather", stem)
	}
	bh := int((1 - y0) * f64(ph) + 0.5)
	for c in 1 ..= 8 {
		bw := int((edges[c] - edges[c - 1] + 2 * COLUMN_PAD) * f64(pw) + 0.5)
		k := tiles_needed(bh, COLUMN_TILE[1])
		for i in 0 ..< k {
			_, l := tile_span(0, bh, COLUMN_TILE[1], k, i)
			pixels += bw * l
		}
		n += k
		fmt.printfln("  column %d     %d tiles   crop %s --column %d --from %.3f", c, k, stem, c, y0)
	}
	fmt.printfln("total %d tiles, %.1f megapixels", n, f64(pixels) / 1e6)
	fmt.println("A banner or a two-column measure: cut that stretch once with --column A-B --from Y --to Y,")
	fmt.println("then start the single columns below it with --from. Article boxes: --to-scan A-B,Y0,Y1.")
	return true
}

image_size :: proc(path: string) -> (w, h: int, ok: bool) {
	out, rok := run_capture({"magick", "identify", "-format", "%w %h", path})
	if !rok {
		fmt.eprintfln("cannot read the size of %s", path)
		return 0, 0, false
	}
	f := strings.fields(out)
	if len(f) < 2 do return 0, 0, false
	w, _ = strconv.parse_int(f[0])
	h, _ = strconv.parse_int(f[1])
	return w, h, w > 0 && h > 0
}
