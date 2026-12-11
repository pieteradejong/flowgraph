#!/usr/bin/env bash
# scripts/test.sh — kept for CI (.github/workflows/ci.yml) and old habits. The suite is ../test.sh,
# on the verbose runner (dotfiles D111): the same modes and flags, see ../test.sh --help.
set -euo pipefail
exec "$(dirname "$0")/../test.sh" "$@"
