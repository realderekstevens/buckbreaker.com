#!/bin/bash
# Processes the scans waiting in ~/newsarchive-data/inbox/, one whole issue per PDF:
#   1. works out the date and paper from the file name and copies it into originals/ as
#      YYYY-MM-DD-<paper>.pdf (never over an existing file)
#   2. generator import   (splits the issue into pages under scans/)
#   3. generator derive   (page images, then OCR) for the new issues only
#   4. deletes the inbox copy once all of that worked; anything left in inbox/ still needs attention
#
#   scripts/process-inbox.sh            process everything in the inbox
#   scripts/process-inbox.sh --status   just count what is waiting
#
# Names it understands:
#   sim_new-york-times_1929-11-01_79_26214.pdf   (archive.org download)  -> 1929-11-01-nyt.pdf
#   per_atlanta-constitution_1929-10-24_62_131.pdf   (also archive.org) -> 1929-10-24-atlanta-constitution.pdf
#   1929-11-01-nyt.pdf                           (already in the archive's pattern)
# Anything else stays in the inbox with a note. Log: ~/newsarchive-data/inbox.log
set -u
DATA=~/newsarchive-data
INBOX=$DATA/inbox
ORIG=$DATA/originals
LOG=$DATA/inbox.log
# A long run can use its own copy, so a deploy may rebuild build-tools/generator meanwhile:
#   cp build-tools/generator ~/newsarchive-data/generator-inbox; GENERATOR=~/newsarchive-data/generator-inbox scripts/process-inbox.sh
GEN=${GENERATOR:-./build-tools/generator}
cd ~/Work/newsarchive || exit 1
shopt -s nullglob nocaseglob

pending=("$INBOX"/*.pdf)
if [ "${1:-}" = "--status" ]; then
	echo "${#pending[@]} file(s) waiting in $INBOX"
	for f in "${pending[@]}"; do printf '  %s  (%s)\n' "$(basename "$f")" "$(du -h "$f" | cut -f1)"; done
	exit 0
fi
[ ${#pending[@]} -eq 0 ] && { echo "inbox is empty"; exit 0; }

if ps -eo args | grep -qE '^[^ ]*generator(-inbox)? (derive|import)'; then
	echo "generator import/derive is already running; try again when it finishes" >&2
	exit 1
fi

# archive.org publication name -> paper code (add a line per newspaper as needed)
paper_code() {
	case "$1" in
		new-york-times) echo nyt ;;
		los-angeles-times) echo los-angeles-times ;;
		atlanta-constitution) echo atlanta-constitution ;;
		chicago-daily-tribune) echo chicago-daily-tribune ;;
		united-states-daily) echo united-states-daily ;;
		st-louis-post-dispatch) echo st-louis-post-dispatch ;;
		*) echo "" ;;
	esac
}

say() { echo "$*" | tee -a "$LOG"; }
say "== inbox run $(date)"

declare -A moved   # inbox file -> page-name prefix (YYYY-MM-DD_code)
for f in "${pending[@]}"; do
	name=$(basename "$f")
	if [[ $name =~ ^(sim|per)_(.+)_([0-9]{4}-[0-9]{2}-[0-9]{2})(_.*)?\.pdf$ ]]; then
		# Newer archive.org names repeat the title: sim_new-york-times_the-new-york-times_<date>_...
		pub=${BASH_REMATCH[2]%%_*}
		code=$(paper_code "$pub")
		date=${BASH_REMATCH[3]}
		if [ -z "$code" ]; then
			say "skip $name: unknown paper '$pub' (add it to paper_code in this script)"
			continue
		fi
	elif [[ $name =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2})-([a-z0-9-]+)\.pdf$ ]]; then
		date=${BASH_REMATCH[1]}
		code=${BASH_REMATCH[2]}
	else
		say "skip $name: cannot tell its date and paper from the name"
		continue
	fi
	target="$ORIG/$date-$code.pdf"
	if [ -e "$target" ]; then
		if cmp -s "$f" "$target"; then
			say "$name: already in originals as $(basename "$target"); will clear it from the inbox after import"
		else
			say "skip $name: originals already has a different $(basename "$target")"
			continue
		fi
	else
		# Copy under a name import ignores, check it, then rename: originals never holds half a file.
		part="$ORIG/.$date-$code.pdf.part"
		if ! { cp "$f" "$part" && cmp -s "$f" "$part" && mv --no-clobber "$part" "$target" && [ ! -e "$part" ]; }; then
			say "skip $name: copy into originals failed (temporary file: $part)"
			continue
		fi
		say "$name -> originals/$(basename "$target")"
	fi
	moved[$f]="${date}_${code}"
done
[ ${#moved[@]} -eq 0 ] && { say "nothing to import"; exit 1; }

say "-- import"
"$GEN" import >> "$LOG" 2>&1 || { say "import failed: see $LOG"; exit 1; }

failed=0
for f in "${!moved[@]}"; do
	only=${moved[$f]}
	n=$(ls "$DATA/scans" 2>/dev/null | grep -c "^${only}_p")
	if [ "$n" -eq 0 ]; then
		say "no pages for $only after import: left $(basename "$f") in the inbox"
		failed=1
		continue
	fi
	say "-- $only: $n pages; images"
	"$GEN" derive --no-ocr --only "$only" >> "$LOG" 2>&1 || { say "images failed for $only"; failed=1; continue; }
	say "-- $only: OCR"
	"$GEN" derive --only "$only" >> "$LOG" 2>&1 || { say "OCR failed for $only"; failed=1; continue; }
	rm -f "$f"
	say "done $only ($(basename "$f") cleared from the inbox)"
done
left=("$INBOX"/*.pdf)
say "== finished $(date): ${#left[@]} file(s) still in the inbox"
exit $failed
