-- tnp-pvp-probe (test-only, never shipped): vanilla PvP rounds on an Earth world, for tools/pvp_gates.py gate3,
-- gate4 and gate6. It runs vanilla's own PvP code (the scenario's control.lua) inside this mod, as tnp-pvp-move-probe
-- does, and loads after terra-nauvis as the scenario's level script runs after every mod. tools/pvp_gates.py writes
-- spec.lua beside this file in a staged copy:
--   label        output name: script-output/tnp-pvp-probe/<label>-r<k>.json per round, <label>-done.json at the end
--   rounds       list of {teams = n, seed = s, kind = "first" | "reroll" | "restart"}: the first round starts with
--                start_round(), later ones the way PvP's admin buttons do it in one tick (end_round(), the seed for a
--                reroll, start_round())
--   start_tick   tick of the first round (PvP needs a Lobby surface first, and a headless run has no player to make it)
--   measure      per team after PvP's round start: solid land, dry share, moat, spawners and ore (radius 16 chunks
--                forced around every team)
--   until_city_change  after the first round, reroll with seeds seed + 2, + 4, ... until the round's city
--                differs from the first round's (at most this many rerolls), then dump the origin square
--   origin_first a control: dump the origin square of the first round too
--   origin       {r = chunks}: generate the square of r chunks around the origin, dump its tiles, ask the
--                staged band fix (remote interface tnp_bf, present only in a staged copy) for pending tiles, and
--                list the city markers on the surface
--   after_load   {teams, seed, kind}: a round added on the first tick after a save is loaded
--   game_config  PvP game_config values set before every round (the controls set team_moat and reveal_map_center)
--   saves        on a server only: {{round = k, after = ticks, name = "..."}}: game.server_save at round k's
--                start tick plus after
-- The round centre, the moved spawns and the city come from the surface, never from the city service log, and the
-- harness reads the log for the service's own line. Every round is logged between two marker lines,
-- "tnp-gate round <k> begin" and "tnp-gate round <k> end", so a service line falls between its round's markers.
require("__base__/script/pvp/control.lua")
local handler = require("event_handler")
local spec = require("spec")
-- The first tick since start or load, for the log only (a server saves some ticks after game.server_save asks, so
-- the harness reads where a loaded save starts from this line). Never part of the game state.
local session_tick = nil

local CROSS = {{0, 0}, {64, 0}, {-64, 0}, {0, 64}, {0, -64}}
local ORES = {"iron-ore", "copper-ore", "coal", "stone"}
local MAPS = {
  {key = "tn_city_europe", map = "europe", index = "tn_city_index_europe_v1"},
  {key = "tn_city_atlantic", map = "atlantic", index = "tn_city_index_atlantic_v1"},
  {key = "tn_city_olde_world", map = "olde_world", index = "tn_city_index_olde_world_v1"},
}
local PALETTE = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&()*+,-./:<=>?@[]^_{|}~"

local function out(name, t)
  helpers.write_file("tnp-pvp-probe/" .. spec.label .. "-" .. name .. ".json", helpers.table_to_json(t), false)
end

local function nauvis()
  return game.surfaces.nauvis
end

-- The map of the surface's Earth keys and its city: the city key's value (0 is the setting's random) and the city
-- the noise resolves at the origin (the number start.lua reads back).
local function city_of(surface)
  local pen = surface.map_gen_settings.property_expression_names or {}
  for _, m in ipairs(MAPS) do
    if pen[m.key] ~= nil then
      local got = {}
      if prototypes.named_noise_expression[m.index] then
        got = surface.calculate_tile_properties({m.index}, {{x = 0, y = 0}})[m.index] or {}
      end
      return {map = m.map, key_value = tonumber(pen[m.key]) or pen[m.key], resolved = got[1] and math.floor(got[1] + 0.5) or nil,
              distance = pen.distance, geo = pen.tn_geo, scale = pen.tn_scale, bandfix = pen.tn_bandfix}
    end
  end
  return {map = nil, distance = pen.distance}
end

local function make_lobby()
  if not game.surfaces["Lobby"] then
    local lobby = game.create_surface("Lobby", {width = 1, height = 1})
    lobby.set_tiles({{name = "out-of-map", position = {1, 1}}})
    game.forces.player.set_surface_hidden(lobby, true)
    game.forces.neutral.set_surface_hidden(lobby, true)
  end
end

local function set_teams(n)
  local cfg = storage.pvp.config
  local teams = {}
  for i = 1, n do
    teams[i] = {name = "tnp-team-" .. i, color = cfg.colors[((i - 1) % #cfg.colors) + 1].name, team = "-", members = {}}
  end
  cfg.teams = teams
  cfg.team_config.average_team_displacement = storage.tnp.displacement
end

-- PvP's moat (create_moat_for_force): the tile positions it writes, as a set, and how many hold the moat tile now.
local function moat(surface, origin)
  local cfg = storage.pvp.config
  if not cfg.game_config.team_moat then
    return {on = false}
  end
  local tile_name = cfg.prototypes and cfg.prototypes.moat
  local radius = get_starting_area_radius(true)
  local wr = radius + 6
  local seen, want, have = {}, 0, 0
  local function add(x, y)
    local k = x .. "," .. y
    if not seen[k] then
      seen[k] = true
      want = want + 1
      local t = surface.get_tile(x, y)
      if t.valid and t.name == tile_name then
        have = have + 1
      end
    end
  end
  for X = -wr, wr - 1 do
    if X >= 18 or X < -18 then
      for k = 0, 11 do
        add(origin.x + X, origin.y - wr + k)
        add(origin.x + X, origin.y + (wr - 1) - k)
        add(origin.x - wr + k, origin.y + X)
        add(origin.x + (wr - 1) - k, origin.y + X)
      end
    end
  end
  return {on = true, tile = tile_name, want = want, have = have}
end

local function measure_teams(surface)
  local teams, spawns = {}, {}
  for k, team in ipairs(storage.pvp.config.teams) do
    local force = game.forces[team.name]
    if force then
      spawns[#spawns + 1] = {name = team.name, k = k, pos = force.get_spawn_position(surface)}
    end
  end
  local cross = {}
  for _, s in ipairs(spawns) do
    for _, c in ipairs(CROSS) do
      cross[#cross + 1] = {x = s.pos.x + c[1], y = s.pos.y + c[2]}
    end
  end
  local elev = #cross > 0 and (surface.calculate_tile_properties({"elevation"}, cross).elevation or {}) or {}
  if spec.measure then
    for _, s in ipairs(spawns) do
      surface.request_to_generate_chunks(s.pos, 16)
    end
    surface.force_generate_chunk_requests()
  end
  for i, s in ipairs(spawns) do
    local p = s.pos
    local e = {}
    local solid = true
    for j = 1, #CROSS do
      local v = elev[(i - 1) * #CROSS + j]
      e[j] = v
      solid = solid and v ~= nil and v > 0
    end
    local t = {name = s.name, k = s.k, spawn = p, planned = (storage.pvp.spawn_positions or {})[s.k],
               elevation_cross = e, solid = solid}
    local tile = surface.get_tile(p.x, p.y)
    t.tile = tile.valid and tile.name or "invalid"
    local total = surface.count_tiles_filtered{position = p, radius = 64}
    local water = surface.count_tiles_filtered{position = p, radius = 64, collision_mask = "water_tile"}
    t.tiles_64, t.water_64 = total, water
    t.dry_64 = total > 0 and (total - water) / total or 0
    t.moat = moat(surface, p)
    if spec.measure then
      t.spawners_512 = surface.count_entities_filtered{position = p, radius = 512, type = "unit-spawner"}
      t.worms_512 = surface.count_entities_filtered{position = p, radius = 512, type = "turret", force = "enemy"}
      local near
      for _, en in pairs(surface.find_entities_filtered{position = p, radius = 512, type = "unit-spawner"}) do
        local dx, dy = en.position.x - p.x, en.position.y - p.y
        local d = math.sqrt(dx * dx + dy * dy)
        if not near or d < near then near = d end
      end
      t.nearest_spawner = near and math.floor(near) or -1
      local ore, tiles = {}, {}
      for _, en in pairs(surface.find_entities_filtered{position = p, radius = 256, type = "resource"}) do
        ore[en.name] = (ore[en.name] or 0) + en.amount
        tiles[en.name] = (tiles[en.name] or 0) + 1
      end
      t.ore_256, t.ore_tiles_256 = ore, tiles
      local missing = {}
      for _, name in ipairs(ORES) do
        if not ore[name] then missing[#missing + 1] = name end
      end
      t.ore_missing = missing
    end
    teams[#teams + 1] = t
  end
  return teams
end

local function dump_tiles(surface, r)
  local half = r * 32
  local codes, names, rows, n = {}, {}, {}, 0
  local hist = {}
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

local function origin_report(surface)
  local r = spec.origin.r
  surface.request_to_generate_chunks({0, 0}, r)
  surface.force_generate_chunk_requests()
  local rep = {city = city_of(surface), tiles = dump_tiles(surface, r), markers = markers(surface)}
  if remote.interfaces["tnp_bf"] then
    rep.pending = remote.call("tnp_bf", "pending", surface.index, -r, -r, r - 1, r - 1)
  else
    rep.pending = "no staged band fix probe"
  end
  return rep
end

local function begin_round(k)
  local st = storage.tnp
  local r = st.rounds[k]
  st.k = k
  set_teams(r.teams)
  for key, v in pairs(spec.game_config or {}) do
    storage.pvp.config.game_config[key] = v
  end
  log("tnp-gate round " .. k .. " begin teams=" .. r.teams .. " seed=" .. r.seed .. " kind=" .. r.kind)
  if r.kind == "first" then
    storage.pvp.config.game_config.seed = r.seed
    start_round()
  else
    -- PvP's admin_reroll_round and admin_restart_round: end_round(), the seed, start_round(), in one tick
    end_round()
    storage.pvp.config.game_config.seed = r.seed
    start_round()
  end
  st.started = game.tick
  st.starts = st.starts or {}
  st.starts[k] = game.tick
  st.phase = "wait"
end

local function finish_round()
  local st = storage.tnp
  local k = st.k
  local r = st.rounds[k]
  local surface = nauvis()
  local sd = storage.pvp
  local mgs = surface.map_gen_settings
  local res = {k = k, teams_n = r.teams, seed = r.seed, kind = r.kind, started = st.started, measured = game.tick,
               setup_finished = sd.setup_finished, round_start_tick = sd.round_start_tick, mgs_seed = mgs.seed,
               spawn_offset = sd.spawn_offset, planned = sd.spawn_positions, starting_points = mgs.starting_points,
               displacement = sd.config.team_config.average_team_displacement,
               starting_area_radius = get_starting_area_radius(true), city = city_of(surface)}
  res.teams = measure_teams(surface)
  -- reroll until the city changes, then dump the origin square of the round that changed it
  if spec.until_city_change then
    local c = res.city.key_value ~= 0 and res.city.key_value or res.city.resolved
    if k == 1 then
      st.first_city = c
      if spec.origin_first then
        res.origin = origin_report(surface)
      end
    elseif not st.origin_round then
      if c ~= st.first_city then
        st.origin_round = k
        res.origin = origin_report(surface)
      elseif k <= spec.until_city_change then
        st.rounds[k + 1] = {teams = r.teams, seed = r.seed + 2, kind = "reroll"}
      end
    end
  elseif spec.origin and k == #st.rounds then
    res.origin = origin_report(surface)
  end
  out("r" .. k, res)
  log("tnp-gate round " .. k .. " end city=" .. tostring(res.city.key_value) .. "/" .. tostring(res.city.resolved))
  st.phase = "idle"
  st.next = game.tick + 2
end

local probe = {}

probe.on_init = function()
  local rounds = {}
  for i, r in ipairs(spec.rounds) do
    rounds[i] = {teams = r.teams, seed = r.seed, kind = r.kind or (i == 1 and "first" or "reroll")}
  end
  if spec.until_city_change then
    rounds[2] = {teams = rounds[1].teams, seed = rounds[1].seed + 2, kind = "reroll"}
  end
  storage.tnp = {rounds = rounds, phase = "idle", next = spec.start_tick or 3, k = 0, starts = {}}
end

probe.events = {
  [defines.events.on_tick] = function(event)
    local st = storage.tnp
    if not st then
      return
    end
    if not session_tick then
      session_tick = event.tick
      log("tnp-gate session first tick " .. event.tick)
    end
    for _, sv in ipairs(spec.saves or {}) do
      local started = (st.starts or {})[sv.round]
      if started and event.tick == started + sv.after and game.is_multiplayer() then
        log("tnp-gate server_save " .. sv.name .. " at tick " .. event.tick)
        game.server_save(sv.name)
      end
    end
    -- a loaded round save: one more round on the first tick after the load, so PvP's round event has to
    -- reach the city service through the registration it made at load
    if spec.after_load and not st.after_load_done then
      st.after_load_done = true
      st.rounds[#st.rounds + 1] = {teams = spec.after_load.teams, seed = spec.after_load.seed,
                                   kind = spec.after_load.kind or "reroll"}
      st.phase = "idle"
      st.next = event.tick + 2
      log("tnp-gate after load: round " .. #st.rounds .. " queued at tick " .. event.tick)
    end
    if st.phase == "done" then
      return
    end
    if event.tick == 2 then
      make_lobby()
      st.displacement = storage.pvp.config.team_config.average_team_displacement
    end
    if st.phase == "idle" and event.tick >= st.next then
      local k = st.k + 1
      if st.rounds[k] then
        begin_round(k)
      else
        st.phase = "done"
        out("done", {rounds = #st.rounds, tick = event.tick, displacement = st.displacement})
        log("tnp-gate done rounds=" .. #st.rounds)
      end
    elseif st.phase == "wait" then
      if storage.pvp.setup_finished == true then
        finish_round()
      elseif event.tick - st.started > (spec.wait_ticks or 600) then
        out("r" .. st.k, {k = st.k, timeout = true, started = st.started, tick = event.tick})
        st.phase = "done"
        log("tnp-gate round " .. st.k .. " timeout")
      end
    end
  end,
}

handler.add_lib(probe)
