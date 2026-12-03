-- Map-gen presets and the Map type fallbacks (ARCHITECTURE.md, "Preset redirects" and "Map type
-- entries"), built from config.lua.
--
-- Each Earth preset bakes every map-shaping value into basic_settings.property_expression_names, so
-- a save keeps its map for life whatever the startup settings say later: its map's elevation
-- entry, the start mask on the coarse land field, the coarse field itself, the numbers tn_map,
-- tn_scale, tn_geo and the map's city offset, and vanilla's three readers of the water slider at
-- their default-slider values, so the slider moves nothing on the preset (config.lua's
-- water_slider). From spawn-cities a version with a spawn record also bakes the distance redirect,
-- the map's city number and the spawn lake and bias keys, and its city offset names name the city
-- fold. From waterways a version that composes the waterways also sets the hook gate on and points
-- the ford key at its map's ford set for the save's scale, and every version of a map a toggle lists
-- bakes the toggle from its setting (the canals switch names a neutral body). A Map-type-only world
-- keeps the gate's prototype (off), so it has no fords (ARCHITECTURE.md, "Map type entries"). A
-- preset's geography version (its elevation entry, start mask, coarse field, city offset and tn_geo)
-- is chosen in one place, geography() below, so climate-tiles can give Alien Biomes worlds a cheaper
-- geography without touching base worlds.
--
-- A Map type pick sets only elevation, so every other per-save name a geography version's entry
-- reads gets a prototype-level fallback valued as that version's preset bakes it under the current
-- startup settings. Surface values beat prototype names: preset worlds and saves keep their own
-- values, and only a Map-type-only world follows the startup settings at every load. A frozen fallback
-- (config.lua) mirrors no setting: its constant body is registered, so no later version moves the worlds
-- that read it.
--
-- A preset is not defined while a mod of its withheld_with list is loaded: from europe-coast to
-- region-layer Alien Biomes' palms read elevation in the Entity program, so beside them a preset
-- would have carried its fine field there (ARCHITECTURE.md, "Programs and the firewall"). climate-tiles
-- ships the palm switch and empties the lists. Its fallbacks stay defined, so the map's Map type
-- entry still works there. Withholding reached new worlds only: scripts/guards.lua warned a preset
-- world that later loaded beside such a mod, and a save made before the switch keeps its palms on
-- its fine field for life (ARCHITECTURE.md, "Alien Biomes").
--
-- From climate-tiles each preset also redirects temperature, moisture and aux to the Earth climate,
-- the Alien Biomes variant when alien-biomes is loaded and the fallback otherwise (climate.lua), and
-- points the marsh keys at their bodies and each palm's probability and richness keys at its Earth
-- copy (trees.lua, built from the frozen Alien Biomes table on every load, so the name is never
-- dangling), which reads the palm constant where AB reads elevation and closes the palm leak
-- (ARCHITECTURE.md, "Programs and the firewall"), with or without Alien Biomes, so a
-- world that gains it later meets the switch too; with Alien Biomes it also points the 19 vanilla
-- tile keys at the shared bonus body and the exclusion key at its body, and data-final-fixes.lua
-- points a palm's keys at the neutral body when the installed palm differs from the table. Every
-- other AB key exists only with AB loaded (ARCHITECTURE.md, "Module map"); without AB the marsh grass
-- key gives grass-1 between the marsh pools instead.
--
-- From trees-forests each preset also bakes the great-forests gate from its setting (a toggle) and
-- points the multiplier key at the region layer's multiplier; with Alien Biomes it points the restored
-- vanilla trees', rocks', decals' and decoratives' keys at their bodies and each palm's probability key at
-- its second version (trees.lua).
--
-- From ridges each preset also bakes the ridges toggle from its setting and points the cliff properties
-- at the ridge bodies with the map's crest and openings keys; data-final-fixes.lua adds the ore keys,
-- whose wrappers read other mods' final ore autoplace. The water frequency slider's two vanilla readers
-- are the first water_slider constants. A Map-type-only world sets none of them, so it keeps
-- vanilla cliffs and ore (ARCHITECTURE.md, "Map type entries").
--
-- From resources-enemies each preset also bakes the hotspots toggle and, for a version with an
-- offshore stamp, its map's stamp key (the stamp body with hotspots on, the neutral zero body off;
-- also a Map type fallback, since the version's entry reads it), and sets the six base resources'
-- frequency (0.75 before 0.3.0, 1 from 0.3.0); data-final-fixes.lua points the ore, richness, enemy and
-- offshore-oil keys at its wrappers.
--
-- From edge-and-lakes each preset also bakes the inland lakes toggle (default off; toggle_values), which
-- a version with a lakes field reads its inland lakes through, and the toggle's key is that version's
-- Map type fallback, so a Map-type-only world follows the setting.
--
-- From destroyed-europe each preset also bakes the zone toggle, on only when its setting is on and
-- Alien Biomes is loaded (the toggle's `requires`); with Alien Biomes it points temperature at
-- the Alien Biomes temperature's next version, whose switch folds it to climate-tiles' first when the
-- toggle is off; and with the toggle on and the spawn city at random a version with a spawn record
-- bakes the map's random pool as the city number, so random never lands on a city the zone covers.
--
-- From coast-band-fix a preset also bakes the band-fix key, a name switch to tn_one, when the startup
-- setting Exact coastlines is on and its map passed all four flip checks (config.lua bandfix.maps,
-- design rule 9); otherwise the key is absent, which means off. No expression reads it: scripts/bandfix.lua
-- reads it from the save's own surface, so a world keeps it for life.
local cfg = require("prototypes.config")

local K = cfg.keys
local AB = mods["alien-biomes"] ~= nil

local function num(v)
  return string.format(cfg.number_format, v)
end

-- The geography version a map's preset names: its newest, a Map type version (map_type_of) aside.
local function geography(map_key)
  local g = cfg.geography[map_key]
  for i = #((g or {}).versions or {}), 1, -1 do
    if not g.versions[i].map_type_of then
      return g.versions[i]
    end
  end
  error("config.lua has no geography version for the preset map " .. map_key)
end

local scale = tonumber(settings.startup[cfg.settings.scale.name].value)
-- The hotspot amount is a percentage in the setting and a multiplier in the bodies.
local hotspot_amount = tonumber(settings.startup[cfg.settings.hotspot_amount.name].value) / cfg.hotspots.amount_percent
-- The regional scarcity level (resources.scarcity): the setting's value as a number.
local scarcity = cfg.resources.scarcity.levels[settings.startup[cfg.settings.regional_scarcity.name].value]
-- Lean ore (resources.lean, 1.2.0): the option, baked as 1 or 0.
local lean = settings.startup[cfg.settings[cfg.resources.lean.setting].name].value
local lean_value = lean and 1 or 0
if not scarcity then
  error("config.lua resources.scarcity.levels has no level for the setting's value")
end

-- The Moscow zone's level (config.lua moscow): the setting's value as the level's index, normal without Alien Biomes
-- (it needs it, as Destroyed Europe does).
-- A picklist setting's level index (levels of {value, index}); `what` names the levels in the error.
local function level_index(levels, setting_key, what)
  local value = settings.startup[cfg.settings[setting_key].name].value
  for _, level in ipairs(levels) do
    if level.value == value then
      return level.index
    end
  end
  error("config.lua " .. what .. " has no level for the setting's value")
end

local moscow = level_index(cfg.moscow.levels, cfg.moscow.setting, "moscow.levels")
if not mods[cfg.moscow.requires] then
  moscow = cfg.moscow.levels[1].index
end

-- The North snow level (climate.north_snow): the setting's value as the level's index.
local north_snow = level_index(cfg.climate.north_snow.levels, cfg.climate.north_snow.setting,
  "climate.north_snow.levels")

-- The per-save city number a spawn-city setting stands for: its value's position in the setting's
-- allowed values, less one, so random (the first) is 0 and the first city 1.
local function city_number(setting_key)
  local s = cfg.settings[setting_key]
  local value = settings.startup[s.name].value
  for i, v in ipairs(s.allowed_values) do
    if v == value then
      return i - 1
    end
  end
  error("the setting " .. s.name .. " holds " .. tostring(value) .. ", which config.lua does not list")
end

-- A version's city number: `city` when given (1.3.0: city_export below), else the setting's.
local function city_or_setting(sp, city)
  if city == nil then
    return city_number(sp.city_setting)
  end
  return city
end

-- The climate and tile keys every Earth preset sets (climate-tiles), the same on every map and version.
local function climate_names()
  local TL = cfg.tiles
  local variant = AB and cfg.climate.points.ab or cfg.climate.points.fallback
  local out = {
    temperature = variant.temperature,
    moisture = variant.moisture,
    aux = variant.aux,
    [TL.marsh.water_mud.key] = TL.marsh.water_mud.body2,
    [TL.marsh.water_shallow.key] = TL.marsh.water_shallow.body,
  }
  -- the biome size (config.lua climate.size): the spread's frequency sliders at 1 / factor
  for _, key in ipairs(cfg.climate.size.keys) do
    out[key] = 1 / cfg.climate.size.factor
  end
  -- The palm keys with Alien Biomes loaded or not: a world made without it that gains it later
  -- places its palms from the copies too, never from the fine field.
  for _, c in ipairs(TL.palm.copies) do
    out[c.key] = c.body
  end
  if AB then
    for _, t in ipairs(TL.vanilla.tiles) do
      out[TL.vanilla.keys[t]] = TL.vanilla.body
    end
    out[TL.exclude.key] = TL.exclude.body
  else
    out[TL.marsh.grass.key] = TL.marsh.grass.body
    out[TL.frozen.key] = TL.frozen.body3
  end
  return out
end

-- Koppen biomes (0.4.0): with the toggle on and Alien Biomes loaded, the preset points the
-- climate axis roles (temperature/moisture/aux) and the grain tile keys (tn_tile_t/m/a and the vegetation
-- tn_tile_tv) at the Koppen bodies, so the trees and decoratives, which read the roles, and the Alien Biomes
-- tiles, which read the grain tile keys, both follow the per-tile Koppen class. The composition
-- (climate.koppen.compose): temperature and its vegetation cap are the cold-north/spawn-aware bodies (the
-- Koppen snap lowered by the cold north's drop north of the snow line and warmed in the spawn clearing), and
-- moisture is the green-lifted snap for the oceanic belt; aux stays the plain snap. The composed temperature
-- reads the released cold-north drop by name, which a preset with a zone on redirects to the zone drop, so
-- the Chaos heat ground keeps its heat under High snow; the zone/corrupted tile look is a tile-score overlay
-- that wins inside its outline by max() regardless, and fades to the Koppen base at its edge. Merged into
-- baked() after grain_values and the zones, so the Koppen base reaches the tile keys (placed before them it
-- would be clobbered and inert on Alien Biomes grain maps). With the toggle off or without Alien Biomes
-- nothing here fires, so the v0.3.2 bodies stand.
local function koppen_names(names)
  local sw, SN = cfg.toggles.koppen, cfg.climate.koppen.snap.names
  if AB and names[sw.preset_key] == sw.on then
    local GK = cfg.climate.grain.keys
    local CM = cfg.climate.koppen.compose.names
    -- The axis roles (trees/decoratives, Entity program) read the plain snaps; the Alien Biomes ground tiles
    -- read the grain tile keys (data-final-fixes grain_scores rewrites temperature/moisture/aux to them), so
    -- the oceanic cool+green greenness lift and the cold-north/spawn drop+clear composition ride the Tile-only
    -- grain keys where the ground, the spawn clearing and the dirt-show need them, off the Entity program
    -- (noise budget: the roles stay byte-identical to the plain centroid snap). Trees follow the pure Koppen class.
    names.temperature, names.moisture, names.aux = SN.t, SN.m, SN.a
    names[GK.temperature], names[GK.moisture], names[GK.aux] = CM.t, CM.m, SN.a
    names[cfg.climate.grain.veg_key] = CM.tv
  end
end

-- The tree keys every Earth preset sets (trees-forests), the same on every map: the great-forests
-- multiplier key names the region layer's multiplier (the gate is a toggle); with Alien Biomes each
-- restored vanilla tree's, rock's, decal's and decorative's key names its Earth body, and each palm's
-- probability key its second version, the boost around climate-tiles' copy.
local function tree_names()
  local TR = cfg.trees
  local R = TR.restore
  local out = {[TR.boost.key] = cfg.regions.names.tree_mult, [TR.boost.lift] = TR.boost.lift_body}
  if AB then
    for _, n in pairs(R.trees) do
      out[n.p] = n.body
      out[n.r] = R.richness
    end
    for _, n in pairs(R.rocks) do
      out[n.key] = n.body
    end
    for _, key in pairs(R.decoratives) do
      out[key] = R.deco_body
    end
    for _, p in ipairs(TR.palm) do
      out[p.key] = p.next3 or p.next2
    end
    out[cfg.blue.no_blue.key] = cfg.neutral.one
    out[cfg.blue.plants2.key] = cfg.neutral.one
  end
  return out
end

-- The ridges: the two cliff properties point at the shared ridge bodies, which read
-- the map's crest and openings through the keys tn_crest and tn_openings (and the ore
-- clearance its crest band through tn_band), so ridges are the only cliffs on every Terra Nauvis
-- preset, ridges on or off (off: 0 cliffs). config.lua's ridges.preset says which cliff, crest and openings
-- bodies a new world takes; a save keeps the names it was made with. The highland keys name the map's band for
-- rocks and for tile scores and its openings. The three big vanilla rocks name their high bodies, through their
-- restored keys beside Alien Biomes and their probability keys without it; the rock key reaches Alien Biomes'
-- rocks, and without Alien Biomes
-- the ground key the stony tiles' hook (with it their tile keys name the lean, grain_values below).
local function ridge_values(map_key)
  local RN, RP = cfg.ridges.names, cfg.ridges.preset
  local crest, openings, band = RP.crest[map_key], RP.openings[map_key], RN.band[map_key]
  if not (crest and openings and band) then
    return {}
  end
  -- 0.3.0: the band, highland, passes and tile reach a new world takes (ridges.preset, the union of both range
  -- tables)
  local out = {[K.cliff_elevation] = RP.cliff_elevation, [K.cliffiness] = RN.cliffiness, [K.crest] = crest,
               [K.openings] = openings, [K.band] = (RP.band or RN.band)[map_key],
               [K.high] = RP.high[map_key], [K.passes] = RP.passes[map_key],
               [K.high_tile] = RP.high_tile[map_key]}
  for name, n in pairs(cfg.trees.restore.rocks) do
    if n.high then
      out[AB and n.key or ("entity:" .. name .. ":probability")] = n.high
    end
  end
  if AB then
    out[K.rock_lift] = RN.rock_lift_ab
  else
    out[K.ground] = RN.ground
  end
  return out
end

-- The offshore field stamp: a version's map-qualified stamp key
-- names the map's stamp body when the hotspots setting is on and the neutral zero body when it is off
-- (min(e, 0) leaves water unchanged), so the stamp follows the hotspots toggle.
local function stamp_values(map_key, v)
  local key, body = v.fields, cfg.fields.names[map_key]
  if not (key and body) then
    return {}
  end
  local on = settings.startup[cfg.settings[cfg.toggles.hotspots.setting].name].value
  return {[key] = on and body or cfg.neutral.zero}
end

-- Destroyed Europe: with Alien Biomes, temperature names the zone's lift (its
-- switch, the toggle baked above, folds it to climate-tiles' first temperature when off); with the toggle
-- on and the map's spawn city at random, a version's city number (its spawn record's) names the map's random
-- pool, which skips the cities the zone covers. `names` is the version's table so far.
local function destroyed_values(map_key, v, names)
  local D, sw = cfg.destroyed, cfg.toggles.destroyed_europe
  local out = {}
  if AB then
    out.temperature = D.names.temperature
  end
  local pool, sp = D.pools[map_key], v.spawn
  -- the random pool skips Destroyed Europe's cities: with the Moscow zone alone at chaos the Europe key is off
  local europe = names[cfg.moscow.europe.key] == nil or names[cfg.moscow.europe.key] == cfg.moscow.europe.on
  if sp and pool and names[sw.preset_key] == sw.on and europe and names[sp.city] == 0 then
    out[sp.city] = pool
  end
  -- The barrier (config.lua destroyed.barrier): a new world with the zone on names the next heat and class in place
  -- of the released ones, which every reader keeps reading by name. A world made before never holds these keys.
  if AB and names[sw.preset_key] == sw.on then
    -- 0.3.0: the next heat and class, and the next zone and outline over the released ones (destroyed.barrier.next,
    -- destroyed.outline.next), which reach and the rest read by name
    out[D.names.heat] = D.barrier.names.heat3
    out[D.chaos.names.class] = D.barrier.names.class3
    -- 0.3.1: the devastation field's heat, class, reach and open mask over the barrier's (destroyed.dev); the dead
    -- trees, the thinning and the exclusion read the reach and the mask by name
    out[D.names.heat] = D.dev.names.heat
    out[D.chaos.names.class] = D.dev.names.class
    out[D.barrier.names.reach] = D.dev.names.reach
    out[D.barrier.names.open] = D.dev.names.open
    -- 0.3.2: the next position and width (destroyed.dev.next), which every cut reads by name
    out[D.dev.names.dev] = D.dev.next.names.dev
    out[D.dev.names.width] = D.dev.next.names.width
    -- 0.3.2: the next class (grey rock in place of scorched red grass and dry dirt), and the cold north's drop with
    -- none in the heat ground (climate.north3.zone_drop), which neither reads the name it replaces
    out[D.chaos.names.class] = D.dev.next.names.class
    -- 0.4.0: advance the chaos class to class7 (dev.next.class2.name2), class6's superset -- it keeps class6's
    -- widened grey band, frayed black-ash and greyed snow-prone heat ground where reach > 0, and extends the grey
    -- rock across the dev > 0 zone fringe (reach <= 0) so the cold-Koppen edge leaves no frozen snow or marsh there.
    out[D.chaos.names.class] = D.dev.next.class2.name2
    -- 1.0.0: with Destroyed Europe's own outline on, the position that yields to every range (destroyed.dev.ranges),
    -- so a range inside the zone keeps its snow and grey rim; the Moscow zone alone keeps the next position
    if europe then
      out[D.dev.names.dev] = D.dev.ranges.name
    end
    out[cfg.climate.north3.names.drop] = cfg.climate.north3.zone_drop
    out[D.barrier.names.zone] = D.barrier.names.zone3
    out[D.outline.names.present] = D.outline.next.present
    out[D.outline.names.depth] = D.outline.next.depth
    -- Great forests in the zone stand as dead forests: the dead trees' copies read the first body by name.
    out[D.barrier.names.dead] = D.barrier.names.dead2
    -- 1.0.0: with Destroyed Europe's own outline on, the trees of a range the zone encloses follow the zone's own
    -- position (destroyed.dev.range_trees): no living tree stands there, and dead trees stand off the snow
    if europe then
      out[D.exclusion.range_open] = D.dev.range_trees.open
      out[D.barrier.names.dead] = D.dev.range_trees.dead
    end
    -- 1.1.0: with the Moscow zone at Chaos, the position that also yields to the north snow inside it and to the ranges
    -- it encloses, the class that lays grey rock between the snow fields it gives back and the open mask that holds the
    -- zone's plants there (moscow.keep.chaos), and the trees of the ground they give back follow the zone's own
    -- position
    if names[cfg.moscow.key] == cfg.moscow.chaos then
      out[D.dev.names.dev] = cfg.moscow.keep.chaos.name
      out[D.chaos.names.class] = cfg.moscow.keep.chaos.class
      out[D.barrier.names.open] = cfg.moscow.keep.chaos.open
      out[D.exclusion.range_open] = D.dev.range_trees.open
      out[D.barrier.names.dead] = D.dev.range_trees.dead
    end
    -- The exclusion (config.lua destroyed.exclusion): a palm's key names the masked body, the rest read the key.
    out[D.exclusion.key] = cfg.neutral.one
    for _, p in ipairs(D.exclusion.palms) do
      out[p.key] = p.next.body
    end
  end
  return out
end

-- The climate grain (config.lua climate.grain): with Alien Biomes, the listed maps' tile scores read the
-- grain's bodies through the keys, and the temperate bonus and exclusion their grain versions. A map not
-- listed keeps its keys as the plain fields, and its worlds keep their programs.
local function grain_values(map_key)
  local out = {}
  if AB and cfg.climate.grain.maps[map_key] then
    local C, TL = cfg.climate, cfg.tiles
    for field, key in pairs(C.grain.keys) do
      out[key] = C.points.grain[field]
    end
    out[C.grain.veg_key] = C.points.grain.veg
    -- The cold north's plain temperature, which reads the zone's by name, so destroyed_values' pick stands inside it.
    out.temperature = C.points.north
    out[TL.exclude.key] = TL.exclude.body_grain
    local fray = TL.vanilla.next.maps[map_key]
    for _, t in ipairs(TL.vanilla.tiles) do
      out[TL.vanilla.keys[t]] = fray and TL.vanilla.next.grain or TL.vanilla.body_grain
    end
    for _, t in ipairs(TL.vanilla.stony) do
      out[TL.vanilla.keys[t]] = fray and TL.vanilla.next.high or TL.vanilla.body_high
    end
    for i, name in ipairs(TL.noise_share.fields) do
      out[name] = TL.noise_share.fray2.fields[i]
    end
  end
  if AB and cfg.tiles.vanilla.mix.maps[map_key] then
    out[cfg.tiles.vanilla.mix.key] = cfg.tiles.vanilla.mix.amount
  end
  return out
end

-- The great forests' ground (config.lua trees.ground; 1.0.0): with the forests on beside Alien Biomes a new world
-- names the ground weight and the tree multiplier on it (their zone bodies when a Chaos zone is on, which leave the
-- zone's reach as it was), the forest's moisture over the climate's and its tile moisture over the grain's, and the
-- tree lift's second version. With the forests off, or
-- without Alien Biomes, it names none of them. It runs after the grain and before Blue corrupted, which wraps
-- whatever moisture it finds. Mutates `names`, the version's table so far.
local function forest_values(names)
  local FG, sw, de = cfg.trees.ground, cfg.toggles.great_forests, cfg.toggles.destroyed_europe
  if AB and names[sw.preset_key] == sw.on then
    local zone = names[de.preset_key] == de.on
    names[FG.key] = zone and FG.w_zone or FG.w
    names[cfg.trees.boost.key] = zone and FG.mult_zone or FG.mult
    names.moisture = FG.moisture
    local tile_key = cfg.climate.grain.keys.moisture
    if names[tile_key] ~= nil then
      names[tile_key] = FG.tile_moisture
    end
    names[cfg.trees.boost.lift] = FG.lift
  end
end

-- The six base resources at preset_frequency in the preset (from 0.3.0 vanilla's 1, before it 0.75), planet entries
-- left neutral (the game multiplies planet values by preset values, so a planet entry would scale the
-- preset's). A control another mod removed is left out.
local function controls()
  local out = {}
  for _, name in ipairs(cfg.resources.controls) do
    if data.raw["autoplace-control"] and data.raw["autoplace-control"][name] then
      out[name] = {frequency = cfg.resources.preset_frequency, size = 1, richness = 1}
    end
  end
  -- the biome size: Alien Biomes' hot and cold frequency, which its temperature spread averages (climate.size)
  for _, name in ipairs(cfg.climate.size.ab_controls) do
    if AB and data.raw["autoplace-control"] and data.raw["autoplace-control"][name] then
      out[name] = {frequency = 1 / cfg.climate.size.factor, size = 1, richness = 1}
    end
  end
  return out
end

-- Each toggle's per-save value on a map: its on or off body by the toggle's startup setting, for the
-- maps the toggle lists.
local function toggle_values(map_key)
  local out = {}
  for _, key in ipairs(cfg.toggle_order) do
    local t = cfg.toggles[key]
    for _, m in ipairs(t.maps) do
      if m == map_key then
        local value = settings.startup[cfg.settings[t.setting].name].value
        -- a toggle that requires a mod bakes off without it, whatever the setting says (destroyed-europe)
        if t.requires and not mods[t.requires] then
          value = false
        end
        out[t.preset_key] = value and t.on or t.off
      end
    end
  end
  return out
end

-- The band-fix key on a map's preset (coast-band-fix): set only when the setting is on, the map is
-- one the setting acts on and the scale is one it serves.
local function bandfix_names(map_key)
  local BF = cfg.bandfix
  local out = {}
  local served = false
  for _, s in ipairs(cfg.scales.exact_coast) do
    served = served or s == scale
  end
  if BF and served and settings.startup[cfg.settings[BF.setting].name].value then
    for _, m in ipairs(BF.maps) do
      if m == map_key then
        out[BF.key] = BF.on
      end
    end
  end
  return out
end

-- The Middle East's sand desert (config.lua climate.desert; 1.0.0): beside Alien Biomes, on a map whose tile scores
-- read the grain's keys, the tile temperature and tile aux keys each name their desert body, and the body's under
-- name what the key held; each vanilla tile key and the exclusion key that names a band body of tiles.lua names its
-- version with the sand weight. It runs after the grain, the zones and any step that names a tile key of its own, and
-- before Blue corrupted. A world made before holds none of these. Mutates `names`, the version's table so far.
local function desert_values(names)
  local DS = cfg.climate.desert
  local GK = cfg.climate.grain.keys
  if not (AB and DS and names[GK.temperature] ~= nil) then
    return
  end
  for field, c in pairs(DS.tile) do
    names[c.under] = names[GK[field]]
    names[GK[field]] = c.body
  end
  -- the band tests' bodies: each key that names one of tiles.lua's band bodies names its version with the sand weight
  local TL, B = cfg.tiles, DS.band
  local swaps = {[TL.vanilla.body_grain] = B.vanilla, [TL.vanilla.body_high] = B.vanilla_high,
                 [TL.vanilla.next.grain] = B.vanilla_next, [TL.vanilla.next.high] = B.vanilla_next_high,
                 [TL.exclude.body_grain] = B.exclude}
  local keys = {TL.exclude.key}
  for _, t in ipairs(TL.vanilla.tiles) do
    keys[#keys + 1] = TL.vanilla.keys[t]
  end
  for _, key in ipairs(keys) do
    if swaps[names[key]] then
      names[key] = swaps[names[key]]
    end
  end
end

-- Patagonia and the Monte as dry steppe (config.lua climate.steppe; 1.0.0): beside Alien Biomes, on a map the steppe
-- lists whose tile scores read the grain's keys, the tile moisture, tile aux and grass temperature keys each name
-- their steppe body, the living trees' multiplier its tree body, and each body's under name what the key held. It
-- runs after the desert and the great forests, before Blue corrupted. A world made before holds none of these.
-- Mutates `names`, the version's table so far.
local function steppe_values(map_key, names)
  local SP = cfg.climate.steppe
  local G = cfg.climate.grain
  if not (AB and SP and SP.maps[map_key] and names[G.keys.moisture] ~= nil) then
    return
  end
  local keys = {moisture = G.keys.moisture, aux = G.keys.aux, veg = G.veg_key}
  for field, c in pairs(SP.tile) do
    names[c.under] = names[keys[field]]
    names[keys[field]] = c.body
  end
  local tree_key = cfg.trees.boost.key
  if names[tree_key] ~= nil then
    names[SP.trees.under] = names[tree_key]
    names[tree_key] = SP.trees.body
  end
end

-- Blue corrupted UK (config.lua blue): with the toggle on, each climate field and palm key names its zone
-- body and its under name what it held, and the list hook's keep body names the zone's. It runs after every other
-- step, so it wraps Destroyed Europe's temperature and palms when both are on. A world made before holds none of these.
local function blue_values(names)
  local B, sw = cfg.blue, cfg.toggles.blue_corrupted
  local out = {}
  if AB and names[sw.preset_key] == sw.on then
    for field, c in pairs(B.climate) do
      out[c.under] = names[field]
      out[field] = c.body
    end
    for _, p in ipairs(B.palms) do
      out[p.under] = names[p.key]
      out[p.key] = p.body
    end
    out[cfg.tiles.scan.body] = B.names.keep
    -- 0.3.1: the next outline's depth (blue.outline.next), the United Kingdom alone, as the union with the Moscow zone
    -- (moscow.corrupt.union), each behind its key; the class with the snow join, and the north rim's keep
    out[B.outline.names.depth] = cfg.moscow.corrupt.union
    out[B.names.class] = cfg.moscow.snow.class
    out[cfg.moscow.snow.north_keep] = cfg.moscow.snow.rim_keep
    -- 1.1.0: with the Moscow zone at Corrupted, the class that leaves the world's snow and the enclosed ranges' grey
    -- rim inside its outline (moscow.keep.corrupted)
    if names[cfg.moscow.key] == cfg.moscow.corrupted then
      out[B.names.class] = cfg.moscow.keep.corrupted.class
    end
  end
  return out
end

-- The second tables' re-points, which every new world bakes: the second hotspot table's bodies and the second region
-- table's forest and marsh aggregates, each under the first table's name.
local function second_tables(map_key)
  local out = {}
  for _, points in ipairs({cfg.hotspots_v2.points, cfg.regions_v2.points, cfg.hotspots_v3.points,
                           cfg.hotspots_v4.points}) do
    for k, value in pairs(points) do
      out[k] = value
    end
  end
  -- 1.2.0: lean ore (hotspots_v5) over the fourth set when the option is on
  if lean then
    for k, value in pairs(cfg.hotspots_v5.points) do
      out[k] = value
    end
  end
  -- 1.0.0: the river deltas (config.lua regions_v3), on the maps that hold them: the third marsh aggregate over the
  -- second, and the pools' and shallows' next bodies, each under the name every consumer reads.
  if cfg.regions_v3.maps[map_key] then
    for k, value in pairs(cfg.regions_v3.points) do
      out[k] = value
    end
  end
  return out
end

-- 0.3.1: the Moscow zone (config.lua moscow), after the toggles: its level, whether each zone's own outline is on, and
-- the zone's machinery switched on for it: chaos runs Destroyed Europe's, corrupted Blue corrupted's.
local function moscow_values(names)
  local MZ, TG = cfg.moscow, cfg.toggles
  local de, bl = TG.destroyed_europe, TG.blue_corrupted
  names[K.moscow] = moscow
  names[MZ.europe.key] = names[de.preset_key] == de.on and MZ.europe.on or MZ.europe.off
  names[MZ.uk.key] = names[bl.preset_key] == bl.on and MZ.uk.on or MZ.uk.off
  if moscow == MZ.chaos and names[de.preset_key] ~= nil then
    names[de.preset_key] = de.on
  end
  if moscow == MZ.corrupted and names[bl.preset_key] ~= nil then
    names[bl.preset_key] = bl.on
  end
end

-- The property_expression_names one geography version's preset bakes under the current startup
-- settings (tools/tnconfig.py baked_names mirrors it). A version with a spawn record also bakes the
-- distance redirect (vanilla's starting ore and enemy-free start follow the spawn through it),
-- the map's city number and the spawn lake and bias the start mask reads. From climate-tiles every
-- version also bakes the climate and tile keys (climate_names), from trees-forests the tree keys
-- after them (tree_names: a palm's probability key names its second version), and from ridges the
-- cliff properties and the map's ridge keys (ridge_values), from resources-enemies a version with
-- an offshore stamp its stamp key (stamp_values), from destroyed-europe the Alien Biomes temperature's
-- next version and, with the zone on and the city at random, the map's random pool (destroyed_values),
-- and from coast-band-fix the band-fix key where the setting acts on the map (bandfix_names). `city`, when given, is
-- the city number baked in place of the setting's (1.3.0: city_export below).
local function baked(map_key, v, city)
  -- The record that serves the save's scale: the version, or its extension past a released version's list. A record's
  -- name lists run in the order of its own scales. An older version a new world never names still reads through here
  -- for the fallback check below: past its list it takes its last set, as its frozen entry does.
  local function position(rec)
    for pos, s in ipairs(rec.scales or cfg.scales.released) do
      if s == scale then
        return pos
      end
    end
  end
  local X = cfg.scale_extensions[map_key]
  local rec = (X and X.geo_id == v.geo_id and not position(v)) and X or v
  local names = {
    [K.elevation] = rec.entry,
    [K.start_mask] = v.start_mask,
    [K.land_coarse] = v.land_coarse,
    [K.map] = cfg.maps[map_key].id,
    [K.scale] = scale,
    [K.hotspot_amount] = hotspot_amount,
    [K.scarcity] = scarcity,
    [K.lean] = lean_value,
    [K.north_snow] = north_snow,
    [K.geo] = v.geo_id,
    [v.cx] = v.city_offset[1],
    [v.cy] = v.city_offset[2],
  }
  for _, w in ipairs(cfg.water_slider) do
    names[w.key] = w.value
  end
  local sp = v.spawn
  if sp then
    -- 1.3.0: the distance to the nearest starting point (config.lua spawn_distance) over the spawn record's body
    names[K.distance] = cfg.spawn_distance.name
    names[sp.city] = city_or_setting(sp, city)
    names[K.spawn_lake] = sp.spawn_lake
    names[K.spawn_bias] = sp.spawn_bias
  end
  local ww = rec.waterways
  if ww then
    names[K.on] = cfg.hooks.gate_on
    names[K.fords] = ww.fords[position(rec) or #(rec.scales or cfg.scales.released)]
  end
  for k, value in pairs(toggle_values(map_key)) do
    names[k] = value
  end
  moscow_values(names)
  for k, value in pairs(climate_names()) do
    names[k] = value
  end
  for k, value in pairs(tree_names()) do
    names[k] = value
  end
  for k, value in pairs(ridge_values(map_key)) do
    names[k] = value
  end
  for k, value in pairs(stamp_values(map_key, v)) do
    names[k] = value
  end
  for k, value in pairs(destroyed_values(map_key, v, names)) do
    names[k] = value
  end
  for k, value in pairs(grain_values(map_key)) do
    names[k] = value
  end
  forest_values(names)
  for k, value in pairs(bandfix_names(map_key)) do
    names[k] = value
  end
  desert_values(names)
  steppe_values(map_key, names)
  for k, value in pairs(blue_values(names)) do
    names[k] = value
  end
  -- Koppen biomes (0.4.0): after the climate, grain and zone keys, so the centroid snap reaches
  -- the axis roles and the grain tile keys. Mutates names in place; off or without Alien Biomes it is a no-op.
  koppen_names(names)
  -- The second hotspot table and the second region table: every new world reads them through the first tables'
  -- names.
  for k, value in pairs(second_tables(map_key)) do
    names[k] = value
  end
  return names
end

-- The next spawn folds (config.lua spawn_next): a new world whose city number is past the cities the version's
-- released folds serve names the next folds over them, as the city offset under the version's own cx and cy and its
-- map's frame, the spawn lake under the key and the name the entry reads, and the starting-ore bias under its key. Any
-- other world, random included, bakes what 0.3.0 baked. Not part of baked(): a Map type fallback stays the released
-- fold.
local function spawn_next_values(map_key, v, names)
  local nx = cfg.spawn_next and cfg.spawn_next.versions[v.geo_id]
  local sp = v.spawn
  local out = {}
  if nx and sp and type(names[sp.city]) == "number" and names[sp.city] > nx.served then
    local fr = cfg.frames[map_key]
    out[v.cx], out[v.cy] = nx.city_offset[1], nx.city_offset[2]
    if fr then
      out[fr.cx], out[fr.cy] = nx.city_offset[1], nx.city_offset[2]
    end
    out[K.spawn_lake], out[sp.spawn_lake] = nx.spawn_lake, nx.spawn_lake
    out[K.spawn_bias] = nx.spawn_bias
  end
  return out
end

-- The next geo body (config.lua coast.next): past its above_scale a new world names it over the version's own. Not part
-- of baked(): no Map type fallback reads a geo body. A version with an overlay body (coast.overlay, 0.3.2) names that
-- one instead past the overlay's above_scale.
local function geo_next_values(v)
  local ov = cfg.coast.overlay and cfg.coast.overlay.versions[v.geo_id]
  if ov and scale > ov.above_scale then
    return {[v.geo] = ov.body}
  end
  local nx = cfg.coast.next and cfg.coast.next.versions[v.geo_id]
  if nx and scale > nx.above_scale then
    return {[v.geo] = nx.body}
  end
  return {}
end

-- A Map type version of the preset's version (config.lua geography, map_type_of): past its above_scale the preset
-- names its entry for elevation, so a preset world and a Map-type-only world read one entry, and its ford set for the
-- save's scale under the ford key. Not part of baked(): the version's own fallbacks stay its base's.
local function map_type_values(map_key, v)
  for _, o in ipairs(cfg.geography[map_key].versions) do
    if o.map_type_of and o.map_type_of.geo_id == v.geo_id then
      -- Name the registered Map type entry for elevation at EVERY scale, not only past
      -- above_scale, so the preset's baked elevation matches the dropdown's Map type entry and picking
      -- the preset sets the Map type (one-click). Below above_scale the entry folds to the base
      -- version's composition. The ford set stays scale-gated exactly as before.
      local out = {[K.elevation] = o.entry}
      if scale > o.map_type_of.above_scale then
        for pos, s in ipairs(o.scales or cfg.scales.released) do
          if s == scale and o.waterways then
            out[K.fords] = o.waterways.fords[pos]
          end
        end
      end
      return out
    end
  end
  return {}
end

local function withheld(p)
  for _, m in ipairs(p.withheld_with or {}) do
    if mods[m] then
      return true
    end
  end
  return false
end

local presets = data.raw["map-gen-presets"]["default"]

-- Copies every pair of `extra` into `names`, extra's value winning.
local function merge_into(names, extra)
  for k, value in pairs(extra) do
    names[k] = value
  end
end

for _, key in ipairs(cfg.preset_order) do
  local p = cfg.presets[key]
  if not withheld(p) then
    local v = geography(p.map)
    local names = baked(p.map, v)
    merge_into(names, spawn_next_values(p.map, v, names))
    merge_into(names, geo_next_values(v))
    merge_into(names, map_type_values(p.map, v))
    presets[p.name] = {
      order = p.order,
      basic_settings = {property_expression_names = names, autoplace_controls = controls()},
    }
  end
end

-- 1.3.0 (issue 53): the keys a preset's spawn city changes (config.lua teams), for scripts/teams.lua, which writes a
-- chosen city over a team game surface's own keys. Per geography version with a spawn record that a preset can name
-- (a Map type version, map_type_of, is never a world's tn_geo) and per city number, the version's names are baked
-- with that city number as the setting would set it, by baked() and spawn_next_values(), the calls the presets above
-- make, and every key whose value differs between two cities (presence included) is exported with each city's
-- value, and a key a city's preset leaves out is absent from that city's values. Where Destroyed Europe's random pool
-- exists for the map, `pool` names it and lists the cities it picks from, as spawn.lua's pool_body builds it: the
-- served cities outside the zone.
local zone_cities = require("prototypes.tables.destroyed").zone_cities

local function pool_of(map_key, v, setting)
  local name = cfg.destroyed and cfg.destroyed.pools[map_key]
  if not name then
    return nil
  end
  local nx = cfg.spawn_next and cfg.spawn_next.versions[v.geo_id]
  local served = nx and nx.served or #setting.allowed_values - 1
  local inside = {}
  for _, value in ipairs(zone_cities[map_key] or {}) do
    inside[value] = true
  end
  local list = {}
  for i, value in ipairs(setting.allowed_values) do
    if i > 1 and i - 1 <= served and not inside[value] then
      list[#list + 1] = i - 1
    end
  end
  return {name = name, cities = list}
end

local function city_export(map_key, v)
  local setting = cfg.settings[v.spawn.city_setting]
  local count = #setting.allowed_values - 1
  local at = {}
  for n = 0, count do
    local names = baked(map_key, v, n)
    merge_into(names, spawn_next_values(map_key, v, names))
    at[n] = names
  end
  local varying = {}
  for n = 0, count do
    for _, pair in ipairs({{at[n], at[1]}, {at[1], at[n]}}) do
      for k, value in pairs(pair[1]) do
        if pair[2][k] ~= value then
          varying[k] = true
        end
      end
    end
  end
  local keys = {}
  for k in pairs(varying) do
    keys[#keys + 1] = k
  end
  table.sort(keys)
  local cities = {}
  for n = 1, count do
    local values = {}
    for _, k in ipairs(keys) do
      values[k] = at[n][k]
    end
    cities[tostring(n)] = values
  end
  return {map = map_key, count = count, keys = keys, cities = cities, pool = pool_of(map_key, v, setting)}
end

local function export_all()
  local out = {}
  for _, key in ipairs(cfg.map_order) do
    local g = cfg.geography[key]
    for _, v in ipairs(g and g.versions or {}) do
      if v.spawn and not v.map_type_of then
        out[tostring(v.geo_id)] = city_export(key, v)
      end
    end
  end
  return out
end
data:extend({{type = "mod-data", name = cfg.teams.mod_data, data = {geographies = export_all()}}})

-- A fallback's body: a number's text, or the name of the expression that folds it.
local function fallback_body(value)
  return type(value) == "number" and num(value) or value
end

-- The map's frame (config.lua frames): its city offset names, which no preset bakes, hold the city fold, as the
-- frame's dropped version baked them.
local function frame_fallbacks(key, fallbacks, seen)
  local fr = cfg.frames[key]
  for i, f in ipairs(fr and fr.fallbacks or {}) do
    local value = fr.city_offset[i]
    if f.name ~= (i == 1 and fr.cx or fr.cy) or seen[f.name] ~= nil then
      error("the frame fallback " .. f.name .. " of " .. key .. " must be the frame's cx then cy, defined once")
    end
    seen[f.name] = value
    fallbacks[#fallbacks + 1] = {type = "noise-expression", name = f.name, expression = fallback_body(value)}
  end
end

-- The fallbacks of every geography version: one prototype per name, valued as every version that
-- reads it bakes it (a number, or the name of the expression that folds it).
local fallbacks, seen = {}, {}
for _, key in ipairs(cfg.map_order) do
  local g = cfg.geography[key]
  for _, v in ipairs(g and g.versions or {}) do
    local names = baked(key, v)
    -- A city past the released folds' cities (config.lua spawn_next) falls back to random on a Map-type-only world,
    -- which reads the released folds through its frozen fallbacks.
    local nx = cfg.spawn_next and cfg.spawn_next.versions[v.geo_id]
    if nx and v.spawn and type(names[v.spawn.city]) == "number" and names[v.spawn.city] > nx.served then
      names[v.spawn.city] = 0
    end
    for _, f in ipairs(v.fallbacks) do
      local value = names[f.name]
      if value == nil then
        error("the Map type fallback " .. f.name .. " of " .. v.entry .. " has no value in its version's preset")
      end
      if seen[f.name] == nil then
        seen[f.name] = value
        fallbacks[#fallbacks + 1] = {type = "noise-expression", name = f.name, expression = fallback_body(value)}
      elseif seen[f.name] ~= value then
        error("the Map type fallback " .. f.name .. " differs between versions or maps: one fallback holds one value")
      end
    end
  end
  frame_fallbacks(key, fallbacks, seen)
end
data:extend(fallbacks)
