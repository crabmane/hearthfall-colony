class_name HFRealmMap
extends RefCounted

# The wider world's terrain, and the ways across it by land and by water.
# Terrain is one character per cell so it saves as a short string.

const SEA := "s"
const RIVER := "r"
const PLAINS := "p"
const FOREST := "f"
const MARSH := "m"
const HILLS := "h"
const MOUNTAIN := "M"
const SNOW := "w"

const SIDES: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

var w: int = HFRealmDefs.MAP_W
var h: int = HFRealmDefs.MAP_H
var cells: PackedStringArray = PackedStringArray()
var home := Vector2i(-1, -1)

var _land := AStarGrid2D.new()
var _water := AStarGrid2D.new()

func at(cell: Vector2i) -> String:
	if cell.x < 0 or cell.y < 0 or cell.x >= w or cell.y >= h:
		return SEA
	return cells[cell.y * w + cell.x]

func is_water(cell: Vector2i) -> bool:
	return at(cell) == SEA or at(cell) == RIVER

func inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < w and cell.y < h

func encode() -> String:
	return "".join(cells)

func decode(text: String, home_cell: Vector2i) -> bool:
	if text.length() != w * h or not inside(home_cell):
		return false
	cells = PackedStringArray()
	for i in range(text.length()):
		cells.append(text[i])
	home = home_cell
	_build_ways()
	return true

# Builds the land, its rivers and a home for the colony on navigable water.
func generate(rng: RandomNumberGenerator) -> bool:
	var height := FastNoiseLite.new()
	height.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	height.seed = rng.randi() & 0x7fffffff
	height.frequency = 0.05
	height.fractal_octaves = 4
	var damp := FastNoiseLite.new()
	damp.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	damp.seed = rng.randi() & 0x7fffffff
	damp.frequency = 0.07
	var tall: Array[float] = []
	cells = PackedStringArray()
	for y in range(h):
		for x in range(w):
			var nx := absf(float(x) / float(w - 1) * 2.0 - 1.0)
			var ny := absf(float(y) / float(h - 1) * 2.0 - 1.0)
			# Lower the rim so every world is ringed by sea.
			var rim := pow(maxf(nx, ny), 4.0) * 0.75
			var e := height.get_noise_2d(x, y) * 0.62 + 0.56 - rim
			tall.append(e)
			var wet := damp.get_noise_2d(x, y)
			var cold := float(y) / float(h) + damp.get_noise_2d(x + 300, y) * 0.12
			var kind := PLAINS
			if e < 0.38:
				kind = SEA
			elif e > 0.8:
				kind = MOUNTAIN
			elif e > 0.68:
				kind = HILLS
			elif cold < 0.17:
				kind = SNOW
			elif wet > 0.28 and e < 0.5:
				kind = MARSH
			elif wet > 0.02:
				kind = FOREST
			cells.append(kind)
	_run_rivers(rng, tall)
	if not _choose_home(rng):
		return false
	_build_ways()
	return true

func _run_rivers(rng: RandomNumberGenerator, tall: Array[float]) -> void:
	var springs: Array[Vector2i] = []
	for attempt in range(400):
		if springs.size() >= 6:
			break
		var cell := Vector2i(rng.randi_range(8, w - 9), rng.randi_range(6, h - 7))
		if tall[cell.y * w + cell.x] < 0.62:
			continue
		var clear := true
		for other in springs:
			if Vector2(other).distance_to(Vector2(cell)) < 9.0:
				clear = false
		if clear:
			springs.append(cell)
	for spring in springs:
		var here := spring
		var seen := {}
		var course: Array[Vector2i] = []
		for step in range(90):
			seen[here] = true
			if is_water(here):
				break
			course.append(here)
			var best := Vector2i(-1, -1)
			var low := 1e9
			for side in SIDES:
				var next: Vector2i = here + side
				if not inside(next) or seen.has(next):
					continue
				var level := tall[next.y * w + next.x] + rng.randf() * 0.03
				if level < low:
					low = level
					best = next
			if best.x < 0:
				break
			here = best
		# A stream that never reached water would strand its boats, so it is not drawn.
		if is_water(here):
			for cell in course:
				cells[cell.y * w + cell.x] = RIVER

func _choose_home(rng: RandomNumberGenerator) -> bool:
	var open_sea := flood(_first_sea(), true)
	var middle := Vector2(w, h) * 0.5
	var best := Vector2i(-1, -1)
	var best_score := -1e9
	for y in range(5, h - 5):
		for x in range(8, w - 8):
			var cell := Vector2i(x, y)
			if not at(cell) in [PLAINS, FOREST]:
				continue
			var beside := Vector2i(-1, -1)
			for side in SIDES:
				if open_sea.has(cell + side):
					beside = cell + side
			if beside.x < 0:
				continue
			var score := -Vector2(cell).distance_to(middle) + rng.randf() * 6.0
			if at(beside) == RIVER:
				score += 6.0
			if score > best_score:
				best_score = score
				best = cell
	home = best
	return best.x >= 0

func _first_sea() -> Vector2i:
	for x in range(w):
		if at(Vector2i(x, 0)) == SEA:
			return Vector2i(x, 0)
	return Vector2i(0, 0)

# Every cell joined to `from` by water, or by land.
func flood(from: Vector2i, by_water: bool) -> Dictionary:
	var found := {}
	if not inside(from) or is_water(from) != by_water:
		return found
	var edge: Array[Vector2i] = [from]
	found[from] = true
	while not edge.is_empty():
		var cell: Vector2i = edge.pop_back()
		for side in SIDES:
			var next: Vector2i = cell + side
			if inside(next) and not found.has(next) and is_water(next) == by_water:
				found[next] = true
				edge.append(next)
	return found

func _build_ways() -> void:
	for grid in [_land, _water]:
		grid.region = Rect2i(0, 0, w, h)
		grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
		grid.update()
	for y in range(h):
		for x in range(w):
			var cell := Vector2i(x, y)
			var kind := at(cell)
			_water.set_point_solid(cell, not is_water(cell))
			# Rivers can be forded, slowly. The sea cannot.
			_land.set_point_solid(cell, kind == SEA)
			var toil := 1.0
			match kind:
				RIVER, MARSH, HILLS:
					toil = 2.0
				MOUNTAIN:
					toil = 4.0
				FOREST, SNOW:
					toil = 1.3
			_land.set_point_weight_scale(cell, toil)

func land_path(from: Vector2i, to: Vector2i) -> Array:
	if not inside(from) or not inside(to) or at(from) == SEA or at(to) == SEA:
		return []
	return Array(_land.get_id_path(from, to))

# Boats leave from the water beside one place and tie up beside the other.
func water_path(from: Vector2i, to: Vector2i) -> Array:
	var best: Array = []
	for a in SIDES:
		if not inside(from + a) or not is_water(from + a):
			continue
		for b in SIDES:
			if not inside(to + b) or not is_water(to + b):
				continue
			var way := Array(_water.get_id_path(from + a, to + b))
			if not way.is_empty() and (best.is_empty() or way.size() < best.size()):
				best = way
	if best.is_empty():
		return []
	return [from] + best + [to]

func has_shore(cell: Vector2i) -> bool:
	for side in SIDES:
		if inside(cell + side) and is_water(cell + side):
			return true
	return false
