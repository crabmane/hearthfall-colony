extends SceneTree

# Checks the wider world as the player meets it: the World screen's tabs, trading
# and sailing with its buttons, and the dock, boats, traders and raiders in 3D.
# Run with: godot --headless --path . --script tests/realm_screen_test.gd

const SEED := 20260

var _failures: int = 0
# A script error ends a check early without failing it, so each one signs off.
var _finished: int = 0
var _main
var _hud
var _sim: ColonySim

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		push_error("FAILED: " + what)

func _run() -> void:
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)
	await process_frame
	_sim = ColonySim.new()
	_main.add_child(_sim)
	_sim.new_colony(SEED)
	_main._activate_sim(_sim)
	_sim.set_process(false)
	_hud = _main.hud
	root.size = Vector2i(1280, 720)
	await process_frame
	await _check_tabs()
	await _check_world()
	await _check_trading()
	await _check_arrivals()
	await _check_sailing()
	await _check_demand()
	_check(_finished == 6, "every check ran to its end")
	if _failures == 0:
		print("REALM_SCREEN_OK")
	quit(1 if _failures > 0 else 0)

func _button(text: String, under: Node = null) -> Button:
	for node in (under if under != null else _hud.realm_screen).find_children("*", "Button", true, false):
		if str(node.text) == text and not node.is_queued_for_deletion():
			return node
	return null

func _press(text: String, under: Node = null) -> void:
	var button := _button(text, under)
	_check(button != null and not button.disabled, "%s can be pressed" % text)
	if button != null and not button.disabled:
		button.pressed.emit()
	await process_frame

func _from(stance: String, kind: String = "") -> Dictionary:
	for f in _sim.realm.living():
		if _sim.realm.stance(f) == stance and (kind.is_empty() or str(f["kind"]) == kind):
			return f
	return {}

func _visit(by_water: bool) -> Dictionary:
	_sim.realm._open_visit(_from("ally") if not _from("ally").is_empty() else _from("neutral"), {"water": by_water})
	return _sim.realm.visits[-1]

func _wait_for(v: Dictionary) -> void:
	for step in range(3000):
		if str(v["state"]) == "trading":
			return
		_sim.realm._update_visit(v, 0.1, 0.6)

func _check_tabs() -> void:
	_hud._on_rail_pressed("world")
	_check(_hud.realm_overlay.visible, "WORLD opens the world screen")
	_check(_main._modal_open(), "the world screen holds the keyboard and mouse")
	for tab in ["map", "factions", "trade", "boats", "chronicle"]:
		_hud.realm_screen.show_tab(tab)
		await process_frame
		_check(_hud.realm_screen.find_children("*", "Label", true, false).size() > 4, "the %s tab has something on it" % tab)
		_check(_hud.realm_screen.size.x <= 1160.0 and _hud.realm_screen.get_global_rect().end.y <= 720.0, "the %s tab fits the window" % tab)
	_check(_hud.handle_escape() and not _hud.realm_overlay.visible, "escape closes the world screen")
	_finished += 1

func _parts() -> int:
	await process_frame
	await process_frame
	return int(_main.world.part_counts()["actors"])

func _check_world() -> void:
	var world = _main.world
	for y in range(_sim.map_h):
		for x in range(_sim.map_w):
			if not _sim.has_built("dock") and _sim.can_place_building("dock", Vector2i(x, y)).is_empty():
				_sim._add_building("dock", Vector2i(x, y), true, false)
	_check(_sim.has_built("dock"), "there is room for a dock")
	var home := HFRealmShore.dock(_sim)
	var middle := Vector2(home["origin"]) + Vector2(home["size"]) * 0.5
	var yaw := HFRealmShore.dock_yaw(_sim)
	var jetty := Vector2i(middle + Vector2(sin(yaw), cos(yaw)) * 1.6)
	_check(str(_sim.tile_at(jetty).get("terrain", "")) == "water", "the jetty reaches over the water")
	var before: int = await _parts()
	_sim.realm._gain_boat("sloop", _from("neutral"))
	var with_boat: int = await _parts()
	_check(with_boat > before, "the colony's boat is drawn")
	var caravan := _visit(false)
	var ship := _visit(true)
	_check(await _parts() > with_boat, "traders are drawn on their way in")
	_wait_for(caravan)
	_wait_for(ship)
	await process_frame
	for v in [caravan, ship]:
		var pos := Vector2(v["pos"])
		world.set_view(PI * 0.25, 1.2, 12.0)
		world.focus_on(pos, true)
		await process_frame
		var hit: Dictionary = world.pick(world.world_to_canvas(Vector3(pos.x, 0.5, pos.y)))
		_check(int(hit["visit_id"]) == int(v["id"]), "a click finds the traders who came %s" % ("by boat" if v["water"] else "by road"))
		if int(hit["colonist_id"]) == -1:
			_main._handle_world_click(hit)
			_check(_hud.realm_overlay.visible and _hud.realm_screen._visit_id == int(v["id"]), "and opens a table with them")
			_hud._close_realm()
	var quiet: int = await _parts()
	HFRealmShore.spawn_raider(_sim, _from("hostile"), _sim.tile_of(middle))
	_check(await _parts() > quiet, "a raider is drawn")
	_sim.animals.pop_back()
	_sim.realm.visits.erase(caravan)
	_hud.show_building(int(home["id"]))
	await process_frame
	await _press("BOATS AND VOYAGES", _hud.inspector_panel)
	_check(_hud.realm_overlay.visible and _hud.realm_screen.tab == "boats", "the dock opens the boats tab")
	_finished += 1

func _check_trading() -> void:
	var realm := _sim.realm
	var screen = _hud.realm_screen
	var v: Dictionary = realm.visits[-1]
	var id := str(v["stock"].keys()[0])
	_sim.resources["wood"] = 400
	_sim.resources["cloth"] = 60
	screen.show_visit(int(v["id"]))
	screen._take = {id: 1}
	screen._built_for = ""
	screen.refresh()
	var had := int(_sim.resources.get(id, 0))
	await _press("ADD ENOUGH TO PAY")
	_check(not screen._give.is_empty(), "the screen works out a fair price")
	await _press("MAKE THE TRADE")
	_check(int(_sim.resources.get(id, 0)) == had + 1, "the goods change hands")
	_check(screen._give.is_empty() and screen._take.is_empty(), "the table is cleared after a trade")
	_finished += 1

func _row_for(id: String) -> bool:
	return _hud.realm_screen.find_children("*", "Label", true, false).any(func(label):
		return label.text == HFDefs.resource_name(id) and not label.is_queued_for_deletion())

# Goods that reach the stores while a tab is open can be picked right away.
func _check_arrivals() -> void:
	var screen = _hud.realm_screen
	var v: Dictionary = _sim.realm.visits[-1]
	var late := ""
	for id in HFRealmDefs.VALUES:
		if not v["stock"].has(id) and id != "wood":
			late = id
	_sim.resources["wood"] = 60
	for tab in ["trade", "boats"]:
		_sim.resources[late] = 0
		screen.show_tab(tab)
		var pile: Dictionary = screen._give if tab == "trade" else screen._cargo
		pile["wood"] = 7
		screen.refresh()
		_check(_row_for("wood") and not _row_for(late), "the %s tab lists what is in store" % tab)
		_sim.resources[late] = 9
		screen.refresh()
		_check(_row_for(late), "the %s tab lists goods as they arrive" % tab)
		_check(int(pile.get("wood", 0)) == 7, "and keeps what was already picked")
		pile[late] = 4
		var list = screen._scroll
		_sim.resources[late] = 0
		screen.refresh()
		_check(screen._scroll == list, "the %s tab holds still when a good runs out" % tab)
		_check(not pile.has(late), "and nothing that has run out stays picked")
		_sim.resources[late] = 9
		screen.refresh()
		_check(screen._scroll == list, "nor does it jump when the good comes back")
		pile[late] = 4
		_sim.resources[late] = 0
		_sim.realm.revision += 1
		screen.refresh()
		_check(not _row_for(late) and not pile.has(late), "a new list leaves out what is gone")
		pile.clear()
	await process_frame
	_finished += 1

func _check_sailing() -> void:
	var realm := _sim.realm
	var screen = _hud.realm_screen
	var boat: Dictionary = realm.boats[0]
	_sim.resources["wood"] = 60
	_sim.resources["food"] = 60
	screen.show_tab("boats")
	await process_frame
	screen._cargo = {"wood": 10}
	screen._built_for = ""
	screen.refresh()
	await _press("CAST OFF")
	_check(str(boat["state"]) == "away", "the boat sets sail from the screen")
	_check(int(_sim.resources["wood"]) == 50, "and takes its cargo aboard")
	for step in range(4000):
		if str(boat["state"]) == "docked" or realm.boats.is_empty():
			break
		realm.tick(1.6, 10.0)
	_check(realm.boats.is_empty() or str(boat["state"]) == "docked", "the voyage comes to an end")
	_finished += 1

func _check_demand() -> void:
	var realm := _sim.realm
	realm.demands.clear()
	realm._open_demand(_from("hostile"))
	for id in realm.demands[0]["goods"]:
		_sim.resources[id] = 500
	_hud._open_realm()
	_check(_hud.realm_screen.tab == "factions", "a demand is the first thing shown")
	await process_frame
	await _press("PAY FOR TEN QUIET DAYS")
	_check(realm.demands.is_empty(), "a demand can be paid from the screen")
	_finished += 1
