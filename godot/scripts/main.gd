extends Control
## Minimal native compositor: neural video background plus independent 60 Hz UI/input.

signal frame_presented(metadata: Dictionary)
signal session_changed(epoch: int)
signal npc_message_submitted(text: String, world_session: int)

const StreamClient = preload("res://scripts/stream_client.gd")
const SCENES := ["lake", "wall", "stonehenge", "alley", "castle", "dragon", "starry"]
const KEY_CODES := {KEY_W: "KeyW", KEY_A: "KeyA", KEY_S: "KeyS", KEY_D: "KeyD", KEY_Q: "KeyQ", KEY_E: "KeyE", KEY_SHIFT: "ShiftLeft"}

var stream: RefCounted
var background: TextureRect
var reticle: Control
var companion: Control
var world_dim: ColorRect
var dialogue: Control
var hud_card: PanelContainer
var hud_body: VBoxContainer
var hud_toggle: Button
var controls_panel: PanelContainer
var controls_body: VBoxContainer
var controls_toggle: Button
var hud_collapsed := false
var settings_collapsed := false
var dialogue_epoch := -1
var dialogue_resume_needed := false
var dialogue_command_id := 50000000
var dialogue_pause_request := -1
var video_texture: ImageTexture
var status_label: Label
var hud: Label
var center_label: Label
var endpoint: LineEdit
var scene_picker: OptionButton
var start_button: Button
var reset_button: Button
var stop_button: Button
var prompt_edit: LineEdit
var seed_picker: HBoxContainer
var image_arg := ""
var quality_panel: Window
var quality_summary: Label
var live_native := false
var event_controls: VBoxContainer
var held: Dictionary = {}
var mouse_delta := Vector2.ZERO
var captured := false
var seq := 0
var input_clock := 0.0
var playback_clock := 0.0
var stats_clock := 0.0
var presented_window := 0
var playback_fps := 0.0
var presented_total := 0
var session := -1
var frame_metadata: Dictionary = {}
var cached_snapshot: Dictionary = {}
var start_requested := false
var frame_intervals: Array[float] = []
var input_ms: Dictionary = {}
var latency_samples: Array[float] = []
var measured_onsets: Dictionary = {}
var last_present_usec := 0
var chunk_rows: Array[Dictionary] = []
var seen_chunks: Dictionary = {}
var sampled_pixel_hashes: Dictionary = {}
var fps_rows: Array[Dictionary] = []
var window_process_intervals: Array[float] = []
var process_intervals: Array[float] = []
var scene_arg := "lake"
var server_arg := "ws://127.0.0.1:8765/ws"
var connected_server_url := ""
var smoke := false
var smoke_duration := 150.0
var smoke_live_start := -1
var smoke_step := -1
var report_path := ""
var screenshot_path := ""
var connect_started := 0
var first_frame_seconds := -1.0
var finishing := false
var smoke_checks: Dictionary = {}
var phases: Array[String] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for argument in OS.get_cmdline_user_args():
		if argument == "--smoke-test": smoke = true
		elif argument.begins_with("--server="): server_arg = argument.trim_prefix("--server=")
		elif argument.begins_with("--scene="): scene_arg = argument.trim_prefix("--scene=")
		elif argument.begins_with("--image="): image_arg = argument.trim_prefix("--image=")
		elif argument.begins_with("--duration="): smoke_duration = maxf(30.0, argument.trim_prefix("--duration=").to_float())
		elif argument.begins_with("--report="): report_path = argument.trim_prefix("--report=")
		elif argument.begins_with("--screenshot="): screenshot_path = argument.trim_prefix("--screenshot=")
	Engine.max_fps = 60
	_build_ui()
	_connect_stream()
	if not image_arg.is_empty(): seed_picker.select_file(image_arg)
	if smoke:
		start_requested = true
		captured = true
		print("SMOKE: real inference only; waiting for WebSocket hello")


func _panel() -> PanelContainer:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.045, 0.07, 0.9)
	style.border_color = Color(0.28, 0.44, 0.53, 0.6)
	style.set_border_width_all(1)
	style.set_corner_radius_all(12)
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 14
	style.content_margin_bottom = 14
	panel.add_theme_stylebox_override("panel", style)
	return panel


func _label(text: String, font_size: int = 15, tint: Color = Color(0.83, 0.9, 0.94)) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	return label


func _button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(90, 36)
	button.pressed.connect(callback)
	return button


func _build_ui() -> void:
	background = TextureRect.new()
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	background.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	world_dim = ColorRect.new()
	world_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	world_dim.color = Color(0.06, 0.13, 0.11, 0.25)
	world_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	world_dim.visible = false
	add_child(world_dim)
	companion = Control.new()
	companion.set_script(preload("res://npc/fairy_overlay.gd"))
	companion.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(companion)
	reticle = Control.new()
	reticle.set_script(preload("res://scripts/reticle.gd"))
	reticle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	reticle.visible = false
	add_child(reticle)
	var title_card := _panel()
	title_card.position = Vector2(22, 22)
	add_child(title_card)
	var title_box := VBoxContainer.new()
	title_box.add_theme_constant_override("separation", 5)
	title_card.add_child(title_box)
	title_box.add_child(_label("BETWEEN WORLDS", 24, Color(0.78, 0.91, 0.89)))
	title_box.add_child(_label("NEURAL EXPLORATION  /  GODOT + LINGBOT 1.3B", 12))
	status_label = _label("Connecting to the world server...", 14)
	title_box.add_child(status_label)
	hud_card = _panel()
	hud_card.custom_minimum_size.x = 308
	hud_card.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	hud_card.offset_left = -330
	hud_card.offset_right = -22
	hud_card.offset_top = 22
	add_child(hud_card)
	var hud_layout := VBoxContainer.new()
	hud_layout.add_theme_constant_override("separation", 8)
	hud_card.add_child(hud_layout)
	hud_toggle = _fold_header(hud_layout, "参数 / HUD", func(): set_hud_collapsed(not hud_collapsed))
	hud_body = VBoxContainer.new()
	var hud_box := hud_body
	hud_box.add_theme_constant_override("separation", 10)
	hud_layout.add_child(hud_box)
	hud_box.add_child(_label("PIPELINE / LIVE TELEMETRY", 12, Color(0.55, 0.81, 0.8)))
	hud = _label("Waiting for telemetry", 14)
	hud_box.add_child(hud)
	quality_summary = _label("Image sizes: waiting for video", 13)
	hud_box.add_child(quality_summary)
	quality_panel = Window.new()
	quality_panel.set_script(preload("res://scripts/quality_panel.gd"))
	add_child(quality_panel)
	quality_panel.quality_requested.connect(func(width: int, quality: int, request_id: int):
		stream.send_command({"type": "quality", "width": width, "jpeg_quality": quality, "request_id": request_id})
	)
	quality_panel.live_native_changed.connect(func(enabled: bool):
		live_native = enabled
		background.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED if enabled else TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	)
	hud_box.add_child(_button("Image quality / original frame", func():
		_release_input()
		quality_panel.popup_centered()
	))
	center_label = _label("Open the SSH tunnel, then start a world.\nOnly live model frames are displayed.", 21)
	center_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	center_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	center_label.offset_left = -380
	center_label.offset_right = 380
	center_label.offset_top = -45
	center_label.offset_bottom = 45
	center_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center_label)
	var controls := _panel()
	controls_panel = controls
	controls.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	controls.offset_left = 22
	controls.offset_top = -400
	controls.offset_bottom = -22
	controls.offset_right = 945
	add_child(controls)
	var controls_layout := VBoxContainer.new()
	controls_layout.add_theme_constant_override("separation", 8)
	controls.add_child(controls_layout)
	controls_toggle = _fold_header(controls_layout, "世界设置", func(): set_settings_collapsed(not settings_collapsed))
	controls_body = VBoxContainer.new()
	var box := controls_body
	box.add_theme_constant_override("separation", 8)
	controls_layout.add_child(box)
	var connection_row := HBoxContainer.new()
	connection_row.add_theme_constant_override("separation", 10)
	box.add_child(connection_row)
	connection_row.add_child(_label("SERVER", 12))
	endpoint = LineEdit.new()
	endpoint.text = server_arg
	endpoint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	connection_row.add_child(endpoint)
	connection_row.add_child(_button("Reconnect", _reconnect))
	seed_picker = HBoxContainer.new()
	seed_picker.set_script(preload("res://scripts/seed_image_picker.gd"))
	box.add_child(seed_picker)
	seed_picker.upload_failed.connect(func(message: String):
		if smoke: _finish_smoke("Seed image: " + message)
	)
	var world_row := HBoxContainer.new()
	world_row.add_theme_constant_override("separation", 10)
	box.add_child(world_row)
	scene_picker = OptionButton.new()
	for item in SCENES:
		scene_picker.add_item(item.capitalize())
	scene_picker.select(maxi(0, SCENES.find(scene_arg)))
	scene_picker.custom_minimum_size.x = 140
	world_row.add_child(scene_picker)
	prompt_edit = LineEdit.new()
	prompt_edit.placeholder_text = "Optional world prompt (applied on Start)"
	prompt_edit.max_length = 12000
	prompt_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	world_row.add_child(prompt_edit)
	start_button = _button("Start world", _start_world)
	world_row.add_child(start_button)
	reset_button = _button("Reset", _reset_world)
	world_row.add_child(reset_button)
	stop_button = _button("Stop", _stop_world)
	world_row.add_child(stop_button)
	event_controls = VBoxContainer.new()
	event_controls.set_script(preload("res://scripts/event_controls.gd"))
	box.add_child(event_controls)
	event_controls.editing.connect(_release_input)
	event_controls.submitted.connect(func(text: String, request_id: int):
		stream.send_command({"type": "command", "command": "apply_event", "request_id": request_id, "session": session, "payload": {"text": text}})
	)
	box.add_child(_label("Click the world to look  /  WASD move  /  Q E elevation  /  Shift sprint  /  Esc release mouse", 13))
	box.add_child(_label("Camera conditioning is applied at chunk boundaries; the UI runs independently.", 12, Color(0.57, 0.7, 0.77)))
	dialogue = Control.new()
	dialogue.set_script(preload("res://ui/npc_dialogue.gd"))
	dialogue.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dialogue)
	# Input blocker is transparent; the dim layer sits behind the locally lit fairy.
	dialogue.shade.color = Color(0, 0, 0, 0)
	dialogue.opened.connect(_on_dialogue_opened)
	dialogue.closed.connect(_on_dialogue_closed)
	dialogue.hover_changed.connect(func(value: bool): companion.fairy.set_hovered(value))
	dialogue.message_submitted.connect(func(text: String):
		companion.fairy.set_expression("happy")
		npc_message_submitted.emit(text, session)
	)


func _fold_header(parent: VBoxContainer, text: String, callback: Callable) -> Button:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	var caption := _label(text, 14, Color("cae6d7"))
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(caption)
	var button := _button("收起 ▴", callback)
	button.custom_minimum_size = Vector2(80, 28)
	row.add_child(button)
	return button


func set_hud_collapsed(value: bool) -> void:
	hud_collapsed = value
	hud_body.visible = not value
	hud_toggle.text = "展开 ▾" if value else "收起 ▴"
	hud_card.reset_size.call_deferred()


func set_settings_collapsed(value: bool) -> void:
	settings_collapsed = value
	controls_body.visible = not value
	controls_toggle.text = "展开 ▾" if value else "收起 ▴"
	_layout_settings.call_deferred()


func _layout_settings() -> void:
	controls_panel.offset_left = 22
	controls_panel.offset_right = 286 if settings_collapsed else 945
	controls_panel.offset_bottom = -22
	controls_panel.offset_top = -80 if settings_collapsed else -400


func _on_dialogue_opened() -> void:
	_release_input()
	dialogue_epoch = session
	dialogue_pause_request = -1
	hud_card.visible = false
	controls_panel.visible = false
	world_dim.visible = true
	var server: Dictionary = cached_snapshot.get("server", {})
	dialogue_resume_needed = cached_snapshot.get("connection", "") == "Connected" and server.get("owns_session", false) and not server.get("paused", false)
	if dialogue_resume_needed:
		dialogue_command_id += 1
		dialogue_pause_request = dialogue_command_id
		stream.send_command({"type": "command", "command": "pause", "request_id": dialogue_command_id, "session": session, "payload": {}})


func _on_dialogue_closed() -> void:
	var server: Dictionary = cached_snapshot.get("server", {})
	if dialogue_resume_needed and dialogue_epoch == session and cached_snapshot.get("connection", "") == "Connected" and server.get("owns_session", false):
		dialogue_command_id += 1
		stream.send_command({"type": "command", "command": "resume", "request_id": dialogue_command_id, "session": session, "payload": {}})
	if stream: stream.discard_frames()
	dialogue_resume_needed = false
	dialogue_epoch = -1
	hud_card.visible = true
	controls_panel.visible = true
	world_dim.visible = false
	companion.fairy.set_expression("quiet")
	_release_input()


func _cancel_dialogue() -> void:
	dialogue_resume_needed = false
	if dialogue and dialogue.active: dialogue.close_dialogue()


func _connect_stream() -> void:
	connect_started = Time.get_ticks_msec()
	connected_server_url = endpoint.text.strip_edges()
	seed_picker.set_server(connected_server_url)
	stream = StreamClient.new()
	var result: Error = stream.start(connected_server_url)
	if result != OK:
		status_label.text = "Could not start stream thread: %s" % error_string(result)


func _reconnect() -> void:
	_cancel_dialogue()
	_release_input()
	if stream: stream.close()
	video_texture = null
	background.texture = null
	session = -1
	frame_metadata.clear()
	start_requested = false
	_connect_stream()


func _start_world() -> void:
	if not seed_picker.is_ready(): return
	_cancel_dialogue()
	_release_input()
	var command := {"type": "start", "scene": SCENES[scene_picker.selected], "prompt": prompt_edit.text}
	if not seed_picker.image_id.is_empty(): command["image_id"] = seed_picker.image_id
	stream.send_command(command)
	center_label.text = "Preparing live neural world...\nModel loading and compilation may take several minutes."
	start_requested = false
	if smoke: captured = true


func _reset_world() -> void:
	_cancel_dialogue()
	_release_input()
	stream.send_command({"type": "reset"})


func _stop_world() -> void:
	_cancel_dialogue()
	_release_input()
	stream.send_command({"type": "stop"})


func _push_input() -> void:
	if not stream: return
	seq = (seq + 1) % 2147483647
	var input_locked: bool = dialogue != null and dialogue.active
	var keys: Array = held.values() if captured and not input_locked else []
	if input_locked: mouse_delta = Vector2.ZERO
	stream.send_command({"type": "input", "keys": keys, "dx": clampf(mouse_delta.x, -1200, 1200), "dy": clampf(mouse_delta.y, -1200, 1200), "seq": seq})
	if not keys.is_empty() or mouse_delta.length_squared() > 0.0:
		input_ms[seq] = Time.get_ticks_msec()
		if input_ms.size() > 2048: input_ms.erase(input_ms.keys()[0])
	mouse_delta = Vector2.ZERO


func _release_input() -> void:
	held.clear()
	mouse_delta = Vector2.ZERO
	captured = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_push_input()


func _input(event: InputEvent) -> void:
	if dialogue and dialogue.active:
		if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
			dialogue.close_dialogue()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		if event.keycode == KEY_ESCAPE and event.pressed:
			_release_input()
			get_viewport().set_input_as_handled()
			return
		if captured and not event.echo and KEY_CODES.has(event.physical_keycode):
			if event.pressed: held[event.physical_keycode] = KEY_CODES[event.physical_keycode]
			else: held.erase(event.physical_keycode)
			_push_input()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and captured:
		mouse_delta += event.relative
		companion.nudge_look(event.relative)


func _unhandled_input(event: InputEvent) -> void:
	if quality_panel.visible or (dialogue and dialogue.active): return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if cached_snapshot.get("server", {}).get("phase", "") == "streaming":
			captured = true
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			get_viewport().gui_release_focus()
			get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and not smoke:
		_release_input()


func _process(delta: float) -> void:
	if finishing: return
	process_intervals.append(delta * 1000.0)
	window_process_intervals.append(delta * 1000.0)
	if process_intervals.size() > 36000: process_intervals.pop_front()
	cached_snapshot = stream.snapshot()
	var server: Dictionary = cached_snapshot.get("server", {})
	var next_session := int(cached_snapshot.get("session", -1))
	if next_session != session:
		_cancel_dialogue()
		dialogue.reset_conversation()
		session = next_session
		frame_metadata.clear()
		background.texture = null
		video_texture = null
		playback_clock = 0.0
		session_changed.emit(session)
	input_clock += delta
	if input_clock >= 1.0 / 30.0:
		input_clock = 0.0
		_push_input()
	var generation_fps := _number(server, "generation_fps")
	var rate := clampf(generation_fps if generation_fps > 0 else 16.0, 2.0, 16.0)
	if int(cached_snapshot.get("buffer_depth", 0)) > 6: rate *= 1.15
	playback_clock = minf(playback_clock + delta, 2.0 / rate)
	if playback_clock >= 1.0 / rate and not dialogue.active:
		var frame: Dictionary = stream.pop_frame()
		if not frame.is_empty():
			_present(frame)
			playback_clock = maxf(0, playback_clock - 1.0 / rate)
	stats_clock += delta
	if stats_clock >= 1.0:
		playback_fps = presented_window / stats_clock
		presented_window = 0
		stats_clock = 0.0
		fps_rows.append({"time_ms": Time.get_ticks_msec(), "render_fps": Engine.get_frames_per_second(), "playback_fps": playback_fps, "buffer_depth": cached_snapshot.get("buffer_depth", 0), "process_p95_ms": _percentile(window_process_intervals, 0.95)})
		window_process_intervals.clear()
		if fps_rows.size() > 3600: fps_rows.pop_front()
	_update_hud(server)
	event_controls.observe(connected_server_url, cached_snapshot, frame_metadata)
	var display_size := Vector2(get_window().size)
	quality_panel.observe(connected_server_url, cached_snapshot, frame_metadata, display_size, playback_fps)
	quality_summary.text = "Model      %d x %d\nReceived   %d x %d / JPEG %d\nWindow     %d x %d\nVideo receive  %.2f Mbps" % [int(server.get("model_width", server.get("width", 0))), int(server.get("model_height", server.get("height", 0))), int(frame_metadata.get("received_width", 0)), int(frame_metadata.get("received_height", 0)), int(frame_metadata.get("jpeg_quality", 0)), int(display_size.x), int(display_size.y), quality_panel.bandwidth_mbps]
	# Cancel canvas stretch so 1:1 remains physical pixels after resizing the window.
	var stretch := get_viewport().get_stretch_transform().get_scale()
	background.pivot_offset = background.size * 0.5
	background.scale = Vector2(1.0 / maxf(0.001, stretch.x), 1.0 / maxf(0.001, stretch.y)) if live_native else Vector2.ONE
	reticle.visible = captured and not dialogue.active
	companion.set_active(video_texture != null)
	companion.set_player_motion(held.values(), captured and not dialogue.active)
	var npc_y := 0.64
	if dialogue.active:
		npc_y = (dialogue.card.position.y - 66) / maxf(1, size.y)
	elif not hud_collapsed:
		npc_y = maxf(npc_y, (hud_card.position.y + hud_card.size.y + 77) / maxf(1, size.y))
	companion.place_at_screen(Vector2(0.875, minf(npc_y, 0.84)), delta)
	dialogue.update_target(companion.screen_rect(), companion.active, not captured and not quality_panel.visible)
	if dialogue.active:
		var replies: Dictionary = cached_snapshot.get("interaction_replies", {})
		var pause_reply: Dictionary = replies.get("pause", {})
		if int(pause_reply.get("request_id", -1)) == dialogue_pause_request and pause_reply.has("error"):
			dialogue.info.text = "世界暂停未确认；画面和视角仍保持锁定。Esc 返回探索"
	if smoke: _smoke_tick()


func _number(values: Dictionary, key: String) -> float:
	var value = values.get(key)
	return float(value) if value is float or value is int else 0.0


func _present(frame: Dictionary) -> void:
	var image: Image = frame["image"]
	frame_metadata = frame["metadata"]
	if video_texture == null or video_texture.get_width() != image.get_width() or video_texture.get_height() != image.get_height():
		video_texture = ImageTexture.create_from_image(image)
		background.texture = video_texture
	else:
		video_texture.update(image)
	presented_total += 1
	presented_window += 1
	var now := Time.get_ticks_usec()
	if last_present_usec > 0: frame_intervals.append((now - last_present_usec) / 1000.0)
	if frame_intervals.size() > 36000: frame_intervals.pop_front()
	last_present_usec = now
	if first_frame_seconds < 0:
		first_frame_seconds = (Time.get_ticks_msec() - connect_started) / 1000.0
		print("First actual model frame after %.3f s" % first_frame_seconds)
		if smoke and not screenshot_path.is_empty() and DisplayServer.get_name() != "headless":
			_capture_initial.call_deferred()
	var applied_frame: Dictionary = frame_metadata.get("applied", {})
	for field in ["onset", "onset_vis"]:
		var onset = applied_frame.get(field)
		if not onset is Dictionary or onset.get("seq") == null or onset.get("idx_vis") == null: continue
		var onset_seq := int(onset["seq"])
		if input_ms.has(onset_seq) and not measured_onsets.has(onset_seq) and int(frame_metadata.get("index", -1)) >= int(onset["idx_vis"]):
			measured_onsets[onset_seq] = true
			latency_samples.append(Time.get_ticks_msec() - int(input_ms[onset_seq]))
			if measured_onsets.size() > 2048: measured_onsets.erase(measured_onsets.keys()[0])
			if latency_samples.size() > 2048: latency_samples.pop_front()
	var key := "%s:%s:%s" % [session, frame_metadata.get("rollout", 0), frame_metadata.get("chunk", -1)]
	if not seen_chunks.has(key):
		seen_chunks[key] = true
		if seen_chunks.size() > 2048: seen_chunks.erase(seen_chunks.keys()[0])
		var row := frame_metadata.duplicate(true)
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(image.get_data())
		row["rgb_sha256"] = digest.finish().hex_encode()
		sampled_pixel_hashes[row["rgb_sha256"]] = true
		if sampled_pixel_hashes.size() > 2048: sampled_pixel_hashes.erase(sampled_pixel_hashes.keys()[0])
		row["presented_at_ms"] = Time.get_ticks_msec()
		row["client_queue_wait_ms"] = row["presented_at_ms"] - int(row.get("client_receive_ms", row["presented_at_ms"]))
		chunk_rows.append(row)
		if chunk_rows.size() > 2048: chunk_rows.pop_front()
		var applied: Dictionary = row.get("applied", {})
		for axis in ["forward", "strafe", "vertical", "yaw", "pitch"]:
			var value := _number(applied, axis)
			if absf(value) > 0.001:
				smoke_checks[axis] = true
				smoke_checks[axis + ("_positive" if value > 0 else "_negative")] = true
	frame_presented.emit(frame_metadata.duplicate(true))


func _capture_initial() -> void:
	await RenderingServer.frame_post_draw
	var result := get_viewport().get_texture().get_image().save_png(screenshot_path.get_basename() + "-initial.png")
	if result != OK: push_error("Initial screenshot save failed")


func _update_hud(server: Dictionary) -> void:
	var phase := str(server.get("phase", "idle"))
	if not phases.has(phase):
		phases.append(phase)
		print("World phase: ", phase)
	var state := str(cached_snapshot.get("connection", "Disconnected"))
	status_label.text = "%s / %s" % [state, phase.capitalize()]
	var message := str(server.get("message", ""))
	if phase == "warming":
		message += " (%d/%d chunks)" % [int(server.get("warm_progress", 0)), int(server.get("warm_chunks", 6))]
	var error := str(cached_snapshot.get("error", ""))
	if not error.is_empty(): status_label.text = error.left(85)
	elif phase == "error": status_label.text = message.left(85)
	center_label.visible = background.texture == null
	if center_label.visible:
		center_label.text = "%s\n%s" % [state, message if not message.is_empty() else "Open the SSH tunnel, then Start world."]
	var metrics := server if server.has("generation_fps") else frame_metadata
	var memory := server if server.has("gpu_allocated_gib") else metrics
	var stale := Time.get_ticks_msec() - int(cached_snapshot.get("last_receive_ms", 0)) > 3000
	hud.text = "Render             %5.1f FPS\nVideo presented    %5.1f FPS\nVideo generated    %5.1f FPS%s\nChunk interval     %5.0f ms\nFrame-ready latency %4.0f ms\nBuffer client/server   %d / %d\nGPU allocated      %5.2f GiB\nGPU reserved       %5.2f GiB\nGPU peak           %5.2f GiB\nDropped client/server  %d / %d\nSession / rollout      %d / %d\nInput                  %s" % [
		Engine.get_frames_per_second(), playback_fps, _number(metrics, "generation_fps"), " *" if stale else "",
		_number(metrics, "chunk_ms"), _number(metrics, "frame_ready_ms"), int(cached_snapshot.get("buffer_depth", 0)), int(server.get("server_buffer", 0)),
		_number(memory, "gpu_allocated_gib"), _number(memory, "gpu_reserved_gib"), _number(memory, "gpu_peak_allocated_gib"),
		int(cached_snapshot.get("dropped", 0)), int(server.get("transport_dropped", 0)), session, int(metrics.get("rollout", 0)),
		"mouse captured" if captured else "click world"]
	var connected := state == "Connected"
	start_button.disabled = not connected or not seed_picker.is_ready()
	reset_button.disabled = not connected or session < 0 or not server.get("owns_session", false)
	stop_button.disabled = reset_button.disabled
	if start_requested and connected and seed_picker.is_ready(): _start_world()


func _percentile(values: Array[float], fraction: float) -> float:
	if values.is_empty(): return 0.0
	var ordered := values.duplicate()
	ordered.sort()
	return ordered[mini(ordered.size() - 1, int((ordered.size() - 1) * fraction))]


func _smoke_tick() -> void:
	var server: Dictionary = cached_snapshot.get("server", {})
	if server.get("phase", "") == "error" and server.get("owns_session", false):
		_finish_smoke("Model server error: " + str(server.get("message", "Unknown error")))
		return
	if cached_snapshot.get("connection", "") in ["Error", "Disconnected"] and Time.get_ticks_msec() - connect_started > 15000:
		_finish_smoke(str(cached_snapshot.get("error", "Disconnected")))
		return
	if presented_total == 0:
		if Time.get_ticks_msec() - connect_started > 1200000: _finish_smoke("No actual model frame within 20 minutes")
		return
	if smoke_live_start < 0:
		smoke_live_start = Time.get_ticks_msec()
		process_intervals.clear()
		fps_rows.clear()
	var elapsed := (Time.get_ticks_msec() - smoke_live_start) / 1000.0
	var step := int(elapsed / 7.0) % 8
	if step != smoke_step:
		for code in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E]:
			var release := InputEventKey.new()
			release.physical_keycode = code
			release.keycode = code
			release.pressed = false
			Input.parse_input_event(release)
		var keys := [KEY_W, KEY_D, KEY_S, KEY_A, KEY_E, KEY_Q, 0, 0]
		if keys[step] != 0:
			var press := InputEventKey.new()
			press.physical_keycode = keys[step]
			press.keycode = keys[step]
			press.pressed = true
			Input.parse_input_event(press)
		smoke_step = step
	if step >= 6:
		var motion := InputEventMouseMotion.new()
		motion.relative = Vector2(1.0 if step == 6 else -1.0, 0.45 if step == 6 else -0.45)
		Input.parse_input_event(motion)
	if elapsed >= smoke_duration:
		var missing: Array[String] = []
		for axis in ["forward", "strafe", "vertical", "yaw", "pitch"]:
			for direction in ["_positive", "_negative"]:
				if not smoke_checks.get(axis + direction, false): missing.append(axis + direction)
		var problems: Array[String] = []
		if not seed_picker.image_id.is_empty():
			if server.get("seed_source", "") != "upload": problems.append("Model did not consume the custom upload")
			if server.get("seed_sha256", "") != seed_picker.seed_sha256: problems.append("Model seed does not match the normalized preview")
		if not missing.is_empty(): problems.append("Missing model-applied axes: %s" % ", ".join(missing))
		if sampled_pixel_hashes.size() < 2: problems.append("Model pixels did not change")
		if presented_total < smoke_duration * 2: problems.append("Less than two actual presented frames per second on average")
		if Time.get_ticks_msec() - int(cached_snapshot.get("last_receive_ms", 0)) > 5000: problems.append("Video stalled at end of test")
		if int(cached_snapshot.get("decode_errors", 0)) != 0: problems.append("JPEG decode errors")
		if not server.get("owns_session", false): problems.append("Lost model ownership")
		if server.get("phase", "") != "streaming": problems.append("Model is not streaming at end of test")
		_finish_smoke("; ".join(problems))


func _finish_smoke(failure: String) -> void:
	if finishing: return
	finishing = true
	var report := {
		"check": "godot-live-lingbot", "success": failure.is_empty(), "failure": failure,
		"godot": Engine.get_version_info(), "display_server": DisplayServer.get_name(),
		"headless": DisplayServer.get_name() == "headless", "scene": SCENES[scene_picker.selected],
		"custom_seed": not seed_picker.image_id.is_empty(), "seed_name": seed_picker.source_name,
		"normalized_seed_sha256": seed_picker.seed_sha256,
		"requested_live_seconds": smoke_duration, "first_frame_seconds": first_frame_seconds,
		"presented_frames": presented_total, "applied_axes": smoke_checks, "phases": phases,
		"unique_sampled_pixel_hashes": sampled_pixel_hashes.size(),
		"process_p50_ms": _percentile(process_intervals, 0.5), "process_p95_ms": _percentile(process_intervals, 0.95),
		"process_max_ms": _percentile(process_intervals, 1.0), "present_interval_p50_ms": _percentile(frame_intervals, 0.5),
		"key_onset_to_conditioned_frame_p50_ms": _percentile(latency_samples, 0.5) if not latency_samples.is_empty() else null, "latency_samples_ms": latency_samples,
		"final_snapshot": cached_snapshot, "fps_samples": fps_rows, "chunks": chunk_rows,
	}
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(report, "\t"))
		else:
			push_error("Cannot write report: " + report_path)
			failure = "Report could not be saved"
	if not screenshot_path.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var result := get_viewport().get_texture().get_image().save_png(screenshot_path)
		if result != OK: push_error("Screenshot save failed")
	print("SMOKE ", "PASSED" if failure.is_empty() else "FAILED: " + failure, " / presented frames: ", presented_total)
	_release_input()
	stream.close()
	stream = null
	get_tree().quit(0 if failure.is_empty() else 1)


func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if stream:
		stream.close()
		stream = null
