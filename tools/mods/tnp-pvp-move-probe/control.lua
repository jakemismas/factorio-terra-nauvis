-- Tests the hook a PvP fix would use: vanilla PvP writes starting_points and calls surface.clear() at round
-- start, then generates each team's start area from force.get_spawn_position over the next ticks. This probe
-- moves every team MOVE_X tiles east in on_surface_cleared and checks whether PvP then built and cleared the
-- start areas at the moved spawns.
require("__base__/script/pvp/control.lua")
local handler = require("event_handler")

local START_TICK = 3
local READ_TICK = 40
local MOVE_X = 4096
local result = {events = {}}

local function chunk_of(p)
  return {x = math.floor(p.x / 32), y = math.floor(p.y / 32)}
end

local probe = {}
probe.events = {
  [defines.events.on_surface_cleared] = function(event)
    local surface = game.get_surface(event.surface_index)
    if not (surface and surface.name == "nauvis" and storage.pvp and storage.pvp.config) then return end
    local rec = {tick = game.tick, teams = {}}
    local points = {}
    for _, team in ipairs(storage.pvp.config.teams) do
      local force = game.forces[team.name]
      if force then
        local old = force.get_spawn_position(surface)
        local new = {x = old.x + MOVE_X, y = old.y}
        rec.teams[#rec.teams + 1] = {name = team.name, old = old, new = new,
                                     old_chunk_generated = surface.is_chunk_generated(chunk_of(old))}
        force.set_spawn_position(new, surface)
        points[#points + 1] = new
      end
    end
    local mgs = surface.map_gen_settings
    mgs.starting_points = points
    surface.map_gen_settings = mgs
    result.events[#result.events + 1] = rec
  end,
  [defines.events.on_tick] = function(event)
    local surface = game.surfaces.nauvis
    if event.tick == START_TICK then
      if not game.surfaces["Lobby"] then
        local lobby = game.create_surface("Lobby", {width = 1, height = 1})
        lobby.set_tiles({{name = "out-of-map", position = {1, 1}}})
        game.forces.player.set_surface_hidden(lobby, true)
        game.forces.neutral.set_surface_hidden(lobby, true)
      end
      result.start_tick = game.tick
      start_round()
    elseif event.tick == READ_TICK then
      result.setup_finished = storage.pvp.setup_finished
      result.starting_points_now = surface.map_gen_settings.starting_points
      result.teams = {}
      local r = (math.ceil(surface.get_starting_area_radius() / 32) + 1) * 32
      for _, rec in ipairs((result.events[1] or {}).teams or {}) do
        local force = game.forces[rec.name]
        local at = force.get_spawn_position(surface)
        local function side(p)
          local tile = surface.get_tile(p.x, p.y)
          return {
            chunk_generated = surface.is_chunk_generated(chunk_of(p)),
            tile = tile.valid and tile.name or "invalid",
            enemies_in_start = surface.count_entities_filtered{position = p, radius = r, force = "enemy"},
            pvp_concrete = surface.count_tiles_filtered{position = p, radius = 16, name = "refined-hazard-concrete-left"},
          }
        end
        result.teams[#result.teams + 1] = {name = rec.name, spawn_now = at, old = side(rec.old), new = side(rec.new)}
      end
      helpers.write_file("tnp-pvp-move-probe.json", helpers.table_to_json(result))
    end
  end,
}
handler.add_lib(probe)
