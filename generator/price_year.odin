package generator

// /1929-stock-prices/: the year's New York Stock Exchange lists on one page: a CSV of every daily
// row, a line per trading day with a link to its table, and every stock with its close on a few
// key days. Everything comes from the transcribed tables; a day without one is not listed.

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

import "../archive"

PRICE_YEAR :: 1929
PRICE_YEAR_URL :: "/1929-stock-prices/"
PRICE_YEAR_CSV :: "/data/1929-nyse-daily-prices.csv"
PRICE_STOCKS_CSV :: "/data/1929-nyse-stocks.csv"
PRICE_DAYS_CSV :: "/data/1929-nyse-trading-days.csv"

// Closes shown for every stock, when the archive has that day.
KEY_DAYS := [?]struct {
	date, label: string,
}{{"1929-09-03", "Sept 3"}, {"1929-10-23", "Oct 23"}, {"1929-10-24", "Oct 24"}, {"1929-10-28", "Oct 28"}, {"1929-10-29", "Oct 29"}, {"1929-11-13", "Nov 13"}, {"1929-12-30", "Dec 30"}}

Price_Day_List :: struct {
	date: string,
	rows: [dynamic]Quote,
}

// The year's NYSE days in order, each from one paper: the NYT when it printed a full list, else
// the paper with the most rows. Lists cut off before the close and partial lists are left out.
price_year_days :: proc(quotes: []Quote, year: int) -> []Price_Day_List {
	per := make(map[string]map[string][dynamic]Quote)
	for q in quotes {
		if q.period != "day" || q.exchange != "NYSE" || q.trade_date.year != year || q.partial do continue
		d := iso_date(q.trade_date)
		papers := per[d]
		list := papers[q.paper]
		append(&list, q)
		papers[q.paper] = list
		per[d] = papers
	}
	out := make([dynamic]Price_Day_List)
	for d, papers in per {
		best := ""
		for p, list in papers {
			if len(list) < MARKET_MIN_ROWS do continue
			switch {
			case best == "" || p == "nyt":
				best = p
			case best == "nyt":
			case len(list) > len(papers[best]) || (len(list) == len(papers[best]) && p < best):
				best = p
			}
		}
		if best != "" do append(&out, Price_Day_List{d, papers[best]})
	}
	slice.sort_by(out[:], proc(a, b: Price_Day_List) -> bool {return a.date < b.date})
	return out[:]
}

price_year_csv :: proc(s: ^Site, days: []Price_Day_List) -> string {
	b := strings.builder_make()
	cols := [?]Quote_Field{.Open, .High, .Low, .Last, .Net, .Sales, .Year_High, .Year_Low}
	fmt.sbprint(&b, "date,stock,stock_id,as_printed,dividend,open,high,low,close,net_change,shares,year_high_to_date,year_low_to_date,unsure,paper,paper_date,page,stock_page,source_page\n")
	for d in days do for q in d.rows {
		q := q
		name := q.resolved
		if sec, has := s.securities.by_id[q.security]; has do name = security_title(sec)
		fmt.sbprintf(&b, "%s,", d.date)
		for text in ([]string{name, q.security, q.printed, q.div}) {
			csv_field(&b, text)
			fmt.sbprint(&b, ",")
		}
		unsure := make([dynamic]string, context.temp_allocator)
		for f in cols {
			if q.cells[f].has do fmt.sbprint(&b, quote_number(q.cells[f].value))
			fmt.sbprint(&b, ",")
			if q.cells[f].unsure do append(&unsure, "close" if f == .Last else QUOTE_FIELD_NAMES[f])
		}
		stock_page := fmt.tprintf("%s%s", s.cfg.base_url, security_url(q.security)) if q.security != "" else ""
		fmt.sbprintf(&b, "%s,%s,%s,%d,%s,%s\n", strings.join(unsure[:], ";", context.temp_allocator), q.paper, iso_date(q.pub_date), q.page, stock_page, quote_scan_url(s, q))
	}
	return strings.to_string(b)
}

// The full address of the scanned page a row was printed on.
quote_scan_url :: proc(s: ^Site, q: Quote) -> string {
	return fmt.aprintf("%s%s%s/%d/", s.cfg.base_url, day_url(q.pub_date), q.paper, q.page)
}

// One row per stock, in the order of `ids`: its first and last close, and its highest and lowest
// price on the days in the archive. A cell the scan left unsure is not counted.
price_stocks_csv :: proc(s: ^Site, days: []Price_Day_List, ids: []string) -> string {
	Span :: struct {
		days:                                      int,
		first_date, last_date, high_date, low_date: string,
		first, last, high, low:                    f64,
	}
	spans := make(map[string]Span)
	for d in days {
		seen := make(map[string]bool, context.temp_allocator)
		for q in d.rows {
			if q.security == "" do continue
			v := spans[q.security]
			if !seen[q.security] do v.days += 1
			if c := q.cells[.Last]; c.has && !seen[q.security] {
				if v.first_date == "" do v.first_date, v.first = d.date, c.value
				v.last_date, v.last = d.date, c.value
			}
			if c := q.cells[.High]; c.has && (v.high_date == "" || c.value > v.high) do v.high_date, v.high = d.date, c.value
			if c := q.cells[.Low]; c.has && (v.low_date == "" || c.value < v.low) do v.low_date, v.low = d.date, c.value
			seen[q.security] = true
			spans[q.security] = v
		}
	}
	b := strings.builder_make()
	fmt.sbprint(&b, "stock_id,stock,days,first_date,first_close,last_date,last_close,highest_price,highest_date,lowest_price,lowest_date,stock_page\n")
	for id in ids {
		v := spans[id]
		fmt.sbprintf(&b, "%s,", id)
		csv_field(&b, security_title(s.securities.by_id[id]))
		fmt.sbprintf(&b, ",%d", v.days)
		dated :: proc(b: ^strings.Builder, date: string, value: f64, date_first: bool) {
			num := quote_number(value) if date != "" else ""
			if date_first do fmt.sbprintf(b, ",%s,%s", date, num)
			else do fmt.sbprintf(b, ",%s,%s", num, date)
		}
		dated(&b, v.first_date, v.first, true)
		dated(&b, v.last_date, v.last, true)
		dated(&b, v.high_date, v.high, false)
		dated(&b, v.low_date, v.low, false)
		fmt.sbprintf(&b, ",%s%s\n", s.cfg.base_url, security_url(id))
	}
	return strings.to_string(b)
}

// One row per trading day, with the day's table, its scanned page and its event page if it has one.
price_days_csv :: proc(s: ^Site, days: []Price_Day_List) -> string {
	b := strings.builder_make()
	fmt.sbprint(&b, "date,rows,shares,up,down,unchanged,event,event_page,table_page,source_page,paper,paper_date,page\n")
	for d in days {
		shares := 0.0
		has_shares := false
		up, down, flat := 0, 0, 0
		for q in d.rows {
			if c := q.cells[.Sales]; c.has {
				shares += c.value
				has_shares = true
			}
			if c := q.cells[.Net]; c.has {
				if c.value > 0 do up += 1
				else if c.value < 0 do down += 1
				else do flat += 1
			}
		}
		q := d.rows[0]
		event, event_page := "", ""
		for e in s.events do for t in e.tags do if t.has_page && iso_date(t.page.day) == d.date {
			event, event_page = t.label, fmt.aprintf("%s%s", s.cfg.base_url, event_tag_url(t))
		}
		fmt.sbprintf(&b, "%s,%d,%s,%d,%d,%d,", d.date, len(d.rows), fmt.tprintf("%d", int(shares)) if has_shares else "", up, down, flat)
		csv_field(&b, event)
		fmt.sbprintf(&b, ",%s,%s%s,%s,%s,%s,%d\n", event_page, s.cfg.base_url, quote_article_url(q), quote_scan_url(s, q), q.paper, iso_date(q.pub_date), q.page)
	}
	return strings.to_string(b)
}

has_price_year :: proc(quotes: []Quote) -> bool {return len(price_year_days(quotes, PRICE_YEAR)) > 0}

write_price_year :: proc(s: ^Site, quotes: []Quote) -> bool {
	days := price_year_days(quotes, PRICE_YEAR)
	if len(days) == 0 do return true
	ensure_dir(join_path(s.cfg.out, "data")) or_return
	write_text(join_path(s.cfg.out, PRICE_YEAR_CSV), price_year_csv(s, days)) or_return

	// Closes by stock and day. A stock listed twice in one day keeps its first row.
	closes := make(map[string]map[string]Quote_Cell)
	traded := make(map[string]int)
	total := 0
	for d in days do for q in d.rows {
		total += 1
		if q.security == "" do continue
		m := closes[q.security]
		if d.date in m do continue
		m[d.date] = q.cells[.Last]
		closes[q.security] = m
		traded[q.security] += 1
	}
	ids := make([dynamic]string)
	for id in closes do append(&ids, id)
	context.user_ptr = s
	slice.sort_by(ids[:], proc(a, b: string) -> bool {
		s := (^Site)(context.user_ptr)
		x := strings.to_lower(security_title(s.securities.by_id[a]), context.temp_allocator)
		y := strings.to_lower(security_title(s.securities.by_id[b]), context.temp_allocator)
		return x < y if x != y else a < b
	})

	write_text(join_path(s.cfg.out, PRICE_STOCKS_CSV), price_stocks_csv(s, days, ids[:])) or_return
	write_text(join_path(s.cfg.out, PRICE_DAYS_CSV), price_days_csv(s, days)) or_return

	first, last := days[0].date, days[len(days) - 1].date
	desc := fmt.aprintf("Daily high, low, close and shares traded for %s New York Stock Exchange stocks on %d trading days of %d, through the crash. Typed out from the newspapers' own tables, with a free CSV download.", thousands(len(ids)), len(days), PRICE_YEAR)
	title := fmt.aprintf("%d stock prices: every NYSE stock, day by day", PRICE_YEAR)
	ld := fmt.aprintf(`{{"@context":"https://schema.org","@type":"Dataset","name":%s,"description":%s,"url":"%s%s","temporalCoverage":"%s/%s","creator":{{"@type":"Organization","name":%s,"url":"%s/"}},"license":"https://creativecommons.org/licenses/by-nc/4.0/","isAccessibleForFree":true,"distribution":{{"@type":"DataDownload","encodingFormat":"text/csv","contentUrl":"%s%s"}}}}`, json_str(title), json_str(desc), s.cfg.base_url, PRICE_YEAR_URL, first, last, json_str(s.cfg.site_title), s.cfg.base_url, s.cfg.base_url, PRICE_YEAR_CSV)
	image := ""
	if iss := issue_on(s, "1929-10-29", ""); iss != nil do image = share_image(s, front_stem(iss))

	b := strings.builder_make()
	open_page(s, &b, {title = title, url = PRICE_YEAR_URL, description = desc, image = image, jsonld = ld, crumbs = {{"Home", "/"}, {"Securities", "/securities/"}, {fmt.aprintf("%d stock prices", PRICE_YEAR), ""}}})
	fmt.sbprintfln(&b, `<h1>%s</h1>`, esc(title))
	fmt.sbprintfln(&b, `<p class="lede">What every stock on the New York Stock Exchange sold for on %d trading days of %d, from the boom through the crash, typed out from the tables the newspapers printed.</p>`, len(days), PRICE_YEAR)
	fmt.sbprintfln(&b, `<p><a class="btn" href="%s" download>Download all prices (CSV)</a> <span class="note">%s rows: date, stock, open, high, low, close, net change, shares, and links to the stock and the scanned page</span></p>`, PRICE_YEAR_CSV, thousands(total))
	fmt.sbprintfln(&b, `<p class="note">Smaller files: <a href="%s" download>the %s stocks</a>, one row each, and <a href="%s" download>the %d trading days</a>, one row each.</p>`, PRICE_STOCKS_CSV, thousands(len(ids)), PRICE_DAYS_CSV, len(days))
	fmt.sbprintfln(&b, `<p class="note">The archive does not have every trading day of the year yet; the days below are the ones it has, from %s to %s. The tables were read from the scans by machine and most have not been proofread. A figure marked [?] could not be settled from the print. Prices are as printed, not adjusted for stock splits.</p>`, first, last)

	fmt.sbprintfln(&b, `<h2 id="stocks">Every stock, %s of them</h2>`, thousands(len(ids)))
	fmt.sbprintln(&b, `<p>Closing prices on the big days: the Dow peaked on September 3 and hit its low for the year on November 13. Open a stock for all its days and a chart; a blank means no price was printed that day.</p>`)
	fmt.sbprintln(&b, `<div class="market-table price-year"><input class="filter" type="search" placeholder="Find a stock…" aria-label="Find a stock"><div class="scroll tall"><table><thead><tr><th>Stock</th>`)
	shown := make([dynamic]string)
	for k in KEY_DAYS do for d in days do if d.date == k.date {
		append(&shown, k.date)
		fmt.sbprintf(&b, `<th>%s</th>`, esc(k.label))
	}
	fmt.sbprintln(&b, `<th>Days</th></tr></thead><tbody>`)
	for id in ids {
		fmt.sbprintf(&b, `<tr><td><a href="%s">%s</a></td>`, security_url(id), esc(security_title(s.securities.by_id[id])))
		for d in shown do fmt.sbprintf(&b, `<td>%s</td>`, esc(closes[id][d].text))
		fmt.sbprintfln(&b, `<td>%d</td></tr>`, traded[id])
	}
	fmt.sbprintln(&b, `</tbody></table></div></div>`)

	fmt.sbprintln(&b, `<h2 id="days">Every day</h2>`)
	fmt.sbprintln(&b, `<p>Each date opens that day's full table beside the scanned page. Shares are the sum of the rows.</p>`)
	fmt.sbprintln(&b, `<div class="market-table"><div class="scroll"><table><thead><tr><th>Trading day</th><th>Stocks</th><th>Shares</th><th>Up</th><th>Down</th><th>Median change</th></tr></thead><tbody>`)
	market := market_days(quotes)
	for d in days {
		shares := 0.0
		up, down := 0, 0
		for q in d.rows {
			if q.cells[.Sales].has do shares += q.cells[.Sales].value
			net := q.cells[.Net].text
			if strings.has_prefix(net, "-") || strings.has_prefix(net, "−") do down += 1
			if strings.has_prefix(net, "+") do up += 1
		}
		median := pct_text(market[d.date].median) if d.date in market else ""
		fmt.sbprintfln(&b, `<tr><td><a href="%s">%s</a></td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>`, quote_article_url(d.rows[0]), long_date(d.rows[0].trade_date), thousands(len(d.rows)), thousands(int(shares)), thousands(up), thousands(down), median)
	}
	fmt.sbprintln(&b, `</tbody></table></div></div>`)
	fmt.sbprint(&b, `<p class="tags">`)
	for e in s.events do for t in e.tags do if t.has_page && t.page.day.year == PRICE_YEAR do fmt.sbprintf(&b, `<a class="tag" href="%s">%s</a>`, event_tag_url(t), esc(t.label))
	fmt.sbprintln(&b, `</p>`)
	fmt.sbprintln(&b, `<p>Read the days themselves in the <a href="/events/">events</a>, or see every <a href="/securities/">security in the archive</a>.</p>`)
	close_page(s, &b)
	return emit(s, PRICE_YEAR_URL, &b)
}

// The picture for link previews: the page at reading size, or its thumbnail when that is all there is.
share_image :: proc(s: ^Site, stem: string) -> string {
	if stem == "" do return ""
	if img := publish_image(s, stem, "r1600.webp"); img != "" do return img
	return publish_image(s, stem, "t300.webp")
}

// When each article's file last changed ("2026-12-26"), from git, for the sitemap: path under
// articles/ -> date. Empty when the archive is not itself a git checkout.
article_changes :: proc(root: string) -> map[string]string {
	out := make(map[string]string)
	if !os.exists(join_path(root, ".git")) do return out
	text, ok := run_capture({"git", "-C", root, "-c", "core.quotePath=off", "log", "--no-merges", "--format=@%cs", "--name-only", "--", "articles"})
	if !ok do return out
	parse_article_changes(text, &out)
	return out
}

// Newest commit first, so the first date seen for a file is its last change.
parse_article_changes :: proc(text: string, out: ^map[string]string) {
	date := ""
	for line in strings.split_lines(text) {
		if strings.has_prefix(line, "@") {
			date = line[1:]
		} else if strings.has_prefix(line, "articles/") {
			path := line[len("articles/"):]
			if path not_in out do out[path] = date
		}
	}
}
