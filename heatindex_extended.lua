--[[
  heatindex_extended.lua

  Faithful Lua port of the Lu & Romps (2022) Extended Heat Index.

  Source: heatindex.py v1.1 (Feb 23, 2023), Yi-Chuan Lu / David Romps
  https://romps.org/papers/pubdata/2020/heatindex/heatindex.py

  Citation:
    Lu, Y.-C. and Romps, D. M., 2022: Extending the Heat Index.
    Journal of Applied Meteorology and Climatology, 61(10), 1367-1383.

  This solves Steadman's (1979) physiological heat-balance model directly
  via bisection root-finding across six thermoregulatory regions, rather
  than using the Rothfusz polynomial approximation -- which is known to
  diverge (errors up to 10C) outside its originally fitted range. This is
  the correct choice for climates like Malaysia's that regularly sit near
  or above that range.

  All temperatures in Kelvin internally, matching the original source.
  Wrapper functions at the bottom convert to/from Celsius for use
  alongside therefeel.lua.
]]

local H = {}

-- ============================================================
-- Thermodynamic constants (verbatim from source)
-- ============================================================

local Ttrip = 273.16      -- K
local ptrip = 611.65      -- Pa
local E0v   = 2.3740e6    -- J/kg
local E0s   = 0.3337e6    -- J/kg
local rgasa = 287.04      -- J/kg/K
local rgasv = 461.0       -- J/kg/K
local cva   = 719.0       -- J/kg/K
local cvv   = 1418.0      -- J/kg/K
local cvl   = 4119.0      -- J/kg/K
local cvs   = 1861.0      -- J/kg/K
local cpa   = cva + rgasa
local cpv   = cvv + rgasv

-- Saturation vapor pressure
local function pvstar(T)
  if T == 0.0 then
    return 0.0
  elseif T < Ttrip then
    return ptrip * (T / Ttrip) ^ ((cpv - cvs) / rgasv)
      * math.exp((E0v + E0s - (cvv - cvs) * Ttrip) / rgasv * (1.0 / Ttrip - 1.0 / T))
  else
    return ptrip * (T / Ttrip) ^ ((cpv - cvl) / rgasv)
      * math.exp((E0v - (cvv - cvl) * Ttrip) / rgasv * (1.0 / Ttrip - 1.0 / T))
  end
end

-- Latent heat of vaporization of water
local function Le(T)
  return E0v + (cvv - cvl) * (T - Ttrip) + rgasv * T
end

-- ============================================================
-- Thermoregulatory parameters (verbatim from source)
-- ============================================================

local sigma    = 5.67e-8  -- W/m^2/K^4, Stefan-Boltzmann constant
local epsilon  = 0.97     -- emissivity of surface (Steadman 1979)
local Mmass    = 83.6     -- kg, mass of average US adult (Fryar 2018)
local Hheight  = 1.69     -- m, height of average US adult (Fryar 2018)
local Askin    = 0.202 * (Mmass ^ 0.425) * (Hheight ^ 0.725) -- m^2, DuBois formula
local cpc      = 3492.0   -- J/kg/K, specific heat capacity of core (Gagge 1972)
local Ccap     = Mmass * cpc / Askin -- heat capacity of core
local r_const  = 124.0    -- Pa/K, Zf/Rf (Steadman 1979)
local Qmet     = 180.0    -- W/m^2, metabolic rate per skin area (Steadman 1979)
local phi_salt = 0.9      -- vapor saturation pressure level of saline solution
local Tc_const = 310.0    -- K, core temperature (Steadman 1979)
local Pc       = phi_salt * pvstar(Tc_const) -- core vapor pressure
local Lval     = Le(310.0) -- latent heat of vaporization at 310K
local patm     = 1.013e5  -- Pa, atmospheric pressure
local eta      = 1.43e-6  -- kg/J, "inhaled mass" / "metabolic rate" (Steadman 1979)
local Pa0      = 1.6e3    -- Pa, reference air vapor pressure in regions III-VI

-- ============================================================
-- Thermoregulatory functions (verbatim from source)
-- ============================================================

-- respiratory heat loss, W/m^2
local function Qv(Ta, Pa)
  return eta * Qmet * (cpa * (Tc_const - Ta) + Lval * rgasa / (patm * rgasv) * (Pc - Pa))
end

-- mass transfer resistance through skin, Pa m^2/W
local function Zs(Rs)
  if Rs == 0.0387 then
    return 52.1
  else
    return 6.0e8 * Rs ^ 5
  end
end

-- heat transfer resistance through air, exposed part of skin, K m^2/W
local function Ra(Ts, Ta)
  local hc = 17.4
  local phi_rad = 0.85
  local hr = epsilon * phi_rad * sigma * (Ts ^ 2 + Ta ^ 2) * (Ts + Ta)
  return 1.0 / (hc + hr)
end

-- heat transfer resistance through air, clothed part of skin, K m^2/W
local function Ra_bar(Tf, Ta)
  local hc = 11.6
  local phi_rad = 0.79
  local hr = epsilon * phi_rad * sigma * (Tf ^ 2 + Ta ^ 2) * (Tf + Ta)
  return 1.0 / (hc + hr)
end

-- heat transfer resistance through air, when naked, K m^2/W
local function Ra_un(Ts, Ta)
  local hc = 12.3
  local phi_rad = 0.80
  local hr = epsilon * phi_rad * sigma * (Ts ^ 2 + Ta ^ 2) * (Ts + Ta)
  return 1.0 / (hc + hr)
end

local Za     = 60.6 / 17.4 -- Pa m^2/W, mass transfer resistance through air, exposed skin
local Za_bar = 60.6 / 11.6 -- Pa m^2/W, mass transfer resistance through air, clothed skin
local Za_un  = 60.6 / 12.3 -- Pa m^2/W, mass transfer resistance through air, naked

-- ============================================================
-- Bisection root solver (verbatim logic from source's solve())
-- ============================================================

local tol     = 1e-8
local tolT    = 1e-8
local maxIter = 100

local function solve(f, x1, x2, tolerance, max_iter)
  local a, b = x1, x2
  local fa, fb = f(a), f(b)
  if fa * fb > 0.0 then
    error("wrong initial interval in the root solver")
  end
  local c, fc
  for i = 1, max_iter do
    c = (a + b) / 2.0
    fc = f(c)
    if fb * fc > 0.0 then
      b, fb = c, fc
    else
      a, fa = c, fc
    end
    if math.abs(a - b) < tolerance then
      return c
    end
    if i == max_iter then
      error("reaching maximum iteration in the root solver")
    end
  end
  return c
end

-- ============================================================
-- Core region-finding logic (verbatim translation from source)
-- ============================================================

-- Given air temperature (K) and relative humidity (0-1), find equivalent
-- physiological variable and which of Steadman's six regions applies.
local function find_eqvar(Ta, RH)
  local Pa = RH * pvstar(Ta)
  local Rs = 0.0387    -- m^2K/W, heat transfer resistance through skin
  local phi = 0.84     -- covering fraction
  local dTcdt = 0.0    -- K/s, rate of change in Tc

  local m     = (Pc - Pa) / (Zs(Rs) + Za)
  local m_bar = (Pc - Pa) / (Zs(Rs) + Za_bar)

  local Ts = solve(function(Ts_) return (Ts_ - Ta) / Ra(Ts_, Ta) + (Pc - Pa) / (Zs(Rs) + Za) - (Tc_const - Ts_) / Rs end,
    math.max(0.0, math.min(Tc_const, Ta) - Rs * math.abs(m)),
    math.max(Tc_const, Ta) + Rs * math.abs(m),
    tol, maxIter)

  local Tf = solve(function(Tf_) return (Tf_ - Ta) / Ra_bar(Tf_, Ta) + (Pc - Pa) / (Zs(Rs) + Za_bar) - (Tc_const - Tf_) / Rs end,
    math.max(0.0, math.min(Tc_const, Ta) - Rs * math.abs(m_bar)),
    math.max(Tc_const, Ta) + Rs * math.abs(m_bar),
    tol, maxIter)

  local flux1 = Qmet - Qv(Ta, Pa) - (1.0 - phi) * (Tc_const - Ts) / Rs
  local flux2 = Qmet - Qv(Ta, Pa) - (1.0 - phi) * (Tc_const - Ts) / Rs - phi * (Tc_const - Tf) / Rs

  local eqvar_name
  local Rf
  -- Tsurf: the body's outermost surface temperature (K) in the solved
  -- physiological state -- NOT part of the original verbatim port, added
  -- (2026-08-12) so a caller (rain evaporative cooling) can know what
  -- surface rain would actually contact: bare skin Ts in regions I/IV/V/VI,
  -- clothing surface Tf in regions II/III (clothed), core temp Tc_const in
  -- region VI (skin has heated to core temp, no separate gradient left).
  local Tsurf

  if flux1 <= 0.0 then
    -- region I
    eqvar_name = "phi"
    phi = 1.0 - (Qmet - Qv(Ta, Pa)) * Rs / (Tc_const - Ts)
    Rf = math.huge
    Tsurf = Ts
  elseif flux2 <= 0.0 then
    -- region II & III
    eqvar_name = "Rf"
    local Ts_bar = Tc_const - (Qmet - Qv(Ta, Pa)) * Rs / phi + (1.0 / phi - 1.0) * (Tc_const - Ts)
    Tf = solve(function(Tf_)
      return (Tf_ - Ta) / Ra_bar(Tf_, Ta)
        + (Pc - Pa) * (Tf_ - Ta) / ((Zs(Rs) + Za_bar) * (Tf_ - Ta) + r_const * Ra_bar(Tf_, Ta) * (Ts_bar - Tf_))
        - (Tc_const - Ts_bar) / Rs
    end, Ta, Ts_bar, tol, maxIter)
    Rf = Ra_bar(Tf, Ta) * (Ts_bar - Tf) / (Tf - Ta)
    Tsurf = Tf
  else
    -- regions IV, V, VI
    Rf = 0.0
    local flux3 = Qmet - Qv(Ta, Pa) - (Tc_const - Ta) / Ra_un(Tc_const, Ta) - (phi_salt * pvstar(Tc_const) - Pa) / Za_un
    if flux3 < 0.0 then
      -- region IV, V
      Ts = solve(function(Ts_)
        return (Ts_ - Ta) / Ra_un(Ts_, Ta) + (Pc - Pa) / (Zs((Tc_const - Ts_) / (Qmet - Qv(Ta, Pa))) + Za_un) - (Qmet - Qv(Ta, Pa))
      end, 0.0, Tc_const, tol, maxIter)
      Rs = (Tc_const - Ts) / (Qmet - Qv(Ta, Pa))
      eqvar_name = "Rs"
      local Ps = Pc - (Pc - Pa) * Zs(Rs) / (Zs(Rs) + Za_un)
      if Ps > phi_salt * pvstar(Ts) then
        -- region V
        Ts = solve(function(Ts_)
          return (Ts_ - Ta) / Ra_un(Ts_, Ta) + (phi_salt * pvstar(Ts_) - Pa) / Za_un - (Qmet - Qv(Ta, Pa))
        end, 0.0, Tc_const, tol, maxIter)
        Rs = (Tc_const - Ts) / (Qmet - Qv(Ta, Pa))
        eqvar_name = "Rs*"
      end
      Tsurf = Ts
    else
      -- region VI
      Rs = 0.0
      eqvar_name = "dTcdt"
      dTcdt = (1.0 / Ccap) * flux3
      Tsurf = Tc_const
    end
  end

  return { name = eqvar_name, phi = phi, Rf = Rf, Rs = Rs, dTcdt = dTcdt, Tsurf = Tsurf }
end

-- Given the equivalent variable, find the Heat Index temperature (K)
local function find_T(eqvar_name, eqvar)
  local T, region

  if eqvar_name == "phi" then
    T = solve(function(T_) return find_eqvar(T_, 1.0).phi - eqvar end, 0.0, 240.0, tolT, maxIter)
    region = "I"
  elseif eqvar_name == "Rf" then
    T = solve(function(T_) return find_eqvar(T_, math.min(1.0, Pa0 / pvstar(T_))).Rf - eqvar end, 230.0, 300.0, tolT, maxIter)
    region = (Pa0 > pvstar(T)) and "II" or "III"
  elseif eqvar_name == "Rs" or eqvar_name == "Rs*" then
    T = solve(function(T_) return find_eqvar(T_, Pa0 / pvstar(T_)).Rs - eqvar end, 295.0, 350.0, tolT, maxIter)
    region = (eqvar_name == "Rs") and "IV" or "V"
  else
    T = solve(function(T_) return find_eqvar(T_, Pa0 / pvstar(T_)).dTcdt - eqvar end, 340.0, 1000.0, tolT, maxIter)
    region = "VI"
  end

  return T, region
end

--[[
  heatindex_kelvin(Ta, RH)

  Ta: air temperature in Kelvin
  RH: relative humidity, 0-1

  Returns: heat index in Kelvin, the physiological region label (string),
  and Tsurf (K) -- the body's outermost surface temperature in the REAL
  physiological state at the actual (Ta, RH) given (not the hypothetical
  standardized-humidity equivalent-temperature state find_T solves for
  internally) -- see find_eqvar's Tsurf comment. Added for rain
  evaporative cooling; not part of the original verbatim port.
]]
function H.heatindex_kelvin(Ta, RH)
  if Ta == 0.0 then
    return 0.0, "N/A", nil
  end

  local eqvars = find_eqvar(Ta, RH)
  local eqvar_value
  if eqvars.name == "phi" then
    eqvar_value = eqvars.phi
  elseif eqvars.name == "Rf" then
    eqvar_value = eqvars.Rf
  elseif eqvars.name == "Rs" or eqvars.name == "Rs*" then
    eqvar_value = eqvars.Rs
  else
    eqvar_value = eqvars.dTcdt
  end

  local T, region = find_T(eqvars.name, eqvar_value)
  return T, region, eqvars.Tsurf
end

-- ============================================================
-- Convenience wrapper: Celsius in/out, matching therefeel.lua's units
-- ============================================================

--[[
  heatindex_c(temp_c, rh_percent)

  temp_c: air temperature in Celsius
  rh_percent: relative humidity, 0-100

  Returns: extended heat index in Celsius, region label, and Tsurf_c (deg
  C, the real solved surface temperature -- see heatindex_kelvin's doc
  comment; nil only in the Ta==0 edge case)
]]
function H.heatindex_c(temp_c, rh_percent)
  local Ta = temp_c + 273.15
  local RH = rh_percent / 100.0
  local T_k, region, Tsurf_k = H.heatindex_kelvin(Ta, RH)
  return T_k - 273.15, region, Tsurf_k and (Tsurf_k - 273.15)
end

--[[
  pvstar_c(temp_c)

  Saturation vapor pressure (Pa) at the given temperature (Celsius).
  Public wrapper around the internal Clausius-Clapeyron pvstar() used by
  the solver above -- exposed so other modules (e.g. therefeel.lua's
  indoor-RH derivation) can reuse the exact same vapor-pressure physics
  rather than introducing a second, inconsistent formula.
]]
function H.pvstar_c(temp_c)
  return pvstar(temp_c + 273.15)
end

-- Plain-language descriptions of Steadman's (1979) six thermoregulatory
-- regions, per handoff/technical_report.md (kept in sync with that file --
-- it's the reviewed source for this wording, not just inline commentary).
H.REGION_DESCRIPTIONS = {
  ["I"]   = "comfortable, clothed, minimal active sweating",
  ["II"]  = "clothed, sweating engaged, coping",
  ["III"] = "clothed, sweating engaged, coping",
  ["IV"]  = "unclothed-equivalent exposure needed to maintain equilibrium",
  ["V"]   = "sweat/skin vapor pressure saturation; evaporative cooling capacity exhausted",
  ["VI"]  = "no equilibrium exists; core body temperature rises over time rather than stabilizing",
  ["N/A"] = "not applicable (degenerate zero-temperature input)",
}

return H
