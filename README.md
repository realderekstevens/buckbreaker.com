# BuckBreaker

**Historic newspapers, page by page, with every story transcribed.**
Live at **[buckbreaker.com](https://buckbreaker.com)**

![October 1929 on the BuckBreaker home page](docs/home.png)

BuckBreaker is an archive of original newspaper scans, from the Titanic in 1912 to Dallas in 1963.
Each scanned page sits beside a full transcription that breaks out every story, table and notice as
its own article. Names are linked, so a company or a person can be followed from one day to the next.

The featured month is **October 1929**: the Great Crash as *The New York Times* printed it, including
the full New York Stock Exchange table for each trading day.

| | |
|---|---|
| Page scans | 3,836, from 37 publications |
| Transcribed articles | 523 |
| NYSE daily quote rows, October 1929 | 7,430, every row linked to its security |
| People, companies and places | 836 |
| Years covered | 1912 – 1963 |

## On the site

- **[Dates](https://buckbreaker.com/1929/)**: browse by day, with a calendar of every scanned issue.
- **[Events](https://buckbreaker.com/events/)**: the American Great Crash, the JFK assassination,
  and the Leo Frank case, told through the stories that covered them.
- **Stock tables** that you can filter, sort and resize, with the original page scan below.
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

## Corrections welcome

Every article page has an **Edit this page** link to its Markdown file here. A cell marked `[?]`
could not be settled from the scan, and each article shows whether it is an unverified AI
transcription or has been corrected by a person. Fixes go in as pull requests.
[TRANSCRIBING.md](TRANSCRIBING.md) describes the format.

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
