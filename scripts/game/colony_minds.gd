class_name ColonyMinds
extends RefCounted
## Gives each colonist a mind of their own.
##
## A small language model on the player's own computer (the LocalMind autoload)
## is asked what a colonist would do next while they are still busy. Its answer,
## a move and a reason, waits as a plan until the colonist is free.
##
## Needs, emergencies and the player's orders always come first. Without a
## model, or without a usable answer in time, the colony's own rules decide,
## exactly as they did before colonists had minds.

const SYSTEM_PROMPT := "You are one settler in a small frontier colony. Pick the one move this person would choose now. Then let them say why in one simple sentence of at most 12 words, starting with \"I\". The sentence must be about that move. Do not invent facts. Reply as JSON: {\"move\": one of the listed moves, \"why\": the sentence}"

## Jobs that are done before anyone follows their own mind: what the player
## placed or marked, and what cannot wait. A kind of work the player set to
## urgent counts too.
const ORDER_JOBS: Array[String] = ["build", "hunt", "firefight", "defend", "heal"]
const URGENT := 4
const HIGH := 3

## In minutes of colony time.
const PLAN_KEEPS := 480.0
const WORK_KEEPS := 1440.0
const THOUGHT_KEEPS := 180.0
const TALK_GAP := 240.0
const WALK_GAP := 180.0

const TALK_REACH := 2.6
const TALK_RANGE := 26.0
const TALK_CHASES := 3
const MEMORY_SIZE := 8
const PROMPT_MEMORIES := 4
const THOUGHT_LENGTH := 150
## How long a new thought hangs over a colonist's head.
const BUBBLE_MSEC := 8000
## Seconds between two questions, so the model never crowds out the game.
const REST_MIN := 0.4
const REST_MAX := 6.0

const QUIRKS: Array[String] = [
	"hums old traveling songs while working", "counts everything twice",
	"gives every tree near the path a name", "talks to animals as if they answer",
	"cannot leave a job half done", "takes the long way to look at the water",
	"saves the best bite for someone else", "tells jokes at the worst moments",
	"fills every pocket with smooth stones", "wakes first and likes the quiet",
	"says little but notices everything", "argues out loud with the weather",
	"keeps a running list of repairs", "trusts hands more than words",
	"laughs loudest when nervous", "reads the clouds and is often wrong",
	"whittles tiny birds from scrap wood", "worries that the stores will run out",
	"turns every chore into a contest", "remembers everyone's favorite meal",
	"hates sitting still", "would rather have company than silence",
	"never admits to being tired", "sings off key and does not care",
]

const WISHES: Array[String] = [
	"a kitchen that smells of bread every morning", "a door that locks out the wind",
	"an orchard that outlives them", "a letter from the family left behind",
	"a workshop with good tools on every wall", "one winter with nobody going hungry",
	"a true friend in this place", "a feast big enough for strangers",
	"a garden of healing herbs", "being the one people ask for advice",
	"a quiet corner by the fire", "learning to read the stars",
	"a wall that keeps every wolf out", "a song the whole colony knows",
	"seeing what lies past the northern trees", "paying back an old kindness",
	"a herd of gentle animals", "a town where children are safe",
	"making something that lasts a hundred years", "forgetting the road that led here",
	"a soft bed and a late morning", "proving they were right to come",
	"a bathhouse with hot water", "a stone hearth of their own",
]

## How a change of mood reads as a memory. Talks are remembered with a name
## instead (see talked), so their moods map to nothing.
const MOOD_MEMORIES := {
	"A warm meal": "had a warm meal",
	"A raw, hurried meal": "ate a raw, hurried meal",
	"Clean and refreshed": "washed up and felt fresh",
	"Warm by the fire": "warmed up by the fire",
	"Slept in a bed": "slept in a real bed",
	"Slept on the cold ground": "slept on the cold ground",
	"Lost a friend": "lost a friend",
	"A death in the colony": "mourned a death in the colony",
	"Feeling ill": "fell ill",
	"Burned while fighting fire": "got burned fighting a fire",
	"Saved a building from fire": "saved a building from fire",
	"Cooked something good": "cooked something good",
	"A useful idea": "had a useful idea",
	"Treated with care": "was nursed with care",
	"Hurt while hunting": "got hurt hunting",
	"Hurt on the job": "got hurt on the job",
	"Attacked by an animal": "was attacked by an animal",
	"Attacked by raiders": "was attacked by raiders",
	"Hurt in the raid": "got hurt in the raid",
	"We held the clearing": "helped hold the clearing against raiders",
	"A song by the fire": "heard a song by the fire",
	"A sharp argument": "had a sharp argument",
	"Touched by solace": "was comforted by a healer's magic",
	"Good conversation": "",
	"A tense exchange": "",
}

## How a spell they cast reads as a memory.
const SPELL_MEMORIES := {
	"firebolt": "hurled a bolt of fire",
	"quench": "smothered a fire with magic",
	"hearthglow": "warmed the others with magic",
	"mend": "healed a wound with magic",
	"purify": "cured a sickness with magic",
	"solace": "comforted someone with magic",
	"verdant_touch": "hurried the crops along with magic",
	"calm_beast": "calmed a wild animal with magic",
	"wildgrowth": "made the wild grow back with magic",
}

var _sim: ColonySim
## Counts colonies, so an answer meant for an earlier one is dropped.
var _colony := 0
var _rest := 0.0
var _asked_msec := 0
## When each colonist last spoke their mind, in real time, by colonist id.
var _spoke_msec: Dictionary = {}

func _init(sim: ColonySim) -> void:
	_sim = sim

## Forgets everything that belongs to the colony before this one.
func reset() -> void:
	_colony += 1
	_rest = 0.0
	_spoke_msec.clear()

## True while a model is there to think for the colonists.
func awake() -> bool:
	return _sim.mind_source != null and bool(_sim.mind_source.is_ready())

# -----------------------------------------------------------------------------
# Who they are and what they remember
# -----------------------------------------------------------------------------

func mind_of(c: Dictionary) -> Dictionary:
	if c.get("mind") is Dictionary:
		return c["mind"]
	var who := "%s %d" % [str(c.get("name", "")), int(c.get("id", 0))]
	var mind := {
		"quirk": _unshared(QUIRKS, "quirk", hash(who)),
		"wish": _unshared(WISHES, "wish", hash(who + " wish")),
		"memories": [],
		# What the model just chose for them, and the work they have settled on.
		"plan": {},
		"work": {},
		"thought": "",
		"thought_at": -100000.0,
		"thought_logged": true,
		"asked_at": -100000.0,
		"talked_at": -100000.0,
		"walked_at": -100000.0,
		"relaxed": false,
	}
	c["mind"] = mind
	return mind

## Picks from `list` so that no two living colonists get the same line while
## there are enough to go around.
func _unshared(list: Array[String], key: String, number: int) -> String:
	var taken := {}
	for other in _sim.colonists:
		if other.get("mind") is Dictionary:
			taken[str(other["mind"].get(key, ""))] = true
	for step in range(list.size()):
		var line := list[(number + step) % list.size()]
		if not taken.has(line):
			return line
	return list[number % list.size()]

func remember(c: Dictionary, what: String) -> void:
	if what.is_empty() or not awake():
		return
	var memories: Array = mind_of(c)["memories"]
	if not memories.is_empty() and str(memories[-1]["text"]) == what:
		memories[-1]["at"] = _sim.time_min
		return
	memories.append({"text": what, "at": _sim.time_min})
	while memories.size() > MEMORY_SIZE:
		memories.pop_front()

## A change of mood is something to remember.
func felt(c: Dictionary, mood_label: String) -> void:
	remember(c, str(MOOD_MEMORIES.get(mood_label, mood_label.left(1).to_lower() + mood_label.substr(1))))

func finished(c: Dictionary, job: Dictionary) -> void:
	match str(job.get("type", "")):
		"gather":
			remember(c, "gathered %s" % _gathered(job).to_lower())
		"build":
			var building := _sim.get_building(int(job.get("building_id", -1)))
			remember(c, "helped build the %s" % str(HFDefs.BUILDINGS.get(str(building.get("key", "")), {}).get("name", "building")).to_lower())
		"farm_sow":
			remember(c, "sowed a field")
		"farm_harvest":
			remember(c, "brought in a harvest")
		"craft":
			remember(c, "made new tools")
		"heal":
			var patient := _sim.colonist_by_id(int(job.get("patient_id", -1)))
			remember(c, "nursed %s" % str(patient.get("first_name", "a neighbor")))
		"hunt":
			remember(c, "went hunting")
		"defend":
			remember(c, "helped defend the colony")

## They dealt the last blow to an animal or a raider.
func brought_down(c: Dictionary, foe: Dictionary) -> void:
	if bool(foe.get("raider", false)):
		remember(c, "fought off a raider")
		return
	var kind := str(foe.get("name", "wild animal")).to_lower()
	remember(c, "brought down %s %s" % ["an" if kind[0] in "aeiou" else "a", kind])

func cast(c: Dictionary, spell_id: String) -> void:
	remember(c, str(SPELL_MEMORIES.get(spell_id, "cast a spell")))

func talked(c: Dictionary, other: Dictionary, change: int) -> void:
	var how := "chatted with %s"
	if change > 5:
		how = "had a good talk with %s"
	elif change < -2:
		how = "had a tense talk with %s"
	for pair: Array in [[c, other], [other, c]]:
		remember(pair[0], how % str(pair[1]["first_name"]))
		if awake():
			mind_of(pair[0])["talked_at"] = _sim.time_min

# -----------------------------------------------------------------------------
# Thinking ahead
# -----------------------------------------------------------------------------

## Asks the model for one colonist's next move whenever it has nothing to do.
func tick(delta: float) -> void:
	if not awake() or bool(_sim.mind_source.is_busy()):
		return
	_rest -= delta
	if _rest > 0.0:
		return
	var c := _next_to_think()
	if c.is_empty():
		return
	var mind := mind_of(c)
	mind["asked_at"] = _sim.time_min
	var moves := moves_for(c)
	if moves.is_empty():
		return
	var labels: Array[String] = []
	for move in moves:
		labels.append(str(move["label"]))
	_asked_msec = Time.get_ticks_msec()
	_sim.mind_source.ask(SYSTEM_PROMPT, prompt_for(c, moves), labels,
		_on_answer.bind(_colony, int(c["id"]), moves))

## The colonist who has waited longest without a fresh plan.
func _next_to_think() -> Dictionary:
	var best := {}
	for c in _sim.colonists:
		if str(c["state"]) == "sleeping" or bool(c.get("dead", false)) or bool(c.get("waiting_for_care", false)):
			continue
		var mind := mind_of(c)
		if _is_current(mind["plan"], PLAN_KEEPS):
			continue
		if best.is_empty() or float(mind["asked_at"]) < float(best["mind"]["asked_at"]):
			best = c
	return best

func _is_current(plan: Dictionary, keeps: float) -> bool:
	return not plan.is_empty() and _sim.time_min - float(plan.get("made_at", 0.0)) < keeps

## `answer` is {"move": label, "why": reason}, or empty when the model failed.
func _on_answer(answer: Dictionary, colony: int, colonist_id: int, moves: Array[Dictionary]) -> void:
	# Rest for half as long as the answer took: a quick machine hardly pauses,
	# a slow one gets room to draw the game.
	_rest = clampf(float(Time.get_ticks_msec() - _asked_msec) * 0.0005, REST_MIN, REST_MAX)
	if colony != _colony:
		return
	var c := _sim.colonist_by_id(colonist_id)
	if c.is_empty():
		return
	var wanted := str(answer.get("move", "")).strip_edges().to_lower()
	for move in moves:
		if str(move["label"]).to_lower() != wanted:
			continue
		var plan := move.duplicate()
		plan["why"] = clean_line(str(answer.get("why", "")), THOUGHT_LENGTH)
		plan["made_at"] = _sim.time_min
		mind_of(c)["plan"] = plan
		return

## Turns whatever the model wrote into one short, plain line.
static func clean_line(text: String, longest: int) -> String:
	var line := ""
	for i in range(text.length()):
		var code := text.unicode_at(i)
		var blank := code <= 32 or (code >= 127 and code <= 160) or (code >= 0x2028 and code <= 0x202f)
		if not blank:
			line += text[i]
		elif not line.is_empty() and not line.ends_with(" "):
			line += " "
	line = line.strip_edges().trim_prefix("\"").trim_suffix("\"").strip_edges()
	if line.length() <= longest:
		return line
	line = line.left(longest)
	var stop := maxi(line.rfind(". "), maxi(line.rfind("! "), line.rfind("? ")))
	if stop * 3 >= longest:
		return line.left(stop + 1)
	var space := line.rfind(" ")
	return (line.left(space) if space > 0 else line).rstrip(" ,;:-") + "…"

# -----------------------------------------------------------------------------
# What they could do
# -----------------------------------------------------------------------------

## True for work the player ordered and for emergencies.
func is_order(job: Dictionary, c: Dictionary) -> bool:
	return bool(job.get("player", false)) or str(job.get("type", "")) in ORDER_JOBS \
		or int(c.get("priorities", {}).get(str(job.get("category", "")), 0)) >= URGENT

## The kinds of move this colonist may choose from right now. Each has the
## `label` the model answers with and a `hint` that only the question shows.
func moves_for(c: Dictionary) -> Array[Dictionary]:
	var moves: Array[Dictionary] = []
	var offered := {}
	for job in _sim.jobs:
		var key := _kind_of_work(job)
		if key.is_empty() or offered.has(key) or not _is_open_to(c, job) or is_order(job, c):
			continue
		offered[key] = true
		moves.append(_work_move(c, job, key))
	var mind := mind_of(c)
	if bool(mind["relaxed"]) and not moves.is_empty():
		# One break at a time while there is work to do.
		return moves
	var needs: Dictionary = c["needs"]
	for other in _talk_partners(c, mind):
		var label := "talk with %s" % str(other["first_name"])
		if not offered.has(label):
			offered[label] = true
			moves.append({"kind": "talk", "target_id": int(other["id"]), "label": label, "hint": _bond(c, other)})
	if float(needs["hunger"]) < 58.0 and not _sim.best_food().is_empty():
		moves.append({"kind": "eat", "label": "stop for a meal", "hint": ""})
	if float(needs["warmth"]) < 70.0:
		moves.append({"kind": "warm", "label": "warm up by the fire", "hint": ""})
	if float(needs["hygiene"]) < 55.0:
		moves.append({"kind": "wash", "label": "wash up", "hint": ""})
	if float(c["health"]) < 85.0 or float(c.get("illness", 0.0)) > 5.0 or float(c.get("injury", 0.0)) > 5.0:
		moves.append({"kind": "rest", "label": "rest and heal", "hint": ""})
	if moves.is_empty() or _sim.time_min - float(mind["walked_at"]) > WALK_GAP:
		moves.append({"kind": "walk", "label": "take a walk", "hint": ""})
	return moves

func _is_open_to(c: Dictionary, job: Dictionary) -> bool:
	return int(job.get("worker_id", -1)) == -1 and float(job.get("blocked_until", 0.0)) <= _sim.time_min \
		and int(c.get("priorities", {}).get(str(job.get("category", "")), 0)) > 0

## Names a kind of work, such as "gather wood", or "" for jobs nobody picks
## for themselves.
func _kind_of_work(job: Dictionary) -> String:
	var type := str(job.get("type", ""))
	match type:
		"gather":
			return "gather %s" % _gathered(job).to_lower()
		"farm_sow", "farm_harvest", "cook", "craft", "haul", "study":
			return type
	return ""

func _gathered(job: Dictionary) -> String:
	return HFDefs.resource_name(str(job.get("resource", "")))

func _work_move(c: Dictionary, job: Dictionary, key: String) -> Dictionary:
	var label := key
	var hint := ""
	match str(job["type"]):
		"gather":
			hint = "%d in the stores" % _sim.resource_qty(str(job["resource"]))
		"farm_sow":
			label = "sow the fields"
		"farm_harvest":
			label = "harvest the crops"
		"cook":
			label = "cook a meal"
			hint = "%d cooked meals left" % (_sim.resource_qty("meal") + _sim.resource_qty("bread"))
		"craft":
			label = "craft tools"
			hint = "%d in the stores" % _sim.resource_qty("tools")
		"haul":
			label = "carry supplies inside"
			hint = "%d piles lying outside" % _sim.piles.size()
		"study":
			label = "study the old ledgers"
	var category := str(job["category"])
	if int(c["priorities"].get(category, 0)) >= HIGH or HFClasses.class_def(c).get("jobs", {}).has(category):
		hint = "%s%syour usual work" % [hint, "" if hint.is_empty() else ", "]
	return {"kind": "work", "key": key, "label": label, "hint": hint}

## Whoever they like best, and whoever is closest by.
func _talk_partners(c: Dictionary, mind: Dictionary) -> Array[Dictionary]:
	var partners: Array[Dictionary] = []
	if _sim.is_colony_night() or _sim.time_min - float(mind["talked_at"]) < TALK_GAP:
		return partners
	var dearest := {}
	var nearest := {}
	for other in _sim.colonists:
		if int(other["id"]) == int(c["id"]) or not _can_be_talked_to(c, other):
			continue
		if dearest.is_empty() or _affinity(c, other) > _affinity(c, dearest):
			dearest = other
		if nearest.is_empty() or _distance(c, other) < _distance(c, nearest):
			nearest = other
	if not dearest.is_empty():
		partners.append(dearest)
		if int(nearest["id"]) != int(dearest["id"]):
			partners.append(nearest)
	return partners

func _can_be_talked_to(c: Dictionary, other: Dictionary) -> bool:
	return not bool(other.get("dead", false)) and str(other["state"]) != "sleeping" and _distance(c, other) < TALK_RANGE

func _affinity(c: Dictionary, other: Dictionary) -> float:
	return float(c.get("relationships", {}).get(str(other["id"]), 0.0))

func _distance(c: Dictionary, other: Dictionary) -> float:
	return Vector2(c["pos"]).distance_to(Vector2(other["pos"]))

func _bond(c: Dictionary, other: Dictionary) -> String:
	var affinity := _affinity(c, other)
	if affinity >= 15.0:
		return "a friend"
	if affinity <= -20.0:
		return "you do not get on"
	return "you hardly know them"

# -----------------------------------------------------------------------------
# The question
# -----------------------------------------------------------------------------

func prompt_for(c: Dictionary, moves: Array[Dictionary]) -> String:
	var mind := mind_of(c)
	var needs: Dictionary = c["needs"]
	var calling := HFClasses.class_title(c).to_lower()
	var lines: Array[String] = ["You are %s, %d years old, %s %s." % [
		str(c["name"]), int(c.get("age", 30)), "an" if calling[0] in "aeiou" else "a", calling]]
	var nature: Array[String] = []
	for trait_id in c.get("traits", []):
		var info: Dictionary = HFDefs.TRAITS.get(str(trait_id), {})
		nature.append("%s (%s)" % [str(info.get("name", trait_id)), str(info.get("desc", "")).trim_suffix(".")])
	if not nature.is_empty():
		lines.append("Nature: %s." % "; ".join(nature))
	lines.append("Mood %d of 100. Fed %d, rested %d, warm %d, clean %d (100 is best)." % [
		int(c["mood"]), int(needs["hunger"]), int(needs["fatigue"]), int(needs["warmth"]), int(needs["hygiene"])])
	if float(c.get("illness", 0.0)) > 5.0:
		lines.append("You are ill.")
	if float(c.get("injury", 0.0)) > 5.0:
		lines.append("You are hurt.")
	lines.append("Best at: %s." % ", ".join(_best_skills(c)))
	lines.append("It is %s in %s, %d C, %s." % [_time_of_day(), HFDefs.SEASONS[_sim.season_index].to_lower(), int(round(_sim.temperature)), _sim.weather_name().to_lower()])
	var people := maxi(1, _sim.living_count())
	lines.append("%d people live here, with food for about %d days." % [people, int(_sim.food_total() / (float(people) * 80.0))])
	var bonds := _sim.relationship_list(c)
	if not bonds.is_empty() and int(bonds[0]["value"]) >= 15:
		lines.append("Friend: %s." % str(bonds[0]["first_name"]))
	if not bonds.is_empty() and int(bonds[-1]["value"]) <= -20:
		lines.append("Does not get on with: %s." % str(bonds[-1]["first_name"]))
	if str(c["state"]) != "idle":
		lines.append("Now finishing: %s." % str(c.get("action_text", "")).to_lower())
	var lately: Array[String] = []
	for memory: Dictionary in (mind["memories"] as Array).slice(-PROMPT_MEMORIES):
		lately.append(str(memory["text"]))
	if not lately.is_empty():
		lines.append("Lately you: %s." % "; ".join(lately))
	lines.append("Your moves:")
	for move in moves:
		lines.append("- %s%s" % [str(move["label"]), "" if str(move["hint"]).is_empty() else " (%s)" % str(move["hint"])])
	# Last, because a small model keeps closest to what it read last.
	lines.append("Answer as %s, who %s and dreams of %s." % [str(c["name"]).get_slice(" ", 0), str(mind["quirk"]), str(mind["wish"])])
	return "\n".join(lines)

func _best_skills(c: Dictionary) -> Array[String]:
	var skills: Array = HFDefs.SKILLS.keys()
	skills.sort_custom(func(a: String, b: String) -> bool:
		return _sim.skill_value(c, a) > _sim.skill_value(c, b))
	return [str(skills[0]), str(skills[1])]

func _time_of_day() -> String:
	if _sim.is_colony_night():
		return "night"
	if _sim.colony_hour < 12:
		return "morning"
	return "afternoon" if _sim.colony_hour < 17 else "evening"

# -----------------------------------------------------------------------------
# Doing it
# -----------------------------------------------------------------------------

## Gives a free colonist something to do: an order if there is one, then their
## own plan. False leaves the choice to the colony's rules.
func choose(c: Dictionary) -> bool:
	if not awake():
		return false
	var mind := mind_of(c)
	if _sim._pick_job(c, is_order.bind(c)):
		mind["relaxed"] = false
		return true
	var plan: Dictionary = mind["plan"]
	mind["plan"] = {}
	if _is_current(plan, PLAN_KEEPS) and _carry_out(c, plan):
		_speak(c, mind, str(plan["why"]))
		mind["relaxed"] = str(plan["kind"]) != "work"
		if not bool(mind["relaxed"]):
			mind["work"] = plan
		return true
	# Between two thoughts, and after a break, they go on with the work they
	# chose last. A slow model needs a while to get round to everybody.
	mind["relaxed"] = false
	return _is_current(mind["work"], WORK_KEEPS) and _carry_out(c, mind["work"])

func _carry_out(c: Dictionary, plan: Dictionary) -> bool:
	match str(plan["kind"]):
		"work":
			return _sim._pick_job(c, _is_kind.bind(str(plan["key"])))
		"talk":
			return _go_talk(c, int(plan["target_id"]))
		"eat":
			return _sim._start_eat(c)
		"warm":
			return _sim._start_warm(c)
		"wash":
			return _sim._start_wash(c)
		"rest":
			return _sim._start_rest(c)
		"walk":
			return _go_walking(c)
	return false

func _is_kind(job: Dictionary, key: String) -> bool:
	return _kind_of_work(job) == key

func _speak(c: Dictionary, mind: Dictionary, why: String) -> void:
	if why.is_empty():
		return
	mind["thought"] = why
	mind["thought_at"] = _sim.time_min
	mind["thought_logged"] = false
	_spoke_msec[int(c["id"])] = Time.get_ticks_msec()

## What hangs over this colonist's head right now, if anything.
func spoken(c: Dictionary) -> String:
	var id := int(c["id"])
	if not _spoke_msec.has(id) or not awake():
		return ""
	if Time.get_ticks_msec() - int(_spoke_msec[id]) > BUBBLE_MSEC:
		_spoke_msec.erase(id)
		return ""
	return str(mind_of(c)["thought"])

## A recent thought for the colony's log, once.
func thought_to_log(c: Dictionary) -> String:
	if not awake():
		return ""
	var mind := mind_of(c)
	if bool(mind["thought_logged"]) or _sim.time_min - float(mind["thought_at"]) > THOUGHT_KEEPS:
		return ""
	mind["thought_logged"] = true
	return str(mind["thought"])

func _go_walking(c: Dictionary) -> bool:
	var goal := _sim._random_walkable_near(_sim.COLONY_CENTER, 9.0)
	if goal.x < 0 or not _set_off(c, goal, {"type": "wander"}, "Taking a walk"):
		return false
	mind_of(c)["walked_at"] = _sim.time_min
	return true

func _set_off(c: Dictionary, goal: Vector2i, data: Dictionary, text: String) -> bool:
	var path := _sim._find_path(_sim.colonist_tile(c), goal)
	if path.is_empty():
		return false
	c["action_data"] = data
	c["path"] = path
	c["path_goal"] = goal
	c["state"] = "moving"
	c["action_text"] = text
	return true

# -----------------------------------------------------------------------------
# Talking
# -----------------------------------------------------------------------------

func _go_talk(c: Dictionary, target_id: int, chases: int = 0) -> bool:
	var other := _sim.colonist_by_id(target_id)
	if other.is_empty() or _sim.is_colony_night() or not _can_be_talked_to(c, other):
		return false
	var beside := _sim._best_adjacent_to_tile(_sim.colonist_tile(other), Vector2(c["pos"]))
	return beside.x >= 0 and _set_off(c, beside,
		{"type": "social", "target_id": target_id, "chosen": true, "chases": chases},
		"Going to talk with %s" % str(other["first_name"]))

## They have walked over to the person they chose. Someone free stops for them;
## someone at work goes on working while they talk.
func meet(c: Dictionary) -> void:
	var data: Dictionary = c["action_data"]
	var other := _sim.colonist_by_id(int(data["target_id"]))
	var gone := other.is_empty() or _sim.is_colony_night() or not _can_be_talked_to(c, other)
	if not gone and _distance(c, other) > TALK_REACH:
		var chases := int(data.get("chases", 0))
		if chases < TALK_CHASES and _go_talk(c, int(data["target_id"]), chases + 1):
			return
		gone = true
	if gone:
		c["state"] = "idle"
		c["action_data"] = {}
		c["action_text"] = "Idle"
		c["decision_timer"] = 0.5
		return
	var free := str(other["state"]) == "idle" or (str(other["state"]) == "moving" and str(other["action_data"].get("type", "")) == "wander")
	data["beside"] = not free or bool(other.get("waiting_for_care", false))
	_stop_to_talk(c, other, data)
	if not bool(data["beside"]):
		_stop_to_talk(other, c, {"type": "social", "target_id": int(c["id"]), "chosen": true, "beside": false})

func _stop_to_talk(c: Dictionary, other: Dictionary, data: Dictionary) -> void:
	c["state"] = "socializing"
	c["action_data"] = data
	c["social_target"] = int(other["id"])
	# Two people who stop for each other both count the time down.
	c["action_timer"] = 34.0 if bool(data["beside"]) else 68.0
	c["action_text"] = "Talking with %s" % str(other["first_name"])
	c["path"].clear()

# -----------------------------------------------------------------------------
# For the colonist's page
# -----------------------------------------------------------------------------

func character(c: Dictionary) -> String:
	var mind := mind_of(c)
	var quirk := str(mind["quirk"])
	return "%s%s. Dreams of %s." % [quirk.left(1).to_upper(), quirk.substr(1), str(mind["wish"])]

## The latest memories, newest first.
func memories(c: Dictionary, most: int) -> Array[String]:
	var list: Array[String] = []
	var kept: Array = mind_of(c)["memories"]
	for i in range(kept.size() - 1, maxi(-1, kept.size() - 1 - most), -1):
		var text := str(kept[i]["text"])
		list.append(text.left(1).to_upper() + text.substr(1))
	return list
