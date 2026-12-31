package generator

// securities.toml: which security each printed name in a quotation table refers to.
//
//   [hershey-chocolate-pf]
//   name     = "Hershey Chocolate Corporation"
//   company  = "hershey-chocolate"          # names.toml id (optional)
//   class    = "preferred"                  # common | preferred | prior-preferred | class-a …
//   exchange = "NYSE"
//   printed  = ["Hershey Choc. pf.", "Hershey Chocolate pf"]   # any paper ("Do" resolved)
//                                            # "Pub. Svc., N. J. pf. (8)": with the dividend, when
//                                            # one name covers several securities
//   printed_nyt = []                         # spellings only one paper uses
//   until    = "1929-10-26"                  # optional: the forms mean this entry only up to this
//                                            # date (old stock before a split, when the new stock
//                                            # later trades under the same name); later quotes
//                                            # fall through to the entry that lists the form plainly
//   misprinted = ["1929-10-23|Con. Cigar pr. pf.|2800"]   # optional: single rows the paper printed
//                                            # under another security's name (date|name|sales, or
//                                            # the close where the paper gives no sales);
//                                            # the article keeps the name as printed
//   shares   = 13203093                      # optional: shares outstanding, for "Market value"
//   shares_date   = "1929-12-31"             # the day the count was given for
//   shares_source = "Poor's 1930, page 328"  # where the count was read
//   checked  = false                         # true once the owner has reviewed the entry
//
// Commands:
//   generator quotes <security-id> [--year 1929] [--paper nyt] [--csv]
//   generator quotes --search <text>
//   generator quotes --unmapped [--limit 40]

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

Security :: struct {
	id, name, company, class, exchange: string,
	until:                              string, // ISO date; "" = no limit
	checked:                            bool,
	printed:                            []string, // all papers
	printed_by_paper:                   map[string][]string,
	ticker, prices:                     string, // today's ticker; a market-data price file (X4)
	splits:                             []Split, // share splits since 1929, oldest first
	splits_source:                      string,
	splits_complete:                    bool, // false: only some splits are known
	shares:                             i64, // shares outstanding in 1929 (X8); 0 = not known
	shares_date, shares_source:         string,
	terms:                              string, // what the holder is entitled to, in a sentence or two (X9)
}

// "1983-09-15 2:1": from that day one old share was `ratio` new shares.
Split :: struct {
	date:  string,
	ratio: f64,
}

Securities :: struct {
	by_id:     map[string]^Security,
	any_paper: map[string]string, // printed form -> id
	per_paper: map[string]string, // "<paper>|<printed form>" -> id
	dated:     map[string][dynamic]string, // printed form -> ids of entries with `until`
	misprint:  map[string]string, // "<date>|<printed form>|<sales, or close>" -> id
}

load_securities :: proc(root: string, names: map[string]^Name = nil) -> (secs: Securities, ok: bool) {
	path := join_path(root, "securities.toml")
	if !os.exists(path) do return secs, true
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", path, err)
		return secs, false
	}
	t, perr := archive.toml_parse(string(data))
	if e, has := perr.?; has {
		fmt.eprintfln("%s:%d: %s", path, e.line, e.message)
		return secs, false
	}
	strings_of :: proc(v: archive.Value) -> []string {
		out := make([dynamic]string)
		if arr, is := v.([]archive.Value); is {
			for item in arr do if s, sok := item.(string); sok && s != "" do append(&out, s)
		}
		return out[:]
	}
	ok = true
	for id, v in t {
		sub, is := v.(^archive.Table)
		if !is do continue
		if !archive.slug_valid(id) {
			fmt.eprintfln("securities.toml: [%s]: use lower-case letters, digits and '-'", id)
			ok = false
			continue
		}
		sec := new(Security)
		sec^ = Security {
			id       = id,
			name     = archive.toml_string(sub, "name"),
			company  = archive.toml_string(sub, "company"),
			class    = archive.toml_string(sub, "class", "common"),
			exchange = archive.toml_string(sub, "exchange"),
			checked  = archive.toml_bool(sub, "checked"),
			until    = archive.toml_string(sub, "until"),
			ticker   = archive.toml_string(sub, "ticker"),
			prices   = archive.toml_string(sub, "prices"),
			splits_source = archive.toml_string(sub, "splits_source"),
			splits_complete = archive.toml_bool(sub, "splits_complete"),
			shares = archive.toml_int(sub, "shares"),
			shares_date = archive.toml_string(sub, "shares_date"),
			shares_source = archive.toml_string(sub, "shares_source"),
			terms = archive.toml_string(sub, "terms"),
		}
		if sec.shares < 0 || (sec.shares > 0) != (sec.shares_source != "") || (sec.shares > 0) != (len(sec.shares_date) == 10) {
			fmt.eprintfln("securities.toml: [%s]: shares needs a positive number, shares_date and shares_source together", id)
			ok = false
		}
		if sec.name == "" {
			fmt.eprintfln("securities.toml: [%s] needs a name", id)
			ok = false
		}
		if sec.company != "" && names != nil && sec.company not_in names {
			fmt.eprintfln("securities.toml: [%s]: company %q is not in names.toml", id, sec.company)
			ok = false
		}
		for key, val in sub {
			if key == "splits" {
				list := make([dynamic]Split)
				for text in strings_of(val) {
					sp, sok := parse_split(text)
					if !sok {
						fmt.eprintfln("securities.toml: [%s]: split %q: write \"YYYY-MM-DD N:1\"", id, text)
						ok = false
						continue
					}
					append(&list, sp)
				}
				sec.splits = list[:]
			} else if key == "printed" {
				sec.printed = strings_of(val)
				if sec.until != "" {
					for p in sec.printed {
						list := secs.dated[p]
						append(&list, id)
						secs.dated[p] = list
					}
					continue
				}
				for p in sec.printed {
					if other, dup := secs.any_paper[p]; dup {
						fmt.eprintfln("securities.toml: %q is listed under both [%s] and [%s]", p, other, id)
						ok = false
					}
					secs.any_paper[p] = id
				}
			} else if key == "misprinted" {
				for m in strings_of(val) {
					if other, dup := secs.misprint[m]; dup {
						fmt.eprintfln("securities.toml: misprinted %q is listed under both [%s] and [%s]", m, other, id)
						ok = false
					}
					secs.misprint[m] = id
				}
			} else if strings.has_prefix(key, "printed_") {
				paper := key[len("printed_"):]
				forms := strings_of(val)
				sec.printed_by_paper[paper] = forms
				for p in forms {
					k := fmt.aprintf("%s|%s", paper, p)
					if other, dup := secs.per_paper[k]; dup {
						fmt.eprintfln("securities.toml: %q (%s) is listed under both [%s] and [%s]", p, paper, other, id)
						ok = false
					}
					secs.per_paper[k] = id
				}
			}
		}
		secs.by_id[id] = sec
	}
	return
}

// Sets q.security from the printed name: a paper's own spelling first, then any paper's.
// A form with the dividend ("Pub. Svc., N. J. pf. (8)") is tried before the bare name, for
// names a paper uses for more than one security on the same day.
map_quote :: proc(secs: ^Securities, q: ^Quote) {
	// securities.toml lists New York Stock Exchange issues. The Curb trades other companies, and
	// some under the same printed names ("Gen. Baking pf."), so its rows are not mapped (yet).
	if q.exchange == "Curb" do return
	div := strings.trim_right(strings.trim_space(q.div), "*")
	names := [2]string{fmt.tprintf("%s %s", q.resolved, div) if div != "" else "", q.resolved}
	date := iso_date(q.trade_date)
	// A paper that prints no sales is told apart by its close.
	figure := q.cells[.Sales] if q.cells[.Sales].has else q.cells[.Last]
	if len(secs.misprint) > 0 && figure.has {
		if id, has := secs.misprint[fmt.tprintf("%s|%s|%v", date, q.resolved, figure.value)]; has {
			q.security = id
			return
		}
	}
	for name in names {
		if name == "" do continue
		if ids, has := secs.dated[name]; has && q.date_found {
			// Two old stocks can share a form; the one that ends soonest is the one still trading.
			best: ^Security
			for id in ids do if sec := secs.by_id[id]; sec != nil && date <= sec.until {
				if best == nil || sec.until < best.until do best = sec
			}
			if best != nil {
				q.security = best.id
				return
			}
		}
		if id, has := secs.per_paper[fmt.tprintf("%s|%s", q.paper, name)]; has {
			q.security = id
			return
		}
		if id, has := secs.any_paper[name]; has {
			q.security = id
			return
		}
	}
}

// Every quote in articles/, mapped. Does not need scans, unlike the site build.
load_all_quotes :: proc(cfg: archive.Config) -> (quotes: []Quote, secs: Securities, ok: bool) {
	secs = load_securities(cfg.root) or_return
	root := join_path(cfg.root, "articles")
	files := make([dynamic]string)
	walk_md(root, "", &files)
	slice.sort(files[:])
	out := make([dynamic]Quote)
	for rel in files {
		data, err := os.read_entire_file(join_path(root, rel), context.allocator)
		if err != nil do continue
		a := new(archive.Article)
		perr: string
		a^, perr = archive.parse_article(rel, string(data))
		if perr != "" {
			fmt.eprintfln("articles/%s: %s", rel, perr)
			continue
		}
		extract_quotes(a, &out)
	}
	for &q in out do map_quote(&secs, &q)
	slice.stable_sort_by(out[:], proc(x, y: Quote) -> bool {return iso_date(x.trade_date) < iso_date(y.trade_date)})
	return out[:], secs, true
}

quotes_command :: proc(cfg: archive.Config, args: []string) -> bool {
	quotes, secs, ok := load_all_quotes(cfg)
	if !ok do return false
	switch {
	case has_flag(args, "--unmapped"):
		limit := 40
		if l := flag_value(args, "--limit"); l != "" do limit, _ = parse_int(l)
		Count :: struct {
			name:         string,
			rows:         int,
			sales:        f64,
		}
		counts := make(map[string]^Count)
		total, mapped := 0.0, 0.0
		rows_unmapped := 0
		for q in quotes {
			s := q.cells[.Sales].value if q.cells[.Sales].has else 0
			total += s
			if q.security != "" {
				mapped += s
				continue
			}
			rows_unmapped += 1
			c := counts[q.resolved]
			if c == nil {
				c = new(Count)
				c.name = q.resolved
				counts[q.resolved] = c
			}
			c.rows += 1
			c.sales += s
		}
		list := make([dynamic]^Count)
		for _, c in counts do append(&list, c)
		slice.sort_by(list[:], proc(x, y: ^Count) -> bool {return x.sales > y.sales if x.sales != y.sales else x.name < y.name})
		fmt.printfln("%d of %d rows unmapped; %.1f%% of shares traded mapped", rows_unmapped, len(quotes), 100 * mapped / max(total, 1))
		for c, i in list {
			if i >= limit do break
			fmt.printfln("%12s %5v  %s", thousands(int(c.sales)), c.rows, c.name)
		}
	case flag_value(args, "--search") != "":
		needle := strings.to_lower(flag_value(args, "--search"))
		ids := make([dynamic]string)
		for id, sec in secs.by_id {
			hay := strings.to_lower(strings.join({id, sec.name, strings.join(sec.printed, " ")}, " "))
			if strings.contains(hay, needle) do append(&ids, id)
		}
		slice.sort(ids[:])
		for id in ids {
			sec := secs.by_id[id]
			fmt.printfln("%-40s %s, %s%s", id, sec.name, sec.class, "" if sec.checked else "  (not reviewed)")
		}
		if len(ids) == 0 do fmt.println("no security matches; try `generator quotes --unmapped`")
	case len(args) > 0 && !strings.has_prefix(args[0], "-"):
		id := args[0]
		sec, has := secs.by_id[id]
		if !has {
			fmt.eprintfln("no security %q in securities.toml; try --search", id)
			return false
		}
		year := 0
		if y := flag_value(args, "--year"); y != "" do year, _ = parse_int(y)
		paper := flag_value(args, "--paper")
		picked := make([dynamic]Quote)
		for q in quotes {
			if q.security != id || (year != 0 && q.trade_date.year != year) || (paper != "" && q.paper != paper) do continue
			append(&picked, q)
		}
		if has_flag(args, "--csv") {
			fmt.print(quotes_csv(picked[:]))
			return true
		}
		fmt.printfln("%s: %s, %s%s", id, sec.name, sec.class, "" if sec.checked else " (not reviewed)")
		fmt.printfln("%-10s %-4s %-5s %-24s %9s %9s %9s %9s %9s %9s %10s", "date", "", "paper", "printed", "open", "high", "low", "last", "net", "1929 high", "sales")
		for q in picked {
			fmt.printfln("%-10s %-4s %-5s %-24s %9s %9s %9s %9s %9s %9s %10s", iso_date(q.trade_date), q.period, q.paper, q.printed,
				q.cells[.Open].text, q.cells[.High].text, q.cells[.Low].text, q.cells[.Last].text, q.cells[.Net].text, q.cells[.Year_High].text, q.cells[.Sales].text)
		}
		if len(picked) == 0 do fmt.println("no quotes")
	case:
		fmt.eprintln("usage: generator quotes <security-id> [--year Y] [--paper P] [--csv] | --search <text> | --unmapped [--limit N]")
		return false
	}
	return true
}

thousands :: proc(n: int) -> string {
	s := fmt.tprintf("%d", n)
	b := strings.builder_make(context.temp_allocator)
	for ch, i in s {
		if i > 0 && (len(s) - i) % 3 == 0 do strings.write_byte(&b, ',')
		strings.write_rune(&b, ch)
	}
	return strings.to_string(b)
}
