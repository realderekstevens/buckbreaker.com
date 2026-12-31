package generator

// Company pages (DESIGN.md, X6): /companies/<names.toml id>/ for a company with more than one
// quoted security or with a filing in market-data/filings.toml. Everything about the company is on
// this one page: a box per security (common, preferred, ...), then each security in full (chart,
// statistics, tables), one table of their daily closes side by side, and the company's reports.
// The securities' own addresses, /securities/<id>/, forward to their part of the page.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

FILINGS_FILE :: "market-data/filings.toml"

Filing :: struct {
	id, company, form, filed, period, file, eps_diluted: string,
	net_sales, gross_profit, operating_profit, net_income: i64, // thousands of dollars
}

Company :: struct {
	id:         string,
	name:       ^Name,
	securities: [dynamic]^Security, // common first
	quotes:     map[string][]Quote, // security id -> its quotes
	filings:    [dynamic]Filing, // newest first
	profile:    ^Profile, // market-data/companies.toml; nil when not written yet
	reports:    ^Report_List, // market-data/report-files.toml; nil when there are none
	annuals:    [dynamic]Annual, // market-data/annual-reports.toml, oldest first
}

company_url :: proc(id: string) -> string {return fmt.aprintf("/companies/%s/", id)}

load_filings :: proc(root: string) -> (out: [dynamic]Filing, ok: bool) {
	path := join_path(root, FILINGS_FILE)
	if !os.exists(path) do return out, true
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", path, err)
		return out, false
	}
	t, perr := archive.toml_parse(string(data))
	if e, has := perr.?; has {
		fmt.eprintfln("%s:%d: %s", path, e.line, e.message)
		return out, false
	}
	ok = true
	for id, v in t {
		sub, is := v.(^archive.Table)
		if !is do continue
		f := Filing {
			id               = id,
			company          = archive.toml_string(sub, "company"),
			form             = archive.toml_string(sub, "form"),
			filed            = archive.toml_string(sub, "filed"),
			period           = archive.toml_string(sub, "period"),
			file             = archive.toml_string(sub, "file"),
			eps_diluted      = archive.toml_string(sub, "eps_diluted"),
			net_sales        = archive.toml_int(sub, "net_sales"),
			gross_profit     = archive.toml_int(sub, "gross_profit"),
			operating_profit = archive.toml_int(sub, "operating_profit"),
			net_income       = archive.toml_int(sub, "net_income"),
		}
		if f.company == "" || f.filed == "" || f.file == "" {
			fmt.eprintfln("%s: [%s] needs company, filed and file", FILINGS_FILE, id)
			ok = false
			continue
		}
		if !os.exists(join_path(root, f.file)) {
			fmt.eprintfln("%s: [%s]: %s not found", FILINGS_FILE, id, f.file)
			ok = false
			continue
		}
		append(&out, f)
	}
	slice.sort_by(out[:], proc(a, b: Filing) -> bool {return a.filed > b.filed})
	return out, ok
}

CLASS_ORDER := [?]string{"common", "class-a", "class-b", "preferred", "prior-preferred"}

class_rank :: proc(class: string) -> int {
	for c, i in CLASS_ORDER do if c == class do return i
	return len(CLASS_ORDER)
}

// Companies that get a page, by id.
gather_companies :: proc(s: ^Site, by_sec: map[string][dynamic]Quote) -> (map[string]^Company, bool) {
	out := make(map[string]^Company)
	filings, ok := load_filings(s.cfg.root)
	profiles, profiles_ok := load_profiles(s.cfg.root)
	annuals, annuals_ok := load_annuals(s.cfg.root)
	reports, reports_ok := load_report_files(s.cfg.root)
	ok = ok && profiles_ok && annuals_ok && reports_ok
	for id, list in by_sec {
		sec := s.securities.by_id[id]
		if sec == nil || sec.company == "" do continue
		c := out[sec.company]
		if c == nil {
			c = new(Company)
			c.id = sec.company
			c.name = s.names[sec.company]
			out[sec.company] = c
		}
		append(&c.securities, sec)
		c.quotes[id] = list[:]
	}
	for f in filings {
		c := out[f.company]
		if c == nil do continue
		append(&c.filings, f)
	}
	for id, p in profiles {
		if c := out[id]; c != nil {
			c.profile = p
		} else {
			fmt.eprintfln("%s: [%s] has no quoted security", PROFILES_FILE, id)
			ok = false
		}
	}
	for id, l in reports do if c := out[id]; c != nil do c.reports = l
	for a in annuals do if c := out[a.company]; c != nil do append(&c.annuals, a)
	for id, c in out {
		if len(c.securities) < 2 && len(c.filings) == 0 && c.profile == nil && len(c.annuals) == 0 && c.reports == nil {
			delete_key(&out, id)
			continue
		}
		slice.sort_by(c.securities[:], proc(a, b: ^Security) -> bool {
			if class_rank(a.class) != class_rank(b.class) do return class_rank(a.class) < class_rank(b.class)
			return a.id < b.id
		})
	}
	return out, ok
}

class_label :: proc(class: string) -> string {
	return capitalize(strings.join(strings.split(class, "-", context.temp_allocator), " ", context.temp_allocator))
}

// The securities' names on their company's page: the class, plus what sets apart two of the same
// class: the delivery ("Preferred, seller 7 days") or, failing that, the name a paper printed.
security_labels :: proc(secs: []^Security) -> []string {
	out := make([]string, len(secs))
	for sec, i in secs {
		out[i] = class_label(sec.class) if sec.class != "" else "Stock"
		if k := strings.last_index(sec.name, ", "); k >= 0 {
			tail := sec.name[k + 2:]
			if strings.has_prefix(tail, "seller ") || strings.has_prefix(tail, "cash delivery") do out[i] = fmt.aprintf("%s, %s", out[i], tail)
		}
	}
	plain := slice.clone(out)
	for sec, i in secs {
		printed := ""
		if len(sec.printed) > 0 {
			printed = sec.printed[0]
		} else {
			papers, _ := slice.map_keys(sec.printed_by_paper)
			slice.sort(papers)
			for p in papers do if forms := sec.printed_by_paper[p]; printed == "" && len(forms) > 0 do printed = forms[0]
		}
		for o, j in plain do if i != j && o == plain[i] && printed != "" {
			out[i] = fmt.aprintf("%s (%s)", plain[i], printed)
			break
		}
	}
	return out
}

// The bar under the page's heading: jumps to each security and to the reports. It stays in
// view while the page scrolls.
company_bar :: proc(b: ^strings.Builder, c: ^Company, labels: []string) {
	fmt.sbprint(b, `<nav class="company-bar jump" aria-label="On this page">`)
	if c.profile != nil do fmt.sbprint(b, `<a href="#company">The company</a>`)
	for sec, i in c.securities {
		fmt.sbprintf(b, `<a href="#%s">%s</a>`, sec.id, esc(labels[i]))
	}
	if len(c.annuals) > 0 do fmt.sbprint(b, `<a href="#accounts">Yearly accounts</a>`)
	if len(c.securities) > 1 do fmt.sbprint(b, `<a href="#closes">Closes side by side</a>`)
	if c.reports != nil do fmt.sbprint(b, `<a href="#annual-reports">Annual reports</a>`)
	if len(c.filings) > 0 do fmt.sbprint(b, `<a href="#reports">Recent filings</a>`)
	fmt.sbprint(b, `<a href="#how-to-read">How to read</a>`)
	fmt.sbprintln(b, `</nav>`)
}

millions :: proc(thousands_of_dollars: i64) -> string {
	return fmt.aprintf("$%s.%d M", thousands(int(thousands_of_dollars / 1000)), int((thousands_of_dollars % 1000) / 100))
}

// The firm daily close of a security on an ISO date, preferring the NYT's.
close_on :: proc(quotes: []Quote, date: string) -> (text: string, ok: bool) {
	for q in quotes {
		if q.period != "day" || iso_date(q.trade_date) != date do continue
		c := q.cells[.Last]
		if c.text == "" do continue
		if !ok || q.paper == "nyt" do text, ok = c.text, true
	}
	return
}

write_company :: proc(s: ^Site, c: ^Company, market: map[string]Market_Day = nil) -> bool {
	name := c.name.name if c.name != nil else c.id
	url := company_url(c.id)
	b := strings.builder_make()
	labels := security_labels(c.securities[:])
	classes := make([dynamic]string, context.temp_allocator)
	for sec in c.securities do if l := strings.to_lower(class_label(sec.class), context.temp_allocator); l != "" && !slice.contains(classes[:], l) do append(&classes, l)
	desc := fmt.aprintf("%s in 1929: daily prices, charts and statistics of its %s stock on one page, as the newspapers printed them.", name, strings.join(classes[:], ", ", context.temp_allocator))
	for sec in c.securities do sort_quotes(c.quotes[sec.id])
	first := c.securities[0]
	first_quotes := c.quotes[first.id]
	head := security_head(s, first, security_title(first), url, first_quotes, daily_quotes(first_quotes), nil)
	if len(c.filings) > 0 do desc = fmt.aprintf("%s Also its reports, with net sales, net income and earnings per share.", desc)
	ld := strings.builder_make()
	fmt.sbprintf(&ld, `[{{"@context":"https://schema.org","@type":"Organization","name":%s,"url":"%s%s","description":%s}}`, json_str(name), s.cfg.base_url, url, json_str(desc))
	for sec in c.securities do fmt.sbprintf(&ld, ",%s", security_head(s, sec, security_title(sec), security_url(sec.id), c.quotes[sec.id], daily_quotes(c.quotes[sec.id]), nil).jsonld)
	fmt.sbprint(&ld, "]")
	open_page(s, &b, {title = name, full_title = fmt.aprintf("%s stock in 1929: daily prices and charts — %s", name, s.cfg.site_title), url = url, description = desc, image = head.image, jsonld = strings.to_string(ld), crumbs = {{"Home", "/"}, {"Securities", "/securities/"}, {name, ""}}})
	fmt.sbprintfln(&b, `<h1 id="contents">%s</h1>`, esc(name))
	if c.name != nil do fmt.sbprintfln(&b, `<p class="meta"><a href="%s">Every mention in the papers →</a></p>`, name_url(c.name))

	company_bar(&b, c, labels)

	write_profile(&b, c)

	// One box per security.
	fmt.sbprintln(&b, `<div class="company-securities">`)
	dates := make([dynamic]string)
	for sec, i in c.securities {
		quotes := c.quotes[sec.id]
		daily := make([dynamic]Quote, context.temp_allocator)
		for q in quotes do if q.period == "day" do append(&daily, q)
		slice.stable_sort_by(daily[:], proc(x, y: Quote) -> bool {return iso_date(x.trade_date) < iso_date(y.trade_date)})
		for q in daily do if d := iso_date(q.trade_date); !slice.contains(dates[:], d) do append(&dates, d)
		fmt.sbprintfln(&b, `<a class="card" href="#%s">`, sec.id)
		fmt.sbprintfln(&b, `<span class="kicker">%s · %s</span>`, esc(labels[i]), esc(sec.exchange))
		if q, ok := last_printed_close(main_year(daily[:])); ok {
			fmt.sbprintfln(&b, `<span class="v">%s</span><span class="meta">last close, %s</span>`, esc(q.cells[.Last].text), iso_date(q.trade_date))
			hi, lo := q.cells[.Year_High], q.cells[.Year_Low]
			if hi.text != "" && lo.text != "" do fmt.sbprintfln(&b, `<span class="meta">%s range %s – %s</span>`, quote_year(q), esc(lo.text), esc(hi.text))
		}
		extra := ""
		if sec.ticker != "" do extra = fmt.aprintf(" · %s today", sec.ticker)
		fmt.sbprintfln(&b, `<span class="meta">%s%s</span>`, plural(len(daily), "trading day", "trading days"), esc(extra))
		fmt.sbprintln(&b, `</a>`)
	}
	fmt.sbprintln(&b, `</div>`)

	// Each security in full. Its headings go down one level, under the security's own.
	for sec, i in c.securities {
		part := strings.builder_make()
		security_body(s, &part, sec, c.quotes[sec.id], market, true) or_return
		text := strings.to_string(part)
		for r in ([][2]string{{"<h3", "<h4"}, {"</h3>", "</h4>"}, {"<h2", "<h3"}, {"</h2>", "</h3>"}}) do text, _ = strings.replace_all(text, r[0], r[1])
		fmt.sbprintfln(&b, `<section class="security" id="%s"><h2>%s</h2>`, sec.id, esc(labels[i]))
		strings.write_string(&b, text)
		fmt.sbprintln(&b, `<p class="company-bar"><a href="#contents">Back to the top</a></p></section>`)
	}

	write_accounts(s, &b, c)

	// Closes side by side.
	slice.sort(dates[:])
	if len(dates) > 0 && len(c.securities) > 1 {
		fmt.sbprintln(&b, `<h2 id="closes">Closes side by side</h2>`)
		fmt.sbprintln(&b, `<div class="table"><table class="quotes"><thead><tr><th>Date</th>`)
		for sec, i in c.securities do fmt.sbprintf(&b, `<th><a href="#%s">%s</a></th>`, sec.id, esc(labels[i]))
		fmt.sbprintln(&b, `</tr></thead><tbody>`)
		for d in dates {
			fmt.sbprintf(&b, `<tr><td>%s</td>`, d)
			for sec in c.securities {
				t, _ := close_on(c.quotes[sec.id], d)
				fmt.sbprintf(&b, `<td>%s</td>`, esc(t) if t != "" else "")
			}
			fmt.sbprintln(&b, `</tr>`)
		}
		fmt.sbprintln(&b, `</tbody></table></div>`)
		fmt.sbprintln(&b, `<p class="note">Last price as printed; a blank cell: no sale that day, or not transcribed.</p>`)
	}

	write_report_files(s, &b, c) or_return

	if len(c.filings) > 0 {
		fmt.sbprintln(&b, `<h2 id="reports">Recent filings</h2>`)
		fmt.sbprintln(&b, `<div class="table"><table class="quotes"><thead><tr><th>Filed</th><th>Form</th><th>Period</th><th>Net sales</th><th>Gross profit</th><th>Operating profit</th><th>Net income</th><th>EPS, diluted</th></tr></thead><tbody>`)
		for f in c.filings {
			eps := fmt.aprintf("$%s", f.eps_diluted) if f.eps_diluted != "" else ""
			fmt.sbprintfln(&b, `<tr><td>%s</td><td><a href="/data/%s">%s (PDF)</a></td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>`, f.filed, f.file[len("market-data/"):], esc(f.form), esc(f.period), millions(f.net_sales), millions(f.gross_profit), millions(f.operating_profit), millions(f.net_income), eps)
			dst := join_path(s.cfg.out, "data", f.file[len("market-data/"):])
			ensure_dir(parent_dir(dst)) or_return
			data, err := os.read_entire_file(join_path(s.cfg.root, f.file), context.allocator)
			if err != nil {
				fmt.eprintfln("cannot read %s: %v", f.file, err)
				return false
			}
			if err := os.write_entire_file(dst, data); err != nil {
				fmt.eprintfln("cannot write %s: %v", dst, err)
				return false
			}
		}
		fmt.sbprintln(&b, `</tbody></table></div>`)
		fmt.sbprintln(&b, `<p class="note">Figures from each filing's consolidated statement of income, for the period named. The filings are public documents of the U.S. Securities and Exchange Commission.</p>`)
	}
	write_how_to_read(&b)
	write_sources(&b, c)
	close_page(s, &b)
	return emit(s, url, &b)
}
