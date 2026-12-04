# Fixtures for `odin test generator`

A tiny archive the snapshot test builds into `out/site` (git-ignored) and compares with
`expected/`. Scan PDFs are empty: the generator only reads their names. Images are tiny stand-ins.

| Case | Files |
|---|---|
| partial issue (pages 1, 13, 14) | `scans/1929-10-28_nyt_p*.pdf` |
| magazine, whole issue split into pages | `scans/1929-10-28_printers-ink_p*.pdf`, `scans/issues/`, `originals/1929-10-28-printers-ink.pdf` |
| article across two pages, table, alias, escaping | `articles/1929/10/28/nyt/stocks-collapse.md` |
| page with no images yet | `scans/1929-10-29_nyt_p01.pdf` (nothing in `cache/`) |
| untagged scan mapped by `paper-map.toml` | `originals/1912-04-14-19.pdf` |
| old URL redirects | every file in `originals/` + the article alias |

After an intended change to the HTML, refresh the snapshots and review the diff:

```sh
NEWSARCHIVE_UPDATE_SNAPSHOTS=1 odin test generator
git diff testdata/expected
```
