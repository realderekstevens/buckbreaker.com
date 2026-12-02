# buckbreaker.com — newspaper archive

A static site for reading and transcribing old newspapers, page by page.
Scope: newspapers only (the old stock screener / Postgres / finviz side is dropped).

## Repo layout

```
archive/     shared Odin package: frontmatter (TOML subset) parser, scan filename parsing, scan index
generator/   CLI: scans + articles -> static HTML/CSS/JS in build/
desk/        raylib + Clay desktop transcription tool (setup borrowed from ~/Work/raylib-clay-app)
articles/    markdown articles (source of truth, in git)
site/static/ fonts, CSS, JS copied into the build
papers.toml  paper codes -> full names
```

Language: Odin. HTML is written by plain Odin procs into `strings.Builder` (no template language).
Markdown via `vendor:commonmark`; frontmatter via a small hand-written TOML-subset parser
(strings, dates, numbers, string arrays).

## Scans

- ~2,408 single-page PDFs (16 GB), each wrapping one 300 dpi grayscale JPEG (~4968×6323).
- Live outside git; path set in config. Copied off the external drive onto the internal disk.
- Canonical name: `YYYY-MM-DD_<paper>_p<NN>.pdf`, e.g. `1929-10-29_wsj_p01.pdf`.
- Paper codes in `papers.toml`: `wsj` (all previously untagged scans), `nyt`, `time`, `star`, …
- Scans define which issues/pages exist. No empty per-date content files.
- Build fails on impossible dates (e.g. the old `1923/11/31`) or missing page numbers.
- Everything is published — no date cutoff, no copyright filter (the owner holds the rights).

## Image pipeline (cached by file size + mtime, parallel across cores)

1. `pdfimages -j` extracts the original JPEG losslessly → used as the zoom image.
2. ImageMagick → WebP at ~300 px (thumbnail) and ~1600 px (reading).
3. Tesseract full-page OCR → raw text, cached.

## Articles

Markdown with TOML frontmatter (format of the existing 9 articles):

```toml
+++
title       = "…"
date        = 1929-10-29
publication = "wsj"
page        = 1
column      = 3
byline      = "…"
summary     = "…"
box         = [x, y, w, h]          # pixels on the full-res scan
status      = "ocr"                 # ocr | corrected | proofread
+++
```

- Stock tables are transcribed as markdown tables (no database).
- Contributors may submit via GitHub PRs.
- Translations later as sibling files (`slug.zh.md`, `slug.ru.md`).

## URLs

- `/1929/10/29/` — all papers that day
- `/1929/10/29/wsj/1/` — a page (scan + its articles + collapsed raw OCR)
- `/1929/10/29/wsj/<slug>/` — an article
- Original PDF linked from every page.
- Generator emits an nginx redirect map for old Hugo URLs (the 9 articles, old `/pdf/...` names).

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

- Type (self-hosted): IBM Plex Mono for UI/chrome; IBM Plex Serif for article text;
  headlines Plex Serif bold, uppercase, letter-spaced.
- Scans: **microfilm mode** by default (CSS invert + blue tint), toggle to the original paper,
  choice remembered. Zoom respects the mode.
- Wide screens: scan left, text right. Phones: stacked.
- No fake-vintage textures or fonts.

## JavaScript

Site fully works without JS (plain links, plain images). Progressive extras, < 10 KB total:
on-demand full-res zoom/pan (~3 KB), ←/→ page turning, hover-highlight of article boxes,
microfilm toggle. Search deferred; later an Odin-generated index + a few lines of JS.

## Desk tool

Open an issue → drag a box around an article → Tesseract OCRs just that crop →
tool writes the `.md` (box/date/page prefilled, `status = "ocr"`) and opens it in `$EDITOR`,
keeping the zoomed crop on screen. No in-app text editor.

## Deploy

rsync `build/` to the existing VPS, replacing the Hugo site at buckbreaker.com.

## Build order

1. Scan import: rename + `papers.toml`, JPEG extraction, WebP, full-page OCR, cache.
2. Generator: calendar/issue/page/article pages, CSS/JS, redirects; deploy, replace Hugo.
3. Desk tool.
4. Later: search, translations.

## Separately

Rotate the PostgREST JWT secret committed in the old repo (`.ysf_cli.conf`, buckbreaker.com repo).
