#!/usr/bin/env bash
# run.sh — the project's entry points.
#   ./run.sh              dev server (scripts/run.sh all)
#   ./run.sh frontend     Vite only
#   ./run.sh docker       via Docker Compose
#   ./run.sh test [...]   every check (./test.sh)
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
    -h|--help|help) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    test) shift; exec ./test.sh "$@" ;;
    *) exec ./scripts/run.sh "$@" ;;
esac
