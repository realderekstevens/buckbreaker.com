# newsarchive — notes for Claude Code

The full design is in `DESIGN.md`. Read it before changing behaviour.

## Layout

- `archive/` shared Odin package: TOML-subset parser (`toml.odin`), scan file names (`names.odin`),
  config (`config.odin`). Tests in `archive_test.odin`.
- `generator/` CLI: `survey`, `import`, `derive`, `build` (HTML is written by Odin procs in `build.odin`).
- `site/static/` CSS, JS, fonts (IBM Plex, OFL), favicon — copied into the build as-is.
- `newsarchive.toml` local paths. `paper-map.toml` old names → paper codes (owner approves).
  `papers.toml` one entry per publication code.
- Data lives outside git in `~/newsarchive-data/`: `originals/` (never modify), `scans/`, `cache/pages/<stem>/`.

## Commands

```sh
odin test archive                                   # unit tests
odin test generator -out:/tmp/gen-test              # build testdata/ site, link-check, compare with testdata/expected
NEWSARCHIVE_UPDATE_SNAPSHOTS=1 odin test generator -out:/tmp/gen-test   # after an intended HTML change; review the diff
odin build generator -out:build-tools/generator     # build the CLI
./build-tools/generator survey                      # propose paper-map.toml / papers.toml
./build-tools/generator import [--dry-run]          # originals -> scans (hard links, splits whole issues)
./build-tools/generator derive [--no-ocr] [--only <text>] [--limit <n>]
./build-tools/generator build                       # static site -> build/site, then link check
./build-tools/generator check                       # link check only
./build-tools/generator crop <page> --overview      # gridded page view for drawing article boxes
./build-tools/generator crop <page> --column N [--from Y] [--to Y]            # one news column, tall tiles
./build-tools/generator crop <page> --box x,y,w,h [--tile 910x330 --zoom 2]   # crops to transcribe
./build-tools/generator crop <page> --to-scan x,y,w,h   # box on the upright crops -> article box on the scan
./build-tools/generator crop <page> --tally [--reset]   # tiles and megapixels read, for the commit message
./build-tools/generator verify [<article.md>]       # check tables, box overlaps, coverage per page
./build-tools/generator verify --names [<article.md>]   # company names in the text not covered by names.toml
./build-tools/generator jumps [--date YYYY-MM-DD]   # stories still ending "Continued on Page N"
python3 -m http.server 8765 -d build/site           # preview at http://localhost:8765
VPS_HOST=buckbreaker.com deploy/deploy.sh           # main only: tests, build, link check, upload, nginx reload (owner asks)
```

New scans arrive in `~/newsarchive-data/inbox/` (one whole issue per PDF, e.g. archive.org
`sim_new-york-times_1929-11-01_….pdf`). `scripts/process-inbox.sh` copies each into `originals/` as
`YYYY-MM-DD-<paper>.pdf`, imports, derives images + OCR for those issues, then clears the inbox copy;
`--status` counts what is waiting. Log: `~/newsarchive-data/inbox.log`.

`~/newsarchive-data/finish-step1.sh` runs import → images → OCR detached from any session;
progress in `~/newsarchive-data/derive.log`.

Transcribing pages: follow `TRANSCRIBING.md`. Names (printed spelling -> full name) live in `names.toml`.

## Rules

- Never modify or delete anything in `originals/`.
- Scan PDFs are never published to the site; pages link the full-size `full.jpg` (same bytes as the PDF).
  The one exception is company filings in `market-data/filings/` (public SEC documents), published under `/data/filings/`.
- Never set `approved = true` in `paper-map.toml` yourself; the owner reviews and approves.
- The owner holds the rights to all scans: never add date cutoffs or copyright filters.
- Paper codes: lower-case letters, digits, `-`. Page files: `YYYY-MM-DD_<code>_pNN.pdf`.
- `toml_get`/`toml_string` split keys on dots; use `toml_key`/`toml_key_string` for keys
  that contain dots (file names).
- Never run `deploy/deploy.sh` without the owner asking: it changes the live site.
- When stopping background jobs, kill by PID; `pkill -f <pattern>` also matches the shell
  running the command and kills it.
- `os.process_start` is not thread-safe: run external tools from one thread (see `derive.odin`).
- No secrets in the repo. Claude API credentials come only from the environment or keyring.
- Don't rebuild `build-tools/generator` while `derive` is running from it; build elsewhere (`-out:`) to test.
- Odin style: tabs, `snake_case` procs, `Ada_Case` types; keep the code plain (no template engines).
