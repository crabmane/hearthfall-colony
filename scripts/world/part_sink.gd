class_name HFPartSink
extends RefCounted
## Places model parts, written in a model's own space, into part batches.
##
## Models face +Z and stand on the ground at their origin. place() says where
## the next model goes; tint recolours or fades everything that follows.

var lit: HFPartBatch
var glow: HFPartBatch
var xf := Transform3D.IDENTITY
var tint := Color.WHITE

func _init(lit_batch: HFPartBatch, glow_batch: HFPartBatch = null) -> void:
	lit = lit_batch
	glow = glow_batch if glow_batch != null else lit_batch

func place(origin: Vector3, yaw: float = 0.0, scale: float = 1.0) -> void:
	xf = Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3.ONE * scale), origin)

## A box standing on `base` (the centre of its bottom face).
func box(base: Vector3, size: Vector3, color: Color, yaw: float = 0.0) -> void:
	_emit(lit, HFPartBatch.Shape.BOX, base, size, color, yaw)

func cyl(base: Vector3, radius: float, height: float, color: Color) -> void:
	_emit(lit, HFPartBatch.Shape.CYL, base, Vector3(radius * 2.0, height, radius * 2.0), color, 0.0)

func cone(base: Vector3, radius: float, height: float, color: Color) -> void:
	_emit(lit, HFPartBatch.Shape.CONE, base, Vector3(radius * 2.0, height, radius * 2.0), color, 0.0)

## A ball centred on `center`; `size` is its full width, height and depth.
func ball(center: Vector3, size: Vector3, color: Color, yaw: float = 0.0) -> void:
	_emit(lit, HFPartBatch.Shape.BALL, center - Vector3(0.0, size.y * 0.5, 0.0), size, color, yaw)

## A triangular roof standing on `base`. The ridge runs along Z before `yaw`.
func prism(base: Vector3, size: Vector3, color: Color, yaw: float = 0.0) -> void:
	_emit(lit, HFPartBatch.Shape.PRISM, base, size, color, yaw)

## A straight bar from `a` to `b`: limbs, logs, beams and rails.
func rod(a: Vector3, b: Vector3, thickness: float, color: Color, shape: int = HFPartBatch.Shape.BOX) -> void:
	_rod(lit, a, b, thickness, color, shape)

func glow_box(base: Vector3, size: Vector3, color: Color, yaw: float = 0.0) -> void:
	_emit(glow, HFPartBatch.Shape.BOX, base, size, color, yaw)

func glow_cone(base: Vector3, radius: float, height: float, color: Color) -> void:
	_emit(glow, HFPartBatch.Shape.CONE, base, Vector3(radius * 2.0, height, radius * 2.0), color, 0.0)

func glow_ball(center: Vector3, size: Vector3, color: Color) -> void:
	_emit(glow, HFPartBatch.Shape.BALL, center - Vector3(0.0, size.y * 0.5, 0.0), size, color, 0.0)

func glow_cyl(base: Vector3, radius: float, height: float, color: Color) -> void:
	_emit(glow, HFPartBatch.Shape.CYL, base, Vector3(radius * 2.0, height, radius * 2.0), color, 0.0)

func _emit(batch: HFPartBatch, shape: int, base: Vector3, size: Vector3, color: Color, yaw: float) -> void:
	var local := Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(size), base + Vector3(0.0, size.y * 0.5, 0.0))
	batch.add(shape, xf * local, color * tint)

func _rod(batch: HFPartBatch, a: Vector3, b: Vector3, thickness: float, color: Color, shape: int) -> void:
	var along := b - a
	var length := along.length()
	if length < 0.0001:
		return
	var y := along / length
	var x := y.cross(Vector3.FORWARD)
	if x.length_squared() < 0.0001:
		x = y.cross(Vector3.RIGHT)
	x = x.normalized()
	var z := x.cross(y)
	var basis := Basis(x * thickness, y * length, z * thickness)
	batch.add(shape, xf * Transform3D(basis, (a + b) * 0.5), color * tint)
