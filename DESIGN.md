# buckbreaker.com — newspaper archive

A static site, a desktop transcription app and (later) a phone app for reading and transcribing
old newspapers and magazines, page by page.
Scope: newspapers only (the old stock screener / Postgres / finviz side is dropped).

## Repo layout

```
archive/     shared Odin package: frontmatter (TOML subset) parser, scan filename parsing,
             scan index, JSON data format shared by site and apps
viewer/      shared Odin package: the reading experience (page browsing, zoom, articles),
             emits Clay layout only — renderer-agnostic
generator/   CLI: scans + articles -> static HTML/CSS/JS + JSON data in build/
desk/        desktop app: viewer + transcription tools, drawn with raylib
mobile/      (step 4) phone app: viewer alone, drawn with SDL3, Android + iPhone
articles/    markdown articles (source of truth, in git)
site/static/ fonts, CSS, JS copied into the build
deploy/      nginx config (HTTPS included) + deploy.sh
testdata/    ~6 fixture scans for generator tests
papers.toml  publication codes -> details
CLAUDE.md    conventions for Claude Code (admin work across the repo)
```

Language: Odin. HTML is written by plain Odin procs into `strings.Builder` (no template language).
Markdown via a small dependency-free renderer in `archive/markdown.odin` (supports pipe tables, which
`vendor:commonmark` does not, and needs no system library); frontmatter via a hand-written TOML-subset parser.

## Scans

Facts from the old archive:
- 2,408 PDF files, 16 GB, each page a 300 dpi grayscale JPEG (~4968×6323).
- 48 of them are whole issues; 43 had already been split into pages by the old site, 5 needed
  splitting (388 pages). Plus two odd-named whole issues (102 pages). → 2,846 pages in total.
- ~35 publications: US dailies (NYT 700, LA Times 250, Washington Post, Chicago Tribune, …),
  magazines (Time, Printers' Ink, National Geographic), trade journals (Rock Products,
  American Dyestuff Reporter, …), and non-US papers (Irish Times, Hong Kong Telegraph, China Mail, …).
- 455 untagged scans, 1912–1963. Read from the mastheads: The Evening Star / Sunday Star
  (Washington, D.C.), code `star`, except 1915-05-06/07 = New-York Tribune. Approved by the owner.
- Most issues are partial (e.g. 1929-10-28 has pages 1, 13–15).

Rules:
- Live outside git; path set in `newsarchive.toml`. Copied onto the internal disk.
- Canonical name: `YYYY-MM-DD_<paper>_p<NN>.pdf`, e.g. `1929-10-29_wsj_p01.pdf`.
  A second edition of the same day gets its own paper code, e.g. `star-extra`.
- Import splits whole-issue PDFs into pages (PDF order); the whole-issue PDF is kept locally.
- PDFs are never published. Each page PDF only wraps a JPEG; `full.jpg` is those exact bytes,
  so the site serves that instead and the PDFs stay on the local disk for posterity (owner decision, 2026-12-03).
- Untagged scans go through a one-time review: the import tool lists them grouped by date
  with `wsj` prefilled → `paper-map.toml`. Nothing is renamed before approval.
- Scans define which issues/pages exist. No empty per-date content files.
- Partial issues are normal ("pages 1, 13–15"). The build fails only on impossible dates
  (e.g. the old `1923/11/31`), duplicate pages, or unparseable names.
- Everything is published — no date cutoff, no copyright filter (the owner holds the rights).

`papers.toml` entries: `name`, `kind` (newspaper | magazine | journal), `place`, `ocr_lang` (default `eng`).
Weeklies/monthlies use the same URL scheme keyed by cover date.

## Image pipeline (cached by file size + mtime, parallel across cores)

1. `pdfimages -j` extracts the original JPEG losslessly → zoom image (untouched).
2. ImageMagick → WebP at ~300 px (thumbnail) and ~1600 px (reading), with gentle level
   normalisation so microfilm mode looks crisp.
3. Tesseract full-page OCR → raw text, cached.

## Articles

Path is the source of truth for date, paper and slug: `articles/1929/10/29/wsj/<slug>.md`.

```toml
+++
title          = "…"
byline         = "…"
summary        = "…"
tags           = ["…"]
boxes          = [{page = 1, x = 0.12, y = 0.30, w = 0.20, h = 0.45},
                  {page = 12, x = 0.55, y = 0.05, w = 0.20, h = 0.30}]   # fractions 0–1
status         = "ocr"                 # ocr | corrected | proofread
transcribed_by = "claude-opus-5-5"     # claude-opus-5-5 | tesseract | human
page           = 1                     # only needed when there are no boxes yet
+++
```

- Articles can span pages/columns via several boxes.
- The article page shows the original beside the text: each box cropped from `full.jpg` (≤ 640 px wide,
  WebP), grouped by page, in a scrolling panel. Each clip is cut with a small margin around its box
  (boxes sit tight to the column rules, and on a leaning page inside the tilted column), so the ends of
  the widest lines are not lost. Clips are cached in `cache/pages/<stem>/clips/`, named by the margin and
  the box, so a moved box gets a fresh clip; one ImageMagick run per page makes the missing ones.
- A story's deck (the bold paragraphs that open its body) is set as one centred block under the
  headline, its all-capitals banks in the accent colour; later bold-only paragraphs are subheads.
- `kind` = story | table | ad | notice | weather | photo | other. Every item on a page gets an article;
  the page view shows how much of the page the boxes cover. Workflow in `TRANSCRIBING.md`.
- `names.toml`: printed spellings -> full names; the site lists every appearance on `/names/<id>/`.
- Stock tables are transcribed as markdown tables (no database).
- Site shows provenance + status ("AI transcription, unverified", "Proofread by a person").
- Contributors may submit via GitHub PRs; `CONTRIBUTING.md` (when the repo goes public) says
  contributed transcriptions are licensed to the owner (e.g. CC0).
- Translations later as sibling files (`slug.zh.md`, `slug.ru.md`).

## Events

`events.toml` lists events (owner, 2026-12-07: the American Great Crash and the JFK
assassination first). Each has short kebab-case tags (`black-thursday`, `nyse-halt`) with key
dates; an article joins an event through its `tags` (the event id, a tag id, or an `also`
spelling such as the older "crash of 1929", case ignored). `/events/` lists the events;
`/events/<id>/` has one section per tag (`#<tag>`) with its key dates linked to day pages and
its articles. Article pages link their event tags; day pages name the events with a key date
that day. Code: `generator/events.odin`.

## URLs

- `/` — with `site.hero_title`: the first featured security's figures and 1929 chart, beside the newest
  posts and the newest transcriptions (stock tables included), then the market and calendar tiles,
  price cards (`site.home_stocks`), the newest stock tables, the shelves, stories to read
  (`site.home_stories`), the microfilm reader, a card per event and the featured securities (`generator/frontpage.odin`). Without it:
  the recent lists, then the feature (`site.feature` in `newsarchive.toml`), then the whole
  archive (years, publications). The feature is an event id from `events.toml` (now `"great-crash"`):
  its title, intro (or `site.feature_intro`), tags, a calendar of the month with the most key dates,
  and the front page of every paper on each key date, labelled with that day's tags. It can instead
  be a month (`"1929-10"`): its calendar and a card per transcribed front page. Without
  `site.feature` the home page is the archive alone.
- `/1929/10/29/` — all papers that day
- `/1929/10/29/wsj/1/` — a page (scan + its articles + collapsed raw OCR)
- `/1929/10/29/wsj/<slug>/` — an article
- Browse by paper as well as by date.
- Full-resolution JPEG (the original scan, unchanged) linked from every page.
- Redirect map for old Hugo URLs (the 9 articles; old `/pdf/...` names → the page or issue showing that scan).

## SEO

`sitemap.xml` (with each article's last change from git; the "update-" posts and the search page are left out and marked noindex), `robots.txt`, canonical URLs, schema.org `NewsArticle` / `PublicationIssue` JSON-LD,
Open Graph images from thumbnails, descriptive alt text on scans.

## Look — Omarchy "Lumon"

Dark only. Colour roles (from `/usr/share/omarchy/themes/lumon/colors.toml`):

| Role | Colour |
|---|---|
| page background | `#101b21` |
| panels, calendar | `#16242d` |
| borders, rules | `#304860` |
| body text | `#d6e2ee` |
| headlines | `#f2fcff` |
| links, article box, focus | `#8bc9eb` |
| secondary (bylines, dates) | `#4d86b0` |
| status `ocr` / `corrected` / `proofread` | `#456475` / `#6fb8e3` / `#b4e4f6` |

- Type (self-hosted): IBM Plex Mono for UI; IBM Plex Serif for article text;
  headlines Plex Serif bold, uppercase, letter-spaced.
- Scans: microfilm mode by default (CSS invert + blue tint), toggle to original paper, remembered.
- Colour modes, switched in the header and remembered: **Blue** (default, the palette above), **Green**
  (phosphor microfilm) and **Black** (near-black, grey film). Never a white or light background.
- Stock tape under the header on an issue's pages (issue, page, article, markets): that issue's own
  NYSE daily list, the 50 stocks with the most shares traded, each linked to its security page; only
  rows mapped to a security. No tape when the issue has no daily list. Pure CSS scroll; pauses on
  hover and stays still for reduced motion.
- Wide screens: scan left, text right. Phones: stacked. No fake-vintage textures or fonts.
- The desktop and phone apps use the same palette and type.

## JavaScript

Site fully works without JS. Progressive extras, < 10 KB total: on-demand full-res zoom/pan,
←/→ page turning, hover-highlight of article boxes, microfilm toggle.
Search deferred (later: Odin-generated index + a few lines of JS).

## JSON data for apps

The generator also writes a static, versioned JSON API beside the HTML
(`/api/v1/papers.json`, `/api/v1/1929/10/29.json`, …). Format defined in `archive/`.
The phone app reads it and the WebP images, caching read issues for offline use.

## Desktop app (`desk/`)

- Viewer + transcription tools, drawn with raylib (Odin `vendor:raylib`) + Clay (Odin bindings vendored into this repo).
- **Live reload:** app code reloads while running (hot-reload DLL pattern); local site preview
  rebuilds on change.
- Workflow: open an issue → drag a box → **Transcribe** → edit the `.md` in `$EDITOR`
  with the zoomed crop on screen → raise status.
- **Transcribe** sends the crop to Claude (`claude-opus-5-5`, server-side refusal fallback on);
  Tesseract is the free offline fallback. Nothing is saved without approval.
  Later options: suggest headline/summary/tags, proofread diff.
- Claude API over raw HTTP (`vendor:curl` + `core:encoding/json`). Credentials only from the
  environment / keyring (`ANTHROPIC_API_KEY` or `ant auth login`) — never in the repo.
- **Ask Claude:** opens Claude Code in the normal terminal, tiled beside the app by Hyprland,
  told which page/article is open. Claude Code is the admin agent for repo-wide work, guided by `CLAUDE.md`.
- Bulk Claude transcription of all pages: not now. Later, test a ~50-page batch, measure cost, decide.

## Phone app (`mobile/`, step 4)

- Name "BuckBreaker", app ID `com.buckbreaker.reader`.
- The `viewer/` package alone, drawn with SDL3 (supports Android + iPhone; raylib has no official iOS).
- Android builds on Linux (Google Play, $25 once). iPhone builds on GitHub's macOS runners
  (Apple developer account $99/yr); a used Mac mini is the fallback.
- The website is installable as a PWA in the meantime.
- If consumer AI features come later, they go through a small proxy on the VPS that holds the key,
  with per-user rate limits. Never a key inside an app.

## Delivery

nginx on a Cloudzy VPS, set up 2026-12-10: Arch Linux, 1 vCPU / 1 GB / 45 GB, 1 TB transfer a
month, 172.86.118.73 and 2602:fa59:2:96ef::1 (host `arch-utah-1gb`). SSH is key only (root by key
for maintenance; `deploy` owns /var/www/buckbreaker and may sudo only the four commands deploy.sh
runs, see /etc/sudoers.d/deploy). nftables lets in 22, 80, 443 and ping only. /etc/nginx/nginx.conf
is a short file that includes conf.d/*.conf. Let's Encrypt certificate issued 2026-12-10 (webroot,
no email); certbot-renew.timer renews and reloads nginx. IPv6 gateway 2602:fa59:2::1 is outside the
/64, so the networkd file carries `GatewayOnLink=yes` and cloud-init network config is disabled
(cloud.cfg.d/99-disable-network-config.cfg) so it is not rewritten. Arch is rolling:
`pacman -Syu` every week or two, reboot after a kernel update. The old
Hugo site and its URLs are gone: no old-URL redirects. `deploy/buckbreaker.conf` (versioned) does
http -> https, www -> buckbreaker.com and trailing-slash redirects, holds the HTTPS lines itself
(certbot only issues and renews the certificate via a webroot), `try_files $uri $uri/ =404`, gzip
for HTML/CSS/JS, long cache for images/fonts, HTML revalidated. Search engines are allowed.

`deploy/deploy.sh` deploys only from `main` with a clean tree, after `odin test generator`, a
fresh build and a clean link check; then rsyncs `build/site/` and reloads nginx. Uploads go from
this machine straight to the VPS (never through GitHub). Space: ~15 GB of scans + growth; a bigger
server if needed.

**Years kept off the site (2026-12-26).** The owner took the 1851-1865 New York Times (701 issues, 5,127 pages)
off the site. `offline_years` in `newsarchive.toml` makes the build skip them; originals, scans, pictures and OCR
text stay in `~/newsarchive-data/`, with notes in `saved-1851-1865/`. Take the setting out to put them back
(about 44 GB on the server). `deploy/held-scans.txt` can still hold back single pages' pictures.

## Stock quotes

Every row of every article table with a `Stock` column is one quote (`generator/quotes.odin`).
The build writes them all to `/data/quotes.csv`; the goal is a page per security with its daily
prices across 1929 (e.g. Hershey Chocolate), compared across papers.

- **Trading date** comes from the article title or first lines ("Monday, October 28, 1929",
  "Week Ended Oct. 26, 1929"), not the paper's date; `period` is `day`, `week` or `year` ("Year ended December 31, 1929"), `exchange`
  `NYSE` or `Curb`. The publication date, paper, page and article are kept.
- **Names**: `printed` as in the paper, `resolved` with a "Do" ditto replaced by the stock above.
  `security` links the row to an entry in `securities.toml` (one entry per security, with its
  printed forms, optionally per paper; `company` points at names.toml). When a paper prints one
  name for several securities on the same day (three "Pub. Svc., N. J. pf." with different
  dividends), the printed form carries the dividend: `"Pub. Svc., N. J. pf. (8)"`. When a name
  moves from an old stock to a new one (W. T. Grant after its 1929 split), the old stock's entry
  has `until = "YYYY-MM-DD"`, the last date the name meant it. Unmapped rows stay in
  with a blank `security`.
- **Cells**: each price column as a number and as printed. `[?]` cells get no number and are
  listed in `unsure`; `..` in Net is 0, elsewhere no figure.
- **Security pages** (planned): SVG chart drawn by Odin (low–high bar, last-price tick, dashed
  1929 range, sales bars), daily table, weekly table; one row per paper when papers disagree.
- **CLI** (planned): `generator quotes <id> [--year] [--paper] [--csv]`, `--unmapped`, `--search`;
  `generator verify --quotes` checks within a day, across papers and across consecutive days:
  Last − Net must equal the previous trading day's Last (same security and paper), and the 1929
  High/Low may only widen. Only rows mapped in securities.toml are compared across days, so
  adding a day's new spellings to securities.toml is part of transcribing it. A stock that went
  ex-dividend fails the Net check legitimately (Net is measured from the close less the
  dividend): a row that carries "x d", "xd", "ex d" or "x rts"/"ex rts" after the name or
  after the dividend rate (in the Div column), or the Star's "x" before the sales figure
  ("x 15"), and whose
  Net disagrees is counted as explained, not reported. A seller's-option sale ("s. 10 d.") is
  left out of the 1929 range and the Net change by the paper, and so by the checks; so is a cash
  sale ("Seaboard Air L., cash"), which maps to the same security as the regular-way row beside
  it and is the one case of two rows for a security on one day. Every other
  line is something to look up on the page.

Benchmark, one commit per milestone, each with a test in `odin test generator`:

| # | Milestone | Passes when |
|---|---|---|
| 0 | Baseline | build time recorded: 11.9 s (median of 5, 2026-12-04, 2 stock-table articles) |
| 1 | Extraction | every Stock-table row is in quotes.csv, none lost; 25 hand-checked rows exact (`quotes_test.odin`) (done: 1,638 rows) |
| 2 | Mapping | `securities.toml` drafted (`checked = false` until reviewed); ≥ 95% of p41 sales volume mapped; `--unmapped`, `--search` (done: 310 securities, 96.0%) |
| 3 | Pages | `/securities/hershey-chocolate-pf/` builds with the Oct 28 row and chart; link check clean; snapshots reviewed (done: 310 pages, build 12.2 s) |
| 4 | Checks | `verify --quotes` finds within-day, cross-day and cross-paper problems; ≥ 90% of comparable Net changes agree with the previous close (done: Oct 29 added, 712 rows; 251 of 271 agree, 41 lines to look up) |
| 5 | Speed | `generator build` at most 10% slower than the baseline (passing: 11.8 s with 3 stock tables) |
| 6 | Coverage | every daily row of the transcribed days maps to a security, no security has two rows on one day, and every stock that traded on consecutive days is compared (done: 844 securities; Oct 28 707/707, Oct 29 710/710; 552 of 552 comparable Net changes checked, 512 agree) |
| 7 | Clean | `verify --quotes` reports nothing that has not been looked up on the scan: each line fixed, marked `[?]`, or explained (ex-dividend) (done: 86 lines looked up; 18 cells corrected to the scan, 63 marked `[?]` where the print disagrees with the other day, 3 names split into two securities by dividend or warrants; now 520 of 520 Net changes agree and `verify --quotes` reports 0 problems) |
| 8 | Complete days | Oct 28 and Oct 29 include their continuation pages (p43, p34), so each day's list runs A–Z (done: Oct 28 +244 rows and 14 rights from p43, Oct 29 +171 rows and 12 rights from p34; 1,063 securities; 713 of 713 Net changes agree; the Sales column adds up to 95.5% and 97.3% of the printed day totals, 97.3% and 99.7% counting cells marked `[?]`) |
| 9 | Second paper | one day transcribed from a second paper; cross-paper disagreements under 1% of cells |
| 10 | Sustained | 10 trading days transcribed; `generator build` still within 10% of the baseline |

## Markets pages

Each issue with `kind = "table"` articles gets `/YYYY/MM/DD/<paper>/markets/` (`generator/markets.odin`)
and a Markets panel on its issue page; the day page links it. Tables are grouped by title keywords
into sections (Curb, bonds, stocks, unlisted, out-of-town exchanges, money, commodities,
dividends, other), so an article's title decides its section. "The day in figures" is drawn per
exchange (NYSE, then Curb) from that issue's daily quotes: shares traded (the printed Day's Sales if
transcribed), advances/declines/unchanged with a breadth bar, a histogram of % changes, and the
most active, biggest declines and biggest gains. Each table is shown whole with a row filter.
Stories tagged with market tags are listed as market news. A stock table inside a `kind = "story"`
article is `period = "summary"` (a selection), not part of the day's list.

`securities.toml` holds NYSE issues only: Curb rows are not mapped (same printed names, other
companies), and the quote benchmarks above count NYSE rows only.

### Financial pages benchmark (Oct 29, 1929 NYT, then other issues)

Goal (owner, 2026-12-05): every financial table of the Oct 29 NYT transcribed and shown on its
markets page; then the same for every issue. One commit per milestone.

| # | Milestone | Passes when |
|---|---|---|
| F1 | Markets page | issue panel + markets page with per-exchange figures, sections, filterable tables, market news (done) |
| F2 | Curb, p48 | `transactions-on-the-new-york-curb-exchange-monday-october-28.md`: summary table, 688 stock rows (Adams Express–Zonite), 9 rights; `verify` 0 problems, 121 cells `[?]` (done) |
| F3 | Curb, p49 | append p49 to the same article (second box): the rest of the rights (top left), Domestic Bonds (left column, ~250 rows), Foreign Bonds (top of centre column); new articles for "Curb Bid and Asked Quotations" (centre, ~250) and "Dividends Declared" (centre bottom) |
| F4 | Bonds, p46 | NYSE bond sales (large) as a `kind = "table"` article titled with "Bonds" |
| F5 | Unlisted, p50 | over-the-counter securities |
| F6 | Out of town, p51 | other exchanges and mining stocks |
| F7 | Money, p45 + p52 | money/call loans, investment trusts, London/Paris/Berlin, foreign exchange, redemption notices |
| F8 | Commodities, p47 + p53 | Produce Exchange, grain/wheat, bank and trust company stocks |
| F9 | Market news, p42 + p44 + p48 left | financial stories ("Topics in Wall Street"), railway earnings table and "Railway Incomes Less Last Month" (p48, x 0.18–0.30) |
| F10 | Star | Washington Evening Star Oct 29 financial pages 13–15 |
| F11 | Curb securities | Curb entries in `securities.toml` (marked by exchange) so Curb rows map and get pages |

How the p48 Curb table was read (and how to do p49): the scans are skewed about 3–4°. (Since T5
`crop` turns the page upright itself, measured at −3.86° for p48, so use `crop --box` on it
rather than rotating by hand; the strip sizes below still apply.) p48 was rotated by hand
(`magick full.jpg -background white -rotate -3 +repage p48r.jpg`), then cropped in
strips of the rotated image about 0.075 of the page high and one block wide, at 1.8–1.9×
(`magick p48r.jpg -crop WxH+X+Y +repage -resize 180% out.jpg`, fractions × image size).
Columns still lean: x drifts about −0.002 for every 0.068 down. In straightened strips each Sales
figure sits slightly below its row: assign it to the row above. Start strips ~0.01 left of the
1929 High column, or the leading digit of a 3-digit high is lost. Sixteenths are written `7/16`,
`2 7/16` (parse_price reads them). Rights go in a separate table with a `Rights | Expire` header,
like the NYSE article, so they are not quotes.

### Companies benchmark (October 1929)

Goal (owner, 2026-12-08): every company named in a transcribed article is tagged, and the archive
holds a list of the companies that existed in 1929, with the papers themselves as the evidence.
Tagging is `names.toml`: an article mentions a company when one of its printed forms appears in
the text, so tagging means adding entries and forms, not editing articles. One commit per milestone.

| # | Milestone | Passes when |
|---|---|---|
| C1 | NYSE companies | one `names.toml` company per issuer in `securities.toml`, every security linked by `company`; drafted entries `checked = false`; the full name and, when safe, the name without "Company"/"Corporation" as printed forms (done 2026-12-08: 763 new companies + 27 existing, all 1,165 securities linked; short forms that read as ordinary words dropped: "Fair", "North American", "Pacific Coast", "American International", "Railroad Securities") |
| C2 | Check | `generator verify --names` lists phrases in article text that look like a company (capitalised words ending in Company, Corporation, Co., Inc., Bank, Trust, Railroad, Railway; "of <Name>" taken in) and that no printed form covers, most frequent first; table rows and headline decks (capitals or title case) are skipped; `names_verify_test.odin` (done 2026-12-08: 157 phrases in 426 articles, 64 covered, 78 distinct left after adding the Oct 24 pool banks, the Bank for International Settlements, Kuhn, Loeb and the Stock Clearing Corporation) |
| C3 | October covered | `verify --names` reports nothing for 1929-10 articles: each phrase gets an entry or a form, or the detector is fixed so it is no longer reported (a phrase that is not a company) |
| C4 | Curb | Curb Exchange companies (F11) added the same way, from the Curb tables of Oct 28–29 |
| C5 | Unlisted | banks, brokers, private firms and advertisers named in October articles have entries with `notes` saying where the paper names them, since no listing proves them |
| C6 | Reviewed | the owner reviews drafted companies (`checked = true`), highest-volume securities first; every company in an October front-page story is reviewed |

### Transcription benchmark (front pages and jumps)

Baseline (2026-12-04, NYT Oct 1–7 front pages): 48 crop tiles a page on average, 16–21 articles,
80–82% coverage, 49 stories ending in "Continued on Page N" (all their pages are scanned),
4 lead stories cut off at the foot of the scan. Planned milestones, one commit each:

| # | Milestone | Passes when |
|---|---|---|
| T1 | October front pages | every scanned NYT front page of October 1929 (Oct 1–7, 28–31) at ≥ 80% coverage (done: Oct 7 finished, Oct 6 and 28 boxes extended to their printed lines, Oct 30 and 31 transcribed; all 11 at 80–82%, 215 articles on page 1) |
| T2 | Box check | `generator verify` warns when two boxes on a page overlap by more than 10% of the smaller box, and reports coverage per page; 0 warnings on the October front pages (done: 9 overlaps found in 5 articles, all boxes drawn too long; fixed on the scan, now 0; `boxes_test.odin`) |
| T3 | Open jumps | `generator jumps` lists every "Continued on Page N" not yet followed, with the target page and whether its scan exists; the list matches `grep` (done: 53 open jumps, all with scans; matches `grep -i`, which caught one lower-case "page 34" a plain grep missed; `jumps_test.odin`) |
| T4 | Jumps followed | every front-page story of Oct 1–7 is complete: its continuation is appended (second box on page N) and its jump line removed; 0 open jumps for those days in `generator jumps` |
| T5 | Cheaper pages | a front page in ≤ 35 crop tiles at ≥ 80% coverage, with no loss of legibility (images are not shrunk; T6 guards accuracy). Tools: `crop --column N` (the eight column edges built in, starting at the foot of the item above) and the day's skew measured once and applied, so no column is cut and re-cropped. Each page is transcribed in a fresh session, and each transcription commit records tiles, total pixels read and coverage (e.g. "34 tiles, 24 megapixels, 81%"), since pixels, not tiles, are the real token cost (tool done: crops come from the page turned upright, skew measured once per page by the column profile and kept in `skew.txt`; `--column N` uses the page's own nine gutters, found and kept in `columns.txt`, in tiles one column wide and ≤ 1560 px tall, so a full column is 4 tiles and a page about 32; `--to-scan` turns an upright box into an article box; `--tally` gives tiles and megapixels; `skew_test.odin`; sheared frames, whose columns and text lines lean by different angles, are measured on both and straightened by an affine shear, `COLS,LINES` in `skew.txt`; `--plan` budgets a page (every column plus the weather ear, about 33 tiles), tiles overlap 60 px with a short last tile, `--column A-B` cuts banners and two-column measures as one strip, `--weather` cuts the ear in one tile, and `--to-scan A-B,Y0,Y1` gives gutter-aligned boxes inside the leaning outline, so neighbours never overlap; `crop_test.odin`. Oct 24 and 26 front pages: 37 and 39 tiles at 80–81% before these. Passes when a page is transcribed with it) |
| T6 | Accuracy | the owner proofreads 20 randomly chosen paragraphs from T1 against the scan: ≤ 1 word wrong in 500, no dropped or repeated line; each error found is fixed and its cause added to TRANSCRIBING.md |
| T7 | Double reading | 10 random paragraphs re-read from a zoom-2 crop by a fresh session and diffed with the saved text; disagreements ≤ 1 in 500 words, each one settled on the scan |
| T8 | Names | every person and place in the T1 front-page headlines resolves to a `names.toml` entry or is listed as unknown; 0 duplicate entries |

### Future features (requested by the owner, 2026-12-21)

Not yet designed: each gets its "Passes when" settled before work starts. One commit per milestone.

| # | Milestone | Passes when |
|---|---|---|
| X1 | Search | site-wide search over article text, titles, names and securities (see Build order, step 5) |
| X2 | Comments | comments at the bottom of every page, front page included, and a recent-comments section on the home page (how is not chosen; FastComments ruled out 2026-12-21) |
| X3 | Dec 5–6, 1929 | the Dec 5 and Dec 6, 1929 issues transcribed |
| X4 | Modern prices | a security with `prices = "market-data/<file>.csv"` (Nasdaq historical-data columns, split-adjusted) and `ticker` in `securities.toml` gets "Since 1929" on its page: one row per year (days, high, low, last close, average volume), the CSV linked under `/data/market/`; `generator/modern.odin`, `modern_test.odin` (started 2026-12-21: Hershey common, HSY, 1980-03-17 to 2026-12-30; passes when every 1929 security with a living successor has its file) |
| X5 | Inflation | "In <year> dollars" under X4: the last firm 1929 close and each year's last close times CPI-U(latest month) / CPI-U(month of the price), from `market-data/cpi-u.csv` (BLS CPI-U, FRED series CPIAUCNS, monthly from 1913); a note lists the splits (`splits = ["YYYY-MM-DD N:1"]`), and `splits_complete = false` adds that earlier ones are not yet known (the columns "Shares per 1929 share" and "One 1929 share" were removed 2026-12-31 at the owner's request) `site.featured_securities` (a list) puts panels on the home page under "Featured securities", after Recent uploads: per security its printed 1929 figures (first → last close, the year's range, its worst day), one sentence on the last close in today's dollars and what one 1929 share became, the chart, the daily table and the same in today's dollars (scrolling boxes), and up to four stories that name the company. Every security page with daily quotes also gets "Daily, in <year> dollars" below its Daily table: each price cell (First … 1929 Low, not Sales) times the same multiplier for its trading month (started 2026-12-21: Hershey splits 1983–2004 from its 2019 fact book, ×24; 1929–1983 not yet known. Later: an unofficial inflation measure beside CPI-U) |
| X6 | Companies and reports | `/companies/<names.toml id>/` for a company with more than one quoted security or a filing: a card per security (common first, then class A/B, preferred, prior preferred) with its last 1929 close and range, one table of their daily closes side by side, and "Reports" from `market-data/filings.toml` (form, period, net sales, gross and operating profit, net income, diluted EPS, the PDF under `/data/filings/`); since 2026-12-31 (owner's request) every security of such a company is shown in full on this page, one section each (`#<security id>`), and `/securities/<id>/` forwards there; a security whose company has no other keeps its own page; `generator/companies.odin`, `companies_test.odin` (started 2026-12-21: Hershey common, preferred, prior preferred; Q3 2026 10-Q) |
| X7 | Statistics | Every security page with two or more daily closes gets "Statistics" under its chart: tiles (last close, change since the first close on file, distance below the printed 1929 high, deepest fall, typical daily move, days up and down, shares traded); a table of the first, last, highest and lowest closes, intraday extremes, the printed 1929 range, the deepest fall and biggest climb close to close, longest runs of rises and falls on consecutive trading days, average and standard deviation of daily moves, average day range, sales (total, average, busiest and quietest day, value at the closing price) and the dividend yield; the five best and worst days; "Against the market", where the market is the median percent move of every NYSE stock in that day's table (paper with most rows, at least 100), with both compounded, days beaten, beta and correlation; and month by month. The crash day by day (Sep 3, Oct 23, 24, 28, 29, 30, Nov 13) sits beside the price chart at the top (owner's request, 2026-12-31); tables of more than 15 rows scroll in their own box. One row per day (the NYT's when two papers printed it); [?] cells are not counted. `generator/security_stats.odin` (started 2026-12-22) |
| X8 | Market value | A security with `shares`, `shares_date` and `shares_source` in `securities.toml` gets "Market value" on its page: what all its shares were worth at each close (Last × shares) and what holders gained or lost that day (Net × shares), in 1929 dollars and in today's (CPI-U as in X5); tiles for the last value, the worst day and the fall from the highest to the lowest later close. One count is used for every day and the page says so. Counts: the sixteen the NYT printed Oct 29, 1929 (shares listed), the rest from Poor's 1930 (HathiTrust), year-end 1929. `generator/market_value.odin` (done: 54 securities; ten of the NYT's own Oct 28 losses come out within $20) |
| X9 | Company standard | Every company page follows one order and one way of describing its data, set out in `docs/company-pages.md` (owner's request, 2026-12-31, Hershey first): the company in words (what it was; how it stood in October 1929) with a box of basic facts, from `market-data/companies.toml`; the stock cards; each security with a sentence on what its holder was entitled to (`terms` in `securities.toml`, else a general one per class); yearly accounts for 1928 and 1929 from `market-data/annual-reports.toml`, with profit per share and the crash-day prices as years of 1928 profit; closes side by side; reports; How to read this page; numbered sources. The generator stops when a required field is missing, a source is not cited, or accounts do not add up. `generator/company_profile.odin` |
| X10 | Report files | A company's yearly reports as PDF, on its page under "Annual reports" by decade. The files stay outside git in `paths.reports` (`~/newsarchive-data/reports/<company id>/`), are listed in `market-data/report-files.toml` with pages and size, and have checksums in `report-files.sha256`. `site` files are hard-linked into `/data/reports/`; `link` ones, which may still be under copyright, point to the source. Hershey 1920–2004, 88 files (2026-12-31). `generator/report_files.odin` |

## Testing

Fixture set in `testdata/` (partial issue, whole-issue magazine, two-page article, page without images,
untagged scan) with snapshot tests (`odin test generator`, see `testdata/README.md`);
link check (`generator check`) after every build; preview with `python -m http.server -d build`.

## Build order

1. Scan import: review untagged → rename, split whole issues, `papers.toml`, JPEG extraction,
   WebP, full-page OCR, cache.
2. Generator: pages, CSS/JS, JSON data, SEO files, nginx config; deploy to a new VPS.
3. Desktop app (with viewer written renderer-agnostic from the start).
4. Phone app (Android, then iPhone).
5. Later: search, translations, bulk Claude pass.

## Separately

Rotate the PostgREST JWT secret committed in the old repo (`.ysf_cli.conf`, buckbreaker.com repo).
