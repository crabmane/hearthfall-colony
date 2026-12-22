class_name HFModels
extends RefCounted
## Low-poly models for everything that stands in the world, built from the
## game's own palette. Each function writes parts into an HFPartSink that the
## caller has already placed; models face +Z and stand on the ground.

const CYL := HFPartBatch.Shape.CYL

const SNOW := Color("#dbe3d4")
const BARK := Color("#4a3524")
const BARK_LIGHT := Color("#68472e")
const TIMBER := Color("#6b4a2f")
const TIMBER_LIGHT := Color("#8a6a44")
const PLANK := Color("#7b6243")
const DOOR := Color("#3a2a1c")
const STONE := Color("#7d7a68")
const STONE_LIGHT := Color("#a39e85")
const STONE_DARK := Color("#5f5c50")
const MOSS_ROOF := Color("#4f5b3a")
const THATCH := Color("#8a7445")
const SLATE := Color("#4a4c4a")
const CLAY_ROOF := Color("#7a4a35")
const CANVAS := Color("#c9b98f")
const SOIL_A := Color("#4d3b2b")
const SOIL_B := Color("#584431")
const GLASS := Color("#9fb4b0")
const WARM_GLOW := Color("#f7c765")
const EMBER := Color("#ee7330")
const RUNE := Color("#9fd8e8")
const STEEL := Color("#b9c0bd")
const LEATHER := Color("#6b4a30")
const FLAME := Color("#fac04a")
const WATER := Color("#274b58")
const PINE_A := Color("#2f4f36")
const PINE_B := Color("#3a5f3f")
const OAK_A := Color("#4a6b34")
const OAK_B := Color("#5a7c3c")
const BIRCH_A := Color("#7c9a4a")
const BIRCH_B := Color("#93b058")
const BIRCH_BARK := Color("#d8d2c0")
const BUSH := Color("#3d5f38")
const BERRY := Color("#b8324a")
const WHEAT := Color("#d4b04e")
const PUMPKIN := Color("#d9772b")
const LEAF := Color("#4d6b2e")
const RUST := Color("#b5673a")
const COAL := Color("#232326")
const CLAY := Color("#a8653f")

const SHIRTS: Array[Color] = [
	Color("#8c4a3a"), Color("#3f6b6b"), Color("#b08a3c"), Color("#5a6b3c"),
	Color("#6b4a7a"), Color("#a85a3a"), Color("#3c5a80"), Color("#7a7a6a"),
	Color("#9a3c4a"), Color("#4a7a5a"), Color("#c0a070"), Color("#5a4a6b"),
]
const PANTS: Array[Color] = [Color("#3a3226"), Color("#2f3a44"), Color("#4a3a2a"), Color("#343a2c")]
const SKIN: Array[Color] = [Color("#e0b090"), Color("#c68a5e"), Color("#8a5a3c"), Color("#f0c8a8"), Color("#a8744a")]
const HAIR: Array[Color] = [Color("#2a1f18"), Color("#6b4424"), Color("#c9a35a"), Color("#8a8a88"), Color("#a8482a"), Color("#1a1a1c")]

const RESOURCE_COLORS := {
	"wood": Color("#6b4a2f"), "stone": Color("#7d7a68"), "ore": Color("#8a6a58"), "coal": Color("#232326"),
	"clay": Color("#a8653f"), "grain": Color("#c9b074"), "pumpkin": Color("#d9772b"), "berries": Color("#b8324a"),
	"fish": Color("#9fb4c0"), "meat": Color("#b0504a"), "meal": Color("#c98a4a"), "bread": Color("#b98a4e"),
	"herbs": Color("#5d8a4a"), "medicine": Color("#e8e0d0"), "tools": Color("#8a8f92"), "cloth": Color("#c9c0a8"),
}

## How tall each kind of thing stands, for clicking on it and for labels.
static func object_height(key: String) -> float:
	match key:
		"pine":
			return 2.3
		"oak":
			return 1.9
		"birch":
			return 2.1
		"stone_outcrop", "iron_vein", "coal_seam":
			return 0.7
		"berry_bush", "boulder", "clay", "reeds", "wheat":
			return 0.5
	return 0.3

## How much room each animal takes up, nose towards +Z, for clicking on it.
static func animal_size(key: String) -> Vector3:
	match key:
		"raider":
			return Vector3(0.44, 0.98, 0.36)
		"deer_stag":
			return Vector3(0.54, 1.35, 1.02)
		"deer_doe":
			return Vector3(0.24, 1.07, 1.02)
		"bear":
			return Vector3(0.54, 0.78, 1.22)
		"wolf_grey", "wolf_black":
			return Vector3(0.26, 0.72, 1.38)
		"boar":
			return Vector3(0.36, 0.56, 1.0)
		"fox":
			return Vector3(0.18, 0.46, 0.94)
		"turkey":
			return Vector3(0.36, 0.58, 0.52)
		"owl":
			return Vector3(0.66, 0.87, 0.24)
		"rabbit":
			return Vector3(0.2, 0.48, 0.42)
	return Vector3(0.2, 0.54, 1.02)

static func building_height(key: String) -> float:
	match key:
		"dock":
			return 1.2
		"farm_plot", "stockpile":
			return 0.2
		"campfire":
			return 0.5
		"wall", "gate":
			return 1.1
		"well":
			return 1.2
		"watchtower":
			return 2.9
		"longhouse":
			return 2.0
		"food_shed", "research_desk", "lumber_camp":
			return 1.5
		"mine":
			return 2.1
		"standing_stones":
			return 1.4
	return 1.8

## Where smoke leaves a building, in the building's own space; null if none.
static func smoke_point(key: String, w: float, d: float) -> Variant:
	match key:
		"cabin":
			return Vector3(-w * 0.22, 1.8, -d * 0.18)
		"longhouse":
			return Vector3(0.0, 2.08, -d * 0.12)
		"cookhouse":
			return Vector3(w * 0.2, 1.9, -d * 0.2)
		"forge":
			return Vector3(-w * 0.2, 2.1, -d * 0.16)
		"campfire":
			return Vector3(0.0, 0.45, 0.0)
	return null

static func rand(x: int, y: int, salt: int = 0) -> float:
	var n := (x * 73856093) ^ (y * 19349663) ^ (salt * 83492791)
	n = (n ^ (n >> 13)) * 1274126177
	return float((n ^ (n >> 16)) & 0xFFFF) / 65535.0

static func _snowy(color: Color, snow: float, amount: float = 0.6) -> Color:
	return color.lerp(SNOW, clampf(snow * amount, 0.0, 1.0))

# -----------------------------------------------------------------------------
# Nature
# -----------------------------------------------------------------------------

static func nature(s: HFPartSink, key: String, x: int, y: int, snow: float) -> void:
	var r := rand(x, y, 1)
	var r2 := rand(x, y, 2)
	match key:
		"pine":
			s.cyl(Vector3.ZERO, 0.09, 0.55, BARK)
			s.cone(Vector3(0, 0.35, 0), 0.58, 0.95, _snowy(PINE_A, snow, 0.25))
			s.cone(Vector3(0, 0.9, 0), 0.45, 0.85, _snowy(PINE_B, snow, 0.45))
			s.cone(Vector3(0, 1.42, 0), 0.31, 0.75, _snowy(PINE_B.lightened(0.06), snow, 0.7))
		"oak":
			s.cyl(Vector3.ZERO, 0.13, 0.8, BARK)
			s.ball(Vector3(0, 1.2, 0), Vector3(1.25, 1.0, 1.25), _snowy(OAK_A, snow, 0.5))
			s.ball(Vector3(0.32, 1.0, 0.2), Vector3(0.8, 0.7, 0.8), _snowy(OAK_B, snow, 0.35))
			s.ball(Vector3(-0.3, 1.38, -0.15), Vector3(0.75, 0.65, 0.75), _snowy(OAK_B.darkened(0.12), snow, 0.6))
		"birch":
			s.cyl(Vector3.ZERO, 0.07, 1.25, BIRCH_BARK)
			s.cyl(Vector3(0, 0.35, 0), 0.075, 0.05, DOOR)
			s.cyl(Vector3(0, 0.8, 0), 0.075, 0.04, DOOR)
			s.ball(Vector3(0, 1.55, 0), Vector3(0.85, 1.1, 0.85), _snowy(BIRCH_A, snow, 0.5))
			s.ball(Vector3(0.18, 1.25, 0.15), Vector3(0.6, 0.6, 0.6), _snowy(BIRCH_B, snow, 0.35))
		"stump":
			s.cyl(Vector3.ZERO, 0.15, 0.18, BARK)
			s.cyl(Vector3(0, 0.18, 0), 0.13, 0.02, _snowy(TIMBER_LIGHT, snow, 0.8))
		"berry_bush":
			s.ball(Vector3(0, 0.22, 0), Vector3(0.62, 0.46, 0.62), _snowy(BUSH, snow, 0.4))
			s.ball(Vector3(0.2, 0.2, 0.12), Vector3(0.42, 0.36, 0.42), _snowy(BUSH.lightened(0.08), snow, 0.4))
			for i in 5:
				var a := TAU * float(i) / 5.0 + r * 3.0
				s.ball(Vector3(cos(a) * 0.24, 0.3 + 0.08 * sin(a * 2.0), sin(a) * 0.24), Vector3(0.09, 0.09, 0.09), BERRY)
		"boulder":
			s.ball(Vector3(0, 0.17, 0), Vector3(0.62, 0.42, 0.56), _snowy(STONE, snow, 0.4))
			s.ball(Vector3(0.26, 0.1, 0.16), Vector3(0.3, 0.24, 0.3), _snowy(STONE_LIGHT, snow, 0.3))
		"stone_outcrop":
			_outcrop(s, STONE, snow, r)
		"iron_vein":
			_outcrop(s, STONE.darkened(0.08), snow, r)
			_nuggets(s, RUST, r)
		"coal_seam":
			_outcrop(s, STONE_DARK, snow, r)
			_nuggets(s, COAL, r)
		"clay":
			s.ball(Vector3(0, 0.1, 0), Vector3(0.8, 0.34, 0.7), CLAY)
			s.ball(Vector3(0.2, 0.14, -0.12), Vector3(0.42, 0.3, 0.4), CLAY.lightened(0.12))
		"mushrooms":
			for i in 3:
				var a := TAU * float(i) / 3.0 + r * 4.0
				var p := Vector3(cos(a) * 0.16, 0.0, sin(a) * 0.16)
				s.cyl(p, 0.025, 0.09, Color("#e6dcc4"))
				s.ball(p + Vector3(0, 0.11, 0), Vector3(0.13, 0.08, 0.13), Color("#c4533c"))
		"reeds":
			for i in 6:
				var a := TAU * float(i) / 6.0 + r * 5.0
				var p := Vector3(cos(a) * 0.2 * (0.5 + rand(x, y, 10 + i)), 0.0, sin(a) * 0.2)
				var h := 0.45 + 0.3 * rand(x, y, 20 + i)
				s.cyl(p, 0.016, h, Color("#7f8f4a"))
				s.cyl(p + Vector3(0, h, 0), 0.028, 0.1, BARK_LIGHT)
		"wheat":
			for i in 7:
				var a := TAU * float(i) / 7.0 + r * 5.0
				var p := Vector3(cos(a) * 0.22 * (0.4 + rand(x, y, 10 + i)), 0.0, sin(a) * 0.22)
				s.cyl(p, 0.014, 0.4, WHEAT.darkened(0.15))
				s.ball(p + Vector3(0, 0.44, 0), Vector3(0.06, 0.13, 0.06), WHEAT)
		"pumpkin":
			s.ball(Vector3(0, 0.13, 0), Vector3(0.32, 0.25, 0.32), PUMPKIN)
			s.cyl(Vector3(0, 0.24, 0), 0.025, 0.07, LEAF)
			s.ball(Vector3(0.2, 0.04, 0.1), Vector3(0.22, 0.06, 0.18), LEAF)
		"dead_shrub":
			for i in 4:
				var a := TAU * float(i) / 4.0 + r * 5.0
				s.rod(Vector3.ZERO, Vector3(cos(a) * 0.18, 0.2 + 0.12 * r2, sin(a) * 0.18), 0.025, BARK_LIGHT.darkened(0.1))
		_:
			s.ball(Vector3(0, 0.15, 0), Vector3(0.4, 0.3, 0.4), STONE)

static func _outcrop(s: HFPartSink, color: Color, snow: float, r: float) -> void:
	s.box(Vector3(-0.08, 0, 0.02), Vector3(0.5, 0.42, 0.42), _snowy(color, snow, 0.3), r * 1.5)
	s.box(Vector3(0.2, 0, -0.12), Vector3(0.36, 0.62, 0.34), _snowy(color.lightened(0.1), snow, 0.45), 0.6 + r)
	s.box(Vector3(0.12, 0, 0.24), Vector3(0.3, 0.22, 0.3), _snowy(color.darkened(0.12), snow, 0.3), 1.1 - r)

static func _nuggets(s: HFPartSink, color: Color, r: float) -> void:
	s.box(Vector3(-0.2, 0.2, 0.2), Vector3(0.13, 0.13, 0.08), color, r)
	s.box(Vector3(0.24, 0.38, 0.06), Vector3(0.12, 0.14, 0.08), color, 0.8)
	s.box(Vector3(0.02, 0.1, 0.36), Vector3(0.14, 0.1, 0.08), color, -0.4)
	s.box(Vector3(0.3, 0.14, -0.02), Vector3(0.08, 0.12, 0.12), color.lightened(0.1), 0.3)

## Small tufts that give bare grass a little depth.
static func grass_detail(s: HFPartSink, x: int, y: int, variant: int, snow: float) -> void:
	if variant == 1:
		var c := _snowy(Color("#5f7a48"), snow, 0.7)
		s.cone(Vector3(-0.18, 0, 0.2), 0.05, 0.16, c)
		s.cone(Vector3(-0.1, 0, 0.24), 0.04, 0.12, c.lightened(0.08))
		if rand(x, y, 5) > 0.6 and snow < 0.2:
			s.ball(Vector3(0.22, 0.07, -0.16), Vector3(0.07, 0.07, 0.07), Color("#d9c36a") if rand(x, y, 6) > 0.5 else Color("#c9a0b8"))
	elif variant == 3:
		s.ball(Vector3(0.14, 0.02, -0.1), Vector3(0.14, 0.08, 0.12), _snowy(STONE_DARK, snow, 0.5))

# -----------------------------------------------------------------------------
# Buildings. The sink is placed at the centre of the footprint; `w` runs along
# X and `d` along Z. `dark` turns windows and lanterns on.
# -----------------------------------------------------------------------------

static func building(s: HFPartSink, key: String, w: float, d: float, b: Dictionary, dark: bool, snow: float, gate_along_x: bool = true) -> void:
	match key:
		"cabin":
			_house(s, w, d, 0.82, 0.7, TIMBER, _snowy(MOSS_ROOF, snow), dark, snow)
			_chimney(s, Vector3(-w * 0.22, 0.9, -d * 0.18), 0.85)
		"longhouse":
			_house(s, w, d, 0.9, 0.85, TIMBER.darkened(0.06), _snowy(THATCH, snow), dark, snow)
			_chimney(s, Vector3(0.0, 0.98, -d * 0.12), 1.05)
			_window(s, Vector3(-w * 0.28, 0.5, d * 0.5 - 0.09), false, dark)
		"cookhouse":
			_house(s, w, d, 0.8, 0.6, PLANK, _snowy(CLAY_ROOF, snow), dark, snow)
			_chimney(s, Vector3(w * 0.2, 0.88, -d * 0.2), 0.95, 0.3)
			s.box(Vector3(-w * 0.5 + 0.2, 0, d * 0.5 - 0.02), Vector3(0.22, 0.26, 0.22), TIMBER_LIGHT)
		"food_shed":
			for sx: float in [-1.0, 1.0]:
				for sz: float in [-1.0, 1.0]:
					s.box(Vector3(sx * (w * 0.5 - 0.28), 0, sz * (d * 0.5 - 0.28)), Vector3(0.12, 0.3, 0.12), BARK)
			s.box(Vector3(0, 0.3, 0), Vector3(w - 0.36, 0.62, d - 0.36), PLANK)
			s.box(Vector3(0, 0.3, d * 0.5 - 0.17), Vector3(0.3, 0.44, 0.04), DOOR)
			s.prism(Vector3(0, 0.92, 0), Vector3(w - 0.1, 0.42, d - 0.12), _snowy(THATCH.darkened(0.1), snow))
			s.rod(Vector3(0.2, 0, d * 0.5 + 0.1), Vector3(0.2, 0.3, d * 0.5 - 0.16), 0.05, BARK_LIGHT)
			s.rod(Vector3(-0.2, 0, d * 0.5 + 0.1), Vector3(-0.2, 0.3, d * 0.5 - 0.16), 0.05, BARK_LIGHT)
		"standing_stones":
			s.cyl(Vector3.ZERO, minf(w, d) * 0.46, 0.05, _snowy(Color("#59684a"), snow, 0.5))
			for i in 5:
				var angle := TAU * (float(i) + 0.25) / 5.0
				var out := Vector3(cos(angle), 0.0, sin(angle))
				var at := out * minf(w, d) * 0.36
				var tall := 0.95 + 0.4 * rand(i, 3, 61)
				s.box(at, Vector3(0.2, tall, 0.34), _snowy(STONE if i % 2 == 0 else STONE_LIGHT, snow, 0.3), -angle)
				s.box(at + Vector3(0, tall, 0), Vector3(0.15, 0.08, 0.26), _snowy(STONE_DARK, snow, 0.8), -angle)
				for mark in 3:
					s.glow_box(at - out * 0.1 + Vector3(0, tall * (0.3 + 0.2 * float(mark)), 0), Vector3(0.03, 0.07, 0.1), RUNE, -angle)
			s.box(Vector3(0, 0.05, 0), Vector3(0.42, 0.2, 0.42), _snowy(STONE_DARK, snow, 0.4), 0.5)
			s.glow_ball(Vector3(0, 0.36, 0), Vector3(0.16, 0.16, 0.16), RUNE)
		"stockpile":
			s.box(Vector3.ZERO, Vector3(w - 0.12, 0.04, d - 0.12), _snowy(Color("#6a5a42"), snow, 0.4))
			for sx: float in [-1.0, 1.0]:
				for sz: float in [-1.0, 1.0]:
					s.box(Vector3(sx * (w * 0.5 - 0.1), 0, sz * (d * 0.5 - 0.1)), Vector3(0.08, 0.28, 0.08), BARK)
			for i in 3:
				s.rod(Vector3(-w * 0.5 + 0.2, 0.09, -d * 0.5 + 0.24 + i * 0.16), Vector3(-w * 0.5 + 0.95, 0.09, -d * 0.5 + 0.24 + i * 0.16), 0.15, TIMBER if i != 1 else BARK_LIGHT, CYL)
			s.rod(Vector3(-w * 0.5 + 0.2, 0.23, -d * 0.5 + 0.32), Vector3(-w * 0.5 + 0.95, 0.23, -d * 0.5 + 0.32), 0.15, TIMBER_LIGHT, CYL)
			s.box(Vector3(w * 0.5 - 0.42, 0.04, -d * 0.5 + 0.36), Vector3(0.34, 0.22, 0.26), STONE, 0.2)
			s.box(Vector3(w * 0.5 - 0.3, 0.26, -d * 0.5 + 0.34), Vector3(0.24, 0.18, 0.22), STONE_LIGHT, -0.3)
			s.box(Vector3(w * 0.5 - 0.4, 0.04, d * 0.5 - 0.4), Vector3(0.34, 0.3, 0.34), PLANK, 0.15)
		"dock":
			HFRealmModels.dock(s, w, d, dark, snow)
		"farm_plot":
			_farm(s, w, d, b, snow)
		"well":
			s.cyl(Vector3.ZERO, 0.34, 0.36, STONE)
			s.cyl(Vector3(0, 0.36, 0), 0.36, 0.05, STONE_LIGHT)
			s.cyl(Vector3(0, 0.37, 0), 0.25, 0.05, WATER)
			s.box(Vector3(-0.3, 0.36, 0), Vector3(0.07, 0.62, 0.07), BARK)
			s.box(Vector3(0.3, 0.36, 0), Vector3(0.07, 0.62, 0.07), BARK)
			s.rod(Vector3(-0.3, 0.86, 0), Vector3(0.3, 0.86, 0), 0.05, BARK_LIGHT, CYL)
			s.prism(Vector3(0, 0.96, 0), Vector3(0.6, 0.26, 0.86), _snowy(MOSS_ROOF.darkened(0.1), snow), PI * 0.5)
		"workshop":
			_house(s, w, d, 0.85, 0.55, Color("#70543a"), _snowy(SLATE, snow), dark, snow)
			s.box(Vector3(w * 0.5 - 0.5, 0, d * 0.5 - 0.02), Vector3(0.5, 0.3, 0.2), TIMBER_LIGHT)
			s.rod(Vector3(w * 0.5 - 0.6, 0.3, d * 0.5 + 0.02), Vector3(w * 0.5 - 0.3, 0.42, d * 0.5 + 0.02), 0.04, STONE_LIGHT)
		"forge":
			_house(s, w, d, 0.82, 0.5, Color("#6e6a60"), _snowy(Color("#3f3a36"), snow), dark, snow)
			_chimney(s, Vector3(-w * 0.2, 0.9, -d * 0.16), 1.15, 0.34)
			s.glow_box(Vector3(w * 0.22, 0.16, d * 0.5 - 0.09), Vector3(0.36, 0.26, 0.04), EMBER)
			s.box(Vector3(-w * 0.5 + 0.3, 0, d * 0.5 + 0.0), Vector3(0.26, 0.22, 0.16), Color("#3a3c40"))
		"clinic":
			_house(s, w, d, 0.85, 0.6, Color("#cfc8b4"), _snowy(Color("#5d7a6a"), snow), dark, snow)
			s.box(Vector3(-w * 0.26, 0.56, d * 0.5 - 0.085), Vector3(0.26, 0.08, 0.03), Color("#c0504a"))
			s.box(Vector3(-w * 0.26, 0.47, d * 0.5 - 0.085), Vector3(0.08, 0.26, 0.03), Color("#c0504a"))
		"lumber_camp":
			for sx: float in [-1.0, 1.0]:
				for sz: float in [-1.0, 1.0]:
					s.box(Vector3(sx * (w * 0.5 - 0.2), 0, sz * (d * 0.5 - 0.5) - 0.3), Vector3(0.1, 0.9 if sz < 0.0 else 0.7, 0.1), BARK)
			s.rod(Vector3(0, 1.0, -d * 0.5 + 0.1), Vector3(0, 0.74, 0.3), 0.07, _snowy(THATCH.darkened(0.15), snow), HFPartBatch.Shape.BOX)
			s.box(Vector3(0, 0.84, -0.3), Vector3(w - 0.2, 0.06, 1.1), _snowy(THATCH.darkened(0.15), snow))
			for i in 4:
				s.rod(Vector3(-w * 0.5 + 0.25, 0.1, 0.36 + i * 0.17), Vector3(w * 0.5 - 0.7, 0.1, 0.36 + i * 0.17), 0.17, TIMBER if i % 2 == 0 else BARK_LIGHT, CYL)
			for i in 3:
				s.rod(Vector3(-w * 0.5 + 0.25, 0.26, 0.44 + i * 0.17), Vector3(w * 0.5 - 0.7, 0.26, 0.44 + i * 0.17), 0.17, TIMBER_LIGHT if i % 2 == 0 else TIMBER, CYL)
			s.cyl(Vector3(w * 0.5 - 0.35, 0, 0.6), 0.16, 0.2, BARK)
			s.rod(Vector3(w * 0.5 - 0.35, 0.2, 0.6), Vector3(w * 0.5 - 0.15, 0.5, 0.5), 0.035, TIMBER_LIGHT)
			s.box(Vector3(w * 0.5 - 0.16, 0.44, 0.5), Vector3(0.12, 0.1, 0.03), STONE_LIGHT)
		"mine":
			s.box(Vector3(0, 0, -0.2), Vector3(0.7, 0.03, 0.7), Color("#17150f"))
			for sx: float in [-1.0, 1.0]:
				s.rod(Vector3(sx * 0.62, 0, -0.75), Vector3(sx * 0.28, 1.7, -0.2), 0.1, BARK)
				s.rod(Vector3(sx * 0.62, 0, 0.35), Vector3(sx * 0.28, 1.7, -0.2), 0.1, BARK)
				s.rod(Vector3(sx * 0.5, 0.75, -0.55), Vector3(sx * 0.5, 0.75, 0.15), 0.07, BARK_LIGHT)
			s.rod(Vector3(-0.36, 1.7, -0.2), Vector3(0.36, 1.7, -0.2), 0.1, BARK_LIGHT)
			s.rod(Vector3(-0.08, 1.5, -0.2), Vector3(0.08, 1.5, -0.2), 0.42, STONE_DARK, CYL)
			s.rod(Vector3(0, 1.3, -0.2), Vector3(0, 0.05, -0.2), 0.02, Color("#2a2a2a"))
			s.prism(Vector3(0, 1.78, -0.2), Vector3(0.7, 0.22, 0.9), _snowy(SLATE, snow), PI * 0.5)
			s.box(Vector3(0.45, 0.08, 0.62), Vector3(0.46, 0.24, 0.3), Color("#5d5a52"))
			s.rod(Vector3(0.2, 0.08, 0.62), Vector3(0.7, 0.08, 0.62), 0.14, Color("#2a2a2a"), CYL)
			s.ball(Vector3(0.45, 0.36, 0.62), Vector3(0.36, 0.16, 0.24), STONE)
			s.ball(Vector3(-0.6, 0.12, 0.6), Vector3(0.5, 0.3, 0.44), STONE)
			s.ball(Vector3(-0.38, 0.08, 0.78), Vector3(0.28, 0.2, 0.26), STONE_LIGHT)
		"research_desk":
			s.box(Vector3.ZERO, Vector3(w - 0.3, 0.08, d - 0.3), PLANK.darkened(0.1))
			s.prism(Vector3(0, 0.08, -0.12), Vector3(w - 0.4, 1.15, d - 0.7), _snowy(CANVAS, snow, 0.4))
			s.box(Vector3(0, 0.08, 0.2), Vector3(0.4, 0.75, 0.03), DOOR)
			s.box(Vector3(0.3, 0.08, d * 0.5 - 0.34), Vector3(0.55, 0.28, 0.3), TIMBER_LIGHT)
			s.box(Vector3(0.22, 0.36, d * 0.5 - 0.34), Vector3(0.2, 0.03, 0.16), Color("#e8e0d0"), 0.3)
			_lantern(s, Vector3(0.48, 0.36, d * 0.5 - 0.34), dark)
		"wall":
			for sx: float in [-1.0, 1.0]:
				for sz: float in [-1.0, 1.0]:
					var p := Vector3(sx * 0.25, 0, sz * 0.25)
					var h := 0.8 + 0.08 * rand(int(b.get("id", 0)), int(sx + sz * 2.0), 3)
					s.cyl(p, 0.24, h, TIMBER if sx * sz > 0.0 else TIMBER.darkened(0.1))
					s.cone(p + Vector3(0, h, 0), 0.24, 0.24, _snowy(TIMBER_LIGHT, snow, 0.8))
		"gate":
			var yaw := 0.0 if gate_along_x else PI * 0.5
			var across := Basis(Vector3.UP, yaw)
			for side: float in [-1.0, 1.0]:
				var p: Vector3 = across * Vector3(side * 0.42, 0, 0)
				s.box(p, Vector3(0.16, 1.05, 0.16), BARK)
			s.box(Vector3(0, 0.95, 0), Vector3(1.0, 0.12, 0.2), BARK_LIGHT, yaw)
			s.box(Vector3(0, 0.05, 0), Vector3(0.68, 0.8, 0.07), PLANK, yaw)
			s.box(Vector3(0, 0.3, 0), Vector3(0.7, 0.07, 0.1), STONE_DARK, yaw)
			s.box(Vector3(0, 0.62, 0), Vector3(0.7, 0.07, 0.1), STONE_DARK, yaw)
		"watchtower":
			for sx: float in [-1.0, 1.0]:
				for sz: float in [-1.0, 1.0]:
					s.rod(Vector3(sx * 0.4, 0, sz * 0.4), Vector3(sx * 0.3, 1.8, sz * 0.3), 0.09, BARK)
					s.box(Vector3(sx * 0.38, 1.88, sz * 0.38), Vector3(0.06, 0.6, 0.06), BARK)
			s.rod(Vector3(-0.4, 0.1, 0.4), Vector3(0.33, 1.2, 0.33), 0.05, BARK_LIGHT)
			s.rod(Vector3(0.4, 0.1, -0.4), Vector3(0.33, 1.2, 0.33), 0.05, BARK_LIGHT)
			s.box(Vector3(0, 1.8, 0), Vector3(0.92, 0.08, 0.92), PLANK)
			for side: float in [-1.0, 1.0]:
				s.box(Vector3(side * 0.43, 1.88, 0), Vector3(0.05, 0.28, 0.9), PLANK.darkened(0.12))
				s.box(Vector3(0, 1.88, side * 0.43), Vector3(0.9, 0.28, 0.05), PLANK.darkened(0.12))
			s.prism(Vector3(0, 2.48, 0), Vector3(1.1, 0.42, 1.1), _snowy(MOSS_ROOF, snow))
			_lantern(s, Vector3(0, 2.2, 0), dark)
		"campfire":
			for i in 8:
				var a := TAU * float(i) / 8.0
				s.ball(Vector3(cos(a) * 0.3, 0.05, sin(a) * 0.3), Vector3(0.17, 0.12, 0.15), STONE if i % 2 == 0 else STONE_LIGHT, a)
			s.rod(Vector3(-0.2, 0.05, -0.1), Vector3(0.2, 0.16, 0.12), 0.08, BARK, CYL)
			s.rod(Vector3(-0.2, 0.05, 0.14), Vector3(0.2, 0.16, -0.12), 0.08, BARK_LIGHT, CYL)
			s.rod(Vector3(0.02, 0.05, -0.22), Vector3(-0.03, 0.2, 0.2), 0.07, BARK, CYL)
		_:
			_house(s, w, d, 0.8, 0.6, TIMBER, _snowy(MOSS_ROOF, snow), dark, snow)

static func _house(s: HFPartSink, w: float, d: float, wall_h: float, roof_h: float, wall: Color, roof: Color, dark: bool, snow: float) -> void:
	var bw := w - 0.24
	var bd := d - 0.24
	s.box(Vector3.ZERO, Vector3(bw + 0.1, 0.08, bd + 0.1), _snowy(STONE_DARK, snow, 0.3))
	s.box(Vector3(0, 0.08, 0), Vector3(bw, wall_h, bd), wall)
	var post := wall.darkened(0.28)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			s.box(Vector3(sx * bw * 0.5, 0.08, sz * bd * 0.5), Vector3(0.1, wall_h, 0.1), post)
	s.box(Vector3(0, 0.08 + wall_h * 0.45, 0), Vector3(bw + 0.03, 0.06, bd + 0.03), post)
	var over := 0.2
	var top := 0.08 + wall_h
	if w >= d:
		s.prism(Vector3(0, top, 0), Vector3(bd + over * 2.0, roof_h, bw + over * 2.0), roof, PI * 0.5)
		s.rod(Vector3(-bw * 0.5 - over, top + roof_h, 0), Vector3(bw * 0.5 + over, top + roof_h, 0), 0.07, roof.darkened(0.3))
	else:
		s.prism(Vector3(0, top, 0), Vector3(bw + over * 2.0, roof_h, bd + over * 2.0), roof, 0.0)
		s.rod(Vector3(0, top + roof_h, -bd * 0.5 - over), Vector3(0, top + roof_h, bd * 0.5 + over), 0.07, roof.darkened(0.3))
	s.box(Vector3(bw * 0.18, 0.08, bd * 0.5 + 0.01), Vector3(0.3, wall_h * 0.68, 0.05), DOOR)
	_window(s, Vector3(-bw * 0.22, 0.08 + wall_h * 0.5, bd * 0.5 + 0.02), false, dark)
	_window(s, Vector3(bw * 0.5 + 0.02, 0.08 + wall_h * 0.5, 0.0), true, dark)

static func _window(s: HFPartSink, at: Vector3, on_x_wall: bool, dark: bool) -> void:
	var frame := Vector3(0.05, 0.3, 0.32) if on_x_wall else Vector3(0.32, 0.3, 0.05)
	var pane := Vector3(0.06, 0.22, 0.24) if on_x_wall else Vector3(0.24, 0.22, 0.06)
	s.box(at - Vector3(0, 0.15, 0), frame, DOOR)
	if dark:
		s.glow_box(at - Vector3(0, 0.11, 0), pane, WARM_GLOW)
	else:
		s.box(at - Vector3(0, 0.11, 0), pane, GLASS)

static func _chimney(s: HFPartSink, base: Vector3, height: float, width: float = 0.24) -> void:
	s.box(base, Vector3(width, height, width), STONE)
	s.box(base + Vector3(0, height, 0), Vector3(width + 0.06, 0.07, width + 0.06), STONE_LIGHT)

static func _lantern(s: HFPartSink, at: Vector3, dark: bool) -> void:
	s.box(at, Vector3(0.09, 0.03, 0.09), DOOR)
	if dark:
		s.glow_box(at + Vector3(0, 0.03, 0), Vector3(0.07, 0.11, 0.07), WARM_GLOW)
	else:
		s.box(at + Vector3(0, 0.03, 0), Vector3(0.07, 0.11, 0.07), Color("#c9a85a"))
	s.box(at + Vector3(0, 0.14, 0), Vector3(0.1, 0.03, 0.1), DOOR)

static func _farm(s: HFPartSink, w: float, d: float, b: Dictionary, snow: float) -> void:
	s.box(Vector3.ZERO, Vector3(w - 0.14, 0.05, d - 0.14), _snowy(SOIL_A, snow, 0.5))
	var rows := 5
	for i in rows:
		var z := -d * 0.5 + 0.3 + (d - 0.6) * float(i) / float(rows - 1)
		s.box(Vector3(0, 0.05, z), Vector3(w - 0.34, 0.05, 0.13), _snowy(SOIL_B, snow, 0.5))
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			s.box(Vector3(sx * (w * 0.5 - 0.07), 0, sz * (d * 0.5 - 0.07)), Vector3(0.08, 0.34, 0.08), BARK)
	var h := 0.24
	s.rod(Vector3(-w * 0.5 + 0.07, h, -d * 0.5 + 0.07), Vector3(w * 0.5 - 0.07, h, -d * 0.5 + 0.07), 0.04, BARK_LIGHT)
	s.rod(Vector3(-w * 0.5 + 0.07, h, -d * 0.5 + 0.07), Vector3(-w * 0.5 + 0.07, h, d * 0.5 - 0.07), 0.04, BARK_LIGHT)
	if not bool(b.get("built", false)) or not bool(b.get("planted", false)):
		return
	var growth := clampf(float(b.get("growth", 0.0)) / 100.0, 0.0, 1.0)
	var id := int(b.get("id", 0))
	if str(b.get("crop", "grain")) == "grain":
		var stalk := Color("#6f8a44").lerp(WHEAT.darkened(0.12), growth)
		for i in rows:
			var z := -d * 0.5 + 0.3 + (d - 0.6) * float(i) / float(rows - 1)
			for j in 7:
				var x := -w * 0.5 + 0.28 + (w - 0.56) * float(j) / 6.0 + (rand(id + i, j, 4) - 0.5) * 0.08
				var height := (0.1 + 0.4 * growth) * (0.85 + 0.3 * rand(id + i, j, 5))
				s.cyl(Vector3(x, 0.1, z), 0.02, height, stalk)
				if growth > 0.55:
					s.ball(Vector3(x, 0.1 + height + 0.04, z), Vector3(0.07, 0.14, 0.07), WHEAT)
	else:
		for i in 3:
			for j in 3:
				var p := Vector3(-w * 0.5 + 0.4 + (w - 0.8) * float(j) / 2.0, 0.1, -d * 0.5 + 0.4 + (d - 0.8) * float(i) / 2.0)
				var leaf_size := 0.14 + 0.3 * growth
				s.ball(p + Vector3(0, leaf_size * 0.18, 0), Vector3(leaf_size, leaf_size * 0.4, leaf_size), LEAF)
				if growth > 0.35:
					var size := 0.1 + 0.22 * growth
					s.ball(p + Vector3(0.12, size * 0.4, 0.08), Vector3(size, size * 0.8, size), PUMPKIN.lerp(LEAF, clampf(1.6 - growth * 2.0, 0.0, 1.0)))

## Flames for campfires and burning buildings. `t` animates the flicker.
static func flames(s: HFPartSink, at: Vector3, size: float, t: float) -> void:
	var f := sin(t * 9.0) * 0.5 + 0.5
	var g := sin(t * 13.0 + 1.7) * 0.5 + 0.5
	s.glow_cone(at, 0.19 * size, (0.42 + 0.12 * f) * size, EMBER)
	s.glow_cone(at + Vector3(0.05 * size * (g - 0.5), 0.04 * size, 0.03 * size), 0.12 * size, (0.3 + 0.12 * g) * size, FLAME)
	s.glow_cone(at + Vector3(-0.07 * size, 0, 0.06 * size), 0.09 * size, (0.2 + 0.1 * g) * size, EMBER.lightened(0.15))
	s.glow_ball(at + Vector3(0, 0.05 * size, 0), Vector3(0.14, 0.1, 0.14) * size, Color("#fff0c2"))

## Soft puffs rising from `at`. Write these into a ghost (see-through) sink.
static func smoke(s: HFPartSink, at: Vector3, t: float, seed_value: int, dark: float) -> void:
	for i in 4:
		var phase := fposmod(t * 0.32 + float(i) * 0.25 + rand(seed_value, i, 7), 1.0)
		var size := 0.14 + 0.3 * phase
		var drift := Vector3(0.28 * phase * phase + 0.05 * sin(t + float(i)), 0.25 + 1.3 * phase, 0.12 * phase)
		var shade := lerpf(0.82, 0.3, dark)
		s.ball(at + drift, Vector3(size, size * 0.8, size), Color(shade, shade, shade * 0.98, 0.3 * (1.0 - phase)))

# -----------------------------------------------------------------------------
# Colonists, animals and loose piles
# -----------------------------------------------------------------------------

static func colonist(s: HFPartSink, index: int, phase: float, moving: bool, working: bool) -> void:
	var shirt := SHIRTS[index % SHIRTS.size()]
	var pants := PANTS[(index >> 1) % PANTS.size()]
	var skin := SKIN[(index * 3 + 1) % SKIN.size()]
	var hair := HAIR[(index * 5 + 2) % HAIR.size()]
	var swing := _swing(phase, moving)
	var bob := _bob(phase, moving)
	s.rod(Vector3(-0.065, 0.31 + bob, 0), Vector3(-0.065, 0.0, swing), 0.095, pants)
	s.rod(Vector3(0.065, 0.31 + bob, 0), Vector3(0.065, 0.0, -swing), 0.095, pants)
	s.box(Vector3(0, 0.28 + bob, 0), Vector3(0.27, 0.31, 0.17), shirt)
	s.box(Vector3(0, 0.28 + bob, 0), Vector3(0.28, 0.05, 0.18), pants.darkened(0.2))
	var sleeve := shirt.darkened(0.14)
	var left_hand := _hand(-1.0, phase, moving, working)
	var right_hand := _hand(1.0, phase, moving, working)
	s.rod(Vector3(-0.175, 0.57 + bob, 0), left_hand, 0.075, sleeve)
	s.rod(Vector3(0.175, 0.57 + bob, 0), right_hand, 0.075, sleeve)
	s.ball(left_hand, Vector3(0.07, 0.07, 0.07), skin)
	s.ball(right_hand, Vector3(0.07, 0.07, 0.07), skin)
	var head := Vector3(0, 0.71 + bob, 0)
	s.ball(head, Vector3(0.23, 0.23, 0.23), skin)
	match index % 4:
		3:
			s.cyl(head + Vector3(0, 0.07, 0), 0.19, 0.025, Color("#c9b074"))
			s.cyl(head + Vector3(0, 0.09, 0), 0.1, 0.08, Color("#b89c5e"))
		2:
			s.ball(head + Vector3(0, 0.04, -0.03), Vector3(0.26, 0.22, 0.26), hair)
			s.ball(head + Vector3(0, -0.06, -0.1), Vector3(0.18, 0.2, 0.12), hair)
		1:
			s.ball(head + Vector3(0, 0.06, -0.01), Vector3(0.24, 0.16, 0.24), shirt.darkened(0.3))
		_:
			s.ball(head + Vector3(0, 0.05, -0.02), Vector3(0.25, 0.19, 0.25), hair)

static func _bob(phase: float, moving: bool) -> float:
	return absf(sin(phase)) * 0.025 if moving else 0.0

static func _swing(phase: float, moving: bool) -> float:
	return sin(phase) * 0.11 if moving else 0.0

## Where a hand is: `side` is -1 for the left and 1 for the right.
static func _hand(side: float, phase: float, moving: bool, working: bool) -> Vector3:
	var bob := _bob(phase, moving)
	if not working:
		return Vector3(side * 0.185, 0.3 + bob, side * _swing(phase, moving))
	if side > 0.0:
		return Vector3(0.13, 0.5 + 0.1 * sin(phase * 2.2) + bob, 0.2)
	return Vector3(-0.13, 0.4 + bob, 0.16)

## What a colonist's class has them wear and carry, over the plain figure.
static func class_gear(s: HFPartSink, class_id: String, phase: float, moving: bool, working: bool) -> void:
	var left := _hand(-1.0, phase, moving, working)
	var right := _hand(1.0, phase, moving, working)
	var body := Vector3(0, _bob(phase, moving), 0)
	var head := body + Vector3(0, 0.71, 0)
	match class_id:
		"warrior":
			s.rod(right + Vector3(0, -0.06, -0.02), right + Vector3(0, 0.06, 0.02), 0.035, LEATHER)
			s.box(right + Vector3(0, 0.05, 0.02), Vector3(0.13, 0.03, 0.04), STONE_DARK)
			s.rod(right + Vector3(0, 0.07, 0.02), right + Vector3(0, 0.44, 0.13), 0.045, STEEL)
			s.box(left + Vector3(-0.06, -0.12, 0.02), Vector3(0.04, 0.3, 0.26), Color("#8a3f2e"))
			s.box(left + Vector3(-0.085, -0.02, 0.02), Vector3(0.03, 0.1, 0.1), STEEL)
			s.cyl(head + Vector3(0, 0.05, 0), 0.135, 0.07, STEEL)
			s.cone(head + Vector3(0, 0.12, 0), 0.13, 0.08, STEEL)
		"ranger":
			var grip := left + Vector3(-0.03, 0, 0.05)
			s.rod(grip, grip + Vector3(0, 0.27, -0.09), 0.035, TIMBER_LIGHT)
			s.rod(grip, grip + Vector3(0, -0.27, -0.09), 0.035, TIMBER_LIGHT)
			s.rod(grip + Vector3(0, 0.27, -0.09), grip + Vector3(0, -0.27, -0.09), 0.012, CANVAS)
			s.rod(body + Vector3(-0.07, 0.3, -0.12), body + Vector3(0.09, 0.6, -0.12), 0.085, LEATHER)
			for i in 3:
				s.box(body + Vector3(0.07 + 0.03 * float(i), 0.6, -0.12), Vector3(0.02, 0.09, 0.02), Color("#d8d2c0"))
			s.cone(head + Vector3(0, 0.02, -0.02), 0.165, 0.2, Color("#4f6b3a"))
		"artisan":
			s.box(body + Vector3(0, 0.2, 0.095), Vector3(0.21, 0.34, 0.025), LEATHER)
			s.box(body + Vector3(0, 0.33, 0.112), Vector3(0.12, 0.07, 0.02), LEATHER.darkened(0.25))
			s.rod(right + Vector3(0, -0.08, 0), right + Vector3(0, 0.2, 0.05), 0.035, TIMBER_LIGHT)
			s.box(right + Vector3(0, 0.18, 0.05), Vector3(0.08, 0.08, 0.17), STONE_DARK)
		"mage":
			var staff := right + Vector3(0.03, 0, 0.03)
			s.rod(staff + Vector3(0, -0.28, 0), staff + Vector3(0, 0.46, 0), 0.035, BARK_LIGHT)
			s.glow_ball(staff + Vector3(0, 0.51, 0), Vector3(0.11, 0.11, 0.11), Color("#c9a8ff"))
			s.box(body + Vector3(0, 0.12, 0), Vector3(0.29, 0.3, 0.2), Color("#4b3a78"))
			s.cyl(head + Vector3(0, 0.07, 0), 0.21, 0.025, Color("#4b3a78"))
			s.cone(head + Vector3(0, 0.09, 0), 0.13, 0.32, Color("#5b4790"))
		"healer":
			s.box(body + Vector3(0, 0.14, 0), Vector3(0.29, 0.42, 0.19), Color("#dcd6c0"))
			s.box(body + Vector3(0, 0.33, 0.1), Vector3(0.06, 0.13, 0.015), Color("#7fae6a"))
			s.ball(head + Vector3(0, 0.05, -0.03), Vector3(0.27, 0.24, 0.27), Color("#e6e0cc"))
			s.box(body + Vector3(0.17, 0.2, 0), Vector3(0.08, 0.13, 0.15), LEATHER)
		"druid":
			for side: float in [-1.0, 1.0]:
				var root := head + Vector3(side * 0.07, 0.1, 0)
				var fork := root + Vector3(side * 0.08, 0.12, 0)
				s.rod(root, fork, 0.03, Color("#cbb892"))
				s.rod(fork, fork + Vector3(side * 0.07, 0.08, 0.02), 0.025, Color("#cbb892"))
				s.rod(fork, fork + Vector3(-side * 0.02, 0.11, 0), 0.025, Color("#cbb892"))
			s.box(body + Vector3(0, 0.4, -0.02), Vector3(0.36, 0.2, 0.23), Color("#4a6b3a"))
			var staff := right + Vector3(0.03, 0, 0.03)
			s.rod(staff + Vector3(0, -0.28, 0), staff + Vector3(0, 0.4, 0), 0.04, BARK)
			s.ball(staff + Vector3(0, 0.44, 0), Vector3(0.15, 0.13, 0.15), Color("#6fae5a"))

static func animal(s: HFPartSink, key: String, phase: float, moving: bool) -> void:
	match key:
		"wolf_grey":
			_canine(s, Color("#8a8f92"), 1.0, phase, moving)
		"wolf_black":
			_canine(s, Color("#34363b"), 1.08, phase, moving)
		"fox":
			_canine(s, Color("#c8642e"), 0.68, phase, moving, Color("#f0e8d8"))
		"bear":
			_legs(s, 0.5, 0.36, 0.26, 0.16, Color("#4a3426"), phase, moving)
			s.ball(Vector3(0, 0.5, -0.05), Vector3(0.52, 0.5, 0.82), Color("#5a4030"))
			s.ball(Vector3(0, 0.56, 0.4), Vector3(0.34, 0.32, 0.34), Color("#5a4030"))
			s.box(Vector3(0, 0.46, 0.54), Vector3(0.16, 0.12, 0.14), Color("#7a5a40"))
			s.ball(Vector3(-0.13, 0.72, 0.36), Vector3(0.1, 0.1, 0.08), Color("#4a3426"))
			s.ball(Vector3(0.13, 0.72, 0.36), Vector3(0.1, 0.1, 0.08), Color("#4a3426"))
		"boar":
			_legs(s, 0.36, 0.24, 0.18, 0.1, Color("#3a2c24"), phase, moving)
			s.ball(Vector3(0, 0.34, -0.02), Vector3(0.36, 0.36, 0.62), Color("#4d3d33"))
			s.box(Vector3(0, 0.24, 0.28), Vector3(0.2, 0.2, 0.2), Color("#4d3d33"))
			s.box(Vector3(0, 0.24, 0.46), Vector3(0.11, 0.1, 0.08), Color("#8a6a5a"))
			s.cone(Vector3(-0.09, 0.26, 0.42), 0.025, 0.1, Color("#e8e0d0"))
			s.cone(Vector3(0.09, 0.26, 0.42), 0.025, 0.1, Color("#e8e0d0"))
			s.rod(Vector3(0, 0.52, -0.25), Vector3(0, 0.5, 0.2), 0.06, Color("#2a201a"))
		"deer_stag":
			_deer(s, Color("#9a6b43"), phase, moving, true)
		"deer_doe":
			_deer(s, Color("#a8794e"), phase, moving, false)
		"rabbit":
			var hop := absf(sin(phase)) * 0.08 if moving else 0.0
			s.ball(Vector3(0, 0.12 + hop, 0), Vector3(0.18, 0.18, 0.26), Color("#b9a68c"))
			s.ball(Vector3(0, 0.2 + hop, 0.13), Vector3(0.13, 0.13, 0.13), Color("#b9a68c"))
			s.box(Vector3(-0.035, 0.25 + hop, 0.11), Vector3(0.03, 0.14, 0.03), Color("#a8947a"))
			s.box(Vector3(0.035, 0.25 + hop, 0.11), Vector3(0.03, 0.14, 0.03), Color("#a8947a"))
			s.ball(Vector3(0, 0.13 + hop, -0.14), Vector3(0.07, 0.07, 0.07), Color("#f0e8d8"))
		"turkey":
			_legs(s, 0.1, 0.1, 0.16, 0.03, Color("#a8744a"), phase, moving)
			s.ball(Vector3(0, 0.28, 0), Vector3(0.26, 0.26, 0.32), Color("#5a3d2e"))
			s.ball(Vector3(0, 0.36, -0.17), Vector3(0.36, 0.34, 0.06), Color("#7a4a32"))
			s.rod(Vector3(0, 0.34, 0.12), Vector3(0, 0.5, 0.2), 0.05, Color("#5a3d2e"))
			s.ball(Vector3(0, 0.53, 0.21), Vector3(0.09, 0.09, 0.09), Color("#b0504a"))
		"owl":
			var flap := sin(phase * 1.5) * 0.08
			s.ball(Vector3(0, 0.62, 0), Vector3(0.2, 0.28, 0.18), Color("#8a7355"))
			s.ball(Vector3(0, 0.78, 0.02), Vector3(0.19, 0.16, 0.17), Color("#9a8363"))
			s.rod(Vector3(-0.09, 0.66, 0), Vector3(-0.3, 0.64 + flap, -0.04), 0.08, Color("#6f5a42"))
			s.rod(Vector3(0.09, 0.66, 0), Vector3(0.3, 0.64 + flap, -0.04), 0.08, Color("#6f5a42"))
			s.glow_ball(Vector3(-0.045, 0.8, 0.09), Vector3(0.04, 0.04, 0.03), Color("#f2d060"))
			s.glow_ball(Vector3(0.045, 0.8, 0.09), Vector3(0.04, 0.04, 0.03), Color("#f2d060"))
		_:
			_canine(s, Color("#8a7a6a"), 0.8, phase, moving)

## Four legs under a body `length` long and `width` wide.
static func _legs(s: HFPartSink, length: float, width: float, leg: float, thickness: float, color: Color, phase: float, moving: bool) -> void:
	var swing := sin(phase) * leg * 0.45 if moving else 0.0
	var i := 0
	for sz: float in [-1.0, 1.0]:
		for sx: float in [-1.0, 1.0]:
			var direction := 1.0 if i == 0 or i == 3 else -1.0
			var hip := Vector3(sx * width * 0.36, leg, sz * length * 0.36)
			s.rod(hip, Vector3(hip.x, 0.0, hip.z + swing * direction), thickness, color)
			i += 1

static func _canine(s: HFPartSink, color: Color, k: float, phase: float, moving: bool, tail_tip: Color = Color(0, 0, 0, 0)) -> void:
	var dark := color.darkened(0.22)
	_legs(s, 0.56 * k, 0.24 * k, 0.26 * k, 0.07 * k, dark, phase, moving)
	s.box(Vector3(0, 0.25 * k, 0), Vector3(0.22 * k, 0.22 * k, 0.6 * k), color)
	s.box(Vector3(0, 0.36 * k, 0.28 * k), Vector3(0.2 * k, 0.2 * k, 0.2 * k), color)
	s.box(Vector3(0, 0.38 * k, 0.46 * k), Vector3(0.1 * k, 0.1 * k, 0.14 * k), dark)
	s.cone(Vector3(-0.07 * k, 0.55 * k, 0.3 * k), 0.045 * k, 0.11 * k, dark)
	s.cone(Vector3(0.07 * k, 0.55 * k, 0.3 * k), 0.045 * k, 0.11 * k, dark)
	var wag := sin(phase * 0.5) * 0.06 * k
	var tail_end := Vector3(wag, 0.3 * k, -0.62 * k)
	s.rod(Vector3(0, 0.42 * k, -0.28 * k), tail_end, 0.08 * k, color)
	if tail_tip.a > 0.0:
		s.ball(tail_end, Vector3(0.11, 0.11, 0.11) * k, tail_tip)

static func _deer(s: HFPartSink, color: Color, phase: float, moving: bool, antlers: bool) -> void:
	_legs(s, 0.6, 0.22, 0.42, 0.055, color.darkened(0.2), phase, moving)
	s.box(Vector3(0, 0.42, 0), Vector3(0.22, 0.24, 0.62), color)
	s.rod(Vector3(0, 0.6, 0.26), Vector3(0, 0.88, 0.4), 0.11, color)
	s.box(Vector3(0, 0.84, 0.4), Vector3(0.13, 0.13, 0.22), color.lightened(0.05))
	s.ball(Vector3(0, 0.56, -0.33), Vector3(0.1, 0.1, 0.08), Color("#f0e8d8"))
	if antlers:
		var bone := Color("#d9cdb0")
		for side: float in [-1.0, 1.0]:
			s.rod(Vector3(side * 0.05, 0.97, 0.38), Vector3(side * 0.2, 1.22, 0.32), 0.03, bone)
			s.rod(Vector3(side * 0.14, 1.12, 0.35), Vector3(side * 0.26, 1.16, 0.46), 0.025, bone)
			s.rod(Vector3(side * 0.2, 1.22, 0.32), Vector3(side * 0.16, 1.34, 0.24), 0.025, bone)
	else:
		s.cone(Vector3(-0.07, 0.97, 0.36), 0.035, 0.1, color.darkened(0.15))
		s.cone(Vector3(0.07, 0.97, 0.36), 0.035, 0.1, color.darkened(0.15))

static func pile(s: HFPartSink, resource: String, qty: int) -> void:
	var color: Color = RESOURCE_COLORS.get(resource, STONE)
	var layers := clampi(1 + qty / 12, 1, 3)
	match resource:
		"wood":
			for i in layers + 1:
				s.rod(Vector3(-0.2, 0.07, -0.1 + i * 0.13), Vector3(0.2, 0.07, -0.1 + i * 0.13), 0.13, color if i % 2 == 0 else BARK_LIGHT, CYL)
			if layers > 1:
				s.rod(Vector3(-0.2, 0.19, 0.0), Vector3(0.2, 0.19, 0.0), 0.13, TIMBER_LIGHT, CYL)
		"stone", "ore", "coal", "clay":
			s.box(Vector3(-0.08, 0, 0), Vector3(0.22, 0.16, 0.2), color, 0.3)
			s.box(Vector3(0.12, 0, 0.08), Vector3(0.18, 0.13, 0.16), color.lightened(0.1), -0.4)
			if layers > 1:
				s.box(Vector3(0.0, 0.15, 0.03), Vector3(0.17, 0.13, 0.15), color.darkened(0.08), 0.9)
			if resource == "ore":
				s.box(Vector3(-0.08, 0.16, 0), Vector3(0.08, 0.04, 0.08), RUST, 0.3)
		"pumpkin":
			s.ball(Vector3(0, 0.11, 0), Vector3(0.26, 0.21, 0.26), color)
			s.cyl(Vector3(0, 0.2, 0), 0.02, 0.05, LEAF)
			if layers > 1:
				s.ball(Vector3(0.2, 0.08, 0.1), Vector3(0.19, 0.16, 0.19), color.darkened(0.08))
		"berries", "herbs", "fish", "meat", "meal", "bread":
			s.cyl(Vector3.ZERO, 0.17, 0.12, TIMBER_LIGHT)
			s.cyl(Vector3(0, 0.12, 0), 0.15, 0.03, color)
			s.ball(Vector3(0.04, 0.17, 0.02), Vector3(0.14, 0.09, 0.14), color.lightened(0.1))
		"grain":
			s.ball(Vector3(0, 0.14, 0), Vector3(0.28, 0.3, 0.24), color)
			s.ball(Vector3(0, 0.3, 0), Vector3(0.1, 0.08, 0.1), color.darkened(0.2))
		_:
			s.box(Vector3.ZERO, Vector3(0.28, 0.22, 0.28), PLANK, 0.2)
			s.box(Vector3(0, 0.22, 0), Vector3(0.22, 0.04, 0.22), color, 0.2)
