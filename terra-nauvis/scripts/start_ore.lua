-- The start ore guarantee (config.lua start_ore): once, from start.on_init on an
-- Earth or Map-type-only world, every starting ore gets a patch on the land the spawn reaches on foot
-- when that land holds too little of it. The game generates the starting area before on_init
-- runs, and bandfix.on_init has settled its coast, so the tiles and ore read here are
-- final. Beside RSO they are final too:
-- the `? rso-mod` dependency runs RSO's on_init, which places its starting ore, before this one, so a
-- start RSO served well gets nothing. RSO's own "Ore in starting area" off stands the pass down. Runs
-- once per world, so its cost (one tile query and one flood over the start square) never recurs.
-- From 1.3.0 the same pass serves every team start of a vanilla PvP round the city service set (scripts/teams.lua,
-- at PvP's on_round_start): the square, the flood and the patches stand round the team's spawn instead of the
-- origin (OX, OY below, 0 for the spawn, so the spawn's pass computes exactly what it did).
local cfg = require("prototypes.config")

local M = {}
local C = cfg.start_ore
local MSG = cfg.messages
local floor, sqrt, sin, cos, pi, max = math.floor, math.sqrt, math.sin, math.cos, math.pi, math.max

local G = C.grid
local CT = cfg.bandfix.chunk_tiles
local HALF = 1 / 2
local STEPS = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}}
local W = 2 * G + 1
-- The centre of the pass in world tiles: the origin for the spawn, a team's spawn for a team start.
local OX, OY = 0, 0

local function idx(x, y)
  if x < -G or x > G or y < -G or y > G then
    return nil
  end
  return (y + G) * W + (x + G) + 1
end

-- The tiles reached on foot from the spawn: a set of grid indices.
local function reached_land(surface)
  local water = {}
  for _, t in pairs(surface.find_tiles_filtered{area = {{OX - G, OY - G}, {OX + G + 1, OY + G + 1}},
                                                collision_mask = C.water_layer}) do
    local p = t.position
    local i = idx(p.x - OX, p.y - OY)
    if i then
      water[i] = true
    end
  end
  local reach = {}
  local sx, sy = 0, 0
  if water[idx(0, 0)] then
    -- A river can cross the spawn tile itself (London on Atlantic at scale 3): the flood starts where the player lands.
    local p = surface.find_non_colliding_position("character", {OX, OY}, C.seed_radius, 1)
    if not p then
      return reach
    end
    sx, sy = floor(p.x) - OX, floor(p.y) - OY
  end
  local i0 = idx(sx, sy)
  if not i0 or water[i0] then
    return reach
  end
  reach[i0] = true
  local qx, qy, head, tail = {sx}, {sy}, 1, 1
  while head <= tail do
    local x, y = qx[head], qy[head]
    head = head + 1
    for _, st in ipairs(STEPS) do
      local nx, ny = x + st[1], y + st[2]
      local j = idx(nx, ny)
      if j and not reach[j] and not water[j] then
        reach[j] = true
        tail = tail + 1
        qx[tail], qy[tail] = nx, ny
      end
    end
  end
  return reach
end

local function reached_amount(surface, reach, name)
  local sum = 0
  for _, e in pairs(surface.find_entities_filtered{position = {OX, OY}, radius = C.radius, name = name}) do
    local p = e.position
    local i = idx(floor(p.x) - OX, floor(p.y) - OY)
    if i and reach[i] then
      sum = sum + e.amount
    end
  end
  return sum
end

-- Whether every tile within `rr` of (cx, cy) is reached land.
local function disc_on_land(reach, cx, cy, rr)
  local r2 = rr * rr
  for dy = -rr, rr do
    for dx = -rr, rr do
      if dx * dx + dy * dy <= r2 then
        local i = idx(cx + dx, cy + dy)
        if not (i and reach[i]) then
          return false
        end
      end
    end
  end
  return true
end

-- The nearest centre for a disc of radius r, searched ring by ring from `turn` (a fraction of a turn).
local function find_spot(surface, reach, r, turn)
  local d = C.min_distance
  local d_max = C.radius - r - 1
  while d <= d_max do
    local n = max(C.min_ring_points, floor(2 * pi * d / C.arc_step))
    for k = 0, n - 1 do
      local a = 2 * pi * (turn + k / n)
      local cx, cy = floor(d * cos(a) + HALF), floor(d * sin(a) + HALF)
      local i = idx(cx, cy)
      if i and reach[i] and disc_on_land(reach, cx, cy, r + C.land_margin)
        and surface.count_entities_filtered{position = {OX + cx + HALF, OY + cy + HALF}, radius = r + C.ore_margin,
                                            type = C.resource_type, limit = 1} == 0 then
        return cx, cy
      end
    end
    d = d + C.ring_step
  end
  return nil
end

-- The patch: the disc find_spot proved, eaten back by the hotspot blob so its outline is as uneven as a
-- hotspot's bodies (config.lua start_ore.outline), with the amount spread over the tiles it keeps. The blob
-- counts from its own mean over the disc, so a patch keeps its size wherever it lands; a world that cannot
-- read the blob keeps the plain disc.
local function place(surface, name, cx, cy, r, amount)
  local O = C.outline
  local cells, n = {}, 0
  local r2 = r * r
  for dy = -r, r do
    for dx = -r, r do
      if dx * dx + dy * dy <= r2 then
        n = n + 1
        cells[n] = {x = OX + cx + dx + HALF, y = OY + cy + dy + HALF, q = (dx * dx + dy * dy) / r2}
      end
    end
  end
  local blob = surface.calculate_tile_properties({O.blob}, cells)[O.blob]
  local mean = 0
  for i = 1, blob and n or 0 do
    mean = mean + blob[i] / n
  end
  local kept, wsum = {}, 0
  for i, t in ipairs(cells) do
    if not blob or sqrt(t.q) < O.inner + O.gain * (blob[i] - mean) then
      t.w = 1 - t.q / 2
      wsum = wsum + t.w
      kept[#kept + 1] = t
    end
  end
  for _, t in ipairs(kept) do
    surface.create_entity{name = name, position = {t.x, t.y}, amount = max(1, floor(amount * t.w / wsum + HALF))}
  end
end

-- The pass round (OX, OY): every starting ore the land reached on foot lacks gets a patch. Returns the ores placed.
local function fill(surface)
  local placed = {}
  local rso_start = settings.global[C.rso_start]
  if rso_start and not rso_start.value then
    return placed
  end
  local controls = surface.map_gen_settings.autoplace_controls or {}
  local reach = reached_land(surface)
  for n, ore in ipairs(C.ores) do
    local c = controls[ore.resource] or {}
    if prototypes.entity[ore.resource] and (c.size or 1) > 0 then
      local target = ore.reference * (c.richness or 1)
      local have = reached_amount(surface, reach, ore.resource)
      if have < (ore.trigger or C.trigger) * target then
        local amount = floor(ore.top_up and (ore.top_up * target - have) or C.fill * target)
        local r = max(C.min_radius, floor(C.outline.grow * sqrt(amount / ore.density / pi) + HALF))
        local cx, cy
        while true do
          cx, cy = find_spot(surface, reach, r, (n - 1) / #C.ores)
          if cx or r <= C.min_radius then
            break
          end
          r = max(C.min_radius, floor(r * C.shrink))
        end
        if cx then
          place(surface, ore.resource, cx, cy, r, amount)
          placed[#placed + 1] = ore.resource
          log({MSG.section .. "." .. MSG.keys.start_ore, ore.resource, have, amount, OX + cx, OY + cy})
        else
          log({MSG.section .. "." .. MSG.keys.start_ore_none, ore.resource, have})
        end
      end
    end
  end
  return placed
end

function M.ensure(surface)
  -- on_init also runs when the mod joins a save again, and a played start area is not this pass's to add ore to.
  if game.tick > 0 then
    return
  end
  OX, OY = 0, 0
  fill(surface)
end

-- 1.3.0: the pass round a team start at world tile (x, y), any tick (scripts/teams.lua, after PvP's round start).
-- The chunks the square reads are generated first when PvP has not (PvP generates its starting area radius plus three
-- chunks round every spawn, so normally none). Returns the ores placed.
function M.ensure_at(surface, x, y)
  OX, OY = floor(x), floor(y)
  local reach_chunks = floor(G / CT) + 1
  local cx0, cy0 = floor(OX / CT), floor(OY / CT)
  local missing = false
  for chy = cy0 - reach_chunks, cy0 + reach_chunks do
    for chx = cx0 - reach_chunks, cx0 + reach_chunks do
      missing = missing or not surface.is_chunk_generated({chx, chy})
    end
  end
  if missing then
    surface.request_to_generate_chunks({OX, OY}, reach_chunks)
    surface.force_generate_chunk_requests()
  end
  local placed = fill(surface)
  OX, OY = 0, 0
  return placed
end

return M
