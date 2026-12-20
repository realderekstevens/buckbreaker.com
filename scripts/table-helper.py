#!/usr/bin/env python3
"""Helpers for transcribing a day's NYSE table (see TRANSCRIBING.md).

Rows are the article's table rows:
  | 1929 High | 1929 Low | Stock | Div | First | High | Low | Last | Net | Bid | Ask | Sales |
While reading, "=" in a 1929 High/Low cell means "as on the previous day".

  table-helper.py fill <rows.md> <out.md> <date YYYY-MM-DD>
      Replace "=" with the previous trading day's 1929 High/Low (widened by the day's own range),
      and report rows whose Last - Net does not give the previous day's close.
  table-helper.py unmapped <article.md> <date YYYY-MM-DD>
      Stock names securities.toml does not know, each with the previous day's row that matches
      it by 1929 High/Low and close, as a draft "printed name<TAB>security id" line.
  table-helper.py map <map.tsv>
      Add each "printed name<TAB>security id" line to that security's printed list.

Run from the repository root. Uses only the standard library (python3 -I).
"""
import glob
import os
import re
import sys
import tomllib

FRACS = {"⅛": 0.125, "¼": 0.25, "⅜": 0.375, "½": 0.5, "⅝": 0.625, "¾": 0.75, "⅞": 0.875}


def num(cell):
    """'53½ [?]' -> 53.5; None when the cell holds no price."""
    c = cell.replace("[?]", "").strip().replace("+", "").replace(",", "")
    neg = c.startswith("-") or c.startswith("−")
    c = c.lstrip("-−").strip()
    if not c or c == ".." or c == "=":
        return 0.0 if c == ".." else None
    m = re.fullmatch(r"(\d*)\s*([⅛¼⅜½⅝¾⅞]?)", c)
    if not m or (not m.group(1) and not m.group(2)):
        return None
    v = (int(m.group(1)) if m.group(1) else 0) + FRACS.get(m.group(2), 0)
    return -v if neg else v


def rows(path):
    out = []
    for line in open(path, encoding="utf-8"):
        if not line.startswith("| "):
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) != 12 or cells[2] in ("Stock", "Rights") or cells[0].startswith("-"):
            continue
        out.append(cells)
    return out


def table_files():
    """Every NYT daily NYSE table, oldest first, with the trading date it reports."""
    files = []
    for f in glob.glob("articles/*/*/*/nyt/transactions-on-the-new-york-stock-exchange-*.md"):
        head = open(f, encoding="utf-8").read(4000)
        m = re.search(r'title\s*=\s*"Transactions on the New York Stock Exchange, \w+, (\w+) (\d+), (\d{4})"', head)
        if not m:
            continue
        months = ["January", "February", "March", "April", "May", "June", "July", "August",
                  "September", "October", "November", "December"]
        if m.group(1) not in months:
            continue
        date = f"{m.group(3)}-{months.index(m.group(1)) + 1:02d}-{int(m.group(2)):02d}"
        files.append((date, f))
    return sorted(files)


def securities():
    data = tomllib.load(open("securities.toml", "rb"))
    by_form = {}
    for sid, e in data.items():
        for key, forms in e.items():
            if key.startswith("printed"):
                for p in forms:
                    by_form[p] = sid
    return data, by_form


def sec_id(by_form, name, div):
    d = div.replace("*", "").strip()
    return by_form.get(f"{name} {d}") or by_form.get(name)


def previous_rows(date, by_form, days=3):
    """security id -> row, from the latest earlier tables (nearest day wins)."""
    seen = {}
    earlier = [f for d, f in table_files() if d < date][-days:]
    for f in reversed(earlier):
        for r in rows(f):
            sid = sec_id(by_form, r[2], r[3]) or "name:" + r[2]
            if r[2].endswith("cash") or "s 7d" in r[2] or "s7d" in r[2]:
                continue
            seen.setdefault(sid, r)
    return seen, (earlier[-1] if earlier else None)


def fmt(v):
    whole, frac = int(v), v - int(v)
    sym = next((s for s, x in FRACS.items() if abs(x - frac) < 1e-6), "")
    return (str(whole) if whole or not sym else "") + sym


def fill(src, dst, date):
    _, by_form = securities()
    prev, prev_file = previous_rows(date, by_form)
    print(f"previous day: {prev_file}")
    out, flags = [], 0
    for line in open(src, encoding="utf-8"):
        if not line.startswith("| "):
            out.append(line)
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) != 12:
            out.append(line)
            continue
        sid = sec_id(by_form, cells[2], cells[3]) or "name:" + cells[2]
        p = prev.get(sid)
        hi, lo = num(cells[5]), num(cells[6])
        if cells[0] == "=" or cells[1] == "=":
            if p is None:
                print(f"NO PREVIOUS ROW  | {cells[2]} {cells[3]}")
                flags += 1
            else:
                ph, pl = num(p[0]), num(p[1])
                if cells[0] == "=" and ph is not None:
                    cells[0] = fmt(max(ph, hi)) if hi is not None else p[0]
                if cells[1] == "=" and pl is not None:
                    cells[1] = fmt(min(pl, lo)) if lo is not None else p[1]
        last, net = num(cells[7]), num(cells[8])
        cash = cells[2].endswith("cash")
        if p is not None and not cash and last is not None and net is not None:
            plast = num(p[7])
            if plast is not None and abs(last - net - plast) > 1e-6:
                print(f"NET  | {cells[2]} | last {cells[7]} net {cells[8]} -> prev close {fmt(last - net)}, printed prev {p[7]}")
                flags += 1
        out.append("| " + " | ".join(cells) + " |\n")
    open(dst, "w", encoding="utf-8").writelines(out)
    print(f"{flags} flags; wrote {dst}")


def unmapped(article, date):
    _, by_form = securities()
    prev, _ = previous_rows(date, by_form, days=6)
    for r in rows(article):
        if sec_id(by_form, r[2], r[3]):
            continue
        last, net = num(r[7]), num(r[8])
        best = ""
        for sid, p in prev.items():
            if sid.startswith("name:"):
                continue
            same_range = p[0] == r[0].replace(" [?]", "") or p[1] == r[1].replace(" [?]", "")
            close = last is not None and net is not None and num(p[7]) is not None and abs(num(p[7]) - (last - net)) < 1e-6
            if same_range and close and p[3].replace("*", "") == r[3].replace("*", ""):
                best = sid
                break
        print(f"{r[2]}\t{best}")


def add_map(tsv):
    text = open("securities.toml", encoding="utf-8").read()
    n = 0
    for line in open(tsv, encoding="utf-8"):
        if "\t" not in line:
            continue
        name, sid = [x.strip() for x in line.rstrip("\n").split("\t")]
        if not sid:
            continue
        m = re.search(rf"^\[{re.escape(sid)}\]\n(.*?)(?=^\[|\Z)", text, re.S | re.M)
        if not m:
            print(f"no security {sid}")
            continue
        block = m.group(0)
        pm = re.search(r'^printed\s*=\s*\[(.*)\]$', block, re.M)
        if not pm or f'"{name}"' in pm.group(1):
            continue
        new = block.replace(pm.group(0), pm.group(0)[:-1] + f', "{name}"]')
        text = text.replace(block, new)
        n += 1
    open("securities.toml", "w", encoding="utf-8").write(text)
    print(f"added {n} printed forms")


if __name__ == "__main__":
    if not os.path.exists("securities.toml"):
        sys.exit("run from the repository root")
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "fill" and len(sys.argv) == 5:
        fill(sys.argv[2], sys.argv[3], sys.argv[4])
    elif cmd == "unmapped" and len(sys.argv) == 4:
        unmapped(sys.argv[2], sys.argv[3])
    elif cmd == "map" and len(sys.argv) == 3:
        add_map(sys.argv[2])
    else:
        sys.exit(__doc__)
