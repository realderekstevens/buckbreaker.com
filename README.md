# BuckBreaker

**Historic newspapers, page by page, with every story transcribed.**
Live at **[buckbreaker.com](https://buckbreaker.com)**

![Scrolling the BuckBreaker home page: recent uploads, new transcriptions and the October 1929 front pages](docs/home-scroll.webp)

BuckBreaker is an archive of original newspaper scans, from the Titanic in 1912 to Dallas in 1963.
Each scanned page sits beside a full transcription that breaks out every story, table and notice as
its own article. Names are linked, so a company or a person can be followed from one day to the next.

The featured event is the **American Great Crash**: October 1929 as *The New York Times* and other papers printed it, including
the full New York Stock Exchange table for each trading day.

| | |
|---|---|
| Page scans | 6,467, from 38 publications |
| Transcribed articles | 677 |
| NYSE daily stock tables, October 1929 | 10 trading days, 8,400+ quote rows, every row linked to its security |
| People, companies and places | 840 |
| Years covered | 1912 – 1963 |

## On the site

- **[Dates](https://buckbreaker.com/1929/)**: browse by day, with a calendar of every scanned issue.
- **[Events](https://buckbreaker.com/events/)**: the American Great Crash, the JFK assassination,
  and the Leo Frank case, told through the stories that covered them.
- **Stock tables** that you can filter, sort and resize, with the original page scan below.
  Each one can be downloaded as CSV.
- **Names**: every printed spelling of a person or company points to one page.
- **The original scan of every page** at full size, never re-compressed.

<table>
<tr>
<td><img src="docs/nyse.png" alt="NYSE table for October 28, 1929"></td>
<td><img src="docs/article.png" alt="President Is Killed by Sniper in Texas, The Evening Star, November 22, 1963"></td>
</tr>
<tr>
<td align="center"><a href="https://buckbreaker.com/1929/10/29/nyt/transactions-on-the-new-york-stock-exchange-monday-october-28/">NYSE, Monday, October 28, 1929</a></td>
<td align="center"><a href="https://buckbreaker.com/1963/11/22/star/president-killed/">The Evening Star, November 22, 1963</a></td>
</tr>
</table>

## Help proofread

Every transcription starts as an AI reading of the scan, and every one needs a human eye. So far
**4 of 677 articles** have been corrected by a person, and **2,793 cells** across 71 articles are
marked `[?]`: figures the machine couldn't settle from the print.

![The October 28, 1929 NYSE table, row by row, with its unsettled cells marked [?]](docs/nyse-scroll.webp)

You don't need to install anything:

1. Open any article on [buckbreaker.com](https://buckbreaker.com). The page scan is beside the text;
   click it to open the page and zoom into the print.
2. Look for `[?]` marks first, or read the text against the scan line by line.
3. Click **Edit this page** at the bottom of the article. It opens the article's Markdown file
   here on GitHub. Fix what's wrong, remove each `[?]` you settle, and change `status = "ocr"` to
   `status = "corrected"`.
4. Propose the change. GitHub turns it into a pull request, and it goes live once it's merged.

Keep the paper's own spelling and mistakes: transcribe what was printed, not what should have been.
[TRANSCRIBING.md](TRANSCRIBING.md) has the full format, including how tables and notes are written.

## How it is built

A small static-site generator written in [Odin](https://odin-lang.org) turns the scans and the
Markdown articles into plain HTML, CSS and a little JavaScript. There is no framework and no
database, and nginx serves the files. A raylib desk tool for drawing article boxes and
transcribing is planned next, then a phone reader.

```
articles/        transcriptions, one Markdown file per article (YYYY/MM/DD/paper/slug.md)
generator/       the site generator and checks (build, verify, link check, crop)
archive/         shared Odin package: TOML parser, scan names, config
site/static/     CSS, JS, IBM Plex fonts
papers.toml      publications          names.toml       people, companies, places
securities.toml  stock-table names     events.toml      events and their tags
deploy/          nginx config and deploy script
```

```sh
odin test generator -out:/tmp/gen-test           # tests, including a full test-site build
odin build generator -out:build-tools/generator
./build-tools/generator build                    # site -> build/site, then link check
python3 -m http.server 8765 -d build/site        # preview at http://localhost:8765
```

The scans are kept outside git. The full design is in [DESIGN.md](DESIGN.md).
