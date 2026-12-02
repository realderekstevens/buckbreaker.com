package generator

// Running external tools (poppler, ImageMagick, Tesseract).

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

// Runs a command to completion and returns its stdout. Single-threaded use only.
run_capture :: proc(cmd: []string) -> (out: string, ok: bool) {
	state, stdout, stderr, err := os.process_exec({command = cmd}, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot run %s: %v", cmd[0], err)
		return "", false
	}
	if !state.success || state.exit_code != 0 {
		fmt.eprintfln("%s failed (exit %d): %s", strings.join(cmd, " "), state.exit_code, strings.trim_space(string(stderr)))
		return string(stdout), false
	}
	return string(stdout), true
}

// Number of pages in a PDF, via pdfinfo.
pdf_page_count :: proc(path: string) -> (n: int, ok: bool) {
	out := run_capture({"pdfinfo", path}) or_return
	for line in strings.split_lines_iterator(&out) {
		if strings.has_prefix(line, "Pages:") {
			return parse_int(strings.trim_space(line[len("Pages:"):]))
		}
	}
	return 0, false
}

join_path :: proc(parts: ..string) -> string {
	b := strings.builder_make()
	for p, i in parts {
		if i > 0 && !strings.has_suffix(strings.to_string(b), "/") do strings.write_byte(&b, '/')
		strings.write_string(&b, p)
	}
	return strings.to_string(b)
}

// Base names of the regular files in a folder, sorted.
list_files :: proc(dir: string) -> (names: []string, ok: bool) {
	infos, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read folder %s: %v", dir, err)
		return nil, false
	}
	out := make([dynamic]string)
	for fi in infos {
		if fi.type == .Regular do append(&out, fi.name)
	}
	sort_strings(out[:])
	return out[:], true
}

sort_strings :: proc(s: []string) {
	slice.sort(s)
}

write_text :: proc(path, text: string) -> bool {
	if err := os.write_entire_file(path, text); err != nil {
		fmt.eprintfln("cannot write %s: %v", path, err)
		return false
	}
	return true
}

// Creates a folder and its parents; an existing folder is fine.
ensure_dir :: proc(path: string) -> bool {
	err := os.make_directory_all(path)
	if err == nil || err == .Exist do return true
	fmt.eprintfln("cannot create %s: %v", path, err)
	return false
}
