# Workspace notes — read before continuing

Bundled as-is, warts included. A few things worth knowing before you touch this:

## File staleness / duplication

- `feelslike.lua`, `glasshouse.lua`, `heatindex_extended.lua`,
  `solar_position.lua` are the actual **source of truth** modules.
- `feelslike_monolith.lua` and `feelslike_cli.lua` are older
  mechanically-assembled single-file builds — **stale**, predate the
  latest `feelslike.lua` changes (custom_alpha/custom_tau_hours,
  validation warnings system). Treat as historical artifacts, not
  something to build on.
- `feelslike_ipc.lua` is the **current, live single-file build** — the
  one the compiled `feelslike_ipc` binary is built from. It is a
  separately-maintained copy of the multi-file modules concatenated
  together, NOT auto-generated from them. **If you edit
  `feelslike.lua`, the change does not propagate to `feelslike_ipc.lua`
  automatically** — you'd need to either re-run `build_monolith.sh`
  (adapted for the IPC entry point) or manually re-sync.
- `wall_fd.lua` is a **standalone, not-yet-integrated module** — not
  merged into `feelslike.lua` or `feelslike_ipc.lua` at all yet. See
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
lua5.4 luastatic.lua feelslike_ipc.lua /usr/lib/x86_64-linux-gnu/liblua5.4.a -I/usr/include/lua5.4
```

Requires `liblua5.4-dev` installed (`apt-get install liblua5.4-dev` on
Debian/Ubuntu) for the headers + static lib.

## Start here

Read `handoff/HANDOFF.md` first — full context, architecture, what's
verified vs. guessed, and the two live open tasks. Then
`handoff/technical_report.md` for the full model writeup, and
`handoff/citations.md` for sourcing.
