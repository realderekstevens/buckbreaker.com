package generator

// crop: cuts readable pieces out of a page's full.jpg for transcription (see TRANSCRIBING.md).
//
//   generator crop <page> --overview             1000 px wide view with a 5% grid, for drawing boxes
//   generator crop <page> --column N             column N (1-8, NYT news layout) in tall tiles;
//                                                --from Y / --to Y limit it (default 0.04 to 1)
//   generator crop <page> --box x,y,w,h          that box (fractions 0–1) at full resolution,
//                                                in overlapping tiles no larger than --tile WxH
//   generator crop <page> --to-scan x,y,w,h      a box read off the crops, as a box on the scan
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

CROP_OVERLAP :: 40 // pixels shared by neighbouring tiles, so no line is cut in half unseen

// Where the nine gutters of the NYT news layout (front and news pages, 1929) usually are, as
// fractions of the page width: left of column 1, between each pair, right of column 8. Each page's
// own gutters are found near these (find_gutters) and kept in columns.txt.
COLUMN_GUTTERS :: [9]f64{0.030, 0.146, 0.261, 0.376, 0.491, 0.606, 0.721, 0.838, 0.957}
COLUMN_REACH :: 0.015 // how far from the usual place a gutter is looked for
COLUMN_PAD :: 0.002 // added either side of a column, so a letter on the rule is not cut
COLUMN_TILE :: [2]int{640, 1560} // one column wide; tall, but under the ~1568 px a model reads at full size

crop_page :: proc(cfg: archive.Config, args: []string) -> bool {
	if len(args) == 0 || strings.has_prefix(args[0], "--") {
		fmt.eprintln("usage: generator crop <page> --overview | --column N | --box x,y,w,h | --to-scan x,y,w,h | --tally [options]")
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

	if b := flag_value(args, "--to-scan"); b != "" {
		f := parse_box(b, "--to-scan") or_return
		fmt.printfln("scan box %s  (skew %s)", format_box(box_to_scan(f, sk, pw, ph)), skew_string(sk))
		return true
	}

	img := straight_image(src, out, sk) or_return
	fmt.printfln("page upright (skew %s taken out; fractions below are on the upright page)", skew_string(sk))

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
	if c := flag_value(args, "--column"); c != "" {
		column = true
		n, nok := parse_int(c)
		if !nok || n < 1 || n > 8 {
			fmt.eprintln("--column needs a column number from 1 to 8")
			return false
		}
		y0, y1 := 0.04, 1.0
		if v := flag_value(args, "--from"); v != "" do y0 = parse_fraction(v, "--from") or_return
		if v := flag_value(args, "--to"); v != "" do y1 = parse_fraction(v, "--to") or_return
		if y1 <= y0 {
			fmt.eprintln("--to must be below --from")
			return false
		}
		edges := page_columns(img, out, sk) or_return
		x0 := max(edges[n - 1] - COLUMN_PAD, 0)
		f = {x0, y0, min(edges[n] + COLUMN_PAD, 1) - x0, y1 - y0}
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

	zoom := 1.0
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
	if column && flag_value(args, "--tile") == "" do tw = bw // one tile across a column, however wide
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

// Start and length of tile i of n covering [start, start+length), overlapping by CROP_OVERLAP.
tile_span :: proc(start, length, tile, n, i: int) -> (int, int) {
	if n == 1 do return start, length
	step := (length - tile) / (n - 1)
	s := start + i * step
	if i == n - 1 do s = start + length - tile
	return s, tile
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
