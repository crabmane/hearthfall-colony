extends SceneTree
## Checks colonists who have minds of their own. A pretend model inside this
## test answers for them, so nothing here needs a real one:
## - with no model the colony lives exactly as it did before
## - needs and the player's orders come before a colonist's own plan
## - work the player switched off is never offered
## - a bad, late or missing answer leaves the choice to the colony's rules
## - what colonists think and remember is kept in the save
##
##   godot --headless --path . --script tests/ai_colonists_test.gd

const SEED := 7
const SAVE_FILE := "user://ai_colonists_test.save"
const DAY_MINUTES := 1440.0
const WHY := "The pile by the door is getting low."


## Answers at once with whatever `pick` returns for the moves on offer, or
## keeps the question open while `hold` is true.
class FakeMind extends RefCounted:
	var ready := true
	var hold := false
	var pick: Callable
	var questions: Array[Dictionary] = []
	var _open: Callable

	func is_ready() -> bool:
		return ready

	func is_busy() -> bool:
		return _open.is_valid()

	func ask(system: String, prompt: String, moves: Array[String], on_answer: Callable) -> bool:
		questions.append({"system": system, "prompt": prompt, "moves": moves})
		if hold:
			_open = on_answer
		else:
			on_answer.call(pick.call(moves) if pick.is_valid() else {})
		return true

	func answer(what: Dictionary) -> void:
		var on_answer := _open
		_open = Callable()
		on_answer.call(what)


## A colony that counts finished work, and never writes over the autosave of
## whoever runs this test.
class QuietColony extends ColonySim:
	var jobs_done := 0

	func _finish_job(c: Dictionary, job: Dictionary) -> void:
		jobs_done += 1
		super._finish_job(c, job)

	func save_game(path: String = SAVE_PATH) -> bool:
		return super.save_game(path) if path == SAVE_FILE else true


var _failures := 0
var _finished := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var parts: Array[Callable] = [
		_check_no_model_no_change, _check_characters, _check_own_plan, _check_work_plan_lasts,
		_check_orders_first, _check_needs_first, _check_switched_off_work, _check_bad_answers,
		_check_stale_plans, _check_one_break_at_a_time, _check_question, _check_classes, _check_when_it_asks,
		_check_talk_with_someone_free, _check_talk_with_someone_busy, _check_talk_that_fails,
		_check_memories, _check_fights_are_remembered, _check_plan_to_memory_and_log, _check_save_and_load, _check_clean_line, _check_dreamers_survive,
	]
	for part in parts:
		part.call()
	# A script error ends a part early without failing the run, so each part
	# signs off when it gets to its end.
	_check(_finished == parts.size(), "every part ran to its end (%d of %d)" % [_finished, parts.size()])
	if FileAccess.file_exists(SAVE_FILE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_FILE))
	print("AI_COLONISTS_FAILED %d" % _failures if _failures > 0 else "AI_COLONISTS_OK")
	quit(1 if _failures > 0 else 0)


func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		print("AI_COLONISTS_FAIL ", what)


func _same(got: Variant, wanted: Variant, what: String) -> void:
	_check(typeof(got) == typeof(wanted) and got == wanted, "%s: got %s, wanted %s" % [what, str(got), str(wanted)])


func _colony(mind: Object = null, seed_value: int = SEED) -> QuietColony:
	var sim := QuietColony.new()
	sim.mind_source = mind
	root.add_child(sim)
	sim.new_colony(seed_value)
	return sim


## A colony on its first morning: everyone well and idle, with wood and stone to
## gather.
func _morning(mind: Object = null) -> ColonySim:
	var sim := _colony(mind)
	for c in sim.colonists:
		_make_content(c)
	_add_work(sim, 4)
	return sim


## Marks the closest `count` trees and the closest `count` rocks as everyday
## work, not as orders.
func _add_work(sim: ColonySim, count: int) -> void:
	for resource: String in ["wood", "stone"]:
		for tile in _closest(sim, resource, count):
			sim._create_gather_job(tile, 1, false, resource)


## The `count` closest places with `resource` that have no job yet and can be
## walked to.
func _closest(sim: ColonySim, resource: String, count: int) -> Array[Vector2i]:
	var taken := sim.jobs.map(func(job: Dictionary) -> Vector2i: return job["target"])
	var home := sim.colonist_tile(sim.colonists[0])
	var places: Array[Vector2i] = []
	for y in range(sim.map_h):
		for x in range(sim.map_w):
			var tile := Vector2i(x, y)
			if str(sim.object_def(sim.tile_at(tile)).get("resource", "")) == resource and tile not in taken:
				places.append(tile)
	places.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return home.distance_squared_to(a) < home.distance_squared_to(b))
	var found: Array[Vector2i] = []
	for tile in places:
		var beside := sim._best_adjacent_to_tile(tile, Vector2(home))
		if beside.x >= 0 and not sim._find_path(home, beside).is_empty():
			found.append(tile)
			if found.size() == count:
				break
	return found


func _make_content(c: Dictionary) -> void:
	for need: String in c["needs"]:
		c["needs"][need] = 95.0
	c["health"] = 100.0
	c["illness"] = 0.0
	c["injury"] = 0.0
	c["state"] = "idle"
	c["job_id"] = -1
	c["action_data"] = {}
	c["path"] = []


## Runs the colony until `done` says so. False when it never does.
func _run_until(sim: ColonySim, done: Callable, minutes: float = 600.0) -> bool:
	var stop := sim.time_min + minutes
	while sim.time_min < stop:
		if bool(done.call()):
			return true
		sim._process(0.05)
	return false


func _plan(sim: ColonySim, c: Dictionary, label: String, why: String = WHY) -> bool:
	for move in sim.minds.moves_for(c):
		if str(move["label"]) == label:
			sim.minds._on_answer({"move": label, "why": why}, sim.minds._colony, int(c["id"]), sim.minds.moves_for(c))
			return true
	return false


func _labels(sim: ColonySim, c: Dictionary) -> Array[String]:
	var labels: Array[String] = []
	for move in sim.minds.moves_for(c):
		labels.append(str(move["label"]))
	return labels


func _job_of(sim: ColonySim, c: Dictionary) -> Dictionary:
	return sim.get_job(int(c["job_id"]))


func _pick_first(moves: Array[String]) -> Dictionary:
	return {"move": moves[0], "why": WHY}


# -----------------------------------------------------------------------------

func _check_no_model_no_change() -> void:
	# No link to a model at all, and a link that is not ready.
	var asleep := FakeMind.new()
	asleep.ready = false
	var colonies: Array[ColonySim] = [_colony(), _colony(asleep)]
	for sim in colonies:
		sim.stats["started"] = 0
		sim.set_speed(4)
		for step in range(400):
			sim._process(0.2)
		for c in sim.colonists:
			_check(not c.has("mind"), "a colonist gets no mind without a model")
	_same(colonies[1].serialize_state(), colonies[0].serialize_state(), "a model that is not ready changes nothing")
	_same(asleep.questions.size(), 0, "a model that is not ready is not asked")
	_finished += 1


func _check_characters() -> void:
	var sim := _colony(FakeMind.new())
	var again := _colony(FakeMind.new())
	var quirks := {}
	var wishes := {}
	for i in range(sim.colonists.size()):
		var mind := sim.minds.mind_of(sim.colonists[i])
		quirks[mind["quirk"]] = true
		wishes[mind["wish"]] = true
		_same(again.minds.mind_of(again.colonists[i])["quirk"], mind["quirk"], "the same colonist is always the same person")
	_same(quirks.size(), sim.colonists.size(), "no two founders share a habit")
	_same(wishes.size(), sim.colonists.size(), "no two founders share a dream")
	_finished += 1


func _check_own_plan() -> void:
	var sim := _morning(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	_check(_plan(sim, c, "take a walk"), "a walk is on offer")
	_same(sim.minds.spoken(c), "", "a plan is not spoken before it is carried out")
	sim._choose_action(c)
	_same(str(c["action_text"]), "Taking a walk", "a free colonist follows their own plan")
	_same(sim.minds.spoken(c), WHY, "they say why")
	_same(sim.minds.thought_to_log(c), WHY, "the log can quote them")
	_same(sim.minds.thought_to_log(c), "", "the log quotes a thought once")
	sim.minds._spoke_msec[int(c["id"])] -= ColonyMinds.BUBBLE_MSEC + 1
	_same(sim.minds.spoken(c), "", "the words fade")
	_check(_run_until(sim, func() -> bool: return str(c["action_text"]) != "Taking a walk"), "a walk ends")
	_finished += 1


func _check_work_plan_lasts() -> void:
	var sim := _morning(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	var gathering: Array[String] = _labels(sim, c).filter(func(label: String) -> bool: return label.begins_with("gather "))
	_check(gathering.size() >= 2, "there is a choice of things to gather")
	for label in gathering:
		_make_content(c)
		_check(_plan(sim, c, label), "%s is on offer" % label)
		sim._choose_action(c)
		_same(_gathering(sim, c), label, "they gather what they chose")
		_job_of(sim, c)["worker_id"] = -1

	var chosen: String = gathering[-1]
	var mind := sim.minds.mind_of(c)
	mind["thought"] = ""
	for turn in range(5):
		_make_content(c)
		sim._choose_action(c)
		_same(_gathering(sim, c), chosen, "they keep at the work they chose")
		_job_of(sim, c)["worker_id"] = -1
	_same(mind["thought"], "", "they do not explain every job of it")

	_make_content(c)
	_check(_plan(sim, c, "take a walk"), "a walk is on offer")
	sim._choose_action(c)
	_same(str(c["action_text"]), "Taking a walk", "a new idea comes first")
	_make_content(c)
	sim._choose_action(c)
	_same(_gathering(sim, c), chosen, "after a break it is back to the work they chose")
	_job_of(sim, c)["worker_id"] = -1

	c["priorities"]["gather"] = 0
	_check(not sim.minds.choose(c), "work the player has switched off is left alone")
	c["priorities"]["gather"] = 2
	_check(sim.minds.choose(c), "switched on again, they pick it up")
	_job_of(sim, c)["worker_id"] = -1
	sim.time_min += ColonyMinds.WORK_KEEPS
	_check(not sim.minds.choose(c), "a day later that choice is forgotten")
	_finished += 1


func _gathering(sim: ColonySim, c: Dictionary) -> String:
	return "gather %s" % HFDefs.resource_name(str(_job_of(sim, c).get("resource", ""))).to_lower()


func _check_orders_first() -> void:
	var sim := _morning(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	sim.mark_gather(_closest(sim, "wood", 1)[0])
	_check(_plan(sim, c, "take a walk"), "a walk is on offer")
	sim._choose_action(c)
	_check(bool(_job_of(sim, c).get("player", false)), "marked work comes before a colonist's own plan")
	_same(str(sim.minds.mind_of(c)["plan"].get("label", "")), "take a walk", "the plan waits until the order is done")
	_same(sim.minds.spoken(c), "", "an order is not passed off as their own idea")

	# A blueprint the player placed is an order as well.
	var builder: Dictionary = sim.colonists[1]
	for job: Dictionary in sim.jobs:
		if bool(job.get("player", false)):
			job["worker_id"] = int(c["id"])
	sim._add_job("build", {"building_id": int(sim.buildings[0]["id"])})
	_check(sim.minds.is_order(sim.jobs[-1], builder), "building is an order")

	# So is a kind of work the player set to urgent.
	var haul := {"type": "haul", "category": "haul"}
	builder["priorities"]["haul"] = 3
	_check(not sim.minds.is_order(haul, builder), "everyday work is not an order")
	builder["priorities"]["haul"] = 4
	_check(sim.minds.is_order(haul, builder), "urgent work is an order")
	_finished += 1


func _check_needs_first() -> void:
	var sim := _morning(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	_check(_plan(sim, c, "take a walk"), "a walk is on offer")
	c["needs"]["hunger"] = 20.0
	sim._choose_action(c)
	_same(str(c["action_data"].get("type", "")), "eat", "a hungry colonist eats before anything else")
	_finished += 1


func _check_switched_off_work() -> void:
	var sim := _morning(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	_check(_labels(sim, c).any(func(label: String) -> bool: return label.begins_with("gather ")), "gathering is on offer")
	_check(_plan(sim, c, "gather wood"), "wood is on offer")
	for category: String in c["priorities"]:
		c["priorities"][category] = 0
	for label in _labels(sim, c):
		_check(label == "take a walk" or label.begins_with("talk with "), "with all work switched off, %s is not offered" % label)
	sim._choose_action(c)
	_same(int(c["job_id"]), -1, "a plan does not get around work that was switched off")
	_finished += 1


func _check_bad_answers() -> void:
	var fake := FakeMind.new()
	var sim := _morning(fake)
	var c: Dictionary = sim.colonists[0]
	var moves := sim.minds.moves_for(c)
	for answer: Dictionary in [{}, {"move": "fly to the moon", "why": WHY}, {"move": 3}, {"why": WHY}, {"move": null, "why": null}, {"move": ["gather wood"]}]:
		sim.minds._on_answer(answer, sim.minds._colony, int(c["id"]), moves)
		_check(sim.minds.mind_of(c)["plan"].is_empty(), "%s makes no plan" % str(answer))
	sim._choose_action(c)
	_check(int(c["job_id"]) >= 0, "without a plan the colony's rules find work")
	# The move is good, only the reason is missing.
	_make_content(c)
	sim.minds._on_answer({"move": " Take A Walk "}, sim.minds._colony, int(c["id"]), sim.minds.moves_for(c))
	sim._choose_action(c)
	_same(str(c["action_text"]), "Taking a walk", "a move without a reason still counts")
	_same(sim.minds.spoken(c), "", "no reason, no words")
	# The model goes away with a plan still waiting.
	_make_content(c)
	sim.minds.mind_of(c)["walked_at"] = -100000.0
	sim.minds.mind_of(c)["relaxed"] = false
	_check(_plan(sim, c, "take a walk"), "a walk is on offer again")
	fake.ready = false
	sim._choose_action(c)
	_check(int(c["job_id"]) >= 0, "without the model the colony's rules take over at once")
	_finished += 1


func _check_stale_plans() -> void:
	var fake := FakeMind.new()
	fake.hold = true
	var sim := _morning(fake)
	sim._process(0.05)
	_same(fake.questions.size(), 1, "the model is asked")
	sim._process(0.05)
	_same(fake.questions.size(), 1, "one question at a time")
	sim.new_colony(SEED)
	fake.answer({"move": "take a walk", "why": WHY})
	for c in sim.colonists:
		_check(c.get("mind", {}).get("plan", {}).is_empty(), "an answer for the last colony is dropped")

	var late: Dictionary = sim.colonists[0]
	_make_content(late)
	_check(_plan(sim, late, "take a walk"), "a walk is on offer")
	sim.time_min += ColonyMinds.PLAN_KEEPS + 1.0
	sim._choose_action(late)
	_check(str(late["action_text"]) != "Taking a walk", "a plan from hours ago is dropped")

	# Someone dies while the model is thinking about them.
	fake.hold = false
	sim.minds._on_answer({"move": "take a walk", "why": WHY}, sim.minds._colony, 99999, sim.minds.moves_for(late))
	_finished += 1


func _check_one_break_at_a_time() -> void:
	var sim := _morning(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	_check(_plan(sim, c, "take a walk"), "a walk is on offer")
	sim._choose_action(c)
	_make_content(c)
	for label in _labels(sim, c):
		_check(label != "take a walk" and not label.begins_with("talk with "), "right after a break, %s is not offered" % label)
	_check(_plan(sim, c, "gather wood"), "work is on offer after a break")
	sim._choose_action(c)
	_make_content(c)
	_check(_labels(sim, c).any(func(label: String) -> bool: return label.begins_with("talk with ")), "after some work a break is on offer again")
	_finished += 1


func _check_question() -> void:
	var fake := FakeMind.new()
	var sim := _morning(fake)
	var c: Dictionary = sim.colonists[0]
	sim.minds.remember(c, "helped build the cabin")
	c["needs"]["warmth"] = 60.0
	c["needs"]["hygiene"] = 40.0
	c["needs"]["hunger"] = 50.0
	c["health"] = 70.0
	c["injury"] = 12.0
	var moves := sim.minds.moves_for(c)
	var prompt := sim.minds.prompt_for(c, moves)
	for part: String in [str(c["name"]), HFDefs.TRAITS[c["traits"][0]]["name"], str(sim.minds.mind_of(c)["wish"]),
			"Fed 50", "You are hurt.", "helped build the cabin", sim.weather_name().to_lower(), "morning"]:
		_check(prompt.contains(part), "the question mentions \"%s\"" % part)
	for move in moves:
		_check(prompt.contains("- %s" % str(move["label"])), "the question lists %s" % str(move["label"]))
	for label: String in ["stop for a meal", "warm up by the fire", "wash up", "rest and heal"]:
		_check(label in _labels(sim, c), "%s is on offer" % label)
	# The model reads 2,048 tokens at most, and a token is about four letters.
	_check(prompt.length() < 3200, "the question stays short (%d letters)" % prompt.length())
	_finished += 1


func _check_classes() -> void:
	var fake := FakeMind.new()
	var sim := _morning(fake)
	var c: Dictionary = sim.colonists[0]
	for class_id: String in HFClasses.CLASS_ORDER:
		c["class"] = class_id
		var who := "%s %s" % ["an" if class_id == "artisan" else "a", class_id]
		_check(sim.minds.prompt_for(c, sim.minds.moves_for(c)).contains(who), "the question says they are %s" % who)
	c["priorities"]["gather"] = 1
	c["class"] = "ranger"
	_check(_hint_for_wood(sim, c).contains("your usual work"), "gathering is a ranger's usual work")
	c["class"] = "healer"
	_check(not _hint_for_wood(sim, c).contains("your usual work"), "gathering is not a healer's usual work")

	var patient: Dictionary = sim.colonists[1]
	patient["health"] = 40.0
	c["mana"] = 50.0
	sim.magic._land(c, "mend", {"kind": "colonist", "id": int(patient["id"])})
	_check(float(patient["health"]) > 40.0, "the spell worked")
	_same(sim.minds.memories(c, 1), ["Healed a wound with magic"] as Array[String], "a spell they cast is remembered")
	for spell_id: String in HFClasses.SPELLS:
		_check(ColonyMinds.SPELL_MEMORIES.has(spell_id), "%s reads well as a memory" % spell_id)
	_finished += 1


func _hint_for_wood(sim: ColonySim, c: Dictionary) -> String:
	for move in sim.minds.moves_for(c):
		if str(move["label"]) == "gather wood":
			return str(move["hint"])
	return "gathering wood was not on offer"


func _check_when_it_asks() -> void:
	var fake := FakeMind.new()
	fake.pick = _pick_first
	var sim := _morning(fake)
	sim.set_speed(0)
	for step in range(40):
		sim._process(0.1)
	_same(fake.questions.size(), 0, "a paused colony asks nothing")
	sim.set_speed(1)
	sim._process(0.05)
	_same(fake.questions.size(), 1, "a running colony asks")
	sim._process(0.05)
	_same(fake.questions.size(), 1, "the model rests between questions")
	for step in range(80):
		sim._process(0.05)
	_check(fake.questions.size() > sim.colonists.size(), "everyone gets a turn")
	for c in sim.colonists:
		_check(float(sim.minds.mind_of(c)["asked_at"]) > 0.0, "%s was asked" % str(c["name"]))

	for c in sim.colonists:
		_make_content(c)
		_check(_plan(sim, c, _labels(sim, c)[0]), "%s has something in mind" % str(c["name"]))
	_check(sim.minds._next_to_think().is_empty(), "the model rests while everyone still has a plan to carry out")
	sim._choose_action(sim.colonists[2])
	_same(int(sim.minds._next_to_think().get("id", -1)), int(sim.colonists[2]["id"]), "who has started on theirs is next")

	for c in sim.colonists:
		c["state"] = "sleeping"
		c["action_timer"] = 9999.0
	_check(sim.minds._next_to_think().is_empty(), "nobody is asked in their sleep")
	_finished += 1


func _pair(sim: ColonySim) -> Array[Dictionary]:
	var a: Dictionary = sim.colonists[0]
	var b: Dictionary = sim.colonists[1]
	# Everyone else stays out of it.
	for c in sim.colonists:
		c["decision_timer"] = 99999.0
	return [a, b]


func _check_talk_with_someone_free() -> void:
	var sim := _morning(FakeMind.new())
	var pair := _pair(sim)
	var a := pair[0]
	var b := pair[1]
	a["relationships"][str(b["id"])] = 40.0
	var label := "talk with %s" % str(b["first_name"])
	_check(_plan(sim, a, label), "%s is on offer" % label)
	sim._choose_action(a)
	_check(_run_until(sim, func() -> bool: return str(a["state"]) == "socializing"), "they walk over")
	_same(str(b["state"]), "socializing", "someone free stops to talk")
	_check(Vector2(a["pos"]).distance_to(b["pos"]) <= ColonyMinds.TALK_REACH, "they stand close together")
	_check(Vector2(a["pos"]).distance_to(b["pos"]) > 0.4, "they do not stand inside each other")
	var began := sim.time_min
	_check(_run_until(sim, func() -> bool: return str(a["state"]) != "socializing"), "the talk ends")
	_check(sim.time_min - began > 15.0, "the talk takes a while (%.1f minutes)" % (sim.time_min - began))
	_same(str(b["state"]), "idle", "both are free again")
	_check(str(sim.minds.mind_of(a)["memories"][-1]["text"]).contains(str(b["first_name"])), "the one who came remembers it")
	_check(str(sim.minds.mind_of(b)["memories"][-1]["text"]).contains(str(a["first_name"])), "so does the other")
	_check(float(a["relationships"][str(b["id"])]) != 40.0, "a talk changes how they get on")
	sim.minds.mind_of(a)["relaxed"] = false
	_check(not _labels(sim, a).any(func(move: String) -> bool: return move.begins_with("talk with ")), "nobody talks all day")
	_finished += 1


func _check_talk_with_someone_busy() -> void:
	var sim := _morning(FakeMind.new())
	var pair := _pair(sim)
	var a := pair[0]
	var b := pair[1]
	_check(sim._pick_job(b, func(job: Dictionary) -> bool: return str(job["type"]) == "gather"), "the other one has work")
	_check(_run_until(sim, func() -> bool: return str(b["state"]) == "working"), "and starts on it")
	var job := _job_of(sim, b)
	job["work_required"] = 9999.0
	a["relationships"][str(b["id"])] = 40.0
	_check(_plan(sim, a, "talk with %s" % str(b["first_name"])), "a talk is on offer")
	sim._choose_action(a)
	_check(_run_until(sim, func() -> bool: return str(a["state"]) == "socializing"), "they walk over")
	_same(str(b["state"]), "working", "someone at work goes on working")
	var began := sim.time_min
	_check(_run_until(sim, func() -> bool: return str(a["state"]) != "socializing"), "the talk ends")
	_check(sim.time_min - began > 15.0, "a talk beside someone's work takes a while too (%.1f minutes)" % (sim.time_min - began))
	_same(str(b["state"]), "working", "the talk does not stop their work")
	_same(int(b["job_id"]), int(job["id"]), "they keep the same job")
	_check(str(sim.minds.mind_of(a)["memories"][-1]["text"]).contains(str(b["first_name"])), "the talk is remembered")
	_finished += 1


func _check_talk_that_fails() -> void:
	var sim := _morning(FakeMind.new())
	var pair := _pair(sim)
	var a := pair[0]
	var b := pair[1]
	a["relationships"][str(b["id"])] = 40.0
	_check(_plan(sim, a, "talk with %s" % str(b["first_name"])), "a talk is on offer")
	sim._choose_action(a)
	_same(str(a["action_data"].get("type", "")), "social", "they set off")
	b["state"] = "sleeping"
	b["action_data"] = {"type": "sleep"}
	b["action_timer"] = 9999.0
	_check(_run_until(sim, func() -> bool: return str(a["state"]) == "idle"), "nobody wakes a sleeper to talk")
	_same(str(b["state"]), "sleeping", "the sleeper sleeps on")
	# Their friend walks off for good while they are on the way.
	_make_content(a)
	_make_content(b)
	a["action_data"] = {"type": "social", "target_id": 99999, "chosen": true, "chases": 0}
	sim.minds.meet(a)
	_same(str(a["state"]), "idle", "a friend who is gone cannot be talked to")
	_finished += 1


func _check_memories() -> void:
	var sim := _colony(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	sim._add_mood(c, "A warm meal", 4, 4.0)
	_same(str(sim.minds.mind_of(c)["memories"][-1]["text"]), "had a warm meal", "a change of mood is remembered")
	sim._add_mood(c, "A warm meal", 4, 4.0)
	_same(sim.minds.mind_of(c)["memories"].size(), 1, "the same thing twice in a row is one memory")
	sim._add_mood(c, "Something new", 1, 1.0)
	_same(str(sim.minds.mind_of(c)["memories"][-1]["text"]), "something new", "a mood nobody planned for still reads well")
	for i in range(30):
		sim.minds.remember(c, "memory %d" % i)
	_same(sim.minds.mind_of(c)["memories"].size(), ColonyMinds.MEMORY_SIZE, "old memories fade")
	_same(sim.minds.memories(c, 2), ["Memory 29", "Memory 28"] as Array[String], "the newest come first")
	_check(sim.minds.character(c).contains("Dreams of "), "a colonist can be described")
	for job: Dictionary in [{"type": "gather", "resource": "wood"}, {"type": "farm_sow"}, {"type": "farm_harvest"}, {"type": "craft"},
			{"type": "heal", "patient_id": int(sim.colonists[1]["id"])}, {"type": "hunt"}, {"type": "defend"}, {"type": "build", "building_id": int(sim.buildings[0]["id"])}]:
		var before := str(sim.minds.mind_of(c)["memories"][-1]["text"])
		sim.minds.finished(c, job)
		_check(str(sim.minds.mind_of(c)["memories"][-1]["text"]) != before, "%s is remembered" % str(job["type"]))
	# The one building whose name is a plural.
	sim.buildings[0]["key"] = "standing_stones"
	sim.minds.finished(c, {"type": "build", "building_id": int(sim.buildings[0]["id"])})
	_same(str(sim.minds.mind_of(c)["memories"][-1]["text"]), "helped build the standing stones", "every building's name fits the sentence")
	_finished += 1


## Whoever deals the last blow remembers it, with a weapon or with magic, and
## nobody takes a raider for an animal.
func _check_fights_are_remembered() -> void:
	var sim := _colony(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	sim.animals.clear()
	sim._spawn_animal("owl", sim.colonist_tile(c))
	HFRealmShore.spawn_raider(sim, {"id": 1, "place": "Stonewick"}, sim.colonist_tile(c))
	_same(sim.animals.size(), 2, "an owl and a raider came close")
	for foe: Dictionary in sim.animals.duplicate():
		sim._add_job("hunt", {"animal_id": int(foe["id"])})
		foe["hp"] = 1.0
		sim._attack_animal(c, sim.jobs[-1], foe)
	var fights := (sim.minds.mind_of(c)["memories"] as Array).map(func(memory: Dictionary) -> String: return str(memory["text"]))
	_check("brought down an owl" in fights, "the hunter remembers the catch: %s" % str(fights))
	_check("fought off a raider" in fights, "a raider is not an animal: %s" % str(fights))
	var mage: Dictionary = sim.colonists[1]
	HFRealmShore.spawn_raider(sim, {"id": 1, "place": "Stonewick"}, sim.colonist_tile(mage))
	sim.magic._burn_animal(mage, sim.animals[-1], 99.0)
	sim.minds.cast(mage, "firebolt")
	_same(sim.minds.memories(mage, 2), ["Hurled a bolt of fire", "Fought off a raider"] as Array[String], "a mage remembers it too")
	sim.minds.finished(mage, {"type": "defend"})
	sim._add_mood(mage, "We held the clearing", 10.0, 24.0)
	_same(sim.minds.memories(mage, 2), ["Helped hold the clearing against raiders", "Helped defend the colony"] as Array[String], "a raid reads well")
	_finished += 1


func _check_plan_to_memory_and_log() -> void:
	var sim := _morning(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	_check(_plan(sim, c, "gather wood"), "there is wood to gather")
	sim._choose_action(c)
	sim.event_log.clear()
	sim._maybe_thought(c)
	_check(str(sim.event_log[-1]["text"]).contains(WHY), "the colony's log quotes the reason, got %s" % str(sim.event_log[-1]["text"]))
	sim.event_log.clear()
	sim._maybe_thought(c)
	_check(not str(sim.event_log[-1]["text"]).contains(WHY), "but only once")
	var job := _job_of(sim, c)
	_check(_run_until(sim, func() -> bool: return sim.get_job(int(job["id"])).is_empty()), "the work gets done")
	_check(sim.minds.memories(c, ColonyMinds.MEMORY_SIZE).has("Gathered wood"), "finished work is remembered, got %s" % [sim.minds.memories(c, ColonyMinds.MEMORY_SIZE)])
	_finished += 1


func _check_save_and_load() -> void:
	var sim := _morning(FakeMind.new())
	var c: Dictionary = sim.colonists[0]
	sim.minds.remember(c, "saw a red moon")
	_check(_plan(sim, c, "gather wood"), "wood is on offer")
	_check(sim.save_game(SAVE_FILE), "the colony is saved")
	var loaded := QuietColony.new()
	loaded.mind_source = FakeMind.new()
	root.add_child(loaded)
	_check(loaded.load_game(SAVE_FILE), "and loaded")
	var back: Dictionary = loaded.colonists[0]
	_same(str(loaded.minds.mind_of(back)["quirk"]), str(sim.minds.mind_of(c)["quirk"]), "a colonist is still the same person")
	_same(loaded.minds.memories(back, 1), ["Saw a red moon"] as Array[String], "and remembers")
	loaded._choose_action(back)
	_same(str(_job_of(loaded, back).get("resource", "")), "wood", "and still has the same plan")
	_same(loaded.minds.spoken(back), WHY, "for the same reason")
	# A save made before colonists had minds.
	var old: Dictionary = JSON.parse_string(_colony().serialize_state())
	var older := QuietColony.new()
	older.mind_source = FakeMind.new()
	root.add_child(older)
	_check(older._load_data(old), "an old save loads")
	older.set_speed(1)
	older._process(0.05)
	_same((older.mind_source as FakeMind).questions.size(), 1, "and its colonists get minds")
	_finished += 1


func _check_clean_line() -> void:
	_same(ColonyMinds.clean_line("  \"I am cold.\"\n", 40), "I am cold.", "quotes and line breaks go")
	_same(ColonyMinds.clean_line("one\ttwo\r\n\n three\u0007", 40), "one two three", "odd characters become one space")
	_same(ColonyMinds.clean_line("", 40), "", "nothing stays nothing")
	_same(ColonyMinds.clean_line("I like the fire. It is warm and it is close to everyone.", 40), "I like the fire.", "a long line ends at a sentence")
	_same(ColonyMinds.clean_line("I like the fire because it is warm, and close to everyone", 40), "I like the fire because it is warm, and…", "or at a word")
	_check(ColonyMinds.clean_line("x".repeat(400), 40).length() <= 41, "one endless word is cut")
	_finished += 1


## Minds that always want whatever helps the colony least.
func _check_dreamers_survive() -> void:
	var dreamers := FakeMind.new()
	dreamers.pick = func(moves: Array[String]) -> Dictionary:
		return {"move": moves[-1], "why": WHY}
	var living := {}
	var done := {}
	for mind: Object in [null, dreamers]:
		var sim := _colony(mind)
		_add_work(sim, 10)
		sim.set_speed(4)
		while sim.absolute_day < 4 and not sim.game_over:
			sim._process(0.1)
		living[mind] = sim.living_count()
		done[mind] = sim.jobs_done
	_check(living[dreamers] >= living[null] - 1, "a colony of dreamers lives (%d people, %d without minds)" % [living[dreamers], living[null]])
	_check(done[null] > 40 and done[dreamers] * 2 >= done[null], "and still gets work done (%d jobs, %d without minds)" % [done[dreamers], done[null]])
	print("AI_COLONISTS dreamers: %d living and %d jobs done, without minds %d and %d" % [living[dreamers], done[dreamers], living[null], done[null]])
	_finished += 1
