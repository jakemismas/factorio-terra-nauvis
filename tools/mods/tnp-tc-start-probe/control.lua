-- tnp-tc-start-probe (test-only, never shipped): Team Competition 2.3.6 emulated, for tools/pvp_gates.py gate2,
-- gate4 and gate6. Read from Team Competition's code (never loaded): CreateGameSurface (surfaces.lua:117-222) makes a
-- surface from a copy of the save's default map gen settings with a new seed, width and height nil, the team slots
-- (get_teams_spawn_positions, control.lua:2454-2466: spawn_distance times the "rounded" layout, control.lua:474-486)
-- as starting points, the enemy control times alien_frequency_mp (default 1) and the water control at 0.8, then
-- generates 5 chunks around the origin. create_a_free_random_base (control.lua:2694-2750) then, per team, sets the
-- force's spawn on its slot and generates 5 chunks around it before its base builder runs. tools/pvp_gates.py writes
-- spec.lua beside this file in a staged copy:
--   label    output name: script-output/tnp-tc-start-probe/<label>-<case>.json, <label>-done.json at the end
--   tick     tick of the first case (one case per tick)
--   cases    list of {name, ring = spawn distance, teams = n, seed = number | "nauvis" | "tc", generate = bool,
--            measure = bool, origin = chunks, writeback = bool}
--              seed "tc"  Team Competition's own draw: 494498356 + math.random(game.tick) + math.random(99999999)
--              generate   Team Competition's own chunk steps (5 around the origin, then 5 around every slot)
--              measure    per slot, counted before the base builder: solid land, dry share within 64, spawners
--                         within 512 and ore within 256 (radius 16 chunks forced around every slot)
--              origin     the square of that many chunks around the origin: tiles, band-fix pending (the
--                         remote interface tnp_bf, only in a staged copy of the mod) and city markers
--              writeback  the settings written back after creation, as fix A would keep them (1.2.0 runs only)
--   ref      {r = chunks, order = "origin" | "pvp", teams = {...}}: the same origin report for Nauvis itself (a
--            single-player reference world), with order "pvp" after each team start's chunks as vanilla PvP makes them
--   rewrite  a control: {seed, starts, pen}: at tick 2 Nauvis is rewritten as a PvP round rewrites it and cleared
--            (ref.tick then names a later tick for the origin report)
--   saves    on a server only: {{tick = t, name = "..."}}: game.server_save at that tick
-- Each case is logged between "tnp-gate tc <name> begin" and "tnp-gate tc <name> end".
require("util")
local spec = require("spec")
-- The first tick since start or load, for the log only (a server saves some ticks after game.server_save asks, so
-- the harness reads where a loaded save starts from this line). Never part of the game state.
local session_tick = nil

local DIRS = {{-1, 0}, {1, 0}, {0, -1}, {0, 1}, {-0.85, -0.85}, {0.85, 0.85}, {-0.85, 0.85}, {0.85, -0.85}}
local CROSS = {{0, 0}, {64, 0}, {-64, 0}, {0, 64}, {0, -64}}
local ORES = {"iron-ore", "copper-ore", "coal", "stone"}
local MAPS = {
  {key = "tn_city_europe", map = "europe", index = "tn_city_index_europe_v1"},
  {key = "tn_city_atlantic", map = "atlantic", index = "tn_city_index_atlantic_v1"},
  {key = "tn_city_olde_world", map = "olde_world", index = "tn_city_index_olde_world_v1"},
}
local PALETTE = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&()*+,-./:<=>?@[]^_{|}~"

local function out(name, t)
  helpers.write_file("tnp-tc-start-probe/" .. spec.label .. "-" .. name .. ".json", helpers.table_to_json(t), false)
end

local function tn_count(pen)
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
      return {map = m.map, key_value = tonumber(pen[m.key]) or pen[m.key], resolved = got[1] and math.floor(got[1] + 0.5) or nil,
              distance = pen.distance, geo = pen.tn_geo, scale = pen.tn_scale, bandfix = pen.tn_bandfix,
              tn_keys = tn_count(pen)}
    end
  end
  return {map = nil, distance = pen.distance, tn_keys = tn_count(pen)}
end

local function slots(ring, n)
  local sp = {}
  for t = 1, n do
    sp[t] = {x = ring * DIRS[t][1], y = ring * DIRS[t][2]}
  end
  return sp
end

local function tc_settings(seed, sp)
  local mgs = table.deepcopy(game.default_map_gen_settings)
  mgs.seed = seed
  mgs.width = nil
  mgs.height = nil
  mgs.starting_points = sp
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

local function force_of(t)
  local name = "tnp-tc-" .. t
  return game.forces[name] or game.create_force(name)
end

local function measure_slots(surface, sp, deep)
  local cross = {}
  for _, p in ipairs(sp) do
    for _, c in ipairs(CROSS) do
      cross[#cross + 1] = {x = p.x + c[1], y = p.y + c[2]}
    end
  end
  local elev = surface.calculate_tile_properties({"elevation"}, cross).elevation or {}
  if deep then
    for _, p in ipairs(sp) do
      surface.request_to_generate_chunks(p, 16)
    end
    surface.force_generate_chunk_requests()
  end
  local rows = {}
  for i, p in ipairs(sp) do
    local e, solid = {}, true
    for j = 1, #CROSS do
      local v = elev[(i - 1) * #CROSS + j]
      e[j] = v
      solid = solid and v ~= nil and v > 0
    end
    local row = {slot = i, spot = p, elevation_cross = e, solid = solid}
    if deep then
      local tile = surface.get_tile(p.x, p.y)
      row.tile = tile.valid and tile.name or "invalid"
      local total = surface.count_tiles_filtered{position = p, radius = 64}
      local water = surface.count_tiles_filtered{position = p, radius = 64, collision_mask = "water_tile"}
      row.tiles_64, row.water_64 = total, water
      row.dry_64 = total > 0 and (total - water) / total or 0
      row.spawners_512 = surface.count_entities_filtered{position = p, radius = 512, type = "unit-spawner"}
      row.worms_512 = surface.count_entities_filtered{position = p, radius = 512, type = "turret", force = "enemy"}
      local near
      for _, en in pairs(surface.find_entities_filtered{position = p, radius = 512, type = "unit-spawner"}) do
        local dx, dy = en.position.x - p.x, en.position.y - p.y
        local d = math.sqrt(dx * dx + dy * dy)
        if not near or d < near then near = d end
      end
      row.nearest_spawner = near and math.floor(near) or -1
      local ore = {}
      for _, en in pairs(surface.find_entities_filtered{position = p, radius = 256, type = "resource"}) do
        ore[en.name] = (ore[en.name] or 0) + en.amount
      end
      row.ore_256 = ore
      local missing = {}
      for _, name in ipairs(ORES) do
        if not ore[name] then missing[#missing + 1] = name end
      end
      row.ore_missing = missing
    end
    rows[#rows + 1] = row
  end
  return rows
end

local function dump_tiles(surface, r)
  local half = r * 32
  local codes, names, rows, n, hist = {}, {}, {}, 0, {}
  for y = -half, half - 1 do
    local row = {}
    for x = -half, half - 1 do
      local t = surface.get_tile(x, y)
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

local function markers(surface)
  local list = {}
  if not script.active_mods["terra-nauvis"] then
    return list
  end
  for _, obj in pairs(rendering.get_all_objects("terra-nauvis")) do
    if obj.valid and obj.surface.index == surface.index and obj.type == "text" then
      local tg = obj.target
      local pos = tg and tg.position or tg
      list[#list + 1] = {text = obj.text, x = pos and pos.x, y = pos and pos.y}
    end
  end
  return list
end

local function origin_report(surface, r)
  surface.request_to_generate_chunks({0, 0}, r)
  surface.force_generate_chunk_requests()
  local rep = {surface = surface.name, index = surface.index, city = city_of(surface), tiles = dump_tiles(surface, r),
               markers = markers(surface)}
  if remote.interfaces["tnp_bf"] then
    rep.pending = remote.call("tnp_bf", "pending", surface.index, -r, -r, r - 1, r - 1)
  else
    rep.pending = "no staged band fix probe"
  end
  return rep
end

local function run_case(c)
  local nauvis = game.surfaces.nauvis
  local seed = c.seed
  if seed == "nauvis" or seed == nil then
    seed = nauvis.map_gen_settings.seed
  elseif seed == "tc" then
    seed = 494498356 + math.random(game.tick) + math.random(99999999)
  end
  local sp = slots(c.ring, c.teams)
  local mgs = tc_settings(seed, sp)
  log("tnp-gate tc " .. c.name .. " begin ring=" .. c.ring .. " teams=" .. c.teams .. " seed=" .. seed)
  local s = game.create_surface(c.name, mgs)
  if c.writeback then
    s.map_gen_settings = mgs
  end
  local after = s.map_gen_settings
  local res = {name = c.name, index = s.index, ring = c.ring, teams = c.teams, seed = seed, mgs_seed = after.seed,
               planet = s.planet and s.planet.name or nil, starting_points = after.starting_points,
               city = city_of(s), default_tn_keys = tn_count(game.default_map_gen_settings.property_expression_names),
               tick = game.tick}
  if c.generate then
    s.request_to_generate_chunks({x = 0, y = 0}, 5)
    s.force_generate_chunk_requests()
    for t, p in ipairs(sp) do
      force_of(t).set_spawn_position(p, s)
      s.request_to_generate_chunks(p, 5)
      s.force_generate_chunk_requests()
    end
  end
  res.slots = measure_slots(s, sp, c.measure)
  if c.origin then
    res.origin = origin_report(s, c.origin)
  end
  log("tnp-gate tc " .. c.name .. " end city=" .. tostring(res.city.key_value) .. "/" .. tostring(res.city.resolved))
  out(c.name, res)
end

script.on_init(function()
  storage.tnp = {next = 1}
end)

script.on_event(defines.events.on_tick, function(event)
  local st = storage.tnp
  if not st then
    return
  end
  if not session_tick then
    session_tick = event.tick
    log("tnp-gate session first tick " .. event.tick)
  end
  for _, sv in ipairs(spec.saves or {}) do
    if event.tick == sv.tick and game.is_multiplayer() then
      log("tnp-gate server_save " .. sv.name .. " at tick " .. event.tick)
      game.server_save(sv.name)
    end
  end
  -- the rewrite control: Nauvis made at its creation seed, then rewritten the way a PvP round is (seed, starting
  -- points, the city's keys, whole table), cleared, and generated two ticks later with no PvP code in the game
  if spec.rewrite and event.tick == 2 and not st.rewritten then
    st.rewritten = true
    local s = game.surfaces.nauvis
    local mgs = s.map_gen_settings
    mgs.seed = spec.rewrite.seed
    mgs.starting_points = spec.rewrite.starts
    local pen = mgs.property_expression_names or {}
    for k, v in pairs(spec.rewrite.pen) do
      pen[k] = v
    end
    mgs.property_expression_names = pen
    s.map_gen_settings = mgs
    s.clear()
    log("tnp-gate rewrite seed=" .. spec.rewrite.seed .. " cleared")
  end
  if spec.ref and event.tick == (spec.ref.tick or 2) and not st.ref_done then
    st.ref_done = true
    local s = game.surfaces.nauvis
    if spec.ref.order == "pvp" then
      -- vanilla PvP's order (check_starting_area_chunks_are_generated): the last team first, each start's square of
      -- get_starting_area_radius() + 3 chunks forced on its own, before anything else asks for the origin
      local radius = math.ceil(s.get_starting_area_radius() / 32) + 3
      local teams = spec.ref.teams or {}
      for i = #teams, 1, -1 do
        s.request_to_generate_chunks(teams[i], radius)
        s.force_generate_chunk_requests()
      end
    end
    out("ref", origin_report(s, spec.ref.r))
  end
  local first = spec.tick or 3
  if st.next and event.tick >= first then
    local c = (spec.cases or {})[st.next]
    if c then
      run_case(c)
      st.next = st.next + 1
    else
      st.next = nil
      out("done", {cases = #(spec.cases or {}), tick = event.tick})
      log("tnp-gate done cases=" .. #(spec.cases or {}))
    end
  end
end)
