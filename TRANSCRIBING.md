# Transcribing a page

Claude Code transcribes in a session (reading crops of the scan itself); a person proofreads on the
site. Every item on a page becomes its own article file — stories, tables, ads, notices, weather.

> **Here to proofread?** You only need [section 6](#6-proofread-a-person) and
> [section 3](#3-write-what-is-printed). The rest of this file is the transcription workflow.

## Session workflow

The loop that works, one page at a time:

1. **Pick up open work.** List stories still waiting for their continuation:
   `generator jumps [--date YYYY-MM-DD]` (target page, scan, articles already on it) — a page that holds a continuation is merged into the
   existing article (see *Jumps*), not written as a new one.
2. **Overview** the page (step 1) and note the column edges and every item: headline, column,
   rough y-range. Front pages and news pages have 8 columns of ~0.117 page width each.
3. **Go column by column, left to right, top to bottom.** Crop one column (step 2), read every
   tile, and save each item as soon as its last line is read — don't hold a whole page in memory.
   For a long item, append paragraphs to a scratch file (`$TMPDIR/<slug>.md`) tile by tile, then
   prepend the frontmatter. Check for words split across tiles ("con- / tinued") when joining.
4. **Ads and notices last** in each column; they need wider or larger tiles.
5. **Check** (step 5): `verify`, `build`, coverage per page. Aim for ~80%+; the rest is margins and
   gutters. Anything missing at a higher figure is an item you skipped.
6. **Report** to the owner: articles written per page, coverage, `[?]` cells, open continuations,
   anything printed wrong. Commit only when the owner asks.
7. **Paper errors go in the article they belong to.** Write the italic `*"..." as printed.*` note at
   the end of the article where the error is, while that article is open; don't collect them for later.
8. **Give a status line every few items** ("Oct 5: 12 items done; reading column 5"). A page is
   30–50 tool calls, and the owner may be watching from another device.

### Front pages (NYT, October 1929)

Seven front pages (Oct 1–7) took about 48 crop tiles each and gave 16–21 articles at 80–82%.
What the layout always holds, so a page can be planned from the overview in one look.
Start with `crop <page> --plan`: it lists the commands for every column and the weather ear and
the total (about 33 tiles, 30 MP), a budget against the T5 target of 35. Adjust it from the overview
for banners and boxed items, and add nothing else unless a tile is unreadable.


- **Eight columns**, left edges ≈ 0.030, 0.148, 0.263, 0.378, 0.493, 0.608, 0.723, 0.840 (each page's
  own edges, ±0.015 of these, are in `columns.txt` once a column has been cropped).
  The lead story is in column 8: its headline spans columns 6–8 (sometimes 5–8) at y ≈ 0.115–0.19,
  its decks and body run down column 8. Give it two boxes: the spanning headline, then the column.
  The second story is in column 1, often with a two-column headline (cols 1–2).
- **Boxed items in italic heads** (two columns wide) sit at the top of columns 2–4 and at the foot
  of the page across columns 2–3, 5–6 or 6–7. Crop them with `--column 2-3 --from Y --to Y` (the
  strip lies on the page's own gutters; tiles get shorter as the strip widens, to stay readable).
  Check their y-extent before cropping the columns beside them, so no column crop runs into them.
- **A reading notice at the foot of every column** ("...—Advt."), 5–8 per page. The same advertisers
  recur (Murray Anderson's Almanac, Abbott's Bitters, Yellow Taxi, Knickerbocker hats, "Whoopee",
  Eatmor, Whiting): reuse the earlier file's title and tags, and read the text again, since it changes.
- **Weather ear:** `crop <page> --weather` gives the whole box in one enlarged tile. The page number for the forecast is small: mark it `[?]` unless sharp.
- **Skew is taken out for you.** Every crop (and the overview) comes from the page turned upright:
  the first crop of a page measures its skew and keeps it in `skew.txt` in the crops folder. Fractions
  you give and the tool prints are on the upright page; each tile also prints its `scan box`. Article
  `boxes` are on the scan. For an item in whole columns use
  `crop <page> --to-scan A-B,Y0,Y1` (columns A to B, or one column N, from Y0 to Y1 on the upright page):
  the sides sit just inside the gutters and the box is the one *inside* the leaning outline, so boxes
  in neighbouring columns never overlap and need no trimming. For any other box,
  `--to-scan x,y,w,h` (add `--snap` to move sides near a gutter onto it). (Front pages lean 0–0.6°, so the two differ by under
  0.003 there; table pages lean 3–4°, where it matters.)
  Some microfilm frames are **sheared**, not turned: the columns lean but the text lines stay level
  (1929-10-25 p4: columns −3.76°, lines 0°). The measurement checks the lines separately and then
  keeps two angles, `COLS,LINES`, in `skew.txt` ("note: page is sheared" is printed). A plain turn
  would leave such a page's lines tilted and its columns drifting sideways down the tile. To set it by
  hand: `--skew COLS,LINES` (or `--skew DEG` for a plain turn); the value is kept for later crops.
- **Tiles overlap by 60 px** (a line and a half) and the last tile of a column is only as long as
  what is left, so skip just the first line of each tile when joining.
- **Crop columns with `--column N`**: the page's own nine gutters are found (kept in `columns.txt`), so
  the crop is exactly one column, never clipped, in tiles one column wide and up to 1560 px tall —
  4 tiles for a full column, about 32 for a page. Start it at the foot of the item above
  (`--from 0.42`) so saved headlines are not read again, and stop it with `--to` above a boxed item.
  Crop a story whose headline you saw in the overview once, at full height, rather than in pieces.
  `--column` is for the eight-column news layout; table pages and ads use `--box`.
- **Count what you read.** `crop <page> --tally` gives tiles and megapixels cut for the page so far
  (the overview included); put the figures in the transcription commit ("32 tiles, 31 megapixels,
  81%"). `--tally --reset` before a page is started again.
- **The foot of column 8 is often cut off** on the scan (Oct 3–6): the lead story's last lines and
  its "Continued on Page" line are missing. End the article where the scan ends, with
  `*The foot of the column, with its continuation line, is not visible on the scan.*`
- **Boxes must not overlap.** When an item is found below another in the same column, shorten the
  upper item's box to end where the new one starts.
- **Weekly tables in stories** (a week's range, as in the Sunday market story) name their first
  column `Issue`, not `Stock`, so they stay out of the daily quotes dataset.
- A `Stock` table inside a `kind = "story"` article (a selection of the day's biggest moves) goes
  into the quotes dataset as `period = "summary"`, dated the previous trading day unless the story
  writes a date: it is kept, but not charted or checked against the full daily list.
- `kind = "notice"` is for classified columns only; a short boxed announcement is a `story`.

Build the CLI outside `build-tools/` if `derive` may be running (`odin build generator -out:$TMPDIR/generator`),
and run every command from the repo root.

## 1. Map the page

```sh
./build-tools/generator crop 1929-10-28_nyt_p32 --overview
```

Writes `~/newsarchive-data/crops/<page>/overview.jpg`: the page 1000 px wide with a red grid every 5%
(labels every 10%). Read off a box `x, y, w, h` (fractions of the page) for each item. An item that
continues on another page gets one more box there; boxes are listed in reading order.

## 2. Crop and read

```sh
# stories, ads: full resolution
./build-tools/generator crop <page> --box 0.165,0.040,0.113,0.755
# tables: enlarged, short tiles, so fractions are legible
./build-tools/generator crop <page> --box 0.279,0.098,0.174,0.894 --tile 910x330 --zoom 2
```

Settings that read well on 1920s newsprint:

| Item | Box | Flags |
|---|---|---|
| one text column | `--column N` (no box needed) | defaults (one column wide, 1560 px tall) |
| classified / agate type | one column | `--tile 650x800 --zoom 1.3` |
| ad 1 column wide | w ≈ 0.13 | `--tile 700x1000 --zoom 1.0` |
| ad 2 columns wide | w ≈ 0.24 | `--tile 1250x1000 --zoom 1.0` |
| tables | see above | `--tile 910x330 --zoom 2` |

A zoom above 1.0 on a full column splits it into left and right half-tiles that repeat each other;
keep 1.0 and narrow the box instead. If a tile's text runs off its left or right side, the box
straddles two columns: move x to the column rule and re-crop.

Tiles overlap by 60 px; skip the repeated rows at the top of each tile. If a tile clips the right
edge of a column (net-change fractions), widen the box. Never read small print from the overview.

## 3. Write what is printed

- Spelling, abbreviations and capitals exactly as printed ("Norilly", "Am Rol'g M", "BALDWIN LOC").
  Full names go in `names.toml`, not in the text.
- Fractions as single characters: ½ ¼ ¾ ⅛ ⅜ ⅝ ⅞. Minus as `-`, plus as `+`.
- Footnote marks stay where they are printed: `*112½`, `x55⅞`, `xr29`, `(†4½)`.
- A character you cannot read with confidence: write your best reading and add `[?]` — `194⅞[?]`.
  Do not "fix" a figure because the order check would like it; if the print itself is inconsistent,
  keep what is printed and mark it.
- Dotted leaders, column rules and hyphenation at line ends are dropped; paragraphs are kept.
- Headlines and decks go in `title` (and the first lines of the body if there are several decks).
- The paper's own errors stay as printed ("Rpublican", a wrong first name, a sentence ending in a
  comma); add one italic line at the end of the body saying what looks wrong:
  `*"Rpublican" as printed.*` Never correct the text itself.

### Story layout

```markdown
**Second deck—As Printed, With Its Dashes.**

By WALTER DURANTY.            ← byline, plain

*Special to The New York Times.*      ← credit line, italic

WASHINGTON, Oct. 27.—First paragraph, with the dateline as printed.

**Subhead in the Story**

More paragraphs.
```

The first (main) headline is `title`, in title case; further decks are bold paragraphs at the top.
Quoted letters, lists and verse keep their line breaks (end lines with two spaces).

### Jumps

A story that ends "*Continued on Page 8.*" (or "Continued on Page 8, Column 3.") keeps that line until
page 8 is transcribed. Then the continuation (headed "TARIFF BILL ..., Continued from Page One") is
**merged into the same article**: replace the "Continued on Page" line with the continued text,
drop the "Continued from" head, and add the page-8 box to `boxes`. Never make a second article for a jump.

### Ads, notices, photos

- `kind = "ad"`, slug `ad-<advertiser>-<headline>`. Write all the copy, in order; display type in
  bold, then describe pictures in one italic bracket: `*[Drawing of a pair of gloves]*`,
  `*[Chart, 1921–1929, ...]*`. Coupons keep their fields (`*Name* . . . . .`).
- One-line reading notices at a column foot ("...—Advt.") are small `ad-*` articles of their own.
- A classified column (Public Notices, Lost and Found) is one `kind = "notice"` article: the
  run-in caps of each item in bold, items separated by blank lines, the printed order kept.
- Weather boxes are `kind = "weather"`; photos with captions `kind = "photo"`, the caption as body.

### Checking figures in prose

Tables inside stories (pluralities, votes, budgets) are not order-checked, so add them up yourself:
when the printed total disagrees with its column, keep both as printed, mark the doubtful figure `[?]`,
and add a note: `*The column sums to 402,123.*` Do the same for arithmetic stated in the text.

### Tables

One Markdown table per printed table, in printed order. Column headers the checker understands:

| Header | Meaning |
|---|---|
| `1929 High`, `1929 Low` (any "<year> High/Low", or `Year High/Low`) | range for the year; a day's table headed with another year (`1928 High` in January 1929) is shown as printed and not compared with the day's prices |
| `High`, `Low`, `Last` (or `Close`), `Open` | the period's prices |
| an hour, such as `2:20` | the last price in an afternoon paper that went to press before the close; counts as `Last`, shown with its hour, and the next day's `Net` is not compared with it |
| `Sales` | shares traded, whole number with commas |
| `Bid`, `Ask` | quotes |
| `Stock` | the name as printed (used to link names); `Do` rows belong to the stock above |
| `Div`, `Net` | dividend rate as printed, net change |

Use `..` where the paper prints `..` (no change).

#### Full-page stock tables (a day's NYSE list)

A whole page of quotations (about 700 rows, e.g. `1929-10-29_nyt_p41`) took most of a session.
What worked, and what to do differently:

- **Work block by block into scratch files** (`p41_rows.md`, `p41_b2.md`, ...), rows only, and
  append after every crop pair. A session that runs out mid-page loses nothing; assemble the
  article at the end with a header, `cat` of the files and the footnotes.
- **Scans are skewed.** Within a row, columns further right sit lower, and lower on the page the
  columns shift left (about 0.012 of page width per page height). Shift each crop's `x` by
  `-0.012 × y`. Never match numbers to names by height: read each column top to bottom and pair
  by row order, anchored on a distinctive row (a big sales figure, a three-digit price).
- **Two crops per segment, zoom 2, one image each:** a names crop (year High/Low + name + div,
  `w ≈ 0.125`) and a numbers crop (First … Sales, `w ≈ 0.15`), both `h 0.16`, stepping `y` by
  0.15 so consecutive crops overlap by a row or two. `--tile 1460x2100 --zoom 2.0` returns one
  image per crop. Check that the Sales column is not cut off on the first crop before doing the rest.
- **Arithmetic is the proofreader:** Low ≤ First, Last ≤ High; year Low ≤ day Low; Bid ≤ Ask;
  Last − Net = the previous day's Last. When a cell breaks this, re-look once, then mark `[?]` and
  keep the reading. `generator verify` catches the rest.
- **Token cost:** each zoom-2 image is expensive. Don't re-read a crop to double-check a single
  cell; mark `[?]` instead. Skip the overview once the block boundaries are known (they are the
  same every day on the same page layout). Do the ads on the page in a separate session.
- **Leave the ads and footnotes for last**, and say in the commit what is not done.
- **Second and later days** (Oct 29, `1929-10-30_nyt_p31`, took about two thirds of a session):
  the layout repeats, so go straight to the crops: block 1 at `x 0.16`, block 2 names `x 0.393`
  and numbers `x 0.495`, block 3 names `x 0.618` and numbers `x 0.72`; `y` from 0.075 to 0.825.
  Big names make good anchors because you can check them against the day before (Hershey: Monday
  Last 112, Tuesday Net −26, Last 86).
- **Continuation pages** (`1929-10-29_nyt_p43`, `1929-10-30_nyt_p34`): two narrower blocks
  (w ≈ 0.235), so one crop per segment holds names and numbers: `--box x,y,0.235,0.075 --tile
  1460x2100 --zoom 2.0`, stepping `y` by 0.071 and `x` by −0.001. Append the rows to the day's
  article (one table, A–Z), add the page's boxes, and put the rights in their own table with a
  `Rights` column (not `Stock`), so they stay out of the quotes dataset. On the second day, check
  each Net change against the first day's close as you read: a mismatch is a misreading to look at
  while the crop is open.
- **After assembling a day, map its spellings and check across days.** Add the day's new
  spellings to `securities.toml` (match each unmapped row to the previous day's by 1929
  High/Low and Last − Net, a script can draft this), then run `generator verify --quotes`.
  Each line is a cell to look up on one of the two pages: a ⅜/⅞ misreading usually.
- **Settling the flags without crops** (owner's choice, 2026-12-08): the type is often worn, so
  zooming in rarely settles a cell. Run `python3 -I scripts/settle-quotes.py . q.txt <file>.md` on
  the `verify --quotes` output. For 1929 High/Low, the reading the other days agree on wins and is
  marked `[?]` (a tie marks both). For Last/Net, the cells are only marked. Crop a cell only when
  a tie matters.

### Event tags

If an article belongs to an event in `events.toml` (on `/events/`), add the event's short tag to
its `tags`, e.g. `"black-tuesday"` or `"nyse-halt"`. Use the most specific tag that fits, and as
many as apply; the event's own id (`"great-crash"`, `"jfk-assassination"`) is only for articles
that fit none of its tags. A new tag or event goes in `events.toml` first.

## 4. Save

`articles/YYYY/MM/DD/<paper>/<slug>.md`. The slug is the main headline, lower case, words joined with
`-` (`lost-in-east-river-when-boat-hits-log`); ads start with `ad-`. Boxes are in reading order and
should cover the headline through the last line, so the site's coverage figure stays honest.

```toml
+++
title          = "New York Stock Exchange: Week Ended October 26, 1929"
summary        = "One or two plain sentences: who, what, the key figure."   # shown in listings
kind           = "table"            # story | table | ad | notice | weather | photo | other
tags           = ["crash of 1929", "New York Stock Exchange"]           # lower case, 2–5
boxes          = [{page = 32, x = 0.279, y = 0.098, w = 0.174, h = 0.894}]
status         = "ocr"              # machine transcription, not yet checked by a person
transcribed_by = "claude-opus-5-5"
+++
```

## 5. Check

```sh
./build-tools/generator verify articles/1929/10/28/nyt/<slug>.md
```

Checks every table row (year low ≤ low ≤ last ≤ high ≤ year high, bid ≤ ask, sales are numbers)
and lists every `[?]` cell. Re-read each problem from a 3× crop of that row
(`--box x,y,w,0.016 --zoom 3`); fix misreadings, mark real inconsistencies in the print with `[?]`.
For stock tables, also `generator verify --quotes` (against the day before, see above).
Then `generator build` and look at the page: the coverage line ("N% of this page is transcribed")
shows what is left.

## 6. Proofread (a person)

Compare text and scan side by side on the site, starting with `[?]` cells. Remove each `[?]` once
settled, then raise `status` to `corrected` (fixed by a person) or `proofread` (checked in full).

From the site, no setup needed:

1. On an article page, click the page scan beside the text to open the page, and zoom in on the
   lines you're checking.
2. Click **Edit this page** at the bottom of the article. GitHub opens its Markdown file (you'll be
   asked to fork the repository the first time; that's normal).
3. Edit the text below the `+++` block. Only change `status` in the block above it: `"corrected"`
   if you fixed some things, `"proofread"` if you checked the whole article against the scan.
4. Choose **Propose changes**, then **Create pull request**. Say in a line what you checked
   ("Fixed 12 prices in the A–C rows", "Read the whole story against the scan").

Rules of thumb:

- Write what was printed, including the paper's own misspellings. If something is clearly a
  printing error, keep it and add a note at the end: `*"Goverment" as printed.*`
- Keep fractions as single characters (`½`, `⅜`) and table columns lined up with `|`.
- If you can't settle a figure from the scan either, leave its `[?]`. That's useful information too.

## Names

`names.toml` lists companies, people and places with every printed spelling:

```toml
[north-lily]
name    = "North Lily Mining Company"
kind    = "company"
printed = ["Norilly", "North Lily"]
```

The site links every appearance to `/names/<id>/`. Add an entry only when the identification is
certain; leave unknown abbreviations alone. A printed form can belong to one entry only, and forms
match as whole words, case-sensitively — so add a common word like "Walker" only if every use in the
archive means the same person.

Companies: after transcribing, run `generator verify --names` on the new articles. It lists
company-like phrases ("Guaranty Trust Company", "Kuhn, Loeb & Co.") that no entry covers. Add the
form to the right entry, or a new entry when the company is certain (`notes` saying who it is when
the name alone does not). Entries drafted from the stock tables carry `checked = false` until the
owner reviews them.
