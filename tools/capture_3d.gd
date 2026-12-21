extends SceneTree
## Saves pictures of the 3D world, for checking how it looks.
##
##   godot --path . --script tools/capture_3d.gd -- <output folder>
##
## Needs a real renderer, so run it without --headless.

const SEED := 20260

var _main: Node
var _sim: ColonySim
var _out := "user://captures"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out = args[0]
	DirAccess.make_dir_recursive_absolute(_out)
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)
	await process_frame
	_sim = ColonySim.new()
	_sim.name = "ColonySimulation"
	_main.add_child(_sim)
	_sim.new_colony(SEED)
	_main._activate_sim(_sim)
	_sim.set_process(false)
	_sim.set_speed(4)
	var hearth := _sim.building_center(_sim.buildings[_sim.buildings.size() - 1])
	var at := Vector2i(hearth)
	for plan: Array in [["cabin", Vector2i(3, -1)], ["longhouse", Vector2i(-5, -3)], ["farm_plot", Vector2i(3, 3)], ["cookhouse", Vector2i(-4, 2)], ["well", Vector2i(0, 4)], ["watchtower", Vector2i(6, -4)], ["wall", Vector2i(7, -4)], ["wall", Vector2i(8, -4)], ["gate", Vector2i(9, -4)], ["workshop", Vector2i(-2, -6)]]:
		var error := _sim.place_building(str(plan[0]), at + Vector2i(plan[1]))
		if not error.is_empty():
			print("capture: could not place ", plan[0], ": ", error)
	for c in _sim.colonists:
		_sim.set_priority(int(c["id"]), "build", 3)
	for i in 1500:
		_sim._process(0.2)
	print("capture: buildings=", _sim.buildings.size(), " built=", _sim.buildings.filter(func(b: Dictionary) -> bool: return bool(b.get("built", false))).size(), " weather=", _sim.weather, " temp=", _sim.temperature)
	var world: HearthfallWorld3D = _main.world
	world.focus_on(hearth, true)
	await _shot("day_overview", 12.0, PI * 0.25, 0.9076, 30.0, hearth)
	await _shot("day_close", 10.0, PI * 0.25, 0.75, 12.0, hearth)
	await _shot("day_turned", 15.5, PI * 1.1, 0.6, 16.0, hearth)
	await _shot("dusk", 19.0, PI * 0.25, 0.8, 16.0, hearth)
	await _shot("night", 23.0, PI * 0.25, 0.8, 16.0, hearth)
	await _shot("map", 12.0, PI * 0.25, 1.2, 52.0, Vector2(_sim.map_w, _sim.map_h) * 0.5)
	var rows: int = _main.world_pixel_rows
	_main.world_pixel_rows = 0
	await _shot("day_close_smooth", 10.0, PI * 0.25, 0.75, 12.0, hearth)
	await _shot("night_smooth", 23.0, PI * 0.25, 0.8, 16.0, hearth)
	_main.world_pixel_rows = rows
	_main._on_build_requested("cabin")
	world.select_colonist(int(_sim.colonists[0]["id"]))
	await _shot("hud", 12.0, PI * 0.25, 0.9076, 20.0, hearth, true)
	print("capture: done ", world.part_counts())
	quit()

func _shot(name: String, hour: float, yaw: float, pitch: float, distance: float, target: Vector2, with_hud: bool = false) -> void:
	var world: HearthfallWorld3D = _main.world
	_sim.time_min = floorf(_sim.time_min / 1440.0) * 1440.0 + hour * 60.0
	_sim._sync_calendar()
	_main.hud.visible = with_hud
	world.set_view(yaw, pitch, distance)
	world.focus_on(target, true)
	var until := Time.get_ticks_msec() + 700
	var frames := 0
	while Time.get_ticks_msec() < until or frames < 8:
		await process_frame
		frames += 1
	await RenderingServer.frame_post_draw
	var picture: Image = root.get_texture().get_image()
	var path := _out.path_join(name + ".png")
	picture.save_png(path)
	print("capture: ", path, " ", picture.get_size())
