# Decisions

## 1. The hosted demo is static, with no database
**Date:** 2026-12-20
**Context:** FlowGraph gets a card on coevian.com, which needs a demo anyone can open.
**Decision:** host the Vite build on Vercel as project `coevian-flowgraph`, with the Supabase settings
blanked at build time, which hides Save / Open. Rejected: a hosted Supabase project, because saving would
mean accounts and storing visitors' data for a demo that doesn't need it. The name `flowgraph.vercel.app`
belongs to someone else.
**Verified:** 2026-12-20: `./test.sh` passes, `site-build` included; the mobile audit of the build reports
0 FAIL on 5 devices. The production deploy is NOT YET done (`TODO.md`).
