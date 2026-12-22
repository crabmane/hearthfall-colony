extends SceneTree
## Checks the 3D world: that it fills with content, and that pointing at the
## screen finds the right tile, building and colonist from any camera angle.
##
##   godot --headless --path . --script tests/world3d_test.gd

const SEED := 20260

var _failures: int = 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("WORLD3D_FAIL ", what)

func _run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var sim := ColonySim.new()
	sim.name = "ColonySimulation"
	main.add_child(sim)
	sim.new_colony(SEED)
	main._activate_sim(sim)
	sim.set_process(false)
	var world: HearthfallWorld3D = main.world
	await _resize(Vector2i(1280, 720))

	var counts := world.part_counts()
	_check(int(counts["terrain"]) >= sim.map_w * sim.map_h * 6, "terrain covers every tile")
	_check(int(counts["nature"]) > 100, "trees and rocks are drawn")
	_check(int(counts["buildings"]) > 0, "buildings are drawn")
	_check(int(counts["actors"]) > sim.colonists.size(), "colonists are drawn")

	var hearth: Dictionary = {}
	for b in sim.buildings:
		if str(b["key"]) == "campfire":
			hearth = b
	_check(not hearth.is_empty(), "the starting campfire exists")
	var center := sim.building_center(hearth)
	# The last view is in a window that is taller than it is wide.
	var views := [[PI * 0.25, 0.9076, 24.0, Vector2i(1280, 720)], [PI * 1.3, 0.5, 12.0, Vector2i(1280, 720)], [-PI * 0.6, 1.4, 40.0, Vector2i(1280, 720)], [PI * 0.25, 0.9076, 24.0, Vector2i(900, 1000)]]
	for view: Array in views:
		await _resize(view[3])
		world.set_view(view[0], view[1], view[2])
		world.focus_on(center, true)
		await process_frame
		var label := "yaw %.2f pitch %.2f in a %d by %d window" % [view[0], view[1], view[3].x, view[3].y]
		for offset: Vector2i in [Vector2i(0, 0), Vector2i(3, 1), Vector2i(-2, 4), Vector2i(1, -3)]:
			var tile := Vector2i(center) + offset
			var on_screen := world.world_to_canvas(Vector3(tile.x + 0.5, 0.0, tile.y + 0.5))
			_check(world.screen_to_tile(on_screen) == tile, "tile %s found on screen at %s" % [tile, label])
			_check(world.pick(on_screen, "build:cabin")["tile"] == tile, "build cursor lands on tile %s at %s" % [tile, label])
		var fire := world.pick(world.world_to_canvas(Vector3(center.x, 0.2, center.y)))
		_check(int(fire["building_id"]) == int(hearth["id"]), "campfire picked at %s" % label)

	await _resize(Vector2i(1280, 720))
	world.set_view(PI * 0.25, 0.9076, 14.0)
	var colonist: Dictionary = sim.colonists[0]
	var pos := Vector2(colonist["pos"])
	world.focus_on(pos, true)
	await process_frame
	var chest := world.pick(world.world_to_canvas(Vector3(pos.x, 0.45, pos.y)))
	_check(int(chest["colonist_id"]) != -1, "a colonist is picked by pointing at them")

	main._handle_world_click({"tile": Vector2i(center), "colonist_id": -1, "animal_id": -1, "building_id": int(hearth["id"])})
	_check(world.selected_building_id == int(hearth["id"]), "clicking a building selects it")
	main._handle_world_click({"tile": Vector2i(pos), "colonist_id": int(colonist["id"]), "animal_id": -1, "building_id": -1})
	_check(world.selected_colonist_id == int(colonist["id"]), "clicking a colonist selects them")

	var before := sim.buildings.size()
	var spot := Vector2i(-1, -1)
	for y in range(2, sim.map_h - 3):
		for x in range(2, sim.map_w - 3):
			if spot.x == -1 and sim.can_place_building("cabin", Vector2i(x, y)).is_empty():
				spot = Vector2i(x, y)
	_check(spot.x != -1, "there is room for a cabin")
	main._on_build_requested("cabin")
	world.focus_on(Vector2(spot) + Vector2(1.0, 1.0), true)
	await process_frame
	main._handle_world_click(world.pick(world.world_to_canvas(Vector3(spot.x + 0.5, 0.0, spot.y + 0.5)), main.tool_mode))
	_check(sim.buildings.size() == before + 1, "clicking the ground in build mode lays a blueprint")
	_check(Vector2i(sim.buildings[-1]["origin"]) == spot, "the blueprint lands where the cursor pointed")

	var far := world.camera_distance()
	world.zoom_at(1.5, world.canvas_size * 0.5)
	for i in 30:
		await process_frame
	_check(world.camera_distance() < far, "zooming in brings the camera closer")

	sim.time_min = floorf(sim.time_min / 1440.0) * 1440.0 + 23.0 * 60.0
	sim._sync_calendar()
	_check(world.darkness() >= HearthfallWorld3D.NIGHT_DARKNESS, "it is dark at 23:00")
	sim.time_min = floorf(sim.time_min / 1440.0) * 1440.0 + 12.0 * 60.0
	sim._sync_calendar()
	_check(world.darkness() < 0.2, "it is light at noon")

	await _check_input(main, sim, world)
	await _check_animals(sim, world)

	if _failures == 0:
		print("WORLD3D_OK")
	else:
		print("WORLD3D_FAILED ", _failures)
	quit(1 if _failures > 0 else 0)

# -----------------------------------------------------------------------------
# Mouse and keyboard, sent as real input events
# -----------------------------------------------------------------------------

func _resize(window: Vector2i) -> void:
	root.size = window
	for i in 3:
		await process_frame

func _send(event: InputEvent) -> void:
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await process_frame

func _button(button: MouseButton, canvas_pos: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = pressed
	event.position = root.get_final_transform() * canvas_pos
	event.global_position = event.position
	await _send(event)

func _click(button: MouseButton, canvas_pos: Vector2) -> void:
	await _button(button, canvas_pos, true)
	await _button(button, canvas_pos, false)

## One step of mouse travel, exactly as given.
func _move(canvas_pos: Vector2, relative: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = root.get_final_transform() * canvas_pos
	event.global_position = event.position
	event.relative = root.get_final_transform().basis_xform(relative)
	await _send(event)

## Rests the cursor on a spot with no button held. With a real display the game
## asks the display where the pointer is, so the pointer itself goes there too,
## and the display's own report of that move is let through before going on.
func _point_at(canvas_pos: Vector2) -> void:
	Input.warp_mouse(root.get_final_transform() * canvas_pos)
	await process_frame
	await process_frame
	await _move(canvas_pos, Vector2.ZERO)

func _key(keycode: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = pressed
	await _send(event)

func _tap(keycode: Key) -> void:
	await _key(keycode, true)
	await _key(keycode, false)

func _same_angle(a: float, b: float) -> bool:
	return absf(angle_difference(a, b)) < 0.001

func _check_input(main, sim: ColonySim, world: HearthfallWorld3D) -> void:
	main._cancel_tool()
	world.clear_selection()
	var colonist: Dictionary = sim.colonists[0]
	var pos := Vector2(colonist["pos"])
	world.set_view(PI * 0.25, 0.9076, 14.0)
	world.focus_on(pos, true)
	await process_frame
	var centre := world.canvas_size * 0.5

	# Left click selects, right click lets go.
	await _click(MOUSE_BUTTON_LEFT, world.world_to_canvas(Vector3(pos.x, 0.45, pos.y)))
	_check(world.selected_colonist_id == int(colonist["id"]), "a left click on a colonist selects them")
	_check(main.hud.inspector_panel.visible, "selecting a colonist opens the inspector")
	await _click(MOUSE_BUTTON_RIGHT, centre + Vector2(0.0, 120.0))
	_check(world.selected_colonist_id == -1, "a right click clears the selection")
	_check(not main.hud.inspector_panel.visible, "a right click closes the inspector")

	# In build mode the cursor follows the ground, and a right click backs out.
	main._on_build_requested("cabin")
	var tile := Vector2i(pos) + Vector2i(2, 2)
	var tile_point := world.world_to_canvas(Vector3(tile.x + 0.5, 0.0, tile.y + 0.5))
	await _point_at(tile_point)
	await process_frame
	_check(main.hover_tile == tile, "the build cursor follows the mouse")
	await _click(MOUSE_BUTTON_RIGHT, tile_point)
	_check(main.tool_mode == "", "a right click cancels the tool")

	# Dragging with the right button turns the camera and keeps the tool.
	main._on_build_requested("cabin")
	var yaw_before: float = world._goal_yaw
	await _button(MOUSE_BUTTON_RIGHT, centre, true)
	await _move(centre + Vector2(40.0, 0.0), Vector2(40.0, 0.0))
	await _move(centre + Vector2(80.0, 0.0), Vector2(40.0, 0.0))
	await _button(MOUSE_BUTTON_RIGHT, centre + Vector2(80.0, 0.0), false)
	_check(not _same_angle(world._goal_yaw, yaw_before), "a right drag turns the camera")
	_check(main.tool_mode == "build:cabin", "a right drag does not cancel the tool")
	await _move(centre, Vector2(-80.0, 0.0))
	var yaw_after: float = world._goal_yaw
	await _move(centre + Vector2(30.0, 0.0), Vector2(30.0, 0.0))
	_check(_same_angle(world._goal_yaw, yaw_after), "the camera stops turning once the button is up")
	# A hand is never perfectly still, so a small wobble is still a click.
	await _button(MOUSE_BUTTON_RIGHT, centre, true)
	await _move(centre + Vector2(2.0, 1.0), Vector2(2.0, 1.0))
	await _button(MOUSE_BUTTON_RIGHT, centre + Vector2(2.0, 1.0), false)
	_check(main.tool_mode == "", "a right click with a slight wobble still cancels the tool")

	# The wheel zooms in, then back out.
	var reach: float = world._goal_distance
	await _click(MOUSE_BUTTON_WHEEL_UP, centre)
	_check(world._goal_distance < reach, "wheel up zooms in")
	await _click(MOUSE_BUTTON_WHEEL_DOWN, centre)
	_check(is_equal_approx(world._goal_distance, reach), "wheel down zooms back out")

	# Dragging with the middle button carries the ground along with the cursor.
	world.focus_on(pos, true)
	await process_frame
	var grabbed: Variant = world.ground_point(centre)
	var drop := centre + Vector2(90.0, 40.0)
	await _button(MOUSE_BUTTON_MIDDLE, centre, true)
	await _move(drop, drop - centre)
	await _button(MOUSE_BUTTON_MIDDLE, drop, false)
	await process_frame
	_check(grabbed != null and world.world_to_canvas(grabbed).distance_to(drop) < 4.0, "a middle drag carries the ground with the cursor")
	var rest: Vector3 = world._goal_target
	await _move(centre, centre - drop)
	_check(world._goal_target.is_equal_approx(rest), "the ground stays put once the button is up")

	# Q and E turn the view an eighth at a time, R and F tilt it, 0 puts it back.
	var yaw: float = world._goal_yaw
	var pitch: float = world._goal_pitch
	await _tap(KEY_E)
	_check(_same_angle(world._goal_yaw, yaw + PI * 0.25), "E turns the view an eighth")
	await _tap(KEY_Q)
	_check(_same_angle(world._goal_yaw, yaw), "Q turns it back")
	await _tap(KEY_R)
	_check(is_equal_approx(world._goal_pitch, pitch + 0.1), "R tilts the view")
	await _tap(KEY_F)
	_check(is_equal_approx(world._goal_pitch, pitch), "F tilts it back")
	await _tap(KEY_R)
	await _tap(KEY_0)
	_check(_same_angle(world._goal_yaw, HearthfallWorld3D.DEFAULT_YAW), "0 turns the view back")
	_check(is_equal_approx(world._goal_pitch, HearthfallWorld3D.DEFAULT_PITCH), "0 tilts the view back")
	_check(is_equal_approx(world._goal_distance, HearthfallWorld3D.DEFAULT_DISTANCE), "0 zooms the view back")

	# Held keys slide the view the way they point on screen, from any angle.
	world.set_view(PI * 1.3, 0.7, 14.0)
	world.focus_on(pos, true)
	await process_frame
	for held: Array in [[KEY_D, Vector3.RIGHT, "D"], [KEY_W, Vector3.FORWARD, "W"], [KEY_LEFT, Vector3.LEFT, "Left"], [KEY_DOWN, Vector3.BACK, "Down"]]:
		var start: Vector3 = world._goal_target
		await _key(held[0], true)
		for i in 4:
			await process_frame
		await _key(held[0], false)
		var moved: Vector3 = world._goal_target - start
		var along: Vector3 = world.camera.global_transform.basis * (held[1] as Vector3)
		along.y = 0.0
		_check(moved.length() > 0.0001 and moved.normalized().dot(along.normalized()) > 0.95, "holding %s slides the view that way" % held[2])
		var stopped: Vector3 = world._goal_target
		await process_frame
		await process_frame
		_check(world._goal_target.is_equal_approx(stopped), "letting go of %s stops the view" % held[2])

# -----------------------------------------------------------------------------
# Animals
# -----------------------------------------------------------------------------

## Wherever an animal is drawn, a click finds it: head, antlers and tail too,
## whichever way it faces and however low the camera is.
func _check_animals(sim: ColonySim, world: HearthfallWorld3D) -> void:
	# An open field, so that nothing stands in front of the animal.
	for row: Array in sim.tiles:
		for tile: Dictionary in row:
			tile["object"] = ""
			tile["building_id"] = -1
	var batch := HFPartBatch.new()
	var sink := HFPartSink.new(batch)
	for key: String in HFDefs.ANIMALS:
		var size := HFModels.animal_size(key)
		var room := AABB(Vector3(-size.x * 0.5, 0.0, -size.z * 0.5), size).grow(0.04)
		for step in 9:
			batch.begin()
			sink.place(Vector3.ZERO)
			HFModels.animal(sink, key, TAU * step / 8.0, step > 0)
			for part in _parts(batch):
				_check(room.encloses(part * AABB(Vector3.ONE * -0.5, Vector3.ONE)), "the %s fits the size it is given, at step %d" % [key, step])

		sim.animals.clear()
		var animal: Dictionary = sim._spawn_animal(key, Vector2i(sim.map_w / 2, sim.map_h / 2))
		var id := int(animal["id"])
		var pos := Vector2(animal["pos"])
		for pitch: float in [HearthfallWorld3D.MIN_PITCH, HearthfallWorld3D.DEFAULT_PITCH, HearthfallWorld3D.MAX_PITCH]:
			for turn in 8:
				world.set_view(TAU * turn / 8.0, pitch, 14.0)
				world.focus_on(pos, true)
				await process_frame
				var label := "%s seen from yaw %.2f pitch %.2f" % [key, TAU * turn / 8.0, pitch]
				batch.begin()
				sink.place(Vector3(pos.x, 0.0, pos.y), float(world._motion["a%d" % id]["yaw"]))
				HFModels.animal(sink, key, 0.0, false)
				var missed := 0
				for part in _parts(batch):
					if int(world.pick(world.world_to_canvas(part.origin))["animal_id"]) != id:
						missed += 1
				_check(missed == 0, "every part of the %s can be clicked (%d cannot)" % [label, missed])
				# A near miss counts, so a small animal is no harder to click than
				# a big one, but the ground well to its left and right does not.
				var aside: Vector3 = world.camera.global_transform.basis.x
				for side: float in [-1.0, 1.0]:
					var near := world.world_to_canvas(Vector3(pos.x, 0.3, pos.y) + aside * side * 0.3)
					_check(int(world.pick(near)["animal_id"]) == id, "a click close by the %s finds it" % label)
					var beside := world.world_to_canvas(Vector3(pos.x, 0.0, pos.y) + aside * side * 1.3)
					_check(int(world.pick(beside)["animal_id"]) == -1, "the ground beside the %s is not the animal" % label)
	batch.free()

	# A tree in front of an animal hides it, and a boulder only hides its legs.
	sim.animals.clear()
	var stag: Dictionary = sim._spawn_animal("deer_stag", Vector2i(sim.map_w / 2, sim.map_h / 2))
	var stands := Vector2(stag["pos"])
	world.set_view(0.0, HearthfallWorld3D.MIN_PITCH, 14.0)
	world.focus_on(stands, true)
	await process_frame
	var in_front: Dictionary = sim.tiles[int(stands.y) + 1][int(stands.x)]
	var chest := world.world_to_canvas(Vector3(stands.x, 0.55, stands.y))
	in_front["object"] = "pine"
	_check(int(world.pick(chest)["animal_id"]) == -1, "an animal behind a tree is not clicked through it")
	in_front["object"] = "boulder"
	_check(int(world.pick(world.world_to_canvas(Vector3(stands.x, 1.2, stands.y)))["animal_id"]) == int(stag["id"]), "the head of an animal is clicked over a boulder")

## Where each part drawn into `batch` is.
func _parts(batch: HFPartBatch) -> Array[Transform3D]:
	var parts: Array[Transform3D] = []
	for shape: Array in batch._xforms:
		for part: Transform3D in shape:
			parts.append(part)
	return parts
