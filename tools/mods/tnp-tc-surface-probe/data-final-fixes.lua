-- Team Competition 2.3.6 data-final-fixes.lua, the part that matters here: with Space Age it plays on a copy of
-- the Nauvis planet ("tc_nauvis"). This probe makes the same copy under another name and loads after
-- terra-nauvis, as Team Competition does (its dependency chain puts it in a later tier).
if mods["space-age"] then
  local nauvis = table.deepcopy(data.raw.planet.nauvis)
  nauvis.name = "tcx_nauvis"
  nauvis.orientation = 0.25
  data:extend({nauvis})
end
