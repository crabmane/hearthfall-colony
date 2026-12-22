class_name HFColonyLand
extends RefCounted

# Grows the colony's own ground from its seed. The world map says what kind of
# country lies on each side and where the water is; the seed decides the rest.
# The hearth always stands in the same clearing, so only the land around it moves.

# What each kind of country grows: how likely a tile is to hold a tree, a bush, herbs
# or loose rock, and how much each kind of tree likes it there.
const COUNTRY := {
	"p": {"trees": 0.20, "bush": 0.045, "herb": 0.014, "rock": 0.008, "kinds": {"oak": 4.0, "birch": 4.0, "pine": 1.5}},
	"f": {"trees": 0.40, "bush": 0.040, "herb": 0.022, "rock": 0.010, "kinds": {"oak": 2.5, "birch": 1.5, "pine": 5.0}},
	"m": {"trees": 0.24, "bush": 0.035, "herb": 0.050, "rock": 0.003, "kinds": {"oak": 0.5, "birch": 5.0, "pine": 1.5}},
	"h": {"trees": 0.26, "bush": 0.030, "herb": 0.012, "rock": 0.060, "kinds": {"oak": 1.5, "birch": 1.0, "pine": 4.0}},
	"M": {"trees": 0.22, "bush": 0.020, "herb": 0.010, "rock": 0.120, "kinds": {"oak": 0.0, "birch": 0.5, "pine": 5.0}},
	"w": {"trees": 0.30, "bush": 0.015, "herb": 0.008, "rock": 0.040, "kinds": {"oak": 0.0, "birch": 0.5, "pine": 5.0}},
}
# What every colony can walk to, whatever the seed: kinds, how many, how near, how far.
const PROMISED := [
	[["iron_vein"], 3, 11.0, 26.0], [["coal_seam"], 2, 11.0, 26.0], [["clay"], 3, 9.0, 26.0],
	[["berry_bush"], 4, 6.0, 11.0], [["berry_bush"], 20, 6.0, 24.0],
	[["mushrooms"], 2, 5.0, 11.0], [["mushrooms"], 9, 5.0, 24.0],
	[["boulder"], 3, 8.0, 13.0], [["stone_outcrop"], 2, 8.0, 14.0], [["boulder", "stone_outcrop"], 14, 8.0, 24.0],
	[["pine", "oak", "birch"], 24, 7.0, 14.0],
]
const SIDES: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
# Kept open so the first buildings always have somewhere to stand.
const GLADE := Rect2i(17, 10, 13, 12)
const CROSSROADS := Vector2i(23, 20)
const DRY_WITHIN := 9.0

var sim: ColonySim
var rng := RandomNumberGenerator.new()
var _lie := FastNoiseLite.new()
var _woods := FastNoiseLite.new()
var _stands := FastNoiseLite.new()
var _river := {}
var _clear := {}
var _home := HFRealmMap.FOREST

static func grow(for_sim: ColonySim) -> void:
	var land := HFColonyLand.new()
	land.sim = for_sim
	land.rng.seed = hash("land:%d" % for_sim.world_seed)
	land._prepare()
	land._lay_water()
	land._lay_roads()
	land._plant()
	land._lay_stone()
	land._open_pockets()
	land._hide_lost_goods()
	land._keep_promises()

func _prepare() -> void:
	for noise in [_lie, _woods, _stands]:
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.seed = rng.randi() & 0x7fffffff
	_lie.frequency = 0.07
	_woods.frequency = 0.11
	_stands.frequency = 0.06
	var map := sim.realm.map
	if map.at(map.home) in COUNTRY:
		_home = map.at(map.home)
	sim.tiles.clear()
	for y in range(sim.map_h):
		var row: Array = []
		for x in range(sim.map_w):
			# Lusher and barer ground lie in drifts, not in a checkerboard.
			var lush := _stands.get_noise_2d(float(x) * 2.0, float(y) * 2.0)
			var variant := rng.randi_range(0, 4)
			if absf(lush) > 0.22 and rng.randf() < 0.65:
				variant = 1 if lush > 0.0 else 2
			row.append({"terrain": "grass", "object": "", "building_id": -1, "variant": variant, "regrow_at": 0.0, "regrow_key": ""})
		sim.tiles.append(row)

# -----------------------------------------------------------------------------
# Water
# -----------------------------------------------------------------------------

func _lay_water() -> void:
	var sides := _water_sides()
	for side in sides:
		if sides[side] == HFRealmMap.SEA:
			# Two coasts are each kept narrower, so there is still land to live on.
			_flood_coast(side, 1.0 if sides.size() == 1 else 0.75)
	for side in sides:
		if sides[side] == HFRealmMap.RIVER:
			_cut_river(side)
	var ponds := rng.randi_range(0, 2)
	for side in SIDES:
		ponds += int(sim.realm.map.at(sim.realm.map.home + side) == HFRealmMap.MARSH)
	for pond in range(ponds):
		_dig_pond()

# The sides boats can come from: where the open sea, or a river to it, meets home on
# the world map. Never more than two, or there would be no room left to live.
func _water_sides() -> Dictionary:
	var map := sim.realm.map
	var open := map.flood(map.first_sea(), true)
	var order := SIDES.duplicate()
	_shuffle(order)
	var found := {}
	for side in order:
		if open.has(map.home + side) and found.size() < 2:
			found[side] = map.at(map.home + side)
	if found.is_empty():
		found[order[0]] = HFRealmMap.RIVER
	return found

func _cell(side: Vector2i, along: int, depth: int) -> Vector2i:
	if side.x == 0:
		return Vector2i(along, depth if side.y < 0 else sim.map_h - 1 - depth)
	return Vector2i(depth if side.x < 0 else sim.map_w - 1 - depth, along)

func _length(side: Vector2i) -> int:
	return sim.map_w if side.x == 0 else sim.map_h

# How far the edge of the land wanders at this point along a side, about -1 to 1.
func _wander(side: Vector2i, along: float) -> float:
	return clampf(_lie.get_noise_2d(along, 200.0 + 90.0 * float(side.x) + 40.0 * float(side.y)) * 1.7, -1.0, 1.0)

func _wet(cell: Vector2i) -> bool:
	if not sim._tile_in_bounds(cell) or GLADE.has_point(cell) or Vector2(cell).distance_to(ColonySim.COLONY_CENTER) < DRY_WITHIN:
		return false
	sim.tiles[cell.y][cell.x]["terrain"] = "water"
	return true

func _flood_coast(side: Vector2i, share: float) -> void:
	var deep := rng.randf_range(3.5, 5.5) if side.x == 0 else rng.randf_range(5.0, 9.0)
	var swing := 2.4 if side.x == 0 else 4.0
	for along in range(_length(side)):
		var reach := maxf(2.0, deep + _wander(side, float(along)) * swing)
		for depth in range(roundi(reach * share)):
			_wet(_cell(side, along, depth))

func _cut_river(side: Vector2i) -> void:
	var middle := rng.randf_range(4.0, 5.5) if side.x == 0 else rng.randf_range(6.5, 11.0)
	var swing := 2.0 if side.x == 0 else 4.0
	var length := _length(side)
	var pool := rng.randi_range(length / 4, length * 3 / 4)
	var course := middle + _wander(side, 0.0) * swing
	for along in range(length):
		course = clampf(middle + _wander(side, float(along)) * swing, course - 0.8, course + 0.8)
		# Never so near the hearth that dry ground would cut it in two.
		course = clampf(course, 1.6, 5.6 if side.x == 0 else 12.5)
		var half := 1.1 + 0.3 * _wander(side, float(along) * 2.0 + 500.0)
		for depth in range(maxi(0, floori(course - half)), ceili(course + half)):
			if absf(float(depth) + 0.5 - course) <= half:
				_wet_river(_cell(side, along, depth))
		if along == pool:
			# One wide, slow stretch, so boats have room to turn and tie up.
			var size := rng.randf_range(2.4, 3.3)
			for a in range(-4, 5):
				for d in range(-4, 5):
					if Vector2(a, d).length() < size and course + float(d) >= 1.0:
						_wet_river(_cell(side, along + a, roundi(course) + d))

func _wet_river(cell: Vector2i) -> void:
	if _wet(cell):
		_river[cell] = true

func _dig_pond() -> void:
	var size := rng.randf_range(1.5, 2.9)
	for attempt in range(20):
		var middle := Vector2(rng.randf_range(5.0, sim.map_w - 5.0), rng.randf_range(5.0, sim.map_h - 5.0))
		if middle.distance_to(ColonySim.COLONY_CENTER) < DRY_WITHIN + size + 2.5:
			continue
		var bed: Array[Vector2i] = []
		var crowded := false
		for y in range(floori(middle.y - size - 3.0), ceili(middle.y + size + 3.0)):
			for x in range(floori(middle.x - size - 3.0), ceili(middle.x + size + 3.0)):
				var cell := Vector2i(x, y)
				crowded = crowded or HFRealmShore.is_water(sim, cell)
				if (Vector2(cell) + Vector2(0.5, 0.5)).distance_to(middle) < size + _lie.get_noise_2d(x * 4.0, y * 4.0) * 1.4:
					bed.append(cell)
		if not crowded:
			for cell in bed:
				_wet(cell)
			return

# -----------------------------------------------------------------------------
# Trails
# -----------------------------------------------------------------------------

# Trails lead from the hearth to the edges of the map, over the river by a ford, and
# down to the best place for a dock. Nothing grows on them, so there is always a way.
func _lay_roads() -> void:
	var ways := _ways(1.0, 12.0)
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			ways.set_point_weight_scale(Vector2i(x, y), ways.get_point_weight_scale(Vector2i(x, y)) + absf(_woods.get_noise_2d(x * 1.5, y * 1.5)) * 6.0)
	# Around the hearth and the first stores, not through them.
	for y in range(13, 19):
		for x in range(20, 27):
			ways.set_point_weight_scale(Vector2i(x, y), 14.0)
	for start in _road_ends():
		_lay_road(ways, start, CROSSROADS)
	var landing := _landing()
	if landing.x >= 0:
		var foot := landing
		for y in range(-1, 3):
			for x in range(-1, 3):
				var cell := landing + Vector2i(x, y)
				_clear[cell] = true
				if Rect2i(landing, Vector2i(2, 2)).has_point(cell) and Vector2(cell).distance_to(CROSSROADS) < Vector2(foot).distance_to(CROSSROADS):
					foot = cell
		_lay_road(ways, foot, CROSSROADS)

func _lay_road(ways: AStarGrid2D, from: Vector2i, to: Vector2i) -> void:
	for cell in ways.get_id_path(from, to):
		sim.tiles[cell.y][cell.x]["terrain"] = "path"
		ways.set_point_weight_scale(cell, 1.0)
		_clear[cell] = true

# A walking map of the land. Still water is never crossed; the river can be, at a price,
# but not at its mouth, where a ford would shut the boats out.
func _ways(open: float, river: float) -> AStarGrid2D:
	var ways := AStarGrid2D.new()
	ways.region = Rect2i(0, 0, sim.map_w, sim.map_h)
	ways.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	ways.update()
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			var cell := Vector2i(x, y)
			if not HFRealmShore.is_water(sim, cell):
				ways.set_point_weight_scale(cell, open)
			elif _river.has(cell) and river > 0.0 and HFRealmShore.rim(sim, cell) > 3:
				ways.set_point_weight_scale(cell, river)
			else:
				ways.set_point_solid(cell)
	return ways

# Where trails leave the map: always over the river if there is one, and one or two more.
func _road_ends() -> Array[Vector2i]:
	var order := SIDES.duplicate()
	_shuffle(order)
	order.sort_custom(func(a, b): return _river_lies(a) and not _river_lies(b))
	var wanted := rng.randi_range(2, 3)
	var ends: Array[Vector2i] = []
	for side in order:
		for attempt in range(30):
			if ends.size() >= wanted:
				return ends
			var cell := _cell(side, rng.randi_range(5, _length(side) - 6), 0)
			if not HFRealmShore.is_water(sim, cell):
				ends.append(cell)
				break
	return ends

func _river_lies(side: Vector2i) -> bool:
	var middle := _length(side) / 2
	for depth in range(14):
		if _river.has(_cell(side, middle, depth)):
			return true
	return false

# The best place for a dock: a near bank with room to stand and plenty of open water.
func _landing() -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_score := 1e9
	var harbour := {}
	for water in HFRealmShore.open_waters(sim):
		if water.size() >= 24:
			harbour.merge(water)
	for y in range(1, sim.map_h - 3):
		for x in range(1, sim.map_w - 3):
			var stand := Rect2i(x, y, 2, 2)
			var dry := not GLADE.intersects(stand.grow(1))
			for cell in [Vector2i(x, y), Vector2i(x + 1, y), Vector2i(x, y + 1), Vector2i(x + 1, y + 1)]:
				dry = dry and str(sim.tiles[cell.y][cell.x]["terrain"]) == "grass"
			if not dry:
				continue
			var side := HFRealmShore.water_side(sim, stand)
			var wet := 0
			for a in range(2):
				for reach in [1, 2]:
					var cell: Vector2i = stand.position + (Vector2i(a, 0) if side.x == 0 else Vector2i(0, a)) + side * (reach + (1 if side.x > 0 or side.y > 0 else 0))
					wet += int(harbour.has(cell))
			if wet < 4:
				continue
			var score := Vector2(stand.position).distance_to(ColonySim.COLONY_CENTER) + rng.randf() * 5.0
			if score < best_score:
				best_score = score
				best = stand.position
	return best

# -----------------------------------------------------------------------------
# Woods, meadows and stone
# -----------------------------------------------------------------------------

# What the country is like here. The far sides of the map take after whatever lies that
# way on the world map, with a ragged edge between.
func _country(x: int, y: int) -> Dictionary:
	var lean := (Vector2(x, y) - ColonySim.COLONY_CENTER) / Vector2(sim.map_w, sim.map_h) * 1.7
	lean += Vector2(_stands.get_noise_2d(x, y + 300.0), _stands.get_noise_2d(x + 300.0, y)) * 0.6
	var there: String = sim.realm.map.at(sim.realm.map.home + Vector2i(roundi(lean.x), roundi(lean.y)))
	return COUNTRY.get(there, COUNTRY[_home])

func _plant() -> void:
	var north := 1.0 - clampf(float(sim.realm.map.home.y) / float(sim.realm.map.h), 0.0, 1.0)
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			var tile: Dictionary = sim.tiles[y][x]
			var cell := Vector2i(x, y)
			if str(tile["terrain"]) != "grass" or _clear.has(cell) or GLADE.has_point(cell):
				continue
			var land := _country(x, y)
			var damp := _water_near(cell)
			if damp > 0 and rng.randf() < (0.3 if damp == 1 else 0.1):
				tile["object"] = "reeds"
				continue
			var woods := _woods.get_noise_2d(x, y)
			# How far outside the clearing this is. Its edge is not a perfect circle.
			var out := Vector2(cell).distance_to(ColonySim.COLONY_CENTER) - 8.5 - woods * 4.0
			if out < 0.0:
				if rng.randf() < 0.035:
					tile["object"] = "mushrooms" if rng.randf() < 0.5 else "dead_shrub"
				continue
			# Groves and meadows, and thinner woods along the clearing's edge.
			var trees := clampf(float(land["trees"]) * (1.0 + woods * 2.2), 0.03, 0.72) * clampf(0.35 + out * 0.2, 0.0, 1.0)
			if mini(mini(x, y), mini(sim.map_w - 1 - x, sim.map_h - 1 - y)) < 2:
				trees = 0.5 + float(land["trees"]) * 0.8
			var roll := rng.randf()
			if roll < trees:
				tile["object"] = _tree(land["kinds"], x, y, north)
				continue
			for growth in [["bush", "berry_bush"], ["herb", "mushrooms"], ["rock", "boulder"]]:
				if rng.randf() < float(land[growth[0]]) * (1.6 if out < 3.0 else 1.0):
					tile["object"] = growth[1]
			if str(tile["object"]).is_empty() and rng.randf() < 0.035:
				tile["object"] = "dead_shrub"
	for patch in range(rng.randi_range(1, 3)):
		_scatter(_spot(11.0, 22.0), 1.8, 0.5, "wheat" if rng.randf() < 0.55 else "pumpkin")

# Trees stand among their own kind, and the north grows more pine.
func _tree(kinds: Dictionary, x: int, y: int, north: float) -> String:
	var stand := _stands.get_noise_2d(x + 700.0, y)
	var likes := {
		"pine": float(kinds["pine"]) * (0.5 + north) * maxf(0.15, 1.0 + stand * 3.0),
		"oak": float(kinds["oak"]) * maxf(0.15, 1.0 - stand * 3.0),
		"birch": float(kinds["birch"]) * maxf(0.15, 1.0 - _stands.get_noise_2d(x, y + 700.0) * 3.0),
	}
	var roll: float = rng.randf() * (float(likes["pine"]) + float(likes["oak"]) + float(likes["birch"]))
	for key in likes:
		roll -= float(likes[key])
		if roll <= 0.0:
			return key
	return "pine"

func _water_near(cell: Vector2i) -> int:
	for reach in [1, 2]:
		for side in SIDES:
			if HFRealmShore.is_water(sim, cell + side * reach):
				return reach
	return 0

# Rock breaks through in a few fields, with ore at the heart of each, and clay is dug
# from the banks.
func _lay_stone() -> void:
	var hearts: Array[Vector2i] = []
	for field in range(rng.randi_range(3, 5)):
		var heart := Vector2i(-1, -1)
		var best := -1e9
		for attempt in range(14):
			var spot := _spot(12.0, 24.0)
			var apart := hearts.all(func(other): return Vector2(other).distance_to(Vector2(spot)) > 8.0)
			var score := float(_country(spot.x, spot.y)["rock"]) * 20.0 + rng.randf() * 1.5
			if spot.x >= 0 and apart and score > best:
				best = score
				heart = spot
		if heart.x < 0:
			continue
		hearts.append(heart)
		_scatter(heart, rng.randf_range(2.0, 3.4), 0.3, "boulder")
		_scatter(heart, rng.randf_range(1.6, 2.8), 0.3, "stone_outcrop")
		_scatter(heart, 1.5, 0.45, "iron_vein" if hearts.size() % 2 == 1 else "coal_seam")
	for bank in range(rng.randi_range(2, 4)):
		var spot := _spot(10.0, 24.0, true)
		if spot.x >= 0:
			_scatter(spot, 1.2, 0.5, "clay")

# A random dry spot this far from the hearth, on a bank if asked.
func _spot(near: float, far: float, bank: bool = false) -> Vector2i:
	for attempt in range(60):
		var cell := Vector2i(rng.randi_range(2, sim.map_w - 3), rng.randi_range(2, sim.map_h - 3))
		var away := Vector2(cell).distance_to(ColonySim.COLONY_CENTER)
		if away >= near and away <= far and not HFRealmShore.is_water(sim, cell) and (not bank or _water_near(cell) > 0):
			return cell
	return Vector2i(-1, -1)

func _scatter(middle: Vector2i, size: float, chance: float, key: String) -> void:
	if middle.x < 0:
		return
	for y in range(middle.y - ceili(size), middle.y + ceili(size) + 1):
		for x in range(middle.x - ceili(size), middle.x + ceili(size) + 1):
			var cell := Vector2i(x, y)
			if not sim._tile_in_bounds(cell) or _clear.has(cell) or GLADE.has_point(cell) or str(sim.tiles[y][x]["terrain"]) != "grass":
				continue
			if Vector2(cell).distance_to(Vector2(middle)) <= size and rng.randf() < chance:
				sim.tiles[y][x]["object"] = key

# -----------------------------------------------------------------------------
# Making sure it can be lived in
# -----------------------------------------------------------------------------

# Open ground shut in by trees or stone gets a way through. A gap of a few tiles is
# just filled, so nothing is ever sent to stand where it cannot be reached.
func _open_pockets() -> void:
	var hearth := sim.tile_of(ColonySim.COLONY_CENTER)
	var ways := _ways(1.0, 0.0)
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			if not HFRealmShore.is_water(sim, Vector2i(x, y)) and not sim.is_walkable(Vector2i(x, y)):
				ways.set_point_weight_scale(Vector2i(x, y), 4.0 if str(sim.tiles[y][x]["object"]) in ["pine", "oak", "birch"] else 12.0)
	var reached := sim.reachable_from(hearth)
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			var cell := Vector2i(x, y)
			if reached.has(cell) or not sim.is_walkable(cell):
				continue
			var pocket := sim.reachable_from(cell)
			var way: Array = ways.get_id_path(cell, hearth) if pocket.size() >= 5 else []
			if way.is_empty() and pocket.size() < 5:
				for gap in pocket:
					sim.tiles[gap.y][gap.x]["object"] = "pine"
			for step in way:
				if not sim.is_walkable(step):
					sim.tiles[step.y][step.x]["object"] = ""
			if way.is_empty():
				reached.merge(pocket)
			else:
				reached = sim.reachable_from(hearth)

# Food, stone and ore on ground nobody can reach would only send people chasing it.
# It grows trees there instead.
func _hide_lost_goods() -> void:
	var reached := sim.reachable_from(sim.tile_of(ColonySim.COLONY_CENTER))
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			var goods := sim.object_def(sim.tiles[y][x])
			if goods.is_empty() or str(goods["resource"]) == "wood" or reached.has(Vector2i(x, y)):
				continue
			if not bool(goods["blocking"]) or sim._best_adjacent_to_tile(Vector2i(x, y), ColonySim.COLONY_CENTER) not in reached:
				sim.tiles[y][x]["object"] = "pine"

func _keep_promises() -> void:
	var reached := sim.reachable_from(sim.tile_of(ColonySim.COLONY_CENTER))
	for promise in PROMISED:
		var kinds: Array = promise[0]
		var missing: int = promise[1]
		var room: Array[Vector2i] = []
		var trees: Array[Vector2i] = []
		for y in range(1, sim.map_h - 1):
			for x in range(1, sim.map_w - 1):
				var cell := Vector2i(x, y)
				var away := Vector2(cell).distance_to(ColonySim.COLONY_CENTER)
				if away < float(promise[2]) or away > float(promise[3]):
					continue
				if str(sim.tiles[y][x]["object"]) in kinds:
					missing -= int(reached.has(cell) or SIDES.any(func(side): return reached.has(cell + side)))
				elif reached.has(cell) and _has_elbow_room(cell):
					room.append(cell)
				elif str(sim.object_def(sim.tiles[y][x]).get("resource", "")) == "wood" and SIDES.any(func(side): return reached.has(cell + side)):
					trees.append(cell)
		_shuffle(room)
		_shuffle(trees)
		for cell in room:
			if missing <= 0:
				break
			# Asked again, because the last one planted may stand beside it.
			if _has_elbow_room(cell):
				sim.tiles[cell.y][cell.x]["object"] = kinds[rng.randi_range(0, kinds.size() - 1)]
				missing -= 1
		# Deep woods leave no open ground, so there it takes the place of a tree.
		for cell in trees.slice(0, maxi(missing, 0)):
			sim.tiles[cell.y][cell.x]["object"] = kinds[rng.randi_range(0, kinds.size() - 1)]

# Bare ground with bare ground all round, so filling it can never close a way.
func _has_elbow_room(cell: Vector2i) -> bool:
	if _clear.has(cell) or GLADE.has_point(cell) or not str(sim.tiles[cell.y][cell.x]["object"]).is_empty():
		return false
	for y in range(-1, 2):
		for x in range(-1, 2):
			if not sim.is_walkable(cell + Vector2i(x, y)):
				return false
	return true

func _shuffle(list: Array) -> void:
	for i in range(list.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var held = list[i]
		list[i] = list[j]
		list[j] = held
