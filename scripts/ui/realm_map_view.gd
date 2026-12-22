class_name HFRealmMapView
extends Control

# The wider world drawn as a small pixel map: land, rivers, settlements in their
# faction's color, and whoever is on the road or the water right now.

signal picked(settlement_id: int)

const DOTS := 4
const SCALE := 3
const CELL := float(DOTS * SCALE)
const HOME := -1

const SEA_DEEP := Color("#1d3a4a")
const SEA := Color("#2a5264")
const SHALLOWS := Color("#4a7f8a")
const GROUND := {
	HFRealmMap.PLAINS: Color("#7d9150"), HFRealmMap.FOREST: Color("#4d6b3c"), HFRealmMap.MARSH: Color("#66785a"),
	HFRealmMap.HILLS: Color("#8d8455"), HFRealmMap.MOUNTAIN: Color("#7a766c"), HFRealmMap.SNOW: Color("#d9dfdc"),
}

var realm: HFRealm
var chosen: int = HOME
var hovered: int = -2
var _land: ImageTexture
var _drawn_for: String = ""

func _init() -> void:
	custom_minimum_size = Vector2(HFRealmDefs.MAP_W, HFRealmDefs.MAP_H) * CELL
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	clip_contents = true
	mouse_exited.connect(func():
		hovered = -2
		tooltip_text = ""
		queue_redraw())

func show_realm(shown: HFRealm) -> void:
	realm = shown
	var land := realm.map.encode()
	if land != _drawn_for:
		_drawn_for = land
		_land = ImageTexture.create_from_image(paint(realm.map))
	queue_redraw()

# One small image, four dots to a cell, scaled up without smoothing.
static func paint(map: HFRealmMap) -> Image:
	var image := Image.create(map.w * DOTS, map.h * DOTS, false, Image.FORMAT_RGB8)
	for y in range(map.h):
		for x in range(map.w):
			var cell := Vector2i(x, y)
			var kind := map.at(cell)
			var near_land := false
			if kind == HFRealmMap.SEA:
				for side in HFRealmMap.SIDES:
					near_land = near_land or (map.inside(cell + side) and not map.is_water(cell + side))
			for dy in range(DOTS):
				for dx in range(DOTS):
					image.set_pixel(x * DOTS + dx, y * DOTS + dy, _dot(kind, near_land, x * DOTS + dx, y * DOTS + dy, dx, dy))
	return image

static func _dot(kind: String, near_land: bool, px: int, py: int, dx: int, dy: int) -> Color:
	var speck := HFModels.rand(px, py, 71)
	match kind:
		HFRealmMap.SEA:
			if near_land:
				return SHALLOWS.lerp(SEA, speck * 0.6)
			return SEA.lightened(0.08) if speck > 0.97 else SEA.lerp(SEA_DEEP, 0.35 + speck * 0.3)
		HFRealmMap.RIVER:
			return SHALLOWS.lerp(SEA, speck * 0.4)
	var ground: Color = GROUND.get(kind, GROUND[HFRealmMap.PLAINS])
	var tint := ground.lightened((speck - 0.5) * 0.12) if speck > 0.5 else ground.darkened((0.5 - speck) * 0.12)
	match kind:
		HFRealmMap.FOREST:
			if (dx + dy * 2) % 3 == 0:
				return tint.darkened(0.28)
		HFRealmMap.MARSH:
			if dy == 2 and speck > 0.35:
				return SHALLOWS.darkened(0.1)
		HFRealmMap.HILLS:
			if dy == 1 and (dx == 1 or dx == 2):
				return tint.lightened(0.18)
			if dy == 2 and dx == 3:
				return tint.darkened(0.2)
		HFRealmMap.MOUNTAIN:
			if dy == 0 and dx == 1:
				return Color("#e4e6e0")
			if dy <= 2 and dx <= 1:
				return tint.lightened(0.16)
			if dx == 3:
				return tint.darkened(0.28)
	return tint

func center_of(cell: Vector2) -> Vector2:
	return (cell + Vector2(0.5, 0.5)) * CELL

func settlement_at(point: Vector2) -> int:
	var best := -2
	var near := 13.0
	if center_of(Vector2(realm.map.home)).distance_to(point) < near:
		near = center_of(Vector2(realm.map.home)).distance_to(point)
		best = HOME
	for s in realm.settlements:
		var gap := center_of(Vector2(s["cell"])).distance_to(point)
		if gap < near:
			near = gap
			best = int(s["id"])
	return best

func _gui_input(event: InputEvent) -> void:
	if realm == null:
		return
	if event is InputEventMouseMotion:
		var over := settlement_at(event.position)
		if over != hovered:
			hovered = over
			queue_redraw()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var hit := settlement_at(event.position)
		if hit != -2:
			chosen = hit
			picked.emit(hit)
			queue_redraw()
		accept_event()

func _draw() -> void:
	if realm == null or _land == null:
		return
	draw_texture_rect(_land, Rect2(Vector2.ZERO, custom_minimum_size), false)
	for party in realm.parties:
		_draw_route(party)
	for war in realm.wars:
		_draw_war(war)
	for s in realm.settlements:
		_draw_settlement(s)
	_draw_home()
	for party in realm.parties:
		_draw_party(party)
	_draw_names()

func _party_color(party: Dictionary) -> Color:
	return HFUI.AMBER_LIGHT if int(party["faction"]) == HFRealm.COLONY else realm.color_of(realm.faction(int(party["faction"])))

# Only the ways that matter to the colony are marked: its own boats, and trouble.
func _draw_route(party: Dictionary) -> void:
	if not str(party["kind"]) in ["voyage", "homeward", "raid"]:
		return
	var color := Color(HFUI.RED if str(party["kind"]) == "raid" else HFUI.AMBER_LIGHT, 0.7)
	var path: Array = party["path"]
	for i in range(int(float(party["at"])), path.size()):
		if i % 2 == 0:
			draw_rect(Rect2(center_of(Vector2(path[i])) - Vector2(1.5, 1.5), Vector2(3, 3)), color)

func _draw_war(war: String) -> void:
	var a := realm.seat(realm.faction(int(war.get_slice(":", 0))))
	var b := realm.seat(realm.faction(int(war.get_slice(":", 1))))
	if a.is_empty() or b.is_empty():
		return
	draw_dashed_line(center_of(Vector2(a["cell"])), center_of(Vector2(b["cell"])), Color(HFUI.RED, 0.65), 2.0, 6.0)

func _square(at: Vector2, half: float, fill: Color, edge: Color) -> void:
	draw_rect(Rect2(at - Vector2(half + 2.0, half + 2.0), Vector2.ONE * (half + 2.0) * 2.0), edge)
	draw_rect(Rect2(at - Vector2(half, half), Vector2.ONE * half * 2.0), fill)

func _draw_settlement(s: Dictionary) -> void:
	var at := center_of(Vector2(s["cell"]))
	var picked_now := int(s["id"]) == chosen or int(s["id"]) == hovered
	var fill := realm.color_of(realm.faction(int(s["faction"])))
	_square(at, 6.0 if bool(s["capital"]) else 4.0, fill, HFUI.PARCHMENT if picked_now else HFUI.INK)
	if bool(s["capital"]):
		draw_rect(Rect2(at - Vector2(2, 2), Vector2(4, 4)), HFUI.PARCHMENT)

func _draw_home() -> void:
	var at := center_of(Vector2(realm.map.home))
	_square(at, 7.0, HFUI.AMBER, HFUI.PARCHMENT if chosen == HOME or hovered == HOME else HFUI.INK)
	draw_colored_polygon(PackedVector2Array([at + Vector2(-5, 1), at + Vector2(0, -5), at + Vector2(5, 1)]), HFUI.INK)
	draw_rect(Rect2(at + Vector2(-3, 1), Vector2(6, 4)), HFUI.INK)

func _draw_party(party: Dictionary) -> void:
	var at := center_of(realm.party_cell(party))
	var color := _party_color(party)
	if bool(party["water"]):
		draw_colored_polygon(PackedVector2Array([at + Vector2(-6, 1), at + Vector2(6, 1), at + Vector2(3, 5), at + Vector2(-3, 5)]), HFUI.INK)
		draw_colored_polygon(PackedVector2Array([at + Vector2(-1, 0), at + Vector2(-1, -7), at + Vector2(5, 0)]), color)
		return
	var edge := HFUI.RED if str(party["kind"]) in ["raid", "war", "demand"] else HFUI.INK
	draw_colored_polygon(PackedVector2Array([at + Vector2(0, -6), at + Vector2(6, 0), at + Vector2(0, 6), at + Vector2(-6, 0)]), edge)
	draw_colored_polygon(PackedVector2Array([at + Vector2(0, -3.5), at + Vector2(3.5, 0), at + Vector2(0, 3.5), at + Vector2(-3.5, 0)]), color)

func _draw_names() -> void:
	# The bundled font is fetched at build time, so a bare checkout may lack it.
	var font: Font = HFUI.medium_font() if HFUI.medium_font() != null else ThemeDB.fallback_font
	var taken: Array[Rect2] = []
	var named: Array = [{"cell": realm.map.home, "name": "Hearthfall", "must": true}]
	for s in realm.settlements:
		if int(s["id"]) == chosen or int(s["id"]) == hovered:
			named.push_front({"cell": s["cell"], "name": s["name"], "must": true})
		elif bool(s["capital"]):
			named.append({"cell": s["cell"], "name": s["name"], "must": false})
	for entry in named:
		var text := str(entry["name"])
		var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
		var at := center_of(Vector2(entry["cell"])) + Vector2(-size.x * 0.5, 22.0)
		at.x = clampf(at.x, 3.0, custom_minimum_size.x - size.x - 3.0)
		if at.y > custom_minimum_size.y - 3.0:
			at.y -= 34.0
		var box := Rect2(at + Vector2(-3, -11), Vector2(size.x + 6, 14))
		if not bool(entry["must"]) and taken.any(func(other): return other.intersects(box)):
			continue
		taken.append(box)
		draw_rect(box, Color(HFUI.INK, 0.72))
		draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, HFUI.PARCHMENT)
