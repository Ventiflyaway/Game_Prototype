extends Node3D
## All geometry/materials are local Godot primitives. No generated sprite/video.

@export var body_color := Color("b8e9ac")
@export var flap_hz := 3.5
var phase := 0.0
var wing_left: Node3D
var wing_right: Node3D
var visual: Node3D
var eyes: Array[Node3D] = []
var walk := Vector3.ZERO
var look_impulse := Vector2.ZERO
var unit_sphere: SphereMesh


func _ready() -> void:
	unit_sphere = SphereMesh.new()
	unit_sphere.radius = 0.5
	unit_sphere.height = 1.0
	unit_sphere.radial_segments = 48
	unit_sphere.rings = 24
	visual = Node3D.new()
	visual.name = "FloatingBody"
	add_child(visual)
	var mint := _material(body_color)
	var feet := _material(Color("72c7a5"))
	var cream := _material(Color("fff9e6"))
	var white := _material(Color("ffffff"), true)
	var dark := _material(Color("173f38"), true)
	var blush := _material(Color("f0b7ae"), true)
	var outline := _material(Color("38725b"), true)
	outline.cull_mode = BaseMaterial3D.CULL_FRONT
	_sphere(visual, Vector3.ZERO, Vector3.ONE * 0.602, outline)
	_sphere(visual, Vector3.ZERO, Vector3.ONE * 0.58, mint)
	for side in [-1.0, 1.0]:
		_sphere(visual, Vector3(side * 0.262, -0.105, 0.035), Vector3(0.13, 0.15, 0.14), mint)
		var foot := _sphere(visual, Vector3(side * 0.105, -0.273, 0.07), Vector3(0.19, 0.115, 0.23), feet)
		foot.rotation.z = side * -0.18
		var eye := _face_anchor(side * 0.09, 0.055)
		eyes.append(eye)
		_sphere(eye, Vector3.ZERO, Vector3(0.062, 0.115, 0.025), dark)
		_sphere(eye, Vector3(-0.009, 0.024, 0.014), Vector3(0.021, 0.032, 0.009), white)
		_sphere(eye, Vector3(0.005, -0.022, 0.015), Vector3(0.018, 0.022, 0.007), _material(Color("69a7a1"), true))
		_sphere(_face_anchor(side * 0.172, -0.035), Vector3.ZERO, Vector3(0.082, 0.035, 0.013), blush)
		var wing := _wing(side, cream)
		if side < 0: wing_left = wing
		else: wing_right = wing
	# A small U-shaped smile made from a curved tube, fitted to the sphere surface.
	for i in range(14):
		var a := _smile_point(i / 14.0)
		var b := _smile_point((i + 1) / 14.0)
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.005
		mesh.bottom_radius = 0.005
		mesh.height = a.distance_to(b)
		mesh.radial_segments = 8
		var segment := MeshInstance3D.new()
		segment.mesh = mesh
		segment.material_override = dark
		segment.position = (a + b) * 0.5
		segment.quaternion = Quaternion(Vector3.UP, (b - a).normalized())
		visual.add_child(segment)
	for t in [0.0, 1.0]: _sphere(visual, _smile_point(t), Vector3.ONE * 0.01, dark)


func _material(tint: Color, unshaded: bool = false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	material.roughness = 0.9
	material.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
	material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	if unshaded: material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material


func _sphere(parent: Node3D, location: Vector3, dimensions: Vector3, material: Material) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.mesh = unit_sphere
	mesh.material_override = material
	mesh.position = location
	mesh.scale = dimensions
	parent.add_child(mesh)
	return mesh


func _face_anchor(x: float, y: float) -> Node3D:
	var anchor := Node3D.new()
	var z := sqrt(0.29 * 0.29 - x * x - y * y)
	anchor.position = Vector3(x, y, z) * 1.014
	anchor.rotation = Vector3(-atan2(y, z), atan2(x, z), 0)
	visual.add_child(anchor)
	return anchor


func _smile_point(t: float) -> Vector3:
	var x := lerpf(-0.048, 0.048, t)
	var y := -0.055 - 0.032 * sin(t * PI)
	return Vector3(x, y, sqrt(0.29 * 0.29 - x * x - y * y) + 0.008)


func _wing(side: float, material: Material) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = "LeftWing" if side < 0 else "RightWing"
	pivot.position = Vector3(side * 0.25, 0.06, -0.065)
	visual.add_child(pivot)
	_sphere(pivot, Vector3(side * 0.09, 0.02, 0), Vector3(0.24, 0.14, 0.055), material)
	for i in range(3):
		var feather := _sphere(pivot, Vector3(side * (0.13 + i * 0.045), 0.105 - i * 0.055, 0.005), Vector3(0.22, 0.085, 0.05), material)
		feather.rotation.z = side * (0.62 - i * 0.32)
	return pivot


func set_walk(value: Vector3) -> void:
	walk = value.limit_length(1.0)


func nudge_look(pixels: Vector2) -> void:
	look_impulse = (look_impulse + pixels * 0.0005).clamp(Vector2(-0.04, -0.04), Vector2(0.04, 0.04))


func _process(delta: float) -> void:
	phase += delta
	var flap := sin(phase * TAU * flap_hz)
	wing_left.rotation = Vector3(0, -0.3 * cos(phase * TAU * flap_hz), -(0.25 + 0.65 * flap))
	wing_right.rotation = Vector3(0, 0.3 * cos(phase * TAU * flap_hz), 0.25 + 0.65 * flap)
	var hover := 0.025 * sin(phase * TAU * 0.8)
	visual.position = Vector3(-walk.x * 0.01 - look_impulse.x, hover + walk.z * 0.008 + look_impulse.y, 0)
	visual.rotation = Vector3(0.12 + walk.z * 0.04, -0.18 - walk.x * 0.08, 0.035 * sin(phase * 2.1) - walk.x * 0.05)
	look_impulse = look_impulse.lerp(Vector2.ZERO, 1.0 - exp(-delta * 7.0))
	# Short, occasional blinks, without a texture/animation asset.
	var blink_time := fmod(phase, 4.6)
	var openness := 1.0
	if blink_time > 4.42: openness = maxf(0.08, absf(blink_time - 4.51) / 0.09)
	for eye in eyes: eye.scale.y = openness
