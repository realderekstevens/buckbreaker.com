package generator

import "core:fmt"
import "core:mem/virtual"
import "core:os"

import "../archive"

USAGE :: `newsarchive generator

usage:
  generator survey                 read the originals, write paper-map.toml / papers.toml proposals, report
  generator import [--dry-run]     link/split originals into canonical scans (originals are never changed)
  generator derive [options]       make full.jpg, WebP sizes and OCR text for every scan page (cached)
      --no-ocr                     skip OCR
      --only <text>                only pages whose name contains <text>
      --limit <n>                  stop after <n> pages that need work
  generator build                  write the static site to build/site, then check its links
  generator check                  check every internal link in build/site
  generator crop <page> --overview           page view with a 5% grid, for drawing article boxes
  generator crop <page> --plan [--from Y]    tiles a whole page needs, with the commands
  generator crop <page> --column N [--from Y] [--to Y]   column N (1-8) in tall tiles, one wide;
      --column A-B for a banner or two-column measure as one strip
  generator crop <page> --weather            the front-page weather ear in one enlarged tile
  generator crop <page> --box x,y,w,h        that box at full resolution, in tiles (--tile 1200x640)
  generator crop <page> --to-scan x,y,w,h    a box read off the crops, as an article box on the scan
      (--snap: sides to the gutters); --to-scan A-B,Y0,Y1 for columns A-B from Y0 to Y1
  generator crop <page> --tally [--reset]    tiles and megapixels cut for the page so far
      crops come from the page turned upright (skew measured once, --skew DEG or COLS,LINES to set it)
  generator verify [<article.md> ...]        check transcribed tables (price order, sales, [?] cells)
  generator verify --quotes                  check quotes across days and papers (Net vs previous close)
  generator verify --names [<article.md> ...]   company names in the text that names.toml does not cover
  generator jumps [--date YYYY-MM-DD] [--paper P]   stories still ending "Continued on Page N"
  generator quotes <security-id> [--year Y] [--paper P] [--csv]   one security's quotes (securities.toml)
  generator quotes --search <text>           find a security id
  generator quotes --unmapped [--limit N]    printed names with no security, most shares traded first
`

main :: proc() {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil {
		fmt.eprintln("out of memory")
		os.exit(1)
	}
	context.allocator = virtual.arena_allocator(&arena)

	args := os.args[1:]
	if len(args) == 0 {
		fmt.print(USAGE)
		os.exit(2)
	}

	cfg, ok := archive.config_load()
	if !ok do os.exit(1)

	switch args[0] {
	case "survey":
		ok = survey(cfg)
	case "import":
		ok = import_scans(cfg, has_flag(args[1:], "--dry-run"))
	case "derive":
		opts := Derive_Options {
			no_ocr = has_flag(args[1:], "--no-ocr"),
			only   = flag_value(args[1:], "--only"),
		}
		if l := flag_value(args[1:], "--limit"); l != "" {
			n, nok := parse_int(l)
			if !nok {
				fmt.eprintln("--limit needs a number")
				os.exit(2)
			}
			opts.limit = n
		}
		ok = derive(cfg, opts)
	case "build":
		ok = build_site(cfg) && check_site(cfg)
	case "check":
		ok = check_site(cfg)
	case "crop":
		ok = crop_page(cfg, args[1:])
	case "verify":
		switch {
		case has_flag(args[1:], "--quotes"):
			ok = verify_quotes(cfg)
		case has_flag(args[1:], "--names"):
			ok = verify_names(cfg, args[2:])
		case:
			ok = verify_articles(cfg, args[1:])
		}
	case "quotes":
		ok = quotes_command(cfg, args[1:])
	case "jumps":
		ok = jumps_command(cfg, args[1:])
	case "-h", "--help", "help":
		fmt.print(USAGE)
	case:
		fmt.eprintf("unknown command %q\n\n%s", args[0], USAGE)
		os.exit(2)
	}
	if !ok do os.exit(1)
}

has_flag :: proc(args: []string, flag: string) -> bool {
	for a in args do if a == flag do return true
	return false
}

flag_value :: proc(args: []string, flag: string) -> string {
	for a, i in args {
		if a == flag && i + 1 < len(args) do return args[i + 1]
	}
	return ""
}

parse_int :: proc(s: string) -> (n: int, ok: bool) {
	if len(s) == 0 do return 0, false
	for c in transmute([]u8)s {
		if c < '0' || c > '9' do return 0, false
		n = n * 10 + int(c - '0')
	}
	return n, true
}
