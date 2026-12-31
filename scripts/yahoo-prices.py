#!/usr/bin/env python3
"""Turn a Yahoo Finance daily CSV (~/Work/stock-history/fetch-history.py) into a market-data price file.

  scripts/yahoo-prices.py ~/Work/stock-history/HSY-daily.csv market-data/hsy-yahoo.csv

Keeps the split-adjusted prices (not "Adj Close"), newest first, in the columns the generator reads.
Today's row is left out: the market may still be open.
"""
import csv, sys
from datetime import date

rows = [r for r in csv.DictReader(open(sys.argv[1])) if r["Date"] < date.today().isoformat()]
with open(sys.argv[2], "w") as out:
    out.write("Date,Close/Last,Volume,Open,High,Low\n")
    for r in sorted(rows, key=lambda r: r["Date"], reverse=True):
        y, m, d = r["Date"].split("-")
        p = [f"${float(r[k]):.4f}" for k in ("Close", "Open", "High", "Low")]
        out.write(f"{m}/{d}/{y},{p[0]},{int(float(r['Volume']))},{p[1]},{p[2]},{p[3]}\n")
print(f"{len(rows)} days")
