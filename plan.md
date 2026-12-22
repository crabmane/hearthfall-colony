# Hearthfall Colony — Implementation Plan

## Product direction
A desktop browser colony simulation about a small band of survivors turning a forest clearing into a settlement. The promise is a living world: colonists make their own choices, resources move physically, work is visible, and environmental pressures create stories instead of scripted missions.

Approved production choices: Standard effort, original AI-generated 2D pixel art, English-only game content, offline single-player.

## Core loop
1. Survey the clearing, mark trees, stone, ore, and berry bushes for gathering.
2. Place blueprints for shelter, food, production, health, and defense buildings.
3. Set work priorities and watch autonomous colonists build, haul, farm, cook, craft, heal, hunt, and rest.
4. Balance food, warmth, health, hygiene, mood, and storage through day/night, weather, seasons, spoilage, illness, injury, fire, and wildlife.
5. Grow the colony through arrivals and resilience; inspect any colonist to understand the causes behind their behavior.

## Simulation ownership
- `scripts/game/colony_sim.gd` owns time, pathfinding, resources, construction, jobs, needs, moods, relationships, health, environment, weather, seasons, fire, wildlife, events, and save snapshots.
- `scripts/game/colony_land.gd` grows the colony's own map from the world seed: water, woods, stone, ore, forage, and trails, matched to where the colony lies on the world map. It keeps the middle open, everything worth gathering in reach, and a shore boats can use.
- `scripts/game/defs.gd` owns all authored resource, building, trait, crop, weather, and job definitions.
- `scripts/game/realm_sim.gd` owns the wider world: factions and what they decide each day, wars, settlements and prices, traders, demands, raids, the colony's boats and voyages, and the chronicle. A new world lives through its own history with the same rules that run it during play. `scripts/game/realm_map.gd` grows the land and finds routes, `scripts/game/realm_shore.gd` ties it to the colony map (open water, dock, berths, ways in for caravans and raiders), and `scripts/game/realm_defs.gd` holds the faction kinds, boats, and values.
- `scripts/game/class_defs.gd` owns the colonist classes and spells: what each class is good at, its colors, levels, mana, and what each spell needs and does.
- `scripts/game/colony_magic.gd` owns casting: mana, player orders, casters acting alone, and what a landed spell changes in the colony.
- `autoload/real_world.gd` owns the real sky: this computer's clock and calendar, the location and weather lookups, and the player's Real Sky settings. A colony reads it through `sky_source`; with none set it keeps its own time and weather.
- `scripts/game/colony_minds.gd` owns the colonists' minds: who they are, what they remember, the moves they may choose from, their plans, and what they say. A colony asks its questions through `mind_source`; with none set, or none ready, the rules in `colony_sim.gd` decide alone.
- `autoload/local_mind.gd` owns the link to the AI model on this computer: finding Ollama, the model download, questions and answers, and the player's AI Colonists settings. It contacts nothing until the player switches it on. `scripts/ui/mind_screen.gd` is its setup screen and one-time offer.
- `scripts/world/world_3d.gd` owns the 3D world: terrain, models, selection, build ghosts, colonists, animals, piles, fire, sun and night lighting, the orbit camera, and picking. `scripts/world/world_models.gd` holds the low-poly models, and `scripts/world/world_overlay.gd` draws the flat labels over them.
- `scripts/ui/colony_hud.gd` owns resource HUD, clock, build drawer, order tools, colonist inspector, work priority matrix, alerts, log, objectives, toasts, and pause/help screens.
- `scripts/ui/realm_screen.gd` owns the World screen (map, factions, trade, boats, chronicle) and `scripts/ui/realm_map_view.gd` its map. `scripts/world/realm_layer.gd` draws visitors and boats in the 3D world with the models in `scripts/world/realm_models.gd`.
- `scripts/main.gd` owns screen flow, camera input, world interaction, save/load entry points, and wiring between simulation and UI.
- `autoload/hf_assets.gd` loads the sliced pixel-art library with nearest filtering.
- `scripts/ui/ui_kit.gd` owns the shared pixel-panel visual language.

## Presentation
A grounded frontier-pixel palette: spruce shadow, timber, parchment, moss, amber firelight, and rust warnings. Panels use chunky two-pixel borders and offset shadows. The generated title painting anchors the start screen; sprite sheets are sliced into transparent runtime assets. Live text and numbers remain engine-rendered.

## Persistence and controls
- Local save in `user://hearthfall_colony.json`; manual save/load plus dawn autosave.
- WASD/arrows pan, mouse wheel zooms, Q/E or right-drag rotates, R/F tilts, left click interacts, right click cancels, Esc pauses.
- Speed controls: pause, 1x, 2x, 4x.
- Start screen, how-to-play, pause, save/load, and colony-fallen screens.

## Project structure
- `assets/game/art/` generated masters and title painting.
- `assets/game/sprites/` sliced transparent runtime sprites.
- `assets/share/` favicon and OG cover.
- `scenes/main.tscn` minimal scene shell.
- `scripts/` game, UI, and autoload code.
- `test/` finite simulation and boot checks.
- `web/loading.html` project-specific loading screen.
