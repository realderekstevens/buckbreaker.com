# BuckBreaker: the 1929 stock market crash in the original newspapers

[![Front page of The New York Times, October 29, 1929: Stock Prices Slump $14,000,000,000](docs/social.jpg)](https://buckbreaker.com)

**Read the Great Crash day by day, as it was printed: full page scans, every story typed out, and
the New York Stock Exchange tables as data you can download.**

### [Read it at buckbreaker.com →](https://buckbreaker.com)

## Start here

| Day | What happened | Read |
|---|---|---|
| **October 24, 1929** | [Black Thursday](https://buckbreaker.com/events/great-crash/black-thursday/): 12,894,650 shares | [New York Times](https://buckbreaker.com/1929/10/25/nyt/) · [Los Angeles Times](https://buckbreaker.com/1929/10/25/los-angeles-times/) · [Atlanta Constitution](https://buckbreaker.com/1929/10/25/atlanta-constitution/) · [every stock](https://buckbreaker.com/1929/10/25/nyt/transactions-on-the-new-york-stock-exchange-thursday-october-24/) |
| **October 28, 1929** | [Black Monday](https://buckbreaker.com/events/great-crash/black-monday/): "Stock Prices Slump $14,000,000,000" | [New York Times](https://buckbreaker.com/1929/10/29/nyt/) · [every stock](https://buckbreaker.com/1929/10/29/nyt/transactions-on-the-new-york-stock-exchange-monday-october-28/) |
| **October 29, 1929** | [Black Tuesday](https://buckbreaker.com/events/great-crash/black-tuesday/): 16,410,030 shares | [New York Times](https://buckbreaker.com/1929/10/30/nyt/) |
| **All of 1929** | Every NYSE stock on 81 trading days, with a CSV | [1929 stock prices](https://buckbreaker.com/1929-stock-prices/) · [dataset on Kaggle](https://www.kaggle.com/datasets/buckbreaker/1929-stock-market-crash-nyse-daily-prices) |
| **The whole story** | Bull market, crash, bank failures, New Deal | [The American Great Crash](https://buckbreaker.com/events/great-crash/) |

Also in the archive: the [JFK assassination](https://buckbreaker.com/events/jfk-assassination/),
[Pearl Harbor, D-Day and World War II](https://buckbreaker.com/events/world-war-ii/), the
[Hindenburg disaster](https://buckbreaker.com/events/hindenburg-disaster/) and the
[Leo Frank case](https://buckbreaker.com/events/leo-frank-case/).

## What is in it

| | |
|---|---|
| Page scans | 10,086, in 291 issues of 42 publications |
| Transcribed articles and tables | 2,702 |
| Daily stock quotes | 100,000+ rows, each linked to its company |
| Trading days of 1929 | 81 |
| Years covered | 1912 – 1963 |

*Figures of December 27, 2026.*

## Who it is for

- **Students and teachers:** primary sources on the crash and the Great Depression, in readable text beside the scan.
- **Investors and economists:** daily high, low, close and volume for the stocks of 1929, as CSV files.
- **Family historians and writers:** society pages, obituaries and small-town news, not only the headlines.

## On the site

- **[Dates](https://buckbreaker.com/1929/)**: browse by day, with a calendar of every scanned issue.
- **[Events](https://buckbreaker.com/events/)**: the big stories, told through the reports that covered them.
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
**4 of 2,702 articles** have been marked corrected by a person, and **4,809 table cells** are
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

If the archive is useful to you, a star helps other people find it.
