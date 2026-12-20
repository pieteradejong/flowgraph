# TODO

- [ ] 2026-12-20 — Create the Vercel project and make the first production deploy, then check the live page; see
  `docs/DECISIONS.md` #1. Needs Pieter's go-ahead.
- [ ] 2026-12-20 — On narrow phones the graph is slightly wider than the canvas at the smallest zoom.
  Zooming out further makes the nodes too small to tap; a vertical layout on phones would fix both.
- [ ] 2026-12-20 — Update the vulnerable packages (`npm audit`: 9, 1 critical in Vite). None is in the hosted
  demo: they are build and test tools, plus `ws`, which only runs in Node.
