class_name HFRealmShore
extends RefCounted

# Where the wider world touches the colony's own map: the river, the dock's
# berths, the road in, and the places raiders land and look for loot.

const POND := Vector2i(8, 7)
const RIVER_COLUMNS := [7, 8, 9]
const RIVER_LENGTH := 5
const BANK_COLUMNS := [5, 6, 10, 11]
const SIDES: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
# Where raiders come out of the trees, and where they can leave again.
const GATES: Array[Vector2i] = [Vector2i(3, 20), Vector2i(20, 30), Vector2i(43, 24), Vector2i(43, 10), Vector2i(30, 2), Vector2i(30, 30)]

# Opens the pond to the north edge of the map so boats can reach it. An older
# save keeps its land if anything already stands in the way.
static func open_river(sim: ColonySim) -> bool:
	var bed: Array[Vector2i] = []
	for y in range(RIVER_LENGTH):
		for x in RIVER_COLUMNS:
			bed.append(Vector2i(x, y))
	for cell in bed:
		if not sim._tile_in_bounds(cell) or int(sim.tiles[cell.y][cell.x]["building_id"]) != -1:
			return false
	for list in [sim.colonists, sim.animals]:
		for body in list:
			if sim.tile_of(Vector2(body["pos"])) in bed:
				return false
	for pile in sim.piles:
		if Vector2i(pile["tile"]) in bed:
			return false
	for cell in bed:
		var tile: Dictionary = sim.tiles[cell.y][cell.x]
		tile["terrain"] = "water"
		tile["object"] = ""
		tile["regrow_at"] = 0.0
		tile["regrow_key"] = ""
	# Both banks stay open enough to walk, so the river never seals off a corner.
	for y in range(RIVER_LENGTH + 6):
		for x in BANK_COLUMNS:
			var tile: Dictionary = sim.tiles[y][x]
			if str(tile["terrain"]) != "water" and str(tile["object"]) != "reeds":
				tile["object"] = ""
				tile["regrow_at"] = 0.0
				tile["regrow_key"] = ""
	return true

static func _is_water(sim: ColonySim, cell: Vector2i) -> bool:
	return sim._tile_in_bounds(cell) and str(sim.tiles[cell.y][cell.x]["terrain"]) == "water"

static func touches_water(sim: ColonySim, footprint: Rect2i) -> bool:
	return sim._adjacent_tiles(footprint).any(func(cell): return _is_water(sim, cell))

# Which way a dock on this ground looks: towards the side with the most water.
static func water_side(sim: ColonySim, footprint: Rect2i) -> Vector2i:
	var best := SIDES[2]
	var most := 0
	for side in SIDES:
		var wet := 0
		for reach in range(1, 3):
			for cell in range(footprint.size.x):
				var along := Vector2i(cell, 0) if side.x == 0 else Vector2i(0, cell)
				var edge := footprint.position + along
				if side.x > 0:
					edge.x = footprint.end.x - 1
				if side.y > 0:
					edge.y = footprint.end.y - 1
				wet += int(_is_water(sim, edge + side * reach))
		if wet > most:
			most = wet
			best = side
	return best

static func dock_yaw(sim: ColonySim) -> float:
	var home := dock(sim)
	if home.is_empty():
		return PI
	var side := water_side(sim, Rect2i(home["origin"], home["size"]))
	return atan2(float(side.x), float(side.y))

static func dock(sim: ColonySim) -> Dictionary:
	var built := sim.built_buildings_of_type("dock")
	return {} if built.is_empty() else built[0]

# Water cells where boats tie up, nearest the dock first and never side by side.
static func berths(sim: ColonySim) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	var home := dock(sim)
	var middle := Vector2(POND) + Vector2(0.5, 0.5) if home.is_empty() else sim.building_center(home)
	var water: Array[Vector2i] = []
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			if _is_water(sim, Vector2i(x, y)):
				water.append(Vector2i(x, y))
	water.sort_custom(func(a, b): return _gap(a, middle) < _gap(b, middle))
	for cell in water:
		if found.all(func(other): return Vector2(other).distance_to(Vector2(cell)) >= 2.0):
			found.append(cell)
		if found.size() >= 8:
			break
	return found

static func _gap(cell: Vector2i, point: Vector2) -> float:
	return (Vector2(cell) + Vector2(0.5, 0.5)).distance_squared_to(point)

# Visitors tie up at the far berths and leave the near ones to the colony.
static func boat_route(sim: ColonySim, slot: int) -> Array:
	var spots := berths(sim)
	if spots.is_empty():
		return []
	var first_free := mini(sim.realm.boats.size(), spots.size() - 1)
	var goal := spots[mini(first_free + slot, spots.size() - 1)]
	var came := {goal: goal}
	var edge: Array[Vector2i] = [goal]
	while not edge.is_empty():
		var cell: Vector2i = edge.pop_front()
		if cell.y == 0 or cell.x == 0 or cell.y == sim.map_h - 1 or cell.x == sim.map_w - 1:
			var route: Array = [Vector2(cell) + Vector2(0.5, -1.5)]
			while cell != goal:
				route.append(Vector2(cell) + Vector2(0.5, 0.5))
				cell = came[cell]
			route.append(Vector2(goal) + Vector2(0.5, 0.5))
			return route
		for side in SIDES:
			var next: Vector2i = cell + side
			if not came.has(next) and _is_water(sim, next):
				came[next] = cell
				edge.append(next)
	# A pond with no river: the boat is carried over the last rise and set down here.
	var here := Vector2(goal) + Vector2(0.5, 0.5)
	return [here, here]

# The way a caravan walks in, from the edge of the map to the open ground by the trail.
static func road_in(sim: ColonySim, slot: int) -> Array:
	var stop := sim._nearest_walkable(Vector2i(28 + slot * 2, 20))
	if stop.x < 0:
		return []
	for start in [Vector2i(44, 19), Vector2i(43, 24), Vector2i(43, 10), Vector2i(30, 30), Vector2i(20, 30), Vector2i(30, 2), Vector2i(3, 20)]:
		var gate := sim._nearest_walkable(start)
		if gate.x < 0:
			continue
		var path := sim._find_path(gate, stop)
		if path.size() >= 6:
			var route: Array = [Vector2(gate) + Vector2(0.5, 0.5)]
			for cell in path:
				route.append(Vector2(cell) + Vector2(0.5, 0.5))
			return route
	var here := Vector2(stop) + Vector2(0.5, 0.5)
	return [here, here]

# Raiders come ashore by the river, or out of whichever trees have a way through.
static func raid_landing(sim: ColonySim, by_water: bool) -> Vector2i:
	var gates := GATES.duplicate()
	if by_water:
		gates.push_front(Vector2i(11, 2))
	else:
		# Not always the same side.
		var turn := sim.realm.rng.randi_range(0, gates.size() - 1)
		gates.append_array(gates.slice(0, turn))
		gates = gates.slice(turn)
	for start in gates:
		var gate := sim._nearest_walkable(start)
		if gate.x >= 0 and not sim._find_path(gate, stores_tile(sim, Vector2(gate))).is_empty():
			return gate
	return Vector2i(-1, -1)

# The path off the map for a raider: back to where they landed, or else to the first
# other edge they can still walk to. Empty if they are shut in.
static func way_out(sim: ColonySim, from: Vector2i, landing: Vector2i) -> Array:
	for start in [landing] + GATES:
		var gate := sim._nearest_walkable(start)
		if gate.x < 0:
			continue
		var path := sim._find_path(from, gate)
		if not path.is_empty():
			return path
	return []

static func spawn_raider(sim: ColonySim, f: Dictionary, near: Vector2i) -> void:
	var spot := sim._nearest_walkable(near)
	if spot.x < 0:
		return
	var tough := sim.realm.rng.randf_range(0.85, 1.15)
	sim.animals.append({
		"id": sim.next_animal_id, "key": "raider", "name": "A %s raider" % f["place"], "sprite": "raider",
		"pos": Vector2(spot) + Vector2(0.5, 0.5), "hp": 32.0 * tough, "max_hp": 32.0 * tough, "damage": 7.0, "speed": 1.45,
		"hostile": true, "defensive": false, "meat": [0, 0], "fear": 0.3, "target_id": -1, "path": [], "path_timer": 0.0,
		"wander_timer": 0.0, "attack_cooldown": 0.6, "hunted": false,
		"raider": true, "faction": int(f["id"]), "fleeing": false, "loot": {},
	})
	sim.next_animal_id += 1

# Somewhere to stand beside the nearest store.
static func stores_tile(sim: ColonySim, from: Vector2) -> Vector2i:
	var best := {}
	var near := 1e9
	for b in sim.buildings:
		if not bool(b.get("built", false)) or float(HFDefs.BUILDINGS[str(b["key"])].get("storage", 0.0)) <= 0.0:
			continue
		var gap := sim.building_center(b).distance_to(from)
		if gap < near:
			near = gap
			best = b
	if not best.is_empty():
		var beside := sim._best_adjacent_tile(best, from)
		if beside.x >= 0:
			return beside
	return sim._nearest_walkable(Vector2i(ColonySim.COLONY_CENTER))

# Dry ground beside the dock, for cargo the stores have no room for.
static func quay_tile(sim: ColonySim) -> Vector2i:
	var home := dock(sim)
	if not home.is_empty():
		var beside := sim._best_adjacent_tile(home, ColonySim.COLONY_CENTER)
		if beside.x >= 0:
			return beside
	return sim._nearest_walkable(Vector2i(ColonySim.COLONY_CENTER))
