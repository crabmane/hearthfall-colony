extends SceneTree
## Checks colonist classes and magic: who gets which class, what each class is
## better at, what every spell does and refuses to do, how casters choose for
## themselves, saving, and the screens that show it all.
##
##   godot --headless --path . --script tests/magic_test.gd

const SEED := 20260
const SAVE := "user://magic_test.json"
const STEP := 0.1

var _failures: int = 0
var _sims: Array = []
## A script error ends a test early without failing it, so each one signs off.
var _signed_off: int = 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("MAGIC_FAIL ", what)

func _run() -> void:
	_test_founders()
	_test_levels()
	_test_class_bonuses()
	_test_retraining()
	_test_spell_effects()
	_test_refusals()
	_test_walking_to_cast()
	_test_casting_unasked()
	_test_mana()
	_test_saving()
	_test_long_run()
	for sim: Node in _sims:
		sim.free()
	await _test_screens()
	_check(_signed_off == 12, "every test ran to its end (%d of 12)" % _signed_off)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))
	print("MAGIC_OK" if _failures == 0 else "MAGIC_FAILED %d" % _failures)
	quit(0 if _failures == 0 else 1)

# --- Helpers -----------------------------------------------------------------

## A new colony with no animals, where casters wait to be told.
func _colony(seed_value: int = SEED) -> ColonySim:
	var sim := ColonySim.new()
	_sims.append(sim)
	sim.new_colony(seed_value)
	sim.animals.clear()
	sim.magic.auto_cast = false
	return sim

func _of_class(sim: ColonySim, class_id: String) -> Dictionary:
	for c in sim.colonists:
		if str(c["class"]) == class_id:
			return c
	return {}

func _at_level(c: Dictionary, level: int) -> Dictionary:
	c["class_xp"][str(c["class"])] = HFClasses.xp_for_level(level)
	c["mana"] = HFClasses.max_mana(c)
	return c

func _animal(sim: ColonySim, key: String, near: Dictionary) -> Dictionary:
	return sim._spawn_animal(key, sim.colonist_tile(near) + Vector2i(2, 0))

## Lets one colonist's spell run its course; nothing else in the colony moves.
func _finish_cast(sim: ColonySim, c: Dictionary, seconds: float = 40.0) -> void:
	var left := seconds
	while left > 0.0 and not c["cast"].is_empty():
		sim.magic.tick(c, STEP, 0.0)
		left -= STEP

func _cast(sim: ColonySim, spell_id: String, hit: Dictionary, caster: Dictionary) -> bool:
	var result := sim.magic.order(spell_id, hit)
	if not bool(result["ok"]):
		print("  refused: ", result["text"])
		return false
	_finish_cast(sim, caster)
	return true

func _farm(sim: ColonySim) -> Dictionary:
	var plot := {}
	for y in range(8, 24):
		for x in range(12, 34):
			if plot.is_empty() and sim.can_place_building("farm_plot", Vector2i(x, y)).is_empty():
				sim.place_building("farm_plot", Vector2i(x, y))
				plot = sim.buildings.back()
	plot["built"] = true
	plot["planted"] = true
	plot["growth"] = 20.0
	return plot

## Puts two tiles of water all around one tile.
func _flood_around(sim: ColonySim, center: Vector2i) -> void:
	for y in range(center.y - 2, center.y + 3):
		for x in range(center.x - 2, center.x + 3):
			var tile := sim.tile_at(Vector2i(x, y))
			if not tile.is_empty() and Vector2i(x, y) != center:
				tile["terrain"] = "water"

# --- Classes -----------------------------------------------------------------

func _test_founders() -> void:
	for seed_value in [1, 7, SEED]:
		var sim := _colony(seed_value)
		var classes := {}
		for c in sim.colonists:
			classes[str(c["class"])] = true
			_check(is_equal_approx(float(c["mana"]), HFClasses.max_mana(c)), "founders start with full mana")
		_check(classes.size() == HFClasses.CLASS_ORDER.size(), "seed %d starts with one of each class" % seed_value)
	var sim := _colony()
	var newcomer := sim._add_colonist(sim._nearest_walkable(Vector2i(10, 10)))
	_check(HFClasses.CLASSES.has(str(newcomer.get("class", ""))), "a newcomer has a class")
	_signed_off += 1

func _test_levels() -> void:
	var sim := _colony()
	var mage := _of_class(sim, "mage")
	_check(HFClasses.level(mage) == 1, "colonists start at level 1")
	_check(not HFClasses.knows(mage, "quench"), "a level 1 mage cannot quench")
	_check(HFClasses.knows(mage, "firebolt"), "a level 1 mage can throw fire")
	sim.magic.gain_xp(mage, 100.0)
	_check(HFClasses.level(mage) > 3 and HFClasses.knows(mage, "hearthglow"), "experience brings levels and spells")
	sim.magic.gain_xp(mage, 100000.0)
	_check(HFClasses.level(mage) == HFClasses.MAX_LEVEL and HFClasses.level_progress(mage) == 1.0, "levels stop at the top")
	var artisan := _of_class(sim, "artisan")
	sim.magic.job_finished(artisan, "farm")
	_check(HFClasses.total_xp(artisan) == 0.0, "work outside the class teaches it nothing")
	sim._finish_job(artisan, {"type": "build", "building_id": -1})
	_check(HFClasses.total_xp(artisan) > 0.0, "finishing a class's own work teaches it")
	_signed_off += 1

func _test_class_bonuses() -> void:
	var sim := _colony()
	var artisan := _of_class(sim, "artisan")
	var job := {"type": "build", "building_id": -1}
	var trained := sim._work_speed(artisan, job)
	artisan["class"] = "warrior"
	_check(trained > sim._work_speed(artisan, job) * 1.2, "an artisan builds faster")

	var walked := {}
	for class_id in ["ranger", "warrior"]:
		var c: Dictionary = sim.colonists[0]
		c["class"] = class_id
		var start := Vector2(c["pos"])
		c["path"] = sim._find_path(sim.colonist_tile(c), sim._nearest_walkable(sim.colonist_tile(c) + Vector2i(6, 0)))
		sim._advance_path(c, 0.3)
		walked[class_id] = start.distance_to(Vector2(c["pos"]))
		c["pos"] = start
		c["path"] = []
	_check(float(walked["ranger"]) > float(walked["warrior"]) * 1.05, "a ranger walks faster")

	var hurt := {}
	var dealt := {}
	for class_id in ["warrior", "artisan"]:
		var c: Dictionary = sim.colonists[1]
		c["class"] = class_id
		c["health"] = 100.0
		c["injury"] = 0.0
		var bear := _animal(sim, "bear", c)
		sim.rng.seed = 5
		sim._animal_attack(bear, c)
		hurt[class_id] = 100.0 - float(c["health"])
		sim.rng.seed = 5
		sim._attack_animal(c, {}, bear)
		dealt[class_id] = float(bear["max_hp"]) - float(bear["hp"])
		sim.animals.clear()
	_check(float(hurt["artisan"]) > 0.0 and float(hurt["warrior"]) < float(hurt["artisan"]) * 0.8, "a warrior shrugs off wounds")
	_check(float(dealt["warrior"]) > float(dealt["artisan"]) * 1.2, "a warrior hits harder")

	var mauled := {}
	for class_id in ["warrior", "artisan"]:
		var c: Dictionary = sim.colonists[1]
		c["class"] = class_id
		c["health"] = 100.0
		var bear := _animal(sim, "bear", c)
		bear["hp"] = 9999.0
		sim.rng.seed = 5
		for blow in 6:
			sim._attack_animal(c, {}, bear)
		mauled[class_id] = 100.0 - float(c["health"])
		sim.animals.clear()
	_check(float(mauled["artisan"]) > 0.0 and float(mauled["warrior"]) < float(mauled["artisan"]) * 0.8, "a warrior is hurt less by what they hunt")

	var ranger := _of_class(sim, "ranger")
	var knew := HFClasses.total_xp(ranger)
	var rabbit := _animal(sim, "rabbit", ranger)
	rabbit["hp"] = 0.1
	sim._attack_animal(ranger, {"id": 9003, "type": "hunt", "animal_id": int(rabbit["id"])}, rabbit)
	_check(HFClasses.total_xp(ranger) > knew, "a kill teaches a ranger")

	var shed := _farm(sim)
	var doused := {}
	for class_id in ["warrior", "artisan"]:
		var c: Dictionary = sim.colonists[1]
		c["class"] = class_id
		shed["burning"] = 80.0
		c["job_id"] = sim._add_job("firefight", {"building_id": int(shed["id"]), "priority": 5})
		sim._tick_work(c, 1.0)
		doused[class_id] = 80.0 - float(shed["burning"])
	_check(float(doused["artisan"]) > 0.0 and float(doused["warrior"]) > float(doused["artisan"]) * 1.05, "a warrior puts out fires faster")
	_signed_off += 1

func _test_retraining() -> void:
	var sim := _colony()
	var mage := _of_class(sim, "mage")
	sim.magic.gain_xp(mage, 30.0)
	var level := HFClasses.level(mage)
	_check(sim.magic.set_class(int(mage["id"]), "healer"), "a colonist can change class")
	_check(HFClasses.level(mage) == 1 and float(mage["mana"]) == 0.0, "a new calling starts at level 1 with no mana")
	sim.magic.set_class(int(mage["id"]), "mage")
	_check(HFClasses.level(mage) == level, "going back to a class keeps what was learned")
	_check(not sim.magic.set_class(int(mage["id"]), "mage") and not sim.magic.set_class(int(mage["id"]), "wizard"), "the same or an unknown class changes nothing")
	_signed_off += 1

# --- Spells ------------------------------------------------------------------

func _test_spell_effects() -> void:
	var sim := _colony()
	var mage := _at_level(_of_class(sim, "mage"), 3)
	var healer := _at_level(_of_class(sim, "healer"), 3)
	var druid := _at_level(_of_class(sim, "druid"), 3)
	var friend := _of_class(sim, "artisan")

	var bear := _animal(sim, "bear", mage)
	var mana := float(mage["mana"])
	_check(_cast(sim, "firebolt", {"animal_id": int(bear["id"])}, mage), "a mage takes the order to throw fire")
	_check(float(bear["hp"]) < float(bear["max_hp"]), "firebolt hurts its target")
	_check(bool(bear["hostile"]), "a burned bear turns on the colony")
	_check(is_equal_approx(float(mage["mana"]), mana - float(HFClasses.SPELLS["firebolt"]["mana"])), "a spell costs its mana")
	_check(HFClasses.total_xp(mage) > HFClasses.xp_for_level(3), "casting teaches the caster")
	_check(sim.magic.effects.size() == 1, "a spell leaves something to see")
	bear["hp"] = 1.0
	var hunt := sim._add_job("hunt", {"animal_id": int(bear["id"])})
	var piles := sim.piles.size()
	_cast(sim, "firebolt", {"animal_id": int(bear["id"])}, mage)
	_check(sim.animals.is_empty() and sim.piles.size() > piles, "a killing firebolt leaves meat")
	_check(sim.get_job(hunt).is_empty(), "the hunt for it is over")

	var fire: Dictionary = sim.buildings[0]
	fire["burning"] = 60.0
	mage["mana"] = 100.0
	_cast(sim, "quench", {"building_id": int(fire["id"])}, mage)
	_check(float(fire["burning"]) < 45.0, "quench beats back a fire")
	fire["burning"] = 0.0

	friend["needs"]["warmth"] = 10.0
	_cast(sim, "hearthglow", {"colonist_id": int(friend["id"])}, mage)
	_check(float(friend["needs"]["warmth"]) > 40.0, "hearthglow warms a colonist")

	friend["health"] = 40.0
	friend["injury"] = 30.0
	_cast(sim, "mend", {"colonist_id": int(friend["id"])}, healer)
	_check(float(friend["health"]) > 60.0 and float(friend["injury"]) < 10.0, "mend heals wounds")
	friend["illness"] = 30.0
	_cast(sim, "purify", {"colonist_id": int(friend["id"])}, healer)
	_check(float(friend["illness"]) < 5.0, "purify draws out sickness")
	healer["mana"] = 100.0
	sim._recompute_mood(friend)
	var mood := float(friend["mood"])
	_cast(sim, "solace", {"colonist_id": int(friend["id"])}, healer)
	sim._recompute_mood(friend)
	_check(float(friend["mood"]) > mood, "solace lifts a mood")

	var plot := _farm(sim)
	_cast(sim, "verdant_touch", {"building_id": int(plot["id"])}, druid)
	_check(float(plot["growth"]) > 30.0, "verdant touch hurries a crop")

	var wolf := _animal(sim, "wolf_grey", druid)
	var defend := sim._add_job("defend", {"animal_id": int(wolf["id"])})
	_cast(sim, "calm_beast", {"animal_id": int(wolf["id"])}, druid)
	_check(not bool(wolf["hostile"]) and sim.get_job(defend).is_empty(), "calm beast ends the fight")
	var left := 90.0
	while left > 0.0 and sim.animals.has(wolf):
		sim._update_animals(STEP, STEP * sim.GAME_MIN_PER_SECOND)
		left -= STEP
	_check(not sim.animals.has(wolf), "a calmed animal leaves the map")

	var ground := sim._nearest_walkable(sim.colonist_tile(druid) + Vector2i(3, 2))
	var tile: Dictionary = sim.tile_at(ground)
	tile["object"] = ""
	tile["regrow_at"] = sim.time_min + 9999.0
	tile["regrow_key"] = "berry_bush"
	druid["mana"] = 100.0
	_cast(sim, "wildgrowth", {"tile": ground}, druid)
	_check(str(tile["object"]) == "berry_bush", "wildgrowth brings back what was gathered")
	_signed_off += 1

func _test_refusals() -> void:
	var sim := _colony()
	var mage := _of_class(sim, "mage")
	var healer := _of_class(sim, "healer")
	var healthy := _of_class(sim, "artisan")
	healthy["health"] = 100.0
	healthy["injury"] = 0.0
	var full := float(healer["mana"])
	_check(not bool(sim.magic.order("mend", {"colonist_id": int(healthy["id"])})["ok"]), "no one mends the healthy")
	_check(not bool(sim.magic.order("mend", {"tile": Vector2i(3, 3)})["ok"]), "mend needs a colonist")
	_check(not bool(sim.magic.order("quench", {"building_id": int(sim.buildings[0]["id"])})["ok"]), "quench needs a fire")
	_check(float(healer["mana"]) == full, "a refused spell costs nothing")
	_check("level 2 mage" in sim.magic.availability("quench"), "an unlearned spell says who could learn it")
	mage["mana"] = 0.0
	_check("mana" in sim.magic.availability("firebolt"), "a spent mage says so")
	var wolf := _animal(sim, "wolf_grey", mage)
	_check(not bool(sim.magic.order("firebolt", {"animal_id": int(wolf["id"])})["ok"]), "a spent mage cannot cast")
	mage["class"] = "warrior"
	_check("no mage" in sim.magic.availability("firebolt"), "a colony without a mage says so")
	# The target goes away while the caster is still chanting.
	var druid := _at_level(_of_class(sim, "druid"), 2)
	sim.magic.order("calm_beast", {"animal_id": int(wolf["id"])})
	var mana := float(druid["mana"])
	sim.animals.clear()
	_finish_cast(sim, druid)
	_check(druid["cast"].is_empty() and float(druid["mana"]) == mana, "a spell with no target left is dropped for free")
	_signed_off += 1

func _test_walking_to_cast() -> void:
	var sim := _colony()
	var mage := _of_class(sim, "mage")
	var deer := _animal(sim, "deer_doe", mage)
	deer["pos"] = Vector2(sim._nearest_walkable(sim.colonist_tile(mage) + Vector2i(13, 0))) + Vector2(0.5, 0.5)
	var start := Vector2(mage["pos"])
	_cast(sim, "firebolt", {"animal_id": int(deer["id"])}, mage)
	_check(float(deer["hp"]) < float(deer["max_hp"]), "a mage walks into range to cast")
	_check(start.distance_to(Vector2(mage["pos"])) > 2.0, "and really did walk")
	_check(mage["path"].is_empty() and str(mage["state"]) == "idle", "then stands ready for other work")

	var healer := _of_class(sim, "healer")
	mage["health"] = 60.0
	healer["mana"] = HFClasses.max_mana(healer)
	_check(bool(sim.magic.order("mend", {"colonist_id": int(mage["id"])})["ok"]), "a healer takes the order")
	for i in 400:
		sim._update_colonist(healer, STEP, 0.0)
	_check(float(mage["health"]) > 70.0, "and casts it as the colony runs")

	# An animal on an island cannot be walked up to, but a spell crosses water.
	sim = _colony()
	mage = _of_class(sim, "mage")
	var island := sim._nearest_walkable(sim.colonist_tile(mage) + Vector2i(13, 0))
	_flood_around(sim, island)
	var stranded := sim._spawn_animal("deer_doe", island)
	stranded["pos"] = Vector2(island) + Vector2(0.5, 0.5)
	_check(sim._find_path(sim.colonist_tile(mage), island).is_empty(), "no path leads to the island")
	_cast(sim, "firebolt", {"animal_id": int(stranded["id"])}, mage)
	_check(float(stranded["hp"]) < float(stranded["max_hp"]), "a mage casts across water from the near bank")

	# A caster with nowhere to go gives up at once.
	stranded["hp"] = stranded["max_hp"]
	mage["pos"] = Vector2(sim._nearest_walkable(island - Vector2i(13, 0))) + Vector2(0.5, 0.5)
	mage["mana"] = HFClasses.max_mana(mage)
	_flood_around(sim, sim.colonist_tile(mage))
	_check(bool(sim.magic.order("firebolt", {"animal_id": int(stranded["id"])})["ok"]), "a stranded mage takes the order")
	sim.magic.tick(mage, STEP, 0.0)
	_check(mage["cast"].is_empty() and is_equal_approx(float(stranded["hp"]), float(stranded["max_hp"])), "and gives up when no spot is in range")
	_signed_off += 1

func _test_casting_unasked() -> void:
	var sim := _colony()
	var mage := _of_class(sim, "mage")
	var wolf := _animal(sim, "wolf_grey", mage)
	for i in 60:
		sim.magic.tick(mage, STEP, 0.0)
	_check(float(wolf["hp"]) == float(wolf["max_hp"]), "with spells on orders only, a mage waits")
	sim.magic.auto_cast = true
	var job := {"id": 9001, "type": "study"}
	mage["job_id"] = 9001
	for i in 60:
		sim.magic.tick(mage, STEP, 0.0)
	_check(float(wolf["hp"]) < float(wolf["max_hp"]), "left alone, a mage burns a wolf nearby")
	_check(int(mage["job_id"]) == int(job["id"]), "and keeps their job")
	mage["job_id"] = -1
	sim.animals.clear()
	var healer := _of_class(sim, "healer")
	mage["pos"] = Vector2(healer["pos"])
	mage["health"] = 50.0
	for i in 60:
		sim.magic.tick(healer, STEP, 0.0)
	_check(float(mage["health"]) > 60.0, "left alone, a healer mends the badly hurt")
	healer["mana"] = 100.0
	var mana := float(healer["mana"])
	for c in sim.colonists:
		c["health"] = 100.0
		c["injury"] = 0.0
		c["illness"] = 0.0
	for i in 60:
		sim.magic.tick(healer, STEP, 0.0)
	_check(float(healer["mana"]) <= mana and healer["cast"].is_empty(), "and rests when no one is hurt")
	_signed_off += 1

func _test_mana() -> void:
	var sim := _colony()
	var mage := _of_class(sim, "mage")
	mage["mana"] = 0.0
	sim.magic.tick(mage, STEP, 1.0)
	var awake := float(mage["mana"])
	_check(is_equal_approx(awake, HFClasses.MANA_PER_HOUR), "mana returns with time")
	mage["state"] = "sleeping"
	_check(sim.magic.mana_rate(mage) > awake, "and faster in sleep")
	mage["state"] = "idle"
	sim.buildings.append({"id": 9002, "key": "standing_stones", "origin": sim.colonist_tile(mage), "size": Vector2i(2, 2), "built": true})
	_check(sim.magic.mana_rate(mage) > awake * 1.5, "and faster by standing stones")
	sim.magic.tick(mage, STEP, 1000.0)
	_check(is_equal_approx(float(mage["mana"]), HFClasses.max_mana(mage)), "but never past full")
	_check(sim.magic.mana_rate(_of_class(sim, "warrior")) >= 0.0 and not sim.magic.tick(_of_class(sim, "warrior"), STEP, 1.0), "a warrior has no magic")
	_signed_off += 1

# --- Saving ------------------------------------------------------------------

func _test_saving() -> void:
	var sim := _colony()
	var mage := _at_level(_of_class(sim, "mage"), 4)
	mage["mana"] = 21.0
	var wolf := _animal(sim, "wolf_grey", mage)
	sim.magic.order("firebolt", {"animal_id": int(wolf["id"])})
	_check(sim.save_game(SAVE), "the colony saves")
	var loaded := ColonySim.new()
	_sims.append(loaded)
	_check(loaded.load_game(SAVE), "the colony loads")
	var again := loaded.colonist_by_id(int(mage["id"]))
	_check(str(again["class"]) == "mage" and HFClasses.level(again) == 4 and is_equal_approx(float(again["mana"]), 21.0), "class, level and mana are saved")
	_check(not loaded.magic.auto_cast, "so is the choice to cast on orders only")
	_finish_cast(loaded, again)
	_check(float(loaded.animals[0]["hp"]) < float(loaded.animals[0]["max_hp"]), "a spell saved mid-cast still lands")

	# A save from before there were classes.
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
	data.erase("magic_auto_cast")
	for c in data["colonists"]:
		for key in ["class", "class_xp", "mana", "cast", "cast_timer"]:
			c.erase(key)
	var file := FileAccess.open(SAVE, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()
	var old := ColonySim.new()
	_sims.append(old)
	_check(old.load_game(SAVE), "an older save loads")
	var classes := {}
	for c in old.colonists:
		classes[str(c.get("class", ""))] = true
		_check(is_equal_approx(float(c["mana"]), HFClasses.max_mana(c)), "its casters start with full mana")
	_check(classes.size() == HFClasses.CLASS_ORDER.size() and not classes.has(""), "its colonists are given classes")
	_check(old.magic.auto_cast, "and cast for themselves")
	_signed_off += 1

func _test_long_run() -> void:
	var sim := ColonySim.new()
	_sims.append(sim)
	sim.new_colony(SEED)
	sim.speed = 4
	for i in 2500:
		sim._process(0.05)
	for c in sim.colonists:
		_check(float(c["mana"]) >= 0.0 and float(c["mana"]) <= HFClasses.max_mana(c) + 0.01, "mana stays in range over days")
	_signed_off += 1

# --- Screens -----------------------------------------------------------------

func _test_screens() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var sim := ColonySim.new()
	sim.name = "ColonySimulation"
	main.add_child(sim)
	sim.new_colony(SEED)
	main._activate_sim(sim)
	sim.set_process(false)
	sim.animals.clear()
	var hud = main.hud
	await process_frame

	hud._on_rail_pressed("spells")
	await process_frame
	_check(hud.spells_panel.visible, "SPELLS opens the spell list")
	_check(hud.spell_buttons.size() == HFClasses.SPELL_ORDER.size(), "every spell has a button")
	hud._on_rail_pressed("orders")
	_check(not hud.spells_panel.visible and hud.orders_panel.visible, "only one of the panels is open")
	hud._on_rail_pressed("spells")
	_check(not hud.orders_panel.visible, "in either direction")

	var mage := _of_class(sim, "mage")
	var wolf := _animal(sim, "wolf_grey", mage)
	hud.spell_buttons["quench"].pressed.emit()
	_check(main.tool_mode.is_empty(), "a spell no one has learned cannot be picked")
	hud.spell_buttons["firebolt"].pressed.emit()
	_check(main.tool_mode == "spell:firebolt", "picking a spell arms it")
	_check("burn" in hud.hover_label.text, "the bar at the bottom says what to click")
	main._handle_world_click({"tile": Vector2i(wolf["pos"]), "colonist_id": -1, "animal_id": int(wolf["id"]), "building_id": -1})
	_check(str(mage["cast"].get("spell", "")) == "firebolt", "clicking a wolf casts at it")
	main.world.hover_tile = Vector2i(wolf["pos"])
	var aiming := _drawn(main)
	main.world.hover_tile = Vector2i(-1, -1)
	_check(aiming > _drawn(main), "a target under the cursor is marked")
	sim.magic.tick(mage, STEP, 0.0)
	var casting := _drawn(main)
	_finish_cast(sim, mage)
	var landed := _drawn(main)
	var effects := sim.magic.effects.duplicate()
	sim.magic.effects.clear()
	var quiet := _drawn(main)
	_check(casting > quiet, "a caster at work glows")
	_check(landed > quiet, "a landed spell is drawn")
	sim.magic.effects.append_array(effects)
	main.world.anim_time += 5.0
	_check(_drawn(main) == quiet, "and fades away")
	for c in sim.colonists:
		var geared := _drawn(main)
		var class_id := str(c["class"])
		c["class"] = ""
		_check(_drawn(main) < geared, "a %s looks the part" % class_id)
		c["class"] = class_id
	hud.handle_escape()
	_check(main.tool_mode.is_empty() and hud.spells_panel.visible, "Esc puts the spell away first")
	hud.handle_escape()
	_check(not hud.spells_panel.visible, "then closes the list")

	hud._on_rail_pressed("spells")
	var auto: bool = sim.magic.auto_cast
	hud.auto_cast_button.pressed.emit()
	_check(sim.magic.auto_cast != auto, "the button turns casting unasked off and on")

	hud.show_people_list()
	await process_frame
	_check("Mage" in _text_of(hud.inspector_body), "the people list names classes")
	hud.show_colonist(int(mage["id"]))
	await process_frame
	_check("Level 1" in _text_of(hud.inspector_body), "a colonist's record shows their level")
	hud.class_buttons["druid"].pressed.emit()
	_check(str(mage["class"]) == "mage", "changing class asks first")
	hud.confirm_yes.pressed.emit()
	await process_frame
	_check(str(mage["class"]) == "druid", "and changes it on yes")
	main.queue_free()
	await process_frame
	_signed_off += 1

func _drawn(main: Node) -> int:
	main.world._draw_actors(0.0)
	return int(main.world.part_counts()["actors"])

func _text_of(node: Node) -> String:
	var text := ""
	if node is Label or node is Button:
		text += str(node.text) + "\n"
	for child in node.get_children():
		if not child.is_queued_for_deletion():
			text += _text_of(child)
	return text
