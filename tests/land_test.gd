extends SceneTree

# Checks the colony's own land: that it grows from the seed, that no two colonies get
# the same ground, and that every one of them can be lived in, traded with and raided.
# Run with: godot --headless --path . --script tests/land_test.gd
# Add "-- 1 300" to try every seed from 1 to 300.

var _failures: int = 0
# A script error ends a check early without failing it, so each one signs off.
var _finished: int = 0
var _first: int = 1
var _last: int = 30

func _initialize() -> void:
	var asked := OS.get_cmdline_user_args()
	if asked.size() == 2:
		_first = int(asked[0])
		_last = int(asked[1])
	call_deferred("_run")

func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		push_error("FAILED: " + what)

func _run() -> void:
	_check_seeds()
	for world_seed in range(_first, _last + 1):
		_check_land(world_seed)
	_check_walled_in()
	_check(_finished == 2 + _last + 1 - _first, "every check ran to its end")
	if _failures == 0:
		print("LAND_OK")
	quit(1 if _failures > 0 else 0)

func _colony(world_seed: int) -> ColonySim:
	var sim := ColonySim.new()
	root.add_child(sim)
	sim.set_process(false)
	sim.new_colony(world_seed)
	return sim

func _ground(world_seed: int) -> Array[String]:
	var sim := _colony(world_seed)
	var ground: Array[String] = []
	for row in sim.tiles:
		for tile in row:
			ground.append("%s %s" % [tile["terrain"], tile["object"]])
	sim.free()
	return ground

func _check_seeds() -> void:
	_check(_ground(77) == _ground(77), "the same seed grows the same land")
	var lands: Array = []
	for world_seed in range(1, 9):
		lands.append(_ground(world_seed))
	for a in range(lands.size()):
		for b in range(a):
			var moved := 0
			var shores := 0
			for i in range(lands[a].size()):
				moved += int(lands[a][i] != lands[b][i])
				shores += int(lands[a][i].begins_with("water") != lands[b][i].begins_with("water"))
			_check(moved > 500 and shores > 40, "seeds %d and %d grow different land: %d tiles, %d of them shore" % [a + 1, b + 1, moved, shores])
	_finished += 1

func _check_land(world_seed: int) -> void:
	var sim := _colony(world_seed)
	var name := "seed %d: " % world_seed
	var hearth := sim._nearest_walkable(sim.tile_of(ColonySim.COLONY_CENTER))
	var reached := sim.reachable_from(hearth)
	for y in range(HFColonyLand.GLADE.position.y, HFColonyLand.GLADE.end.y):
		for x in range(HFColonyLand.GLADE.position.x, HFColonyLand.GLADE.end.x):
			var tile: Dictionary = sim.tiles[y][x]
			_check(str(tile["object"]).is_empty() and str(tile["terrain"]) != "water", name + "the clearing is open at %s" % Vector2i(x, y))
	for c in sim.colonists:
		_check(reached.has(sim.colonist_tile(c)), name + "%s can walk to the hearth" % c["name"])

	# Nothing worth fetching lies where nobody can go, and there is enough of it.
	var stock: Array = []
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			var cell := Vector2i(x, y)
			var goods := sim.object_def(sim.tiles[y][x])
			if goods.is_empty():
				continue
			var near := reached.has(cell) or (bool(goods["blocking"]) and reached.has(sim._best_adjacent_to_tile(cell, ColonySim.COLONY_CENTER)))
			_check(near or str(goods["resource"]) == "wood", name + "the %s at %s can be reached" % [goods["name"], cell])
			if near:
				stock.append([str(sim.tiles[y][x]["object"]), Vector2(cell).distance_to(ColonySim.COLONY_CENTER)])
	for promise in HFColonyLand.PROMISED:
		var held := stock.filter(func(entry): return entry[0] in promise[0] and entry[1] >= promise[2] and entry[1] <= promise[3]).size()
		_check(held >= int(promise[1]), name + "%d of %s, wanted %d" % [held, promise[0], promise[1]])

	# The sea and rivers of the world map reach the colony on the side they lie.
	var map := sim.realm.map
	var sailable := map.flood(map.first_sea(), true)
	var wet_sides := 0
	for side in HFRealmShore.SIDES:
		if not sailable.has(map.home + side):
			continue
		var wet := 0
		var length := sim.map_w if side.x == 0 else sim.map_h
		for along in range(length):
			for depth in range(16):
				var cell := Vector2i(along, depth) if side.x == 0 else Vector2i(depth, along)
				if side.x > 0:
					cell.x = sim.map_w - 1 - depth
				if side.y > 0:
					cell.y = sim.map_h - 1 - depth
				if HFRealmShore.is_water(sim, cell):
					wet += 1
					break
		wet_sides += int(wet > length * 0.8)
	_check(wet_sides >= 1, name + "the water on the world map is there on the ground")

	# People, boats and raiders can all come and go.
	_check(HFRealmShore.gates(sim, hearth).size() >= 2, name + "there are ways in on foot")
	for gate in HFRealmShore.gates(sim, hearth):
		_check(HFRealmShore.rim(sim, gate) <= 2, name + "they come in from the edge of the map, not %s" % gate)
	_check(HFRealmShore.road_in(sim, 0).size() > 6, name + "a caravan can walk in")
	for by_water in [true, false]:
		var landing := HFRealmShore.raid_landing(sim, by_water)
		_check(landing.x >= 0 and Vector2(landing).distance_to(ColonySim.COLONY_CENTER) >= 7.0, name + "raiders come from outside the clearing")
		_check(not sim._find_path(landing, HFRealmShore.stores_tile(sim, Vector2(landing))).is_empty(), name + "raiders can walk to the stores")
	for animal in sim.animals:
		_check(Vector2(animal["pos"]).distance_to(ColonySim.COLONY_CENTER) > 10.0, name + "wild animals start in the wilds")
	_check(sim.animals.size() == 3, name + "there is wildlife")

	var spots := 0
	var dock := Vector2i(-1, -1)
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			var spot := Vector2i(x, y)
			if sim.can_place_building("dock", spot).is_empty() and reached.has(spot):
				spots += 1
				if dock.x < 0 or Vector2(spot).distance_to(ColonySim.COLONY_CENTER) < Vector2(dock).distance_to(ColonySim.COLONY_CENTER):
					dock = spot
	_check(spots > 0, name + "there is somewhere to put a dock without clearing any land")
	if spots > 0:
		sim._add_building("dock", dock, true, false)
		_check(not sim._find_path(hearth, HFRealmShore.quay_tile(sim)).is_empty(), name + "colonists can walk to the dock")
		_check(HFRealmShore.berths(sim).size() >= 4, name + "boats have places to tie up: %d" % HFRealmShore.berths(sim).size())
		var route := HFRealmShore.boat_route(sim, 0)
		_check(route.size() >= 2 and not Rect2(0, 0, sim.map_w, sim.map_h).has_point(route[0]), name + "a boat sails in from beyond the map")
		for i in range(1, route.size()):
			_check(HFRealmShore.is_water(sim, sim.tile_of(route[i])), name + "a boat stays on the water")
	sim.free()
	_finished += 1

# A colony behind a wall still gets its newcomers, and they are not left outside it.
func _check_walled_in() -> void:
	var sim := _colony(5)
	for x in range(16, 31):
		for y in range(9, 23):
			if x in [16, 30] or y in [9, 22]:
				sim.tiles[y][x]["terrain"] = "water"
	var hearth := sim._nearest_walkable(sim.tile_of(ColonySim.COLONY_CENTER))
	_check(HFRealmShore.gates(sim, hearth).is_empty(), "the wall is shut")
	_check(HFRealmShore.raid_landing(sim, false).x < 0, "raiders find no way through a wall")
	var before := sim.colonists.size()
	for day in range(400):
		if sim.colonists.size() > before:
			break
		sim._roll_daily_event()
	_check(sim.colonists.size() > before, "a wanderer still arrives")
	_check(sim.reachable_from(hearth).has(sim.colonist_tile(sim.colonists[-1])), "the wanderer is let in")
	sim.free()
	_finished += 1
