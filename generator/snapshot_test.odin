package generator

// Snapshot test: builds the fixture archive in testdata/ and compares every generated text file
// with testdata/expected/. Also runs the link check on the result.
//
//   odin test generator                                        # compare
//   NEWSARCHIVE_UPDATE_SNAPSHOTS=1 odin test generator         # rewrite expected/ after an intended change

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"

import "../archive"

@(test)
test_site_snapshot :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil {
		testing.fail_now(t, "out of memory")
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	sync.mutex_lock(&testdata_build_lock) // see home_test.odin
	defer sync.mutex_unlock(&testdata_build_lock)

	root, found := find_testdata()
	if !found do testing.fail_now(t, "testdata/ not found from the working directory")
	cfg := archive.Config {
		root       = root,
		originals  = join_path(root, "originals"),
		scans      = join_path(root, "scans"),
		cache      = join_path(root, "cache"),
		jobs       = 1,
		site_title = "BuckBreaker",
		base_url   = "https://buckbreaker.com",
		out        = join_path(root, "out", "site"),
	}

	testing.expect(t, build_site(cfg), "build failed")
	testing.expect(t, check_site(cfg), "link check found broken links")

	got := make(map[string]string)
	collect_snapshot(cfg.out, "", &got)
	if redirects, err := os.read_entire_file(join_path(root, "deploy", "redirects.map"), context.allocator); err == nil {
		got["deploy/redirects.map"] = string(redirects)
	}
	testing.expect(t, len(got) > 10, "suspiciously few files built")

	expected_dir := join_path(root, "expected")
	if os.get_env("NEWSARCHIVE_UPDATE_SNAPSHOTS", context.allocator) != "" {
		os.remove_all(expected_dir)
		for rel, text in got {
			path := join_path(expected_dir, rel)
			ensure_dir(filepath.dir(path))
			write_text(path, text)
		}
		fmt.printfln("updated %d snapshot files in testdata/expected", len(got))
		return
	}

	want := make(map[string]string)
	collect_snapshot(expected_dir, "", &want)
	if len(want) == 0 {
		testing.fail_now(t, "no snapshots yet: run with NEWSARCHIVE_UPDATE_SNAPSHOTS=1")
	}

	problems := make([dynamic]string)
	for rel, text in got {
		w, ok := want[rel]
		if !ok {
			append(&problems, fmt.aprintf("new file %s", rel))
		} else if w != text {
			append(&problems, fmt.aprintf("%s differs: %s", rel, first_difference(w, text)))
		}
	}
	for rel in want do if rel not_in got do append(&problems, fmt.aprintf("missing file %s", rel))
	slice.sort(problems[:])
	for p in problems do testing.expect(t, false, p)
	if len(problems) > 0 {
		testing.expect(t, false, "if the change is intended: NEWSARCHIVE_UPDATE_SNAPSHOTS=1 odin test generator, then review git diff testdata/expected")
	}
}

// Walks up from the working directory to the folder holding testdata/papers.toml.
find_testdata :: proc() -> (root: string, ok: bool) {
	dir, err := os.get_working_directory(context.allocator)
	if err != nil do return "", false
	for {
		candidate := join_path(dir, "testdata")
		if os.exists(join_path(candidate, "papers.toml")) do return candidate, true
		parent := filepath.dir(dir)
		if parent == dir do return "", false
		dir = parent
	}
}

// Text files the generator writes. Skips what is copied as-is (site/static) or hard-linked (img/).
collect_snapshot :: proc(dir, rel: string, out: ^map[string]string) {
	infos, err := os.read_all_directory_by_path(join_path(dir, rel) if rel != "" else dir, context.allocator)
	if err != nil do return
	for fi in infos {
		path := join_path(rel, fi.name) if rel != "" else fi.name
		if fi.type == .Directory {
			if rel == "" && (fi.name == "img" || fi.name == "css" || fi.name == "js" || fi.name == "fonts") do continue
			collect_snapshot(dir, path, out)
			continue
		}
		if fi.type != .Regular do continue
		if !(strings.has_suffix(path, ".html") || strings.has_suffix(path, ".json") || strings.has_suffix(path, ".xml") || strings.has_suffix(path, ".txt") || strings.has_suffix(path, ".map") || strings.has_suffix(path, ".csv")) do continue
		data, rerr := os.read_entire_file(join_path(dir, path), context.allocator)
		if rerr == nil do out[path] = string(data)
	}
}

// "line 12: want `…` got `…`"
first_difference :: proc(want, got: string) -> string {
	wl := strings.split_lines(want)
	gl := strings.split_lines(got)
	for i in 0 ..< max(len(wl), len(gl)) {
		w := wl[i] if i < len(wl) else "<end of file>"
		g := gl[i] if i < len(gl) else "<end of file>"
		if w != g do return fmt.aprintf("line %d: want %q got %q", i + 1, clip(w), clip(g))
	}
	return "only line endings differ"
}

clip :: proc(s: string) -> string {
	return s if len(s) <= 120 else fmt.aprintf("%s…", s[:120])
}
