package generator

// survey: read the originals folder and propose paper-map.toml and papers.toml.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

Known_Paper :: struct {
	code, name, kind, place: string,
}

// Best-known details; anything blank is for the owner to fill in.
KNOWN_PAPERS := []Known_Paper {
	{"wsj", "The Wall Street Journal", "newspaper", "New York"},
	{"nyt", "The New York Times", "newspaper", "New York"},
	{"star", "The Evening Star", "newspaper", "Washington, D.C."},
	{"los-angeles-times", "Los Angeles Times", "newspaper", "Los Angeles"},
	{"washington-post", "The Washington Post", "newspaper", "Washington, D.C."},
	{"chicago-daily-tribune", "Chicago Daily Tribune", "newspaper", "Chicago"},
	{"st-louis-post-dispatch", "St. Louis Post-Dispatch", "newspaper", "St. Louis"},
	{"atlanta-constitution", "The Atlanta Constitution", "newspaper", "Atlanta"},
	{"united-states-daily", "The United States Daily", "newspaper", "Washington, D.C."},
	{"rushville-daily-republican", "The Daily Republican (Rushville)", "newspaper", "Rushville, Indiana"},
	{"boletin-oficial", "Boletín Oficial de la República Argentina", "newspaper", "Buenos Aires"},
	{"christian-science-monitor", "The Christian Science Monitor", "newspaper", "Boston"},
	{"daily-worker", "The Daily Worker", "newspaper", "New York"},
	{"new-castle-news", "New Castle News", "newspaper", "New Castle, Pennsylvania"},
	{"santa-ana-daily-evening-register", "Santa Ana Daily Evening Register", "newspaper", "Santa Ana, California"},
	{"lincoln-star", "The Lincoln Star", "newspaper", "Lincoln, Nebraska"},
	{"east-liverpool-review", "East Liverpool Review", "newspaper", "East Liverpool, Ohio"},
	{"kingston-daily-freeman", "Kingston Daily Freeman", "newspaper", "Kingston, New York"},
	{"gettysburg-times", "Gettysburg Times", "newspaper", "Gettysburg, Pennsylvania"},
	{"hope-star", "Hope Star", "newspaper", "Hope, Arkansas"},
	{"edmonton-bulletin", "Edmonton Bulletin", "newspaper", "Edmonton, Alberta"},
	{"mcgill-daily", "The McGill Daily", "newspaper", "Montreal"},
	{"irish-times", "The Irish Times", "newspaper", "Dublin"},
	{"hong-kong-telegraph", "The Hong Kong Telegraph", "newspaper", "Hong Kong"},
	{"china-mail", "The China Mail", "newspaper", "Hong Kong"},
	{"time", "Time", "magazine", "New York"},
	{"printers-ink", "Printers' Ink", "magazine", "New York"},
	{"national-geographic", "National Geographic", "magazine", "Washington, D.C."},
	{"far-eastern-review", "The Far Eastern Review", "magazine", ""},
	{"classical-world", "The Classical Weekly", "journal", ""},
	{"journal-of-education", "Journal of Education", "journal", "Boston"},
	{"rock-products", "Rock Products", "journal", "Chicago"},
	{"american-dyestuff-reporter", "American Dyestuff Reporter", "journal", "New York"},
	{"chemical-business", "Chemical Business", "journal", ""},
	{"linns-stamp-news", "Linn's Stamp News", "newspaper", ""},
	{"federal-reserve-bank-of-minneapolis-monthly-review", "Federal Reserve Bank of Minneapolis Monthly Review", "journal", "Minneapolis"},
}

Survey :: struct {
	originals:     []archive.Original,
	tags:          map[string]int, // tag -> page files
	untagged:      map[string][dynamic]int, // date -> pages
	issues_split:  [dynamic]archive.Original, // whole issue that also exists as split pages
	issues_whole:  [dynamic]archive.Original, // whole issue only: must be split
	whole_pages:   map[string]int, // file -> page count (issues_whole + odd)
	odd:           [dynamic]archive.Original,
	bad_dates:     [dynamic]string,
}

run_survey :: proc(cfg: archive.Config) -> (s: Survey, ok: bool) {
	names := list_files(cfg.originals) or_return
	s.originals = make([]archive.Original, len(names))
	page_keys := make(map[string]bool) // "date|tag" that have split pages
	for name, i in names {
		o := archive.parse_original(name)
		s.originals[i] = o
		if o.kind == .Page {
			page_keys[fmt.aprintf("%s|%s", o.date.raw, o.tag)] = true
		}
	}
	for o in s.originals {
		if o.kind != .Odd && !archive.date_valid(o.date) {
			append(&s.bad_dates, o.file)
		}
		switch o.kind {
		case .Page:
			if o.tag == "" {
				key := o.date.raw
				if key not_in s.untagged do s.untagged[key] = make([dynamic]int)
				append(&s.untagged[key], o.page)
			} else {
				s.tags[o.tag] += 1
			}
		case .Issue:
			if page_keys[fmt.aprintf("%s|%s", o.date.raw, o.tag)] {
				append(&s.issues_split, o)
			} else {
				append(&s.issues_whole, o)
			}
		case .Odd:
			if strings.has_suffix(o.file, ".md") do continue
			append(&s.odd, o)
		}
	}
	for o in s.issues_whole {
		n, _ := pdf_page_count(join_path(cfg.originals, o.file))
		s.whole_pages[o.file] = n
		s.tags[o.tag] += 0
	}
	for o in s.odd {
		n, _ := pdf_page_count(join_path(cfg.originals, o.file))
		s.whole_pages[o.file] = n
	}
	return s, true
}

// Recognises "<tag>_YYYY-MM-DD.pdf".
odd_guess :: proc(file: string) -> (tag: string, date: archive.Date, ok: bool) {
	if !strings.has_suffix(file, ".pdf") do return
	stem := file[:len(file) - 4]
	us := strings.last_index_byte(stem, '_')
	if us <= 0 do return
	d := archive.parse_date_prefix(stem[us + 1:]) or_return
	if len(stem) - us - 1 != 10 do return
	return stem[:us], d, true
}

survey :: proc(cfg: archive.Config) -> bool {
	s := run_survey(cfg) or_return

	map_path := join_path(cfg.root, "paper-map.toml")
	if os.exists(map_path) do map_path = join_path(cfg.root, "paper-map.proposed.toml")
	papers_path := join_path(cfg.root, "papers.toml")
	if os.exists(papers_path) do papers_path = join_path(cfg.root, "papers.proposed.toml")

	// ---- paper-map.toml
	b := strings.builder_make()
	fmt.sbprintln(&b, "# paper-map.toml — how old scan names become paper codes.")
	fmt.sbprintln(&b, "# Written by `generator survey`. Review it, then set approved = true.")
	fmt.sbprintln(&b, "# Until then, `generator import` skips untagged and odd files and imports only tagged ones.")
	fmt.sbprintln(&b, "")
	fmt.sbprintln(&b, "approved = false")
	fmt.sbprintln(&b, "")
	fmt.sbprintln(&b, "# Untagged scans, one line per date: date = paper code. Default is wsj.")
	fmt.sbprintln(&b, "# If one date mixes papers, override single files under [untagged_files].")
	fmt.sbprintln(&b, "[untagged]")
	dates := make([dynamic]string)
	for d in s.untagged do append(&dates, d)
	slice.sort(dates[:])
	for d in dates {
		pages := s.untagged[d]
		slice.sort(pages[:])
		note := ""
		if d == "1963-11-22" do note = "  — the old article for this date says The Evening Star (star)"
		fmt.sbprintfln(&b, "%q = \"wsj\"   # %d page(s): %v%s", d, len(pages), pages[:], note)
	}
	fmt.sbprintln(&b, "")
	fmt.sbprintln(&b, "# Single untagged files that belong to another paper, e.g.:")
	fmt.sbprintln(&b, "# \"1929-10-28-13.pdf\" = \"nyt\"")
	fmt.sbprintln(&b, "[untagged_files]")
	fmt.sbprintln(&b, "")
	fmt.sbprintln(&b, "# Old tag -> paper code, where the code differs from the tag.")
	fmt.sbprintln(&b, "# Codes use lower-case letters, digits and '-' only.")
	fmt.sbprintln(&b, "[codes]")
	tags := make([dynamic]string)
	for t in s.tags do append(&tags, t)
	slice.sort(tags[:])
	for t in tags {
		c := archive.default_code(t)
		if c != t do fmt.sbprintfln(&b, "%q = %q", t, c)
	}
	fmt.sbprintln(&b, "")
	fmt.sbprintln(&b, "# Files whose names do not follow the pattern. Each is imported as a whole issue and split into pages.")
	fmt.sbprintln(&b, "[odd]")
	for o in s.odd {
		n := s.whole_pages[o.file]
		if tag, d, ok := odd_guess(o.file); ok {
			fmt.sbprintfln(&b, "%q = {{date = %q, paper = %q}}   # %d pages", o.file, d.raw, archive.default_code(tag), n)
		} else {
			fmt.sbprintfln(&b, "# %q — %d pages; name has no full date, so it cannot be imported as one issue. Left out.", o.file, n)
		}
	}
	write_text(map_path, strings.to_string(b)) or_return

	// ---- papers.toml
	codes := make(map[string]bool)
	for t in s.tags do codes[archive.default_code(t)] = true
	for o in s.odd {
		if tag, _, ok := odd_guess(o.file); ok do codes[archive.default_code(tag)] = true
	}
	codes["wsj"] = true
	codes["star"] = true
	code_list := make([dynamic]string)
	for c in codes do append(&code_list, c)
	slice.sort(code_list[:])

	pb := strings.builder_make()
	fmt.sbprintln(&pb, "# papers.toml — one entry per publication code.")
	fmt.sbprintln(&pb, "# kind: newspaper | magazine | journal.  ocr_lang: Tesseract language (default eng).")
	fmt.sbprintln(&pb, "# Blank fields are unknown — fill them in when you know them.")
	for c in code_list {
		k := Known_Paper{code = c, kind = "newspaper"}
		found := false
		for kp in KNOWN_PAPERS {
			if kp.code == c {
				k = kp
				found = true
				break
			}
		}
		fmt.sbprintln(&pb, "")
		fmt.sbprintfln(&pb, "[papers.%s]", c)
		fmt.sbprintfln(&pb, "name = %s", archive.toml_quote(k.name if found else ""))
		fmt.sbprintfln(&pb, "kind = %q", k.kind)
		fmt.sbprintfln(&pb, "place = %s", archive.toml_quote(k.place))
		fmt.sbprintln(&pb, "ocr_lang = \"eng\"")
	}
	write_text(papers_path, strings.to_string(pb)) or_return

	// ---- report
	total_pages := 0
	for _, n in s.tags do total_pages += n
	for _, pages in s.untagged do total_pages += len(pages)
	split_pages := 0
	for o in s.issues_whole do split_pages += s.whole_pages[o.file]
	odd_pages := 0
	for o in s.odd {
		if _, _, ok := odd_guess(o.file); ok do odd_pages += s.whole_pages[o.file]
	}

	fmt.printfln("originals:            %d files in %s", len(s.originals), cfg.originals)
	fmt.printfln("single-page files:    %d  (%d untagged, across %d dates)", total_pages, untagged_count(&s), len(s.untagged))
	fmt.printfln("whole issues:         %d already split into pages (kept for download)", len(s.issues_split))
	fmt.printfln("                      %d to split, %d pages", len(s.issues_whole), split_pages)
	for o in s.issues_whole do fmt.printfln("                        %s  (%d pages)", o.file, s.whole_pages[o.file])
	fmt.printfln("odd names:            %d  (%d pages importable once approved)", len(s.odd), odd_pages)
	for o in s.odd do fmt.printfln("                        %s  (%d pages)", o.file, s.whole_pages[o.file])
	fmt.printfln("publications:         %d codes", len(code_list))
	if len(s.bad_dates) > 0 {
		fmt.printfln("IMPOSSIBLE DATES:     %d", len(s.bad_dates))
		for f in s.bad_dates do fmt.printfln("                        %s", f)
	}
	fmt.printfln("expected pages after import: about %d", total_pages + split_pages + odd_pages)
	fmt.printfln("\nwrote %s\nwrote %s", map_path, papers_path)
	return true
}

untagged_count :: proc(s: ^Survey) -> int {
	n := 0
	for _, pages in s.untagged do n += len(pages)
	return n
}
