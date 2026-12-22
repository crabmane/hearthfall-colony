class_name HFClasses
extends RefCounted
## Authored colonist classes and spells, and the numbers that follow from them.
##
## `jobs` speeds up a job category, `damage` multiplies blows struck, `armor`
## multiplies harm taken, `speed` multiplies walking pace. Bonuses grow with
## class level. A class with no `mana` has no spells.

const MAX_LEVEL := 10
const LEVEL_GROWTH := 0.12
const XP_PER_LEVEL := 6.0
const MANA_PER_LEVEL := 5.0
const POWER_PER_LEVEL := 0.09
## Mana regained in one colony hour.
const MANA_PER_HOUR := 4.0
const REST_MANA := 2.0
const STONES_KEY := "standing_stones"
const STONES_RADIUS := 7.0

const CLASS_ORDER := ["warrior", "ranger", "artisan", "mage", "healer", "druid"]

const CLASSES := {
	"warrior": {
		"name": "Warrior", "skill": "combat", "color": "#c46a4a",
		"jobs": {"hunt": 1.2, "fire": 1.1}, "damage": 1.35, "armor": 0.7,
		"desc": "Hits harder, shrugs off wounds, and stands between the colony and the tree line.",
	},
	"ranger": {
		"name": "Ranger", "skill": "labor", "color": "#8fa35c",
		"jobs": {"gather": 1.2, "hunt": 1.15}, "damage": 1.15, "speed": 1.12,
		"desc": "Quick on their feet. Gathers faster and tracks game with ease.",
	},
	"artisan": {
		"name": "Artisan", "skill": "crafting", "color": "#d09a4e",
		"jobs": {"build": 1.25, "craft": 1.25, "cook": 1.1},
		"desc": "Builds, crafts, and cooks faster than anyone else in the clearing.",
	},
	"mage": {
		"name": "Mage", "skill": "social", "color": "#9a7fd1",
		"jobs": {"study": 1.3}, "mana": 60.0, "spells": ["firebolt", "quench", "hearthglow"],
		"desc": "Commands fire. Burns predators, smothers blazes, and warms the cold.",
	},
	"healer": {
		"name": "Healer", "skill": "medicine", "color": "#e3dcc0",
		"jobs": {"care": 1.3}, "mana": 55.0, "spells": ["mend", "purify", "solace"],
		"desc": "Closes wounds, lifts sickness, and eases heavy hearts.",
	},
	"druid": {
		"name": "Druid", "skill": "farming", "color": "#5f9e6e",
		"jobs": {"farm": 1.25}, "mana": 55.0, "spells": ["verdant_touch", "calm_beast", "wildgrowth"],
		"desc": "Speaks for the wild. Hurries crops along and gentles angry beasts.",
	},
}

## `target` is what the player points at: animal, building, colonist or tile.
const SPELL_ORDER := [
	"firebolt", "quench", "hearthglow", "mend", "purify", "solace",
	"verdant_touch", "calm_beast", "wildgrowth",
]

const SPELLS := {
	"firebolt": {
		"name": "Firebolt", "icon": "coal", "class": "mage", "level": 1, "mana": 14.0, "range": 7.0, "cast": 1.0,
		"target": "animal", "color": "#ff9a4a", "power": 15.0,
		"desc": "Hurls fire at an animal or raider.", "hint": "Click an animal or raider to burn it",
	},
	"quench": {
		"name": "Quench", "icon": "well", "class": "mage", "level": 2, "mana": 18.0, "range": 9.0, "cast": 1.4,
		"target": "building", "color": "#7fb9d8", "power": 24.0,
		"desc": "Smothers a burning building.", "hint": "Click a burning building to smother the fire",
	},
	"hearthglow": {
		"name": "Hearthglow", "icon": "cabin", "class": "mage", "level": 3, "mana": 16.0, "range": 7.0, "cast": 1.4,
		"target": "colonist", "color": "#ffcf6e", "power": 35.0, "radius": 3.5,
		"desc": "Warms a colonist and everyone beside them.", "hint": "Click a colonist to warm them and their neighbors",
	},
	"mend": {
		"name": "Mend", "icon": "medicine", "class": "healer", "level": 1, "mana": 14.0, "range": 5.0, "cast": 1.4,
		"target": "colonist", "color": "#a8e08a", "power": 22.0,
		"desc": "Closes wounds and restores health.", "hint": "Click a hurt colonist to heal them",
	},
	"purify": {
		"name": "Purify", "icon": "herbs", "class": "healer", "level": 2, "mana": 20.0, "range": 5.0, "cast": 1.8,
		"target": "colonist", "color": "#d6f2ea", "power": 26.0,
		"desc": "Draws out sickness.", "hint": "Click a sick colonist to draw out the illness",
	},
	"solace": {
		"name": "Solace", "icon": "meal", "class": "healer", "level": 3, "mana": 16.0, "range": 5.0, "cast": 1.4,
		"target": "colonist", "color": "#e7b6d8", "power": 11.0,
		"desc": "Lifts a colonist's mood for hours.", "hint": "Click a colonist to lift their mood",
	},
	"verdant_touch": {
		"name": "Verdant Touch", "icon": "wheat", "class": "druid", "level": 1, "mana": 18.0, "range": 5.0, "cast": 1.8,
		"target": "building", "color": "#8fd45f", "power": 12.0,
		"desc": "Makes a planted farm plot surge.", "hint": "Click a planted farm plot to hurry it along",
	},
	"calm_beast": {
		"name": "Calm Beast", "icon": "wolf_grey", "class": "druid", "level": 2, "mana": 20.0, "range": 7.0, "cast": 1.4,
		"target": "animal", "color": "#b9e0b0", "power": 1.0,
		"desc": "Gentles a hostile animal, which wanders off.", "hint": "Click a hostile animal to calm it",
	},
	"wildgrowth": {
		"name": "Wildgrowth", "icon": "oak", "class": "druid", "level": 3, "mana": 22.0, "range": 6.0, "cast": 2.0,
		"target": "tile", "color": "#6fbf73", "power": 3.0, "radius": 4.0,
		"desc": "Regrows harvested trees and plants nearby.", "hint": "Click cleared ground to regrow what was gathered there",
	},
}

static func class_def(c: Dictionary) -> Dictionary:
	return CLASSES.get(str(c.get("class", "")), {})

static func class_title(c: Dictionary) -> String:
	return str(class_def(c).get("name", "Settler"))

static func color(c: Dictionary) -> Color:
	return Color(str(class_def(c).get("color", "#8b9484")))

static func spell(spell_id: String) -> Dictionary:
	return SPELLS.get(spell_id, {})

static func is_caster(c: Dictionary) -> bool:
	return float(class_def(c).get("mana", 0.0)) > 0.0

static func total_xp(c: Dictionary) -> float:
	return float(c.get("class_xp", {}).get(str(c.get("class", "")), 0.0))

## Going from level n to n + 1 takes n * XP_PER_LEVEL.
static func xp_for_level(level: int) -> float:
	return XP_PER_LEVEL * float(level * (level - 1)) * 0.5

static func level(c: Dictionary) -> int:
	var xp := total_xp(c)
	var reached := 1
	while reached < MAX_LEVEL and xp >= xp_for_level(reached + 1):
		reached += 1
	return reached

## How far along the current level is, from 0 to 1.
static func level_progress(c: Dictionary) -> float:
	var now := level(c)
	if now >= MAX_LEVEL:
		return 1.0
	var from := xp_for_level(now)
	return clampf((total_xp(c) - from) / (xp_for_level(now + 1) - from), 0.0, 1.0)

static func max_mana(c: Dictionary) -> float:
	var base := float(class_def(c).get("mana", 0.0))
	return base + MANA_PER_LEVEL * float(level(c) - 1) if base > 0.0 else 0.0

static func spell_power(c: Dictionary) -> float:
	return 1.0 + POWER_PER_LEVEL * float(level(c) - 1)

static func knows(c: Dictionary, spell_id: String) -> bool:
	return spell_id in class_def(c).get("spells", []) and level(c) >= int(spell(spell_id).get("level", 1))

## A bonus of the colonist's class, grown by their level. 1.0 means none.
static func bonus(c: Dictionary, stat: String) -> float:
	return _grown(float(class_def(c).get(stat, 1.0)), level(c))

static func job_bonus(c: Dictionary, category: String) -> float:
	return _grown(float(class_def(c).get("jobs", {}).get(category, 1.0)), level(c))

static func _grown(base: float, at_level: int) -> float:
	if is_equal_approx(base, 1.0):
		return 1.0
	return maxf(0.35, 1.0 + (base - 1.0) * (1.0 + LEVEL_GROWTH * float(at_level - 1)))
