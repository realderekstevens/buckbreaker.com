package generator

// The written part of a company page and its yearly accounts (DESIGN.md, X9): the profile from
// market-data/companies.toml (what the company was, where, and how it stood in October 1929) and
// the accounts from market-data/annual-reports.toml. The standard every page follows is in
// docs/company-pages.md; the reader's version is the "How to read this page" box.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

PROFILES_FILE :: "market-data/companies.toml"
ANNUAL_FILE :: "market-data/annual-reports.toml"

Profile :: struct {
	business, founded, headquarters, operations, head, control, today: string,
	about, october_1929:                                               string,
	sources:                                                           []string, // "label | address"
}

Account_Line :: enum {
	Net_Sales,
	Cost_Of_Sales,
	Expenses,
	Other_Income,
	Income_Tax,
	Net_Income,
	Preferred_Dividends,
	Common_Dividends,
	Common_Shares,
	Cash,
	Receivables,
	Inventories,
	Other_Assets,
	Plant,
	Total_Assets,
	Current_Liabilities,
	Funded_Debt,
	Capital_And_Surplus,
}

Annual :: struct {
	id, company, year_end, source, note: string,
	v:                                   [Account_Line]i64,
	has:                                 [Account_Line]bool,
}

load_toml_file :: proc(path: string) -> (t: ^archive.Table, ok: bool) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("cannot read %s: %v", path, err)
		return nil, false
	}
	perr: Maybe(archive.Toml_Error)
	t, perr = archive.toml_parse(string(data))
	if e, has := perr.?; has {
		fmt.eprintfln("%s:%d: %s", path, e.line, e.message)
		return nil, false
	}
	return t, true
}

load_profiles :: proc(root: string) -> (out: map[string]^Profile, ok: bool) {
	path := join_path(root, PROFILES_FILE)
	if !os.exists(path) do return out, true
	t := load_toml_file(path) or_return
	ok = true
	for id, v in t {
		sub, is := v.(^archive.Table)
		if !is do continue
		p := new(Profile)
		str :: proc(t: ^archive.Table, key: string) -> string {return archive.toml_string(t, key)}
		p^ = {
			business     = str(sub, "business"),
			founded      = str(sub, "founded"),
			headquarters = str(sub, "headquarters"),
			operations   = str(sub, "operations"),
			head         = str(sub, "head"),
			control      = str(sub, "control"),
			today        = str(sub, "today"),
			about        = str(sub, "about"),
			october_1929 = str(sub, "october_1929"),
			sources      = toml_strings(sub, "sources"),
		}
		for f in ([][2]string{{"business", p.business}, {"founded", p.founded}, {"headquarters", p.headquarters}, {"operations", p.operations}, {"about", p.about}, {"october_1929", p.october_1929}}) do if f[1] == "" {
			fmt.eprintfln("%s: [%s] needs %s", PROFILES_FILE, id, f[0])
			ok = false
		}
		// Every [n] must point to a source, and every source must be used.
		all := strings.join({p.business, p.founded, p.headquarters, p.operations, p.head, p.control, p.today, p.about, p.october_1929}, " ")
		for _, i in p.sources do if !strings.contains(all, fmt.tprintf("[%d]", i + 1)) {
			fmt.eprintfln("%s: [%s]: source %d is not cited", PROFILES_FILE, id, i + 1)
			ok = false
		}
		for n in len(p.sources) + 1 ..= len(p.sources) + 9 do if strings.contains(all, fmt.tprintf("[%d]", n)) {
			fmt.eprintfln("%s: [%s]: no source %d", PROFILES_FILE, id, n)
			ok = false
		}
		out[id] = p
	}
	return
}

// What does not add up in a year's accounts; "" when all is well or a line is missing.
annual_problem :: proc(a: ^Annual) -> string {
	sum :: proc(a: ^Annual, plus, minus: []Account_Line, total: Account_Line) -> bool {
		n: i64
		for l in plus {
			if !a.has[l] do return true
			n += a.v[l]
		}
		for l in minus {
			if !a.has[l] do return true
			n -= a.v[l]
		}
		return !a.has[total] || abs(n - a.v[total]) <= 3
	}
	if !sum(a, {.Net_Sales, .Other_Income}, {.Cost_Of_Sales, .Expenses, .Income_Tax}, .Net_Income) do return "the income lines do not add up to net_income"
	if !sum(a, {.Cash, .Receivables, .Inventories, .Other_Assets, .Plant}, {}, .Total_Assets) do return "the assets do not add up to total_assets"
	if !sum(a, {.Current_Liabilities, .Funded_Debt, .Capital_And_Surplus}, {}, .Total_Assets) do return "liabilities and capital do not add up to total_assets"
	return ""
}

load_annuals :: proc(root: string) -> (out: [dynamic]Annual, ok: bool) {
	path := join_path(root, ANNUAL_FILE)
	if !os.exists(path) do return out, true
	t := load_toml_file(path) or_return
	ok = true
	for id, v in t {
		sub, is := v.(^archive.Table)
		if !is do continue
		a := Annual {
			id       = id,
			company  = archive.toml_string(sub, "company"),
			year_end = archive.toml_string(sub, "year_end"),
			source   = archive.toml_string(sub, "source"),
			note     = archive.toml_string(sub, "note"),
		}
		for l in Account_Line {
			key := strings.to_lower(fmt.tprint(l))
			_, a.has[l] = archive.toml_key(sub, key)
			a.v[l] = archive.toml_int(sub, key)
		}
		problem := annual_problem(&a)
		if a.company == "" || len(a.year_end) != 10 || a.source == "" do problem = "needs company, year_end and source"
		if problem != "" {
			fmt.eprintfln("%s: [%s]: %s", ANNUAL_FILE, id, problem)
			ok = false
		}
		append(&out, a)
	}
	slice.sort_by(out[:], proc(a, b: Annual) -> bool {return a.year_end < b.year_end})
	return
}

// Escaped text with each [n] turned into a link to the n-th source.
cited :: proc(text: string) -> string {
	out := esc(text)
	out, _ = strings.replace_all(out, " [", "[")
	out, _ = strings.replace_all(out, "][", "]<sup>,</sup>[")
	for n in 1 ..= 20 {
		mark := fmt.tprintf("[%d]", n)
		if strings.contains(out, mark) do out, _ = strings.replace_all(out, mark, fmt.tprintf(`<sup><a href="#source-%d">%d</a></sup>`, n, n))
	}
	return out
}

source_link :: proc(source: string) -> string {
	i := strings.last_index(source, " | ")
	if i < 0 do return esc(source)
	return fmt.aprintf(`<a href="%s">%s</a>`, esc(source[i + 3:]), esc(source[:i]))
}

// The accounts an investor could have in October 1929: the last year that ended before it.
known_in_october :: proc(annuals: []Annual) -> ^Annual {
	best: ^Annual
	for &a in annuals do if a.year_end < "1929-10" do best = &a
	return best
}

// Net profit left for each common share after the preferred dividends.
earnings_per_share :: proc(a: ^Annual) -> (f64, bool) {
	if a == nil || !a.has[.Net_Income] || !a.has[.Preferred_Dividends] || a.v[.Common_Shares] <= 0 do return 0, false
	return f64(a.v[.Net_Income] - a.v[.Preferred_Dividends]) / f64(a.v[.Common_Shares]), true
}

write_profile :: proc(b: ^strings.Builder, c: ^Company) {
	p := c.profile
	if p == nil do return
	fmt.sbprintln(b, `<section class="profile" id="company"><div class="profile-text">`)
	fmt.sbprintfln(b, `<h2>The company</h2><p>%s</p>`, cited(p.about))
	fmt.sbprintfln(b, `<h2>In October 1929</h2><p>%s</p></div>`, cited(p.october_1929))
	fmt.sbprintln(b, `<dl class="facts">`)
	row :: proc(b: ^strings.Builder, k, v: string) {if v != "" do fmt.sbprintfln(b, `<div><dt>%s</dt><dd>%s</dd></div>`, k, v)}
	row(b, "Business", cited(p.business))
	row(b, "Founded", cited(p.founded))
	row(b, "Head office", cited(p.headquarters))
	row(b, "Operations", cited(p.operations))
	row(b, "President", cited(p.head))
	row(b, "Control", cited(p.control))
	if a := known_in_october(c.annuals[:]); a != nil {
		y := a.year_end[:4]
		money :: proc(b: ^strings.Builder, a: ^Annual, l: Account_Line, label: string) {if a.has[l] do row(b, label, short_dollars(f64(a.v[l])) if a.v[l] != 0 else "None")}
		money(b, a, .Net_Sales, fmt.aprintf("Sales, %s", y))
		money(b, a, .Net_Income, fmt.aprintf("Net profit, %s", y))
		money(b, a, .Funded_Debt, fmt.aprintf("Bonds, end of %s", y))
	}
	row(b, "Today", cited(p.today))
	fmt.sbprintln(b, `</dl></section>`)
}

ACCOUNT_ROWS := [?]struct {
	line:  Account_Line,
	label: string,
	group: string, // a heading above the row
} {
	{.Net_Sales, "Net sales", "The year"},
	{.Cost_Of_Sales, "Cost of what was sold", ""},
	{.Expenses, "Shipping, selling and office expenses", ""},
	{.Other_Income, "Other income, net", ""},
	{.Income_Tax, "Federal income tax", ""},
	{.Net_Income, "Net profit", ""},
	{.Preferred_Dividends, "Dividends on preferred stocks", ""},
	{.Common_Dividends, "Dividends on common stock", ""},
	{.Cash, "Cash", "What it owned at the year's end"},
	{.Receivables, "Owed by customers", ""},
	{.Inventories, "Materials and goods in stock", ""},
	{.Plant, "Plant and property, after depreciation", ""},
	{.Other_Assets, "Other", ""},
	{.Total_Assets, "Total assets", ""},
	{.Current_Liabilities, "Due within a year", "What it owed, and what was left"},
	{.Funded_Debt, "Bonds and other long-term debt", ""},
	{.Capital_And_Surplus, "Stockholders' capital and surplus", ""},
}

write_accounts :: proc(s: ^Site, b: ^strings.Builder, c: ^Company) {
	if len(c.annuals) == 0 do return
	fmt.sbprintln(b, `<section class="accounts"><h2 id="accounts">Yearly accounts</h2>`)
	fmt.sbprintln(b, `<p>From the company's yearly reports, in dollars of the time. In October 1929 the latest full year anyone could look up was 1928; the 1929 accounts came out in 1930.</p>`)
	last := &c.annuals[len(c.annuals) - 1]
	real := 0.0
	if s.has_cpi do if v, _ := cpi_at(s.cpi, last.year_end); v > 0 do real = s.cpi.last_value / v
	fmt.sbprint(b, `<div class="table"><table class="quotes accounts-table"><thead><tr><th></th>`)
	for a in c.annuals do fmt.sbprintf(b, `<th>%s</th>`, a.year_end[:4])
	if real > 0 do fmt.sbprintf(b, `<th>%s in %s dollars</th>`, last.year_end[:4], s.cpi.last_month[:4])
	fmt.sbprintln(b, `</tr></thead><tbody>`)
	cols := len(c.annuals) + 1 + (1 if real > 0 else 0)
	for r in ACCOUNT_ROWS {
		if r.group != "" do fmt.sbprintfln(b, `<tr class="group"><th colspan="%d">%s</th></tr>`, cols, r.group)
		any := false
		for a in c.annuals do any |= a.has[r.line]
		if !any do continue
		total := r.line == .Net_Income || r.line == .Total_Assets
		fmt.sbprintf(b, `<tr%s><th scope="row">%s</th>`, ` class="total"` if total else "", r.label)
		cell :: proc(a: ^Annual, l: Account_Line, by: f64) -> string {
			if !a.has[l] do return "–"
			return whole_dollars(f64(a.v[l])) if by == 1 else short_dollars(f64(a.v[l]) * by)
		}
		for &a in c.annuals do fmt.sbprintf(b, `<td>%s</td>`, cell(&a, r.line, 1) if a.v[r.line] != 0 || !a.has[r.line] else "none")
		if real > 0 do fmt.sbprintf(b, `<td>%s</td>`, cell(last, r.line, real) if last.v[r.line] != 0 || !last.has[r.line] else "none")
		fmt.sbprintln(b, `</tr>`)
	}
	// Worked out from the lines above.
	fmt.sbprintfln(b, `<tr class="group"><th colspan="%d">Worked out from these</th></tr>`, cols)
	ratio :: proc(b: ^strings.Builder, c: ^Company, label: string, real: bool, f: proc(a: ^Annual) -> string) {
		fmt.sbprintf(b, `<tr><th scope="row">%s</th>`, label)
		for &a in c.annuals do fmt.sbprintf(b, `<td>%s</td>`, f(&a))
		if real do fmt.sbprint(b, `<td></td>`)
		fmt.sbprintln(b, `</tr>`)
	}
	ratio(b, c, "Net profit on each dollar of sales", real > 0, proc(a: ^Annual) -> string {
		if !a.has[.Net_Income] || a.v[.Net_Sales] <= 0 do return "–"
		return fmt.aprintf("%.1f¢", 100 * f64(a.v[.Net_Income]) / f64(a.v[.Net_Sales]))
	})
	ratio(b, c, "Net profit per common share", real > 0, proc(a: ^Annual) -> string {
		e, ok := earnings_per_share(a)
		return fmt.aprintf("$%.2f", e) if ok else "–"
	})
	ratio(b, c, "Current assets for each dollar due within a year", real > 0, proc(a: ^Annual) -> string {
		if !a.has[.Cash] || !a.has[.Receivables] || !a.has[.Inventories] || a.v[.Current_Liabilities] <= 0 do return "–"
		return fmt.aprintf("$%.2f", f64(a.v[.Cash] + a.v[.Receivables] + a.v[.Inventories]) / f64(a.v[.Current_Liabilities]))
	})
	fmt.sbprintln(b, `</tbody></table></div>`)
	for a in c.annuals do if a.note != "" do fmt.sbprintfln(b, `<p class="note">%s</p>`, esc(a.note))
	fmt.sbprint(b, `<p class="note">Profit per common share: net profit less the preferred dividends, divided by the common shares at the year's end. Sources: `)
	for a, i in c.annuals do fmt.sbprintf(b, "%s%s", "; " if i > 0 else "", source_link(a.source))
	fmt.sbprintln(b, `</p>`)

	// The common stock's price against the profit known at the time.
	known := known_in_october(c.annuals[:])
	eps, ok := earnings_per_share(known)
	if !ok || eps <= 0 || c.securities[0].class != "common" {
		fmt.sbprintln(b, `</section>`)
		return
	}
	days := one_per_day(main_year(daily_quotes(c.quotes[c.securities[0].id])))
	rows := 0
	for d in CRASH_DAYS do for q in days do if iso_date(q.trade_date) == d[0] && q.cells[.Last].has {
		if rows == 0 {
			fmt.sbprintfln(b, `<h3>The price against the profit</h3><p>How many years of %s profit a buyer of the common stock was paying for: the close divided by $%.2f a share.</p>`, known.year_end[:4], eps)
			fmt.sbprintln(b, `<div class="table"><table class="quotes"><thead><tr><th>Date</th><th></th><th>Close</th><th>Years of profit</th></tr></thead><tbody>`)
		}
		rows += 1
		fmt.sbprintfln(b, `<tr><td>%s</td><td>%s</td><td>%s</td><td>%.1f</td></tr>`, day_link(q), d[1], esc(q.cells[.Last].text), q.cells[.Last].value / eps)
	}
	if rows > 0 do fmt.sbprintln(b, `</tbody></table></div>`)
	fmt.sbprintln(b, `</section>`)
}

// What a kind of stock is, for a security without `terms` of its own.
class_terms :: proc(class: string) -> string {
	switch class {
	case "common":
		return "The owners' shares: they get what is left after every other claim is paid."
	case "class-a", "class-b":
		return "One of two classes of the company's stock. The classes differ in dividends or votes."
	case "preferred":
		return "Paid a set dividend before the common stock gets any."
	case "prior-preferred":
		return "Paid its set dividend first, ahead of the other preferred stock and the common."
	}
	return ""
}

write_how_to_read :: proc(b: ^strings.Builder) {
	fmt.sbprintln(b, `<details class="how-to-read" id="how-to-read"><summary>How to read this page</summary><dl>
<dt>Prices</dt><dd>Dollars a share, in eighths, as the newspapers printed them. Last is the day's closing price; Net is the change from the previous close.</dd>
<dt>Sales</dt><dd>Shares traded that day.</dd>
<dt>Bid and Ask</dt><dd>What buyers offered and sellers wanted at the close.</dd>
<dt>Market</dt><dd>The median move of every NYSE stock in that day's table: half the stocks did better, half did worse. It is not an index.</dd>
<dt>[?] and faded days</dt><dd>A figure that was hard to read on the scan. It is shown but left out of every calculation.</dd>
<dt>Highlighted cells</dt><dd>Two papers printed different figures for the same day.</dd>
<dt>Statistics</dt><dd>Worked out from the days on file, within one year. Days not yet transcribed are not counted.</dd>
<dt>Market value</dt><dd>The closing price times the number of shares. One share count is used for the whole year.</dd>
<dt>Today's dollars</dt><dd>Prices of the time adjusted by the U.S. consumer price index.</dd>
<dt>Accounts</dt><dd>Copied from the company's report or a business manual of the time, and checked to add up. Small raised numbers lead to the sources.</dd>
</dl></details>`)
}

write_sources :: proc(b: ^strings.Builder, c: ^Company) {
	if c.profile == nil || len(c.profile.sources) == 0 do return
	fmt.sbprintln(b, `<h2 id="sources">Sources</h2><ol class="sources">`)
	for src, i in c.profile.sources do fmt.sbprintfln(b, `<li id="source-%d">%s</li>`, i + 1, source_link(src))
	fmt.sbprintln(b, `</ol>`)
}
