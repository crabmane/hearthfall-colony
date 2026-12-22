class_name HearthfallWorld3D
extends Node3D
## The colony as a 3D diorama: terrain, models, light, camera and picking.
##
## One tile is one unit. Tile (x, y) sits at world (x, 0, y), so the sim's
## positions map straight onto the ground plane.

const REFRESH_INTERVAL := 0.25
const FOV := 38.0
const DEFAULT_YAW := PI * 0.25
const DEFAULT_PITCH := 0.9076
const DEFAULT_DISTANCE := 24.0
const MIN_DISTANCE := 7.0
const MAX_DISTANCE := 52.0
const MIN_PITCH := 0.38
const MAX_PITCH := 1.45
const MAX_LAMPS := 8
## How long a landed spell shows, and the share of that a firebolt spends in flight.
const SPELL_SECONDS := 1.1
const BOLT_SHARE := 0.35
const NIGHT_DARKNESS := 0.54
const PICK_CEILING := 3.0
const SKIRT_TOP := -0.5
const SKIRT_BOTTOM := -1.7

const GRASS_A := Color("#405b3d")
const GRASS_B := Color("#476442")
const GRASS_C := Color("#385235")
const PATH_A := Color("#65563e")
const PATH_B := Color("#726149")
const WATER_A := Color("#274b58")
const WATER_B := Color("#315e6c")
const SOIL_A := Color("#4d3b2b")
const SOIL_B := Color("#584431")
const SNOW := Color("#dbe3d4")
const ROCK := Color("#3a3b36")
const AMBER := Color("#efb35a")
const AMBER_LIGHT := Color("#ffd48a")
const VALID := Color("#a8c56f")
const INVALID := Color("#e06955")
const HOVER := Color("#e6d9b3")
const BACKDROP_IDLE := Color("#142219")
const BACKDROP_DAY := Color("#2f4a47")
const BACKDROP_NIGHT := Color("#080d12")
const AMBIENT_DAY := Color("#a9b8b4")
const AMBIENT_NIGHT := Color("#33456b")
const SUN_HIGH := Color("#fff1d6")
const SUN_LOW := Color("#ffb877")
const MOON := Color("#9db2e6")
const LAMP := Color("#ffb060")

const WATER_SHADER := "
shader_type spatial;
render_mode cull_disabled;
uniform vec3 deep : source_color;
uniform vec3 shallow : source_color;
varying vec3 world_position;
void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float swell = 0.25 + 0.2 * sin(TIME * 1.3 + world_position.x * 0.5 + world_position.z * 0.3);
	float ripple = 0.1 * sin(TIME * 0.9 - world_position.x * 1.7 + world_position.z * 2.3);
	ALBEDO = mix(deep, shallow, clamp(swell + ripple, 0.0, 1.0));
	ROUGHNESS = 0.22;
	SPECULAR = 0.6;
}
"

var sim: ColonySim
var camera: Camera3D
## Size of the on-screen area this world is shown in, in the caller's units.
var canvas_size := Vector2(1280.0, 720.0)
var hover_tile := Vector2i(-1, -1)
var selected_colonist_id: int = -1
var selected_building_id: int = -1
var tool_mode: String = ""
var build_key: String = ""
var anim_time: float = 0.0

var _target := Vector3(HFDefs.MAP_W * 0.5, 0.0, HFDefs.MAP_H * 0.5)
var _goal_target := Vector3(HFDefs.MAP_W * 0.5, 0.0, HFDefs.MAP_H * 0.5)
var _yaw := DEFAULT_YAW
var _goal_yaw := DEFAULT_YAW
var _pitch := DEFAULT_PITCH
var _goal_pitch := DEFAULT_PITCH
var _distance := DEFAULT_DISTANCE
var _goal_distance := DEFAULT_DISTANCE

var _terrain: MeshInstance3D
var _land_material: StandardMaterial3D
var _water_material: ShaderMaterial
var _nature: HFPartBatch
var _buildings: HFPartBatch
var _building_glow: HFPartBatch
var _blueprints: HFPartBatch
var _actors: HFPartBatch
var _actor_glow: HFPartBatch
var _ghosts: HFPartBatch
var _actor_sink: HFPartSink
var _ghost_sink: HFPartSink
var _sun: DirectionalLight3D
var _environment: Environment
var _lamps: Array[OmniLight3D] = []
var _lamp_flicker: Array[float] = []
var _refresh_age: float = 999.0
var _terrain_stamp: int = -1
var _nature_stamp: int = -1
var _building_stamp: int = -1
var _motion: Dictionary = {}
var _realm_layer := HFRealmLayer.new()
var _land_verts := PackedVector3Array()
var _land_normals := PackedVector3Array()
var _land_colors := PackedColorArray()
var _water_verts := PackedVector3Array()
var _water_normals := PackedVector3Array()

func _ready() -> void:
	camera = Camera3D.new()
	camera.fov = FOV
	camera.near = 0.3
	camera.far = 240.0
	add_child(camera)
	camera.current = true

	_environment = Environment.new()
	_environment.background_mode = Environment.BG_COLOR
	_environment.background_color = BACKDROP_IDLE
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_environment.ambient_light_color = AMBIENT_DAY
	_environment.ambient_light_energy = 0.7
	var world_environment := WorldEnvironment.new()
	world_environment.environment = _environment
	add_child(world_environment)

	_sun = DirectionalLight3D.new()
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	_sun.directional_shadow_max_distance = 90.0
	_sun.visible = false
	add_child(_sun)

	_land_material = StandardMaterial3D.new()
	_land_material.vertex_color_use_as_albedo = true
	_land_material.vertex_color_is_srgb = true
	_land_material.roughness = 1.0
	_land_material.metallic_specular = 0.0
	_land_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var water_shader := Shader.new()
	water_shader.code = WATER_SHADER
	_water_material = ShaderMaterial.new()
	_water_material.shader = water_shader
	_water_material.set_shader_parameter("deep", WATER_A)
	_water_material.set_shader_parameter("shallow", WATER_B)
	_terrain = MeshInstance3D.new()
	add_child(_terrain)

	_nature = _add_batch(HFPartBatch.Mode.LIT, true)
	_buildings = _add_batch(HFPartBatch.Mode.LIT, true)
	_building_glow = _add_batch(HFPartBatch.Mode.GLOW, false)
	_blueprints = _add_batch(HFPartBatch.Mode.GHOST, false)
	_actors = _add_batch(HFPartBatch.Mode.LIT, true)
	_actor_glow = _add_batch(HFPartBatch.Mode.GLOW, false)
	_ghosts = _add_batch(HFPartBatch.Mode.GHOST, false)
	_actor_sink = HFPartSink.new(_actors, _actor_glow)
	_ghost_sink = HFPartSink.new(_ghosts)

	for i in MAX_LAMPS:
		var lamp := OmniLight3D.new()
		lamp.light_color = LAMP
		lamp.visible = false
		add_child(lamp)
		_lamps.append(lamp)
		_lamp_flicker.append(float(i) * 1.7)
	_update_camera(1.0)

func _add_batch(mode: int, shadows: bool) -> HFPartBatch:
	var batch := HFPartBatch.new(mode, shadows)
	add_child(batch)
	return batch

# -----------------------------------------------------------------------------
# Public controls
# -----------------------------------------------------------------------------

func setup(colony_sim: ColonySim) -> void:
	sim = colony_sim
	_motion.clear()
	_terrain_stamp = -1
	_nature_stamp = -1
	_building_stamp = -1
	_refresh_age = REFRESH_INTERVAL
	clear_selection()
	hover_tile = Vector2i(-1, -1)
	_sun.visible = true

## Empties the world, for the title screen.
func clear() -> void:
	sim = null
	_terrain.mesh = null
	for batch: HFPartBatch in [_nature, _buildings, _building_glow, _blueprints, _actors, _actor_glow, _ghosts]:
		batch.begin()
		batch.commit()
	for lamp in _lamps:
		lamp.visible = false
	_sun.visible = false
	_environment.background_color = BACKDROP_IDLE
	_environment.fog_enabled = false

func set_hover(tile: Vector2i) -> void:
	hover_tile = tile

func set_tool(mode: String, key: String = "") -> void:
	tool_mode = mode
	build_key = key

func select_colonist(id: int) -> void:
	selected_colonist_id = id
	selected_building_id = -1

func select_building(id: int) -> void:
	selected_building_id = id
	selected_colonist_id = -1

func clear_selection() -> void:
	selected_colonist_id = -1
	selected_building_id = -1

func rotate_view(step: float) -> void:
	_goal_yaw += step

func adjust_tilt(amount: float) -> void:
	_goal_pitch = clampf(_goal_pitch + amount, MIN_PITCH, MAX_PITCH)

func reset_view() -> void:
	_goal_yaw = DEFAULT_YAW
	_goal_pitch = DEFAULT_PITCH
	_goal_distance = DEFAULT_DISTANCE

## Slides the view. `direction` is in screen terms: x right, y down.
func pan(direction: Vector2, delta: float) -> void:
	var right := Vector3(cos(_yaw), 0.0, -sin(_yaw))
	var toward := Vector3(sin(_yaw), 0.0, cos(_yaw))
	_set_goal_target(_goal_target + (right * direction.x + toward * direction.y) * _distance * 0.95 * delta)

## Zooms while keeping the ground under the cursor in place.
func zoom_at(factor: float, canvas_pos: Vector2) -> void:
	var before := _goal_distance
	_goal_distance = clampf(_goal_distance / factor, MIN_DISTANCE, MAX_DISTANCE)
	var anchor: Variant = ground_point(canvas_pos)
	if anchor == null:
		return
	var point: Vector3 = anchor
	_set_goal_target(point + (_goal_target - point) * (_goal_distance / before))

## Drags the ground from one cursor position to another.
func drag_pan(from_canvas: Vector2, to_canvas: Vector2) -> void:
	var from: Variant = ground_point(from_canvas)
	var to: Variant = ground_point(to_canvas)
	if from == null or to == null:
		return
	var shift: Vector3 = Vector3(from) - Vector3(to)
	_set_goal_target(_goal_target + shift)
	_target = _goal_target

## Turns the camera around the point it looks at.
func orbit(relative: Vector2) -> void:
	_goal_yaw -= relative.x * 0.006
	_goal_pitch = clampf(_goal_pitch + relative.y * 0.005, MIN_PITCH, MAX_PITCH)
	_yaw = _goal_yaw
	_pitch = _goal_pitch

## Points the camera: `yaw` turns it, `pitch` tilts it, `distance` zooms it.
func set_view(yaw: float, pitch: float, distance: float) -> void:
	_goal_yaw = yaw
	_goal_pitch = clampf(pitch, MIN_PITCH, MAX_PITCH)
	_goal_distance = clampf(distance, MIN_DISTANCE, MAX_DISTANCE)

func focus_on(tile_position: Vector2, snap: bool = false) -> void:
	_set_goal_target(Vector3(tile_position.x, 0.0, tile_position.y))
	if snap:
		_target = _goal_target
		_distance = _goal_distance
		_yaw = _goal_yaw
		_pitch = _goal_pitch
		_update_camera(1.0)

func _set_goal_target(point: Vector3) -> void:
	var width := float(sim.map_w if sim != null else HFDefs.MAP_W)
	var depth := float(sim.map_h if sim != null else HFDefs.MAP_H)
	_goal_target = Vector3(clampf(point.x, 0.0, width), 0.0, clampf(point.z, 0.0, depth))

# -----------------------------------------------------------------------------
# Screen and world
# -----------------------------------------------------------------------------

func _view_scale() -> Vector2:
	var view_size := Vector2(get_viewport().get_visible_rect().size)
	if canvas_size.x <= 0.0 or canvas_size.y <= 0.0:
		return Vector2.ONE
	return view_size / canvas_size

## Where the cursor's line of sight meets the plane at `height`; null if never.
func ground_point(canvas_pos: Vector2, height: float = 0.0) -> Variant:
	var point := canvas_pos * _view_scale()
	var from := camera.project_ray_origin(point)
	var direction := camera.project_ray_normal(point)
	if direction.y > -0.0001:
		return null
	return from + direction * ((height - from.y) / direction.y)

func screen_to_tile(canvas_pos: Vector2) -> Vector2i:
	var point: Variant = ground_point(canvas_pos)
	if point == null:
		return Vector2i(-1, -1)
	return Vector2i(floori(point.x), floori(point.z))

func world_to_canvas(point: Vector3) -> Vector2:
	return camera.unproject_position(point) / _view_scale()

func is_in_view(point: Vector3) -> bool:
	return not camera.is_position_behind(point)

func camera_distance() -> float:
	return _distance

## What the cursor points at. Standing things are hit where they stand, not
## where the ground behind them is, so a tree is picked by its canopy.
func pick(canvas_pos: Vector2, mode: String = "") -> Dictionary:
	var result := {"tile": Vector2i(-1, -1), "colonist_id": -1, "animal_id": -1, "building_id": -1, "visit_id": -1}
	if sim == null or sim.tiles.is_empty():
		return result
	var top: Variant = ground_point(canvas_pos, PICK_CEILING)
	var bottom: Variant = ground_point(canvas_pos, 0.0)
	if top == null or bottom == null:
		return result
	var from: Vector3 = top
	var to: Vector3 = bottom
	var ground_tile := Vector2i(floori(to.x), floori(to.z))
	result["tile"] = ground_tile
	if mode.begins_with("build:"):
		return result
	var span := from.distance_to(to)
	var nearest := span + 1.0
	var min_x := maxi(0, floori(minf(from.x, to.x)) - 1)
	var max_x := mini(sim.map_w - 1, floori(maxf(from.x, to.x)) + 1)
	var min_y := maxi(0, floori(minf(from.z, to.z)) - 1)
	var max_y := mini(sim.map_h - 1, floori(maxf(from.z, to.z)) + 1)
	var seen: Dictionary = {}
	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var tile: Dictionary = sim.tiles[y][x]
			var building_id := int(tile.get("building_id", -1))
			if building_id != -1:
				if seen.has(building_id):
					continue
				seen[building_id] = true
				var b := sim.get_building(building_id)
				if b.is_empty():
					continue
				var origin: Vector2i = b["origin"]
				var size: Vector2i = b["size"]
				var walls := AABB(Vector3(origin.x + 0.08, 0.0, origin.y + 0.08), Vector3(size.x - 0.16, HFModels.building_height(str(b["key"])), size.y - 0.16))
				var entry: Variant = walls.intersects_segment(from, to)
				if entry != null and from.distance_to(entry) < nearest:
					nearest = from.distance_to(entry)
					result["building_id"] = building_id
					result["tile"] = Vector2i(clampi(floori(entry.x), origin.x, origin.x + size.x - 1), clampi(floori(entry.z), origin.y, origin.y + size.y - 1))
				continue
			var key := str(tile.get("object", ""))
			if key.is_empty():
				continue
			var half := 0.42 if key in ["pine", "oak", "birch"] else 0.3
			var bounds := AABB(Vector3(x + 0.5 - half, 0.0, y + 0.5 - half), Vector3(half * 2.0, HFModels.object_height(key), half * 2.0))
			var touch: Variant = bounds.intersects_segment(from, to)
			if touch != null and from.distance_to(touch) < nearest:
				nearest = from.distance_to(touch)
				result["building_id"] = -1
				result["tile"] = Vector2i(x, y)
	var open_ground := nearest > span
	if open_ground:
		var under := sim.building_at(ground_tile) if _in_bounds(ground_tile) else {}
		if not under.is_empty():
			result["building_id"] = int(under["id"])
	var reach := nearest + 0.4
	for c in sim.colonists:
		var pos := Vector2(c["pos"])
		var along := _ray_reach(from, to, Vector3(pos.x, 0.1, pos.y), Vector3(pos.x, 0.8, pos.y), 0.32)
		if along >= 0.0 and along < reach:
			reach = along
			result["colonist_id"] = int(c["id"])
	if result["colonist_id"] == -1 and open_ground and _in_bounds(ground_tile):
		var standing := sim.colonist_at_tile(ground_tile)
		if not standing.is_empty():
			result["colonist_id"] = int(standing["id"])
	reach = nearest + 0.4
	for animal in sim.animals:
		var pos := Vector2(animal["pos"])
		# Anywhere near its middle will do, and so will a head or a tail that sticks out further.
		var radius := INF if _crosses_animal(animal, from, to) else 0.4
		var along := _ray_reach(from, to, Vector3(pos.x, 0.1, pos.y), Vector3(pos.x, 0.55, pos.y), radius)
		if along >= 0.0 and along < reach:
			reach = along
			result["animal_id"] = int(animal["id"])
	if result["animal_id"] == -1 and open_ground and _in_bounds(ground_tile):
		var grazing := sim.animal_at_tile(ground_tile)
		if not grazing.is_empty():
			result["animal_id"] = int(grazing["id"])
	reach = nearest + 0.6
	for v in sim.realm.visits:
		var pos := Vector2(v["pos"])
		var along := _ray_reach(from, to, Vector3(pos.x, 0.1, pos.y), Vector3(pos.x, 0.9, pos.y), 0.6 if bool(v["water"]) else 0.45)
		if along >= 0.0 and along < reach:
			reach = along
			result["visit_id"] = int(v["id"])
	return result

## How far along the sight line it passes within `radius` of a standing body,
## or -1 if it misses.
func _ray_reach(from: Vector3, to: Vector3, foot: Vector3, head: Vector3, radius: float) -> float:
	var points := Geometry3D.get_closest_points_between_segments(from, to, foot, head)
	if points.size() < 2 or points[0].distance_to(points[1]) > radius:
		return -1.0
	return from.distance_to(points[0])

## Whether the sight line crosses the animal where it is drawn, turned the way
## it faces.
func _crosses_animal(animal: Dictionary, from: Vector3, to: Vector3) -> bool:
	var motion: Dictionary = _motion.get("a%d" % int(animal["id"]), {})
	if motion.is_empty():
		return false
	var pos := Vector2(animal["pos"])
	var to_animal := Transform3D(Basis(Vector3.UP, float(motion["yaw"])), Vector3(pos.x, 0.0, pos.y)).affine_inverse()
	var size := HFModels.animal_size(str(animal.get("key", "rabbit")))
	var body := AABB(Vector3(-size.x * 0.5, 0.0, -size.z * 0.5), size).grow(0.05)
	return body.intersects_segment(to_animal * from, to_animal * to) != null

func _in_bounds(tile: Vector2i) -> bool:
	return sim != null and tile.x >= 0 and tile.y >= 0 and tile.x < sim.map_w and tile.y < sim.map_h

# -----------------------------------------------------------------------------
# Frame loop
# -----------------------------------------------------------------------------

func _process(delta: float) -> void:
	anim_time += delta
	_update_camera(delta)
	if sim == null or sim.tiles.is_empty():
		return
	_refresh_age += delta
	if _refresh_age >= REFRESH_INTERVAL:
		_refresh_age = 0.0
		_refresh_static()
	_update_light()
	_draw_actors(delta)

func _update_camera(delta: float) -> void:
	var blend := minf(1.0, delta * 10.0)
	_yaw = lerp_angle(_yaw, _goal_yaw, blend)
	_goal_yaw = _yaw + wrapf(_goal_yaw - _yaw, -PI, PI)
	_pitch = lerpf(_pitch, _goal_pitch, blend)
	_distance = lerpf(_distance, _goal_distance, blend)
	_target = _target.lerp(_goal_target, blend)
	var direction := Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	camera.position = _target + direction * _distance
	camera.basis = Basis.looking_at(-direction, Vector3.UP)

## 0 with no snow on the ground, 1 in deep cold.
func snow_level() -> float:
	if sim == null or sim.temperature >= 2.5:
		return 0.0
	return clampf((3.0 - sim.temperature) / 15.0, 0.0, 0.45) / 0.45

## How dark the world is: 0 at midday, about 0.54 at night, more in a storm.
func darkness() -> float:
	if sim == null:
		return 0.0
	var dark := 0.0
	var hour := float(sim.hour) + float(sim.minute) / 60.0
	if hour >= 20.0 or hour < 5.0:
		dark = NIGHT_DARKNESS
	elif hour >= 18.0:
		dark = lerpf(0.0, NIGHT_DARKNESS, (hour - 18.0) / 2.0)
	elif hour < 7.0:
		dark = lerpf(NIGHT_DARKNESS, 0.0, (hour - 5.0) / 2.0)
	if sim.weather == "storm":
		dark += 0.1
	elif sim.weather == "fog":
		dark += 0.06
	return dark

# -----------------------------------------------------------------------------
# Things that rarely change: terrain, nature, buildings
# -----------------------------------------------------------------------------

func _refresh_static() -> void:
	var snow := snow_level()
	var snow_step := int(round(snow * 4.0))
	var lit_windows := darkness() > 0.2
	var terrain_stamp := snow_step
	var nature_stamp := snow_step
	for y in sim.map_h:
		var row: Array = sim.tiles[y]
		for x in sim.map_w:
			var tile: Dictionary = row[x]
			terrain_stamp = terrain_stamp * 31 + hash(tile.get("terrain", "grass")) + int(tile.get("variant", 0))
			var occupied := int(tile.get("building_id", -1)) != -1
			nature_stamp = nature_stamp * 31 + hash(tile.get("object", "")) + (1 if occupied else 0)
	var building_stamp := snow_step * 2 + (1 if lit_windows else 0)
	for b in sim.buildings:
		var origin: Vector2i = b["origin"]
		building_stamp = building_stamp * 31 + hash(b["key"]) + int(b["id"]) * 17 + origin.x * 7 + origin.y * 13
		building_stamp = building_stamp * 31 + (1 if bool(b.get("built", false)) else 0) + (2 if float(b.get("burning", 0.0)) > 0.0 else 0) + (4 if bool(b.get("planted", false)) else 0)
		building_stamp = building_stamp * 31 + int(float(b.get("growth", 0.0)) / 5.0) + hash(b.get("crop", "grain"))
	var snow_shown := float(snow_step) / 4.0
	var terrain_changed := terrain_stamp != _terrain_stamp
	if terrain_changed:
		_terrain_stamp = terrain_stamp
		_build_terrain(snow_shown)
	if terrain_changed or nature_stamp != _nature_stamp:
		_nature_stamp = nature_stamp
		_build_nature(snow_shown)
	if building_stamp != _building_stamp:
		_building_stamp = building_stamp
		_build_buildings(snow_shown, lit_windows)
	_place_lamps()
	for key: String in _motion.keys():
		if float(_motion[key]["seen"]) < anim_time - 5.0:
			_motion.erase(key)

func _tile_height(x: int, y: int) -> float:
	if x < 0 or y < 0 or x >= sim.map_w or y >= sim.map_h:
		return SKIRT_BOTTOM
	match str(sim.tiles[y][x].get("terrain", "grass")):
		"water":
			return -0.16
	return 0.0

func _tile_color(terrain: String, variant: int, x: int, y: int, snow: float) -> Color:
	var color := GRASS_A
	match terrain:
		"water":
			return WATER_A
		"path":
			color = PATH_A if variant % 2 == 0 else PATH_B
		"soil":
			color = SOIL_A if variant % 2 == 0 else SOIL_B
		_:
			if variant == 1:
				color = GRASS_B
			elif variant == 2:
				color = GRASS_C
	var jitter := (HFModels.rand(x, y, 9) - 0.5) * 0.07
	color = color.lightened(jitter) if jitter > 0.0 else color.darkened(-jitter)
	return color.lerp(SNOW, snow * 0.6)

func _build_terrain(snow: float) -> void:
	_land_verts.clear()
	_land_normals.clear()
	_land_colors.clear()
	_water_verts.clear()
	_water_normals.clear()
	var sides := [
		[Vector2i(0, -1), Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, -1)],
		[Vector2i(0, 1), Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(0, 0, 1)],
		[Vector2i(-1, 0), Vector3(0, 0, 0), Vector3(0, 0, 1), Vector3(-1, 0, 0)],
		[Vector2i(1, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(1, 0, 0)],
	]
	for y in sim.map_h:
		for x in sim.map_w:
			var tile: Dictionary = sim.tiles[y][x]
			var terrain := str(tile.get("terrain", "grass"))
			var water := terrain == "water"
			var height := _tile_height(x, y)
			var color := _tile_color(terrain, int(tile.get("variant", 0)), x, y, snow)
			_quad(water, Vector3(x, height, y), Vector3(x + 1, height, y), Vector3(x + 1, height, y + 1), Vector3(x, height, y + 1), Vector3.UP, color)
			for side: Array in sides:
				var step: Vector2i = side[0]
				var edge_a: Vector3 = Vector3(x, 0, y) + side[1]
				var edge_b: Vector3 = Vector3(x, 0, y) + side[2]
				var normal: Vector3 = side[3]
				var outside := x + step.x < 0 or y + step.y < 0 or x + step.x >= sim.map_w or y + step.y >= sim.map_h
				var floor_height := _tile_height(x + step.x, y + step.y)
				if floor_height >= height:
					continue
				var bank := color.darkened(0.32)
				if not outside:
					_wall(edge_a, edge_b, height, floor_height, normal, bank)
					continue
				var rock := ROCK.lightened(HFModels.rand(x + step.x * 3, y + step.y * 3, 21) * 0.08)
				_wall(edge_a, edge_b, height, SKIRT_TOP, normal, bank)
				_wall(edge_a, edge_b, SKIRT_TOP, SKIRT_BOTTOM, normal, rock)
	var mesh := ArrayMesh.new()
	if not _land_verts.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _land_verts
		arrays[Mesh.ARRAY_NORMAL] = _land_normals
		arrays[Mesh.ARRAY_COLOR] = _land_colors
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _land_material)
	if not _water_verts.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _water_verts
		arrays[Mesh.ARRAY_NORMAL] = _water_normals
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _water_material)
	_terrain.mesh = mesh

func _wall(edge_a: Vector3, edge_b: Vector3, top: float, bottom: float, normal: Vector3, color: Color) -> void:
	_quad(false, Vector3(edge_a.x, top, edge_a.z), Vector3(edge_b.x, top, edge_b.z), Vector3(edge_b.x, bottom, edge_b.z), Vector3(edge_a.x, bottom, edge_a.z), normal, color)

## Adds one four-cornered face, wound so that it faces along `normal`.
func _quad(water: bool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3, color: Color) -> void:
	if (c - a).cross(b - a).dot(normal) < 0.0:
		var swap := b
		b = d
		d = swap
	var corners := PackedVector3Array([a, b, c, a, c, d])
	var normals := PackedVector3Array([normal, normal, normal, normal, normal, normal])
	if water:
		_water_verts.append_array(corners)
		_water_normals.append_array(normals)
		return
	_land_verts.append_array(corners)
	_land_normals.append_array(normals)
	_land_colors.append_array(PackedColorArray([color, color, color, color, color, color]))

func _build_nature(snow: float) -> void:
	_nature.begin()
	var sink := HFPartSink.new(_nature)
	for y in sim.map_h:
		for x in sim.map_w:
			var tile: Dictionary = sim.tiles[y][x]
			var key := str(tile.get("object", ""))
			var occupied := int(tile.get("building_id", -1)) != -1
			var ground := _tile_height(x, y)
			if occupied:
				continue
			if key.is_empty():
				if str(tile.get("terrain", "grass")) == "grass":
					sink.place(Vector3(x + 0.5, ground, y + 0.5), HFModels.rand(x, y, 3) * TAU)
					HFModels.grass_detail(sink, x, y, int(tile.get("variant", 0)), snow)
				continue
			var shift := Vector3(HFModels.rand(x, y, 11) - 0.5, 0.0, HFModels.rand(x, y, 12) - 0.5) * 0.3
			sink.place(Vector3(x + 0.5, ground, y + 0.5) + shift, HFModels.rand(x, y, 14) * TAU, 0.88 + HFModels.rand(x, y, 13) * 0.3)
			HFModels.nature(sink, key, x, y, snow)
	_nature.commit()

func _build_buildings(snow: float, lit_windows: bool) -> void:
	_buildings.begin()
	_building_glow.begin()
	_blueprints.begin()
	var solid := HFPartSink.new(_buildings, _building_glow)
	var plan := HFPartSink.new(_blueprints)
	for b in sim.buildings:
		var origin: Vector2i = b["origin"]
		var size: Vector2i = b["size"]
		var built := bool(b.get("built", false))
		var sink := solid if built else plan
		sink.tint = Color.WHITE
		if not built:
			sink.tint = Color(0.84, 0.9, 1.0, 0.42)
		elif float(b.get("burning", 0.0)) > 0.0:
			sink.tint = Color(1.0, 0.62, 0.45)
		sink.place(Vector3(origin.x + size.x * 0.5, 0.0, origin.y + size.y * 0.5), _facing(str(b["key"]), origin, size))
		HFModels.building(sink, str(b["key"]), float(size.x), float(size.y), b, lit_windows and built, snow, _gate_runs_along_x(origin))
		if not built:
			_outline(_building_glow, Rect2(Vector2(origin), Vector2(size)), 0.03, AMBER, 0.05)
	_buildings.commit()
	_building_glow.commit()
	_blueprints.commit()

func _is_barrier(tile: Vector2i) -> bool:
	if not _in_bounds(tile):
		return false
	var b := sim.building_at(tile)
	return not b.is_empty() and str(b.get("key", "")) in ["wall", "gate", "watchtower"]

## A dock turns to the water; everything else stands square.
func _facing(key: String, origin: Vector2i, size: Vector2i) -> float:
	if key != "dock":
		return 0.0
	var side := HFRealmShore.water_side(sim, Rect2i(origin, size))
	return atan2(float(side.x), float(side.y))

## A gate lines up with the wall it sits in.
func _gate_runs_along_x(origin: Vector2i) -> bool:
	if _is_barrier(origin + Vector2i.LEFT) or _is_barrier(origin + Vector2i.RIGHT):
		return true
	return not (_is_barrier(origin + Vector2i.UP) or _is_barrier(origin + Vector2i.DOWN))

# -----------------------------------------------------------------------------
# Light
# -----------------------------------------------------------------------------

func _update_light() -> void:
	var dark := darkness()
	var night := clampf(dark / NIGHT_DARKNESS, 0.0, 1.0)
	var hour := float(sim.hour) + float(sim.minute) / 60.0
	var day := clampf((hour - 5.0) / 15.0, 0.0, 1.0)
	var height := sin(day * PI)
	var heading := 2.9 + lerpf(-0.9, 0.9, day)
	var elevation := deg_to_rad(22.0 + 40.0 * height)
	var color := SUN_LOW.lerp(SUN_HIGH, clampf(height * 1.6, 0.0, 1.0))
	var energy := 1.25 * maxf(0.0, 1.0 - night * 2.0)
	if night > 0.5:
		heading = 2.3
		elevation = deg_to_rad(54.0)
		color = MOON
		energy = 0.42 * (night * 2.0 - 1.0)
	if sim.weather in ["storm", "rain", "overcast", "fog", "snow"]:
		energy *= 0.72
	var travel := Vector3(sin(heading) * cos(elevation), -sin(elevation), cos(heading) * cos(elevation))
	_sun.basis = Basis.looking_at(travel, Vector3.UP)
	_sun.light_color = color
	_sun.light_energy = energy
	_sun.shadow_enabled = energy > 0.05
	var backdrop := BACKDROP_DAY.lerp(BACKDROP_NIGHT, night)
	var foggy := sim.weather == "fog"
	if foggy:
		backdrop = Color("#8a9690").lerp(Color("#1c2428"), night)
	_environment.background_color = backdrop
	_environment.ambient_light_color = AMBIENT_DAY.lerp(AMBIENT_NIGHT, night)
	_environment.ambient_light_energy = lerpf(0.72, 0.62, night) - maxf(0.0, dark - NIGHT_DARKNESS)
	_environment.fog_enabled = foggy
	if foggy:
		_environment.fog_light_color = backdrop
		_environment.fog_density = 0.022
	for i in _lamps.size():
		var lamp := _lamps[i]
		if lamp.visible:
			var flicker := 0.88 + 0.12 * sin(anim_time * 5.0 + _lamp_flicker[i])
			lamp.light_energy = 1.8 * night * flicker

## Gives the few lamps to the lit buildings nearest the middle of the view.
func _place_lamps() -> void:
	var lit: Array = []
	if darkness() > 0.04:
		for b in sim.buildings:
			if not bool(b.get("built", false)):
				continue
			var def: Dictionary = HFDefs.BUILDINGS.get(str(b["key"]), {})
			if float(def.get("warmth", 0.0)) <= 0.0 and not bool(def.get("light", false)):
				continue
			var center := sim.building_center(b)
			lit.append([Vector2(_target.x, _target.z).distance_squared_to(center), center, float(def.get("warmth", 0.0)), str(b["key"]), int(b["id"])])
		lit.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for i in _lamps.size():
		var lamp := _lamps[i]
		lamp.visible = i < lit.size()
		if not lamp.visible:
			continue
		var entry: Array = lit[i]
		var center: Vector2 = entry[1]
		lamp.position = Vector3(center.x, 0.55 if str(entry[3]) == "campfire" else 1.3, center.y)
		lamp.omni_range = 3.2 + float(entry[2]) * 0.5
		_lamp_flicker[i] = float(int(entry[4]))

# -----------------------------------------------------------------------------
# Things that move: colonists, animals, piles, fire, selection, tools
# -----------------------------------------------------------------------------

func _draw_actors(delta: float) -> void:
	_actors.begin()
	_actor_glow.begin()
	_ghosts.begin()
	var sink := _actor_sink
	sink.tint = Color.WHITE
	_ghost_sink.tint = Color.WHITE
	var night := clampf(darkness() / NIGHT_DARKNESS, 0.0, 1.0)
	for pile in sim.piles:
		var tile: Vector2i = pile["tile"]
		sink.place(Vector3(tile.x + 0.5, _tile_height(tile.x, tile.y), tile.y + 0.6), HFModels.rand(tile.x, tile.y, 31) * 0.8)
		HFModels.pile(sink, str(pile.get("resource", "wood")), int(pile.get("qty", 0)))
	for c in sim.colonists:
		var pos := Vector2(c["pos"])
		var id := int(c["id"])
		var motion := _motion_for("c%d" % id, pos, delta)
		var yaw := float(motion["yaw"])
		var state := str(c.get("state", ""))
		var index := int(c.get("sprite_index", 0))
		var feet := Vector3(pos.x, 0.0, pos.y)
		if state == "sleeping":
			var turn := Basis(Vector3.UP, yaw)
			sink.xf = Transform3D(turn * Basis(Vector3.RIGHT, -PI * 0.5), feet + Vector3(0.0, 0.1, 0.0) + turn * Vector3(0.0, 0.0, 0.4))
			HFModels.colonist(sink, index, 0.0, false, false)
		else:
			var moving := float(motion["moving"]) > 0.0
			var cast: Dictionary = c.get("cast", {})
			var casting := not moving and not cast.is_empty() and not bool(cast.get("walking", false))
			if casting:
				var facing := sim.magic.target_pos(cast) - pos
				if facing.length() > 0.2:
					yaw = lerp_angle(yaw, atan2(facing.x, facing.y), minf(1.0, delta * 10.0))
					motion["yaw"] = yaw
			var phase := float(motion["phase"]) if moving else anim_time * 5.0 + float(id)
			var working := casting or state == "working" and not moving
			sink.place(feet, yaw)
			HFModels.colonist(sink, index, phase, moving, working)
			HFModels.class_gear(sink, str(c.get("class", "")), phase, moving, working)
			if casting:
				_draw_casting(feet, Color(str(HFClasses.spell(str(cast["spell"])).get("color", "#ffffff"))))
		if id == selected_colonist_id:
			_ring(feet, 0.42)
			for step in c.get("path", []):
				var at := Vector2(step) + Vector2(0.5, 0.5)
				_ghosts.add(HFPartBatch.Shape.BOX, Transform3D(Basis.from_scale(Vector3(0.12, 0.03, 0.12)), Vector3(at.x, 0.04, at.y)), Color(AMBER, 0.45))
	for animal in sim.animals:
		var pos := Vector2(animal["pos"])
		var motion := _motion_for("a%d" % int(animal["id"]), pos, delta)
		sink.place(Vector3(pos.x, 0.0, pos.y), float(motion["yaw"]))
		if bool(animal.get("raider", false)):
			_draw_raider(animal, motion)
			continue
		HFModels.animal(sink, str(animal.get("key", "rabbit")), float(motion["phase"]) if float(motion["moving"]) > 0.0 else anim_time * 3.0, float(motion["moving"]) > 0.0)
	for b in sim.buildings:
		if not bool(b.get("built", false)):
			continue
		var key := str(b["key"])
		var origin: Vector2i = b["origin"]
		var size: Vector2i = b["size"]
		var center := Vector3(origin.x + size.x * 0.5, 0.0, origin.y + size.y * 0.5)
		var id := int(b["id"])
		sink.place(center)
		_ghost_sink.place(center)
		if key == "campfire":
			HFModels.flames(sink, Vector3(0.0, 0.1, 0.0), 1.0, anim_time + float(id))
		var vent: Variant = HFModels.smoke_point(key, float(size.x), float(size.y))
		if vent != null:
			HFModels.smoke(_ghost_sink, vent, anim_time, id, night)
		var burning := float(b.get("burning", 0.0))
		if burning > 0.0:
			var roof := HFModels.building_height(key) * 0.7
			for i in 3:
				var spot := Vector3((float(i) - 1.0) * size.x * 0.28, roof, (HFModels.rand(id, i, 41) - 0.5) * size.y * 0.5)
				HFModels.flames(sink, spot, 1.3 + burning * 0.012, anim_time * 1.2 + float(i) * 1.9)
			HFModels.smoke(_ghost_sink, Vector3(0.0, roof + 0.4, 0.0), anim_time * 1.4, id + 7, 1.0)
	_realm_layer.draw(self, sim, sink, delta)
	_draw_spells()
	_draw_selection()
	_draw_tool()
	_actors.commit()
	_actor_glow.commit()
	_ghosts.commit()

func _draw_raider(raider: Dictionary, motion: Dictionary) -> void:
	var id := int(raider["id"])
	var moving := float(motion["moving"]) > 0.0
	var foe := sim.colonist_by_id(int(raider.get("target_id", -1)))
	var fighting := not moving and not foe.is_empty() and Vector2(foe["pos"]).distance_to(Vector2(raider["pos"])) < 1.6
	var phase := float(motion["phase"]) if moving else anim_time * (5.0 if fighting else 2.0) + float(id)
	HFRealmModels.raider(_actor_sink, id, sim.realm.color_of(sim.realm.faction(int(raider["faction"]))), phase, moving, fighting, not raider.get("loot", {}).is_empty())

## Motes that circle and climb around a colonist who is casting.
func _draw_casting(feet: Vector3, color: Color) -> void:
	_actor_sink.place(feet)
	for i in 6:
		var climb := fposmod(anim_time * 0.7 + float(i) / 6.0, 1.0)
		var angle := TAU * float(i) / 6.0 + anim_time * 3.0
		var size := 0.09 * (1.0 - climb * 0.6)
		_actor_sink.glow_ball(Vector3(cos(angle) * 0.36, 0.1 + climb * 0.95, sin(angle) * 0.36), Vector3(size, size, size), color)

## Spells that have just landed. Each is stamped when first seen, so it plays
## out at the same pace whatever the speed of the game.
func _draw_spells() -> void:
	for effect in sim.magic.effects:
		if not effect.has("seen"):
			effect["seen"] = anim_time
		var age := (anim_time - float(effect["seen"])) / SPELL_SECONDS
		if age < 0.0 or age >= 1.0:
			continue
		var def := HFClasses.spell(str(effect["spell"]))
		var color := Color(str(def["color"]))
		var from: Vector2 = effect["from"]
		var to: Vector2 = effect["to"]
		if str(effect["spell"]) == "firebolt" and age < BOLT_SHARE:
			for i in 4:
				var along := maxf(0.0, age / BOLT_SHARE - float(i) * 0.09)
				var at := from.lerp(to, along)
				var size := 0.24 - 0.045 * float(i)
				_actor_sink.place(Vector3(at.x, 0.55 + 0.25 * sin(along * PI), at.y))
				_actor_sink.glow_ball(Vector3.ZERO, Vector3(size, size, size), color if i > 0 else Color("#ffe2a0"))
			continue
		var spread := float(def.get("radius", 0.75)) * sqrt(age)
		var fade := 1.0 - age
		_actor_sink.place(Vector3(to.x, 0.0, to.y))
		for i in 12:
			var angle := TAU * float(i) / 12.0
			var out := Vector3(cos(angle), 0.0, sin(angle))
			_actor_sink.glow_box(out * spread + Vector3(0.0, 0.03, 0.0), Vector3(0.06, 0.04 * fade, 0.34 * fade * minf(1.0, spread)), color, -angle)
			var mote := 0.12 * fade
			_actor_sink.glow_ball(out * spread * 0.6 + Vector3(0.0, 0.15 + age * (0.7 + 0.5 * HFModels.rand(i, 2, 71)), 0.0), Vector3(mote, mote, mote), color)

## Remembers where a creature was last frame, to face it the way it walks.
func _motion_for(key: String, pos: Vector2, delta: float) -> Dictionary:
	if not _motion.has(key):
		_motion[key] = {"pos": pos, "yaw": HFModels.rand(hash(key), 0, 51) * TAU, "phase": 0.0, "moving": 0.0, "seen": anim_time}
	var motion: Dictionary = _motion[key]
	var step: Vector2 = pos - Vector2(motion["pos"])
	var travelled := step.length()
	if travelled > 0.0005 and travelled < 3.0:
		motion["yaw"] = lerp_angle(float(motion["yaw"]), atan2(step.x, step.y), minf(1.0, delta * 10.0))
		motion["phase"] = float(motion["phase"]) + travelled * 9.0
		motion["moving"] = 0.25
	else:
		motion["moving"] = maxf(0.0, float(motion["moving"]) - delta)
	motion["pos"] = pos
	motion["seen"] = anim_time
	return motion

func _draw_selection() -> void:
	if selected_building_id == -1:
		return
	var b := sim.get_building(selected_building_id)
	if b.is_empty():
		return
	var rect := Rect2(Vector2(b["origin"]), Vector2(b["size"]))
	_fill(rect, 0.02, Color(AMBER, 0.1))
	_outline(_actor_glow, rect, 0.03, AMBER, 0.06)
	_corners(rect, AMBER_LIGHT)

func _draw_tool() -> void:
	if not _in_bounds(hover_tile):
		return
	var tile_rect := Rect2(Vector2(hover_tile), Vector2.ONE)
	if tool_mode.begins_with("build:"):
		var size := HFDefs.building_size(build_key)
		var origin := hover_tile - Vector2i((size.x - 1) / 2, (size.y - 1) / 2)
		var valid := sim.can_place_building(build_key, origin).is_empty()
		var rect := Rect2(Vector2(origin), Vector2(size))
		var color := VALID if valid else INVALID
		_fill(rect, 0.02, Color(color, 0.22))
		_outline(_actor_glow, rect, 0.035, color, 0.06)
		_corners(rect, AMBER_LIGHT if valid else Color("#ff9a86"))
		_ghost_sink.tint = Color(1.0, 1.0, 1.0, 0.5) if valid else Color(1.0, 0.6, 0.55, 0.5)
		_ghost_sink.place(Vector3(origin.x + size.x * 0.5, 0.0, origin.y + size.y * 0.5), _facing(build_key, origin, size))
		HFModels.building(_ghost_sink, build_key, float(size.x), float(size.y), {"built": true, "id": 0}, false, 0.0, _gate_runs_along_x(origin))
		_ghost_sink.tint = Color.WHITE
	elif tool_mode == "gather":
		var color := INVALID if sim.object_def(sim.tile_at(hover_tile)).is_empty() else VALID
		_fill(tile_rect, 0.02, Color(color, 0.16))
		_outline(_actor_glow, tile_rect, 0.03, color, 0.04)
	elif tool_mode == "hunt":
		var color := Color("#8b8a7a") if sim.animal_at_tile(hover_tile).is_empty() else INVALID
		_fill(tile_rect, 0.02, Color(color, 0.16))
		_outline(_actor_glow, tile_rect, 0.03, color, 0.04)
	elif tool_mode == "demolish":
		var b := sim.building_at(hover_tile)
		var rect := tile_rect if b.is_empty() else Rect2(Vector2(b["origin"]), Vector2(b["size"]))
		if not b.is_empty():
			_fill(rect, 0.02, Color(INVALID, 0.24))
		_outline(_actor_glow, rect, 0.035, INVALID, 0.06 if not b.is_empty() else 0.04)
	elif tool_mode.begins_with("spell:"):
		_draw_spell_target(tool_mode.trim_prefix("spell:"), tile_rect)
	elif tool_mode.is_empty():
		_outline(_ghosts, tile_rect, 0.03, Color(HOVER, 0.32), 0.04)

## Marks what a spell would land on, in its color; gray where it would do nothing.
func _draw_spell_target(spell_id: String, tile_rect: Rect2) -> void:
	var def := HFClasses.spell(spell_id)
	var b := sim.building_at(hover_tile)
	var target := sim.magic.target_from_hit(str(def["target"]), {
		"tile": hover_tile,
		"animal_id": int(sim.animal_at_tile(hover_tile).get("id", -1)),
		"colonist_id": int(sim.colonist_at_tile(hover_tile).get("id", -1)),
		"building_id": int(b.get("id", -1)),
	})
	var useful := not target.is_empty() and sim.magic.refusal(spell_id, target).is_empty()
	var color := Color(str(def["color"])) if useful else Color("#8b8a7a")
	var rect := tile_rect
	if str(def["target"]) == "building" and not b.is_empty():
		rect = Rect2(Vector2(b["origin"]), Vector2(b["size"]))
	_fill(rect, 0.02, Color(color, 0.2))
	_outline(_actor_glow, rect, 0.03, color, 0.05)

## A flat tinted patch over part of the ground.
func _fill(rect: Rect2, height: float, color: Color) -> void:
	var center := rect.get_center()
	_ghosts.add(HFPartBatch.Shape.BOX, Transform3D(Basis.from_scale(Vector3(rect.size.x, 0.012, rect.size.y)), Vector3(center.x, height, center.y)), color)

## A thin line around part of the ground.
func _outline(batch: HFPartBatch, rect: Rect2, height: float, color: Color, width: float) -> void:
	var center := rect.get_center()
	for side: float in [-1.0, 1.0]:
		batch.add(HFPartBatch.Shape.BOX, Transform3D(Basis.from_scale(Vector3(rect.size.x + width, width, width)), Vector3(center.x, height, center.y + side * rect.size.y * 0.5)), color)
		batch.add(HFPartBatch.Shape.BOX, Transform3D(Basis.from_scale(Vector3(width, width, rect.size.y + width)), Vector3(center.x + side * rect.size.x * 0.5, height, center.y)), color)

## Short posts on the four corners, so a selection reads from any angle.
func _corners(rect: Rect2, color: Color) -> void:
	for x: float in [rect.position.x, rect.end.x]:
		for z: float in [rect.position.y, rect.end.y]:
			_actor_glow.add(HFPartBatch.Shape.BOX, Transform3D(Basis.from_scale(Vector3(0.09, 0.26, 0.09)), Vector3(x, 0.13, z)), color)

## A ring on the ground under the selected colonist.
func _ring(feet: Vector3, radius: float) -> void:
	_ghosts.add(HFPartBatch.Shape.CYL, Transform3D(Basis.from_scale(Vector3(radius * 2.0, 0.012, radius * 2.0)), feet + Vector3(0.0, 0.025, 0.0)), Color(AMBER, 0.2))
	for i in 12:
		var angle := TAU * float(i) / 12.0 + anim_time * 0.6
		var turn := Basis(Vector3.UP, -angle) * Basis.from_scale(Vector3(0.05, 0.03, 0.17))
		_actor_glow.add(HFPartBatch.Shape.BOX, Transform3D(turn, feet + Vector3(cos(angle) * radius, 0.035, sin(angle) * radius)), AMBER)

## How many parts each layer drew last, for tests.
func part_counts() -> Dictionary:
	return {
		"nature": _nature.part_count(),
		"buildings": _buildings.part_count() + _building_glow.part_count() + _blueprints.part_count(),
		"actors": _actors.part_count() + _actor_glow.part_count() + _ghosts.part_count(),
		"terrain": _land_verts.size() + _water_verts.size(),
	}
