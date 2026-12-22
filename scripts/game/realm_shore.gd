class_name HFRealmShore
extends RefCounted

# Where the wider world touches the colony's own map: the open water, the dock's
# berths, the road in, and the places raiders land and look for loot. The land is
# different in every colony, so each of these is found on the map, never assumed.

const SIDES: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
# Only for colonies from before the land was grown from its seed.
const POND := Vector2i(8, 7)
const RIVER_COLUMNS := [7, 8, 9]
const RIVER_LENGTH := 5
const BANK_COLUMNS := [5, 6, 10, 11]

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

static func is_water(sim: ColonySim, cell: Vector2i) -> bool:
	return sim._tile_in_bounds(cell) and str(sim.tiles[cell.y][cell.x]["terrain"]) == "water"

static func touches_water(sim: ColonySim, footprint: Rect2i) -> bool:
	return sim._adjacent_tiles(footprint).any(func(cell): return is_water(sim, cell))

# Every water cell joined to this one.
static func _pool(sim: ColonySim, from: Vector2i) -> Dictionary:
	var found := {}
	if not is_water(sim, from):
		return found
	var edge: Array[Vector2i] = [from]
	found[from] = true
	while not edge.is_empty():
		var cell: Vector2i = edge.pop_back()
		for side in SIDES:
			var next: Vector2i = cell + side
			if not found.has(next) and is_water(sim, next):
				found[next] = true
				edge.append(next)
	return found

# How many steps this cell is from the edge of the map.
static func rim(sim: ColonySim, cell: Vector2i) -> int:
	return mini(mini(cell.x, cell.y), mini(sim.map_w - 1 - cell.x, sim.map_h - 1 - cell.y))

# The waters that run off the edge of the map, where a boat can come and go.
static func open_waters(sim: ColonySim) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			var cell := Vector2i(x, y)
			if rim(sim, cell) == 0 and is_water(sim, cell) and not found.any(func(water): return water.has(cell)):
				found.append(_pool(sim, cell))
	return found

# Whether a dock on this ground could be reached by boat. A map with no way in by water
# at all is an old one, and any shore will do there.
static func boats_can_reach(sim: ColonySim, footprint: Rect2i) -> bool:
	var waters := open_waters(sim)
	return waters.is_empty() or sim._adjacent_tiles(footprint).any(func(cell):
		return waters.any(func(water): return water.has(cell)))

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
				wet += int(is_water(sim, edge + side * reach))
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
	var middle := ColonySim.COLONY_CENTER
	var reach := {}
	var waters := open_waters(sim)
	if not home.is_empty():
		middle = sim.building_center(home)
		var shore := sim._adjacent_tiles(Rect2i(home["origin"], home["size"]))
		for water in waters:
			if shore.any(func(cell): return water.has(cell)):
				reach.merge(water)
	if reach.is_empty():
		for water in waters:
			reach.merge(water)
	# A colony saved on a sealed pond still has somewhere to keep its boats.
	if reach.is_empty():
		for y in range(sim.map_h):
			for x in range(sim.map_w):
				if is_water(sim, Vector2i(x, y)):
					reach[Vector2i(x, y)] = true
	var water: Array = reach.keys()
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
		if rim(sim, cell) == 0:
			var out := SIDES[0]
			for side in SIDES:
				if not sim._tile_in_bounds(cell + side):
					out = side
			var route: Array = [Vector2(cell) + Vector2(0.5, 0.5) + Vector2(out) * 2.0]
			while cell != goal:
				route.append(Vector2(cell) + Vector2(0.5, 0.5))
				cell = came[cell]
			route.append(Vector2(goal) + Vector2(0.5, 0.5))
			return route
		for side in SIDES:
			var next: Vector2i = cell + side
			if not came.has(next) and is_water(sim, next):
				came[next] = cell
				edge.append(next)
	# A pond with no river: the boat is carried over the last rise and set down here.
	var here := Vector2(goal) + Vector2(0.5, 0.5)
	return [here, here]

# Where people on foot come onto the map: for each half of each side, the ground
# nearest the edge that can be walked to from here. Trails come first. A side that lies
# behind water is only used when there is no other way in.
static func gates(sim: ColonySim, from: Vector2i) -> Array[Vector2i]:
	var best := {}
	for cell in sim.reachable_from(from):
		var inland := rim(sim, cell)
		if inland > 7:
			continue
		for side in SIDES:
			var along: int = cell.x if side.x == 0 else cell.y
			var length := sim.map_w if side.x == 0 else sim.map_h
			var depth: int = cell.y if side.x == 0 else cell.x
			if side.x > 0:
				depth = sim.map_w - 1 - cell.x
			elif side.y > 0:
				depth = sim.map_h - 1 - cell.y
			if depth != inland:
				continue
			var half := 1 if along * 2 >= length else 0
			var score := float(depth) * 2.0 + absf(float(along) - float(length) * (0.25 + 0.5 * half)) * 0.15
			if str(sim.tiles[cell.y][cell.x]["terrain"]) == "path":
				score -= 100.0
			var key := [side, half]
			if not best.has(key) or score < float(best[key][0]):
				best[key] = [score, cell]
	var order: Array = best.values()
	order.sort_custom(func(a, b): return a[0] < b[0])
	var found: Array[Vector2i] = []
	var by_land := order.any(func(entry): return rim(sim, entry[1]) <= 2)
	for entry in order:
		if not found.has(entry[1]) and (rim(sim, entry[1]) <= 2 or not by_land):
			found.append(entry[1])
	return found

# The way a caravan walks in, from the edge of the map to the open ground by the trail.
static func road_in(sim: ColonySim, slot: int) -> Array:
	var stop := sim._nearest_walkable(Vector2i(28 + slot * 2, 20))
	if stop.x < 0:
		return []
	for gate in gates(sim, stop):
		var path := sim._find_path(gate, stop)
		if path.size() >= 6:
			var route: Array = [Vector2(gate) + Vector2(0.5, 0.5)]
			for cell in path:
				route.append(Vector2(cell) + Vector2(0.5, 0.5))
			return route
	var here := Vector2(stop) + Vector2(0.5, 0.5)
	return [here, here]

# Raiders come ashore from open water, or out of the trees on any side with a way
# through to the stores.
static func raid_landing(sim: ColonySim, by_water: bool) -> Vector2i:
	var stores := stores_tile(sim, ColonySim.COLONY_CENTER)
	if by_water:
		var beach := Vector2i(-1, -1)
		var near := 1e9
		var waters := open_waters(sim)
		for cell in sim.reachable_from(stores):
			var away := Vector2(cell).distance_to(ColonySim.COLONY_CENTER)
			if away < 8.0 or not SIDES.any(func(side): return waters.any(func(water): return water.has(cell + side))):
				continue
			var gap := float(rim(sim, cell)) + away * 0.2
			if gap < near:
				near = gap
				beach = cell
		if beach.x >= 0:
			return beach
	var ways := gates(sim, stores)
	return Vector2i(-1, -1) if ways.is_empty() else ways[sim.realm.rng.randi_range(0, ways.size() - 1)]

# The path off the map for a raider: back to where they landed, or else to the nearest
# other edge they can still walk to. Empty if they are shut in.
static func way_out(sim: ColonySim, from: Vector2i, landing: Vector2i) -> Array:
	var back := sim._nearest_walkable(landing)
	if back.x >= 0:
		var path := sim._find_path(from, back)
		if not path.is_empty():
			return path
	var ways := gates(sim, from)
	ways.sort_custom(func(a, b): return _gap(a, Vector2(from)) < _gap(b, Vector2(from)))
	return [] if ways.is_empty() else sim._find_path(from, ways[0])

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
	var hearth := sim._nearest_walkable(Vector2i(ColonySim.COLONY_CENTER))
	if not home.is_empty():
		# A dock can close off the ground behind it, so not every side of it will do.
		var reached := sim.reachable_from(hearth)
		var beside := sim._adjacent_tiles(Rect2i(home["origin"], home["size"])).filter(func(cell): return reached.has(cell))
		if not beside.is_empty():
			beside.sort_custom(func(a, b): return _gap(a, ColonySim.COLONY_CENTER) < _gap(b, ColonySim.COLONY_CENTER))
			return beside[0]
	return hearth
