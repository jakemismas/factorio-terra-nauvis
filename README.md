![Terra Nauvis: Earth Maps. The title on one line over a dimmed in-game view of the Alps with snow, a river and forest, beside a small render of Europe and the Mediterranean from the mod's Atlantic map.](docs/images/banner.png)

![The whole Atlantic map: the Americas, Europe, Africa, Asia and Australia in a deep ocean, with snow in the far north and white mountain ranges](docs/images/world-atlantic.jpg)

*The whole Atlantic map: scale 6, seed 1000, Alien Biomes, default settings (Destroyed Europe and Blue corrupted
UK off).*

Terra Nauvis is a Factorio 2.1 mod that turns Nauvis into Earth: three maps (Europe, the Old World, the Atlantic)
with real coastlines, rivers, mountain ranges and ore fields, eight sizes, and a real starting city. Version 1.3.0
needs Factorio 2.1.24 or newer and runs on the base game. Alien Biomes is optional.

## Under the hood

The land is drawn by noise expressions, the game's own map generation language, so the new-game preview shows
the real map and nothing runs per tick. Each coastline is a sum of small tent functions fitted to a reference
raster (8,258 terms for Europe, 10,400 for the Atlantic, 9,360 for the Old World at scales 1 to 6), written as Lua
by [tools/build_geo.py](tools/build_geo.py). [tests/frozen.json](tests/frozen.json) holds a hash of every named
expression (2,361 records) and the release build refuses a changed one ([tools/tnfrozen.py](tools/tnfrozen.py)),
so a world keeps its terrain through every update. On the base game the tile program is about 10 to 15 times as
complex as vanilla's, the entity program 2 to 3.5 times ([tests/budgets.json](tests/budgets.json)). The one
per-chunk handler, [scripts/bandfix.lua](terra-nauvis/scripts/bandfix.lua), holds coast tiles to the source
raster. Tests run the real game headless, and a Lua interpreter in Python ([tools/tnlua.py](tools/tnlua.py)) runs
the data stage for checks that need no world. [ARCHITECTURE.md](ARCHITECTURE.md) has the rest.

## Install

1. Download `terra-nauvis_1.3.0.zip` from the
   [Releases page](https://github.com/jakemismas/factorio-terra-nauvis/releases).
2. Put the zip in your mods folder without unzipping it:
   - Windows: `%APPDATA%\Factorio\mods`
   - Linux: `~/.factorio/mods`
   - macOS: `~/Library/Application Support/factorio/mods`
3. Optional: install Alien Biomes from the mod portal for more ground types and the three zone settings.

In multiplayer every player needs the same Terra Nauvis zip.

## Create a world

1. Optional: Main menu > Settings > Mod settings > Startup. Set the map scale, spawn city and any option below.
   The defaults give a normal Earth.
2. New game > pick a Terra Nauvis preset (Europe, Old World or Atlantic) at the top of the screen.
3. Check the preview and play.

Settings are read once, when the world is created, so a change affects only later worlds. A mod update never
changes an existing world.

## Multiplayer and PvP

Co-op is as before: all players share one world and its spawn city. Since 1.3.0 the base game's PvP scenario and
Team Competition play on the Earth map too. As at a single-player spawn, each team start gets the base game's
starting ore patches and enemy-free area, and ore hotspots near it start small. In PvP, a start whose nearby land
holds too little of a starting ore also gets a patch of it.

### PvP

Each PvP round on a world made from a Terra Nauvis preset centres on a spawn city whose land holds every team
start, at the distances PvP sets between teams. With spawn city Random the round's map seed picks among the cities
that fit, so the same seed gives the same city. A PvP save made before 1.3.0 keeps its rounds as they were.

![Three maps from PvP round seed 1004 on the Atlantic map at scale 6: with 2 and 4 teams the round centres on Fort Liard in Canada with every team start 448 tiles out on land, and with 8 teams it moves to Delhi with the starts 679 to 704 tiles out](docs/images/pvp-teams.jpg)

- Spectators still start at the centre PvP picked, which can be far from the teams.
- Keep **Team area moat** on (the default): it gives every team water at its start.
- **Duplicate starting entities** (off by default) copies the first team's start area, its water, ore, trees and
  rocks, to the others.
- A fixed spawn city turns PvP's layout around the city, 10 degrees at a time, until every team start is on land.
  The turned layout sits on PvP's 32-tile grid again, so team distances can change by up to about 32 tiles.
- When nothing fits, the round keeps the turn with the most starts on land (fixed city) or the seed's own city
  (Random) and prints one line naming what to change: a shorter **Distance between teams**, fewer teams, or spawn
  city Random. Europe at map scale 1, for one, has no city for 4 or 8 teams at the default distance (2 teams fit):
  use a larger map scale or a shorter distance.
- City markers and the spawn city message follow each round's city.

### Team Competition

Team Competition's own game surface is now the Earth map, its ring of team bases around a spawn city whose land
holds every base, picked by the match's map seed among the cities that fit. Keep spawn city on Random: a fixed
city is used as it is, and if the ring does not fit there, a base can stand at sea and the match prints one line
naming what to change (**Spawn Distance** or **How many teams**). Turn RSO off, as Team Competition does not run
with it. Its base builder then replaces the ore near each base with its own.

The table counts, by Spawn Distance and number of teams, the cities whose land holds every base of the ring (its
rounded layout) at map scale 6, seed 1000. A city counts when each base and the points 64 tiles north, south,
east and west of it are land. Spawn Distance is 2,400 by default, 320 with Start from center. None: no city
fits, so the match keeps its own city and prints the line.

| Map | Teams | 320 | 1,200 | 2,400 | 4,800 |
|---|---|---|---|---|---|
| Europe, 40 cities | 2 | 19 | 21 | 13 | 3 |
|  | 4 | 12 | 5 | 2 | none |
|  | 8 | 6 | 1 | 1 | none |
| Atlantic, 52 cities | 2 | 45 | 37 | 25 | 17 |
|  | 4 | 44 | 26 | 12 | 5 |
|  | 8 | 42 | 20 | 6 | 2 |
| Old World, 33 cities | 2 | 25 | 23 | 17 | 14 |
|  | 4 | 22 | 15 | 9 | 5 |
|  | 8 | 18 | 12 | 5 | 1 |

![A world map and a Europe map with every spawn city as a dot shaded by the most Team Competition teams its land holds at Spawn Distance 2,400: on the Europe map Helsinki holds 8 and Prague 4, and on the Atlantic map Minneapolis, Mongo, Semey, Moron, Chengdu and Songling hold 8](docs/images/team-cities.jpg)

## The three maps

Map scale is how many tiles each source-map pixel becomes: a tile is about 2.5 km at scale 1, 410 m at 6, 205 m
at 12 and 103 m at 24. A higher scale gives the same map more room, not more places. Beyond each map is endless
deep ocean.

| Map | Covers | Scale 1 | Scale 6 (default) | Scale 12 | Scale 24 |
|---|---|---|---|---|---|
| Europe | Ireland to Moscow, the North Cape to Crete | 2,400 x 1,704 | 14,400 x 10,224 | 28,800 x 20,448 | 57,600 x 40,896 |
| Old World | Europe, Africa, Asia and Australia | 8,963 x 5,847 | 53,778 x 35,082 | 107,556 x 70,164 | 215,112 x 140,328 |
| Atlantic | The whole world but Antarctica, Americas included | 15,689 x 6,524 | 94,134 x 39,144 | 188,268 x 78,288 | 376,536 x 156,576 |

Sizes are in tiles. The Atlantic is at the top, the other two below (scale 6, default settings).

![The whole Old World map: Europe, Africa, Asia and Australia](docs/images/world-old-world.jpg)

![The whole Europe map: Ireland to Moscow, the North Cape to Crete](docs/images/world-europe.jpg)

## Settings

Twelve startup settings and one runtime setting. Every default gives a normal Earth.

| Setting | Default | What it does |
|---|---|---|
| Map scale | 6 | 1, 2, 3, 4, 5, 6, 12 or 24 tiles per source-map pixel (sizes above) |
| Spawn city: Europe | Random | The starting city, from 40, moved to the spawn with land around it, a lake nearby, the starting ore and the usual enemy-free start |
| Spawn city: Atlantic | Random | The same, from 52. Random picks one of the first 50 by map seed |
| Spawn city: Old World | Random | The same, from 33 |
| Ore hotspots | On | Dense fields at real mining sites such as Kiruna, the Ruhr, the Donbas, Ghawar and the Copperbelt (27 on Europe, 136 on the Old World, 180 on the Atlantic), with about three times the usual biter nests. Since 1.2.0 a field near the spawn starts small, without extra nests, and grows to full size from 1,000 to 3,000 tiles out (both distances follow the Starting area slider). Full fields hold 1.4 times as much at scale 12 and twice at 24 as at 6, and oil fields on land do the same. Cargo Ships: Oil Rig adds offshore oil fields |
| Lean ore | On | Ordinary patches typically hold about 500 thousand ore within 1,000 tiles of the spawn, never over 5 million. Hotspots hold up to 1 million within 1,000 tiles, none within 150 tiles of the spawn, up to 50 million at full size (71 million at scale 12, 100 million at 24). Amounts are at the default ore sliders and follow them. Starting patches stay the base game's. Off keeps the base game's ordinary ore and larger hotspots |
| Regional scarcity | Medium | Off, Medium or Strong. Far from the spawn, ordinary patches get rarer outside the regions that hold that resource on Earth: at Medium about 20 percent of uranium patches remain there, 35 of oil, 50 of copper, 65 of iron, 75 of coal and 95 of stone. The start and hotspots are unaffected |
| Ridges | On | Cliff ridges, the map's only cliffs, along the mountain ranges (10 on Europe, 21 on the Old World, 26 on the Atlantic), with passes wide enough for a double track. Off removes them, and the snow of the Alps with them |
| Inland lakes | Off | Small random lakes across the land, about eight per 1,024 by 1,024 tiles |
| Destroyed Europe | Off | A volcanic wasteland from France to Poland and down Italy to about Rome, its outline different on every seed. The snowy ranges inside (the Alps, the eastern Alps and, on the Old World, the northern Apennines) keep their snow but grow dead trees. The Pyrenees and ranges outside keep living trees. Needs Alien Biomes |
| Blue corrupted UK | Off | The United Kingdom as Alien Biomes' blue and purple lands. Needs Alien Biomes |
| Moscow zone | Normal | Normal, Chaos or Corrupted: the same two looks for a zone from the Baltic states to the Volga bend. Since 1.1.0 the north snow and the western end of the Caucasus stay snow inside it, with dead trees at Chaos. Chaos and Corrupted need Alien Biomes |
| North snow | Medium | Low, Medium or High: how far south the snow of northern Eurasia reaches. Medium is about 61 to 64 N, High about 57 to 60 N |
| City markers | Off | City names on the map view. The one setting you can change in a running game |

The clips are in-game shots of the Atlantic map (seed 1000, spawn Frankfurt, Alien Biomes, scale 6 unless the clip
is about scale), other settings at their defaults.

Map scale 6, 12 and 24: the Rhine by Koblenz at one zoom.

![Map scale 6, 12 and 24: the Rhine by Koblenz grows wider at each scale](docs/images/gifs/terra-nauvis-scale.gif)

Ridges on and off, in the Alps.

![Ridges on and off in the Alps](docs/images/gifs/terra-nauvis-ridges.gif)

North snow at Low, Medium and High, northern Russia at about 40 E, 58 to 68 N.

![North snow at Low, Medium and High: the snow line moves south at each step](docs/images/gifs/terra-nauvis-north-snow.gif)

Inland lakes off and on.

![Inland lakes off and on: a lake appears in open country](docs/images/gifs/terra-nauvis-inland-lakes.gif)

Destroyed Europe off and on, from the Rhine to the Adriatic.

![Destroyed Europe off and on: green land turns to dark volcanic ground, the Alps stay white](docs/images/gifs/terra-nauvis-destroyed-europe.gif)

![Europe with both zones on: Destroyed Europe red from France to Poland with the Alps white inside it, and the United Kingdom blue and purple](docs/images/zones-europe.jpg)

*Both zones on, from a whole-map render of the Atlantic map at scale 6. Renders use map view colours, so the dark
volcanic ground shows red.*

Blue corrupted UK off and on, over southern England and the Channel.

![Blue corrupted UK off and on](docs/images/gifs/terra-nauvis-blue-corrupted.gif)

Moscow zone at Normal, Chaos and Corrupted, about 1,500 km across south of Moscow, its eastern edge at the right.

![Moscow zone at Normal, Chaos and Corrupted](docs/images/gifs/terra-nauvis-moscow-zone.gif)

## Other Features

These are features, not settings.

- **Canals.** Kiel and Corinth on every map, Suez on the Old World and the Atlantic, Panama on the Atlantic, as
  sea-level channels at least 7 tiles wide.
- **Exact coastlines.** On the Old World and the Atlantic at scales 1 to 6, each chunk's coast is held to the
  source map as it generates, restoring channels and islets narrower than a pixel. The preview lacks that detail.
- **River fords.** Shallow stretches you can walk across on every great river.
- **Marshes.** Wet ground with pools at real wetlands such as the Sundarbans and the Inner Niger Delta.
- **Great forests.** Earth's 22 great forests, from the Black Forest and the Scandinavian taiga to the Congo, the
  Amazon, Borneo and New Guinea, on the maps that hold them. With Alien Biomes their ground is forest ground
  under dense trees.

  ![The Black Forest: forest ground under dense trees](docs/images/great-forest.jpg)

- **River deltas.** Shallow side channels fan out at the great rivers' mouths, most over wet green ground: the
  Nile and the Niger (Old World, Atlantic), the Indus and the Lena (Old World), the Amazon, the Mississippi and
  the Orinoco (Atlantic).

  ![The Nile delta: side channels fan out to the sea through dense forest](docs/images/delta-nile.jpg)

## Compatibility

- **Factorio.** 2.1.24 or newer. The base game is enough.
- **Alien Biomes.** Optional. With it the ground follows real regions across a wider palette. Destroyed Europe,
  Blue corrupted UK and the Moscow zone need it.
- **Space Age.** Works. Terra Nauvis changes Nauvis only, and the other planets generate as without it.
- **Cargo Ships and Cargo Ships: Oil Rig.** Canals and straits are open water at every scale, and the Oil Rig
  adds offshore oil fields.
- **RSO.** Not supported. It replaces the map's ore with its own, and the game warns when it is active.
- **PvP and Team Competition.** Since 1.3.0, see [Multiplayer and PvP](#multiplayer-and-pvp). Team Competition
  needs RSO off.

## Pictures

In-game shots of the Atlantic map at scale 6, seed 1000, Alien Biomes and default settings unless the caption
names a zone.

| | |
|---|---|
| ![The Cyclades and the coast of Attica](docs/images/coast.jpg) The Aegean: the Cyclades and the coast of Attica | ![A ford across the Mississippi](docs/images/river.jpg) A ford on the Mississippi |
| ![Cliff walls with a gap between them in the snow of the Alps](docs/images/cliffs.jpg) Cliff ridges in the snowy Alps, with a gap between them | ![Dark coal fields by the Rhine](docs/images/hotspot.jpg) The Ruhr hotspot: coal by the Rhine |
| ![Sand, rock and biter nests in the Sahara](docs/images/sahara.jpg) The Sahara: sand, rock and biter nests | ![Savanna by Lake Victoria](docs/images/savanna.jpg) Savanna by Lake Victoria |
| ![Mixed forest in Siberia](docs/images/taiga.jpg) Siberian forest at about 60 N | ![Snow and conifers above green taiga](docs/images/taiga-snow.jpg) The taiga snow line near 62 N, North snow at Medium |
| ![Scandinavia and the Baltic on a map render](docs/images/scandinavia.jpg) Scandinavia and the Baltic, from a map render | ![A sea-level canal across the isthmus of Panama](docs/images/canal-panama.jpg) The Panama canal |
| ![A dead forest inside Destroyed Europe](docs/images/dead-forest.jpg) Destroyed Europe: the Black Forest as a dead forest | ![Snowy Alps inside Destroyed Europe](docs/images/destroyed-alps.jpg) Destroyed Europe: the Alps keep their snow |

## Contributing and bug reports

Found something wrong? Open a
[bug report](https://github.com/jakemismas/factorio-terra-nauvis/issues/new?template=bug_report.yml). Its form
asks for the map, scale, city and seed, which it takes to find the same place again. Read
[CONTRIBUTING.md](CONTRIBUTING.md) before proposing a change or sending a pull request.

## How this was built

I am a software developer. I designed the mod, planned each sprint, set the rules and the tests, reviewed the
code and tested every build in the game.

The code was written with AI coding agents (Claude Code) working as a build team under my direction. Agents
worked in parallel, each in its own git worktree on one feature, whose written acceptance criteria had to pass
before it merged. A headless test harness runs the real game, so results are measured, not assumed. Tests, not
convention, enforce the append-only rule. Separate review passes were asked to refute a change, not confirm it.
Every visual change was judged on in-game screenshots.

## About this repository

The history here is a rebuild. The mod was rebuilt several times during development, and the original
repository held working notes, material that was not safe to publish publicly, and lots of cursed issues, so
the history was reconstructed with each change dated when it was first made. The intermediate commits show how
the code grew and are not each a working build. The tagged release is the tested build.

## Licence and credits

Written by Jake Mismas and released under the GNU General Public License version 3: see [LICENSE](LICENSE). The
mod is built on [EarthMaps](https://github.com/HySpeed/EarthMaps) by HySpeed (GPLv3) (THANK YOU THIS GUY IS THE 🐐), which descends from
Factorio World by TheOddler (ANOTHER 🐐). Forest and marsh outlines come from RESOLVE Ecoregions 2017 (CC BY 4.0), and canal
routes use data from OpenStreetMap contributors. The screenshots show the art of Factorio and of Alien Biomes, which belongs to
their authors. [NOTICE.md](NOTICE.md) has the full notices and what is not covered by the GPL.

Factorio is a trademark of Wube Software Ltd. Terra Nauvis is an unofficial mod.
