#!/usr/bin/env bash
# init.sh — everything needed to work on flowgraph; exit 0 = ready. Idempotent.
# Delegates to scripts/init.sh, which by default wipes node_modules/ and dist/ before
# reinstalling; this wrapper passes --no-clean so a second run reuses them.
#   ./init.sh            install (reuses node_modules/)
#   ./init.sh --clean    wipe node_modules/, dist/, caches, then install
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
    -h|--help) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --clean) shift; exec ./scripts/init.sh "$@" ;;
    *) exec ./scripts/init.sh --no-clean "$@" ;;
esac
