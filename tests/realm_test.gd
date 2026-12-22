extends SceneTree

# Checks the wider world: that every seed grows a playable one, that factions act
# on their own, and that trade, boats, raids and saves work.
# Run with: godot --headless --path . --script tests/realm_test.gd

const SEED := 20260
const SAVE := "user://realm_test.json"

var _failures: int = 0
# A script error ends a check early without failing it, so each one signs off.
var _finished: int = 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		push_error("FAILED: " + what)

func _run() -> void:
	_check_worlds()
	_check_shore()
	_check_trade()
	_check_boats()
	_check_diplomacy()
	_check_raid(false)
	_check_raid(true)
	_check_cut_off(false)
	_check_cut_off(true)
	_check_spells_on_raiders()
	_check_factions_act()
	_check_saves()
	_check(_finished == 12, "every check ran to its end")
	if _failures == 0:
		print("REALM_OK")
	quit(1 if _failures > 0 else 0)

func _colony(world_seed: int = SEED) -> ColonySim:
	var sim := ColonySim.new()
	root.add_child(sim)
	sim.set_process(false)
	sim.new_colony(world_seed)
	return sim

# Lets the wider world run without playing the colony itself, which is quick.
func _pass_days(sim: ColonySim, days: float) -> void:
	for step in range(int(days * 144.0)):
		sim.realm.tick(1.6, 10.0)

func _build_dock(sim: ColonySim) -> Dictionary:
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			if sim.can_place_building("dock", Vector2i(x, y)).is_empty():
				sim._add_building("dock", Vector2i(x, y), true, false)
				return sim.buildings[-1]
	return {}

func _first(sim: ColonySim, stance: String, kind: String = "") -> Dictionary:
	for f in sim.realm.living():
		if sim.realm.stance(f) == stance and (kind.is_empty() or str(f["kind"]) == kind):
			return f
	return {}

func _visit_from(sim: ColonySim, f: Dictionary, by_water: bool) -> Dictionary:
	sim.realm._open_visit(f, {"water": by_water})
	var v: Dictionary = sim.realm.visits[-1]
	for step in range(2000):
		if str(v["state"]) == "trading":
			break
		sim.realm._update_visit(v, 0.1, 0.6)
	return v

func _check_worlds() -> void:
	for world_seed in range(1, 13):
		var sim := _colony(world_seed)
		var realm := sim.realm
		var stances := {"hostile": 0, "neutral": 0, "ally": 0}
		var ports := 0
		for f in realm.living():
			stances[realm.stance(f)] += 1
			_check(not realm.holdings(f).is_empty(), "seed %d: %s hold land" % [world_seed, f["name"]])
		for s in realm.settlements:
			var friendly := realm.stance(realm.faction(int(s["faction"]))) != "hostile"
			if friendly and bool(s["port"]) and not realm.map.water_path(realm.map.home, s["cell"]).is_empty():
				ports += 1
		_check(int(stances["hostile"]) >= 2 and int(stances["neutral"]) >= 2 and int(stances["ally"]) >= 2, "seed %d has enemies, strangers and friends: %s" % [world_seed, stances])
		_check(ports >= 2, "seed %d has ports to sail to" % world_seed)
		_check(realm.chronicle.size() > 10, "seed %d has a history" % world_seed)
		sim.free()
	var one := _colony()
	var two := _colony()
	_check(JSON.stringify(one.realm.save_data()) == JSON.stringify(two.realm.save_data()), "the same seed grows the same world")
	one.free()
	two.free()
	_finished += 1

func _check_shore() -> void:
	var sim := _colony()
	for y in range(HFRealmShore.RIVER_LENGTH + 1):
		_check(str(sim.tiles[y][8]["terrain"]) == "water", "the river runs from the pond to the edge")
	_check(not sim.can_place_building("dock", Vector2i(24, 18)).is_empty(), "a dock cannot stand inland")
	var home := _build_dock(sim)
	_check(not home.is_empty(), "there is room for a dock")
	_check(HFRealmShore.touches_water(sim, Rect2i(Vector2i(home["origin"]), Vector2i(2, 2))), "the dock touches the water")
	_check(HFRealmShore.berths(sim).size() >= 4, "boats have places to tie up")
	var route := HFRealmShore.boat_route(sim, 0)
	_check(route.size() >= 2 and Vector2(route[0]).y < 0.0, "boats sail in from beyond the map")
	_check(HFRealmShore.road_in(sim, 0).size() > 6, "caravans have a way in")
	var quay := HFRealmShore.quay_tile(sim)
	_check(not sim._find_path(sim.tile_of(ColonySim.COLONY_CENTER), quay).is_empty(), "colonists can walk to the dock")
	sim.free()
	_finished += 1

func _check_trade() -> void:
	var sim := _colony()
	var realm := sim.realm
	var trader := _first(sim, "neutral", "traders")
	var v := _visit_from(sim, trader, false)
	_check(str(v["state"]) == "trading", "the caravan reaches the colony")
	_check(not v["stock"].is_empty(), "the caravan brought goods")
	var want: String = v["stock"].keys()[0]
	var held := sim.resource_qty(want)
	_check(not realm.make_deal(int(v["id"]), {"stone": 1}, {want: 1 if HFRealmDefs.value_of(want) > 2.0 else int(v["stock"][want])}).is_empty(), "an unfair offer is turned down")
	_check(sim.resource_qty(want) == held, "a refused offer moves nothing")
	_check(not realm.make_deal(int(v["id"]), {"wood": 9999}, {want: 1}).is_empty(), "nobody can offer what they do not have")
	sim.resources["wood"] = 80
	var before := float(trader["standing"])
	var error := realm.make_deal(int(v["id"]), {"wood": 40}, {want: 1})
	_check(error.is_empty(), "a fair offer is taken: " + error)
	_check(sim.resource_qty("wood") == (41 if want == "wood" else 40) and (want == "wood" or sim.resource_qty(want) == held + 1), "goods change hands")
	_check(float(trader["standing"]) > before, "good trade warms a faction")
	_check(realm.price(realm.seat(trader), "tools", true) > realm.price(realm.seat(trader), "tools", false), "traders buy low and sell high")
	for step in range(400):
		realm._update_visit(v, 1.0, 6.0)
	_check(realm.visits.is_empty(), "the caravan goes home again")
	sim.free()
	_finished += 1

func _check_boats() -> void:
	var sim := _colony()
	var realm := sim.realm
	var seller := _first(sim, "neutral", "traders")
	var v := _visit_from(sim, seller, false)
	v["boats"] = ["sloop"]
	sim.resources["wood"] = 400
	sim.resources["stone"] = 400
	_check(realm.make_deal(int(v["id"]), {"wood": 200, "stone": 100}, {}, "sloop").contains("dock"), "a boat needs a dock")
	_build_dock(sim)
	_check(realm.free_berths() == HFRealm.BOATS_PER_DOCK, "a dock has two berths")
	var error := realm.make_deal(int(v["id"]), {"wood": 200, "stone": 100}, {}, "sloop")
	_check(error.is_empty(), "a boat can be bought: " + error)
	_check(realm.boats.size() == 1 and not "sloop" in v["boats"], "the boat now belongs to the colony")
	var b: Dictionary = realm.boats[0]
	var ports := realm.ports_for(b)
	_check(not ports.is_empty(), "there are ports to sail to")
	sim.resources["wood"] = 100
	sim.resources["berries"] = 20
	var port := int(ports[0]["settlement"])
	_check(realm.send_boat(int(b["id"]), port, {"wood": 99}, []).contains("28"), "a boat only carries what fits")
	_check(not realm.send_boat(int(b["id"]), port, {}, []).is_empty(), "an empty boat stays home")
	var tools := sim.resource_qty("tools")
	var food := sim.food_units()
	# Keep corsairs and storms out of this one so the numbers are the trade's own.
	for f in realm.living():
		if realm.stance(f) == "hostile":
			f["truce_until"] = 1e9
	error = realm.send_boat(int(b["id"]), port, {"wood": 28}, ["tools", "coal", "ore", "stone"])
	_check(error.is_empty(), "a loaded boat sets sail: " + error)
	_check(sim.resource_qty("wood") == 72 and sim.food_units() == food - 3, "cargo and food for the crew leave the stores")
	_check(not realm.send_boat(int(b["id"]), port, {"wood": 5}, []).is_empty(), "a boat at sea cannot be sent again")
	var worth := HFRealmDefs.worth(sim.resources)
	for day in range(12):
		if str(b["state"]) == "docked":
			break
		_pass_days(sim, 1.0)
	_check(str(b["state"]) == "docked", "the boat comes home")
	_check(int(sim.stats.get("voyages", 0)) == 1, "the voyage is counted")
	_check(HFRealmDefs.worth(sim.resources) > worth or not sim.piles.is_empty() or sim.resource_qty("tools") > tools, "the boat brings goods back")
	b["condition"] = 10.0
	_check(realm.send_boat(int(b["id"]), port, {"wood": 5}, []).contains("Repair"), "a wreck will not sail")
	_check(realm.repair_boat(int(b["id"])).is_empty() and float(b["condition"]) == 100.0, "wood mends a boat")
	sim.free()
	_finished += 1

func _check_diplomacy() -> void:
	var sim := _colony()
	var realm := sim.realm
	var enemy := _first(sim, "hostile", "raiders")
	var kept := int(enemy["id"])
	enemy["standing"] = -36.0
	sim.resources["meal"] = 40
	_check(realm.send_gift(kept).is_empty(), "a gift can be sent to an enemy")
	_check(realm.stance(enemy) == "neutral", "a gift can end a quarrel")
	_check(not realm.send_gift(kept).is_empty(), "gifts cannot be sent every day")
	realm._adjust_standing(enemy, 80.0)
	_check(realm.stance(enemy) == "ally", "an old enemy can become an ally")
	_check(realm.ask_help(kept).is_empty(), "an ally answers a call for help")
	var stranger := _first(sim, "neutral")
	_check(not realm.ask_help(int(stranger["id"])).is_empty(), "a stranger does not")
	var bully := _first(sim, "hostile")
	realm._open_demand(bully)
	_check(realm.demands.size() == 1, "an enemy can demand tribute")
	var goods: Dictionary = realm.demands[0]["goods"]
	var first_good: String = goods.keys()[0]
	var held := sim.resource_qty(first_good)
	_check(realm.pay_demand(int(realm.demands[0]["id"])).is_empty(), "tribute can be paid")
	_check(sim.resource_qty(first_good) == held - int(goods[first_good]), "tribute leaves the stores")
	_check(float(bully["truce_until"]) > realm.day, "tribute buys quiet")
	sim.free()

# Raiders walk in, and the colony plays on for real until they are gone.
	_finished += 1

func _check_raid(by_water: bool) -> void:
	var sim := _colony()
	var realm := sim.realm
	var bully := _first(sim, "hostile", "corsairs" if by_water else "raiders")
	var stock := HFRealmDefs.worth(sim.resources)
	realm._start_raid(bully, {"water": by_water, "size": 3})
	_check(realm._raiders().size() == 3, "three raiders arrive")
	for step in range(6000):
		if realm.raid.is_empty():
			break
		sim._process(0.05)
	_check(realm.raid.is_empty() and realm._raiders().is_empty(), "the raid ends")
	_check(int(sim.stats.get("raiders", 0)) > 0 or HFRealmDefs.worth(sim.resources) < stock, "raiders are fought or get away with something")
	_check(sim.colonists.size() >= 4, "a small raid does not wipe out the colony")
	_check(float(bully["truce_until"]) > realm.day, "raiders rest after a raid")
	sim.free()
	_finished += 1

# Raiders whose way back is gone leave by another edge. Shut in, they are gone once
# the raid's time is up. Either way the raid ends, so the next one can come.
func _check_cut_off(shut_in: bool) -> void:
	var sim := _colony()
	var realm := sim.realm
	realm._start_raid(_first(sim, "hostile", "raiders"), {"water": false, "size": 1})
	var raider: Dictionary = realm._raiders()[0]
	var spot := sim._nearest_walkable(Vector2i(28, 20))
	raider["pos"] = Vector2(spot) + Vector2(0.5, 0.5)
	raider["fleeing"] = true
	var around: Vector2i = spot if shut_in else realm.raid["exit"]
	var reach := 1 if shut_in else 5
	for y in range(around.y - reach, around.y + reach + 1):
		for x in range(around.x - reach, around.x + reach + 1):
			if sim._tile_in_bounds(Vector2i(x, y)) and Vector2i(x, y) != spot:
				sim.tiles[y][x]["terrain"] = "water"
	var left := 0.0
	for step in range(4000):
		if realm.raid.is_empty():
			break
		left = float(realm.raid["left"])
		sim._update_animals(0.1, 0.6)
		realm._update_raid(0.6)
	_check(realm.raid.is_empty() and realm._raiders().is_empty(), "a raid ends with the raiders %s" % ("shut in" if shut_in else "cut off from their landing"))
	_check(left <= 1.0 if shut_in else left > 300.0, "they %s" % ("wait for an opening first" if shut_in else "walk out another way"))
	_check(int(sim.stats.get("raiders", 0)) == 0, "nobody had to bring them down")
	sim.free()
	_finished += 1

# Raiders are people: fire stops them, but the spell that calms beasts does not
# touch them. A calmed raider would go on fighting while no one fought back.
func _check_spells_on_raiders() -> void:
	var sim := _colony()
	var realm := sim.realm
	sim.magic.auto_cast = false
	realm._start_raid(_first(sim, "hostile", "raiders"), {"water": false, "size": 1})
	var raider: Dictionary = realm._raiders()[0]
	var hit := {"animal_id": int(raider["id"])}
	for spell_id: String in ["calm_beast", "firebolt"]:
		var def := HFClasses.spell(spell_id)
		var caster: Dictionary = sim.colonists.filter(func(c): return str(c["class"]) == str(def["class"]))[0]
		caster["class_xp"][str(def["class"])] = HFClasses.xp_for_level(int(def["level"]))
		caster["mana"] = HFClasses.max_mana(caster)
		raider["pos"] = Vector2(caster["pos"]) + Vector2(1.0, 0.0)
		if spell_id == "calm_beast":
			_check(not bool(sim.magic.order(spell_id, hit)["ok"]), "a raider cannot be calmed like a beast")
			sim.magic.cancel_cast(caster)
			sim.magic._cast_unasked(caster)
			_check(caster["cast"].is_empty(), "and no druid tries it unasked")
			continue
		raider["loot"] = {"wood": 3}
		var lying := _lying_about(sim, "wood")
		for cast in 12:
			if realm._raiders().is_empty():
				break
			caster["mana"] = HFClasses.max_mana(caster)
			_check(bool(sim.magic.order(spell_id, hit)["ok"]), "a mage can burn a raider")
			for step in 60:
				sim.magic.tick(caster, 0.05, 0.0)
		_check(realm._raiders().is_empty() and int(realm.raid["downed"]) == 1, "fire brings a raider down")
		_check(_lying_about(sim, "wood") == lying + 3, "who drops what they took")
		_check(int(sim.stats.get("hunts", 0)) == 0, "and is not counted as game")
	sim.free()
	_finished += 1

func _lying_about(sim: ColonySim, resource: String) -> int:
	var total := 0
	for pile in sim.piles:
		if str(pile["resource"]) == resource:
			total += int(pile["qty"])
	return total

func _check_factions_act() -> void:
	var sim := _colony(7)
	var realm := sim.realm
	var last := {}
	for f in realm.living():
		last[int(f["id"])] = str(f["last"])
	var seen := {}
	for day in range(60):
		_pass_days(sim, 1.0)
		for party in realm.parties:
			seen[str(party["kind"])] = true
	_check(seen.has("goods") and seen.has("call"), "factions trade with each other and with the colony: %s" % [seen.keys()])
	_check(seen.has("demand") or seen.has("raid"), "enemies move against the colony")
	var changed := 0
	for f in realm.factions:
		if last.has(int(f["id"])) and str(f["last"]) != str(last[int(f["id"])]):
			changed += 1
	_check(changed >= 5, "factions keep making their own choices")
	_check(realm.visits.size() + realm.parties.size() < 40, "the roads do not fill up")
	sim.free()

# The wider world as it reads after a trip through a save file.
	_finished += 1

func _as_saved(sim: ColonySim) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(sim.realm.save_data())))

func _check_saves() -> void:
	var sim := _colony()
	_build_dock(sim)
	sim.realm._gain_boat("rowboat", _first(sim, "neutral"))
	_pass_days(sim, 9.0)
	_visit_from(sim, _first(sim, "ally"), true)
	sim.realm._start_raid(_first(sim, "hostile"), {"water": false, "size": 2})
	var before := _as_saved(sim)
	_check(sim.save_game(SAVE), "the colony saves")
	var copy := ColonySim.new()
	root.add_child(copy)
	copy.set_process(false)
	_check(copy.load_game(SAVE), "the colony loads")
	_check(_as_saved(copy) == before, "the wider world is the same after loading")
	_check(copy.realm._raiders().size() == 2, "raiders are still there after loading")
	for step in range(300):
		copy._process(0.05)
	_check(copy.realm.day > sim.realm.day, "the loaded world keeps going")
	# A save from before there was a wider world.
	var file := FileAccess.open(SAVE, FileAccess.READ)
	var old: Dictionary = JSON.parse_string(file.get_as_text())
	file.close()
	old.erase("realm")
	var older := ColonySim.new()
	root.add_child(older)
	older.set_process(false)
	_check(older._load_data(old), "an older save still loads")
	_check(older.realm.living().size() == 7, "an older colony wakes up in a wider world")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	for node in [sim, copy, older]:
		node.free()
	_finished += 1
