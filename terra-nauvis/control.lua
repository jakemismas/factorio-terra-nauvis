-- Control stage: event wiring only (ARCHITECTURE.md, "Control stage"). Throughout, the static
-- registration row allows only the events of ARCHITECTURE.md's event table ("Events"): never on_tick or
-- on_nth_tick, and no per-chunk event outside scripts/bandfix.lua. It wires the
-- guards: world detection and the Map type notice in on_init, the missing-name guard and the drift
-- line in on_configuration_changed, the withheld-preset warning in both, and the notice and the
-- stored warnings to each created player. It also wires the start (the resolved city, the
-- start message and the RSO warning; from ridges also the cliff "none" reset) after world detection,
-- and the D33 surface guard on every new surface and as a sweep in on_init and on_configuration_changed
-- (surfaces made inside an on_init raise no event). Destroyed Europe adds to the start the
-- zone warning (Destroyed Europe on without Alien Biomes), stored like the RSO warning for every created
-- player (design rule 25). For Exact coastlines, after world detection on_init records
-- the save's band-fix key, and on_init and on_load register scripts/bandfix.lua's on_chunk_generated
-- handler from that record only (a save without the key registers nothing, the one conditional
-- registration); its drift line joins on_configuration_changed. Then come the city
-- markers: drawn in on_init when their runtime-global setting is on, and drawn or removed when it
-- changes. bandfix.on_init runs before start.on_init because the start ore guarantee reads the tiles the
-- band fix writes. From 1.3.0 the team surfaces service (scripts/teams.lua) gives each PvP game surface a spawn city:
-- a new surface with team starting points after the surface guard, vanilla PvP's Nauvis when PvP clears it for a
-- round, and PvP's round event registered from storage in on_init and on_load. A deleted surface's record goes.
local guards = require("scripts.guards")
local start = require("scripts.start")
local bandfix = require("scripts.bandfix")
local markers = require("scripts.markers")
local teams = require("scripts.teams")

script.on_init(function()
  guards.on_init()
  bandfix.on_init()
  start.on_init()
  markers.on_init()
  guards.sweep_surfaces()
  teams.on_init()
end)

script.on_load(function()
  bandfix.on_load()
  teams.on_load()
end)

script.on_configuration_changed(function(data)
  guards.on_configuration_changed(data)
  bandfix.on_configuration_changed(data)
  guards.sweep_surfaces()
  teams.on_configuration_changed()
end)

script.on_event(defines.events.on_surface_created, function(event)
  guards.on_surface_created(event)
  teams.on_surface_created(event)
end)
script.on_event(defines.events.on_surface_cleared, teams.on_surface_cleared)
script.on_event(defines.events.on_surface_deleted, teams.on_surface_deleted)
script.on_event(defines.events.on_player_created, guards.on_player_created)
script.on_event(defines.events.on_runtime_mod_setting_changed, markers.on_setting_changed)
