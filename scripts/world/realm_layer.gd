class_name HFRealmLayer
extends RefCounted
## Draws the visitors the wider world sends: trading boats and caravans, and
## the colony's own boats at their berths.

const WATERLINE := -0.21
## How far a caravan's mule walks behind the trader.
const LEAD := 0.95

var _berths: Array[Vector2i] = []
var _berths_age: float = 99.0
var _berths_for: int = -2

func draw(world: HearthfallWorld3D, sim: ColonySim, sink: HFPartSink, delta: float) -> void:
	for v in sim.realm.visits:
		if bool(v["water"]):
			_draw_boat_visit(world, sim, sink, v, delta)
		else:
			_draw_caravan(world, sim, sink, v, delta)
	_draw_fleet(world, sim, sink, delta)

func _colors(sim: ColonySim, faction_id: int) -> Color:
	return sim.realm.color_of(sim.realm.faction(faction_id))

func _bob(world: HearthfallWorld3D, id: int) -> float:
	return WATERLINE + 0.018 * sin(world.anim_time * 1.4 + float(id))

func _draw_boat_visit(world: HearthfallWorld3D, sim: ColonySim, sink: HFPartSink, v: Dictionary, delta: float) -> void:
	var id := int(v["id"])
	var pos := Vector2(v["pos"])
	var motion := world._motion_for("v%d" % id, pos, delta)
	var trading := str(v["state"]) == "trading"
	if trading:
		motion["yaw"] = lerp_angle(float(motion["yaw"]), HFRealmShore.dock_yaw(sim), minf(1.0, delta * 2.0))
	var at := Vector3(pos.x, _bob(world, id), pos.y)
	var colors := _colors(sim, int(v["faction"]))
	sink.place(at, float(motion["yaw"]))
	HFRealmModels.boat(sink, "cog" if id % 2 == 0 else "sloop", colors, not trading, true)
	sink.place(at + Basis(Vector3.UP, float(motion["yaw"])) * Vector3(0.0, 0.16, -0.36), float(motion["yaw"]), 0.8)
	HFRealmModels.trader(sink, id, colors, world.anim_time * 2.0, false)

func _draw_caravan(world: HearthfallWorld3D, sim: ColonySim, sink: HFPartSink, v: Dictionary, delta: float) -> void:
	var id := int(v["id"])
	var pos := Vector2(v["pos"])
	var motion := world._motion_for("v%d" % id, pos, delta)
	var moving := float(motion["moving"]) > 0.0
	var phase := float(motion["phase"])
	var colors := _colors(sim, int(v["faction"]))
	sink.place(Vector3(pos.x, 0.0, pos.y), float(motion["yaw"]))
	HFRealmModels.trader(sink, id, colors, phase if moving else world.anim_time * 2.0, moving)
	# The mule is led on a slack rope: it follows, and never backs up.
	var behind: Vector2 = motion.get("mule", pos - Vector2(sin(float(motion["yaw"])), cos(float(motion["yaw"]))) * LEAD)
	if behind.distance_to(pos) > 3.0:
		behind = pos
	if behind.distance_to(pos) > LEAD:
		behind = pos + (behind - pos).normalized() * LEAD
	motion["mule"] = behind
	var tow := pos - behind
	sink.place(Vector3(behind.x, 0.0, behind.y), atan2(tow.x, tow.y) if tow.length() > 0.05 else float(motion["yaw"]))
	HFRealmModels.mule(sink, colors, phase * 0.8, moving)
	if str(v["state"]) == "trading":
		var side := Vector2(cos(float(motion["yaw"])), -sin(float(motion["yaw"]))) * 0.75
		sink.place(Vector3(pos.x + side.x, 0.0, pos.y + side.y), float(motion["yaw"]))
		HFRealmModels.wares(sink, colors)

func _draw_fleet(world: HearthfallWorld3D, sim: ColonySim, sink: HFPartSink, delta: float) -> void:
	if sim.realm.boats.is_empty():
		return
	for i in sim.realm.boats.size():
		var b: Dictionary = sim.realm.boats[i]
		if str(b["state"]) != "docked":
			continue
		var at := berth_point(sim, i, delta)
		if at == Vector2.INF:
			return
		sink.place(Vector3(at.x, _bob(world, int(b["id"])), at.y), HFRealmShore.dock_yaw(sim))
		HFRealmModels.boat(sink, str(b["key"]), HFUI.AMBER, false, false)

## Where one of the colony's boats lies. The search for berths is kept for a
## while, since the shore hardly ever changes.
func berth_point(sim: ColonySim, slot: int, delta: float = 0.0) -> Vector2:
	var home := HFRealmShore.dock(sim)
	var dock_id := -1 if home.is_empty() else int(home["id"])
	_berths_age += delta
	if dock_id != _berths_for or _berths_age > 5.0:
		_berths = HFRealmShore.berths(sim)
		_berths_for = dock_id
		_berths_age = 0.0
	if slot >= _berths.size():
		return Vector2.INF
	var yaw := HFRealmShore.dock_yaw(sim)
	return Vector2(_berths[slot]) + Vector2(0.5, 0.5) + Vector2(sin(yaw), cos(yaw)) * 0.3
