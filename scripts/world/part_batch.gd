class_name HFPartBatch
extends Node3D
## Draws many flat-shaded primitive parts in a handful of draw calls.
##
## Every model in the world is a small set of coloured boxes, cylinders, cones,
## balls and roof prisms. Each shape is one MultiMesh, so a whole forest costs
## the same number of draw calls as a single tree.

enum Shape { BOX, CYL, CONE, BALL, PRISM }
enum Mode { LIT, GLOW, GHOST }

const SHAPE_COUNT := 5
const MIN_CAPACITY := 32

static var _meshes: Array[Mesh] = []

var material: StandardMaterial3D
var cast_shadows: bool = true
var _instances: Array[MultiMeshInstance3D] = []
var _xforms: Array = []
var _colors: Array = []

func _init(mode: int = Mode.LIT, shadows: bool = true) -> void:
	cast_shadows = shadows
	material = StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 1.0
	material.metallic_specular = 0.0
	if mode == Mode.GLOW:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	elif mode == Mode.GHOST:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		# See-through parts still hide each other, so a ghost reads as one shape.
		material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
	for i in SHAPE_COUNT:
		_instances.append(null)
		_xforms.append([])
		_colors.append([])

## Starts a new frame of parts. Call add() for each part, then commit().
func begin() -> void:
	for i in SHAPE_COUNT:
		_xforms[i].clear()
		_colors[i].clear()

func add(shape: int, xform: Transform3D, color: Color) -> void:
	_xforms[shape].append(xform)
	_colors[shape].append(color)

func part_count() -> int:
	var total := 0
	for i in SHAPE_COUNT:
		total += _xforms[i].size()
	return total

func commit() -> void:
	for shape in SHAPE_COUNT:
		var count: int = _xforms[shape].size()
		var instance := _instances[shape]
		if instance == null:
			if count == 0:
				continue
			instance = _make_instance(shape)
		var multimesh := instance.multimesh
		if multimesh.instance_count < count:
			var capacity := MIN_CAPACITY
			while capacity < count:
				capacity *= 2
			multimesh.instance_count = capacity
		var xforms: Array = _xforms[shape]
		var colors: Array = _colors[shape]
		for i in count:
			multimesh.set_instance_transform(i, xforms[i])
			multimesh.set_instance_color(i, colors[i])
		multimesh.visible_instance_count = count
		instance.visible = count > 0

func _make_instance(shape: int) -> MultiMeshInstance3D:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _mesh_for(shape)
	# Parts move every frame; a fixed box avoids recomputing bounds each time.
	multimesh.custom_aabb = AABB(Vector3(-16.0, -6.0, -16.0), Vector3(160.0, 40.0, 160.0))
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = multimesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	_instances[shape] = instance
	return instance

static func _mesh_for(shape: int) -> Mesh:
	if _meshes.is_empty():
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.5
		cyl.bottom_radius = 0.5
		cyl.height = 1.0
		cyl.radial_segments = 8
		cyl.rings = 1
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = 0.5
		cone.height = 1.0
		cone.radial_segments = 7
		cone.rings = 1
		var ball := SphereMesh.new()
		ball.radius = 0.5
		ball.height = 1.0
		ball.radial_segments = 8
		ball.rings = 4
		var prism := PrismMesh.new()
		prism.size = Vector3.ONE
		_meshes = [box, _faceted(cyl), _faceted(cone), _faceted(ball), prism]
	return _meshes[shape]

## Rebuilds a mesh with one normal per face, for a crisp low-poly look.
static func _faceted(source: PrimitiveMesh) -> ArrayMesh:
	var arrays := source.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var out_verts := PackedVector3Array()
	var out_normals := PackedVector3Array()
	for i in range(0, indices.size(), 3):
		var a := verts[indices[i]]
		var b := verts[indices[i + 1]]
		var c := verts[indices[i + 2]]
		var normal := (c - a).cross(b - a)
		if normal.length_squared() < 0.0000001:
			continue
		normal = normal.normalized()
		var smooth := normals[indices[i]] + normals[indices[i + 1]] + normals[indices[i + 2]]
		if normal.dot(smooth) < 0.0:
			normal = -normal
		out_verts.append_array(PackedVector3Array([a, b, c]))
		out_normals.append_array(PackedVector3Array([normal, normal, normal]))
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = out_verts
	out[Mesh.ARRAY_NORMAL] = out_normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	return mesh
