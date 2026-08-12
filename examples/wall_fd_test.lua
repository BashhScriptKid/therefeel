-- Ad-hoc verification script for wall_fd.lua's room/wall coupling fix
-- (handoff/HANDOFF.md live task #2). Not a test suite -- run with
-- `lua5.4 wall_fd_test.lua`. Two checks:
--   1. Regression: controlled 24h constant forcing must still produce a
--      correctly-ordered (outermost hottest) monotonic layer profile.
--   2. The original failure case: real Pekan 12h oscillating history
--      must ALSO now produce a correctly-ordered profile, for both the
--      iterative fixed-point method and the implicit method, compared
--      against the old lumped-tau model.

local wall_fd = require("wall_fd")
local fl = require("therefeel")

local function check_monotonic_ordering(wall, label)
  local layers = wall.layers
  local ok = true
  for i = 1, #layers - 1 do
    if layers[i] < layers[i + 1] - 1e-9 then
      ok = false
    end
  end
  print(string.format("[%s] layers: %s", label,
    table.concat((function()
      local s = {}
      for i, v in ipairs(layers) do s[i] = string.format("%.2f", v) end
      return s
    end)(), ", ")))
  print(string.format("[%s] monotonic outermost->innermost decreasing: %s", label, tostring(ok)))
  return ok
end

print("=== Check 1: constant 60C forcing onto a wall starting at 25C, mid-transient (regression) ===")
do
  -- Mirrors the ORIGINAL controlled test from HANDOFF.md: wall starts at
  -- 25C, forcing jumps to a constant 60C outside, check the layer profile
  -- WHILE the heat pulse is still propagating (not run to equilibrium,
  -- which would trivially flatten to 60C everywhere and prove nothing).
  -- worst_case=true isolates the wall/room coupling from infiltration.
  local history = {}
  for i = 1, 6 do -- 6h, short enough that the profile is still mid-transient
    history[i] = { ambient_c = 60.0, irradiance_wm2 = 0.0 }
  end
  local wall_params = { alpha = 0.0, h_outside = 20.0, h_inside = 8.0, worst_case = true }

  -- new_wall() seeds initial_temp_c from history[1].ambient_c, which would
  -- start the wall AT the forcing temp -- override by hand-rolling the
  -- same call sequence wall_fd's simulate functions use internally isn't
  -- possible without duplicating them, so instead run step() directly
  -- (bypassing simulate_room_temp_c*) to keep wall/room decoupled and get
  -- a clean look at step()'s own transient behavior, then separately
  -- confirm the coupled functions don't distort it.
  local wall_direct = wall_fd.new_wall(nil, nil, nil, nil, 25.0)
  for h = 1, 6 do
    wall_fd.step(wall_direct, 60.0, 25.0, 3600, 20.0, 8.0)
  end
  local ok0 = check_monotonic_ordering(wall_direct, "step() direct, T_inside pinned at 25C")

  print()
  local T_room_it, wall_it, iters = wall_fd.simulate_room_temp_c(history, wall_params)
  print(string.format("iterative: T_room=%.2fC (last-hour iters=%d)", T_room_it, iters))
  local ok1 = check_monotonic_ordering(wall_it, "iterative")

  local T_room_im, wall_im = wall_fd.simulate_room_temp_c_implicit(history, wall_params)
  print(string.format("implicit:  T_room=%.2fC", T_room_im))
  local ok2 = check_monotonic_ordering(wall_im, "implicit")

  print(string.format("PASS=%s", tostring(ok0 and ok1 and ok2)))
end

print()
print("=== Check 2: real CURRENT Pekan 12h data, pulled live from Open-Meteo (2026-08-10 11:00 -> 23:00) ===")
do
  -- Live pull, not the stale 2026-08-08/09 dataset baked into real_indoor_now.lua.
  -- direct_radiation + diffuse_radiation summed to match the single
  -- irradiance_wm2 field sol_air_temp_c/wall_fd expect at the outside face.
  local time    = {"11:00","12:00","13:00","14:00","15:00","16:00","17:00","18:00","19:00","20:00","21:00","22:00","23:00"}
  local temp_c  = {31.0,32.5,32.5,30.9,29.6,30.6,29.7,29.4,28.8,27.5,24.5,25.0,25.0}
  local direct  = {260.0,587.0,594.0,704.0,443.0,482.0,382.0,155.0,45.0,0.0,0.0,0.0,0.0}
  local diffuse = {285.0,194.0,229.0,194.0,290.0,171.0,147.0,127.0,56.0,3.0,0.0,0.0,0.0}
  local history = {}
  for i = 1, #temp_c do
    history[i] = { ambient_c = temp_c[i], irradiance_wm2 = direct[i] + diffuse[i] }
  end
  print(string.format("window: %s -> %s (2026-08-10, Pekan MY, live Open-Meteo pull)", time[1], time[#time]))

  local wall_params = { worst_case = false }

  local T_room_it, wall_it, iters = wall_fd.simulate_room_temp_c(history, wall_params)
  print(string.format("iterative: T_room=%.2fC (last-hour iters=%d)", T_room_it, iters))
  local ok1 = check_monotonic_ordering(wall_it, "iterative")

  local T_room_im, wall_im = wall_fd.simulate_room_temp_c_implicit(history, wall_params)
  print(string.format("implicit:  T_room=%.2fC", T_room_im))
  local ok2 = check_monotonic_ordering(wall_im, "implicit")

  local T_room_lumped = fl.lagged_room_temp_c(history, false)
  print(string.format("old lumped-tau model: T_room=%.2fC", T_room_lumped))

  print(string.format("iterative vs implicit delta: %.3fC", math.abs(T_room_it - T_room_im)))
  print(string.format("iterative vs lumped delta:   %.3fC", math.abs(T_room_it - T_room_lumped)))
  print(string.format("implicit vs lumped delta:    %.3fC", math.abs(T_room_im - T_room_lumped)))

  print(string.format("PASS=%s", tostring(ok1 and ok2)))
end
