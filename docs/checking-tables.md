# Checking the October 1929 NYSE tables

The New York Times printed the day's full New York Stock Exchange table in the next morning's
issue. Each table in this archive was transcribed from the scan. A cell marked `[?]` was hard to
read, or broke the table's own arithmetic (Low ≤ First, Last ≤ High, the year's range includes the
day's, and Last − Net = the previous day's Last). Those cells need a second pair of eyes.

## How to help

1. Open the article on the site. Its scan box links the full page image (`full.jpg`).
2. Find the row in the Markdown file below and compare each `[?]` cell with the page.
3. Correct the figure and drop the `[?]`. If the page itself is unreadable, leave the mark.
4. Open a pull request. Name the issue date and the rows you checked.

`./build-tools/generator verify articles/1929/10/DD/nyt/<file>.md` lists every `[?]` cell and
every row that breaks the arithmetic (see `TRANSCRIBING.md`, "Tables").

## Tables and `[?]` cells, by issue

| Issue | Trading day | Pages | `[?]` cells | File |
|---|---|---|---:|---|
| Oct. 1 | Monday, September 30 | 35,37 | 170 | `articles/1929/10/01/nyt/transactions-on-the-new-york-stock-exchange-monday-september-30-1929.md` |
| Oct. 2 | Tuesday, October 1 | 39,42 | 184 | `articles/1929/10/02/nyt/transactions-on-the-new-york-stock-exchange-tuesday-october-1-1929.md` |
| Oct. 3 | Wednesday, October 2 | 39,42 | 153 | `articles/1929/10/03/nyt/transactions-on-the-new-york-stock-exchange-wednesday-october-2-1929.md` |
| Oct. 4 | Thursday, October 3 | 35,37 | 176 | `articles/1929/10/04/nyt/transactions-on-the-new-york-stock-exchange-thursday-october-3-1929.md` |
| Oct. 5 | Friday, October 4 | 25,27 | 76 | `articles/1929/10/05/nyt/transactions-on-the-new-york-stock-exchange-friday-october-4-1929.md` |
| Oct. 6 | Saturday, October 5 | 42,45 | 34 | `articles/1929/10/06/nyt/transactions-on-the-new-york-stock-exchange-saturday-october-5-1929.md` |
| Oct. 8 | Monday, October 7 | 37,40 | 39 | `articles/1929/10/08/nyt/transactions-on-the-new-york-stock-exchange-monday-october-7-1929.md` |
| Oct. 9 | Tuesday, October 8 | 39,44 | 182 | `articles/1929/10/09/nyt/transactions-on-the-new-york-stock-exchange-tuesday-october-8-1929.md` |
| Oct. 10 | Wednesday, October 9 | 39,43 | 390 | `articles/1929/10/10/nyt/transactions-on-the-new-york-stock-exchange-wednesday-october-9-1929.md` |
| Oct. 11 | Thursday, October 10 | 44,46 | 261 | `articles/1929/10/11/nyt/transactions-on-the-new-york-stock-exchange-thursday-october-10-1929.md` |
| Oct. 12 | Friday, October 11 | 26,28 | 340 | `articles/1929/10/12/nyt/transactions-on-the-new-york-stock-exchange-friday-october-11-1929.md` |
| Oct. 15 | Monday, October 14 | 40,42 | 390 | `articles/1929/10/15/nyt/transactions-on-the-new-york-stock-exchange-monday-october-14-1929.md` |
| Oct. 16 | Market Averages | 40 | 22 | `articles/1929/10/16/nyt/market-averages-tuesday-october-15-1929.md` |
| Oct. 16 | Money | 40 | 8 | `articles/1929/10/16/nyt/money-tuesday-october-15-1929.md` |
| Oct. 16 | Silver Bullion | 40 | 3 | `articles/1929/10/16/nyt/silver-bullion-october-15.md` |
| Oct. 16 | The Treasury Statement | 40 | 2 | `articles/1929/10/16/nyt/the-treasury-statement-october-12.md` |
| Oct. 16 | Tuesday, October 15 | 39,43 | 406 | `articles/1929/10/16/nyt/transactions-on-the-new-york-stock-exchange-tuesday-october-15.md` |
| Oct. 17 | Wednesday, October 16 | 37,40 | 501 | `articles/1929/10/17/nyt/transactions-on-the-new-york-stock-exchange-wednesday-october-16-1929.md` |
| Oct. 18 | Thursday, October 17 | 36,39 | 489 | `articles/1929/10/18/nyt/transactions-on-the-new-york-stock-exchange-thursday-october-17-1929.md` |
| Oct. 19 | Friday, October 18 | 25,27 | 509 | `articles/1929/10/19/nyt/transactions-on-the-new-york-stock-exchange-friday-october-18-1929.md` |
| Oct. 20 | Saturday, October 19 | 40,43 | 451 | `articles/1929/10/20/nyt/transactions-on-the-new-york-stock-exchange-saturday-october-19-1929.md` |
| Oct. 22 | Monday, October 21 | 38,40 | 296 | `articles/1929/10/22/nyt/transactions-on-the-new-york-stock-exchange-monday-october-21.md` |
| Oct. 23 | Tuesday, October 22 | 37,40 | 324 | `articles/1929/10/23/nyt/transactions-on-the-new-york-stock-exchange-tuesday-october-22.md` |
| Oct. 24 | Wednesday, October 23 | 37,40 | 348 | `articles/1929/10/24/nyt/transactions-on-the-new-york-stock-exchange-wednesday-october-23.md` |
| Oct. 25 | Thursday, October 24 | 40,42 | 368 | `articles/1929/10/25/nyt/transactions-on-the-new-york-stock-exchange-thursday-october-24.md` |
| Oct. 26 | Friday, October 25 | 22,24,25 | 304 | `articles/1929/10/26/nyt/transactions-on-the-new-york-stock-exchange-friday-october-25.md` |
| Oct. 27 | Saturday, October 26 | 36,39 | 603 | `articles/1929/10/27/nyt/transactions-on-the-new-york-stock-exchange-saturday-october-26-1929.md` |
| Oct. 28 | New York Stock Exchange: Week Ended October 26, 1929 | 32,33 | 111 | `articles/1929/10/28/nyt/new-york-stock-exchange-week-ended-october-26.md` |
| Oct. 29 | Monday, October 28 (Curb) | 48 | 122 | `articles/1929/10/29/nyt/transactions-on-the-new-york-curb-exchange-monday-october-28.md` |
| Oct. 29 | Monday, October 28 | 41,43 | 381 | `articles/1929/10/29/nyt/transactions-on-the-new-york-stock-exchange-monday-october-28.md` |
| Oct. 30 | Tuesday, October 29 | 31,34 | 105 | `articles/1929/10/30/nyt/transactions-on-the-new-york-stock-exchange-tuesday-october-29.md` |
| Oct. 31 | Wednesday, October 30 | 32,34 | 62 | `articles/1929/10/31/nyt/transactions-on-the-new-york-stock-exchange-wednesday-october-30.md` |

## Days with no table

- **Oct. 7, 14, 21 and 28 issues** (Mondays): no trading on Sunday. The Oct. 28 issue has the
  weekly summary instead.
- **Oct. 13 issue** (Sunday): no session on Saturday, Oct. 12, 1929, which was Columbus Day. The
  exchange was closed, so there is no table to find. (The Oct. 12 issue's table shows "Holiday" in
  its year-ago column for the same reason: Columbus Day, Oct. 12, 1928.)

## Sales totals that do not add up

- **Oct. 9 issue (Tuesday, Oct. 8).** The stocks' Sales column adds to 3,771,250 shares, 13,160 more
  than the printed day's sales of 3,758,090. The rights add another 385,100. Every Sales figure was
  read twice against the scan, so the excess is in the printed table itself. Nothing to fix here.
- **Oct. 12 issue (Friday, Oct. 11).** The stocks' Sales column adds to 3,899,860 shares, 63,960
  short of the printed day's sales of 3,963,820. The rights add another 160,400. Some Sales figures
  are misread and have not been found. This is the best place to start: the misread Sales cells
  should account for the difference.
- **Oct. 8 issue (Monday, Oct. 7).** The stocks' Sales column adds to 4,230,780 shares, 31,120 short
  of the printed 4,261,900. The rights add another 285,000. A crease and a tear run down the third
  column of page 37 (Man. Shirt to Sinclair). The Bid, Ask and Sales figures there sit up to a line
  out of step with the names. The Mengel sales figure is partly torn away.

## Other `[?]` marks

Stories, front pages and weather boxes also carry `[?]` where a word or figure was unclear. To list
them:

```sh
grep -l '\[?\]' articles/1929/10/*/nyt/*.md | xargs grep -L '^kind *= *"table"'
```
