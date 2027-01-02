#!/usr/bin/env bash
# Open a Node.js console on this worktree's development database: `db` is the
# read-only connection, `spree` is everything @spree/server/db exports.
#   await db.query.products.findFirst({ with: { variants: true } })
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
root="$(worktree_root)"

if [ ! -f "$root/server/.env" ]; then
  echo "server/.env missing — run pnpm wt:setup first." >&2
  exit 1
fi

cd "$root"
pnpm turbo build --filter=@spree/server --output-logs=errors-only

# The package resolves its own name from its folder.
cd packages/server
echo "▸ db and spree are ready; .exit to leave"
exec node --env-file="$root/server/.env" -i -e \
  "globalThis.spree = require('@spree/server/db'); globalThis.db = spree.createReadOnlyDb(); undefined"
