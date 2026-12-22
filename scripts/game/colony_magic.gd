class_name ColonyMagic
extends RefCounted
## Colonist classes and spellcasting for one colony.
##
## Classes and experience live on each colonist (`class`, `class_xp`, `mana`,
## `cast`), so they save with them. While `cast` is filled in, the colonist's
## job, walk or rest waits, then carries on where it stopped.

const AUTO_INTERVAL := 1.6
## Casting unasked leaves this share of mana for emergencies.
const CROP_RESERVE := 0.7
const MAX_EFFECTS := 12
const CALMED_WANDER_SECONDS := 60.0
const REPATH_SECONDS := 0.8
const MAX_WALK_SECONDS := 25.0

## Whether casters use their spells without being told.
var auto_cast: bool = true
## The last spells to land, for the world to draw: {spell, from, to}.
var effects: Array = []

var _sim: ColonySim

func _init(sim: ColonySim) -> void:
	_sim = sim

func reset() -> void:
	auto_cast = true
	effects.clear()

# -----------------------------------------------------------------------------
# Classes
# -----------------------------------------------------------------------------

## Fits the founders to classes together, so a new colony has one of each.
func assign_founders() -> void:
	for c in _sim.colonists:
		c.erase("class")
	assign_missing()

## Checks the class of every loaded colonist. Older saves have none.
func after_load() -> void:
	effects.clear()
	for c in _sim.colonists:
		if typeof(c.get("class_xp")) != TYPE_DICTIONARY:
			c["class_xp"] = {}
		if typeof(c.get("cast")) != TYPE_DICTIONARY:
			c["cast"] = {}
		c["mana"] = float(c.get("mana", 0.0))
	assign_missing()

## Gives every colonist without a class the one that suits them best, leaning
## towards classes the colony lacks. Uses no dice, so seeds keep their worlds.
func assign_missing() -> void:
	var waiting: Array = []
	var taken: Dictionary = {}
	for c in _sim.colonists:
		if HFClasses.CLASSES.has(str(c.get("class", ""))):
			taken[str(c["class"])] = int(taken.get(str(c["class"]), 0)) + 1
		else:
			waiting.append(c)
	while not waiting.is_empty():
		var best := {}
		var best_class := ""
		var best_score := -INF
		for c in waiting:
			for class_id: String in HFClasses.CLASS_ORDER:
				var score := _sim.skill_value(c, str(HFClasses.CLASSES[class_id]["skill"])) - 50.0 * float(taken.get(class_id, 0))
				if score > best_score:
					best = c
					best_class = class_id
					best_score = score
		_give_class(best, best_class)
		taken[best_class] = int(taken.get(best_class, 0)) + 1
		waiting.erase(best)

func _give_class(c: Dictionary, class_id: String) -> void:
	c["class"] = class_id
	if not c.has("class_xp"):
		c["class_xp"] = {}
	c["mana"] = HFClasses.max_mana(c)
	c["cast"] = {}

## Retrains a colonist. What they learned in a class is kept if they return to
## it. A new caster starts with no mana, so retraining is no free refill.
func set_class(colonist_id: int, class_id: String) -> bool:
	var c := _sim.colonist_by_id(colonist_id)
	if c.is_empty() or not HFClasses.CLASSES.has(class_id) or str(c.get("class", "")) == class_id:
		return false
	cancel_cast(c)
	_give_class(c, class_id)
	c["mana"] = 0.0
	_sim._log("%s takes up the life of a %s." % [str(c["first_name"]), HFClasses.class_title(c).to_lower()], "story")
	_sim.changed.emit()
	return true

func gain_xp(c: Dictionary, amount: float) -> void:
	var class_id := str(c.get("class", ""))
	if not HFClasses.CLASSES.has(class_id):
		return
	var before := HFClasses.level(c)
	c["class_xp"][class_id] = float(c["class_xp"].get(class_id, 0.0)) + amount * _sim.trait_mod(c, "xp", 1.0)
	var after := HFClasses.level(c)
	if after <= before:
		return
	_sim._log("%s is now a level %d %s." % [str(c["first_name"]), after, HFClasses.class_title(c).to_lower()], "skill")
	for spell_id in HFClasses.class_def(c).get("spells", []):
		var needed := int(HFClasses.spell(spell_id)["level"])
		if needed > before and needed <= after:
			_sim._log("%s has learned %s." % [str(c["first_name"]), str(HFClasses.spell(spell_id)["name"])], "skill")

## Work a class is made for teaches it.
func job_finished(c: Dictionary, category: String) -> void:
	if HFClasses.class_def(c).get("jobs", {}).has(category):
		gain_xp(c, 1.0)

# -----------------------------------------------------------------------------
# Every tick
# -----------------------------------------------------------------------------

## Returns true while the colonist is busy with a spell.
func tick(c: Dictionary, sim_dt: float, hours: float) -> bool:
	if not HFClasses.is_caster(c):
		return false
	var limit := HFClasses.max_mana(c)
	c["mana"] = minf(limit, float(c.get("mana", 0.0)) + mana_rate(c) * hours)
	if not c.get("cast", {}).is_empty():
		_tick_cast(c, sim_dt)
		return not c["cast"].is_empty()
	if auto_cast and not str(c["state"]) in ["sleeping", "eating", "washing"]:
		c["cast_timer"] = float(c.get("cast_timer", 0.0)) - sim_dt
		if float(c["cast_timer"]) <= 0.0:
			c["cast_timer"] = AUTO_INTERVAL
			_cast_unasked(c)
	return not c.get("cast", {}).is_empty()

func mana_rate(c: Dictionary) -> float:
	var rate := HFClasses.MANA_PER_HOUR
	if str(c["state"]) in ["sleeping", "resting"]:
		rate *= HFClasses.REST_MANA
	if _sim._near_built(HFClasses.STONES_KEY, Vector2(c["pos"]), HFClasses.STONES_RADIUS):
		rate *= float(HFDefs.BUILDINGS[HFClasses.STONES_KEY]["mana"])
	return rate

func _tick_cast(c: Dictionary, sim_dt: float) -> void:
	var cast: Dictionary = c["cast"]
	var spell_id := str(cast["spell"])
	var def := HFClasses.spell(spell_id)
	if def.is_empty() or not refusal(spell_id, cast).is_empty():
		cancel_cast(c)
		return
	var goal := target_pos(cast)
	if Vector2(c["pos"]).distance_to(goal) > float(def["range"]) + 0.6:
		_walk_closer(c, cast, goal, sim_dt)
		return
	if bool(cast.get("walking", false)):
		cast["walking"] = false
		c["path"].clear()
	c["action_text"] = "Casting %s" % str(def["name"])
	cast["left"] = float(cast["left"]) - sim_dt
	if float(cast["left"]) <= 0.0:
		_land(c, spell_id, cast)

func _walk_closer(c: Dictionary, cast: Dictionary, goal: Vector2, sim_dt: float) -> void:
	if not bool(cast.get("walking", false)):
		# Only an order sends a caster walking, and it comes before their work.
		_sim._release_job(c, true)
		cast["walking"] = true
	c["action_text"] = "Going to cast %s" % str(HFClasses.spell(str(cast["spell"]))["name"])
	cast["walked"] = float(cast.get("walked", 0.0)) + sim_dt
	cast["repath"] = float(cast.get("repath", 0.0)) - sim_dt
	if float(cast["repath"]) <= 0.0 or c["path"].is_empty():
		cast["repath"] = REPATH_SECONDS
		var spot := _casting_spot(_sim.colonist_tile(c), goal, float(HFClasses.spell(str(cast["spell"]))["range"]))
		var path := _sim._find_path(_sim.colonist_tile(c), spot) if spot.x >= 0 else []
		if not path.is_empty():
			c["path"] = path
	if c["path"].is_empty() or float(cast["walked"]) > MAX_WALK_SECONDS:
		_sim._log("%s could not get close enough to cast %s." % [str(c["first_name"]), str(HFClasses.spell(str(cast["spell"]))["name"])], "warning")
		cancel_cast(c)
		return
	_sim._advance_path(c, sim_dt)

## The closest tile to walk to that has the goal in range, or (-1, -1). The goal
## itself may be out of reach, over water or behind a wall: only range matters.
func _casting_spot(from: Vector2i, goal: Vector2, reach: float) -> Vector2i:
	var queue: Array[Vector2i] = [from]
	var seen := {from: true}
	var next := 0
	while next < queue.size():
		var tile := queue[next]
		next += 1
		if (Vector2(tile) + Vector2(0.5, 0.5)).distance_to(goal) <= reach:
			return tile
		for dir: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var neighbor := tile + dir
			if not seen.has(neighbor) and _sim.is_walkable(neighbor):
				seen[neighbor] = true
				queue.append(neighbor)
	return Vector2i(-1, -1)

func cancel_cast(c: Dictionary) -> void:
	var cast: Dictionary = c.get("cast", {})
	if cast.is_empty():
		return
	if bool(cast.get("walking", false)):
		c["path"].clear()
	c["action_text"] = "Idle" if str(c["state"]) == "idle" else str(cast.get("before", "Idle"))
	c["cast"] = {}

# -----------------------------------------------------------------------------
# Orders
# -----------------------------------------------------------------------------

## Orders a spell at what the player clicked. Returns {"ok", "text"}.
func order(spell_id: String, hit: Dictionary) -> Dictionary:
	var def := HFClasses.spell(spell_id)
	if def.is_empty():
		return {"ok": false, "text": "No one knows that spell."}
	var target := target_from_hit(str(def["target"]), hit)
	if target.is_empty():
		return {"ok": false, "text": "%s." % str(def["hint"])}
	var reason := refusal(spell_id, target)
	if not reason.is_empty():
		return {"ok": false, "text": reason}
	var goal := target_pos(target)
	var best := {}
	var best_distance := INF
	var why := availability(spell_id)
	for c in _sim.colonists:
		if not HFClasses.knows(c, spell_id) or float(c.get("mana", 0.0)) < float(def["mana"]) or not c.get("cast", {}).is_empty():
			continue
		var distance := Vector2(c["pos"]).distance_to(goal)
		# No one is called away from a meal or a wash.
		if str(c["state"]) in ["eating", "washing"] and distance > float(def["range"]):
			continue
		# Wake a sleeper only when no one else can do it.
		if str(c["state"]) == "sleeping":
			distance += 1000.0
		if distance < best_distance:
			best = c
			best_distance = distance
	if best.is_empty():
		return {"ok": false, "text": why if not why.is_empty() else "Everyone who can cast that is busy."}
	if str(best["state"]) == "sleeping":
		_sim._end_sleep(best)
	_begin(best, spell_id, target)
	return {"ok": true, "text": "%s will cast %s." % [str(best["first_name"]), str(def["name"])]}

## Why a spell cannot be cast at all right now, or "" if it can.
func availability(spell_id: String) -> String:
	var def := HFClasses.spell(spell_id)
	var title := str(HFClasses.CLASSES[str(def["class"])]["name"]).to_lower()
	var in_class := false
	var learned := false
	for c in _sim.colonists:
		if str(c.get("class", "")) != str(def["class"]):
			continue
		in_class = true
		if not HFClasses.knows(c, spell_id):
			continue
		learned = true
		if float(c.get("mana", 0.0)) >= float(def["mana"]):
			return ""
	if not in_class:
		return "The colony has no %s." % title
	if not learned:
		return "Needs a level %d %s." % [int(def["level"]), title]
	return "Needs %d mana." % int(def["mana"])

func _begin(c: Dictionary, spell_id: String, target: Dictionary) -> void:
	c["cast"] = {
		"spell": spell_id, "kind": str(target["kind"]), "id": int(target.get("id", -1)),
		"x": int(target.get("x", -1)), "y": int(target.get("y", -1)),
		"left": float(HFClasses.spell(spell_id)["cast"]), "before": str(c.get("action_text", "Idle")),
	}

## The target a click means for this kind of spell, or {} if it hit nothing of the kind.
func target_from_hit(kind: String, hit: Dictionary) -> Dictionary:
	if kind == "tile":
		var tile: Vector2i = hit.get("tile", Vector2i(-1, -1))
		return {"kind": kind, "x": tile.x, "y": tile.y} if not _sim.tile_at(tile).is_empty() else {}
	var id := int(hit.get(kind + "_id", -1))
	return {"kind": kind, "id": id} if id != -1 else {}

func target_pos(target: Dictionary) -> Vector2:
	match str(target["kind"]):
		"animal":
			return Vector2(_sim._get_animal(int(target["id"])).get("pos", Vector2.ZERO))
		"colonist":
			return Vector2(_sim.colonist_by_id(int(target["id"])).get("pos", Vector2.ZERO))
		"building":
			var b := _sim.get_building(int(target["id"]))
			return _sim.building_center(b) if not b.is_empty() else Vector2.ZERO
	return Vector2(int(target["x"]) + 0.5, int(target["y"]) + 0.5)

## Why a spell would do nothing to this target, or "" if it would help.
func refusal(spell_id: String, target: Dictionary) -> String:
	var id := int(target.get("id", -1))
	match spell_id:
		"firebolt":
			return "They are gone." if _sim._get_animal(id).is_empty() else ""
		"calm_beast":
			var animal := _sim._get_animal(id)
			if animal.is_empty():
				return "That animal is gone."
			if bool(animal.get("raider", false)):
				return "Raiders are no beasts to be calmed."
			return "" if bool(animal.get("hostile", false)) else "That animal means no harm."
		"quench":
			return "" if float(_sim.get_building(id).get("burning", 0.0)) > 0.0 else "That building is not on fire."
		"verdant_touch":
			var plot := _sim.get_building(id)
			if str(plot.get("key", "")) != "farm_plot" or not bool(plot.get("planted", false)):
				return "Choose a planted farm plot."
			return "" if float(plot.get("growth", 0.0)) < 100.0 else "That plot is ready to harvest."
		"wildgrowth":
			var center := Vector2i(int(target["x"]), int(target["y"]))
			return "" if not _regrowing_near(center).is_empty() else "Nothing nearby is waiting to regrow."
	var c := _sim.colonist_by_id(id)
	if c.is_empty():
		return "They are gone."
	var name := str(c["first_name"])
	match spell_id:
		"mend":
			return "" if float(c["health"]) < 99.0 or float(c["injury"]) > 0.5 else "%s is not hurt." % name
		"purify":
			return "" if float(c["illness"]) > 0.0 else "%s is not ill." % name
		"hearthglow":
			return "" if float(c["needs"]["warmth"]) < 95.0 else "%s is warm already." % name
		"solace":
			return "%s already feels the comfort of solace." % name if _has_solace(c) else ""
	return ""

func _has_solace(c: Dictionary) -> bool:
	for event in c.get("mood_events", []):
		if str(event.get("label", "")) == "Touched by solace":
			return true
	return false

# -----------------------------------------------------------------------------
# Casting unasked
# -----------------------------------------------------------------------------

func _cast_unasked(c: Dictionary) -> void:
	for spell_id: String in HFClasses.class_def(c).get("spells", []):
		var def := HFClasses.spell(spell_id)
		if not HFClasses.knows(c, spell_id) or float(c["mana"]) < float(def["mana"]):
			continue
		var target := _find_need(c, spell_id, float(def["range"]))
		if not target.is_empty():
			_begin(c, spell_id, target)
			return

## Something within reach that this spell should be spent on, or {}.
func _find_need(c: Dictionary, spell_id: String, reach: float) -> Dictionary:
	var here := Vector2(c["pos"])
	match spell_id:
		"firebolt", "calm_beast":
			for animal in _sim.animals:
				var target := {"kind": "animal", "id": int(animal["id"])}
				if bool(animal.get("hostile", false)) and here.distance_to(Vector2(animal["pos"])) <= reach and refusal(spell_id, target).is_empty():
					return target
		"quench":
			for b in _sim.buildings:
				if float(b.get("burning", 0.0)) > 0.0 and here.distance_to(_sim.building_center(b)) <= reach:
					return {"kind": "building", "id": int(b["id"])}
		"verdant_touch":
			if float(c["mana"]) < HFClasses.max_mana(c) * CROP_RESERVE:
				return {}
			for b in _sim.built_buildings_of_type("farm_plot"):
				if here.distance_to(_sim.building_center(b)) <= reach and refusal(spell_id, {"id": int(b["id"])}).is_empty():
					return {"kind": "building", "id": int(b["id"])}
		"mend", "purify", "hearthglow", "solace":
			for other in _sim.colonists:
				if here.distance_to(Vector2(other["pos"])) <= reach and _is_in_need(other, spell_id):
					return {"kind": "colonist", "id": int(other["id"])}
	# Regrowing the forest is left to the player.
	return {}

func _is_in_need(c: Dictionary, spell_id: String) -> bool:
	match spell_id:
		"mend":
			return float(c["health"]) < 65.0 or float(c["injury"]) > 22.0
		"purify":
			return float(c["illness"]) > 8.0
		"hearthglow":
			return float(c["needs"]["warmth"]) < 25.0
		"solace":
			return float(c["mood"]) < 32.0 and not _has_solace(c)
	return false

# -----------------------------------------------------------------------------
# What spells do
# -----------------------------------------------------------------------------

func _land(c: Dictionary, spell_id: String, cast: Dictionary) -> void:
	var def := HFClasses.spell(spell_id)
	var to := target_pos(cast)
	if float(c["mana"]) < float(def["mana"]):
		cancel_cast(c)
		return
	c["mana"] = float(c["mana"]) - float(def["mana"])
	var power := float(def["power"]) * HFClasses.spell_power(c)
	effects.append({"spell": spell_id, "from": Vector2(c["pos"]), "to": to})
	if effects.size() > MAX_EFFECTS:
		effects.pop_front()
	var who := str(c["first_name"])
	match spell_id:
		"firebolt":
			_burn_animal(c, _sim._get_animal(int(cast["id"])), power)
		"calm_beast":
			var animal := _sim._get_animal(int(cast["id"]))
			_send_away(animal)
			_sim._log("%s calms %s. It pads away into the trees." % [who, str(animal["name"])], "story")
		"quench":
			var b := _sim.get_building(int(cast["id"]))
			b["burning"] = maxf(0.0, float(b["burning"]) - power)
			var title := str(HFDefs.BUILDINGS.get(str(b["key"]), {}).get("name", "building"))
			_sim._log("%s smothers the fire at the %s." % [who, title] if float(b["burning"]) <= 0.0 else "%s beats back the fire at the %s." % [who, title], "story")
		"verdant_touch":
			var plot := _sim.get_building(int(cast["id"]))
			plot["growth"] = minf(100.0, float(plot["growth"]) + power)
			_sim._log("%s coaxes a farm plot along." % who, "work")
		"wildgrowth":
			var grown := 0
			for tile in _regrowing_near(Vector2i(int(cast["x"]), int(cast["y"]))):
				if grown >= int(round(power)):
					break
				tile["object"] = str(tile["regrow_key"])
				tile["regrow_at"] = 0.0
				tile["regrow_key"] = ""
				grown += 1
			_sim._log("%s calls the wild back. %d plants return." % [who, grown], "story")
		"hearthglow":
			for other in _sim.colonists:
				if Vector2(other["pos"]).distance_to(to) <= float(def["radius"]):
					other["needs"]["warmth"] = minf(100.0, float(other["needs"]["warmth"]) + power)
			_sim._log("%s fills the air with a hearth's warmth." % who, "story")
		"mend":
			var patient := _sim.colonist_by_id(int(cast["id"]))
			patient["health"] = minf(100.0, float(patient["health"]) + power)
			patient["injury"] = maxf(0.0, float(patient["injury"]) - power)
			_sim._log("%s mends %s." % [who, _whom(c, patient)], "story")
		"purify":
			var patient := _sim.colonist_by_id(int(cast["id"]))
			patient["illness"] = maxf(0.0, float(patient["illness"]) - power)
			_sim._log("%s draws the sickness from %s." % [who, _whom(c, patient)], "story")
		"solace":
			var patient := _sim.colonist_by_id(int(cast["id"]))
			_sim._add_mood(patient, "Touched by solace", power, 8.0)
			_sim._log("%s brings solace to %s." % [who, _whom(c, patient)], "story")
	_sim.stats["spells"] = int(_sim.stats.get("spells", 0)) + 1
	_sim.minds.cast(c, spell_id)
	cancel_cast(c)
	gain_xp(c, 1.0)
	_sim.changed.emit()

func _whom(caster: Dictionary, patient: Dictionary) -> String:
	return "their own body" if int(caster["id"]) == int(patient["id"]) else str(patient["first_name"])

func _burn_animal(c: Dictionary, animal: Dictionary, damage: float) -> void:
	animal["hp"] = float(animal["hp"]) - damage
	if float(animal["hp"]) > 0.0:
		if bool(animal.get("defensive", false)):
			animal["hostile"] = true
		_sim._log("%s's firebolt scorches %s." % [str(c["first_name"]), str(animal["name"])], "danger")
		return
	_end_hunts(animal)
	_sim._complete_hunt(c, {}, animal)

## Turns an animal peaceful and points it at the nearest side of the map.
func _send_away(animal: Dictionary) -> void:
	animal["hostile"] = false
	animal["defensive"] = false
	animal["hunted"] = false
	animal["calmed"] = true
	animal["target_id"] = -1
	animal["wander_timer"] = CALMED_WANDER_SECONDS
	_end_hunts(animal)
	var here := _sim.tile_of(Vector2(animal["pos"]))
	var side := 2 if here.x < _sim.map_w / 2 else _sim.map_w - 3
	animal["path"] = []
	for step in _sim.map_h:
		# Straight across first, then further and further to either hand.
		var row := here.y + (step + 1) / 2 * (1 if step % 2 == 0 else -1)
		var away := Vector2i(side, row)
		if _sim._tile_in_bounds(away) and _sim.is_walkable(away):
			animal["path"] = _sim._find_path(here, away)
			if not animal["path"].is_empty():
				return

func _end_hunts(animal: Dictionary) -> void:
	for job in _sim.jobs.duplicate():
		if str(job.get("type", "")) in ["hunt", "defend"] and int(job.get("animal_id", -1)) == int(animal["id"]):
			_sim._remove_job(job)

func _regrowing_near(center: Vector2i) -> Array:
	var found: Array = []
	var radius := float(HFClasses.SPELLS["wildgrowth"]["radius"])
	var span := ceili(radius)
	for y in range(center.y - span, center.y + span + 1):
		for x in range(center.x - span, center.x + span + 1):
			if Vector2(center).distance_to(Vector2(x, y)) > radius:
				continue
			var tile := _sim.tile_at(Vector2i(x, y))
			if float(tile.get("regrow_at", 0.0)) <= 0.0 or str(tile.get("regrow_key", "")).is_empty() or int(tile.get("building_id", -1)) != -1:
				continue
			# A tree must not come up under someone's feet.
			if _sim.colonist_at_tile(Vector2i(x, y)).is_empty():
				found.append(tile)
	return found
