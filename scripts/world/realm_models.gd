class_name HFRealmModels
extends RefCounted
## Models for what the wider world brings to the colony: the dock, boats,
## traders with their mules, and raiders. Everything faces +Z.

const HULL := Color("#6b4a2e")
const HULL_LIGHT := Color("#8f6a42")
const SAIL := Color("#d9cfb4")
const STEEL := Color("#b9c0bd")
const LEATHER := Color("#5f4530")
## Length and width of each hull, in tiles.
const HULLS := {"rowboat": Vector2(1.05, 0.42), "sloop": Vector2(1.55, 0.5), "cog": Vector2(1.9, 0.68)}

## A shed on the bank with a jetty reaching out over the water.
static func dock(s: HFPartSink, w: float, d: float, dark: bool, snow: float) -> void:
	var plank := HFModels._snowy(HFModels.PLANK, snow, 0.6)
	var far := d * 0.5 + 1.5
	s.box(Vector3(0, 0, 0), Vector3(w - 0.1, 0.08, d - 0.1), plank.darkened(0.1))
	s.box(Vector3(0, 0.02, far * 0.5 + 0.2), Vector3(0.5, 0.07, far - 0.4), plank)
	for i in 5:
		s.box(Vector3(0, 0.09, 0.5 + float(i) * (far - 0.6) / 4.0), Vector3(0.5, 0.012, 0.05), plank.darkened(0.3))
	for z: float in [d * 0.5 + 0.35, far - 0.06]:
		for x: float in [-0.27, 0.27]:
			s.box(Vector3(x, -0.6, z), Vector3(0.1, 0.95, 0.1), HFModels.BARK)
			s.cyl(Vector3(x, 0.24, z), 0.075, 0.05, SAIL)
	# The shed, open towards the water.
	for x: float in [-w * 0.5 + 0.2, w * 0.5 - 0.2]:
		for z: float in [-d * 0.5 + 0.2, 0.15]:
			s.box(Vector3(x, 0.08, z), Vector3(0.1, 0.72, 0.1), HFModels.BARK)
	s.box(Vector3(0, 0.08, -d * 0.5 + 0.18), Vector3(w - 0.4, 0.62, 0.07), HFModels.TIMBER)
	s.prism(Vector3(0, 0.8, -0.24), Vector3(w - 0.06, 0.42, d - 0.72), HFModels._snowy(HFModels.THATCH, snow))
	# Goods waiting for a boat.
	s.box(Vector3(-w * 0.5 + 0.42, 0.08, -0.32), Vector3(0.32, 0.28, 0.32), HFModels.TIMBER_LIGHT, 0.2)
	s.box(Vector3(-w * 0.5 + 0.4, 0.36, -0.34), Vector3(0.24, 0.2, 0.24), HULL_LIGHT, -0.3)
	s.cyl(Vector3(w * 0.5 - 0.42, 0.08, -0.3), 0.15, 0.34, HULL_LIGHT)
	s.cyl(Vector3(w * 0.5 - 0.42, 0.2, -0.3), 0.158, 0.04, HFModels.STONE_DARK)
	s.cyl(Vector3(w * 0.5 - 0.36, 0.08, 0.42), 0.13, 0.06, SAIL.darkened(0.2))
	s.cyl(Vector3(w * 0.5 - 0.36, 0.12, 0.42), 0.09, 0.05, SAIL.darkened(0.28))
	# A lantern at the far end, to bring boats home.
	s.box(Vector3(0.27, 0.3, far - 0.06), Vector3(0.05, 0.5, 0.05), HFModels.BARK)
	s.box(Vector3(0.27, 0.92, far - 0.06), Vector3(0.16, 0.04, 0.16), HFModels.BARK)
	if dark:
		s.glow_box(Vector3(0.27, 0.8, far - 0.06), Vector3(0.11, 0.12, 0.11), Color("#ffc46a"))
	else:
		s.box(Vector3(0.27, 0.8, far - 0.06), Vector3(0.11, 0.12, 0.11), Color("#c9b68a"))

## `flag` is the owner's colour. A boat under way has its sail up.
static func boat(s: HFPartSink, key: String, flag: Color, sailing: bool, laden: bool) -> void:
	var size: Vector2 = HULLS.get(key, HULLS["sloop"])
	var l := size.x
	var w := size.y
	var tall := 0.2 if key == "rowboat" else (0.26 if key == "sloop" else 0.34)
	s.box(Vector3(0, 0, 0), Vector3(w * 0.86, tall * 0.55, l * 0.66), HULL.darkened(0.18))
	s.box(Vector3(0, 0, l * 0.31), Vector3(w * 0.62, tall * 0.98, w * 0.62), HULL, PI * 0.25)
	for x: float in [-1.0, 1.0]:
		s.box(Vector3(x * w * 0.44, tall * 0.1, -l * 0.03), Vector3(0.06, tall * 0.9, l * 0.68), HULL)
		s.box(Vector3(x * w * 0.44, tall * 0.94, -l * 0.03), Vector3(0.075, 0.035, l * 0.7), HULL_LIGHT)
	s.box(Vector3(0, tall * 0.1, -l * 0.37), Vector3(w * 0.92, tall * 1.1, 0.06), HULL_LIGHT)
	s.rod(Vector3(0, tall * 0.7, l * 0.42), Vector3(0, tall + 0.14, l * 0.52), 0.06, HULL_LIGHT)
	if key == "rowboat":
		for z: float in [-0.16, 0.14]:
			s.box(Vector3(0, tall * 0.72, z), Vector3(w * 0.84, 0.03, 0.1), HULL_LIGHT)
		for x: float in [-1.0, 1.0]:
			var reach := Vector3(x * w * 1.25, 0.0, -0.12) if sailing else Vector3(x * w * 0.3, tall + 0.04, -0.42)
			s.rod(Vector3(x * w * 0.46, tall + 0.03, 0.02) if sailing else Vector3(x * w * 0.26, tall + 0.04, 0.34), reach, 0.035, SAIL.darkened(0.25))
		s.box(Vector3(0, tall, -l * 0.37), Vector3(0.02, 0.2, 0.02), HFModels.BARK)
		s.box(Vector3(0.0, tall + 0.12, -l * 0.37 - 0.07), Vector3(0.015, 0.08, 0.13), flag)
	else:
		var mast := 1.15 if key == "sloop" else 1.4
		s.box(Vector3(0, tall * 0.5, 0), Vector3(w * 0.8, 0.04, l * 0.62), HULL_LIGHT.darkened(0.08))
		s.box(Vector3(0, tall * 0.5, 0.06), Vector3(0.06, mast, 0.06), HFModels.BARK_LIGHT)
		s.box(Vector3(0, tall * 0.5 + mast, -0.06), Vector3(0.015, 0.1, 0.24), flag)
		if key == "sloop":
			if sailing:
				s.prism(Vector3(0.0, tall + 0.2, -0.2), Vector3(0.92, mast - 0.32, 0.03), SAIL, PI * 0.5)
				s.box(Vector3(0.0, tall + 0.2, -0.2), Vector3(0.035, 0.12, 0.86), flag)
			else:
				s.rod(Vector3(0, tall + 0.3, 0.1), Vector3(0, tall + 0.26, -0.62), 0.1, SAIL.darkened(0.08))
			s.rod(Vector3(0, tall + 0.2, 0.1), Vector3(0, tall + 0.18, -0.66), 0.04, HFModels.BARK_LIGHT)
		else:
			var yard := tall + mast - 0.22
			s.box(Vector3(0, yard, 0.12), Vector3(0.95, 0.05, 0.05), HFModels.BARK_LIGHT)
			if sailing:
				s.box(Vector3(0, yard - 0.74, 0.14), Vector3(0.86, 0.74, 0.04), SAIL)
				s.box(Vector3(0, yard - 0.48, 0.165), Vector3(0.86, 0.2, 0.02), flag)
			else:
				s.box(Vector3(0, yard - 0.1, 0.12), Vector3(0.88, 0.12, 0.12), SAIL.darkened(0.08))
			# The small castle at the stern.
			s.box(Vector3(0, tall, -l * 0.3), Vector3(w * 0.94, 0.16, l * 0.18), HULL)
			s.box(Vector3(0, tall + 0.16, -l * 0.3), Vector3(w * 1.0, 0.04, l * 0.2), HULL_LIGHT)
	if laden and key != "rowboat":
		s.box(Vector3(-w * 0.18, tall * 0.55, 0.3), Vector3(0.2, 0.2, 0.2), HFModels.TIMBER_LIGHT, 0.2)
		s.box(Vector3(w * 0.18, tall * 0.55, 0.24), Vector3(0.17, 0.16, 0.17), HFModels.CANVAS, -0.2)
		s.cyl(Vector3(0, tall * 0.55, -0.24), 0.1, 0.22, HULL_LIGHT)

## A trader in the owner's colours, with a pack and a broad hat.
static func trader(s: HFPartSink, index: int, coat: Color, phase: float, moving: bool) -> void:
	HFModels.colonist(s, index, phase, moving, false)
	var bob := absf(sin(phase)) * 0.025 if moving else 0.0
	s.box(Vector3(0, 0.2 + bob, -0.01), Vector3(0.3, 0.36, 0.2), coat)
	s.box(Vector3(0, 0.3 + bob, 0), Vector3(0.31, 0.05, 0.21), LEATHER)
	s.box(Vector3(0, 0.3 + bob, -0.17), Vector3(0.24, 0.3, 0.14), LEATHER)
	s.rod(Vector3(-0.15, 0.63 + bob, -0.17), Vector3(0.15, 0.63 + bob, -0.17), 0.09, SAIL)
	s.cyl(Vector3(0, 0.79 + bob, 0), 0.2, 0.025, LEATHER.lightened(0.1))
	s.cyl(Vector3(0, 0.81 + bob, 0), 0.11, 0.08, LEATHER)

## The mule that carries a caravan's goods.
static func mule(s: HFPartSink, cloth: Color, phase: float, moving: bool) -> void:
	var coat := Color("#7d6a55")
	HFModels._legs(s, 0.62, 0.28, 0.36, 0.08, coat.darkened(0.25), phase, moving)
	s.box(Vector3(0, 0.35, 0), Vector3(0.27, 0.28, 0.68), coat)
	s.rod(Vector3(0, 0.56, 0.28), Vector3(0, 0.82, 0.46), 0.14, coat)
	s.box(Vector3(0, 0.76, 0.5), Vector3(0.15, 0.15, 0.26), coat.lightened(0.05))
	s.box(Vector3(0, 0.75, 0.63), Vector3(0.12, 0.11, 0.08), Color("#cfc2ac"))
	for x: float in [-1.0, 1.0]:
		s.cone(Vector3(x * 0.05, 0.9, 0.42), 0.035, 0.17, coat.darkened(0.2))
		s.box(Vector3(x * 0.22, 0.34, -0.04), Vector3(0.18, 0.26, 0.38), HFModels.TIMBER_LIGHT)
		s.box(Vector3(x * 0.22, 0.6, -0.04), Vector3(0.16, 0.05, 0.34), SAIL)
	s.rod(Vector3(0, 0.6, -0.32), Vector3(0, 0.34, -0.42), 0.04, coat.darkened(0.4))
	s.box(Vector3(0, 0.63, -0.04), Vector3(0.3, 0.04, 0.42), cloth)
	s.rod(Vector3(-0.14, 0.72, -0.04), Vector3(0.14, 0.72, -0.04), 0.14, cloth.darkened(0.15))

## Goods laid out beside the traders once they have stopped.
static func wares(s: HFPartSink, cloth: Color) -> void:
	s.box(Vector3.ZERO, Vector3(0.86, 0.025, 0.6), cloth)
	s.box(Vector3.ZERO, Vector3(0.74, 0.03, 0.48), cloth.lightened(0.18))
	s.box(Vector3(-0.24, 0.03, -0.08), Vector3(0.2, 0.18, 0.2), HFModels.TIMBER_LIGHT, 0.2)
	s.cyl(Vector3(0.05, 0.03, -0.1), 0.09, 0.18, HULL_LIGHT)
	s.ball(Vector3(0.26, 0.09, 0.0), Vector3(0.16, 0.14, 0.16), SAIL)
	s.box(Vector3(-0.02, 0.03, 0.14), Vector3(0.2, 0.05, 0.07), STEEL, 0.5)

## A raider: hooded, in the colours of whoever sent them, axe in hand.
static func raider(s: HFPartSink, index: int, colors: Color, phase: float, moving: bool, fighting: bool, laden: bool) -> void:
	HFModels.colonist(s, index, phase, moving, fighting)
	var bob := absf(sin(phase)) * 0.025 if moving else 0.0
	var swing := sin(phase) * 0.11 if moving else 0.0
	var hide := Color("#3c332c")
	s.box(Vector3(0, 0.2 + bob, 0), Vector3(0.3, 0.38, 0.2), hide)
	s.rod(Vector3(-0.13, 0.58 + bob, 0.1), Vector3(0.12, 0.3 + bob, 0.11), 0.07, colors)
	s.box(Vector3(0, 0.52 + bob, -0.02), Vector3(0.38, 0.1, 0.24), Color("#6d5d4b"))
	s.ball(Vector3(0, 0.75 + bob, -0.03), Vector3(0.28, 0.27, 0.28), colors.darkened(0.35))
	s.cone(Vector3(0, 0.82 + bob, -0.05), 0.12, 0.16, colors.darkened(0.35))
	s.box(Vector3(0, 0.63 + bob, 0.085), Vector3(0.18, 0.08, 0.06), hide)
	var grip := Vector3(0.13, 0.5 + 0.1 * sin(phase * 2.2) + bob, 0.2) if fighting else Vector3(0.185, 0.3 + bob, swing)
	s.rod(grip + Vector3(0, -0.1, -0.03), grip + Vector3(0, 0.3, 0.09), 0.035, HFModels.BARK_LIGHT)
	s.box(grip + Vector3(0, 0.17, 0.12), Vector3(0.035, 0.15, 0.13), STEEL)
	var off := Vector3(-0.13, 0.4 + bob, 0.16) if fighting else Vector3(-0.185, 0.3 + bob, -swing)
	s.box(off + Vector3(-0.05, -0.12, 0.03), Vector3(0.045, 0.28, 0.26), colors)
	s.box(off + Vector3(-0.075, -0.03, 0.03), Vector3(0.03, 0.09, 0.09), STEEL)
	if laden:
		s.ball(Vector3(0.04, 0.5 + bob, -0.2), Vector3(0.28, 0.32, 0.24), HFModels.CANVAS.darkened(0.1))
