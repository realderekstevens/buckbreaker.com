package generator

import "core:testing"

@(test)
test_tile_span :: proc(t: ^testing.T) {
	// 4000 px in 1560 px tiles: each starts CROP_OVERLAP before the last ended; the last is short.
	n := tiles_needed(4000, 1560)
	testing.expect_value(t, n, 3)
	end := 100
	for i in 0 ..< n {
		s, l := tile_span(100, 4000, 1560, n, i)
		if i > 0 do testing.expect_value(t, s, end - CROP_OVERLAP)
		testing.expect(t, l > CROP_OVERLAP && l <= 1560)
		end = s + l
	}
	testing.expect_value(t, end, 4100)
	s, l := tile_span(0, 900, 1560, 1, 0)
	testing.expect_value(t, s, 0)
	testing.expect_value(t, l, 900)
}

@(test)
test_columns_and_snap :: proc(t: ^testing.T) {
	a, b, ok := parse_columns("2-3", "--column")
	testing.expect(t, ok && a == 2 && b == 3)
	a, b, ok = parse_columns("5", "--column")
	testing.expect(t, ok && a == 5 && b == 5)
	_, _, ok = parse_columns("3-2", "--column")
	testing.expect(t, !ok)
	_, _, ok = parse_columns("9", "--column")
	testing.expect(t, !ok)

	edges := COLUMN_GUTTERS
	f := snap_box({0.150, 0.2, 0.225, 0.3}, edges[:])
	testing.expect(t, abs(f[0] - (0.146 + COLUMN_PAD)) < 1e-9)
	testing.expect(t, abs(f[0] + f[2] - (0.376 - COLUMN_PAD)) < 1e-9)
}

@(test)
test_inner_boxes_do_not_overlap :: proc(t: ^testing.T) {
	// Neighbouring columns on a sheared page: bounding boxes on the scan overlap, inner ones do not.
	sk := Skew{0.5, 0, true}
	left := [4]f64{0.148, 0.1, 0.112, 0.8}
	right := [4]f64{0.263, 0.1, 0.112, 0.8}
	bl, br := box_to_scan(left, sk, 4000, 6000), box_to_scan(right, sk, 4000, 6000)
	testing.expect(t, bl[0] + bl[2] > br[0])
	il, ir := box_to_scan_inner(left, sk, 4000, 6000), box_to_scan_inner(right, sk, 4000, 6000)
	testing.expect(t, il[0] + il[2] <= ir[0])
	testing.expect(t, il[2] > 0.09)
}
