-- tnp-city-fit3-probe, also run by tools/pvp_gates.py gate2 (b): the fitting list per Team Competition ring is the
-- reference for the city service's picks. A staged copy may carry spec.lua
-- ({label = ..., runs = {{preset = ..., scale = n, pvp = bool}}}) to choose the runs and the output name
-- (script-output/tnp-city-fit3-probe/<label>.json). Without spec.lua it does the runs in RUNS below.
-- Issue 53, third pass (supersedes tnp-city-fit-probe and tnp-city-fit2-probe, whose Atlantic rows for Frankfurt
-- and Moscow read the wrong place): per Earth preset and per spawn city, written as every key a preset made with
-- that city bakes (as data dumps of the mod show them: the city number on every map, and on the
-- Atlantic for its two table-v2 cities, numbers 51 and 52, also the v2 city folds and the v4 spawn lake and bias),
-- whether every team spot is solid land: the spot and four points 64 tiles out have elevation > 0.
--   tc:      Team Competition 2.3.6's slots, spawn_distance times its "rounded" layout around the origin
--   keep:    vanilla PvP's create_spawn_positions as drawn, random offset included
--   centred: the same draw with the offset removed (round centred on the spawn city)
--   rotated: centred, turned to the best of 36 rotations
local TC_DIRS = {{-1, 0}, {1, 0}, {0, -1}, {0, 1}, {-0.85, -0.85}, {0.85, 0.85}, {-0.85, 0.85}, {0.85, -0.85}}
local TC_DISTANCES = {320, 1200, 2400, 4800}
local COUNTS = {2, 4, 8}
local DRAWS = 100
local DISPLACEMENT = 900
local WIDTH = 2000000
local ROTATIONS = 36
local CROSS = {{0, 0}, {64, 0}, {-64, 0}, {0, 64}, {0, -64}}
local ok_spec, spec = pcall(require, "spec")
if not ok_spec then spec = {} end
local RUNS = {
  {preset = "terra-nauvis-europe", scale = 6, pvp = true},
  {preset = "terra-nauvis-atlantic", scale = 6, pvp = true},
  {preset = "terra-nauvis-old-world", scale = 6, pvp = true},
  {preset = "terra-nauvis-atlantic", scale = 1},
  {preset = "terra-nauvis-atlantic", scale = 24},
}
if spec.runs then RUNS = spec.runs end
local ATLANTIC_V2 = {
  tn_cx_atlantic_v6 = "tn_city_cx_atlantic_v2", tn_cx_atlantic_v8 = "tn_city_cx_atlantic_v2",
  tn_cy_atlantic_v6 = "tn_city_cy_atlantic_v2", tn_cy_atlantic_v8 = "tn_city_cy_atlantic_v2",
  tn_spawn_bias = "tn_spawn_bias_atlantic_v4", tn_spawn_lake = "tn_spawn_lake_atlantic_v4",
  tn_spawn_lake_atlantic_v3 = "tn_spawn_lake_atlantic_v4",
}

local function copy(t)
  local o = {}
  for k, v in pairs(t) do o[k] = v end
  return o
end

local function snap(v)
  v = v / 32
  return v > 0 and 32 * math.floor(v) or 32 * math.ceil(v)
end

local function layout(rot0, count, off)
  local distance = 0.5 * DISPLACEMENT
  local out = {}
  for k = 1, count do
    local rot = rot0 + ((k * 2 * math.pi) / count)
    out[k] = {x = snap(math.cos(rot) * distance) + off.x, y = snap(math.sin(rot) * distance) + off.y}
  end
  return out
end

local function build()
  local spots, tc, pvp = {}, {}, {}
  local function add(list)
    local ids = {}
    for _, p in ipairs(list) do
      spots[#spots + 1] = p
      ids[#ids + 1] = #spots
    end
    return ids
  end
  for _, d in ipairs(TC_DISTANCES) do
    local list = {}
    for i, dir in ipairs(TC_DIRS) do list[i] = {x = d * dir[1], y = d * dir[2]} end
    tc[d] = add(list)
  end
  for _, count in ipairs(COUNTS) do
    local rng = game.create_random_generator(4242 + count)
    local h = (WIDTH / DISPLACEMENT) * 10
    pvp[count] = {keep = {}, centred = {}, rotated = {}}
    for i = 1, DRAWS do
      local off = {x = math.floor(0.5 + rng(math.floor(-h), math.floor(h)) / 32) * 32,
                   y = math.floor(0.5 + rng(math.floor(-h), math.floor(h)) / 32) * 32}
      local rot0 = rng() * (math.pi * 2)
      pvp[count].keep[i] = add(layout(rot0, count, off))
      pvp[count].centred[i] = add(layout(rot0, count, {x = 0, y = 0}))
    end
    for r = 0, ROTATIONS - 1 do
      pvp[count].rotated[r + 1] = add(layout(r * 2 * math.pi / ROTATIONS, count, {x = 0, y = 0}))
    end
  end
  return spots, tc, pvp
end

local function solid_of(surface, spots)
  local pos = {}
  for _, s in ipairs(spots) do
    for _, c in ipairs(CROSS) do pos[#pos + 1] = {x = s.x + c[1], y = s.y + c[2]} end
  end
  local e = surface.calculate_tile_properties({"elevation"}, pos).elevation
  local solid, idx = {}, 0
  for i = 1, #spots do
    local ok = true
    for _ = 1, #CROSS do
      idx = idx + 1
      ok = ok and e[idx] > 0
    end
    solid[i] = ok
  end
  return solid
end

local function all_solid(solid, ids, count)
  for i = 1, count or #ids do
    if not solid[ids[i]] then return false end
  end
  return true
end

script.on_event(defines.events.on_tick, function(event)
  if event.tick ~= 2 then return end
  local surface = game.surfaces.nauvis
  local keep_mgs = surface.map_gen_settings
  local spots, tc, pvp = build()
  local result = {spots = #spots, runs = {}}
  for _, run in ipairs(RUNS) do
    local pen = prototypes.map_gen_preset[run.preset].basic_settings.property_expression_names
    local key, suffix
    for _, k in ipairs({"tn_city_europe", "tn_city_atlantic", "tn_city_olde_world"}) do
      if pen[k] ~= nil then key, suffix = k, k:sub(9) end
    end
    local sname = "terra-nauvis-spawn-city-" .. ({europe = "europe", atlantic = "atlantic", olde_world = "old-world"})[suffix]
    local names = prototypes.mod_setting[sname].allowed_values
    local out = {preset = run.preset, scale = run.scale, cities = {}, tc_fit = {}, pvp = {}}
    local per = {}
    for _, count in ipairs(COUNTS) do
      per[count] = {keep = {}, centred = {}, rotated_cities = 0}
      for i = 1, DRAWS do per[count].keep[i], per[count].centred[i] = 0, 0 end
    end
    for n = 1, #names - 1 do
      local p = copy(pen)
      p[key] = n
      p.tn_scale = run.scale
      if key == "tn_city_atlantic" and n > 50 then
        for k, v in pairs(ATLANTIC_V2) do p[k] = v end
      end
      local mgs = surface.map_gen_settings
      mgs.property_expression_names = p
      surface.map_gen_settings = mgs
      local solid = solid_of(surface, spots)
      local city = {n = n, name = names[n + 1], tc = {}}
      for _, d in ipairs(TC_DISTANCES) do
        local dirs = {}
        for i = 1, #TC_DIRS do dirs[i] = solid[tc[d][i]] and 1 or 0 end
        city.tc[tostring(d)] = dirs
      end
      if run.pvp then
        for _, count in ipairs(COUNTS) do
          for i = 1, DRAWS do
            if all_solid(solid, pvp[count].keep[i]) then per[count].keep[i] = per[count].keep[i] + 1 end
            if all_solid(solid, pvp[count].centred[i]) then per[count].centred[i] = per[count].centred[i] + 1 end
          end
          for _, ids in ipairs(pvp[count].rotated) do
            if all_solid(solid, ids) then
              per[count].rotated_cities = per[count].rotated_cities + 1
              break
            end
          end
        end
      end
      out.cities[#out.cities + 1] = city
    end
    for _, d in ipairs(TC_DISTANCES) do
      out.tc_fit[tostring(d)] = {}
      for _, count in ipairs(COUNTS) do
        local list = {}
        for _, c in ipairs(out.cities) do
          local ok = true
          for i = 1, count do ok = ok and c.tc[tostring(d)][i] == 1 end
          if ok then list[#list + 1] = c.name end
        end
        out.tc_fit[tostring(d)][tostring(count)] = list
      end
    end
    if run.pvp then
      for _, count in ipairs(COUNTS) do
        local o = {draws = DRAWS, cities_with_a_fitting_rotation = per[count].rotated_cities}
        for _, v in ipairs({"keep", "centred"}) do
          local any, total = 0, 0
          for i = 1, DRAWS do
            total = total + per[count][v][i]
            if per[count][v][i] > 0 then any = any + 1 end
          end
          o[v .. "_draws_with_a_fitting_city"] = any
          o[v .. "_mean_fitting_cities"] = total / DRAWS
        end
        out.pvp[tostring(count)] = o
      end
    end
    result.runs[#result.runs + 1] = out
  end
  surface.map_gen_settings = keep_mgs
  local name = spec.label and ("tnp-city-fit3-probe/" .. spec.label .. ".json") or "tnp-city-fit3-probe.json"
  helpers.write_file(name, helpers.table_to_json(result), false)
end)
