package generator

// Skew: how far a scan's columns and text lines lean, measured once per page and then taken out
// (see crop.odin). Column rules and gutters are the strongest vertical lines on a newspaper page:
// shearing the page by the right angle lines them up, which makes the column profile (ink summed
// down each pixel column) as sharp as it gets. Text lines are found the same way, crosswise.
//
// Usually the two leans are one turn of the page (lines lean the opposite way to the columns by
// the same angle) and the page is rotated. A microfilm frame shot at a slant can shear the page
// instead: columns and lines lean by different angles, and each is taken out on its own.

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"

SKEW_SAMPLE_WIDTH :: 1280 // the page is measured at this width
LINE_SAMPLE_WIDTH :: 2400 // text lines are measured at this width (line pitch ~7 px)
SKEW_MAX :: 6.0 // degrees searched either way
SHEAR_MIN :: 0.4 // lines leaning this far from a plain turn (degrees): shear, not rotate

// How a page leans. `cols`: the columns, positive when a column's foot is right of its head.
// `lines`: the text lines, positive when a line's right end is lower than its left. When `shear`
// is false the page is simply turned and `lines` is -cols.
Skew :: struct {
	cols, lines: f64,
	shear:       bool,
}

// As written in skew.txt and printed: "DEG" for a turn, "COLS,LINES" for a shear.
skew_string :: proc(s: Skew) -> string {
	if s.shear do return fmt.aprintf("%.2f,%.2f", s.cols, s.lines)
	return fmt.aprintf("%.2f", s.cols)
}

parse_skew :: proc(text: string) -> (s: Skew, ok: bool) {
	parts := strings.split(strings.trim_space(text), ",")
	if len(parts) == 1 {
		v := strconv.parse_f64(strings.trim_space(parts[0])) or_return
		if abs(v) > 15 do return {}, false
		return {v, -v, false}, true
	}
	if len(parts) != 2 do return {}, false
	a := strconv.parse_f64(strings.trim_space(parts[0])) or_return
	b := strconv.parse_f64(strings.trim_space(parts[1])) or_return
	if abs(a) > 15 || abs(b) > 15 do return {}, false
	return {a, b, true}, true
}

Gray :: struct {
	w, h: int,
	pix:  []u8, // row by row, 0 = black
}

// Loads an image as 8-bit grey, scaled to `width` pixels wide, through a binary PGM file.
load_gray :: proc(src: string, width: int, tmp: string) -> (g: Gray, ok: bool) {
	run_capture({"magick", src, "-resize", fmt.aprintf("%dx", width), "-colorspace", "gray", "-depth", "8", fmt.aprintf("pgm:%s", tmp)}) or_return
	data, err := os.read_entire_file(tmp, context.allocator)
	os.remove(tmp)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", tmp, err)
		return {}, false
	}
	return parse_pgm(data)
}

// Binary PGM (P5, maxval 255): header fields separated by whitespace, then the pixels.
parse_pgm :: proc(data: []u8) -> (g: Gray, ok: bool) {
	i := 0
	field :: proc(data: []u8, i: ^int) -> string {
		for i^ < len(data) {
			c := data[i^]
			if c == '#' {
				for i^ < len(data) && data[i^] != '\n' do i^ += 1
			} else if c == ' ' || c == '\n' || c == '\r' || c == '\t' {
				i^ += 1
			} else do break
		}
		start := i^
		for i^ < len(data) && !(data[i^] == ' ' || data[i^] == '\n' || data[i^] == '\r' || data[i^] == '\t') do i^ += 1
		return string(data[start:i^])
	}
	if field(data, &i) != "P5" do return {}, false
	w, wok := strconv.parse_int(field(data, &i))
	h, hok := strconv.parse_int(field(data, &i))
	maxval, mok := strconv.parse_int(field(data, &i))
	if !wok || !hok || !mok || maxval != 255 || w <= 0 || h <= 0 do return {}, false
	i += 1 // the single whitespace byte before the pixels
	if len(data) - i < w * h do return {}, false
	return Gray{w, h, data[i:i + w * h]}, true
}

// Sharpness of the column profile when the page is sheared by `deg`: the variance of the summed
// ink of each pixel column (rows y0..y1), compared over the same columns for every angle.
profile_score :: proc(g: Gray, y0, y1, margin: int, deg: f64, profile: []f64) -> f64 {
	for &p in profile do p = 0
	t := math.tan(deg * math.PI / 180)
	yc := f64(y0 + y1) / 2
	for y in y0 ..< y1 {
		shift := (f64(y) - yc) * t
		base := int(math.floor(shift))
		frac := shift - f64(base)
		row := g.pix[y * g.w:(y + 1) * g.w]
		for x in margin ..< g.w - margin {
			sx := x + base
			a := 255 - f64(row[sx])
			b := 255 - f64(row[sx + 1])
			profile[x] += a * (1 - frac) + b * frac
		}
	}
	n := f64(g.w - 2 * margin)
	sum, sum2: f64
	for x in margin ..< g.w - margin {
		sum += profile[x]
		sum2 += profile[x] * profile[x]
	}
	mean := sum / n
	return sum2 / n - mean * mean
}

// The lean of the page's vertical lines in degrees: positive when a column's foot is to the right
// of its head. Rotating the page clockwise by this angle makes the columns upright.
measure_skew :: proc(g: Gray) -> f64 {
	y0 := g.h * 15 / 100 // below the masthead
	y1 := g.h * 95 / 100
	half := f64(y1 - y0) / 2
	margin := int(half * math.tan(SKEW_MAX * math.PI / 180)) + 2
	if 2 * margin >= g.w do return 0
	profile := make([]f64, g.w)
	best, best_score := 0.0, -1.0
	try :: proc(g: Gray, y0, y1, margin: int, deg: f64, profile: []f64, best: ^f64, best_score: ^f64) {
		s := profile_score(g, y0, y1, margin, deg, profile)
		if s > best_score^ {
			best_score^ = s
			best^ = deg
		}
	}
	for deg := -SKEW_MAX; deg <= SKEW_MAX + 1e-9; deg += 0.25 do try(g, y0, y1, margin, deg, profile, &best, &best_score)
	coarse := best
	for deg := max(coarse - 0.25, -SKEW_MAX); deg <= min(coarse + 0.25, SKEW_MAX) + 1e-9; deg += 0.02 do try(g, y0, y1, margin, deg, profile, &best, &best_score)
	// A best angle at the edge of the search is no measurement (a page of boxed ads, a picture):
	// leave the page as scanned.
	if abs(best) >= SKEW_MAX - 0.3 do return 0
	return math.round(best * 100) / 100
}

// Sharpness of the text lines when each pixel row is taken to lean by `deg`: the page is cut into
// narrow vertical strips (lines of neighbouring columns need not line up), each strip's ink is
// summed along the leaning rows, and the squared row-to-row steps of every strip are added up.
line_score :: proc(g: Gray, strip, margin: int, deg: f64, profile: []f64) -> f64 {
	t := math.tan(deg * math.PI / 180)
	total := 0.0
	for x0 := 0; x0 + strip <= g.w; x0 += strip {
		for &p in profile do p = 0
		xc := f64(x0) + f64(strip) / 2
		for x in x0 ..< x0 + strip {
			// A row at y on the strip's centre is at y + shift here; nearest pixel, as blending
			// neighbours would blur the line edges more at some angles than at others.
			shift := int(math.round((f64(x) - xc) * t))
			for y in margin ..< g.h - margin do profile[y] += 255 - f64(g.pix[(y + shift) * g.w + x])
		}
		// Squared steps between neighbouring rows: sharp line edges count, broad grey areas
		// (pictures, headlines, white space) hardly do.
		for y in margin ..< g.h - margin - 1 {
			d := profile[y + 1] - profile[y]
			total += d * d
		}
	}
	return total
}

// The lean of the page's text lines in degrees (see Skew); -cols (a plain turn) when no clear
// best angle is found.
measure_line_skew :: proc(g: Gray, cols: f64) -> f64 {
	strip := g.w / 12 // two thirds of a column
	margin := int(f64(strip) * math.tan(SKEW_MAX * math.PI / 180)) + 2
	if 2 * margin >= g.h || strip < 16 do return -cols
	profile := make([]f64, g.h)
	defer delete(profile)
	// Near 0 a strip's rows shift by under half a pixel and score the same: the best angle is the
	// middle of the run of equal best scores.
	search :: proc(g: Gray, strip, margin: int, lo, hi, step: f64, profile: []f64) -> f64 {
		first, last, best := lo, lo, -1.0
		for deg := lo; deg <= hi + 1e-9; deg += step {
			s := line_score(g, strip, margin, deg, profile)
			if s > best {
				first, last, best = deg, deg, s
			} else if s == best && abs(last + step - deg) < 1e-6 {
				last = deg
			}
		}
		return (first + last) / 2
	}
	coarse := search(g, strip, margin, -SKEW_MAX, SKEW_MAX, 0.25, profile)
	if abs(coarse) >= SKEW_MAX - 0.3 do return -cols // at the edge: no measurement
	best := search(g, strip, margin, max(coarse - 0.25, -SKEW_MAX), min(coarse + 0.25, SKEW_MAX), 0.05, profile)
	return math.round(best * 100) / 100
}

// A point given as page fractions on the straightened image, as fractions of the scan. The
// straightened image is the same size as the scan: the scan turned clockwise by `cols` about its
// centre, or for a shear, the scan with the columns' and the lines' leans each taken out.
straight_to_scan :: proc(x, y: f64, s: Skew, pw, ph: int) -> (sx, sy: f64) {
	cx, cy := f64(pw) / 2, f64(ph) / 2
	dx, dy := x * f64(pw) - cx, y * f64(ph) - cy
	ox, oy: f64
	if s.shear {
		ox = cx + dx + dy * math.tan(s.cols * math.PI / 180)
		oy = cy + dy + dx * math.tan(s.lines * math.PI / 180)
	} else {
		r := -s.cols * math.PI / 180
		ox = cx + dx * math.cos(r) - dy * math.sin(r)
		oy = cy + dx * math.sin(r) + dy * math.cos(r)
	}
	return ox / f64(pw), oy / f64(ph)
}

// The smallest box on the scan holding a box drawn on the straightened image.
box_to_scan :: proc(b: [4]f64, s: Skew, pw, ph: int) -> [4]f64 {
	xs := [4]f64{b[0], b[0] + b[2], b[0], b[0] + b[2]}
	ys := [4]f64{b[1], b[1], b[1] + b[3], b[1] + b[3]}
	lo := [2]f64{1e9, 1e9}
	hi := [2]f64{-1e9, -1e9}
	for i in 0 ..< 4 {
		sx, sy := straight_to_scan(xs[i], ys[i], s, pw, ph)
		lo = {min(lo.x, sx), min(lo.y, sy)}
		hi = {max(hi.x, sx), max(hi.y, sy)}
	}
	lo = {clamp(lo.x, 0, 1), clamp(lo.y, 0, 1)}
	hi = {clamp(hi.x, 0, 1), clamp(hi.y, 0, 1)}
	return {lo.x, lo.y, hi.x - lo.x, hi.y - lo.y}
}

// The largest box on the scan inside a box drawn on the straightened image (its tilted outline):
// the inner of each pair of corners. Two boxes that do not overlap upright do not overlap here.
box_to_scan_inner :: proc(b: [4]f64, s: Skew, pw, ph: int) -> [4]f64 {
	x00, y00 := straight_to_scan(b[0], b[1], s, pw, ph)
	x10, y10 := straight_to_scan(b[0] + b[2], b[1], s, pw, ph)
	x01, y01 := straight_to_scan(b[0], b[1] + b[3], s, pw, ph)
	x11, y11 := straight_to_scan(b[0] + b[2], b[1] + b[3], s, pw, ph)
	lo := [2]f64{clamp(max(x00, x01), 0, 1), clamp(max(y00, y10), 0, 1)}
	hi := [2]f64{clamp(min(x10, x11), 0, 1), clamp(min(y01, y11), 0, 1)}
	return {lo.x, lo.y, max(hi.x - lo.x, 0), max(hi.y - lo.y, 0)}
}

format_box :: proc(b: [4]f64) -> string {
	return fmt.aprintf("%.3f,%.3f,%.3f,%.3f", b[0], b[1], b[2], b[3])
}

// The page's skew: read from skew.txt in its crops folder, or measured and written there.
// `override` (from --skew DEG or --skew COLS,LINES) wins and is saved.
page_skew :: proc(src, out, override: string) -> (s: Skew, ok: bool) {
	path := join_path(out, "skew.txt")
	if override != "" {
		v, vok := parse_skew(override)
		if !vok {
			fmt.eprintln("--skew needs degrees: DEG to turn the page (e.g. -3.2; 0 = as scanned), or COLS,LINES for the columns' and the lines' own leans (e.g. -3.8,5.2)")
			return {}, false
		}
		write_text(path, fmt.aprintf("%s\n", skew_string(v))) or_return
		return v, true
	}
	if data, err := os.read_entire_file(path, context.allocator); err == nil {
		if v, vok := parse_skew(string(data)); vok do return v, true
	}
	s = measure_page_skew(src, out) or_return
	write_text(path, fmt.aprintf("%s\n", skew_string(s))) or_return
	return s, true
}

// Measures the columns' lean, then the lines' lean; a shear only when they disagree clearly.
measure_page_skew :: proc(src, out: string) -> (s: Skew, ok: bool) {
	g := load_gray(src, SKEW_SAMPLE_WIDTH, join_path(out, "skew-sample.pgm")) or_return
	cols := measure_skew(g)
	if cols == 0 {
		fmt.eprintln("note: no clear column lean found; page kept as scanned (set one with --skew DEG if columns slant)")
		return {}, true
	}
	lg := load_gray(src, LINE_SAMPLE_WIDTH, join_path(out, "line-sample.pgm")) or_return
	lines := measure_line_skew(lg, cols)
	if abs(lines + cols) < SHEAR_MIN do return {cols, -cols, false}, true
	fmt.eprintfln("note: page is sheared: columns lean %.2f°, lines %.2f°; both taken out", cols, lines)
	return {cols, lines, true}, true
}

// The straightened page (straight<skew>.jpg in the crops folder), made once per skew.
straight_image :: proc(src, out: string, s: Skew) -> (path: string, ok: bool) {
	if !s.shear && abs(s.cols) < 0.005 do return src, true
	if !s.shear {
		path = join_path(out, fmt.aprintf("straight%+.2f.jpg", s.cols))
		if os.exists(path) do return path, true
		run_capture({"magick", src, "-virtual-pixel", "white", "-distort", "SRT", fmt.aprintf("%.2f", s.cols), "-quality", "95", path}) or_return
		return path, true
	}
	path = join_path(out, fmt.aprintf("straight%+.2f%+.2f.jpg", s.cols, s.lines))
	if os.exists(path) do return path, true
	w, h := image_size(src) or_return
	// Three points of the upright page and where each is on the scan: "scan_x,scan_y up_x,up_y".
	pts := strings.builder_make()
	for p in ([3][2]f64{{0.5, 0.5}, {0.9, 0.5}, {0.5, 0.9}}) {
		sx, sy := straight_to_scan(p[0], p[1], s, w, h)
		fmt.sbprintf(&pts, "%.2f,%.2f %.2f,%.2f ", sx * f64(w), sy * f64(h), p[0] * f64(w), p[1] * f64(h))
	}
	run_capture({"magick", src, "-virtual-pixel", "white", "-distort", "Affine", strings.to_string(pts), "-quality", "95", path}) or_return
	return path, true
}

// The gutters of the upright page, as fractions of its width: left of the first column, between
// each pair, right of the last. Columns are printed equal width, so first the evenly spaced grid
// whose interior gutters are whitest is fitted (start within `reach` of expected[1], spacing within
// 3% of the expected one), then each gutter is moved to the whitest point within 0.003 of the grid.
// Whiteness is the ink summed down the body of the page (y 0.15–0.95), smoothed over a gutter.
find_gutters :: proc(g: Gray, expected: []f64, reach: f64) -> []f64 {
	n := len(expected)
	out := make([]f64, n)
	copy(out, expected)
	if n < 3 do return out
	y0, y1 := g.h * 15 / 100, g.h * 95 / 100
	ink := make([]f64, g.w)
	for y in y0 ..< y1 {
		row := g.pix[y * g.w:(y + 1) * g.w]
		for x in 0 ..< g.w do ink[x] += 255 - f64(row[x])
	}
	half := max(g.w / 320, 1) // ~0.003 of the width either side: about a gutter
	smooth := make([]f64, g.w)
	for x in 0 ..< g.w {
		s, k := 0.0, 0
		for d in -half ..= half {
			if x + d >= 0 && x + d < g.w {
				s += ink[x + d]
				k += 1
			}
		}
		smooth[x] = s / f64(k)
	}
	W := f64(g.w)
	step := (expected[n - 2] - expected[1]) / f64(n - 3) * W
	best := f64(1e30)
	bo, bs := expected[1] * W, step
	for o := (expected[1] - reach) * W; o <= (expected[1] + reach) * W; o += 1 {
		for s := step * 0.97; s <= step * 1.03; s += 0.25 {
			score := 0.0
			for i in 0 ..< n - 2 {
				x := int(o + f64(i) * s + 0.5)
				if x < 0 || x >= g.w {
					score = 1e30
					break
				}
				score += smooth[x]
			}
			if score < best {
				best = score
				bo, bs = o, s
			}
		}
	}
	fine := int(0.003 * W)
	for i in 0 ..< n {
		c := int(bo + f64(i - 1) * bs + 0.5)
		lo, hi := clamp(c - fine, 0, g.w - 1), clamp(c + fine, 0, g.w - 1)
		if i == 0 || i == n - 1 {
			out[i] = f64(c) / W // the outer edges: no gutter to find, one column width out
			continue
		}
		m := f64(1e30)
		bx := c
		for x in lo ..= hi {
			if smooth[x] < m {
				m = smooth[x]
				bx = x
			}
		}
		out[i] = (f64(bx) + 0.5) / W
	}
	return out
}
