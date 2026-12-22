class_name HFRealmDefs
extends RefCounted

# Data for the wider world: factions, goods, boats and names.
# The rules that use it live in realm_map.gd (terrain) and realm_sim.gd.

const MAP_W := 64
const MAP_H := 40

const HOSTILE_BELOW := -35.0
const ALLY_FROM := 40.0

# What one unit is worth when goods are bartered. There is no money.
const VALUES := {
	"wood": 1.0, "stone": 1.0, "clay": 1.2, "ore": 2.5, "coal": 2.0,
	"grain": 1.0, "pumpkin": 1.2, "berries": 1.0, "fish": 1.5, "meat": 1.8,
	"meal": 3.0, "bread": 2.4, "herbs": 2.5, "medicine": 8.0, "tools": 8.0, "cloth": 6.0,
}

const BOATS := {
	"rowboat": {
		"name": "Rowboat", "hold": 12, "speed": 12.0, "price": 45.0, "provisions": 2, "sturdy": 0.7,
		"desc": "Two oars and room for twelve crates. Keep it to short crossings.",
	},
	"sloop": {
		"name": "Sloop", "hold": 28, "speed": 18.0, "price": 110.0, "provisions": 3, "sturdy": 1.0,
		"desc": "One mast, quick on the water, and hard for corsairs to catch.",
	},
	"cog": {
		"name": "Cog", "hold": 60, "speed": 14.0, "price": 220.0, "provisions": 5, "sturdy": 1.5,
		"desc": "A broad trading ship. Slow, steady, and deep in the hold.",
	},
}

const BOAT_NAMES: Array[String] = [
	"Lantern", "Heron", "Second Wind", "Marigold", "Patience", "Kettle", "Old Promise", "Driftwood",
	"Sparrow", "Honest Tom", "Ember", "Winter's End", "Button", "North Star", "Thistle", "Good Neighbor",
]

# start: standing with the colony when it is founded.
# aggression, greed and seafaring (0 to 1) weigh what the faction chooses to do.
const FACTION_KINDS := {
	"raiders": {
		"title": ["Clan", "Band", "Riders"], "start": -62.0, "aggression": 0.9, "greed": 0.6, "seafaring": 0.1,
		"makes": ["meat", "ore"], "wants": ["meal", "medicine", "cloth"], "color": Color("b5432f"),
		"creed": "Take what the winter would take anyway.",
	},
	"corsairs": {
		"title": ["Corsairs", "Tide", "Reavers"], "start": -55.0, "aggression": 0.75, "greed": 0.85, "seafaring": 1.0,
		"makes": ["coal", "cloth"], "wants": ["tools", "bread", "wood"], "color": Color("8c3b5e"),
		"creed": "Every sail on the water owes us a share.",
	},
	"traders": {
		"title": ["Company", "Exchange", "League"], "start": 8.0, "aggression": 0.2, "greed": 0.9, "seafaring": 0.85,
		"makes": ["tools", "cloth", "coal"], "wants": ["wood", "herbs", "grain", "fish"], "color": Color("d6a243"),
		"creed": "A fair price keeps more doors open than a sword.",
	},
	"miners": {
		"title": ["Hold", "Deep", "Lodge"], "start": 0.0, "aggression": 0.4, "greed": 0.6, "seafaring": 0.2,
		"makes": ["ore", "coal", "stone", "tools"], "wants": ["meal", "bread", "pumpkin", "wood"], "color": Color("8f8779"),
		"creed": "Bread for iron. Nothing for nothing.",
	},
	"marsh": {
		"title": ["Fen", "Marshfolk", "Reedkin"], "start": 12.0, "aggression": 0.25, "greed": 0.3, "seafaring": 0.6,
		"makes": ["herbs", "clay", "fish"], "wants": ["tools", "cloth", "stone"], "color": Color("5f8f86"),
		"creed": "Tread softly and we will not notice you.",
	},
	"farmers": {
		"title": ["Commune", "Granges", "Hearths"], "start": 52.0, "aggression": 0.1, "greed": 0.25, "seafaring": 0.3,
		"makes": ["grain", "pumpkin", "bread", "meat"], "wants": ["tools", "stone", "ore"], "color": Color("86a653"),
		"creed": "No table is full while a neighbor's is empty.",
	},
	"fishers": {
		"title": ["Havens", "Moorings", "Netfolk"], "start": 48.0, "aggression": 0.15, "greed": 0.4, "seafaring": 0.95,
		"makes": ["fish", "wood", "cloth"], "wants": ["grain", "tools", "berries", "coal"], "color": Color("5b8fb9"),
		"creed": "The sea feeds whoever helps haul the net.",
	},
}

# Every world opens with these seven, so there are always enemies, neighbors and friends.
const OPENING_KINDS: Array[String] = ["farmers", "fishers", "traders", "marsh", "miners", "raiders", "corsairs"]
const SPLINTER_KINDS: Array[String] = ["raiders", "corsairs"]

const NAME_HEADS: Array[String] = [
	"Red", "Salt", "Grey", "Thorn", "Ash", "Winter", "Black", "Elder", "Iron", "Gold", "Moss", "Raven",
	"Stone", "Low", "High", "Birch", "Frost", "Amber", "Hollow", "Wolf", "Long", "Cold", "Bright", "Fern",
]
const NAME_TAILS: Array[String] = [
	"fen", "mark", "water", "ford", "holm", "wick", "vale", "ridge", "haven", "moor", "stead", "barrow",
	"mere", "gate", "field", "cliff", "brook", "watch", "hollow", "reach",
]

static func value_of(resource_id: String) -> float:
	return float(VALUES.get(resource_id, 1.0))

static func worth(goods: Dictionary) -> float:
	var total := 0.0
	for id in goods:
		total += value_of(str(id)) * float(goods[id])
	return total

static func stance_of(standing: float) -> String:
	if standing <= HOSTILE_BELOW:
		return "hostile"
	if standing >= ALLY_FROM:
		return "ally"
	return "neutral"

static func goods_text(goods: Dictionary) -> String:
	var parts: Array[String] = []
	for id in goods:
		if int(goods[id]) > 0:
			parts.append("%d %s" % [int(goods[id]), HFDefs.resource_name(str(id)).to_lower()])
	if parts.is_empty():
		return "nothing"
	if parts.size() == 1:
		return parts[0]
	return ", ".join(parts.slice(0, -1)) + " and " + parts[-1]
