#!/bin/bash
set -e

OUT="feelslike_monolith.lua"

cat > "$OUT" << 'HEADER'
--[[
  feelslike_monolith.lua

  Single-file build of the feels-like temperature model. Combines:
    - solar_position.lua   (sun angle geometry)
    - heatindex_extended.lua (Lu & Romps 2022 extended heat index)
    - glasshouse.lua       (window/glasshouse solar heat gain, sealed + vented)
    - feelslike.lua        (main state machine and outdoor/indoor models)

  Each section below is wrapped as a local module table, matching the
  original files' structure -- this is a mechanical concatenation, not a
  rewrite, so behavior is identical to using the four files separately via
  require(). See the original individual files for full inline citations
  and derivation notes (kept intact below, just consolidated).

  Usage: local fl = require("feelslike_monolith")
         fl.compute({ ... })  -- same API as the multi-file version
]]

local feelslike_monolith = {}

-- ============================================================
-- MODULE: solar_position
-- ============================================================
local solar_position = (function()
HEADER

# Strip the module's own header comment and "local M = {}" / "return M" wrapper,
# re-indent isn't necessary since Lua doesn't care about whitespace
tail -n +2 solar_position.lua | head -n -0 >> "$OUT"
echo "end)()" >> "$OUT"
echo "" >> "$OUT"

cat >> "$OUT" << 'SEP1'
-- ============================================================
-- MODULE: heatindex_extended
-- ============================================================
local heatindex_extended = (function()
SEP1
tail -n +2 heatindex_extended.lua >> "$OUT"
echo "end)()" >> "$OUT"
echo "" >> "$OUT"

cat >> "$OUT" << 'SEP2'
-- ============================================================
-- MODULE: glasshouse
-- ============================================================
local glasshouse = (function()
SEP2
tail -n +2 glasshouse.lua >> "$OUT"
echo "end)()" >> "$OUT"
echo "" >> "$OUT"

cat >> "$OUT" << 'SEP3'
-- ============================================================
-- MODULE: feelslike (main entry point)
-- ============================================================
local feelslike = (function()
SEP3
# feelslike.lua has `require("solar_position")`, `require("heatindex_extended")`,
# `require("glasshouse")` calls that need to become plain references to the
# already-defined local tables above, since they're no longer separate files
tail -n +2 feelslike.lua | \
  sed 's/local solar_position = require("solar_position")/local solar_position = solar_position -- (defined above in this file)/' | \
  sed 's/local heatindex_ext = require("heatindex_extended")/local heatindex_ext = heatindex_extended -- (defined above in this file)/' | \
  sed 's/local glasshouse = require("glasshouse")/local glasshouse = glasshouse -- (defined above in this file)/' \
  >> "$OUT"
echo "end)()" >> "$OUT"
echo "" >> "$OUT"

echo "return feelslike" >> "$OUT"

echo "Build complete: $OUT"
wc -l "$OUT"
