# Transcribing a page

Claude Code transcribes in a session (reading crops of the scan itself); a person proofreads on the
site. Every item on a page becomes its own article file — stories, tables, ads, notices, weather.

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

Tiles overlap by 40 px; skip the repeated rows at the top of each tile. If a tile clips the right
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

### Tables

One Markdown table per printed table, in printed order. Column headers the checker understands:

| Header | Meaning |
|---|---|
| `1929 High`, `1929 Low` (any "<year> High/Low", or `Year High/Low`) | range for the year |
| `High`, `Low`, `Last` (or `Close`), `Open` | the period's prices |
| `Sales` | shares traded, whole number with commas |
| `Bid`, `Ask` | quotes |
| `Stock` | the name as printed (used to link names); `Do` rows belong to the stock above |
| `Div`, `Net` | dividend rate as printed, net change |

Use `..` where the paper prints `..` (no change).

## 4. Save

`articles/YYYY/MM/DD/<paper>/<slug>.md`:

```toml
+++
title          = "New York Stock Exchange: Week Ended October 26, 1929"
kind           = "table"            # story | table | ad | notice | weather | photo | other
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
Then `generator build` and look at the page: the coverage line ("N% of this page is transcribed")
shows what is left.

## 6. Proofread (a person)

Compare text and scan side by side on the site, starting with `[?]` cells. Remove each `[?]` once
settled, then raise `status` to `corrected` (fixed by a person) or `proofread` (checked in full).

## Names

`names.toml` lists companies, people and places with every printed spelling:

```toml
[north-lily]
name    = "North Lily Mining Company"
kind    = "company"
printed = ["Norilly", "North Lily"]
```

The site links every appearance to `/names/<id>/`. Add an entry only when the identification is
certain; leave unknown abbreviations alone.
