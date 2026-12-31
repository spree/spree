#!/usr/bin/env bash
# Run a command while nothing else on this machine rebuilds the template
# database. A command that already runs under the lock starts right away.
# Usage: with-template-lock.sh <command...>
set -euo pipefail
[ -z "${SPREE_TEMPLATE_LOCKED:-}" ] || exec "$@"

export SPREE_TEMPLATE_LOCKED=1
SPREE_TEST_SLOTS=1 SPREE_TEST_SLOT_DIR="$HOME/.cache/spree-template-slot" \
  exec "$(dirname "${BASH_SOURCE[0]}")/../test/with-slot" -- "$@"
