# Changelog

All notable changes to this project are documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- A hosted demo without a database: `vercel.json`, `scripts/vercel-build.sh`, and a `site-build` step in `test.sh`.
- A phone and tablet layout, with larger buttons and fields.

### Fixed

- Drawing a loop between nodes no longer freezes the page.

### Changed

- The notice about local Supabase shows only in development; CI's job is now `tests`, with pinned actions.
- `test.sh` runs on the verbose runner (dotfiles D111): preamble, [n/N] steps, last output lines, state emoji; `-v` streams (default under CI), `-q`, `--list`, `<step>`, `NO_EMOJI=1`.
