package generator

// Benchmark T5 (DESIGN.md, "Transcription benchmark"): the page is turned upright once.
//   - measure_skew finds the lean of a page of column rules turned by a known angle
//   - straight_to_scan sends a point on the upright image back to where it is on the scan

import "core:fmt"
import "core:math"
import "core:mem/virtual"
import "core:os"
import "core:testing"

// A white page with eight black column rules and a black dot at (0.2, 0.3), turned clockwise by
// `turn` degrees (as a scanner might have left it).
@(private = "file")
make_page :: proc(dir: string, turn: f64) -> string {
	path := join_path(dir, fmt.aprintf("page%+.1f.png", turn))
	draw := "rectangle 196,384 204,392 "
	for i in 0 ..< 8 do draw = fmt.aprintf("%sline %d,60 %d,1220 ", draw, 70 + i * 120, 70 + i * 120)
	run_capture({"magick", "-size", "1000x1280", "xc:white", "-stroke", "black", "-strokewidth", "3", "-draw", draw, "-virtual-pixel", "white", "-distort", "SRT", fmt.aprintf("%.2f", turn), path})
	return path
}

@(test)
test_skew :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	dir := join_path(os.get_env("TMPDIR", context.allocator), "skew-test")
	if dir == "/skew-test" do dir = "/tmp/skew-test"
	testing.expect(t, ensure_dir(dir))
	for turn in ([]f64{2.0, -3.5, 0}) {
		src := make_page(dir, turn)
		g, ok := load_gray(src, SKEW_SAMPLE_WIDTH, join_path(dir, "s.pgm"))
		testing.expect(t, ok)
		deg := measure_skew(g)
		// Turned clockwise by `turn`, a rule's foot sits left of its head: the lean is -turn.
		testing.expectf(t, abs(deg + turn) <= 0.05, "turned %.1f°: measured %.2f°", turn, deg)

		// The dot on the upright image maps back to (0.2, 0.3) on the scan.
		up, uok := straight_image(src, dir, Skew{deg, -deg, false})
		testing.expect(t, uok)
		u, gok := load_gray(up, 1000, join_path(dir, "u.pgm"))
		testing.expect(t, gok)
		ux, uy := find_dot(u)
		sx, sy := straight_to_scan(ux, uy, Skew{deg, -deg, false}, 1000, 1280)
		// The same dot found on the scan itself.
		sc, sok := load_gray(src, 1000, join_path(dir, "c.pgm"))
		testing.expect(t, sok)
		ex, ey := find_dot(sc)
		testing.expectf(t, math.abs(sx - ex) < 0.004 && math.abs(sy - ey) < 0.004, "turned %.1f°: dot maps to %.3f,%.3f, expected %.3f,%.3f", turn, sx, sy, ex, ey)
	}
}

// Centre of the darkest 9x9 patch near (0.2, 0.3), clear of the rules, as page fractions.
@(private = "file")
find_dot :: proc(g: Gray) -> (x, y: f64) {
	best := f64(1e9)
	bx, by := 0, 0
	for yy in 300 ..< 480 do for xx in 150 ..< 250 {
		s := 0.0
		for dy in -4 ..= 4 do for dx in -4 ..= 4 do s += f64(g.pix[(yy + dy) * g.w + xx + dx])
		if s < best do best, bx, by = s, xx, yy
	}
	return f64(bx) / f64(g.w), f64(by) / f64(g.h)
}

// A sheared page: column rules leaning `cols` degrees while text lines stay level (`lines` 0), as
// a microfilm frame shot at a slant leaves it. Both leans are found, and a point on the upright
// image maps back to the scan.
@(test)
test_shear :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	dir := join_path(os.get_env("TMPDIR", context.allocator), "shear-test")
	if dir == "/shear-test" do dir = "/tmp/shear-test"
	testing.expect(t, ensure_dir(dir))

	// Upright page: eight column rules, text lines (dashes 12 px apart) between them, and a dot.
	draw := "rectangle 196,384 204,392 "
	for i in 0 ..< 8 do draw = fmt.aprintf("%sline %d,60 %d,1220 ", draw, 70 + i * 120, 70 + i * 120)
	for y := 80; y < 1200; y += 12 do for i in 0 ..< 7 {
		x := 80 + i * 120
		if x < 250 && y > 360 && y < 420 do continue // keep the dot clear
		draw = fmt.aprintf("%sline %d,%d %d,%d ", draw, x, y, x + 100, y)
	}
	up := join_path(dir, "upright.png")
	run_capture({"magick", "-size", "1000x1280", "xc:white", "-stroke", "black", "-strokewidth", "2", "-draw", draw, up})

	want := Skew{2.5, 0, true}
	// The scan: each upright point moved to where straight_to_scan says it lies.
	pts := ""
	for p in ([3][2]f64{{0.5, 0.5}, {0.9, 0.5}, {0.5, 0.9}}) {
		sx, sy := straight_to_scan(p[0], p[1], want, 1000, 1280)
		pts = fmt.aprintf("%s%.2f,%.2f %.2f,%.2f ", pts, p[0] * 1000, p[1] * 1280, sx * 1000, sy * 1280)
	}
	src := join_path(dir, "scan.png")
	run_capture({"magick", up, "-virtual-pixel", "white", "-distort", "Affine", pts, src})

	got, ok := measure_page_skew(src, dir)
	testing.expect(t, ok)
	testing.expectf(t, got.shear && abs(got.cols - want.cols) <= 0.1 && abs(got.lines - want.lines) <= 0.3, "measured %v, made %v", got, want)

	img, iok := straight_image(src, dir, want)
	testing.expect(t, iok)
	u, gok := load_gray(img, 1000, join_path(dir, "u.pgm"))
	testing.expect(t, gok)
	ux, uy := find_dot(u)
	sx, sy := straight_to_scan(ux, uy, want, 1000, 1280)
	sc, sok := load_gray(src, 1000, join_path(dir, "c.pgm"))
	testing.expect(t, sok)
	ex, ey := find_dot(sc)
	testing.expectf(t, math.abs(sx - ex) < 0.004 && math.abs(sy - ey) < 0.004, "dot maps to %.3f,%.3f, expected %.3f,%.3f", sx, sy, ex, ey)
}
