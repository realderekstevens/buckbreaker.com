package generator

// Markets: an issue's financial data on one page (/1929/10/29/nyt/markets/), and a summary panel on
// the issue page. The data is the issue's own transcribed tables, grouped into sections by title
// (stocks, curb, bonds, unlisted, other exchanges, money, commodities, dividends), the key figures
// of its daily stock list (shares, advances and declines, most active, biggest moves), and the
// market stories beside them. Nothing here is typed in: an issue gets the page when it has tables.

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"

import "../archive"

Market_Section :: struct {
	key, name: string,
	words:     []string, // any of these in the lower-case title puts a table here
}

// In order; the first section whose words match wins.
MARKET_SECTIONS := []Market_Section {
	{"curb", "Curb Exchange", {"curb"}},
	{"bonds", "Bonds", {"bond"}},
	{"stocks", "New York Stock Exchange", {"stock exchange", "stocks"}},
	{"unlisted", "Unlisted and bank stocks", {"over-the-counter", "unlisted", "bank stocks", "insurance stocks", "trust company"}},
	{"exchanges", "Other exchanges", {"out-of-town", "boston", "chicago", "philadelphia", "baltimore", "pittsburgh", "san francisco", "los angeles", "montreal", "toronto", "mining", "london", "paris", "berlin"}},
	{"money", "Money and foreign exchange", {"foreign exchange", "money", "call loans", "bank clearings", "silver", "gold"}},
	{"commodities", "Commodities", {"grain", "wheat", "corn", "cotton", "produce", "sugar", "coffee", "rubber", "metal", "copper", "livestock", "provisions", "cocoa", "hides", "silk", "wool"}},
	{"dividends", "Dividends and notices", {"dividend", "redemption", "earnings", "called", "notice"}},
	{"other", "Other tables", {}},
}

// Tags that make a story market news.
MARKET_TAGS := []string{"crash of 1929", "stocks", "new york stock exchange", "stock market", "wall street", "banks", "bonds", "unlisted securities", "trading volume", "curb exchange", "finance", "investment trusts", "brokers", "federal reserve", "grain", "cotton"}

Issue_Markets :: struct {
	sections: [dynamic]Market_Group,
	news:     [dynamic]^archive.Article,
	days:     [dynamic]Exchange_Day, // the New York Stock Exchange first, then the Curb
}

// One exchange's daily stock list in the issue, and its figures.
Exchange_Day :: struct {
	exchange: string, // "NYSE" | "Curb", as in Quote.exchange
	name:     string,
	key:      string, // anchor on the markets page
	rows:     [dynamic]Quote, // one per issue traded
	trade:    archive.Date,
	shares:   f64,
	printed:  string, // the day's sales as printed above the stock table ("9,212,800"), if transcribed
	up, down, flat: int,
}

EXCHANGES := [?]struct {
	exchange, name, key, section: string,
}{{"NYSE", "New York Stock Exchange", "nyse-day", "stocks"}, {"Curb", "New York Curb Exchange", "curb-day", "curb"}}

Market_Group :: struct {
	section:  Market_Section,
	articles: [dynamic]^archive.Article,
}

market_section :: proc(a: ^archive.Article) -> Market_Section {
	t := strings.to_lower(a.title, context.temp_allocator)
	for sec in MARKET_SECTIONS {
		for w in sec.words do if strings.contains(t, w) do return sec
	}
	return MARKET_SECTIONS[len(MARKET_SECTIONS) - 1]
}

has_table :: proc(body: string) -> bool {
	for line in strings.split_lines(body, context.temp_allocator) {
		if strings.has_prefix(strings.trim_space(line), "|") do return true
	}
	return false
}

is_market_news :: proc(a: ^archive.Article) -> bool {
	if a.kind != "story" do return false
	for t in a.tags {
		lt := strings.to_lower(t, context.temp_allocator)
		for m in MARKET_TAGS do if lt == m do return true
	}
	return false
}

// The issue's financial data; ok is false when it has no financial tables.
issue_markets :: proc(iss: ^Issue, quotes: []Quote) -> (m: Issue_Markets, ok: bool) {
	for a in iss.articles {
		if a.kind == "table" && has_table(a.body) {
			sec := market_section(a)
			found := false
			for &g in m.sections do if g.section.key == sec.key {
				append(&g.articles, a)
				found = true
			}
			if !found {
				g := Market_Group{section = sec}
				append(&g.articles, a)
				append(&m.sections, g)
			}
		} else if is_market_news(a) {
			append(&m.news, a)
		}
	}
	if len(m.sections) == 0 do return m, false
	slice.sort_by(m.sections[:], proc(x, y: Market_Group) -> bool {return section_rank(x.section.key) < section_rank(y.section.key)})

	for ex in EXCHANGES {
		d := Exchange_Day{exchange = ex.exchange, name = ex.name, key = ex.key}
		for g in m.sections do if g.section.key == ex.section do for a in g.articles {
			if d.printed == "" do d.printed = printed_day_sales(a.body)
		}
		for q in quotes {
			if q.period != "day" || q.paper != iss.code || q.pub_date != iss.date || q.exchange != ex.exchange do continue
			if !q.cells[.Last].has && !q.cells[.Sales].has do continue
			append(&d.rows, q)
			d.trade = q.trade_date
			if q.cells[.Sales].has do d.shares += q.cells[.Sales].value
			// By the printed sign, so a net change marked [?] still counts its direction.
			net := q.cells[.Net].text
			switch {
			case strings.has_prefix(net, "-") || strings.has_prefix(net, "−"):
				d.down += 1
			case strings.has_prefix(net, "+"):
				d.up += 1
			case:
				d.flat += 1
			}
		}
		if len(d.rows) > 0 do append(&m.days, d)
	}
	return m, true
}

// The first figure under a "Day's Sales" header, as printed.
printed_day_sales :: proc(body: string) -> string {
	lines := strings.split_lines(body, context.temp_allocator)
	for l, i in lines {
		cells := table_cells(strings.trim_space(l))
		if len(cells) == 0 || !strings.has_prefix(strings.to_lower(cells[0], context.temp_allocator), "day's sales") do continue
		// The Curb's layout: a "Day's sales" row with the figure beside it.
		if len(cells) > 1 && is_whole_number(cells[1]) do return cells[1]
		for j in i + 1 ..< min(i + 3, len(lines)) {
			row := table_cells(strings.trim_space(lines[j]))
			if len(row) > 0 && is_whole_number(row[0]) do return row[0]
		}
	}
	return ""
}

section_rank :: proc(key: string) -> int {
	for s, i in MARKET_SECTIONS do if s.key == key do return i
	return len(MARKET_SECTIONS)
}

markets_url :: proc(iss: ^Issue) -> string {return fmt.aprintf("%smarkets/", issue_url(iss))}

// Percent change of a row: Net against the previous Last (Last − Net).
pct_change :: proc(q: Quote) -> (pct: f64, ok: bool) {
	if !q.cells[.Net].has || !q.cells[.Last].has do return 0, false
	prev := q.cells[.Last].value - q.cells[.Net].value
	if prev <= 0 do return 0, false
	return 100 * q.cells[.Net].value / prev, true
}

quote_name :: proc(s: ^Site, q: Quote) -> string {
	if q.security != "" && q.security in s.securities.by_id {
		return fmt.aprintf(`<a href="%s">%s</a>`, security_url(q.security), esc(q.resolved))
	}
	return esc(q.resolved)
}

net_cell :: proc(q: Quote) -> string {
	c := q.cells[.Net]
	if c.unsure do return fmt.aprintf(`<td class="num unsure">%s</td>`, esc(c.text))
	if !c.has do return `<td class="num">..</td>`
	cls := "up" if c.value > 0 else "down" if c.value < 0 else ""
	text := c.text
	if c.value > 0 && !strings.has_prefix(text, "+") do text = fmt.aprintf("+%s", text)
	return fmt.aprintf(`<td class="num %s">%s</td>`, cls, esc(text))
}

// Rows of the daily list ranked by a key, most first, at most n.
top_rows :: proc(rows: []Quote, n: int, key: proc(q: Quote) -> (f64, bool)) -> []Quote {
	Ranked :: struct {
		q: Quote,
		k: f64,
	}
	r := make([dynamic]Ranked, context.temp_allocator)
	for q in rows do if k, ok := key(q); ok do append(&r, Ranked{q, k})
	slice.sort_by(r[:], proc(x, y: Ranked) -> bool {return x.k > y.k})
	out := make([dynamic]Quote)
	for x, i in r {
		if i >= n do break
		append(&out, x.q)
	}
	return out[:]
}

by_sales :: proc(q: Quote) -> (f64, bool) {return q.cells[.Sales].value, q.cells[.Sales].has}
// Moves among issues that traded at least 1,000 shares, so one odd lot does not top the list.
by_loss :: proc(q: Quote) -> (f64, bool) {
	p, ok := pct_change(q)
	return -p, ok && p < 0 && q.cells[.Sales].value >= 1000
}
by_gain :: proc(q: Quote) -> (f64, bool) {
	p, ok := pct_change(q)
	return p, ok && p > 0 && q.cells[.Sales].value >= 1000
}

mover_table :: proc(s: ^Site, b: ^strings.Builder, title: string, rows: []Quote) {
	if len(rows) == 0 do return
	fmt.sbprintfln(b, `<div class="movers"><h3>%s</h3><table class="quotes compact"><thead><tr><th>Stock</th><th>Last</th><th>Net</th><th>%%</th><th>Sales</th></tr></thead><tbody>`, title)
	for q in rows {
		p, pok := pct_change(q)
		pct := fmt.aprintf("%+.1f", p) if pok else ""
		fmt.sbprintfln(b, `<tr><td>%s</td><td class="num">%s</td>%s<td class="num">%s</td><td class="num">%s</td></tr>`, quote_name(s, q), esc(q.cells[.Last].text), net_cell(q), pct, esc(q.cells[.Sales].text))
	}
	fmt.sbprintln(b, `</tbody></table></div>`)
}

// Stat tiles: shares traded, issues, advances and declines with a bar.
market_tiles :: proc(b: ^strings.Builder, m: ^Exchange_Day) {
	n := len(m.rows)
	if n == 0 do return
	fmt.sbprintln(b, `<div class="tiles">`)
	if m.printed != "" {
		fmt.sbprintfln(b, `<div class="tile"><span class="v">%s</span><span class="k">shares traded</span></div>`, esc(m.printed))
	} else {
		fmt.sbprintfln(b, `<div class="tile"><span class="v">%s</span><span class="k">shares traded (sum of the table)</span></div>`, thousands(int(m.shares)))
	}
	fmt.sbprintfln(b, `<div class="tile"><span class="v">%d</span><span class="k">issues traded</span></div>`, n)
	fmt.sbprintfln(b, `<div class="tile"><span class="v up">%d</span><span class="k">winners</span></div>`, m.up)
	fmt.sbprintfln(b, `<div class="tile"><span class="v down">%d</span><span class="k">losers</span></div>`, m.down)
	fmt.sbprintfln(b, `<div class="tile"><span class="v">%d</span><span class="k">even</span></div>`, m.flat)
	fmt.sbprintln(b, `</div>`)
	fmt.sbprintfln(b, `<div class="breadth" role="img" aria-label="%d winners, %d losers, %d even"><span class="up" style="flex:%d"></span><span class="flat" style="flex:%d"></span><span class="down" style="flex:%d"></span></div>`, m.up, m.down, m.flat, m.up, m.flat, m.down)
}

// Histogram of percent changes, 1-point bins from -40% to +20%, as SVG.
change_histogram :: proc(b: ^strings.Builder, rows: []Quote) {
	LO :: -40
	HI :: 20
	bins: [HI - LO]int
	total := 0
	for q in rows {
		p, ok := pct_change(q)
		if !ok do continue
		i := clamp(int(math.floor(p)) - LO, 0, HI - LO - 1)
		bins[i] += 1
		total += 1
	}
	if total < 20 do return
	most := 1
	for c in bins do most = max(most, c)
	W, H, L, B :: 640.0, 170.0, 26.0, 22.0
	bw := (W - 2 * L) / f64(len(bins))
	fmt.sbprintln(b, `<figure class="chart hist"><svg viewBox="0 0 640 170" role="img" aria-label="how far each stock moved, in percent">`)
	for c, i in bins {
		if c == 0 do continue
		h := (H - B - 10) * f64(c) / f64(most)
		x := L + f64(i) * bw
		cls := "flat" if i + LO == 0 else "up" if i + LO > 0 else "down"
		fmt.sbprintfln(b, `<rect class="%s" x="%.1f" y="%.1f" width="%.1f" height="%.1f"><title>%d%% to %d%%: %d</title></rect>`, cls, x + 0.5, H - B - h, bw - 1, h, i + LO, i + LO + 1, c)
	}
	for v := LO; v <= HI; v += 10 {
		x := L + f64(v - LO) * bw
		fmt.sbprintfln(b, `<line class="tick" x1="%.1f" x2="%.1f" y1="%.1f" y2="%.1f"/><text class="axis" x="%.1f" y="%.1f" text-anchor="middle">%+d%%</text>`, x, x, H - B, H - B + 4, x, H - 6, v)
	}
	fmt.sbprintln(b, `</svg><figcaption>How far each stock moved on the day, in percent of the previous close, in 1-point bins: red for losers, green for winners, grey the bin from 0 to 1% (unchanged, or a fraction up). Hover a bar for its count.</figcaption></figure>`)
}

// The panel on the issue page.
write_markets_panel :: proc(s: ^Site, b: ^strings.Builder, iss: ^Issue, m: ^Issue_Markets) {
	fmt.sbprintln(b, `<section class="markets-panel">`)
	fmt.sbprintfln(b, `<h2><a href="%s">Markets</a></h2>`, markets_url(iss))
	for &d in m.days {
		fmt.sbprintfln(b, `<p class="meta">%s, %s</p>`, esc(d.name), esc(long_date(d.trade)))
		market_tiles(b, &d)
	}
	fmt.sbprintln(b, `<p class="sections">`)
	for g in m.sections {
		rows := 0
		for a in g.articles do rows += count_table_rows(a.body)
		fmt.sbprintfln(b, `<a class="chip" href="%s#%s">%s <span>%s</span></a>`, markets_url(iss), g.section.key, esc(g.section.name), plural(rows, "row", "rows"))
	}
	fmt.sbprintln(b, `</p>`)
	fmt.sbprintfln(b, `<p><a class="btn" href="%s">All the market data of this issue →</a></p>`, markets_url(iss))
	fmt.sbprintln(b, `</section>`)
}

count_table_rows :: proc(body: string) -> int {
	n := 0
	header := true
	for line in strings.split_lines(body, context.temp_allocator) {
		l := strings.trim_space(line)
		if !strings.has_prefix(l, "|") {
			header = true
			continue
		}
		if header {
			header = false
			continue
		}
		if strings.trim(l, "|-: ") == "" do continue
		n += 1
	}
	return n
}

write_markets :: proc(s: ^Site, iss: ^Issue, m: ^Issue_Markets) -> bool {
	b := strings.builder_make()
	url := markets_url(iss)
	name := paper_name(s, iss.code)
	title := fmt.aprintf("Markets: %s, %s", name, short_date(iss.date))
	open_page(s, &b, {title = title, url = url, description = fmt.aprintf("The financial pages of %s, %s: stock, bond and commodity tables as printed.", name, long_date(iss.date)), crumbs = {{"Home", "/"}, {fmt.aprintf("%d", iss.date.year), fmt.aprintf("/%d/", iss.date.year)}, {short_date(iss.date), day_url(iss.date)}, {name, issue_url(iss)}, {"Markets", ""}}, tape = issue_tape(s, iss, m)})
	fmt.sbprintln(&b, `<div class="markets">`)
	fmt.sbprintln(&b, `<p class="kicker">Markets</p>`)
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(long_date(iss.date)))
	if len(m.days) > 0 {
		fmt.sbprintfln(&b, `<p class="lede">The financial pages of %s, with the trading of %s.</p>`, esc(name), esc(long_date(m.days[0].trade)))
	} else {
		fmt.sbprintfln(&b, `<p class="lede">The financial pages of %s.</p>`, esc(name))
	}

	// Contents
	fmt.sbprintln(&b, `<nav class="sections">`)
	if len(m.days) > 0 do fmt.sbprint(&b, `<a class="chip" href="#summary">The day in figures</a>`)
	for g in m.sections do fmt.sbprintf(&b, `<a class="chip" href="#%s">%s</a>`, g.section.key, esc(g.section.name))
	if len(m.news) > 0 do fmt.sbprint(&b, `<a class="chip" href="#news">Market news</a>`)
	fmt.sbprintln(&b, `</nav>`)

	if len(m.days) > 0 {
		fmt.sbprintln(&b, `<section id="summary"><h2>The day in figures</h2>`)
		for &d in m.days {
			fmt.sbprintfln(&b, `<div class="exchange-day" id="%s">`, d.key)
			if len(m.days) > 1 do fmt.sbprintfln(&b, `<h3>%s</h3>`, esc(d.name))
			fmt.sbprintfln(&b, `<p class="meta">%s, %s · %s in the transcribed table, %s shares</p>`, esc(d.name), esc(long_date(d.trade)), plural(len(d.rows), "issue", "issues"), thousands(int(d.shares)))
			market_tiles(&b, &d)
			change_histogram(&b, d.rows[:])
			fmt.sbprintln(&b, `<div class="movers-grid">`)
			mover_table(s, &b, "Most active", top_rows(d.rows[:], 10, by_sales))
			mover_table(s, &b, "Biggest losers", top_rows(d.rows[:], 10, by_loss))
			mover_table(s, &b, "Biggest winners", top_rows(d.rows[:], 10, by_gain))
			fmt.sbprintln(&b, `</div></div>`)
		}
		fmt.sbprintln(&b, `<p class="note">Losers and winners are ranked by percent of the previous close, among issues that traded 1,000 shares or more. Figures as transcribed, not yet proofread.</p>`)
		fmt.sbprintln(&b, `</section>`)
	}

	for g in m.sections {
		fmt.sbprintfln(&b, `<section id="%s" class="market-section"><h2>%s</h2>`, g.section.key, esc(g.section.name))
		for a in g.articles {
			pages := make([dynamic]string, context.temp_allocator)
			for bx in a.boxes {
				p := fmt.aprintf("%d", bx.page)
				if !slice.contains(pages[:], p) do append(&pages, p)
			}
			rows := count_table_rows(a.body)
			fmt.sbprintln(&b, `<article class="market-table">`)
			fmt.sbprintfln(&b, `<h3><a href="%s">%s</a></h3>`, article_url(iss, a), esc(a.title))
			fmt.sbprintfln(&b, `<p class="meta">%s %s · %s · <span class="status %s">%s</span></p>`, "Pages" if len(pages) > 1 else "Page", strings.join(pages[:], ", "), plural(rows, "row", "rows"), a.status, status_label(a))
			if a.summary != "" do fmt.sbprintfln(&b, `<p>%s</p>`, esc(a.summary))
			if rows > 25 do fmt.sbprintln(&b, `<input class="filter" type="search" placeholder="Filter rows…" aria-label="Filter rows">`)
			fmt.sbprintfln(&b, `<div class="scroll%s">`, " tall" if rows > 25 else "")
			fmt.sbprint(&b, archive.markdown_to_html(a.body))
			fmt.sbprintln(&b, `</div></article>`)
		}
		fmt.sbprintln(&b, `</section>`)
	}

	if len(m.news) > 0 {
		fmt.sbprintln(&b, `<section id="news"><h2>Market news</h2><ul class="articles">`)
		for a in m.news {
			fmt.sbprintfln(&b, `<li><a href="%s">%s</a><span class="meta">Page %d</span>`, article_url(iss, a), esc(a.title), a.page)
			if a.summary != "" do fmt.sbprintfln(&b, `<p class="summary">%s</p>`, esc(a.summary))
			fmt.sbprintln(&b, `</li>`)
		}
		fmt.sbprintln(&b, `</ul></section>`)
	}
	fmt.sbprintln(&b, `</div>`)
	close_page(s, &b)
	return emit(s, url, &b)
}

// The stock tape under the header of an issue's pages: the day's New York Stock Exchange list,
// the 50 issues that traded the most shares, each linked to its security page. Only rows mapped
// to a security are shown, so every name on the tape opens a page. "" when the issue has no list.
TAPE_SIZE :: 50

issue_tape :: proc(s: ^Site, iss: ^Issue, m: ^Issue_Markets) -> string {
	for &d in m.days {
		if d.exchange != "NYSE" do continue
		mapped := make([dynamic]Quote, context.temp_allocator)
		for q in d.rows do if q.security != "" && q.security in s.securities.by_id do append(&mapped, q)
		rows := top_rows(mapped[:], TAPE_SIZE, by_sales)
		if len(rows) == 0 do return ""
		label := fmt.aprintf("NYSE · %s %s", WEEKDAYS[weekday(d.trade.year, d.trade.month, d.trade.day)][:3], short_date(d.trade))
		b := strings.builder_make()
		fmt.sbprintfln(&b, `<div class="tape" role="region" aria-label="Most active stocks, New York Stock Exchange, %s">`, long_date(d.trade))
		fmt.sbprintfln(&b, `<a class="tape-label" href="%s#%s">%s · most active</a><div class="tape-run"><div class="tape-track">`, markets_url(iss), d.key, esc(label))
		// Twice over, so the loop has no seam; the copy is hidden from screen readers and the tab order.
		for copy in 0 ..< 2 {
			attrs := "" if copy == 0 else ` aria-hidden="true" tabindex="-1"`
			for q in rows {
				net := q.cells[.Net]
				cls := "up" if net.has && net.value > 0 else "down" if net.has && net.value < 0 else ""
				text := net.text if net.has else ".."
				if net.has && net.value > 0 && !strings.has_prefix(text, "+") do text = fmt.aprintf("+%s", text)
				fmt.sbprintf(&b, `<a href="%s"%s>%s <b>%s</b> <span class="%s">%s</span> <small>%s</small></a>`, security_url(q.security), attrs, esc(q.resolved), esc(q.cells[.Last].text), cls, esc(text), esc(q.cells[.Sales].text))
			}
		}
		fmt.sbprintln(&b, `</div></div></div>`)
		return strings.to_string(b)
	}
	return ""
}
