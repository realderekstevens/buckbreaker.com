# The standard for a company page

Every company page (`/companies/<id>/`) has the same parts in the same order, says the same things
in the same words, and gives a source for every fact. Hershey is the model. What the page is built
from is in DESIGN.md, X6 to X9.

## Order of the page

1. **The company**: two short paragraphs, with a box of basic facts beside them.
2. **Stock cards**: last 1929 close, range, days on file.
3. **Each stock in full**, common first: what its holder was entitled to, the crash day by day
   beside the chart, statistics, market value, daily tables.
4. **Yearly accounts**: 1928 and 1929 side by side, then the price against the profit.
5. **Closes side by side**, when there is more than one stock.
6. **Annual reports**: the company's own reports as PDF files, by year; then **Recent filings** of
   today's company, if it still exists.
7. **How to read this page**: the same definitions everywhere.
8. **Sources**, numbered.

A part with no data is left out. It is never filled with a guess.

## What to fill in

| Where | What |
|---|---|
| `market-data/companies.toml` | the two paragraphs, the facts and the sources |
| `market-data/annual-reports.toml` | the 1928 and 1929 accounts, one entry each |
| `securities.toml` | per stock: `shares`, `shares_date`, `shares_source`, and `terms` |

**The company** (`about`, 40 to 90 words): what it made or did, where, who built it, and any change
that explains the 1929 company, such as a merger or a split.

**In October 1929** (`october_1929`, 80 to 140 words), in this order:

1. Was it profitable, and did it have debt?
2. Sales, net profit and cash from the last yearly accounts out by then, which are 1928's.
3. The dividend on the common stock.
4. What the papers reported about it that month, linked to the article in the archive.
5. How 1929 ended. Say plainly that this came later: nobody knew it in October.

**Facts**: `business`, `founded`, `headquarters` and `operations` are required; `head` (who ran it in
October 1929), `control` (who owned it) and `today` when known. Sales, profit and bonds are added
from the accounts.

**`terms`**: one to three sentences on what the holder was entitled to: the dividend, whether it could be
converted, at what price it could be bought back. Without it the page uses a general sentence.

## Sources, best first

1. The company's own yearly report.
2. Poor's or Moody's manual for 1930 (year-end 1929) or 1929 (year-end 1928).
3. A newspaper of the time in this archive.
4. A company or local archive, or a published history.
5. Wikipedia, for plain facts such as a founding date.

When two sources disagree, use the better one and mention the other in its source line. A report the
paper itself did not confirm is called unconfirmed. Later knowledge is never written as if it was
known in October 1929.

## Accounts

Whole dollars, copied line by line and mapped to the names in the file. A line the source does not
give is left out; `funded_debt = 0` only when the balance sheet has no such debt. The generator adds
up income, assets and liabilities, and stops if any is more than $3 off. `common_shares` is the
count at the year's end. Railroads, banks and utilities use other lines: leave out what does not
fit and say so in `note`.

## Wording

Plain words and short sentences. Large sums as "$38.1 million". No praise, no advice, and no claim
about why a price moved unless a paper of the time made it, and then say which.

## Report files

Put the PDFs in `~/newsarchive-data/reports/<company id>/<year>.pdf`, outside git, and never change
them. List each in `market-data/report-files.toml` and its checksum in `report-files.sha256`. Mark a
file `site` only when it is free to publish: published before 1931 (move the year up each January),
or before 1978 with no copyright notice anywhere in it. Otherwise mark it `link`, and the page links
to the source. Figures typed out from a report go in `annual-reports.toml`.

## Checking a page

`odin test generator`, then `generator build`, and look at the page on a wide screen and a phone.
