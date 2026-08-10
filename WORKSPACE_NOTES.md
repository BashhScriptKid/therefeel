# Workspace notes — read before continuing

Bundled as-is, warts included. A few things worth knowing before you touch this:

## File staleness / duplication

- `therefeel.lua`, `glasshouse.lua`, `heatindex_extended.lua`,
  `solar_position.lua` are the actual **source of truth** modules.
- `therefeel_monolith.lua` is an older mechanically-assembled
  single-file build — **stale**, predates the latest `therefeel.lua`
  changes (custom_alpha/custom_tau_hours, validation warnings system).
  Treat as a historical artifact, not something to build on.
  (`therefeel_cli.lua`, an even earlier demo CLI, has been removed —
  it was superseded by the IPC CLI (`therefeel_ipc`) and no longer
  served any purpose.)
- `ipc_entry.lua` is the **live CLI entry point** for the compiled
  `therefeel_ipc` binary. It's a normal `require("therefeel")`-based
  module, built together with the four source-of-truth modules via
  `luastatic`'s multi-file support (no separate concatenation step, no
  manual re-sync needed — editing `therefeel.lua` just takes effect on
  the next build). The old hand-maintained `therefeel_ipc.lua`
  concatenation has been removed.
- `wall_fd.lua` is a **standalone, not-yet-integrated module** — not
  merged into `therefeel.lua` or wired into the IPC CLI at all yet. See
  `handoff/HANDOFF.md`, live task #2, for why (known coupling bug,
  physically inverted layer profile on real data) and what's needed
  before merging it in.
- `*.luastatic.c` files are disposable generated build artifacts (C
  source luastatic produces mid-compile) — not hand-written, safe to
  delete/regenerate, kept here only because they were sitting in the
  workspace.
- `glasshouse_test*.lua`, `real_data_test*.lua`, `real_indoor_now.lua`,
  `demo.lua` are ad-hoc scratch test scripts from development, not a
  real test suite — useful as worked examples, not meant to be run as
  CI.

## Rebuilding the compiled binary

```bash
lua5.4 luastatic.lua ipc_entry.lua therefeel.lua glasshouse.lua heatindex_extended.lua \
  solar_position.lua /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4
```

Requires `liblua5.4-dev` installed (`apt-get install liblua5.4-dev` on
Debian/Ubuntu) for the headers + static lib.

## Start here

Read `handoff/HANDOFF.md` first — full context, architecture, what's
verified vs. guessed, and the two live open tasks. Then
`handoff/technical_report.md` for the full model writeup, and
`handoff/citations.md` for sourcing.
