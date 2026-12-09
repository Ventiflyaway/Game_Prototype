extends Control
## Transparent local 3D pass, composited over real neural video and below the HUD.

@export var relative_offset := Vector3(0.50, 0.42, -2.65)
var viewport: SubViewport
var player_rig: Node3D
var camera: Camera3D
var anchor: Node3D
var fairy: Node3D
var active := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	viewport = SubViewport.new()
	viewport.name = "LocalCharacterRender"
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.handle_input_locally = false
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	var display := TextureRect.new()
	display.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_SCALE
	display.mouse_filter = Control.MOUSE_FILTER_IGNORE
	display.texture = viewport.get_texture()
	add_child(display)
	player_rig = Node3D.new()
	player_rig.name = "PlayerCameraRig"
	viewport.add_child(player_rig)
	camera = Camera3D.new()
	camera.fov = 50.0
	camera.current = true
	player_rig.add_child(camera)
	anchor = Node3D.new()
	anchor.name = "RightFrontAnchor"
	anchor.position = relative_offset
	camera.add_child(anchor)
	fairy = preload("res://npc/fairy.tscn").instantiate()
	anchor.add_child(fairy)
	fairy.set_process(false)
	var environment_node := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_CLEAR_COLOR
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("e8fff0")
	environment.ambient_light_energy = 0.65
	environment_node.environment = environment
	viewport.add_child(environment_node)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35, -35, 0)
	key.light_color = Color("fff6df")
	key.light_energy = 1.0
	viewport.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(20, 120, 0)
	fill.light_color = Color("bde8e2")
	fill.light_energy = 0.25
	viewport.add_child(fill)
	resized.connect(_resize)
	_resize()
	visible = false


func _resize() -> void:
	if viewport: viewport.size = Vector2i(maxi(1, int(size.x)), maxi(1, int(size.y)))


func set_active(value: bool) -> void:
	if active == value: return
	active = value
	visible = value
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if value else SubViewport.UPDATE_DISABLED
	fairy.set_process(value)


func set_player_motion(keys: Array, captured: bool) -> void:
	var movement := Vector3.ZERO
	if captured:
		movement.x = float(keys.has("KeyD")) - float(keys.has("KeyA"))
		movement.z = float(keys.has("KeyW")) - float(keys.has("KeyS"))
	fairy.set_walk(movement)


func nudge_look(pixels: Vector2) -> void:
	if active: fairy.nudge_look(pixels)
