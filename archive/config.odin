package archive

// newsarchive.toml: machine-local paths and settings (in git; contains no secrets).

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

Config :: struct {
	root:      string, // repo root (folder holding newsarchive.toml)
	originals: string, // old Hugo-era PDFs, never modified
	scans:     string, // canonical single-page PDFs (+ issues/)
	cache:     string, // derived images and OCR text
	jobs:      int,
	site_title: string,
	base_url:  string, // no trailing slash
	out:       string, // absolute output folder for the site
	feature:   string, // "YYYY-MM": the month the home page features; "" for none
	feature_intro: string, // the home page's opening paragraph for that month
	hero_title: string, // home page: the big opening line; "" for no hero
	home_title: string, // home page: the whole <title> and the description's lead; "" for the site title
	hero_lede:  string, // home page: the paragraph under it
	hero_issue: string, // home page: "YYYY-MM-DD", the issue on the hero's card and its first button
	analytics: string, // Google Analytics measurement ID (G-...); "" for none
	edit_link: string, // article "Edit this page" link; {path} is the file's path from the repo root; "" for none
	featured_securities: []string, // home page: securities.toml ids featured on it, in order
	shelves:   []string, // home page with a hero: shelves of front pages, "# Title | note" then "YYYY-MM-DD paper Label"
	home_stocks: []string, // home page with a hero: securities.toml ids on the small price cards
	home_stories: []string, // home page with a hero: articles to read ("YYYY/MM/DD/paper/slug")
	reel:      []string, // home page with a hero: front pages ("YYYY-MM-DD paper") on the microfilm reader
}

// The strings of a list; empty when the key is missing.
@(private = "file")
string_list :: proc(t: ^Table, key: string) -> []string {
	list := make([dynamic]string)
	if v, has := toml_get(t, key); has {
		if arr, is := v.([]Value); is do for item in arr do if str, ok := item.(string); ok && str != "" do append(&list, str)
	}
	return list[:]
}

// Finds newsarchive.toml in the current folder or a parent and loads it.
config_load :: proc(allocator := context.allocator) -> (cfg: Config, ok: bool) {
	context.allocator = allocator
	dir, err := os.get_working_directory(allocator)
	if err != nil {
		fmt.eprintln("cannot read working directory:", err)
		return {}, false
	}
	for {
		candidate, _ := filepath.join({dir, "newsarchive.toml"}, allocator)
		if os.exists(candidate) {
			cfg.root = dir
			data, rerr := os.read_entire_file(candidate, allocator)
			if rerr != nil {
				fmt.eprintln("cannot read", candidate, rerr)
				return {}, false
			}
			t, perr := toml_parse(string(data))
			if e, has := perr.?; has {
				fmt.eprintfln("%s:%d: %s", candidate, e.line, e.message)
				return {}, false
			}
			cfg.originals = expand_home(toml_string(t, "paths.originals"))
			cfg.scans = expand_home(toml_string(t, "paths.scans"))
			cfg.cache = expand_home(toml_string(t, "paths.cache"))
			cfg.jobs = int(toml_int(t, "jobs", 0))
			cfg.site_title = toml_string(t, "site.title", "BuckBreaker")
			cfg.base_url = strings.trim_right(toml_string(t, "site.base_url", "https://buckbreaker.com"), "/")
			cfg.feature = toml_string(t, "site.feature")
			cfg.feature_intro = toml_string(t, "site.feature_intro")
			cfg.hero_title = toml_string(t, "site.hero_title")
			cfg.home_title = toml_string(t, "site.home_title")
			cfg.hero_lede = toml_string(t, "site.hero_lede")
			cfg.hero_issue = toml_string(t, "site.hero_issue")
			cfg.edit_link = toml_string(t, "site.edit_link")
			cfg.analytics = toml_string(t, "site.analytics")
			cfg.featured_securities = string_list(t, "site.featured_securities")
			cfg.shelves = string_list(t, "site.shelves")
			cfg.reel = string_list(t, "site.reel")
			cfg.home_stocks = string_list(t, "site.home_stocks")
			cfg.home_stories = string_list(t, "site.home_stories")
			out := toml_string(t, "site.out", "build/site")
			cfg.out = out if strings.has_prefix(out, "/") else strings.concatenate({dir, "/", out})
			if cfg.jobs <= 0 do cfg.jobs = os.get_processor_core_count()
			if cfg.originals == "" || cfg.scans == "" || cfg.cache == "" {
				fmt.eprintln("newsarchive.toml needs paths.originals, paths.scans and paths.cache")
				return {}, false
			}
			return cfg, true
		}
		parent := filepath.dir(dir)
		if parent == dir {
			fmt.eprintln("newsarchive.toml not found in this folder or any parent")
			return {}, false
		}
		dir = parent
	}
}

expand_home :: proc(p: string, allocator := context.allocator) -> string {
	if strings.has_prefix(p, "~/") {
		home := os.get_env("HOME", allocator)
		return strings.concatenate({home, p[1:]}, allocator)
	}
	return p
}
