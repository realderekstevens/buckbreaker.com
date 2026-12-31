# market-data

Outside data the generator reads for the security pages (DESIGN.md, X4 and X5). Files are kept as
downloaded; refresh them by downloading again over the same name.

| File | What | Source |
|---|---|---|
| `cpi-u.csv` | Consumer Price Index for All Urban Consumers (CPI-U), U.S. city average, all items, 1982–84 = 100, monthly, not seasonally adjusted, 1913 to date. Series CPIAUCNS, published by the U.S. Bureau of Labor Statistics. | St. Louis Fed FRED: https://fred.stlouisfed.org/graph/fredgraph.csv?id=CPIAUCNS |
| `hsy-nasdaq.csv` | The Hershey Company (HSY) daily prices, 10 years to the download date (Date, Close/Last, Volume, Open, High, Low; dollars with `$`). Not adjusted for anything. | Nasdaq historical data: https://www.nasdaq.com/market-activity/stocks/hsy (downloaded 2026-12-21). No longer on the site; kept to check the longer file against. |
| `hsy-daily.csv` | The Hershey Company (HSY) daily prices from 1980-03-17, same columns. Adjusted for splits, not dividends. Closes agree with `hsy-nasdaq.csv` on every shared day. | Converted by `scripts/convert-prices.py` (downloaded 2026-12-31) |

A security in `securities.toml` uses a price file with `prices = "market-data/<file>.csv"`, and
its share splits since 1929 with `splits = ["YYYY-MM-DD N:1", ...]` and `splits_source`.

Company filings (10-Q, 10-K) go in `filings/<ticker>/YYYY-MM-DD-<form>.pdf` (filing date), with an
entry in `filings.toml` holding the headline figures copied from the income statement. They are
published under `/data/filings/` and listed on the company page (`/companies/<id>/`).

`companies.toml` (what each company was, with sources) and `annual-reports.toml` (its 1928 and 1929
accounts) feed the company pages; the standard for both is `docs/company-pages.md`.
