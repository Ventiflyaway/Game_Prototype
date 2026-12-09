extends Node3D
## All geometry/materials are local Godot primitives. No generated sprite/video.

@export var body_color := Color("c9eaa5")
@export var flap_hz := 2.7
var phase := 0.0
var wing_left: Node3D
var wing_right: Node3D
var visual: Node3D
var eyes: Array[Node3D] = []
var walk := Vector3.ZERO
var look_impulse := Vector2.ZERO
var unit_sphere: SphereMesh
var outline_material: StandardMaterial3D
var wing_rim_material: StandardMaterial3D
var outline_mesh: MeshInstance3D
var mouth_line: Node3D
var happy_mouth: MeshInstance3D
var expression := "quiet"


func _ready() -> void:
	unit_sphere = SphereMesh.new()
	unit_sphere.radius = 0.5
	unit_sphere.height = 1.0
	unit_sphere.radial_segments = 48
	unit_sphere.rings = 24
	visual = Node3D.new()
	visual.name = "FloatingBody"
	add_child(visual)
	var shader := Shader.new()
	shader.code = "shader_type spatial; render_mode unshaded; uniform vec4 top_color : source_color; uniform vec4 bottom_color : source_color; varying float height_mix; void vertex(){height_mix=clamp(VERTEX.y+0.5,0.0,1.0);} void fragment(){float shade=0.94+0.06*max(dot(normalize(NORMAL),normalize(vec3(-0.4,0.6,1.0))),0.0); ALBEDO=mix(bottom_color.rgb,top_color.rgb,height_mix)*shade;}"
	var mint := ShaderMaterial.new()
	mint.shader = shader
	mint.set_shader_parameter("top_color", body_color)
	mint.set_shader_parameter("bottom_color", Color("98c77f"))
	var feet := _material(Color("8cbd83"), true)
	var cream := _material(Color("f2ffe5"), true)
	cream.cull_mode = BaseMaterial3D.CULL_DISABLED
	var dark := _material(Color("41664f"), true)
	dark.cull_mode = BaseMaterial3D.CULL_DISABLED
	var blush := _material(Color("efb4a5"), true)
	outline_material = _material(Color("90ba83"), true)
	outline_material.cull_mode = BaseMaterial3D.CULL_FRONT
	wing_rim_material = _material(Color("aed6a0"), true)
	outline_mesh = _sphere(visual, Vector3.ZERO, Vector3.ONE * 0.594, outline_material)
	_sphere(visual, Vector3.ZERO, Vector3.ONE * 0.58, mint)
	for side in [-1.0, 1.0]:
		var foot := _sphere(visual, Vector3(side * 0.105, -0.267, -0.025), Vector3(0.18, 0.08, 0.15), feet)
		foot.rotation.z = side * -0.18
		var eye := _face_anchor(side * 0.10, 0.055)
		eyes.append(eye)
		var points := PackedVector3Array()
		for i in range(13):
			var t := i / 12.0
			var x := lerpf(-0.049, 0.049, t)
			points.append(Vector3(x, -0.024 * sin(t * PI), 0.009 - x * x / 0.58))
		_tube(eye, points, 0.0075, dark)
		_sphere(_face_anchor(side * 0.172, -0.035), Vector3.ZERO, Vector3(0.082, 0.035, 0.013), blush)
		var wing := _wing(side, cream)
		if side < 0: wing_left = wing
		else: wing_right = wing
	mouth_line = Node3D.new()
	visual.add_child(mouth_line)
	var smile := PackedVector3Array()
	for i in range(15): smile.append(_smile_point(i / 14.0))
	_tube(mouth_line, smile, 0.0055, dark)
	happy_mouth = _sphere(_face_anchor(0, -0.065), Vector3(0, -0.008, 0.008), Vector3(0.07, 0.05, 0.014), blush)
	happy_mouth.visible = false


func _tube(parent: Node3D, points: PackedVector3Array, radius: float, material: Material) -> void:
	for i in range(points.size() - 1):
		var a := points[i]
		var b := points[i + 1]
		var mesh := CylinderMesh.new()
		mesh.top_radius = radius
		mesh.bottom_radius = radius
		mesh.height = a.distance_to(b)
		mesh.radial_segments = 8
		var segment := MeshInstance3D.new()
		segment.mesh = mesh
		segment.material_override = material
		segment.position = (a + b) * 0.5
		segment.quaternion = Quaternion(Vector3.UP, (b - a).normalized())
		parent.add_child(segment)
	for point in [points[0], points[-1]]: _sphere(parent, point, Vector3.ONE * radius * 2, material)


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
	var x := lerpf(-0.032, 0.032, t)
	var y := -0.055 - 0.022 * sin(t * PI)
	return Vector3(x, y, sqrt(0.29 * 0.29 - x * x - y * y) + 0.008)


func _wing(side: float, material: Material) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = "LeftWing" if side < 0 else "RightWing"
	pivot.position = Vector3(side * 0.25, 0.06, -0.065)
	visual.add_child(pivot)
	var edge := PackedVector3Array()
	var root_point := Vector2.ZERO
	var tip := Vector2(0.28, 0.27)
	for i in range(25):
		var p := root_point.bezier_interpolate(Vector2(0.21, -0.035), Vector2(0.30, 0.08), tip, i / 24.0)
		edge.append(Vector3(side * p.x, p.y, 0))
	for i in range(1, 25):
		var p := tip.bezier_interpolate(Vector2(0.26, 0.34), Vector2(0.055, 0.18), root_point, i / 24.0)
		edge.append(Vector3(side * p.x, p.y, 0))
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(edge.size() - 1):
		for z in [0.025, -0.018]:
			for point in [Vector3(side * 0.12, 0.12, z), edge[i], edge[i + 1]]:
				surface.set_normal(Vector3(0, 0, 1 if z > 0 else -1))
				surface.add_vertex(point)
	var leaf := MeshInstance3D.new()
	leaf.mesh = surface.commit()
	leaf.material_override = material
	pivot.add_child(leaf)
	_tube(pivot, edge, 0.0045, wing_rim_material)
	return pivot


func set_hovered(value: bool) -> void:
	outline_material.albedo_color = Color("fffef2") if value else Color("90ba83")
	outline_mesh.scale = Vector3.ONE * (0.616 if value else 0.594)
	wing_rim_material.albedo_color = Color("ffffff") if value else Color("aed6a0")


func set_expression(value: String) -> void:
	expression = value
	for eye in eyes: eye.scale.y = -1.0 if value == "happy" else 1.0
	mouth_line.visible = value != "happy"
	happy_mouth.visible = value == "happy"


func set_walk(value: Vector3) -> void:
	walk = value.limit_length(1.0)


func nudge_look(pixels: Vector2) -> void:
	look_impulse = (look_impulse + pixels * 0.0005).clamp(Vector2(-0.04, -0.04), Vector2(0.04, 0.04))


func _process(delta: float) -> void:
	phase += delta
	var flap := sin(phase * TAU * flap_hz)
	wing_left.rotation = Vector3(0, -0.18 * cos(phase * TAU * flap_hz), -(0.08 + 0.3 * flap))
	wing_right.rotation = Vector3(0, 0.18 * cos(phase * TAU * flap_hz), 0.08 + 0.3 * flap)
	var hover := 0.025 * sin(phase * TAU * 0.8)
	visual.position = Vector3(-walk.x * 0.01 - look_impulse.x, hover + walk.z * 0.008 + look_impulse.y, 0)
	visual.rotation = Vector3(0.12 + walk.z * 0.04, -0.18 - walk.x * 0.08, 0.035 * sin(phase * 2.1) - walk.x * 0.05)
	look_impulse = look_impulse.lerp(Vector2.ZERO, 1.0 - exp(-delta * 7.0))
