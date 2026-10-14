#!/usr/bin/env bash
# test.sh — every check in one place (lint, type-check, vitest, format); exit 0 = green.
# Delegates to scripts/test.sh, which CI runs directly. `./run.sh test` runs this script.
#   ./test.sh [all|frontend|lint|format|type-check|health] [--quick]
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in -h|--help) sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
exec ./scripts/test.sh "$@"
