extends Control

const ORBIT_DRAG_THRESHOLD := 6.0

var sim: ColonySim
var world: HearthfallWorld3D
var overlay: HFWorldOverlay
var world_viewport: SubViewport
var world_view: TextureRect
## How many rows of chunky pixels the 3D picture is drawn with, to sit beside
## the pixel-art interface. 0 draws it smooth, at the window's full sharpness.
var world_pixel_rows: int = 360
var weather: WeatherOverlay
var hud: ColonyHUD
var world_layer: CanvasLayer
var hud_layer: CanvasLayer
var tool_mode: String = ""
var build_key: String = ""
var game_active: bool = false
var hover_tile := Vector2i(-1, -1)
var middle_dragging: bool = false
var right_dragging: bool = false
var right_drag_travel: float = 0.0
var previous_speed: int = 1

func _ready() -> void:
	RenderingServer.set_default_clear_color(Color("#0a100d"))
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)
	_build_layers()
	_connect_hud()
	if not HFDesktop.in_browser:
		get_tree().auto_accept_quit = false
		HFDesktop.open(get_window())
	hud.show_title(not ColonySim.saves().is_empty())
	set_process(true)

func _build_layers() -> void:
	# The world is 3D and lives in its own viewport, shown as a picture
	# underneath the flat weather and HUD layers.
	world_viewport = SubViewport.new()
	world_viewport.name = "WorldViewport"
	world_viewport.own_world_3d = true
	world_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	world_viewport.gui_disable_input = true
	world_viewport.size = Vector2i(1280, 720)
	add_child(world_viewport)
	world = HearthfallWorld3D.new()
	world.name = "World"
	world_viewport.add_child(world)
	world_layer = CanvasLayer.new()
	world_layer.layer = 0
	add_child(world_layer)
	world_view = TextureRect.new()
	world_view.name = "WorldView"
	world_view.texture = world_viewport.get_texture()
	world_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	world_view.stretch_mode = TextureRect.STRETCH_SCALE
	world_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	HFUI.full_rect(world_view)
	world_layer.add_child(world_view)
	overlay = HFWorldOverlay.new()
	overlay.name = "WorldLabels"
	HFUI.full_rect(overlay)
	world_layer.add_child(overlay)
	_fit_world_view()
	var weather_layer := CanvasLayer.new()
	weather_layer.layer = 5
	add_child(weather_layer)
	weather = WeatherOverlay.new()
	weather.name = "Weather"
	weather_layer.add_child(weather)
	hud_layer = CanvasLayer.new()
	hud_layer.layer = 10
	add_child(hud_layer)
	hud = ColonyHUD.new()
	hud.name = "ColonyHUD"
	hud_layer.add_child(hud)

## Keeps the 3D picture as sharp as the window it is shown in.
func _fit_world_view() -> void:
	var window := Vector2i(get_window().size)
	var block := maxi(1, roundi(float(window.y) / float(world_pixel_rows))) if world_pixel_rows > 0 else 1
	var chunky := block > 1
	var pixels := window / block
	pixels = Vector2i(maxi(pixels.x, 64), maxi(pixels.y, 64))
	if world_viewport.size != pixels:
		world_viewport.size = pixels
	world_viewport.msaa_3d = Viewport.MSAA_DISABLED if chunky else Viewport.MSAA_4X
	world_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if chunky else CanvasItem.TEXTURE_FILTER_LINEAR
	world.canvas_size = get_viewport_rect().size

func _connect_hud() -> void:
	hud.build_requested.connect(_on_build_requested)
	hud.order_requested.connect(_on_order_requested)
	hud.herb_order_requested.connect(_on_herb_order_requested)
	hud.cancel_requested.connect(_cancel_tool)
	hud.load_requested.connect(_load_colony)
	hud.new_colony_requested.connect(_start_new_colony)
	hud.continue_requested.connect(_continue_colony)
	hud.title_requested.connect(_return_to_title)
	hud.inspector_closed.connect(_on_inspector_closed)
	hud.colonist_selected.connect(_on_colonist_selected)
	hud.center_on_building_requested.connect(_center_on_building)
	hud.cloud_load_ready.connect(_on_cloud_load_ready)
	hud.full_screen_requested.connect(_toggle_full_screen)
	hud.quit_requested.connect(_save_and_quit.bind(ColonySim.SAVE_PATH))

# -----------------------------------------------------------------------------
# Game lifecycle
# -----------------------------------------------------------------------------

## A colony the player plays lives under the real sky (see RealWorld).
func _new_sim() -> ColonySim:
	var new_sim := ColonySim.new()
	new_sim.name = "ColonySimulation"
	new_sim.sky_source = RealWorld
	new_sim.mind_source = LocalMind
	add_child(new_sim)
	return new_sim

func _start_new_colony() -> void:
	var new_sim := _new_sim()
	new_sim.new_colony(0)
	_activate_sim(new_sim)
	hud.toast("Six survivors light the first hearth. Keep them alive.")
	_center_camera()

func _continue_colony() -> void:
	var new_sim := _new_sim()
	# A save cut short, as when the computer turns off, must not hide the older ones.
	for path in ColonySim.saves():
		if new_sim.load_game(path):
			_activate_sim(new_sim)
			hud.toast("Colony restored from the last save.")
			_center_camera()
			return
	new_sim.queue_free()
	hud.show_title(false)

func _activate_sim(new_sim: ColonySim) -> void:
	if sim != null and is_instance_valid(sim) and sim != new_sim:
		sim.queue_free()
	sim = new_sim
	sim.active = true
	if not sim.colony_fallen.is_connected(_on_colony_fallen):
		sim.colony_fallen.connect(_on_colony_fallen)
	if not sim.alert_raised.is_connected(_on_sim_alert):
		sim.alert_raised.connect(_on_sim_alert)
	if not sim.autosaved.is_connected(_on_cloud_autosave):
		sim.autosaved.connect(_on_cloud_autosave)
	world.setup(sim)
	overlay.setup(world, sim)
	weather.setup(sim)
	game_active = not sim.game_over
	hud.show_game(sim)
	if sim.game_over:
		game_active = false
		hud.show_game_over(sim.game_summary())
	_cancel_tool()

func _return_to_title() -> void:
	if sim != null:
		sim.set_speed(0)
		sim.active = false
	game_active = false
	_cancel_tool()
	world.clear_selection()
	hud.show_title(sim != null and sim.save_exists())

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and not HFDesktop.in_browser:
		_save_and_quit(ColonySim.EXIT_SAVE_PATH)

## Closes the game with the colony saved, or asks first if it cannot be saved.
func _save_and_quit(path: String) -> void:
	if not game_active or sim.save_game(path):
		_quit()
	else:
		hud.confirm_action("The colony could not be saved. Quit anyway? Progress since the last save will be lost.", _quit)

func _quit() -> void:
	HFDesktop.close(get_window())
	get_tree().quit()

func _load_colony() -> void:
	if sim == null:
		return
	if not FileAccess.file_exists(ColonySim.AUTOSAVE_PATH):
		hud.toast("There is no dawn autosave yet.", true)
		return
	_cancel_tool()
	if sim.load_game(ColonySim.AUTOSAVE_PATH):
		world.setup(sim)
		overlay.setup(world, sim)
		weather.setup(sim)
		hud.after_load()
		game_active = not sim.game_over
		if sim.game_over:
			hud.show_game_over(sim.game_summary())
		else:
			hud.toast("Colony loaded from the last autosave.")
		_center_camera()
	else:
		hud.toast("No valid colony save was found.", true)

func _on_colony_fallen() -> void:
	game_active = false
	if sim != null:
		sim.set_speed(0)
		hud.show_game_over(sim.game_summary())
		var summary := sim.game_summary()
		CloudServices.send_owner_event(
			"colony_game_over",
			"critical",
			"Colony lost",
			"A Hearthfall Colony settlement has entered game over.",
			{"day": int(summary.get("days", 0)), "population": int(summary.get("population", 0)), "deaths": int(summary.get("deaths", 0))}
		)

func _on_sim_alert(alert: Dictionary) -> void:
	var title := str(alert.get("title", "Colony alert"))
	var text := str(alert.get("text", ""))
	var haystack := (title + " " + text).to_lower()
	var severe_terms := ["fire", "predator", "wolf", "bear", "illness", "sick", "starvation", "starving", "frostbite"]
	var is_severe := str(alert.get("severity", "warning")) == "critical"
	for term in severe_terms:
		if haystack.contains(term):
			is_severe = true
			break
	if not is_severe:
		return
	CloudServices.send_owner_event(
		"severe_colony_alert",
		str(alert.get("severity", "warning")),
		title,
		text,
		{"day": sim.absolute_day, "clock": sim.colony_time_string()}
	)

func _on_cloud_autosave() -> void:
	if sim != null and CloudServices.is_signed_in():
		CloudServices.save_current(sim, "auto", "Dawn autosave")

func _on_cloud_load_ready(data: String) -> void:
	var target := sim
	var created := false
	if target == null or not is_instance_valid(target):
		target = _new_sim()
		created = true
	if target.deserialize_state(data):
		_activate_sim(target)
		hud.toast("Cloud colony restored.")
	else:
		if created:
			target.queue_free()
		hud.toast("That cloud save could not be restored.", true)

func _on_inspector_closed() -> void:
	world.clear_selection()

func _on_colonist_selected(id: int) -> void:
	world.select_colonist(id)

func _center_on_building(building_id: int) -> void:
	if sim == null:
		return
	var building := sim.get_building(building_id)
	if building.is_empty():
		return
	world.focus_on(sim.building_center(building))
	world.select_building(building_id)

func _center_camera() -> void:
	if sim == null:
		return
	world.reset_view()
	world.focus_on(Vector2(sim.map_w, sim.map_h) * 0.5, true)

# -----------------------------------------------------------------------------
# Input and tools
# -----------------------------------------------------------------------------

func _on_build_requested(key: String) -> void:
	build_key = key
	tool_mode = "build:" + key
	world.set_tool(tool_mode, key)
	hud.set_tool_state(tool_mode, key)
	Input.set_default_cursor_shape(Input.CURSOR_CROSS)

func _on_order_requested(tool: String) -> void:
	tool_mode = tool
	build_key = ""
	world.set_tool(tool, "")
	hud.set_tool_state(tool, "")
	Input.set_default_cursor_shape(Input.CURSOR_CROSS)

func _on_herb_order_requested() -> void:
	if sim == null:
		return
	var result := sim.queue_herb_order()
	hud.toast(result, not result.begins_with("Marked"))
	hud.orders_signature = ""

func _cancel_tool() -> void:
	tool_mode = ""
	build_key = ""
	world.set_tool("", "")
	if hud != null:
		hud.set_tool_state("", "")
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		if event.pressed and not event.echo:
			_handle_key(event as InputEventKey)
		return
	if not game_active:
		return
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.button_index == MOUSE_BUTTON_MIDDLE:
			middle_dragging = mouse_event.pressed
			return
		if mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_WHEEL_UP:
			world.zoom_at(1.1, mouse_event.position)
			return
		if mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			world.zoom_at(1.0 / 1.1, mouse_event.position)
			return
		if mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_LEFT:
			_handle_world_click(world.pick(mouse_event.position, tool_mode))
			return
		if mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_RIGHT:
			# Dragging turns the camera; a plain click cancels, on release.
			right_dragging = true
			right_drag_travel = 0.0
			return

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if middle_dragging:
			world.drag_pan(motion.position - motion.relative, motion.position)
		if right_dragging:
			right_drag_travel += motion.relative.length()
			if right_drag_travel > ORBIT_DRAG_THRESHOLD:
				world.orbit(motion.relative)
		return
	if not event is InputEventMouseButton or (event as InputEventMouseButton).pressed:
		return
	var button := (event as InputEventMouseButton).button_index
	if button == MOUSE_BUTTON_MIDDLE:
		middle_dragging = false
	elif button == MOUSE_BUTTON_RIGHT and right_dragging:
		right_dragging = false
		if right_drag_travel <= ORBIT_DRAG_THRESHOLD:
			_cancel_or_deselect()

func _cancel_or_deselect() -> void:
	if not tool_mode.is_empty():
		_cancel_tool()
		return
	world.clear_selection()
	if hud.inspector_panel.visible:
		hud.close_inspector()

func _toggle_full_screen() -> void:
	HFDesktop.set_full_screen(get_window(), not HFDesktop.is_full_screen(get_window()))

func _handle_key(event: InputEventKey) -> void:
	if HFDesktop.is_full_screen_key(event):
		_toggle_full_screen()
		return
	if not game_active:
		return
	match event.keycode:
		KEY_ESCAPE:
			hud.handle_escape()
		KEY_SPACE:
			if _modal_open():
				return
			if sim.speed > 0:
				previous_speed = sim.speed
				sim.set_speed(0)
			else:
				sim.set_speed(maxi(1, previous_speed))
		KEY_F6:
			if sim.save_game():
				hud.toast("Colony saved.")
			else:
				hud.toast("The colony could not be saved.", true)
		KEY_F10:
			_load_colony()
		KEY_1:
			if not _modal_open():
				sim.set_speed(1)
		KEY_2:
			if not _modal_open():
				sim.set_speed(2)
		KEY_3:
			if not _modal_open():
				sim.set_speed(4)
		KEY_4:
			if not _modal_open():
				sim.set_speed(0)
		KEY_Q:
			if not _modal_open():
				world.rotate_view(-PI * 0.25)
		KEY_E:
			if not _modal_open():
				world.rotate_view(PI * 0.25)
		KEY_R:
			if not _modal_open():
				world.adjust_tilt(0.1)
		KEY_F:
			if not _modal_open():
				world.adjust_tilt(-0.1)
		KEY_0:
			if not _modal_open():
				world.reset_view()

func _modal_open() -> bool:
	return hud.pause_overlay.visible or hud.help_overlay.visible or hud.work_overlay.visible or hud.game_over_overlay.visible or hud.confirm_overlay.visible or hud.cloud_overlay.visible or hud.advisor_overlay.visible or hud.sky_overlay.visible or hud.mind_screen.root.visible or hud.realm_overlay.visible

## Acts on what the cursor pointed at; `hit` comes from the world's pick().
func _handle_world_click(hit: Dictionary) -> void:
	if not game_active or sim == null:
		return
	var tile: Vector2i = hit.get("tile", Vector2i(-1, -1))
	var colonist_id := int(hit.get("colonist_id", -1))
	var animal_id := int(hit.get("animal_id", -1))
	var building_id := int(hit.get("building_id", -1))
	if tool_mode.begins_with("build:"):
		if not _tile_in_bounds(tile):
			return
		var key := build_key
		var size := HFDefs.building_size(key)
		var origin := tile - Vector2i((size.x - 1) / 2, (size.y - 1) / 2)
		var error := sim.place_building(key, origin)
		if error.is_empty():
			var def: Dictionary = HFDefs.BUILDINGS.get(key, {})
			hud.toast("%s blueprint laid." % str(def.get("name", "Structure")))
		else:
			hud.toast(error, true)
		return
	if tool_mode == "gather":
		if not _tile_in_bounds(tile):
			return
		var message := sim.mark_gather(tile)
		if message.begins_with("Marked") or message.begins_with("Gathering"):
			hud.toast(message)
		else:
			hud.toast(message, true)
		return
	if tool_mode == "hunt":
		if animal_id == -1:
			hud.toast("No animal there.", true)
		else:
			hud.toast(sim.mark_hunt(animal_id))
		return
	if tool_mode.begins_with("spell:"):
		var result := sim.magic.order(tool_mode.trim_prefix("spell:"), hit)
		hud.toast(str(result["text"]), not bool(result["ok"]))
		return
	if tool_mode == "demolish":
		var building := sim.get_building(building_id) if building_id != -1 else {}
		if building.is_empty():
			hud.toast("No building there.", true)
			return
		var def: Dictionary = HFDefs.BUILDINGS.get(str(building["key"]), {})
		hud.confirm_action("Dismantle the %s? Some materials will be recovered, but crops and stored work will be lost." % str(def.get("name", "structure")), func():
			var error := sim.demolish_building(building_id)
			if error.is_empty():
				world.clear_selection()
				if hud.inspector_panel.visible:
					hud.close_inspector()
				hud.toast("%s dismantled." % str(def.get("name", "Structure")))
			else:
				hud.toast(error, true)
		)
		return
	# No active order: inspect a colonist, then a visitor, a building, or the ground.
	if colonist_id != -1:
		world.select_colonist(colonist_id)
		hud.show_colonist(colonist_id)
		return
	if int(hit.get("visit_id", -1)) != -1:
		hud.show_visitor(int(hit["visit_id"]))
		return
	if building_id != -1:
		world.select_building(building_id)
		hud.show_building(building_id)
		return
	world.clear_selection()
	if hud.inspector_panel.visible:
		hud.close_inspector()

func _tile_in_bounds(tile: Vector2i) -> bool:
	return sim != null and tile.x >= 0 and tile.y >= 0 and tile.x < sim.map_w and tile.y < sim.map_h

func _mouse_over_ui() -> bool:
	var hovered := get_viewport().gui_get_hovered_control()
	var node: Node = hovered
	while node != null:
		if node == hud:
			return true
		node = node.get_parent()
	return false

# -----------------------------------------------------------------------------
# Camera and world hover
# -----------------------------------------------------------------------------

func _process(delta: float) -> void:
	if world == null:
		return
	_fit_world_view()
	if not game_active:
		return
	var pan := Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		pan.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		pan.x += 1.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		pan.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		pan.y += 1.0
	if pan != Vector2.ZERO and not _modal_open():
		world.pan(pan.normalized(), delta)
	hover_tile = Vector2i(-1, -1)
	if not _mouse_over_ui():
		hover_tile = world.pick(get_viewport().get_mouse_position(), tool_mode)["tile"]
	world.set_hover(hover_tile)
	hud.set_hover_info(sim.tile_hover_text(hover_tile) if _tile_in_bounds(hover_tile) else "")
