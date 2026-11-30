#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
rsync -avz --delete --exclude='deploy.sh' "$DIR/" beelink.lan:/srv/caddy/setup/ladder/
echo "Deployed site/ to beelink.lan:/srv/caddy/setup/ladder/"
