package generator

// Company pages (DESIGN.md, X6): /companies/<names.toml id>/ for a company with more than one
// quoted security or with a filing in market-data/filings.toml. The page gathers its securities
// (common, preferred, ...) in one place: a box per security, one table of their daily closes side
// by side, and the company's reports. Each of its security pages gets a bar linking the others.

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
	for id, c in out {
		if len(c.securities) < 2 && len(c.filings) == 0 {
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

// The bar under a security page's heading: the company's other securities and its page.
company_bar :: proc(b: ^strings.Builder, c: ^Company, current: string) {
	name := c.name.name if c.name != nil else c.id
	fmt.sbprintf(b, `<p class="company-bar"><a href="%s">%s</a>:`, company_url(c.id), esc(name))
	for sec, i in c.securities {
		fmt.sbprint(b, " · " if i > 0 else " ")
		if sec.id == current {
			fmt.sbprintf(b, `<strong>%s</strong>`, class_label(sec.class))
		} else {
			fmt.sbprintf(b, `<a href="%s">%s</a>`, security_url(sec.id), class_label(sec.class))
		}
	}
	if len(c.filings) > 0 do fmt.sbprintf(b, ` · <a href="%s#reports">Reports</a>`, company_url(c.id))
	fmt.sbprintln(b, `</p>`)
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

write_company :: proc(s: ^Site, c: ^Company) -> bool {
	name := c.name.name if c.name != nil else c.id
	url := company_url(c.id)
	b := strings.builder_make()
	labels := make([dynamic]string, context.temp_allocator)
	for sec in c.securities do append(&labels, strings.to_lower(class_label(sec.class), context.temp_allocator))
	desc := fmt.aprintf("%s in 1929: its %s stock side by side, day by day, as the newspapers printed them.", name, strings.join(labels[:], ", ", context.temp_allocator))
	if len(c.filings) > 0 do desc = fmt.aprintf("%s Also its reports, with net sales, net income and earnings per share.", desc)
	ld := fmt.aprintf(`{{"@context":"https://schema.org","@type":"Organization","name":%s,"url":"%s%s","description":%s}}`, json_str(name), s.cfg.base_url, url, json_str(desc))
	open_page(s, &b, {title = name, full_title = fmt.aprintf("%s: all its stocks in 1929 and its reports — %s", name, s.cfg.site_title), url = url, description = desc, jsonld = ld, crumbs = {{"Home", "/"}, {"Securities", "/securities/"}, {name, ""}}})
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(name))
	if c.name != nil do fmt.sbprintfln(&b, `<p class="meta"><a href="%s">Every mention in the papers →</a></p>`, name_url(c.name))

	// One box per security.
	fmt.sbprintln(&b, `<h2>Securities</h2>`)
	fmt.sbprintln(&b, `<div class="company-securities">`)
	dates := make([dynamic]string)
	for sec in c.securities {
		quotes := c.quotes[sec.id]
		daily := make([dynamic]Quote, context.temp_allocator)
		for q in quotes do if q.period == "day" do append(&daily, q)
		slice.stable_sort_by(daily[:], proc(x, y: Quote) -> bool {return iso_date(x.trade_date) < iso_date(y.trade_date)})
		for q in daily do if d := iso_date(q.trade_date); !slice.contains(dates[:], d) do append(&dates, d)
		fmt.sbprintfln(&b, `<a class="card" href="%s">`, security_url(sec.id))
		fmt.sbprintfln(&b, `<span class="kicker">%s · %s</span>`, class_label(sec.class), esc(sec.exchange))
		if q, ok := last_printed_close(daily[:]); ok {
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

	// Closes side by side.
	slice.sort(dates[:])
	if len(dates) > 0 && len(c.securities) > 1 {
		fmt.sbprintln(&b, `<h2>Daily closes</h2>`)
		fmt.sbprintln(&b, `<div class="table"><table class="quotes"><thead><tr><th>Date</th>`)
		for sec in c.securities do fmt.sbprintf(&b, `<th><a href="%s">%s</a></th>`, security_url(sec.id), class_label(sec.class))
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

	if len(c.filings) > 0 {
		fmt.sbprintln(&b, `<h2 id="reports">Reports</h2>`)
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
	close_page(s, &b)
	return emit(s, url, &b)
}
