package generator

// import: originals -> canonical scans.
//
// Originals are never changed. Single pages are hard-linked (no extra disk space), whole
// issues are hard-linked into scans/issues/ and, when no split pages exist, split with
// pdfseparate. Untagged and odd files are imported only once paper-map.toml says approved = true.

import "core:fmt"
import "core:os"
import "core:strings"

import "../archive"

Paper_Map :: struct {
	approved:       bool,
	untagged:       ^archive.Table,
	untagged_files: ^archive.Table,
	codes:          ^archive.Table,
	odd:            ^archive.Table,
	misdated:       ^archive.Table, // file named for the wrong day -> the date printed on the page
}

load_paper_map :: proc(cfg: archive.Config) -> (pm: Paper_Map, ok: bool) {
	path := join_path(cfg.root, "paper-map.toml")
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s (run `generator survey` first): %v", path, err)
		return {}, false
	}
	t, perr := archive.toml_parse(string(data))
	if e, has := perr.?; has {
		fmt.eprintfln("%s:%d: %s", path, e.line, e.message)
		return {}, false
	}
	pm.approved = archive.toml_bool(t, "approved")
	pm.untagged = archive.toml_table(t, "untagged")
	pm.untagged_files = archive.toml_table(t, "untagged_files")
	pm.codes = archive.toml_table(t, "codes")
	pm.odd = archive.toml_table(t, "odd")
	pm.misdated = archive.toml_table(t, "misdated")
	return pm, true
}

Planned_Kind :: enum {
	Link_Page, // original single page -> scans/<page>
	Link_Issue, // original whole issue -> scans/issues/<issue> (already split elsewhere)
	Split_Issue, // link to issues/ and split into pages
}

Planned :: struct {
	kind:   Planned_Kind,
	source: string, // original base name
	date:   archive.Date,
	code:   string,
	page:   int,
}

Import_Stats :: struct {
	linked, already, split_issues, split_pages, skipped_unapproved, problems: int,
}

// Works out what each original becomes. Used by import.
plan_scans :: proc(cfg: archive.Config, pm: Paper_Map) -> (plan: [dynamic]Planned, problems: [dynamic]string, skipped: int, ok: bool) {
	names := list_files(cfg.originals) or_return
	plan = make([dynamic]Planned)
	problems = make([dynamic]string)

	// Which date|tag combinations have split pages.
	page_keys := make(map[string]bool)
	for name in names {
		o := archive.parse_original(name)
		if o.kind == .Page do page_keys[fmt.aprintf("%s|%s", o.date.raw, o.tag)] = true
	}

	for name in names {
		o := archive.parse_original(name)
		switch o.kind {
		case .Page, .Issue:
			code: string
			if o.tag == "" {
				if !pm.approved {
					skipped += 1
					continue
				}
				code = archive.toml_key_string(pm.untagged_files, name)
				if code == "" do code = archive.toml_key_string(pm.untagged, o.date.raw)
				if code == "" {
					append(&problems, fmt.aprintf("%s: untagged and no entry in [untagged]", name))
					continue
				}
			} else {
				code = archive.toml_key_string(pm.codes, o.tag)
				if code == "" do code = archive.default_code(o.tag)
			}
			if !archive.code_valid(code) {
				append(&problems, fmt.aprintf("%s: invalid paper code %q", name, code))
				continue
			}
			if real := archive.toml_key_string(pm.misdated, name); real != "" {
				o.date, _ = archive.parse_date_prefix(real)
			}
			if !archive.date_valid(o.date) {
				append(&problems, fmt.aprintf("%s: impossible date", name))
				continue
			}
			if o.kind == .Page {
				append(&plan, Planned{.Link_Page, name, o.date, code, o.page})
			} else if page_keys[fmt.aprintf("%s|%s", o.date.raw, o.tag)] {
				append(&plan, Planned{.Link_Issue, name, o.date, code, 0})
			} else {
				append(&plan, Planned{.Split_Issue, name, o.date, code, 0})
			}
		case .Odd:
			if strings.has_suffix(name, ".md") do continue
			entry_v, has := archive.toml_key(pm.odd, name)
			entry, is_table := entry_v.(^archive.Table)
			if !has || !is_table {
				continue // left out on purpose (commented in paper-map.toml)
			}
			if !pm.approved {
				skipped += 1
				continue
			}
			d, dok := archive.parse_date_prefix(archive.toml_string(entry, "date"))
			code := archive.toml_string(entry, "paper")
			if !dok || !archive.date_valid(d) || !archive.code_valid(code) {
				append(&problems, fmt.aprintf("%s: [odd] entry needs a valid date and paper", name))
				continue
			}
			append(&plan, Planned{.Split_Issue, name, d, code, 0})
		}
	}

	return plan, problems, skipped, true
}

import_scans :: proc(cfg: archive.Config, dry_run: bool) -> bool {
	pm := load_paper_map(cfg) or_return
	plan, problems, skipped, ok := plan_scans(cfg, pm)
	if !ok do return false
	stats: Import_Stats
	stats.skipped_unapproved = skipped

	// Duplicate targets.
	targets := make(map[string]string)
	for p in plan {
		if p.kind != .Link_Page do continue
		t := archive.page_name(p.date, p.code, p.page)
		if prev, dup := targets[t]; dup {
			append(&problems, fmt.aprintf("%s and %s both become %s", prev, p.source, t))
		} else {
			targets[t] = p.source
		}
	}

	if !dry_run {
		ensure_dir(join_path(cfg.scans, "issues")) or_return
	}

	for p in plan {
		src := join_path(cfg.originals, p.source)
		switch p.kind {
		case .Link_Page:
			dst := join_path(cfg.scans, archive.page_name(p.date, p.code, p.page))
			if targets[archive.page_name(p.date, p.code, p.page)] != p.source do continue // duplicate, reported
			link_one(src, dst, dry_run, &stats, &problems)
		case .Link_Issue:
			dst := join_path(cfg.scans, "issues", archive.issue_name(p.date, p.code))
			link_one(src, dst, dry_run, &stats, &problems)
		case .Split_Issue:
			dst := join_path(cfg.scans, "issues", archive.issue_name(p.date, p.code))
			link_one(src, dst, dry_run, &stats, &problems)
			split_issue(cfg, p, src, dry_run, &stats, &problems, targets)
		}
	}

	stats.problems = len(problems)
	verb := "would link" if dry_run else "linked"
	fmt.printfln("%s %d files (%d already in place)", verb, stats.linked, stats.already)
	fmt.printfln("split %d whole issues into %d pages", stats.split_issues, stats.split_pages)
	if stats.skipped_unapproved > 0 {
		fmt.printfln("skipped %d untagged/odd files: paper-map.toml is not approved yet", stats.skipped_unapproved)
	}
	if len(problems) > 0 {
		fmt.printfln("%d problems:", len(problems))
		for pr in problems do fmt.printfln("  %s", pr)
	}
	return len(problems) == 0
}

link_one :: proc(src, dst: string, dry_run: bool, stats: ^Import_Stats, problems: ^[dynamic]string) {
	if os.exists(dst) {
		a, aerr := os.stat(src, context.allocator)
		b, berr := os.stat(dst, context.allocator)
		if aerr == nil && berr == nil && a.inode == b.inode && a.device == b.device {
			stats.already += 1
			return
		}
		if aerr == nil && berr == nil && a.size == b.size {
			stats.already += 1 // a copy made earlier (different file system)
			return
		}
		append(problems, fmt.aprintf("%s already exists and differs from %s", dst, src))
		return
	}
	stats.linked += 1
	if dry_run do return
	if err := os.link(src, dst); err != nil {
		// different file system: copy instead
		if cerr := os.copy_file(dst, src); cerr != nil {
			append(problems, fmt.aprintf("cannot link or copy %s: %v", src, cerr))
		}
	}
}

split_issue :: proc(cfg: archive.Config, p: Planned, src: string, dry_run: bool, stats: ^Import_Stats, problems: ^[dynamic]string, targets: map[string]string) {
	n, ok := pdf_page_count(src)
	if !ok || n == 0 {
		append(problems, fmt.aprintf("%s: cannot read page count", p.source))
		return
	}
	// Already split earlier?
	all_there := true
	for i in 1 ..= n {
		name := archive.page_name(p.date, p.code, i)
		if name in targets {
			append(problems, fmt.aprintf("%s: page %d clashes with %s", p.source, i, targets[name]))
			return
		}
		if !os.exists(join_path(cfg.scans, name)) do all_there = false
	}
	if all_there {
		stats.already += n
		return
	}
	stats.split_issues += 1
	stats.split_pages += n
	if dry_run do return

	tmp := join_path(cfg.scans, fmt.aprintf(".split-%s-%s", p.date.raw, p.code))
	os.remove_all(tmp)
	if !ensure_dir(tmp) {
		append(problems, fmt.aprintf("cannot create %s", tmp))
		return
	}
	defer os.remove_all(tmp)
	if _, rok := run_capture({"pdfseparate", src, join_path(tmp, "p-%d.pdf")}); !rok {
		append(problems, fmt.aprintf("%s: pdfseparate failed", p.source))
		return
	}
	for i in 1 ..= n {
		from := join_path(tmp, fmt.aprintf("p-%d.pdf", i))
		to := join_path(cfg.scans, archive.page_name(p.date, p.code, i))
		if err := os.rename(from, to); err != nil {
			append(problems, fmt.aprintf("cannot move %s: %v", from, err))
			return
		}
	}
}
