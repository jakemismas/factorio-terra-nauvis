-- Team surfaces (ARCHITECTURE.md, "Team surfaces", issue 53): the spawn city per PvP game surface, from 1.3.0.
--
-- A preset world holds one spawn city at the origin. A team mod plays on a surface of its own or on Nauvis with
-- several team starts, which the world's city does not place: they stood at sea or among hundreds of nests. This
-- service picks, per team game surface, a city of the surface's map whose land holds every team start, and writes
-- it before any chunk of the surface generates:
--   - Team Competition and any mod with the same pattern: on_surface_created of a surface that is not Nauvis, has
--     no planet, holds the Earth keys (tn_geo) and at least teams.min_spots starting points. Its team spots are its
--     starting points. The event reaches this handler inside create_surface, before the creating mod's next line.
--     It also gets the nearest-start distance (config.lua spawn_distance), which a save made before 1.3.0 lacks.
--   - Vanilla PvP: on_surface_cleared of Nauvis, which PvP raises one tick after a round starts and before it
--     generates a team's chunks, while PvP's remote interface exists, it has at least min_spots teams, and Nauvis's
--     keys bake the nearest-start distance (a save made before 1.3.0 keeps its Nauvis as it is). The team spots are
--     the team forces' spawns. Every spawn and starting point moves by minus their centre on PvP's grid, so the round
--     centres on the city and PvP's chunk alignment and pairwise distances stay exact. PvP's on_round_start (its id
--     from the interface, stored here when first seen, since the interface does not exist yet in on_init or
--     on_load) charts PvP's reveal area around the origin, prints the start message and redraws the markers.
-- The keys of a city are presets.lua's export (config.lua teams.mod_data): every key a preset made with that city
-- setting bakes differently, written over the surface's own keys, whole table assigned back. A spot fits when it and
-- the four points teams.probe tiles out along the axes have elevation above 0 on that surface with the candidate's
-- keys written. A random city setting tests the cities of the map (the pool's, with Destroyed Europe's random pool)
-- in an order drawn from a generator seeded with the hashed map seed of the surface, and takes the first that fits,
-- which is uniform among the fitting ones. A fixed city is
-- the only candidate, and for vanilla PvP its layout turns around the centre (PvP's own first, then teams.turns turns
-- by distance from it) until every start fits. When nothing fits the surface keeps its own city (the fixed one at its
-- best turn) and one line names the setting to change. Every pick logs one line (teams.tag), how long it took
-- (teams.time_tag) and the printed text when nothing fits (teams.nofit_tag).
--
-- State: storage.teams = {schema, surfaces = {[surface index] = record}, round_start = PvP's event id}. A record
-- holds the source ("tc" or "pvp"), the map id, scale and geography of its keys, the city, its band-fix state and
-- markers (a team surface), and for Nauvis what the last pick wrote, so a clear that starts no round (PvP's
-- end_round, or the second clear of a reroll) changes nothing. The band fix follows each surface's own city
-- (bandfix.attach), the markers too. A deleted surface's record goes (its index is reused).
local cfg = require("prototypes.config")
local cities = require("prototypes.city_tables")
local guards = require("scripts.guards")
local bandfix = require("scripts.bandfix")
local coastcover = require("scripts.coastcover")
local markers = require("scripts.markers")
local start_ore = require("scripts.start_ore")

local M = {}
local T = cfg.teams
local P = T.pvp
local K = cfg.keys
local MSG = cfg.messages
local floor, ceil, cos, sin, rad = math.floor, math.ceil, math.cos, math.sin, math.rad
local HALF = 1 / 2
local SOURCE_TC, SOURCE_PVP = "tc", "pvp"
local CROSS = {{0, 0}, {T.probe, 0}, {0 - T.probe, 0}, {0, T.probe}, {0, 0 - T.probe}}
-- Vanilla PvP's second stage (config.lua teams.dry): the grid points within dry.radius of a start.
local DRY = {}
for dy = 0 - T.dry.radius, T.dry.radius, T.dry.step do
  for dx = 0 - T.dry.radius, T.dry.radius, T.dry.step do
    if dx * dx + dy * dy <= T.dry.radius * T.dry.radius then
      DRY[#DRY + 1] = {dx, dy}
    end
  end
end
-- presets.lua's export by geography id: prototype data, the same on every peer
local EXPORT = prototypes.mod_data[T.mod_data].data.geographies

local function message(key, ...)
  return {MSG.section .. "." .. MSG.keys[key], ...}
end

local function markers_on()
  return settings.global[cfg.settings[cfg.markers.setting].name].value
end

-- The service's storage, made when first needed (never in on_load, which only reads).
local function root()
  local t = storage.teams
  if type(t) ~= "table" then
    t = {schema = 1, surfaces = {}}
    storage.teams = t
  end
  if type(t.surfaces) ~= "table" then
    t.surfaces = {}
  end
  return t
end

local function copy(t)
  local out = {}
  for k, v in pairs(t) do
    out[k] = v
  end
  return out
end

-- The geography of a surface's keys (guards.geography_of), its spawn record and its export, or nil.
local function geography(pen)
  local geo = tonumber(pen[K.geo])
  local g = guards.geography_of(geo)
  local sp = g and g.version.spawn
  local ex = sp and geo and EXPORT[tostring(geo)]
  if not ex then
    return nil
  end
  return g, sp, ex
end

-- The cities a pick may choose: the fixed city alone, else every city of the setting, or the random pool's cities
-- where the surface names Destroyed Europe's pool. Second value: whether the setting is random.
local function candidates(pen, sp, ex)
  local v = pen[sp.city]
  if ex.pool and v == ex.pool.name then
    return copy(ex.pool.cities), true
  end
  local n = tonumber(v) or 0
  if n > 0 then
    return {n}, false
  end
  local list = {}
  for i = 1, ex.count do
    list[i] = i
  end
  return list, true
end

-- The keys of city n written over `pen` (a key that city's preset leaves out is removed).
local function apply(pen, ex, n)
  local values = ex.cities[tostring(n)] or {}
  for _, k in ipairs(ex.keys) do
    pen[k] = values[k]
  end
  return pen
end

local function write(surface, mgs, pen)
  mgs.property_expression_names = pen
  surface.map_gen_settings = mgs
end

-- Per layout (a list of spots), how many of its spots are solid: one tile query for all of them.
local function solid_counts(surface, layouts)
  local pos = {}
  for _, spots in ipairs(layouts) do
    for _, s in ipairs(spots) do
      for _, c in ipairs(CROSS) do
        pos[#pos + 1] = {x = s.x + c[1], y = s.y + c[2]}
      end
    end
  end
  local e = surface.calculate_tile_properties({K.elevation}, pos)[K.elevation] or {}
  local out, i = {}, 0
  for l, spots in ipairs(layouts) do
    local n = 0
    for _ = 1, #spots do
      local ok = true
      for _ = 1, #CROSS do
        i = i + 1
        ok = ok and (e[i] or 0) > 0
      end
      if ok then
        n = n + 1
      end
    end
    out[l] = n
  end
  return out
end

-- The smallest share of dry ground round any spot of the layout: grid points within dry.radius with elevation above 0,
-- one tile query for all of them.
local function min_dry(surface, spots)
  local pos = {}
  for _, s in ipairs(spots) do
    for _, d in ipairs(DRY) do
      pos[#pos + 1] = {x = s.x + d[1], y = s.y + d[2]}
    end
  end
  local e = surface.calculate_tile_properties({K.elevation}, pos)[K.elevation] or {}
  local low, i = nil, 0
  for _ = 1, #spots do
    local n = 0
    for _ = 1, #DRY do
      i = i + 1
      if (e[i] or 0) > 0 then
        n = n + 1
      end
    end
    if low == nil or n / #DRY < low then
      low = n / #DRY
    end
  end
  return low or 0
end

-- The surface's map seed hashed before it seeds a generator: nearby seeds give near-identical first rolls.
local function seed_of(seed)
  local H = T.hash
  local h = seed % H.modulus
  h = (h * H.mul + H.add) % H.modulus
  h = (h * H.mul + H.add) % H.modulus
  return H.floor + h % (H.modulus - H.floor)
end

-- The list in an order drawn from the surface's map seed (Fisher-Yates), the same on every peer and for the same seed.
local function shuffled(seed, list)
  local rng = game.create_random_generator(seed_of(seed))
  for i = #list, 2, -1 do
    local j = rng(i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

-- The city the noise resolves at the origin (the seed's own city under random), read back as start.lua reads it.
local function resolved(surface, sp)
  local got = surface.calculate_tile_properties({sp.city_index}, {{x = 0, y = 0}})[sp.city_index]
  return got and got[1] and floor(got[1] + HALF) or 0
end

local function city_row(map_key, sp, n)
  local value = cfg.settings[sp.city_setting].allowed_values[n + 1]
  local tbl = cities[map_key]
  return value and tbl and tbl.cities[value]
end

local function city_name(map_key, sp, n)
  local row = city_row(map_key, sp, n)
  return row and row.name or tostring(n)
end

-- The start message for the surface's city, printed and logged (start.lua's text).
local function announce(surface, map_key, sp, n, scale)
  local row = city_row(map_key, sp, n)
  local m = cfg.maps[map_key]
  if not (row and m and scale) then
    return
  end
  local text = message("start", row.name, m.width_px * scale, m.height_px * scale)
  log({"", text, " (", surface.name, ")"})
  game.print(text)
end

-- The pick's line (the run's contract): one per pick, its time, and the printed text when nothing fits.
local function log_pick(surface, source, g, sp, pick, clock)
  clock.stop()
  local name = (string.gsub(city_name(g.map, sp, pick.city), " ", "_"))
  log(table.concat({T.tag, " surface=", surface.name, " index=", surface.index, " source=", source, " map=", g.map,
                    " scale=", pick.scale, " city=", pick.city, " name=", name, " setting=",
                    pick.random and "random" or "fixed", " fitting=", pick.fitting or "?", " tested=", pick.tested,
                    " candidates=", pick.candidates, " turn=", pick.turn, " shift=", pick.dx, ",", pick.dy, " spots=",
                    pick.spots, " result=", pick.fit and "fit" or "nofit"}))
  log({"", T.time_tag, " index=", surface.index, " ", clock})
  if pick.wet then
    log(table.concat({T.wet_tag, " index=", surface.index, " city=", pick.city, " turn=", pick.turn, " min_dry=",
                      pick.wet}))
  end
  if not pick.fit then
    local text = message(source == SOURCE_PVP and "teams_nofit_pvp" or "teams_nofit_tc", pick.spots, surface.name,
      city_name(g.map, sp, pick.city))
    log({"", T.nofit_tag, " ", text})
    game.print(text)
  end
end

-- A random or fixed city for one layout of spots: the candidates in the order the surface's seed draws, each written
-- and tested until one puts every spot on land. The first fitting city of a uniformly drawn order is uniform among
-- the fitting cities. Testing every city costs 10 s on Atlantic 24 with 8 teams, so the pick stops at the first fit,
-- and `fitting` is known only when every candidate was tested. With `dry` (vanilla PvP) a city that passes also needs
-- the dry share round every start (min_dry, a second stage run only on the cities that pass the first). When none
-- reaches it within dry.tries second stages, the driest of those tested is taken: every start stays on land (pick.wet).
local function choose(surface, mgs, base, ex, sp, spots, dry)
  local list, random = candidates(base, sp, ex)
  local pick = {random = random, candidates = #list, tested = 0, spots = #spots, turn = 0, dx = 0, dy = 0,
                fit = false}
  local tries, best, best_share = 0, nil, nil
  for _, n in ipairs(shuffled(mgs.seed, copy(list))) do
    pick.tested = pick.tested + 1
    write(surface, mgs, apply(copy(base), ex, n))
    if solid_counts(surface, {spots})[1] == #spots then
      local share = dry and min_dry(surface, spots)
      if not dry or share >= T.dry.share then
        pick.city, pick.fit = n, true
        break
      end
      tries = tries + 1
      if best_share == nil or share > best_share then
        best, best_share = n, share
      end
      if tries >= T.dry.tries then
        break
      end
    end
  end
  if pick.tested == #list then
    pick.fitting = pick.fit and 1 or 0
  end
  if not pick.fit and best then
    pick.city, pick.fit, pick.wet = best, true, best_share
  end
  return pick
end

------------------------------------------------------------------------------------------------ Team Competition

local function team_surface(surface)
  if not (surface and surface.valid) or surface.name == "nauvis" or surface.planet then
    return nil
  end
  local mgs = surface.map_gen_settings
  local pen = mgs.property_expression_names or {}
  local points = mgs.starting_points or {}
  if pen[K.geo] == nil or #points < T.min_spots then
    return nil
  end
  return mgs, pen, points
end

function M.on_surface_created(event)
  local surface = game.get_surface(event.surface_index)
  local mgs, pen, points = team_surface(surface)
  if not mgs then
    return
  end
  local g, sp, ex = geography(pen)
  if not g then
    return
  end
  local clock = helpers.create_profiler()
  pen[K.distance] = cfg.spawn_distance.name
  local spots = {}
  for i, p in ipairs(points) do
    spots[i] = {x = p.x or p[1], y = p.y or p[2]}
  end
  local pick = choose(surface, mgs, pen, ex, sp, spots, false)
  if pick.fit then
    apply(pen, ex, pick.city)
  end
  write(surface, mgs, pen)
  if not pick.fit then
    pick.city = resolved(surface, sp)
  end
  pick.scale = tonumber(pen[K.scale])
  local rec = {surface = surface.index, source = SOURCE_TC, map = tonumber(pen[K.map]), scale = pick.scale,
               geo = tonumber(pen[K.geo]), city = pick.city, own_markers = true}
  root().surfaces[surface.index] = rec
  bandfix.attach(surface, rec)
  if markers_on() then
    markers.sync_surface(surface, rec)
  end
  announce(surface, g.map, sp, pick.city, pick.scale)
  log_pick(surface, SOURCE_TC, g, sp, pick, clock)
end

------------------------------------------------------------------------------------------------ vanilla PvP

-- The nearest multiple of teams.snap, half up: on [-snap / 2, snap / 2) it is 0, so centring twice moves nothing.
local function round_snap(v)
  return T.snap * floor(v / T.snap + HALF)
end

-- PvP's own snap: toward zero, to a multiple of teams.snap (create_spawn_positions).
local function pvp_snap(v)
  local q = v / T.snap
  if q > 0 then
    return T.snap * floor(q)
  end
  return T.snap * ceil(q) + 0
end

-- The vector that centres the spots on the origin, on PvP's grid.
local function centring(spots)
  local sx, sy = 0, 0
  for _, s in ipairs(spots) do
    sx, sy = sx + s.x, sy + s.y
  end
  return 0 - round_snap(sx / #spots), 0 - round_snap(sy / #spots)
end

-- A position of the round moved: by (sx, sy), then for a turn rotated around the origin by `deg`, snapped as PvP
-- snaps, and moved by (tx, ty), the turned layout's own centring.
local function moved(p, sx, sy, deg, tx, ty)
  local x, y = (p.x or p[1]) + sx, (p.y or p[2]) + sy
  if deg == 0 then
    return {x = x, y = y}
  end
  local a = rad(deg)
  local c, s = cos(a), sin(a)
  return {x = pvp_snap(x * c - y * s) + tx, y = pvp_snap(x * s + y * c) + ty}
end

-- The layout of the centred spots at turn `deg`, and its own centring.
local function turned(centred, deg)
  local out = {}
  for i, p in ipairs(centred) do
    out[i] = moved(p, 0, 0, deg, 0, 0)
  end
  local tx, ty = 0, 0
  if deg ~= 0 then
    tx, ty = centring(out)
    for _, p in ipairs(out) do
      p.x, p.y = p.x + tx, p.y + ty
    end
  end
  return out, tx, ty
end

-- PvP's layout's own rotation first, then the other turns by their distance from it: 10, 350, 20, 340 ... 180.
local function turn_order()
  local list = {0}
  for k = 1, floor(T.turns / 2) do
    list[#list + 1] = k * T.turn_degrees
    if k < T.turns - k then
      list[#list + 1] = (T.turns - k) * T.turn_degrees
    end
  end
  return list
end

-- A fixed city for vanilla PvP: its keys written once, every turn tested in one query. The first turn that puts
-- every start on land with the dry share round every start (the second stage on such turns only, at most dry.tries of
-- them), else the driest turn that puts every start on land (pick.wet), else the turn with the most starts on land.
local function choose_turn(surface, mgs, base, ex, sp, centred)
  local list = candidates(base, sp, ex)
  write(surface, mgs, apply(copy(base), ex, list[1]))
  local order = turn_order()
  local layouts = {}
  for i, deg in ipairs(order) do
    layouts[i] = turned(centred, deg)
  end
  local counts = solid_counts(surface, layouts)
  local best, chosen, wet, wet_share, tries = 1, nil, nil, nil, 0
  for i = 1, #order do
    if counts[i] > counts[best] then
      best = i
    end
    if counts[i] == #centred and tries < T.dry.tries then
      tries = tries + 1
      local share = min_dry(surface, layouts[i])
      if share >= T.dry.share then
        chosen = i
        break
      end
      if wet_share == nil or share > wet_share then
        wet, wet_share = i, share
      end
    end
  end
  local at = chosen or wet or best
  local _, tx, ty = turned(centred, order[at])
  return {random = false, candidates = 1, tested = 1, fitting = chosen and 1 or 0, spots = #centred, turn = order[at],
          tx = tx, ty = ty, city = list[1], fit = (chosen or wet) ~= nil, wet = not chosen and wet_share or nil}
end

local function same_points(a, b)
  if #a ~= #b then
    return false
  end
  for i = 1, #a do
    if (a[i].x or a[i][1]) ~= (b[i].x or b[i][1]) or (a[i].y or a[i][2]) ~= (b[i].y or b[i][2]) then
      return false
    end
  end
  return true
end

local function listen(round_start, handler)
  script.on_event(round_start, handler)
end

-- The same, true when it took. A stored id whose event is gone from this game (the mod or scenario that generated it
-- was removed, or another set of mods moved the ids) makes the registration throw, which would stop the save from
-- loading at all, so the throw is caught. Every peer runs the same mods, so every peer gets the same answer.
local function try_listen(round_start, handler)
  return (pcall(listen, round_start, handler))
end

local on_round_start

-- PvP's on_round_start id, stored and registered when the service meets PvP. A changed id (another set of mods)
-- moves the registration, so storage always names what is registered.
local function listen_round_start()
  local id = remote.call(P.interface, P.event, P.round_start)
  local t = root()
  if type(id) ~= "number" or id == t.round_start then
    return
  end
  if t.round_start then
    try_listen(t.round_start, nil)
  end
  t.round_start = id
  listen(id, on_round_start)
end

local function pvp_teams()
  if not remote.interfaces[P.interface] then
    return nil
  end
  local teams = remote.call(P.interface, P.teams)
  if type(teams) ~= "table" or #teams < T.min_spots then
    return nil
  end
  return teams
end

-- The round's team forces with a spawn on the surface, and their spawns.
local function team_spawns(surface, teams)
  local forces, spots = {}, {}
  for _, team in ipairs(teams) do
    local force = type(team) == "table" and team.name and game.forces[team.name]
    if force then
      local p = force.get_spawn_position(surface)
      forces[#forces + 1] = force
      spots[#spots + 1] = {x = p.x, y = p.y}
    end
  end
  return forces, spots
end

-- What PvP's settings hold now equals what the service's last pick wrote: nothing to do.
local function unchanged(rec, mgs, pen, sp)
  local last = rec and rec.last
  return last ~= nil and last.seed == mgs.seed and last.city == tostring(pen[sp.city]) and
    same_points(last.points, mgs.starting_points or {})
end

local function pvp_round(surface)
  local teams = pvp_teams()
  if not teams then
    return
  end
  local mgs = surface.map_gen_settings
  local pen = mgs.property_expression_names or {}
  if pen[K.geo] == nil or pen[K.distance] ~= cfg.spawn_distance.name then
    return
  end
  local g, sp, ex = geography(pen)
  local forces, spots = team_spawns(surface, teams)
  local t = root()
  if not g or #spots < T.min_spots or unchanged(t.surfaces[surface.index], mgs, pen, sp) then
    return
  end
  listen_round_start()
  local clock = helpers.create_profiler()
  local sx, sy = centring(spots)
  local centred = {}
  for i, p in ipairs(spots) do
    centred[i] = {x = p.x + sx, y = p.y + sy}
  end
  local pick
  local _, random = candidates(pen, sp, ex)
  if random then
    pick = choose(surface, mgs, pen, ex, sp, centred, true)
    pick.tx, pick.ty = 0, 0
  else
    pick = choose_turn(surface, mgs, pen, ex, sp, centred)
  end
  if pick.fit or not random then
    apply(pen, ex, pick.city)
  end
  local points = {}
  for i, p in ipairs(mgs.starting_points or {}) do
    points[i] = moved(p, sx, sy, pick.turn, pick.tx, pick.ty)
  end
  mgs.starting_points = points
  write(surface, mgs, pen)
  for i, force in ipairs(forces) do
    force.set_spawn_position(moved(spots[i], sx, sy, pick.turn, pick.tx, pick.ty), surface)
  end
  if not pick.fit and random then
    pick.city = resolved(surface, sp)
  end
  pick.scale, pick.dx, pick.dy = tonumber(pen[K.scale]), sx + pick.tx, sy + pick.ty
  local now = surface.map_gen_settings
  t.surfaces[surface.index] = {surface = surface.index, source = SOURCE_PVP, map = tonumber(pen[K.map]),
                               scale = pick.scale, geo = tonumber(pen[K.geo]), city = pick.city,
                               last = {seed = now.seed, city = tostring((now.property_expression_names or {})[sp.city]),
                                       points = now.starting_points or {}}}
  if type(storage.earth) == "table" then
    bandfix.attach(surface, storage.earth)
  end
  log_pick(surface, SOURCE_PVP, g, sp, pick, clock)
end

-- The start ore guarantee at every team start of the round (scripts/start_ore.lua's pass round the team's spawn), one
-- line per team. PvP has generated its starting area radius plus three chunks round every spawn by now (forced in
-- on_tick, so the band fix ran inside the call on each of them), which covers the pass's square, and its base is
-- built.
local function team_ore(surface)
  local teams = pvp_teams()
  if not teams then
    return
  end
  local forces, spots = team_spawns(surface, teams)
  for i, force in ipairs(forces) do
    local s = spots[i]
    local placed = start_ore.ensure_at(surface, s.x, s.y)
    log(table.concat({T.ore_tag, " surface=", surface.name, " index=", surface.index, " force=", force.name, " x=",
                      s.x, " y=", s.y, " placed=", #placed > 0 and table.concat(placed, ",") or "none"}))
  end
end

-- PvP raised on_round_start: every team start is generated and built. PvP's reveal area, charted round its old
-- centre, is charted round the origin too, then the start message and the markers for the round's city.
on_round_start = function()
  local surface = game.surfaces["nauvis"]
  local t = storage.teams
  local rec = surface and t and t.surfaces and t.surfaces[surface.index]
  if not (rec and rec.source == SOURCE_PVP and remote.interfaces[P.interface]) then
    return
  end
  local config = remote.call(P.interface, P.config) or {}
  if (config.game_config or {}).reveal_map_center then
    local radius = ((config.team_config or {}).average_team_displacement or 0) / 2 +
      T.snap * ceil(surface.get_starting_area_radius() / T.snap)
    local area = {{0 - radius, 0 - radius}, {radius - T.snap, radius - T.snap}}
    for _, force in pairs(game.forces) do
      force.chart(surface, area)
    end
  end
  team_ore(surface)
  local g, sp = geography(surface.map_gen_settings.property_expression_names or {})
  if g then
    announce(surface, g.map, sp, rec.city, rec.scale)
  end
  if markers_on() then
    markers.sync()
  end
end

------------------------------------------------------------------------------------------------ lifecycle

function M.on_init()
  root()
end

-- Registers PvP's round event from storage only (storage is read, never written), when the stored id is still an
-- event of this game.
function M.on_load()
  local t = storage.teams
  if type(t) == "table" and t.round_start then
    try_listen(t.round_start, on_round_start)
  end
end

-- A save made before 1.3.0 gets the storage, and a save that met PvP asks PvP for its round event again.
-- A stored round event whose PvP is gone (its interface missing after the mods changed) is unregistered and dropped.
function M.on_configuration_changed()
  local t = root()
  if not t.round_start then
    return
  end
  if remote.interfaces[P.interface] then
    listen_round_start()
  else
    try_listen(t.round_start, nil)
    t.round_start = nil
    log({"", cfg.identity.title, ": vanilla PvP is gone from this game, so its round event is no longer registered"})
  end
end

-- A cleared surface's chunks are gone. Nauvis under vanilla PvP gets the round's city. A team surface keeps its keys,
-- so its band-fix state is read again from them.
function M.on_surface_cleared(event)
  coastcover.forget(event.surface_index)
  local surface = game.get_surface(event.surface_index)
  if not (surface and surface.valid) then
    return
  end
  if surface.name == "nauvis" then
    pvp_round(surface)
    return
  end
  local t = storage.teams
  local rec = type(t) == "table" and t.surfaces and t.surfaces[surface.index]
  if rec and rec.source == SOURCE_TC then
    bandfix.attach(surface, rec)
  end
end

-- A deleted surface's index is reused: its record goes.
function M.on_surface_deleted(event)
  coastcover.forget(event.surface_index)
  local t = storage.teams
  if type(t) == "table" and t.surfaces and t.surfaces[event.surface_index] then
    t.surfaces[event.surface_index] = nil
    bandfix.detach()
  end
end

return M
