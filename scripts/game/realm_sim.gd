class_name HFRealm
extends RefCounted

# The world beyond the colony's map. It is grown from the colony's seed, lives
# through sixty years of history, and then keeps going day by day while the
# colony plays: factions trade, fight, settle, and decide what to do about the
# colony. ColonySim owns one of these and ticks it.

const DAY_MIN := 1440.0
const DAYS_PER_YEAR := HFDefs.DAYS_PER_SEASON * 4
const HISTORY_YEARS := 60
const CHRONICLE_LIMIT := 220
const MAX_SETTLEMENTS := 18
const LAND_SPEED := 9.0
const SEA_SPEED := 13.0
const COLONY := -1

# The colony gets this many days to settle before anyone demands or raids.
const FIRST_DEMAND_DAY := 6.0
const FIRST_RAID_DAY := 9.0
const THREAT_GAP := 6.0

const VISIT_MINUTES := 1080.0
const VISIT_WALK := 2.0
const VISIT_SAIL := 1.6
const RAID_MINUTES := 900.0
const BOATS_PER_DOCK := 2
const BOAT_MIN_CONDITION := 25.0

var sim: ColonySim
var rng := RandomNumberGenerator.new()
var map := HFRealmMap.new()
var day: float = 0.0
var factions: Array = []
var settlements: Array = []
var relations: Dictionary = {}
var wars: Array = []
var parties: Array = []
var chronicle: Array = []
var visits: Array = []
var demands: Array = []
var boats: Array = []
var raid: Dictionary = {}
var last_threat_day: float = 0.0
var next_id: int = 1
# Goes up whenever something the World screen shows has changed.
var revision: int = 0

var _ready := false
var _told_about_dock := false

func _init(owner_sim: ColonySim) -> void:
	sim = owner_sim

# -----------------------------------------------------------------------------
# Making a world
# -----------------------------------------------------------------------------

func generate(world_seed: int) -> void:
	_ready = false
	for attempt in range(24):
		rng.seed = hash("realm:%d:%d" % [world_seed, attempt])
		_clear()
		if map.generate(rng) and _found_factions():
			break
	day = -float(HISTORY_YEARS * DAYS_PER_YEAR)
	while day < 0.0:
		_step(float(HFDefs.DAYS_PER_SEASON), false)
		day += float(HFDefs.DAYS_PER_SEASON)
	day = 0.0
	for f in factions:
		# History decides who holds what. How each one greets newcomers is its nature.
		f["standing"] = clampf(float(_kind(f)["start"]) + rng.randf_range(-6.0, 6.0), -90.0, 90.0)
		f["rest_until"] = rng.randf_range(0.2, 2.5)
		f["last"] = "Has heard there is smoke over the old clearing."
	_note("The colony lights its first hearth.", "colony")
	_ready = true
	_send_welcome()
	revision += 1

func _clear() -> void:
	factions.clear()
	settlements.clear()
	relations.clear()
	wars.clear()
	parties.clear()
	chronicle.clear()
	visits.clear()
	demands.clear()
	boats.clear()
	raid = {}
	last_threat_day = 0.0
	next_id = 1
	_told_about_dock = false

func _found_factions() -> bool:
	var by_land := map.flood(map.home, false)
	var used := {}
	for kind in HFRealmDefs.OPENING_KINDS:
		var data: Dictionary = HFRealmDefs.FACTION_KINDS[kind]
		var hostile := float(data["start"]) <= HFRealmDefs.HOSTILE_BELOW
		var needs_port := kind in ["fishers", "traders", "corsairs"]
		# Friends must be near enough to help, and enemies far enough to give warning.
		var cell := _find_site(10.0 if hostile else 6.0, 30.0 if hostile else 24.0, needs_port, not needs_port, by_land)
		if cell.x < 0:
			return false
		var f := _add_faction(kind, used)
		_add_settlement(f, cell, rng.randi_range(60, 140), true)
	return true

func _find_site(nearest: float, farthest: float, port: bool, by_road: bool, by_land: Dictionary) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_score := -1e9
	for attempt in range(260):
		var cell := Vector2i(rng.randi_range(2, map.w - 3), rng.randi_range(2, map.h - 3))
		if map.is_water(cell) or map.at(cell) == HFRealmMap.MOUNTAIN:
			continue
		var from_home := Vector2(cell).distance_to(Vector2(map.home))
		if from_home < nearest or from_home > farthest:
			continue
		if by_road and not by_land.has(cell) and map.land_path(map.home, cell).is_empty():
			continue
		var crowd := 99.0
		for s in settlements:
			crowd = minf(crowd, Vector2(cell).distance_to(Vector2(s["cell"])))
		if crowd < 5.0:
			continue
		var shore := map.has_shore(cell)
		if port and not shore:
			continue
		if port and map.water_path(map.home, cell).is_empty():
			continue
		var score := minf(crowd, 12.0) * 0.4 + (2.0 if shore else 0.0) + rng.randf() * 3.0
		if map.at(cell) in [HFRealmMap.PLAINS, HFRealmMap.FOREST]:
			score += 1.5
		if score > best_score:
			best_score = score
			best = cell
	return best

func _add_faction(kind: String, used: Dictionary = {}) -> Dictionary:
	var data: Dictionary = HFRealmDefs.FACTION_KINDS[kind]
	var place := _new_name(used)
	var titles: Array = data["title"]
	var f := {
		"id": _take_id(),
		"kind": kind,
		"name": "%s %s" % [place, titles[rng.randi_range(0, titles.size() - 1)]],
		"place": place,
		"leader": "%s %s" % [HFDefs.NAMES[rng.randi_range(0, HFDefs.NAMES.size() - 1)], HFDefs.SURNAMES[rng.randi_range(0, HFDefs.SURNAMES.size() - 1)]],
		"standing": float(data["start"]),
		"wealth": rng.randf_range(20.0, 45.0),
		"arms": rng.randf_range(4.0, 9.0) * (0.6 + float(data["aggression"])),
		"weary": 0.0,
		"alive": true,
		"rest_until": -1e9,
		"truce_until": -1e9,
		"visit_day": -1e9,
		"gift_day": -1e9,
		"help_day": -1e9,
		"aid_day": -1e9,
		"grudge": 0.0,
		"last": "",
	}
	factions.append(f)
	return f

func _new_name(used: Dictionary) -> String:
	for s in settlements:
		used[str(s["name"])] = true
	for attempt in range(60):
		var head: String = HFRealmDefs.NAME_HEADS[rng.randi_range(0, HFRealmDefs.NAME_HEADS.size() - 1)]
		var tail: String = HFRealmDefs.NAME_TAILS[rng.randi_range(0, HFRealmDefs.NAME_TAILS.size() - 1)]
		var name := head + tail
		if head.to_lower() != tail and not used.has(name):
			used[name] = true
			return name
	return "Farhold %d" % next_id

func _add_settlement(f: Dictionary, cell: Vector2i, people: int, capital: bool) -> Dictionary:
	var s := {
		"id": _take_id(),
		"name": str(f["place"]) if capital else _new_name({}),
		"faction": int(f["id"]),
		"cell": cell,
		"pop": float(people),
		"capital": capital,
		"port": map.has_shore(cell),
		"founded": day,
		"stock": {},
	}
	for id in HFRealmDefs.VALUES:
		s["stock"][id] = _usual_stock(s, id) * rng.randf_range(0.8, 1.2)
	settlements.append(s)
	return s

func _take_id() -> int:
	next_id += 1
	return next_id - 1

# -----------------------------------------------------------------------------
# Lookups
# -----------------------------------------------------------------------------

func _kind(f: Dictionary) -> Dictionary:
	return HFRealmDefs.FACTION_KINDS[str(f["kind"])]

func color_of(f: Dictionary) -> Color:
	return _kind(f)["color"]

func faction(id: int) -> Dictionary:
	return _by_id(factions, id)

func settlement(id: int) -> Dictionary:
	return _by_id(settlements, id)

func visit(id: int) -> Dictionary:
	return _by_id(visits, id)

func boat(id: int) -> Dictionary:
	return _by_id(boats, id)

func _by_id(list: Array, id: int) -> Dictionary:
	for entry in list:
		if int(entry["id"]) == id:
			return entry
	return {}

func living() -> Array:
	return factions.filter(func(f): return bool(f["alive"]))

func stance(f: Dictionary) -> String:
	return HFRealmDefs.stance_of(float(f["standing"]))

func holdings(f: Dictionary) -> Array:
	return settlements.filter(func(s): return int(s["faction"]) == int(f["id"]))

func seat(f: Dictionary) -> Dictionary:
	var held := holdings(f)
	for s in held:
		if bool(s["capital"]):
			return s
	return {} if held.is_empty() else held[0]

func strength(f: Dictionary) -> float:
	var people := 0.0
	for s in holdings(f):
		people += float(s["pop"])
	return people * 0.03 + float(f["arms"])

func _pair(a: int, b: int) -> String:
	return "%d:%d" % [mini(a, b), maxi(a, b)]

func relation(a: int, b: int) -> float:
	return float(relations.get(_pair(a, b), 0.0))

func _shift_relation(a: int, b: int, amount: float) -> void:
	relations[_pair(a, b)] = clampf(relation(a, b) + amount, -100.0, 100.0)

func at_war(a: int, b: int) -> bool:
	return wars.has(_pair(a, b))

func enemies_of(f: Dictionary) -> Array:
	return living().filter(func(other): return at_war(int(f["id"]), int(other["id"])))

func _adjust_standing(f: Dictionary, amount: float) -> void:
	var before := stance(f)
	f["standing"] = clampf(float(f["standing"]) + amount, -100.0, 100.0)
	var after := stance(f)
	revision += 1
	if before == after or not _ready:
		return
	match after:
		"ally":
			_tell("%s call the colony a friend. They will send help when it is needed." % f["name"], "story", "New allies", "info")
		"hostile":
			_tell("%s have turned against the colony." % f["name"], "danger", "New enemies", "danger")
		"neutral":
			if before == "hostile":
				_tell("%s have put away their quarrel with the colony." % f["name"], "story", "An old quarrel ends", "info")
			else:
				_tell("%s no longer count the colony among their friends." % f["name"], "warning")

func date_text(when: float) -> String:
	if when < 0.0:
		var years := int(ceilf(-when / float(DAYS_PER_YEAR)))
		return "%d year%s ago" % [years, "" if years == 1 else "s"]
	return "Day %d" % (int(when) + 1)

func _note(text: String, type: String) -> void:
	chronicle.append({"day": day, "text": text, "type": type})
	if chronicle.size() > CHRONICLE_LIMIT:
		chronicle.pop_front()
	revision += 1

# Something the colony itself hears about: it goes in both logs, and maybe on screen.
func _tell(text: String, type: String, title: String = "", severity: String = "info") -> void:
	_note(text, "colony")
	sim._log(text, type)
	if not title.is_empty():
		sim._alert(title, text, severity, 420.0)

# -----------------------------------------------------------------------------
# The living world
# -----------------------------------------------------------------------------

func tick(sim_dt: float, game_minutes: float) -> void:
	if not _ready:
		return
	var before := floori(day)
	day += game_minutes / DAY_MIN
	for passed in range(floori(day) - before):
		_step(1.0, true)
		_daily_colony_business()
	_move_parties(game_minutes)
	for v in visits.duplicate():
		_update_visit(v, sim_dt, game_minutes)
	_update_raid(game_minutes)

# One stretch of time for the whole world. History takes a season at a time and
# play takes a day at a time, through the same rules.
func _step(days: float, live: bool) -> void:
	for s in settlements:
		_grow(s, days)
	for f in living():
		f["weary"] = maxf(0.0, float(f["weary"]) - 0.35 * days)
		f["wealth"] = minf(160.0, float(f["wealth"]) + (0.25 + 0.12 * holdings(f).size()) * days * 0.5)
		if live:
			var natural := float(_kind(f)["start"])
			f["standing"] = move_toward(float(f["standing"]), natural, 0.12 * days)
		if day >= float(f["rest_until"]):
			_take_turn(f, live)
	if rng.randf() < 0.012 * days:
		_misfortune()
	_let_bonds_drift(days)
	if live and rng.randf() < 0.1:
		_raise_new_rivals()

# Neighbours fall back toward what their natures make of each other, and now and
# then something small, a stolen boat or a wedding, moves two of them.
func _let_bonds_drift(days: float) -> void:
	var here := living()
	for i in range(here.size()):
		for j in range(i + 1, here.size()):
			var a: Dictionary = here[i]
			var b: Dictionary = here[j]
			var natural := 28.0 - 78.0 * maxf(float(_kind(a)["aggression"]), float(_kind(b)["aggression"]))
			var bond := move_toward(relation(int(a["id"]), int(b["id"])), natural, 0.3 * days)
			if rng.randf() < 0.008 * days:
				bond += rng.randf_range(-30.0, 22.0)
			relations[_pair(int(a["id"]), int(b["id"]))] = clampf(bond, -100.0, 100.0)

func _grow(s: Dictionary, days: float) -> void:
	var room := 260.0
	match map.at(s["cell"]):
		HFRealmMap.PLAINS:
			room = 420.0
		HFRealmMap.FOREST:
			room = 320.0
		HFRealmMap.HILLS, HFRealmMap.SNOW:
			room = 180.0
	var people := float(s["pop"])
	s["pop"] = maxf(10.0, people + people * 0.004 * days * (1.0 - people / room))
	var pull := 1.0 - exp(-0.07 * days)
	var stock: Dictionary = s["stock"]
	for id in stock:
		stock[id] = maxf(0.0, lerpf(float(stock[id]), _usual_stock(s, id) * rng.randf_range(0.75, 1.25), pull))

func _usual_stock(s: Dictionary, id: String) -> float:
	var data := _kind(faction(int(s["faction"])))
	var amount := 11.0
	if id in data["makes"]:
		amount = 34.0
	elif id in data["wants"]:
		amount = 4.0
	return amount * (0.7 + float(s["pop"]) / 400.0) / sqrt(maxf(1.0, HFRealmDefs.value_of(id) * 0.5))

# Each faction weighs everything it could do and takes the best of it.
func _take_turn(f: Dictionary, live: bool) -> void:
	var best := {}
	for option in _options(f, live):
		option["score"] = float(option["score"]) + rng.randf_range(-12.0, 12.0)
		if best.is_empty() or float(option["score"]) > float(best["score"]):
			best = option
	if best.is_empty():
		return
	_act(f, str(best["do"]), int(best.get("target", COLONY)), live)
	f["rest_until"] = day + (rng.randf_range(1.5, 4.5) if live else rng.randf_range(40.0, 140.0))

func _options(f: Dictionary, live: bool) -> Array:
	var data := _kind(f)
	var aggression := float(data["aggression"])
	var greed := float(data["greed"])
	var weary := float(f["weary"])
	var mine := maxf(1.0, strength(f))
	var list: Array = [
		{"do": "rest", "score": 22.0 + weary * 0.4},
		{"do": "arm", "score": 18.0 + aggression * 26.0 - float(f["arms"]) * 1.3},
	]
	if settlements.size() < MAX_SETTLEMENTS:
		list.append({"do": "settle", "score": float(f["wealth"]) - 30.0 - 22.0 * holdings(f).size()})
	for other in living():
		var id := int(other["id"])
		if id == int(f["id"]):
			continue
		var bond := relation(int(f["id"]), id)
		var edge := mine / maxf(1.0, strength(other))
		if at_war(int(f["id"]), id):
			list.append({"do": "march", "target": id, "score": 34.0 + aggression * 30.0 + (edge - 1.0) * 24.0 - weary})
			list.append({"do": "peace", "target": id, "score": weary * 1.2 - aggression * 22.0 + (1.0 - edge) * 24.0})
		else:
			list.append({"do": "war", "target": id, "score": -bond * 0.35 + aggression * 34.0 + minf(edge - 1.0, 1.5) * 14.0 - weary * 0.8 - 14.0})
			if bond > -25.0:
				list.append({"do": "trade", "target": id, "score": 16.0 + greed * 24.0 + bond * 0.12})
	if live:
		list.append_array(_colony_options(f, aggression, greed))
	return list

func _colony_options(f: Dictionary, aggression: float, greed: float) -> Array:
	var list: Array = []
	var riches := colony_wealth()
	if stance(f) == "hostile":
		if day < float(f["truce_until"]) or not raid.is_empty() or _threat_on_the_way():
			return list
		var quiet := day - last_threat_day >= THREAT_GAP
		var way := _way_to_colony(f)
		if way.is_empty() or not quiet:
			return list
		if day >= FIRST_DEMAND_DAY and float(f["grudge"]) <= 0.0:
			list.append({"do": "demand", "score": 26.0 + greed * 34.0 + riches * 0.03})
		if day >= FIRST_RAID_DAY:
			list.append({"do": "raid", "score": 14.0 + aggression * 34.0 + riches * 0.05 + float(f["grudge"]) - sim.colony_defense() * 0.9 - float(f["weary"]) * 0.5})
		return list
	if _way_to_colony(f).is_empty():
		return list
	var friendly := stance(f) == "ally"
	if friendly and day - float(f["aid_day"]) > 6.0 and sim.food_total() < 30.0:
		list.append({"do": "aid", "score": 95.0})
	var wait := 4.0 if friendly else 5.5
	if day - float(f["visit_day"]) > wait and _colony_traffic() < 2:
		list.append({"do": "call", "score": 34.0 + greed * 22.0 + float(f["standing"]) * 0.2})
	return list

func _act(f: Dictionary, what: String, target: int, live: bool) -> void:
	var other := faction(target) if target != COLONY else {}
	match what:
		"rest":
			f["last"] = "Is mending roofs and counting stores."
		"arm":
			f["arms"] = minf(40.0, float(f["arms"]) + rng.randf_range(1.5, 4.0))
			f["wealth"] = maxf(0.0, float(f["wealth"]) - 5.0)
			f["last"] = "Is forging blades and drilling a watch."
		"settle":
			_settle(f)
		"trade":
			_send_goods(f, other, live)
		"war":
			_declare_war(f, other)
		"peace":
			wars.erase(_pair(int(f["id"]), target))
			_shift_relation(int(f["id"]), target, 35.0)
			f["last"] = "Has made peace with %s." % other["name"]
			_note("%s and %s make peace." % [f["name"], other["name"]], "peace")
		"march":
			_march(f, other, live)
		"call":
			_send_caller(f)
		"aid":
			_send_aid(f)
		"demand":
			_send_to_colony(f, "demand", {}, 0)
			last_threat_day = day
			f["last"] = "Has sent an envoy to the colony with a list."
		"raid":
			_launch_raid(f)

func _settle(f: Dictionary) -> void:
	var from := seat(f)
	var best := Vector2i(-1, -1)
	var best_score := -1e9
	for attempt in range(60):
		var cell: Vector2i = from["cell"] + Vector2i(rng.randi_range(-11, 11), rng.randi_range(-9, 9))
		if not map.inside(cell) or map.is_water(cell) or map.at(cell) == HFRealmMap.MOUNTAIN:
			continue
		if Vector2(cell).distance_to(Vector2(map.home)) < 5.0:
			continue
		var crowd := 99.0
		for s in settlements:
			crowd = minf(crowd, Vector2(cell).distance_to(Vector2(s["cell"])))
		if crowd < 4.5:
			continue
		var score := (2.0 if map.has_shore(cell) else 0.0) + (1.5 if map.at(cell) == HFRealmMap.PLAINS else 0.0) + rng.randf() * 2.0
		if score > best_score:
			best_score = score
			best = cell
	if best.x < 0:
		f["wealth"] = maxf(0.0, float(f["wealth"]) - 15.0)
		f["last"] = "Looked for new land and found none."
		return
	f["wealth"] = maxf(0.0, float(f["wealth"]) - 45.0)
	var s := _add_settlement(f, best, rng.randi_range(18, 40), false)
	f["last"] = "Has founded %s." % s["name"]
	_note("%s found the settlement of %s." % [f["name"], s["name"]], "founding")

func _send_goods(f: Dictionary, other: Dictionary, live: bool) -> void:
	f["last"] = "Has goods on the way to %s." % other["name"]
	if not live:
		_finish_trade(f, other)
		return
	var from := seat(f)
	var to := seat(other)
	if parties.size() < 14:
		_send_between("goods", f, from["cell"], to["cell"], int(other["id"]), float(_kind(f)["seafaring"]) >= 0.6)

func _finish_trade(f: Dictionary, other: Dictionary) -> void:
	_shift_relation(int(f["id"]), int(other["id"]), 5.0)
	f["wealth"] = float(f["wealth"]) + 5.0
	other["wealth"] = float(other["wealth"]) + 4.0

func _declare_war(f: Dictionary, other: Dictionary) -> void:
	wars.append(_pair(int(f["id"]), int(other["id"])))
	_shift_relation(int(f["id"]), int(other["id"]), -30.0)
	f["last"] = "Has gone to war with %s." % other["name"]
	_note("%s declare war on %s." % [f["name"], other["name"]], "war")
	if _ready:
		sim._log("Word from the road: %s are at war with %s." % [f["name"], other["name"]], "info")

func _march(f: Dictionary, other: Dictionary, live: bool) -> void:
	var from := seat(f)
	var goal := {}
	var near := 1e9
	for s in holdings(other):
		var gap := Vector2(s["cell"]).distance_to(Vector2(from["cell"]))
		# In history no faction loses its last home, so every world opens with all seven.
		if not live and bool(s["capital"]):
			gap += 1000.0
		if gap < near:
			near = gap
			goal = s
	if goal.is_empty():
		return
	f["last"] = "Is marching on %s." % goal["name"]
	if live:
		_send_between("war", f, from["cell"], goal["cell"], int(goal["id"]), float(_kind(f)["seafaring"]) >= 0.8)
	else:
		_fight_for(f, goal, false)

func _fight_for(f: Dictionary, goal: Dictionary, live: bool) -> void:
	var holder := faction(int(goal["faction"]))
	if holder.is_empty() or int(holder["id"]) == int(f["id"]):
		return
	var attack := strength(f) * rng.randf_range(0.6, 1.3)
	var defence := strength(holder) * rng.randf_range(0.7, 1.4)
	for side in [f, holder]:
		side["arms"] = maxf(0.0, float(side["arms"]) * rng.randf_range(0.55, 0.85))
		side["weary"] = minf(100.0, float(side["weary"]) + 16.0)
	goal["pop"] = maxf(10.0, float(goal["pop"]) * 0.88)
	_shift_relation(int(f["id"]), int(holder["id"]), -8.0)
	# A capital is walled: it takes a clear win to bring one down.
	if bool(goal["capital"]) and live:
		defence *= 1.5
	if attack <= defence:
		_note("%s hold %s against %s." % [holder["name"], goal["name"], f["name"]], "war")
		return
	if bool(goal["capital"]) and not live:
		f["wealth"] = float(f["wealth"]) + 12.0
		_note("%s sack %s and leave it to %s." % [f["name"], goal["name"], holder["name"]], "war")
		return
	goal["faction"] = int(f["id"])
	goal["capital"] = false
	_note("%s take %s from %s." % [f["name"], goal["name"], holder["name"]], "war")
	if _ready:
		sim._log("Word from the road: %s have taken %s." % [f["name"], goal["name"]], "info")
	if holdings(holder).is_empty():
		_fall(holder, f)

func _fall(f: Dictionary, victor: Dictionary) -> void:
	f["alive"] = false
	f["last"] = "Is no more."
	wars = wars.filter(func(pair): return not int(f["id"]) in Array(str(pair).split(":")).map(func(part): return int(part)))
	parties = parties.filter(func(p): return int(p["faction"]) != int(f["id"]) or str(p["kind"]) == "voyage")
	demands = demands.filter(func(d): return int(d["faction"]) != int(f["id"]))
	_tell("%s are gone. %s hold the last of their land." % [f["name"], victor["name"]], "story", "A faction falls", "info")

func _misfortune() -> void:
	if settlements.is_empty():
		return
	var s: Dictionary = settlements[rng.randi_range(0, settlements.size() - 1)]
	var trouble: Array = [["A fever", 0.75], ["A flood", 0.85], ["A great fire", 0.8], ["A failed harvest", 0.88]][rng.randi_range(0, 3)]
	s["pop"] = maxf(10.0, float(s["pop"]) * float(trouble[1]))
	for id in s["stock"]:
		s["stock"][id] = float(s["stock"][id]) * 0.5
	_note("%s strikes %s." % [trouble[0], s["name"]], "trouble")

# If every enemy has fallen or been won over, someone new comes looking for trouble.
func _raise_new_rivals() -> void:
	var hostile := living().filter(func(f): return stance(f) == "hostile")
	if not hostile.is_empty() or living().size() >= 9:
		return
	var kind: String = HFRealmDefs.SPLINTER_KINDS[rng.randi_range(0, HFRealmDefs.SPLINTER_KINDS.size() - 1)]
	var cell := _find_site(9.0, 34.0, kind == "corsairs", kind != "corsairs", {})
	if cell.x < 0:
		return
	var f := _add_faction(kind)
	_add_settlement(f, cell, 50, true)
	f["rest_until"] = day + 4.0
	f["truce_until"] = day + 5.0
	f["last"] = "Has raised a new banner at %s." % f["place"]
	_tell("A new banner flies over %s. %s answer to nobody." % [f["place"], f["name"]], "warning", "A new faction rises", "warning")

# -----------------------------------------------------------------------------
# Parties on the road and on the water
# -----------------------------------------------------------------------------

func _put_on_the_way(kind: String, faction_id: int, target: int, path: Array, water: bool, cargo: Dictionary = {}, size: int = 0) -> Dictionary:
	var party := {
		"id": _take_id(), "kind": kind, "faction": faction_id, "target": target, "water": water, "path": path,
		"at": 0.0, "speed": SEA_SPEED if water else LAND_SPEED, "cargo": cargo, "size": size, "boat": -1,
	}
	parties.append(party)
	revision += 1
	return party

func _send_between(kind: String, f: Dictionary, from: Vector2i, to: Vector2i, target: int, prefer_water: bool) -> void:
	var by_land := map.land_path(from, to)
	var by_water: Array = map.water_path(from, to) if prefer_water or by_land.is_empty() else []
	if not by_water.is_empty():
		_put_on_the_way(kind, int(f["id"]), target, by_water, true)
	elif not by_land.is_empty():
		_put_on_the_way(kind, int(f["id"]), target, by_land, false)

func party_cell(party: Dictionary) -> Vector2:
	var path: Array = party["path"]
	var at := clampf(float(party["at"]), 0.0, float(path.size() - 1))
	var here := Vector2(path[floori(at)])
	var next := Vector2(path[mini(floori(at) + 1, path.size() - 1)])
	return here.lerp(next, at - floorf(at))

func days_left(party: Dictionary) -> float:
	return maxf(0.0, (float(party["path"].size() - 1) - float(party["at"])) / float(party["speed"]))

func _move_parties(game_minutes: float) -> void:
	for party in parties.duplicate():
		party["at"] = float(party["at"]) + float(party["speed"]) * game_minutes / DAY_MIN
		if float(party["at"]) >= float(party["path"].size() - 1) and parties.has(party):
			parties.erase(party)
			revision += 1
			_arrive(party)

func _arrive(party: Dictionary) -> void:
	var f := faction(int(party["faction"]))
	match str(party["kind"]):
		"goods":
			var other := faction(int(party["target"]))
			if not other.is_empty() and bool(other["alive"]) and not at_war(int(f["id"]), int(other["id"])):
				_finish_trade(f, other)
		"war":
			var goal := settlement(int(party["target"]))
			if not goal.is_empty() and at_war(int(f["id"]), int(goal["faction"])):
				_fight_for(f, goal, true)
		"call":
			_open_visit(f, party)
		"aid":
			_receive_aid(f, party["cargo"])
		"demand":
			_open_demand(f)
		"raid":
			_start_raid(f, party)
		"voyage":
			_boat_reaches_port(party)
		"homeward":
			_boat_comes_home(party)

func _prefers_water(f: Dictionary) -> bool:
	return float(_kind(f)["seafaring"]) >= 0.8

# How this faction would come to the colony: {path, water}, or empty if it cannot.
# Peaceful boats need a dock to tie up at; corsairs do not wait to be invited.
func _way_to_colony(f: Dictionary) -> Dictionary:
	var from := seat(f)
	if from.is_empty():
		return {}
	var can_land := stance(f) == "hostile" or sim.has_built("dock")
	var by_water: Array = map.water_path(from["cell"], map.home) if can_land else []
	var by_land: Array = map.land_path(from["cell"], map.home)
	if not by_water.is_empty() and (by_land.is_empty() or _prefers_water(f)):
		return {"path": by_water, "water": true}
	return {} if by_land.is_empty() else {"path": by_land, "water": false}

func _send_to_colony(f: Dictionary, kind: String, cargo: Dictionary, size: int) -> Dictionary:
	var way := _way_to_colony(f)
	if way.is_empty():
		return {}
	return _put_on_the_way(kind, int(f["id"]), COLONY, way["path"], bool(way["water"]), cargo, size)

func _colony_traffic() -> int:
	var count := visits.size()
	for party in parties:
		if str(party["kind"]) == "call":
			count += 1
	return count

func _threat_on_the_way() -> bool:
	for party in parties:
		if str(party["kind"]) in ["demand", "raid"]:
			return true
	return not demands.is_empty()

func colony_wealth() -> float:
	return HFRealmDefs.worth(sim.resources) + float(sim.buildings.size()) * 8.0

func _daily_colony_business() -> void:
	for d in demands.duplicate():
		if day >= float(d["until"]):
			_refuse(d, "The colony lets the deadline from %s pass.")
	for party in parties.duplicate():
		if int(party["boat"]) != -1:
			_brave_the_water(party)
	if not _told_about_dock and day >= 2.0 and not sim.has_built("dock"):
		_told_about_dock = true
		_tell("A trading boat slows at the river mouth, finds nowhere to tie up, and sails on. A dock would change that.", "story")

# -----------------------------------------------------------------------------
# Traders at the colony
# -----------------------------------------------------------------------------

func _send_welcome() -> void:
	var nearest := {}
	var steps := 100000
	for f in living():
		if stance(f) != "ally":
			continue
		var way := _way_to_colony(f)
		if not way.is_empty() and way["path"].size() < steps:
			steps = way["path"].size()
			nearest = f
	if not nearest.is_empty():
		_send_caller(nearest)
		nearest["rest_until"] = day + 4.0

func _send_caller(f: Dictionary) -> void:
	var party := _send_to_colony(f, "call", {}, 0)
	if party.is_empty():
		return
	f["visit_day"] = day
	f["last"] = "Has sent a %s to trade with the colony." % ("boat" if bool(party["water"]) else "caravan")

func _open_visit(f: Dictionary, party: Dictionary) -> void:
	if f.is_empty() or not bool(f["alive"]) or stance(f) == "hostile":
		return
	var by_water := bool(party["water"])
	var route: Array = HFRealmShore.boat_route(sim, visits.size()) if by_water else HFRealmShore.road_in(sim, visits.size())
	if route.is_empty():
		return
	var home := seat(f)
	var goods := {}
	var data := _kind(f)
	var hold := 62 if by_water else 40
	for id in data["makes"]:
		goods[id] = mini(int(home["stock"].get(id, 0.0)), rng.randi_range(8, 16))
	var others: Array = HFRealmDefs.VALUES.keys().filter(func(id): return not goods.has(id) and not id in data["wants"])
	for pick in range(4 if by_water else 3):
		var id: String = others[rng.randi_range(0, others.size() - 1)]
		goods[id] = maxi(int(goods.get(id, 0)), mini(int(home["stock"].get(id, 0.0)), rng.randi_range(2, 7)))
	var total := 0
	for id in goods.keys():
		goods[id] = mini(int(goods[id]), hold - total)
		total += int(goods[id])
		if int(goods[id]) <= 0:
			goods.erase(id)
	var hulls: Array = []
	if float(data["seafaring"]) >= 0.8:
		hulls.append("rowboat")
		if rng.randf() < 0.65:
			hulls.append("sloop")
		if rng.randf() < 0.35:
			hulls.append("cog")
	var v := {
		"id": _take_id(), "faction": int(f["id"]), "settlement": int(home["id"]), "water": by_water,
		"stock": goods, "boats": hulls, "left": VISIT_MINUTES, "state": "arriving",
		"pos": route[0], "route": route, "leg": 1, "berth": visits.size(),
	}
	visits.append(v)
	revision += 1
	var how := "A trading boat from %s ties up at the dock." if by_water else "A caravan from %s comes up the trail."
	_tell(how % f["name"], "story", "Traders have come", "info")

func _update_visit(v: Dictionary, sim_dt: float, game_minutes: float) -> void:
	var state := str(v["state"])
	if state == "trading":
		v["left"] = float(v["left"]) - game_minutes
		if float(v["left"]) <= 0.0:
			_send_visitor_off(v)
		return
	var route: Array = v["route"]
	var budget := (VISIT_SAIL if bool(v["water"]) else VISIT_WALK) * sim_dt
	while budget > 0.0 and int(v["leg"]) < route.size():
		var goal := Vector2(route[int(v["leg"])])
		var here := Vector2(v["pos"])
		var gap := here.distance_to(goal)
		if gap <= budget:
			v["pos"] = goal
			v["leg"] = int(v["leg"]) + 1
			budget -= gap
		else:
			v["pos"] = here.move_toward(goal, budget)
			budget = 0.0
	if int(v["leg"]) >= route.size():
		if state == "arriving":
			v["state"] = "trading"
		else:
			visits.erase(v)
		revision += 1

func _send_visitor_off(v: Dictionary) -> void:
	v["state"] = "leaving"
	v["route"] = Array(v["route"])
	v["route"].reverse()
	v["leg"] = 1
	revision += 1

func can_trade(v: Dictionary) -> bool:
	return not v.is_empty() and str(v["state"]) != "leaving"

# The best talker in the colony shaves a little off every price.
func _haggle() -> float:
	var best := 0.0
	for c in sim.colonists:
		if not bool(c.get("dead", false)):
			best = maxf(best, sim.skill_value(c, "social"))
	return clampf(best * 0.01, 0.0, 0.1)

# What one unit changes hands for at a settlement. Scarce goods cost more there,
# plentiful goods less, and friends get kinder terms than strangers.
func price(s: Dictionary, id: String, colony_buys: bool) -> float:
	var f := faction(int(s["faction"]))
	var scarcity := clampf(sqrt(11.0 / maxf(1.0, float(s["stock"].get(id, 0.0)))), 0.6, 1.7)
	var warmth := clampf((float(f["standing"]) - HFRealmDefs.HOSTILE_BELOW) / 135.0, 0.0, 1.0)
	var terms := lerpf(1.35, 1.12, warmth) - _haggle() if colony_buys else lerpf(0.74, 0.9, warmth) + _haggle()
	return HFRealmDefs.value_of(id) * scarcity * terms

func visit_price(v: Dictionary, id: String, colony_buys: bool) -> float:
	var s := settlement(int(v["settlement"]))
	return HFRealmDefs.value_of(id) if s.is_empty() else price(s, id, colony_buys)

func boat_price(v: Dictionary, key: String) -> float:
	var f := faction(int(v["faction"]))
	return float(HFRealmDefs.BOATS[key]["price"]) * (0.85 if stance(f) == "ally" else 1.0)

func deal_worth(v: Dictionary, give: Dictionary, take: Dictionary, boat_key: String = "") -> Dictionary:
	var offered := 0.0
	var asked := 0.0
	for id in give:
		offered += visit_price(v, str(id), false) * float(give[id])
	for id in take:
		asked += visit_price(v, str(id), true) * float(take[id])
	if not boat_key.is_empty():
		asked += boat_price(v, boat_key)
	return {"offered": offered, "asked": asked}

# Swaps goods with a visiting trader. Returns why not, or an empty string.
func make_deal(visit_id: int, give: Dictionary, take: Dictionary, boat_key: String = "") -> String:
	var v := visit(visit_id)
	if not can_trade(v):
		return "Those traders have gone."
	var given := 0
	var taken := 0
	for id in give:
		if int(give[id]) < 0 or sim.resource_qty(str(id)) < int(give[id]):
			return "The stores do not hold that much %s." % HFDefs.resource_name(str(id)).to_lower()
		given += int(give[id])
	for id in take:
		if int(take[id]) < 0 or int(v["stock"].get(id, 0)) < int(take[id]):
			return "They did not bring that much %s." % HFDefs.resource_name(str(id)).to_lower()
		taken += int(take[id])
	if given == 0 and taken == 0 and boat_key.is_empty():
		return "Put something on the table first."
	if not boat_key.is_empty():
		if not boat_key in v["boats"]:
			return "That boat is not for sale."
		if free_berths() <= 0:
			return "A boat needs a free berth. Build a dock at the water's edge." if not sim.has_built("dock") else "Every berth is taken. Build another dock."
	if taken - given > int(sim.storage_free()):
		return "There is no room in the stores for all of that."
	var worth := deal_worth(v, give, take, boat_key)
	if float(worth["offered"]) + 0.05 < float(worth["asked"]):
		return "They want more for that."
	var s := settlement(int(v["settlement"]))
	for id in give:
		sim.remove_resource(str(id), int(give[id]))
		if not s.is_empty():
			s["stock"][id] = float(s["stock"].get(id, 0.0)) + float(give[id])
	for id in take:
		sim.add_resource(str(id), int(take[id]), false)
		v["stock"][id] = int(v["stock"][id]) - int(take[id])
		if int(v["stock"][id]) <= 0:
			v["stock"].erase(id)
		if not s.is_empty():
			s["stock"][id] = maxf(0.0, float(s["stock"].get(id, 0.0)) - float(take[id]))
	var f := faction(int(v["faction"]))
	if not boat_key.is_empty():
		v["boats"].erase(boat_key)
		_gain_boat(boat_key, f)
	# Anything over the price is taken as a gift.
	var extra := float(worth["offered"]) - float(worth["asked"])
	_adjust_standing(f, minf(4.0, float(worth["asked"]) / 25.0) + minf(8.0, extra / 6.0))
	for rival in enemies_of(f):
		_adjust_standing(rival, -1.0)
	f["wealth"] = float(f["wealth"]) + minf(8.0, float(worth["offered"]) * 0.1)
	sim.stats["trades"] = int(sim.stats.get("trades", 0)) + 1
	var gained := HFRealmDefs.goods_text(take)
	if not boat_key.is_empty():
		var hull := "a " + str(HFRealmDefs.BOATS[boat_key]["name"]).to_lower()
		gained = hull if taken == 0 else gained + ", with " + hull
	_tell("The colony trades %s to %s for %s." % [HFRealmDefs.goods_text(give), f["name"], gained], "story")
	sim.changed.emit()
	return ""

# -----------------------------------------------------------------------------
# Gifts, demands and help
# -----------------------------------------------------------------------------

# A modest present picked from what they want most and the colony can spare.
func gift_for(f: Dictionary) -> Dictionary:
	var basket := {}
	var room := 24.0
	var picks: Array = Array(_kind(f)["wants"]).duplicate()
	picks.append_array(["wood", "stone", "berries", "grain"])
	for id in picks:
		var spare := sim.resource_qty(id) / 2
		var amount := mini(spare, int(ceilf(room / HFRealmDefs.value_of(id))))
		if amount > 0 and not basket.has(id):
			basket[id] = amount
			room -= float(amount) * HFRealmDefs.value_of(id)
		if room <= 0.0:
			break
	return basket if room <= 4.0 else {}

func gift_error(f: Dictionary) -> String:
	if f.is_empty() or not bool(f["alive"]):
		return "There is nobody left to send it to."
	if day - float(f["gift_day"]) < 4.0:
		return "They are still thanking you for the last one."
	if _way_to_colony(f).is_empty():
		return "There is no road to them. They can only be reached by boat."
	if gift_for(f).is_empty():
		return "The stores are too thin for a gift."
	return ""

func send_gift(faction_id: int) -> String:
	var f := faction(faction_id)
	var error := gift_error(f)
	if not error.is_empty():
		return error
	var basket := gift_for(f)
	for id in basket:
		sim.remove_resource(id, int(basket[id]))
	f["gift_day"] = day
	f["grudge"] = maxf(0.0, float(f["grudge"]) - 20.0)
	_tell("A runner carries %s to %s." % [HFRealmDefs.goods_text(basket), f["name"]], "story")
	_adjust_standing(f, 9.0 if stance(f) == "hostile" else 11.0)
	sim.changed.emit()
	return ""

func _open_demand(f: Dictionary) -> void:
	if f.is_empty() or stance(f) != "hostile":
		return
	var goods := {}
	var worth := clampf(18.0 + colony_wealth() * 0.05 + day * 0.4, 20.0, 90.0)
	var held: Array = HFRealmDefs.VALUES.keys().filter(func(id): return sim.resource_qty(id) >= 6)
	held.sort_custom(func(a, b): return sim.resource_qty(a) * HFRealmDefs.value_of(a) > sim.resource_qty(b) * HFRealmDefs.value_of(b))
	for id in held.slice(0, 3):
		var amount := mini(sim.resource_qty(id) * 2 / 3, int(ceilf(worth / 2.0 / HFRealmDefs.value_of(id))))
		if amount > 0 and worth > 0.0:
			goods[id] = amount
			worth -= float(amount) * HFRealmDefs.value_of(id)
	if goods.is_empty():
		goods = {"wood": 10}
	demands.append({"id": _take_id(), "faction": int(f["id"]), "goods": goods, "until": day + 2.0})
	_tell("%s want %s within two days, or they will come and take more." % [f["name"], HFRealmDefs.goods_text(goods)], "danger", "A demand for tribute", "danger")

func pay_demand(demand_id: int) -> String:
	var d := _by_id(demands, demand_id)
	if d.is_empty():
		return "That demand is settled."
	if not sim.has_resources(d["goods"]):
		return "The stores do not hold enough to pay."
	var f := faction(int(d["faction"]))
	for id in d["goods"]:
		sim.remove_resource(str(id), int(d["goods"][id]))
	demands.erase(d)
	f["truce_until"] = day + 10.0
	f["grudge"] = 0.0
	_tell("The colony pays %s. They promise ten quiet days." % f["name"], "warning")
	_adjust_standing(f, 6.0)
	sim.changed.emit()
	return ""

func refuse_demand(demand_id: int) -> String:
	var d := _by_id(demands, demand_id)
	if d.is_empty():
		return "That demand is settled."
	_refuse(d, "The colony sends the envoy from %s home with nothing.")
	return ""

func _refuse(d: Dictionary, line: String) -> void:
	demands.erase(d)
	var f := faction(int(d["faction"]))
	f["grudge"] = 40.0
	f["rest_until"] = day + 0.5
	last_threat_day = day - THREAT_GAP
	_tell(line % f["name"], "warning")
	_adjust_standing(f, -6.0)

func help_error(f: Dictionary) -> String:
	if f.is_empty() or not bool(f["alive"]) or stance(f) != "ally":
		return "Only an ally will come when called."
	if day - float(f["help_day"]) < 8.0:
		return "They have only just helped. Give them time."
	if _way_to_colony(f).is_empty():
		return "They have no way to reach the colony. A dock would let their boats land."
	return ""

# Allies answer the need at hand: fighters if raiders are coming, food if not.
func ask_help(faction_id: int) -> String:
	var f := faction(faction_id)
	var error := help_error(f)
	if not error.is_empty():
		return error
	f["help_day"] = day
	for party in parties:
		if str(party["kind"]) == "raid":
			party["size"] = maxi(1, int(party["size"]) - 2)
			_tell("Fighters from %s ride out to thin the raiders on the road." % f["name"], "story")
			_adjust_standing(f, -6.0)
			return ""
	if not raid.is_empty():
		var turned := 0
		for r in _raiders():
			if turned < 2 and not bool(r["fleeing"]):
				r["fleeing"] = true
				turned += 1
		_tell("Horns from %s sound in the trees, and raiders break and run." % f["name"], "story")
		_adjust_standing(f, -6.0)
		return ""
	_send_aid(f)
	_adjust_standing(f, -6.0)
	return ""

func _send_aid(f: Dictionary) -> void:
	var goods := {"grain": rng.randi_range(8, 14), "meal": rng.randi_range(4, 8), "herbs": rng.randi_range(2, 5)}
	if _send_to_colony(f, "aid", goods, 0).is_empty():
		return
	f["aid_day"] = day
	f["last"] = "Has sent food to the colony."
	_tell("%s have heard of the colony's need. Food is on the way." % f["name"], "story", "Help is coming", "info")

func _receive_aid(f: Dictionary, goods: Dictionary) -> void:
	for id in goods:
		sim.add_resource(str(id), int(goods[id]), false)
	_tell("%s bring %s, and ask for nothing." % [f["name"], HFRealmDefs.goods_text(goods)], "story", "Help arrives", "info")

# -----------------------------------------------------------------------------
# Raids
# -----------------------------------------------------------------------------

func _launch_raid(f: Dictionary) -> void:
	var size := clampi(2 + floori(day / 14.0) + floori(colony_wealth() / 350.0), 2, 6)
	var party := _send_to_colony(f, "raid", {}, size)
	if party.is_empty():
		return
	last_threat_day = day
	f["grudge"] = 0.0
	f["last"] = "Has sent raiders toward the colony."
	# A friend beside the road will not let them pass untouched.
	for friend in living():
		if stance(friend) != "ally" or int(party["size"]) <= 1:
			continue
		var close := false
		for s in holdings(friend):
			for cell in party["path"]:
				if Vector2(cell).distance_to(Vector2(s["cell"])) < 3.5:
					close = true
		if close:
			party["size"] = int(party["size"]) - 1
			_note("%s ambush raiders bound for the colony." % friend["name"], "colony")
			break
	_tell("%s are on the move. Raiders could reach the colony in about %s." % [f["name"], _days_text(days_left(party))], "danger", "Raiders on the way", "danger")

func _days_text(days: float) -> String:
	if days < 1.0:
		return "%d hours" % maxi(1, roundi(days * 24.0))
	var whole := roundi(days)
	return "%d day%s" % [whole, "" if whole == 1 else "s"]

func _start_raid(f: Dictionary, party: Dictionary) -> void:
	if f.is_empty() or stance(f) != "hostile" or not raid.is_empty():
		return
	var landing := HFRealmShore.raid_landing(sim, bool(party["water"]))
	if landing.x < 0:
		return
	var count := int(party["size"])
	raid = {"faction": int(f["id"]), "size": count, "downed": 0, "stolen": {}, "left": RAID_MINUTES, "exit": landing}
	for i in range(count):
		HFRealmShore.spawn_raider(sim, f, landing + Vector2i(i % 3 - 1, i / 3))
	_tell("%s have reached the clearing. They are after the stores." % f["name"], "danger", "Raiders!", "danger")

func _raiders() -> Array:
	return sim.animals.filter(func(a): return bool(a.get("raider", false)))

func _update_raid(game_minutes: float) -> void:
	if raid.is_empty():
		return
	raid["left"] = float(raid["left"]) - game_minutes
	if _raiders().is_empty():
		_end_raid()

# One raider's turn. They push for the stores, fight whoever gets in the way,
# and run for the trees once they have something or have had enough.
func drive_raider(r: Dictionary, sim_dt: float) -> void:
	var here := Vector2(r["pos"])
	var late := raid.is_empty() or float(raid["left"]) <= 0.0
	if late or float(r["hp"]) < float(r["max_hp"]) * 0.3:
		r["fleeing"] = true
	if bool(r["fleeing"]):
		var exit: Vector2i = raid.get("exit", Vector2i(2, 16))
		if here.distance_to(Vector2(exit) + Vector2(0.5, 0.5)) < 1.6:
			_raider_escapes(r)
			return
		if float(r["path_timer"]) <= 0.0:
			r["path_timer"] = 1.0
			r["path"] = HFRealmShore.way_out(sim, sim.tile_of(here), exit)
			if r["path"].is_empty():
				# Shut in. They wait for an opening, but never past the end of the
				# raid, or no enemy could ever move against the colony again.
				if late:
					sim._log("%s finds a gap and slips away." % r["name"], "story")
					_raider_escapes(r)
					return
			elif here.distance_to(Vector2(r["path"][-1]) + Vector2(0.5, 0.5)) < 1.6:
				_raider_escapes(r)
				return
	else:
		var foe := sim._nearest_colonist_to(here, 4.5)
		if not foe.is_empty():
			if here.distance_to(Vector2(foe["pos"])) < 1.4:
				if float(r["attack_cooldown"]) <= 0.0:
					sim._animal_attack(r, foe)
			else:
				_walk_raider(r, sim._best_adjacent_to_tile(sim.colonist_tile(foe), here))
		else:
			var store := HFRealmShore.stores_tile(sim, here)
			if here.distance_to(Vector2(store) + Vector2(0.5, 0.5)) < 1.8:
				_grab_loot(r)
			else:
				_walk_raider(r, store)
	sim._advance_animal(r, sim_dt)

func _walk_raider(r: Dictionary, goal: Vector2i) -> void:
	if float(r["path_timer"]) > 0.0 or goal.x < 0:
		return
	r["path_timer"] = 1.0
	var path := sim._find_path(sim.tile_of(Vector2(r["pos"])), goal)
	if not path.is_empty():
		r["path"] = path

func _grab_loot(r: Dictionary) -> void:
	r["fleeing"] = true
	r["path_timer"] = 0.0
	var pick := ""
	var most := 0.0
	for id in sim.resources:
		var worth := float(sim.resource_qty(id)) * HFRealmDefs.value_of(id) * rng.randf_range(0.5, 1.0)
		if worth > most:
			most = worth
			pick = id
	if pick.is_empty():
		return
	var amount := sim.remove_resource(pick, maxi(1, int(16.0 / HFRealmDefs.value_of(pick))))
	r["loot"] = {pick: amount}
	sim._log("A raider makes off with %s." % HFRealmDefs.goods_text(r["loot"]), "danger")

func _raider_escapes(r: Dictionary) -> void:
	sim.animals.erase(r)
	if raid.is_empty():
		return
	for id in r["loot"]:
		raid["stolen"][id] = int(raid["stolen"].get(id, 0)) + int(r["loot"][id])

func raider_downed(c: Dictionary, r: Dictionary) -> void:
	for id in r["loot"]:
		sim._spawn_pile(str(id), int(r["loot"][id]), sim.tile_of(Vector2(r["pos"])))
	if not raid.is_empty():
		raid["downed"] = int(raid["downed"]) + 1
	sim.stats["raiders"] = int(sim.stats.get("raiders", 0)) + 1
	sim._log("%s brings down %s." % [str(c["first_name"]), str(r["name"]).to_lower()], "story")

func _end_raid() -> void:
	var f := faction(int(raid["faction"]))
	var downed := int(raid["downed"])
	var stolen: Dictionary = raid["stolen"]
	raid = {}
	last_threat_day = day
	if f.is_empty():
		return
	f["arms"] = maxf(0.0, float(f["arms"]) - float(downed) * 2.0)
	f["weary"] = minf(100.0, float(f["weary"]) + 10.0 + float(downed) * 6.0)
	f["truce_until"] = day + 5.0 + float(downed) * 2.0
	if stolen.is_empty():
		_tell("%s run for the trees with empty hands." % f["name"], "story", "The raid is beaten off", "info")
		for c in sim.colonists:
			sim._add_mood(c, "We held the clearing", 10.0, 24.0)
	else:
		_tell("%s get away with %s." % [f["name"], HFRealmDefs.goods_text(stolen)], "danger", "The raid is over", "warning")

# -----------------------------------------------------------------------------
# The colony's own boats
# -----------------------------------------------------------------------------

func berth_total() -> int:
	return sim.count_built("dock") * BOATS_PER_DOCK

func free_berths() -> int:
	return maxi(0, berth_total() - boats.size())

func _gain_boat(key: String, f: Dictionary) -> void:
	var taken := boats.map(func(b): return str(b["name"]))
	var free: Array = Array(HFRealmDefs.BOAT_NAMES).filter(func(name): return not name in taken)
	var name: String = free[rng.randi_range(0, free.size() - 1)] if not free.is_empty() else "Boat %d" % next_id
	boats.append({"id": _take_id(), "key": key, "name": name, "condition": 100.0, "state": "docked", "wants": [], "port": -1, "last": "Bought from %s." % f["name"]})
	revision += 1

# Ports a boat could sail to: [{settlement, days}], nearest first.
func ports_for(b: Dictionary) -> Array:
	var list: Array = []
	var speed := float(HFRealmDefs.BOATS[str(b["key"])]["speed"])
	for s in settlements:
		var f := faction(int(s["faction"]))
		if not bool(s["port"]) or stance(f) == "hostile":
			continue
		var way := map.water_path(map.home, s["cell"])
		if not way.is_empty():
			list.append({"settlement": int(s["id"]), "days": float(way.size() - 1) / speed})
	list.sort_custom(func(a, c): return float(a["days"]) < float(c["days"]))
	return list

func sail_error(b: Dictionary, settlement_id: int, cargo: Dictionary) -> String:
	if b.is_empty() or str(b["state"]) != "docked":
		return "That boat is away."
	if not sim.has_built("dock"):
		return "The boat needs a working dock to load."
	if float(b["condition"]) < BOAT_MIN_CONDITION:
		return "She would not survive the trip. Repair her first."
	var s := settlement(settlement_id)
	if s.is_empty():
		return "Choose a port."
	if stance(faction(int(s["faction"]))) == "hostile":
		return "They would sink her at the harbor mouth."
	var total := 0
	for id in cargo:
		if int(cargo[id]) < 0 or sim.resource_qty(str(id)) < int(cargo[id]):
			return "The stores do not hold that much %s." % HFDefs.resource_name(str(id)).to_lower()
		total += int(cargo[id])
	if total == 0:
		return "Load something to trade."
	var data: Dictionary = HFRealmDefs.BOATS[str(b["key"])]
	if total > int(data["hold"]):
		return "She only carries %d." % int(data["hold"])
	var food_left := sim.food_units()
	for id in cargo:
		if float(HFDefs.RESOURCES[id].get("food", 0.0)) > 0.0:
			food_left -= int(cargo[id])
	if food_left < int(data["provisions"]):
		return "The crew needs %d food for the trip." % int(data["provisions"])
	if map.water_path(map.home, s["cell"]).is_empty():
		return "There is no water route there."
	return ""

# Sends a boat to trade. The crew sells the cargo and spends it on `wants`.
func send_boat(boat_id: int, settlement_id: int, cargo: Dictionary, wants: Array) -> String:
	var b := boat(boat_id)
	var error := sail_error(b, settlement_id, cargo)
	if not error.is_empty():
		return error
	var data: Dictionary = HFRealmDefs.BOATS[str(b["key"])]
	var aboard := {}
	for id in cargo:
		if int(cargo[id]) > 0:
			aboard[str(id)] = sim.remove_resource(str(id), int(cargo[id]))
	for i in range(int(data["provisions"])):
		var food := sim.best_food()
		if not food.is_empty():
			sim.remove_resource(food, 1)
	var s := settlement(settlement_id)
	b["state"] = "away"
	b["port"] = settlement_id
	b["wants"] = wants.duplicate()
	b["last"] = "Bound for %s with %s." % [s["name"], HFRealmDefs.goods_text(aboard)]
	_add_voyage("voyage", b, map.water_path(map.home, s["cell"]), aboard)
	_tell("The %s casts off for %s with %s." % [b["name"], s["name"], HFRealmDefs.goods_text(aboard)], "story")
	sim.changed.emit()
	return ""

func _add_voyage(kind: String, b: Dictionary, path: Array, cargo: Dictionary) -> void:
	var party := _put_on_the_way(kind, COLONY, int(b["port"]), path, true, cargo)
	party["speed"] = float(HFRealmDefs.BOATS[str(b["key"])]["speed"])
	party["boat"] = int(b["id"])

func voyage_of(b: Dictionary) -> Dictionary:
	for party in parties:
		if int(party["boat"]) == int(b["id"]):
			return party
	return {}

func _boat_reaches_port(party: Dictionary) -> void:
	var b := boat(int(party["boat"]))
	if b.is_empty():
		return
	var back: Array = Array(party["path"]).duplicate()
	back.reverse()
	var s := settlement(int(party["target"]))
	var cargo: Dictionary = party["cargo"]
	if s.is_empty() or stance(faction(int(s["faction"]))) == "hostile":
		b["last"] = "Turned away at the harbor. Coming home with everything aboard."
		_add_voyage("homeward", b, back, cargo)
		return
	var f := faction(int(s["faction"]))
	var sold := HFRealmDefs.goods_text(cargo)
	var credit := 0.0
	# Every crate sold makes the next one worth a little less there.
	for id in cargo:
		for unit in range(int(cargo[id])):
			credit += price(s, id, false)
			s["stock"][id] = float(s["stock"].get(id, 0.0)) + 1.0
	var earned := credit
	var bought := {}
	var room := int(HFRealmDefs.BOATS[str(b["key"])]["hold"])
	var list: Array = b["wants"] if not b["wants"].is_empty() else _kind(f)["makes"]
	var buying := true
	while buying and room > 0:
		buying = false
		for id in list:
			var cost := price(s, id, true)
			if room > 0 and float(s["stock"].get(id, 0.0)) >= 1.0 and cost <= credit:
				credit -= cost
				s["stock"][id] = float(s["stock"][id]) - 1.0
				bought[id] = int(bought.get(id, 0)) + 1
				room -= 1
				buying = true
	f["wealth"] = float(f["wealth"]) + minf(8.0, earned * 0.1)
	b["last"] = "Sold %s at %s. Coming home with %s." % [sold, s["name"], HFRealmDefs.goods_text(bought)]
	_add_voyage("homeward", b, back, bought)
	_adjust_standing(f, minf(4.0, (earned - credit) / 25.0) + minf(6.0, credit / 6.0))
	sim.stats["voyages"] = int(sim.stats.get("voyages", 0)) + 1

func _boat_comes_home(party: Dictionary) -> void:
	var b := boat(int(party["boat"]))
	if b.is_empty():
		return
	b["state"] = "docked"
	b["port"] = -1
	var cargo: Dictionary = party["cargo"]
	var spill := HFRealmShore.quay_tile(sim)
	for id in cargo:
		var stored := sim.add_resource(str(id), int(cargo[id]))
		if stored < int(cargo[id]):
			# What the stores cannot take waits on the bank for someone to haul it.
			sim._spawn_pile(str(id), int(cargo[id]) - stored, spill)
	b["last"] = "Home with %s." % HFRealmDefs.goods_text(cargo)
	_tell("The %s is home with %s." % [b["name"], HFRealmDefs.goods_text(cargo)], "story", "A boat comes home", "info")
	sim.changed.emit()

# A day on the water: mostly fair, sometimes storms, and corsairs if there are any.
func _brave_the_water(party: Dictionary) -> void:
	var b := boat(int(party["boat"]))
	if b.is_empty():
		return
	var data: Dictionary = HFRealmDefs.BOATS[str(b["key"])]
	b["condition"] = maxf(0.0, float(b["condition"]) - 2.0)
	if rng.randf() < 0.07:
		b["condition"] = maxf(0.0, float(b["condition"]) - rng.randf_range(10.0, 24.0) / float(data["sturdy"]))
		_tell("The %s rides out a storm." % b["name"], "weather")
	else:
		for f in living():
			var hunts := stance(f) == "hostile" and _prefers_water(f) and day >= float(f["truce_until"])
			if hunts and rng.randf() < 0.09 * (14.0 / float(data["speed"])):
				var lost := {}
				for id in party["cargo"].keys():
					var share := int(ceilf(float(party["cargo"][id]) * 0.4))
					lost[id] = share
					party["cargo"][id] = int(party["cargo"][id]) - share
					if int(party["cargo"][id]) <= 0:
						party["cargo"].erase(id)
				b["condition"] = maxf(0.0, float(b["condition"]) - 12.0 / float(data["sturdy"]))
				_tell("%s catch the %s on the water and take %s." % [f["name"], b["name"], HFRealmDefs.goods_text(lost)], "danger", "Corsairs!", "warning")
				break
	revision += 1
	if float(b["condition"]) <= 0.0:
		parties.erase(party)
		boats.erase(b)
		_tell("The %s goes down. Her crew make it ashore and walk home." % b["name"], "danger", "A boat is lost", "danger")

func repair_cost(b: Dictionary) -> Dictionary:
	var missing := 100.0 - float(b["condition"])
	return {"wood": int(ceilf(missing * float(HFRealmDefs.BOATS[str(b["key"])]["price"]) / 500.0))}

func repair_boat(boat_id: int) -> String:
	var b := boat(boat_id)
	if b.is_empty() or str(b["state"]) != "docked":
		return "That boat is away."
	if float(b["condition"]) >= 99.5:
		return "She is sound already."
	var cost := repair_cost(b)
	if not sim.has_resources(cost):
		return "That needs %s." % HFRealmDefs.goods_text(cost)
	sim._pay_resources(cost)
	b["condition"] = 100.0
	b["last"] = "Freshly caulked and ready."
	revision += 1
	sim.changed.emit()
	return ""

# How many things on the World screen are waiting for the player.
func waiting_count() -> int:
	var count := demands.size()
	for v in visits:
		if str(v["state"]) == "trading":
			count += 1
	return count

# -----------------------------------------------------------------------------
# Saving
# -----------------------------------------------------------------------------

func save_data() -> Dictionary:
	var saved_settlements: Array = []
	for s in settlements:
		var copy: Dictionary = s.duplicate(true)
		copy["cell"] = [s["cell"].x, s["cell"].y]
		saved_settlements.append(copy)
	var saved_parties: Array = []
	for party in parties:
		var copy: Dictionary = party.duplicate(true)
		copy["path"] = party["path"].map(func(cell): return [cell.x, cell.y])
		saved_parties.append(copy)
	var saved_visits: Array = []
	for v in visits:
		var copy: Dictionary = v.duplicate(true)
		copy["pos"] = [v["pos"].x, v["pos"].y]
		copy["route"] = v["route"].map(func(point): return [point.x, point.y])
		saved_visits.append(copy)
	var saved_raid := raid.duplicate(true)
	if not raid.is_empty():
		saved_raid["exit"] = [raid["exit"].x, raid["exit"].y]
	return {
		# JSON cannot hold a full 64-bit number, so the dice travel as text.
		"dice": str(rng.state), "day": day, "land": map.encode(), "home": [map.home.x, map.home.y],
		"factions": factions.duplicate(true), "settlements": saved_settlements, "relations": relations.duplicate(),
		"wars": wars.duplicate(), "parties": saved_parties, "chronicle": chronicle.duplicate(true), "visits": saved_visits,
		"demands": demands.duplicate(true), "boats": boats.duplicate(true), "raid": saved_raid,
		"last_threat_day": last_threat_day, "next_id": next_id, "told_about_dock": _told_about_dock,
	}

# Restores a saved world. Returns false if there was none, or it makes no sense.
func load_data(data: Dictionary) -> bool:
	_ready = false
	_clear()
	if not map.decode(str(data.get("land", "")), _cell(data.get("home"))):
		return false
	rng.state = str(data.get("dice", "1")).to_int()
	day = float(data.get("day", 0.0))
	relations = _dict(data.get("relations"))
	wars = _list(data.get("wars"))
	last_threat_day = float(data.get("last_threat_day", 0.0))
	next_id = int(data.get("next_id", 1))
	_told_about_dock = bool(data.get("told_about_dock", false))
	chronicle = _list(data.get("chronicle"))
	for f in _list(data.get("factions")):
		if HFRealmDefs.FACTION_KINDS.has(str(f.get("kind", ""))):
			f["id"] = int(f["id"])
			factions.append(f)
	for s in _list(data.get("settlements")):
		_whole(s, ["id", "faction"])
		s["cell"] = _cell(s.get("cell"))
		if not faction(s["faction"]).is_empty():
			settlements.append(s)
	for party in _list(data.get("parties")):
		_whole(party, ["id", "faction", "target", "size", "boat"])
		party["path"] = _list(party.get("path")).map(func(cell): return _cell(cell))
		party["cargo"] = _goods(party.get("cargo"))
		if party["path"].size() > 1:
			parties.append(party)
	for v in _list(data.get("visits")):
		_whole(v, ["id", "faction", "settlement", "leg", "berth"])
		v["pos"] = _point(v.get("pos"))
		v["route"] = _list(v.get("route")).map(func(point): return _point(point))
		v["stock"] = _goods(v.get("stock"))
		visits.append(v)
	for d in _list(data.get("demands")):
		_whole(d, ["id", "faction"])
		d["goods"] = _goods(d.get("goods"))
		demands.append(d)
	for b in _list(data.get("boats")):
		_whole(b, ["id", "port"])
		if HFRealmDefs.BOATS.has(str(b.get("key", ""))):
			boats.append(b)
	raid = _dict(data.get("raid"))
	if not raid.is_empty():
		_whole(raid, ["faction", "size", "downed"])
		raid["stolen"] = _goods(raid.get("stolen"))
		raid["exit"] = _cell(raid.get("exit"))
	_ready = not factions.is_empty() and not settlements.is_empty()
	revision += 1
	return _ready

func _list(value) -> Array:
	return Array(value).duplicate(true) if typeof(value) == TYPE_ARRAY else []

func _dict(value) -> Dictionary:
	return Dictionary(value).duplicate(true) if typeof(value) == TYPE_DICTIONARY else {}

func _whole(entry: Dictionary, keys: Array) -> void:
	for key in keys:
		entry[key] = int(entry.get(key, -1))

func _goods(value) -> Dictionary:
	var goods := {}
	var saved := _dict(value)
	for id in saved:
		if HFDefs.RESOURCES.has(str(id)):
			goods[str(id)] = int(saved[id])
	return goods

func _point(value) -> Vector2:
	if typeof(value) == TYPE_ARRAY and value.size() >= 2:
		return Vector2(float(value[0]), float(value[1]))
	return Vector2.ZERO

func _cell(value) -> Vector2i:
	if typeof(value) == TYPE_ARRAY and value.size() >= 2:
		return Vector2i(int(value[0]), int(value[1]))
	return Vector2i(-1, -1)
