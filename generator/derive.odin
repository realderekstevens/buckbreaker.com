package generator

// derive: for every scan page, make
//   cache/pages/<stem>/full.jpg     original-resolution image (lossless JPEG extract when possible)
//   cache/pages/<stem>/r1600.webp   reading size, gentle level normalisation
//   cache/pages/<stem>/t300.webp    thumbnail
//   cache/pages/<stem>/ocr.txt      Tesseract full-page text
//
// Cached: .img-key / .ocr-key hold the scan's size and modification time; matching pages are
// skipped. External tools run in parallel from a single-threaded scheduler (process_start is
// not thread-safe, so no worker threads are used).

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

import "../archive"

Derive_Options :: struct {
	no_ocr: bool,
	only:   string,
	limit:  int,
}

Step :: enum {
	List, // pdfimages -list
	Extract, // pdfimages -j  or  pdftoppm
	Encode, // rendered pages only: grayscale PGM -> full.jpg
	Reading, // magick -> r1600.webp
	Thumb, // magick -> t300.webp
	Ocr, // tesseract
	Done,
}

Job :: struct {
	page:     archive.Scan_Page,
	scan:     string,
	dir:      string,
	key:      string,
	lang:     string,
	need_img: bool,
	need_ocr: bool,
	step:     Step,
	process:  os.Process,
	running:  bool,
	rendered: bool, // pdftoppm path was used
	failed:   string,
}

derive :: proc(cfg: archive.Config, opts: Derive_Options) -> bool {
	langs := load_ocr_langs(cfg)
	names := list_files(cfg.scans) or_return

	pages_root := join_path(cfg.cache, "pages")
	ensure_dir(pages_root) or_return

	jobs := make([dynamic]^Job)
	total_pages := 0
	for name in names {
		page, ok := archive.parse_page_name(name)
		if !ok do continue
		total_pages += 1
		if opts.only != "" && !strings.contains(name, opts.only) do continue
		j := new(Job)
		j.page = page
		j.scan = join_path(cfg.scans, name)
		j.dir = join_path(pages_root, page.stem)
		j.key = scan_key(j.scan)
		j.lang = langs[page.code] or_else "eng"
		j.need_img = !(key_matches(j.dir, ".img-key", j.key) && os.exists(join_path(j.dir, "full.jpg")) && os.exists(join_path(j.dir, "r1600.webp")) && os.exists(join_path(j.dir, "t300.webp")))
		j.need_ocr = !opts.no_ocr && !(key_matches(j.dir, ".ocr-key", j.key) && os.exists(join_path(j.dir, "ocr.txt")))
		if !j.need_img && !j.need_ocr do continue
		append(&jobs, j)
		if opts.limit > 0 && len(jobs) >= opts.limit do continue
	}

	fmt.printfln("%d scan pages, %d need work (%d parallel jobs%s)", total_pages, len(jobs), cfg.jobs, ", no OCR" if opts.no_ocr else "")
	if len(jobs) == 0 do return true

	env, _ := os.environ(context.allocator)
	ocr_env := make([dynamic]string)
	append(&ocr_env, ..env)
	append(&ocr_env, "OMP_THREAD_LIMIT=1")

	start := time.now()
	next := 0
	running := make([dynamic]^Job)
	done, failed := 0, 0
	failures := make([dynamic]string)

	for next < len(jobs) || len(running) > 0 {
		for len(running) < cfg.jobs && next < len(jobs) {
			j := jobs[next]
			next += 1
			ensure_dir(j.dir)
			j.step = .List if j.need_img else .Ocr
			if advance(j, ocr_env[:]) {
				append(&running, j)
			} else {
				finish_job(j, &done, &failed, &failures, len(jobs), start)
			}
		}

		progressed := false
		for i := 0; i < len(running); {
			j := running[i]
			state, err := os.process_wait(j.process, 0)
			if err == .Timeout {
				i += 1
				continue
			}
			progressed = true
			j.running = false
			if err != nil || !state.success || state.exit_code != 0 {
				j.failed = fmt.aprintf("%v failed (exit %d, see %s/log.txt)", j.step, state.exit_code, j.dir)
			} else {
				after_step(j)
			}
			if j.failed == "" {
				j.step = Step(int(j.step) + 1)
				if advance(j, ocr_env[:]) {
					i += 1
					continue
				}
			}
			finish_job(j, &done, &failed, &failures, len(jobs), start)
			ordered_remove(&running, i)
		}
		if !progressed do time.sleep(20 * time.Millisecond)
	}

	elapsed := time.since(start)
	fmt.printfln("finished %d pages in %v, %d failed", done, elapsed, failed)
	if len(failures) > 0 {
		log := strings.join(failures[:], "\n")
		write_text(join_path(cfg.cache, "failures.txt"), log)
		fmt.printfln("failures written to %s", join_path(cfg.cache, "failures.txt"))
	}
	return failed == 0
}

finish_job :: proc(j: ^Job, done, failed: ^int, failures: ^[dynamic]string, total: int, start: time.Time) {
	done^ += 1
	status := "ok"
	if j.failed != "" {
		failed^ += 1
		status = j.failed
		append(failures, fmt.aprintf("%s: %s", j.page.stem, j.failed))
	}
	elapsed := time.duration_seconds(time.since(start))
	eta := elapsed / f64(done^) * f64(total - done^)
	fmt.printfln("[%d/%d] %s %s%s  (eta %dm)", done^, total, j.page.stem, status, " (rendered)" if j.rendered else "", int(eta / 60))
}

// Starts the process for j.step, skipping steps that are not needed.
// Returns false when the job has nothing left to run.
advance :: proc(j: ^Job, ocr_env: []string) -> bool {
	for j.step != .Done {
		switch j.step {
		case .List:
			if spawn(j, {"pdfimages", "-list", "-f", "1", "-l", "1", j.scan}, nil, join_path(j.dir, "imglist.txt")) do return true
			return false
		case .Extract:
			cmd: []string
			if single_jpeg(join_path(j.dir, "imglist.txt")) {
				cmd = {"pdfimages", "-j", "-f", "1", "-l", "1", j.scan, join_path(j.dir, "x")}
			} else {
				j.rendered = true
				cmd = {"pdftoppm", "-r", "300", "-gray", "-f", "1", "-l", "1", "-singlefile", j.scan, join_path(j.dir, "x")}
			}
			if spawn(j, cmd) do return true
			return false
		case .Encode:
			if !j.rendered {
				j.step = .Reading
				continue
			}
			if spawn(j, {"magick", join_path(j.dir, "x.pgm"), "-quality", "82", join_path(j.dir, "full.jpg")}) do return true
			return false
		case .Reading:
			full := join_path(j.dir, "full.jpg")
			if spawn(j, {"magick", "-define", "jpeg:size=3200x4200", full, "-colorspace", "Gray", "-resize", "1600x", "-contrast-stretch", "0.5%x0.5%", "-quality", "60", join_path(j.dir, "r1600.webp")}) do return true
			return false
		case .Thumb:
			if spawn(j, {"magick", join_path(j.dir, "r1600.webp"), "-resize", "300x", "-quality", "70", join_path(j.dir, "t300.webp")}) do return true
			return false
		case .Ocr:
			if !j.need_ocr {
				j.step = .Done
				continue
			}
			if spawn(j, {"tesseract", join_path(j.dir, "full.jpg"), join_path(j.dir, "ocr"), "-l", j.lang, "--psm", "3", "-c", "tessedit_do_invert=0"}, ocr_env) do return true
			return false
		case .Done:
		}
	}
	return false
}

// Work after a step's process exits successfully.
after_step :: proc(j: ^Job) {
	#partial switch j.step {
	case .Extract:
		if j.rendered {
			if !os.exists(join_path(j.dir, "x.pgm")) do j.failed = "pdftoppm wrote no image"
			return
		}
		full := join_path(j.dir, "full.jpg")
		for candidate in ([]string{"x-000.jpg"}) {
			p := join_path(j.dir, candidate)
			if os.exists(p) {
				os.remove(full)
				if err := os.rename(p, full); err != nil do j.failed = fmt.aprintf("cannot rename %s: %v", p, err)
				return
			}
		}
		j.failed = "no image was extracted"
	case .Encode:
		os.remove(join_path(j.dir, "x.pgm"))
	case .Thumb:
		write_text(join_path(j.dir, ".img-key"), j.key)
		os.remove(join_path(j.dir, "imglist.txt"))
	case .Ocr:
		write_text(join_path(j.dir, ".ocr-key"), j.key)
	}
}

// Starts a command with stderr (and stdout unless redirected) going to the page's log.txt.
spawn :: proc(j: ^Job, cmd: []string, env: []string = nil, stdout_path := "") -> bool {
	log, lerr := os.open(join_path(j.dir, "log.txt"), {.Write, .Create, .Append})
	if lerr != nil {
		j.failed = fmt.aprintf("cannot open log: %v", lerr)
		return false
	}
	defer os.close(log)
	out := log
	if stdout_path != "" {
		f, ferr := os.create(stdout_path)
		if ferr != nil {
			j.failed = fmt.aprintf("cannot create %s: %v", stdout_path, ferr)
			return false
		}
		out = f
	}
	defer if out != log do os.close(out)

	p, err := os.process_start({command = cmd, env = env, stdout = out, stderr = log})
	if err != nil {
		j.failed = fmt.aprintf("cannot start %s: %v", cmd[0], err)
		return false
	}
	j.process = p
	j.running = true
	return true
}

// True when the page holds exactly one image and it is a JPEG (soft masks don't count).
single_jpeg :: proc(list_path: string) -> bool {
	data, err := os.read_entire_file(list_path, context.allocator)
	if err != nil do return false
	text := string(data)
	images := 0
	enc := ""
	line_no := 0
	for line in strings.split_lines_iterator(&text) {
		line_no += 1
		if line_no <= 2 do continue // header
		fields := strings.fields(line)
		if len(fields) < 9 do continue
		if fields[2] == "image" {
			images += 1
			enc = fields[8]
		}
	}
	return images == 1 && enc == "jpeg"
}

scan_key :: proc(path: string) -> string {
	fi, err := os.stat(path, context.allocator)
	if err != nil do return ""
	return fmt.aprintf("%d %d", fi.size, time.to_unix_nanoseconds(fi.modification_time))
}

key_matches :: proc(dir, name, key: string) -> bool {
	data, err := os.read_entire_file(join_path(dir, name), context.allocator)
	if err != nil do return false
	return strings.trim_space(string(data)) == key
}

load_ocr_langs :: proc(cfg: archive.Config) -> map[string]string {
	langs := make(map[string]string)
	data, err := os.read_entire_file(join_path(cfg.root, "papers.toml"), context.allocator)
	if err != nil do return langs
	t, perr := archive.toml_parse(string(data))
	if perr != nil do return langs
	papers := archive.toml_table(t, "papers")
	if papers == nil do return langs
	for code, v in papers {
		if sub, ok := v.(^archive.Table); ok {
			langs[code] = archive.toml_string(sub, "ocr_lang", "eng")
		}
	}
	return langs
}
