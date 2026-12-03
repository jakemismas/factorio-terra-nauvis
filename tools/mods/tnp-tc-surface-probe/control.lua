-- tnp-tc-surface-probe (test-only, never shipped): Team Competition 2.3.6's game surface, base game and Space Age, for
-- tools/pvp_gates.py gate1. CreateGameSurface (surfaces.lua:117-222, read as data): base game a copy of
-- game.default_map_gen_settings (134), Space Age a copy of its planet tc_nauvis's prototype settings (132, the planet a
-- copy of Nauvis made in its data-final-fixes.lua, here tcx_nauvis), then a seed, width and height nil, the team slots
-- as starting points, the enemy control times 1 and the water control at 0.8, create_surface, the planet associated
-- after the call (222-225), and 5 chunks generated around the origin (239-244). tools/pvp_gates.py writes spec.lua:
--   label   output name: script-output/tnp-tc-surface-probe/<label>.json
--   mode    "surface"        the surface at Nauvis's seed beside a Lobby made the way vanilla PvP makes it (a partial
--                            table, width and height 1), then r chunks around the origin on both, tiles compared
--           "make_stripped"  on a server: the base game surface, its 5 origin chunks, game.server_save(save)
--           "load_stripped"  a save made by make_stripped loaded by the zip under test: the surface's keys as found,
--                            then chunks out to r around the origin generated and their tiles dumped
--   ring    the team slots {{x, y}, ...}
--   r       chunks around the origin compared or dumped
--   save    the server save name (make_stripped)
require("util")
local spec = require("spec")

local PALETTE = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&()*+,-./:<=>?@[]^_{|}~"
local MAPS = {
  {key = "tn_city_europe", index = "tn_city_index_europe_v1"},
  {key = "tn_city_atlantic", index = "tn_city_index_atlantic_v1"},
  {key = "tn_city_olde_world", index = "tn_city_index_olde_world_v1"},
}
local NAME = "game_surface"

local function out(t)
  helpers.write_file("tnp-tc-surface-probe/" .. spec.label .. ".json", helpers.table_to_json(t), false)
end

local function tn_keys(pen)
  local n = 0
  for k, v in pairs(pen or {}) do
    if v ~= "" and (k:sub(1, 3) == "tn_" or (type(v) == "string" and v:sub(1, 3) == "tn_")) then
      n = n + 1
    end
  end
  return n
end

local function city_of(surface)
  local pen = surface.map_gen_settings.property_expression_names or {}
  for _, m in ipairs(MAPS) do
    if pen[m.key] ~= nil and pen[m.key] ~= "" then
      local got = {}
      if prototypes.named_noise_expression[m.index] then
        got = surface.calculate_tile_properties({m.index}, {{x = 0, y = 0}})[m.index] or {}
      end
      return {key = m.key, key_value = tonumber(pen[m.key]) or pen[m.key], resolved = got[1] and math.floor(got[1] + 0.5) or nil}
    end
  end
  return nil
end

local function record(s)
  local mgs = s.map_gen_settings
  local pen = mgs.property_expression_names or {}
  return {name = s.name, index = s.index, tn_keys = tn_keys(pen), geo = pen.tn_geo, elevation = pen.elevation,
          distance = pen.distance, bandfix = pen.tn_bandfix, planet = s.planet and s.planet.name or nil,
          seed = mgs.seed, width = mgs.width, height = mgs.height, starting_points = mgs.starting_points,
          city = city_of(s), pen = pen}
end

-- Keys of the surface's property_expression_names that differ from the save's defaults (a partial-table surface
-- left alone inherits every default).
local function differ_from_defaults(s)
  local d = game.default_map_gen_settings.property_expression_names or {}
  local p = s.map_gen_settings.property_expression_names or {}
  local diff = {}
  for k, v in pairs(d) do
    if tostring(p[k]) ~= tostring(v) then diff[#diff + 1] = k end
  end
  for k in pairs(p) do
    if d[k] == nil then diff[#diff + 1] = k end
  end
  table.sort(diff)
  return diff
end

local function tc_settings(source, seed)
  local mgs = table.deepcopy(source)
  mgs.seed = seed
  mgs.width = nil
  mgs.height = nil
  mgs.starting_points = spec.ring
  local ac = mgs.autoplace_controls or {}
  local e = ac["enemy-base"]
  if e then
    e.frequency, e.size, e.richness = e.frequency * 1, e.size * 1, e.richness * 1
  end
  if ac.water then
    ac.water.frequency, ac.water.size, ac.water.richness = 0.8, 0.8, 0.8
  end
  return mgs
end

local function make_tc_surface(seed)
  local sa = script.active_mods["space-age"] ~= nil
  local source = sa and game.planets["tcx_nauvis"].prototype.map_gen_settings or game.default_map_gen_settings
  log("tnp-gate tc " .. NAME .. " begin seed=" .. seed .. " space_age=" .. tostring(sa))
  local s = game.create_surface(NAME, tc_settings(source, seed))
  local at_create = record(s)
  if sa then
    game.planets["tcx_nauvis"].associate_surface(s)
  end
  s.request_to_generate_chunks({x = 0, y = 0}, 5)
  s.force_generate_chunk_requests()
  log("tnp-gate tc " .. NAME .. " end")
  return s, at_create, sa
end

local function rows_of(s, half)
  local codes, names, rows, n, hist = {}, {}, {}, 0, {}
  for y = -half, half - 1 do
    local row = {}
    for x = -half, half - 1 do
      local t = s.get_tile(x, y)
      local name = t.valid and t.name or "invalid"
      local c = codes[name]
      if not c then
        n = n + 1
        c = PALETTE:sub(n, n)
        codes[name] = c
        names[#names + 1] = name
      end
      hist[name] = (hist[name] or 0) + 1
      row[#row + 1] = c
    end
    rows[#rows + 1] = table.concat(row)
  end
  return {x0 = -half, y0 = -half, size = 2 * half, palette = names, rows = rows, histogram = hist}
end

local function water_set()
  local w = {}
  for name, t in pairs(prototypes.tile) do
    if t.collision_mask.layers.water_tile then w[name] = true end
  end
  return w
end

local function compare(a, b, half)
  local water = water_set()
  local diff, class_diff, total = 0, 0, 0
  for x = -half, half - 1 do
    for y = -half, half - 1 do
      total = total + 1
      local na, nb = a.get_tile(x, y).name, b.get_tile(x, y).name
      if na ~= nb then
        diff = diff + 1
        if (water[na] or false) ~= (water[nb] or false) then class_diff = class_diff + 1 end
      end
    end
  end
  return {differ = diff, water_land_differ = class_diff, compared = total}
end

local result = {}

script.on_init(function()
  storage.tnp = {}
end)

script.on_event(defines.events.on_tick, function(event)
  local st = storage.tnp
  if not st then
    return
  end
  local nauvis = game.surfaces.nauvis
  local r = spec.r or 6
  if spec.mode == "surface" then
    if event.tick == 2 then
      local seed = nauvis.map_gen_settings.seed
      result.space_age = script.active_mods["space-age"] ~= nil
      result.defaults = {tn_keys = tn_keys(game.default_map_gen_settings.property_expression_names)}
      result.nauvis = record(nauvis)
      if result.space_age then
        result.planet_prototype = {tn_keys = tn_keys(game.planets["tcx_nauvis"].prototype.map_gen_settings.property_expression_names)}
      end
      -- vanilla PvP's Lobby (pvp.lua get_lobby_surface): a partial table
      local lobby = game.create_surface("Lobby", {width = 1, height = 1})
      lobby.set_tiles({{name = "out-of-map", position = {1, 1}}})
      result.lobby = record(lobby)
      result.lobby.differ_from_defaults = differ_from_defaults(lobby)
      local s, at_create, sa = make_tc_surface(seed)
      result.tc_at_create = at_create
      result.tc = record(s)
      st.made = true
    elseif event.tick == 3 and st.made then
      for _, s in ipairs({nauvis, game.surfaces[NAME]}) do
        s.request_to_generate_chunks({0, 0}, r)
        s.force_generate_chunk_requests()
      end
    elseif event.tick == 5 and st.made then
      local s = game.surfaces[NAME]
      result.lobby_after = record(game.surfaces["Lobby"])
      result.lobby_after.differ_from_defaults = differ_from_defaults(game.surfaces["Lobby"])
      result.tc_after = record(s)
      result.compare = compare(nauvis, s, r * 32)
      result.compare.r = r
      result.histogram = {nauvis = rows_of(nauvis, r * 32).histogram, tc = rows_of(s, r * 32).histogram}
      out(result)
      st.made = false
    end
  elseif spec.mode == "make_stripped" then
    if event.tick == 2 then
      local s, at_create = make_tc_surface(nauvis.map_gen_settings.seed)
      st.at_create = at_create
      st.after = record(s)
    elseif event.tick == 4 and game.is_multiplayer() then
      log("tnp-gate server_save " .. spec.save .. " at tick " .. event.tick)
      game.server_save(spec.save)
      out({at_create = st.at_create, after = st.after, saved_at = event.tick})
    end
  elseif spec.mode == "load_stripped" then
    if not st.loaded_at then
      st.loaded_at = event.tick
      local s = game.surfaces[NAME]
      local generated = 0
      for _ in s.get_chunks() do generated = generated + 1 end
      st.found = record(s)
      st.found.generated_chunks = generated
      s.request_to_generate_chunks({0, 0}, r)
      s.force_generate_chunk_requests()
    elseif event.tick == st.loaded_at + 2 and not st.written then
      st.written = true
      local s = game.surfaces[NAME]
      local ents = {}
      for _, e in pairs(s.find_entities_filtered{area = {{-r * 32, -r * 32}, {r * 32, r * 32}}}) do
        ents[e.name] = (ents[e.name] or 0) + 1
      end
      out({found = st.found, after = record(s), loaded_at = st.loaded_at, tiles = rows_of(s, r * 32), entities = ents})
    end
  end
end)
