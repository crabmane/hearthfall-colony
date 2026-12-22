class_name HFWorldOverlay
extends Control
## Flat labels drawn over the 3D world: names, status marks, counts and bars.

const TEXT := Color("#f1e4c8")
const AMBER := Color("#efb35a")
const PANEL := Color(0.06, 0.09, 0.07, 0.92)
const LABEL_RANGE := 34.0
const SPEECH_WIDTH := 190.0
const SPEECH_SIZE := 11

var world: HearthfallWorld3D
var sim: ColonySim
var _font: Font

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func setup(game_world: HearthfallWorld3D, colony_sim: ColonySim) -> void:
	world = game_world
	sim = colony_sim

func _process(_delta: float) -> void:
	queue_redraw()

func _draw() -> void:
	if world == null or sim == null or sim.tiles.is_empty():
		return
	if _font == null:
		_font = HFUI.body_font()
		if _font == null:
			_font = ThemeDB.fallback_font
	var font := _font
	var near := world.camera_distance() < LABEL_RANGE
	if near:
		for pile in sim.piles:
			var tile: Vector2i = pile["tile"]
			var at := Vector3(tile.x + 0.5, 0.5, tile.y + 0.6)
			if world.is_in_view(at):
				_text(font, world.world_to_canvas(at), str(int(pile.get("qty", 0))), 10, TEXT)
	for b in sim.buildings:
		if bool(b.get("built", false)):
			continue
		var top := _above_building(b, 0.5)
		if world.is_in_view(top):
			_bar(world.world_to_canvas(top), 46.0, 4.0, _build_progress(int(b["id"])), AMBER)
	for c in sim.colonists:
		_draw_colonist(font, c, near)
	for animal in sim.animals:
		if not bool(animal.get("hostile", false)):
			continue
		var pos := Vector2(animal["pos"])
		var above := Vector3(pos.x, 1.05, pos.y)
		if world.is_in_view(above):
			var mark := world.world_to_canvas(above)
			draw_circle(mark, 7.0, Color(0.72, 0.22, 0.16, 0.86))
			_text(font, mark + Vector2(0, 4), "!", 11, Color("#fff0d0"))
	if near and sim.minds.awake():
		_draw_speech(font)
	if near:
		_draw_visitors(font)
	if world.selected_building_id != -1:
		var b := sim.get_building(world.selected_building_id)
		if not b.is_empty() and float(b.get("burning", 0.0)) > 0.0:
			var top := _above_building(b, 0.9)
			if world.is_in_view(top):
				_text(font, world.world_to_canvas(top), "BURNING", 11, Color("#e06955"))

## Who has come to trade, over their heads.
func _draw_visitors(font: Font) -> void:
	for v in sim.realm.visits:
		var pos := Vector2(v["pos"])
		var above := Vector3(pos.x, 2.1 if bool(v["water"]) else 1.25, pos.y)
		if world.is_in_view(above):
			var f := sim.realm.faction(int(v["faction"]))
			draw_string_outline(font, world.world_to_canvas(above) + Vector2(-80, 0), str(f["name"]), HORIZONTAL_ALIGNMENT_CENTER, 160, 11, 3, Color(0.04, 0.06, 0.05, 0.85))
			draw_string(font, world.world_to_canvas(above) + Vector2(-80, 0), str(f["name"]), HORIZONTAL_ALIGNMENT_CENTER, 160, 11, sim.realm.color_of(f).lightened(0.35))

func _draw_colonist(font: Font, c: Dictionary, near: bool) -> void:
	var pos := Vector2(c["pos"])
	var sleeping := str(c.get("state", "")) == "sleeping"
	var head := Vector3(pos.x, 0.55 if sleeping else 1.08, pos.y)
	if not world.is_in_view(head):
		return
	var mark := world.world_to_canvas(head)
	var needs: Dictionary = c.get("needs", {})
	var icon := ""
	var color := Color.WHITE
	if sleeping:
		icon = "z"
		color = Color("#a9c2d0")
	elif float(needs.get("hunger", 100.0)) < 25.0:
		icon = "!"
		color = Color("#e06955")
	elif float(c.get("illness", 0.0)) > 20.0 or float(c.get("injury", 0.0)) > 25.0:
		icon = "+"
		color = Color("#d98b9d")
	elif float(c.get("mood", 50.0)) < 28.0:
		icon = "…"
		color = Color("#b59ac8")
	elif near and int(c.get("job_id", -1)) != -1 and str(c.get("state", "")) in ["working", "moving"]:
		var job := sim.get_job(int(c["job_id"]))
		if not job.is_empty():
			draw_circle(mark + Vector2(0, -4), 3.0, HFUI.job_color(str(job.get("category", "haul"))))
	if not icon.is_empty():
		_text(font, mark, icon, 14, color)
	if int(c["id"]) != world.selected_colonist_id:
		return
	var plate := Rect2(mark.x - 66.0, mark.y - 40.0, 132.0, 22.0)
	draw_rect(plate, PANEL)
	draw_rect(plate, AMBER, false, 1.0)
	draw_string(font, plate.position + Vector2(0, 15), str(c["name"]), HORIZONTAL_ALIGNMENT_CENTER, plate.size.x, 11, TEXT)
	var feet := Vector3(pos.x, 0.0, pos.y)
	_bar(world.world_to_canvas(feet) + Vector2(0, 12), 58.0, 3.0, float(c.get("mood", 50.0)) / 100.0, HFUI.mood_color(float(c.get("mood", 50.0))))

## What colonists just decided and why, for a few seconds after they set off.
func _draw_speech(font: Font) -> void:
	var said: Array[Dictionary] = []
	for c in sim.colonists:
		var words := sim.minds.spoken(c)
		var pos := Vector2(c["pos"])
		var head := Vector3(pos.x, 1.08, pos.y)
		if words.is_empty() or not world.is_in_view(head):
			continue
		var size := font.get_multiline_string_size(words, HORIZONTAL_ALIGNMENT_CENTER, SPEECH_WIDTH, SPEECH_SIZE)
		# Clear of the name plate when this is the chosen colonist.
		var tip := world.world_to_canvas(head) - Vector2(0, 40.0 if int(c["id"]) == world.selected_colonist_id else 12.0)
		var box := Rect2(tip.x - size.x * 0.5 - 8.0, tip.y - size.y - 16.0, size.x + 16.0, size.y + 10.0)
		said.append({"words": words, "tip": tip, "box": _clear_of(box, said)})
	# Tails go under every box, so none runs through someone else's words.
	for one in said:
		var tip: Vector2 = one["tip"]
		var foot: float = (one["box"] as Rect2).end.y
		draw_colored_polygon(PackedVector2Array([Vector2(tip.x - 5.0, foot), Vector2(tip.x + 5.0, foot), tip]), PANEL)
	for one in said:
		var box: Rect2 = one["box"]
		draw_rect(box, PANEL)
		draw_rect(box, Color(TEXT, 0.35), false, 1.0)
		var start := Vector2(box.get_center().x - SPEECH_WIDTH * 0.5, box.position.y + 5.0 + font.get_ascent(SPEECH_SIZE))
		draw_multiline_string(font, start, str(one["words"]), HORIZONTAL_ALIGNMENT_CENTER, SPEECH_WIDTH, SPEECH_SIZE, -1, TEXT)

## The box, moved up until it covers nobody else's words.
func _clear_of(box: Rect2, said: Array[Dictionary]) -> Rect2:
	var moved := true
	while moved:
		moved = false
		for one in said:
			var other: Rect2 = one["box"]
			if box.grow(2.0).intersects(other):
				box.position.y = other.position.y - box.size.y - 4.0
				moved = true
	return box

func _above_building(b: Dictionary, lift: float) -> Vector3:
	var center := sim.building_center(b)
	return Vector3(center.x, HFModels.building_height(str(b["key"])) + lift, center.y)

func _build_progress(building_id: int) -> float:
	for job in sim.jobs:
		if int(job.get("building_id", -1)) == building_id and str(job.get("type", "")) == "build":
			return clampf(float(job.get("progress", 0.0)) / maxf(0.01, float(job.get("work_required", 1.0))), 0.0, 1.0)
	return 0.0

func _text(font: Font, at: Vector2, text: String, size: int, color: Color) -> void:
	draw_string_outline(font, at + Vector2(-40, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 80, size, 3, Color(0.04, 0.06, 0.05, 0.85))
	draw_string(font, at + Vector2(-40, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 80, size, color)

func _bar(center: Vector2, width: float, height: float, fraction: float, color: Color) -> void:
	var back := Rect2(center.x - width * 0.5, center.y - height * 0.5, width, height)
	draw_rect(back.grow(1.0), Color(0.06, 0.09, 0.07, 0.9))
	draw_rect(Rect2(back.position, Vector2(width * clampf(fraction, 0.0, 1.0), height)), color)
