#!/bin/bash
# Builds the site, checks it, uploads build/site to the VPS and installs the nginx config.
#   VPS_HOST=buckbreaker.com VPS_USER=deploy deploy/deploy.sh
# The remote user needs write access to /var/www/buckbreaker and sudo for nginx.
# Refuses to upload unless: on main, nothing uncommitted, tests pass, no broken links.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${VPS_HOST:?set VPS_HOST}"
VPS_USER="${VPS_USER:-deploy}"
REMOTE="$VPS_USER@$VPS_HOST"

fail() { echo "deploy stopped: $*" >&2; exit 1; }

branch="$(git rev-parse --abbrev-ref HEAD)"
[ "$branch" = main ] || fail "on branch '$branch'; production deploys only from main"
[ -z "$(git status --porcelain)" ] || fail "uncommitted changes; commit them first"

echo "== tests"
odin test generator -out:"${TMPDIR:-/tmp}/newsarchive-gen-test" || fail "odin test generator failed"

echo "== build + link check"
# -o:speed: the full site builds in about 3 minutes instead of 9 or more.
odin build generator -o:speed -out:build-tools/generator || fail "generator did not compile"
./build-tools/generator build || fail "build or link check failed"

echo "== upload $(git rev-parse --short HEAD) to $REMOTE"
# -H keeps hard links (images are linked, not copied).
# DEPLOY_SKIP names a list of paths to neither send nor delete (pictures held back to save server space).
skip=()
if [ -n "${DEPLOY_SKIP:-}" ]; then
	[ -f "$DEPLOY_SKIP" ] || fail "DEPLOY_SKIP list '$DEPLOY_SKIP' not found"
	skip=(--exclude-from="$DEPLOY_SKIP")
fi
rsync -aH --delete "${skip[@]}" --itemize-changes --info=progress2 build/site/ "$REMOTE:/var/www/buckbreaker/site/"
rsync -a deploy/buckbreaker.conf "$REMOTE:/tmp/"
ssh "$REMOTE" 'sudo install -m 644 /tmp/buckbreaker.conf /etc/nginx/conf.d/buckbreaker.conf &&
	sudo rm -f /etc/nginx/buckbreaker-redirects.map &&
	sudo nginx -t && sudo systemctl reload nginx'
echo "deployed to https://$VPS_HOST/"
