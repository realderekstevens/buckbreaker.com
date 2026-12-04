package generator

// crop: cuts readable pieces out of a page's full.jpg for transcription (see TRANSCRIBING.md).
//
//   generator crop <page> --overview             1000 px wide view with a 5% grid, for drawing boxes
//   generator crop <page> --box x,y,w,h          that box (fractions 0–1) at full resolution,
//                                                in overlapping tiles no larger than --tile WxH
//   options: --tile 1200x640 (default)  --zoom 2 (enlarge each tile; small print and fractions)
//            --out <folder> (default ~/newsarchive-data/crops)
//
// <page> is a page name such as 1929-10-28_nyt_p32. Prints the path of every file written.

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

import "../archive"

CROP_OVERLAP :: 40 // pixels shared by neighbouring tiles, so no line is cut in half unseen

crop_page :: proc(cfg: archive.Config, args: []string) -> bool {
	if len(args) == 0 || strings.has_prefix(args[0], "--") {
		fmt.eprintln("usage: generator crop <page> --overview | --box x,y,w,h [--tile WxH] [--out folder]")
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

	pw, ph, iok := image_size(src)
	if !iok do return false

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
		cmd := []string{"magick", src, "-resize", "1000x", "-colorspace", "sRGB", "-fill", "none", "-strokewidth", "1", "-draw", strings.to_string(draw), "-fill", "#ff3030", "-stroke", "none", "-pointsize", "13", "-draw", strings.to_string(labels), "-quality", "85", dst}
		if _, ok := run_capture(cmd); !ok {
			fmt.eprintln("magick failed")
			return false
		}
		fmt.println(dst)
		return true
	}

	box := flag_value(args, "--box")
	if box == "" {
		fmt.eprintln("give --overview or --box x,y,w,h")
		return false
	}
	parts := strings.split(box, ",")
	if len(parts) != 4 {
		fmt.eprintln("--box needs four fractions: x,y,w,h")
		return false
	}
	f: [4]f64
	for p, i in parts {
		v, ok := strconv.parse_f64(strings.trim_space(p))
		if !ok || v < 0 || v > 1 {
			fmt.eprintfln("--box: %q is not a fraction between 0 and 1", p)
			return false
		}
		f[i] = v
	}
	tw, th := 1200, 640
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
		fmt.eprintln("--box is empty or off the page")
		return false
	}
	cols := tiles_needed(bw, tw)
	rows := tiles_needed(bh, th)
	n := 0
	for r in 0 ..< rows {
		for c in 0 ..< cols {
			cx, cw := tile_span(x0, bw, tw, cols, c)
			cy, ch := tile_span(y0, bh, th, rows, r)
			n += 1
			name := fmt.aprintf("box-%.3f-%.3f-%02d.jpg", f[0], f[1], n)
			dst := join_path(out, name)
			geom := fmt.aprintf("%dx%d+%d+%d", cw, ch, cx, cy)
			cmd := []string{"magick", src, "-crop", geom, "+repage", "-quality", "92", dst}
			if zoom > 1 do cmd = {"magick", src, "-crop", geom, "+repage", "-resize", fmt.aprintf("%d%%", int(zoom * 100)), "-quality", "92", dst}
			if _, ok := run_capture(cmd); !ok {
				fmt.eprintln("magick failed")
				return false
			}
			fmt.printfln("%s  (x %.3f–%.3f, y %.3f–%.3f)", dst, f64(cx) / f64(pw), f64(cx + cw) / f64(pw), f64(cy) / f64(ph), f64(cy + ch) / f64(ph))
		}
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
