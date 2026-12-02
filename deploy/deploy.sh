#!/bin/bash
# Uploads build/site to the VPS and installs the nginx config.
#   VPS_HOST=buckbreaker.com VPS_USER=deploy deploy/deploy.sh
# The remote user needs write access to /var/www/buckbreaker and sudo for nginx.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${VPS_HOST:?set VPS_HOST}"
VPS_USER="${VPS_USER:-deploy}"
REMOTE="$VPS_USER@$VPS_HOST"

[ -f build/site/index.html ] || { echo "run ./build-tools/generator build first"; exit 1; }

# -H keeps hard links (images are linked, not copied); -L is not used so links stay cheap.
rsync -aH --delete --info=progress2 build/site/ "$REMOTE:/var/www/buckbreaker/site/"
rsync -a deploy/buckbreaker.conf deploy/redirects.map "$REMOTE:/tmp/"
ssh "$REMOTE" 'sudo install -m 644 /tmp/buckbreaker.conf /etc/nginx/conf.d/buckbreaker.conf &&
	sudo install -m 644 /tmp/redirects.map /etc/nginx/buckbreaker-redirects.map &&
	sudo nginx -t && sudo systemctl reload nginx'
echo "deployed to https://$VPS_HOST/"
