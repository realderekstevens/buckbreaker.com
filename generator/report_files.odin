package generator

// "Annual reports" on a company page (DESIGN.md, X10): the company's yearly reports as PDF files,
// listed in market-data/report-files.toml. The files themselves are outside git (paths.reports).

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

import "../archive"

REPORT_FILES :: "market-data/report-files.toml"

Report_File :: struct {
	year, label, file, source_file: string, // label: "" for the annual report itself
	pages, bytes:                   int,
	on_site:                        bool,
}

Report_List :: struct {
	source, source_name: string, // the address the files came from, with a slash at the end
	files:               [dynamic]Report_File, // oldest first
}

parse_report_line :: proc(line: string) -> (r: Report_File, ok: bool) {
	p := strings.split(line, "|")
	if len(p) != 7 do return
	for &x in p do x = strings.trim_space(x)
	r.year, r.label, r.file, r.source_file = p[0], p[1], p[2], p[6]
	r.pages = strconv.parse_int(p[3]) or_return
	r.bytes = strconv.parse_int(p[4]) or_return
	r.on_site = p[5] == "site"
	return r, len(r.year) == 4 && strings.has_suffix(r.file, ".pdf") && !strings.contains(r.file, "/") && (r.on_site || p[5] == "link")
}

load_report_files :: proc(root: string) -> (out: map[string]^Report_List, ok: bool) {
	path := join_path(root, REPORT_FILES)
	if !os.exists(path) do return out, true
	t := load_toml_file(path) or_return
	ok = true
	for id, v in t {
		sub, is := v.(^archive.Table)
		if !is do continue
		l := new(Report_List)
		l.source = archive.toml_string(sub, "source")
		l.source_name = archive.toml_string(sub, "source_name")
		for line in toml_strings(sub, "files") {
			r, good := parse_report_line(line)
			if !good || (!r.on_site && l.source == "") {
				fmt.eprintfln("%s: [%s]: cannot read %q", REPORT_FILES, id, line)
				ok = false
				continue
			}
			append(&l.files, r)
		}
		out[id] = l
	}
	return
}

// 2554716 -> "2.6 MB"
file_size :: proc(bytes: int) -> string {
	if bytes < 1_000_000 do return fmt.aprintf("%d KB", max(1, bytes / 1000))
	return fmt.aprintf("%.1f MB", f64(bytes) / 1e6)
}

write_report_files :: proc(s: ^Site, b: ^strings.Builder, c: ^Company) -> bool {
	l := c.reports
	if l == nil || len(l.files) == 0 do return true
	fmt.sbprintln(b, `<h2 id="annual-reports">Annual reports</h2>`)
	here := 0
	for r in l.files do if r.on_site do here += 1
	fmt.sbprintf(b, `<p>The company's own reports, %s to %s, as PDF files.`, l.files[0].year, l.files[len(l.files) - 1].year)
	if here < len(l.files) do fmt.sbprintf(b, ` Those marked ↗ open at the %s.`, esc(l.source_name))
	fmt.sbprintln(b, `</p>`)
	decade := ""
	for r in l.files {
		if r.year[:3] != decade {
			if decade != "" do fmt.sbprintln(b, `</div>`)
			decade = r.year[:3]
			fmt.sbprintfln(b, `<h3>%s0s</h3><div class="report-files">`, decade)
		}
		url := fmt.aprintf("%s%s", l.source, r.source_file)
		if r.on_site {
			url = fmt.aprintf("/data/reports/%s/%s", c.id, r.file)
			src := join_path(s.cfg.reports, c.id, r.file)
			info, err := os.stat(src, context.temp_allocator)
			if err != nil || int(info.size) != r.bytes {
				fmt.eprintfln("%s: %s is missing or not %d bytes", REPORT_FILES, src, r.bytes)
				return false
			}
			dst := join_path(s.cfg.out, "data", "reports", c.id, r.file)
			ensure_dir(parent_dir(dst)) or_return
			if !os.exists(dst) do if err := os.link(src, dst); err != nil {
				if err := os.copy_file(dst, src); err != nil {
					fmt.eprintfln("cannot write %s: %v", dst, err)
					return false
				}
			}
		}
		fmt.sbprintf(b, `<a href="%s"><strong>%s%s</strong>`, esc(url), r.year, "" if r.on_site else " ↗")
		if r.label != "" do fmt.sbprintf(b, `<span>%s</span>`, esc(r.label))
		fmt.sbprintfln(b, `<small>%s, %s</small></a>`, plural(r.pages, "page", "pages"), file_size(r.bytes))
	}
	fmt.sbprintln(b, `</div>`)
	if l.source_name != "" do fmt.sbprintfln(b, `<p class="note">Files from the %s.</p>`, esc(l.source_name))
	return true
}
