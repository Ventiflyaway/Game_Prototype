extends SceneTree
## Requires the actual GPU backend. No mock, replay or generated fixture video.

var game: Control
var result := {"check": "godot-live-image-quality", "success": false, "profiles": []}
var report_path := ""
var screenshot_path := ""
var original_path := ""
var failure := ""


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--report="): report_path = argument.trim_prefix("--report=")
		elif argument.begins_with("--screenshot="): screenshot_path = argument.trim_prefix("--screenshot=")
		elif argument.begins_with("--original="): original_path = argument.trim_prefix("--original=")
	call_deferred("run")


func wait_for(predicate: Callable, description: String, seconds: float = 90) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		if predicate.call(): return true
		var snapshot: Dictionary = game.cached_snapshot
		if snapshot.get("connection", "") in ["Disconnected", "Error"] and Time.get_ticks_msec() - game.connect_started > 15000:
			failure = "Connection lost while " + description
			return false
		if snapshot.get("server", {}).get("phase", "") == "error":
			failure = str(snapshot["server"].get("message", "Model error"))
			return false
		await process_frame
	failure = "Timed out while " + description
	return false


func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	if not await wait_for(func(): return game.cached_snapshot.get("connection", "") == "Connected", "connecting", 20):
		finish(); return
	game.scene_picker.select(6)
	game._start_world()
	if not await wait_for(func(): return game.presented_total > 0, "waiting for actual model video", 1200):
		finish(); return
	var initial_session: int = game.session
	var model_loads: int = int(game.cached_snapshot.get("server", {}).get("model_loads", -1))
	for profile in [[256, 40], [512, 60], [832, 80], [256, 40]]:
		var panel = game.quality_panel
		panel._preset(profile[0], profile[1])
		var previous: int = int(game.frame_metadata.get("quality_revision", -1))
		var started := Time.get_ticks_msec()
		panel.apply_quality()
		if not await wait_for(func(): return panel.pending_id < 0 and int(game.frame_metadata.get("quality_revision", -1)) > previous and int(game.frame_metadata.get("received_width", 0)) == profile[0] and int(game.frame_metadata.get("jpeg_quality", 0)) == profile[1], "applying width %d" % profile[0], 120):
			finish(); return
		var first_match_ms := Time.get_ticks_msec() - started
		var count: int = game.presented_total
		if not await wait_for(func(): return game.presented_total >= count + 4, "receiving quality profile frames", 60):
			finish(); return
		result["profiles"].append({"width": profile[0], "jpeg_quality": profile[1], "received_height": game.frame_metadata.get("received_height"), "quality_revision": game.frame_metadata.get("quality_revision"), "first_matching_frame_ms": first_match_ms, "five_frames_received_ms": Time.get_ticks_msec() - started, "session": game.session})
		if game.session != initial_session or int(game.cached_snapshot["server"].get("model_loads", -1)) != model_loads:
			failure = "Applying transport quality restarted the world/model"
			finish(); return
	# Capture at the bandwidth-safe setting; original still retains model resolution.
	var panel = game.quality_panel
	var actual_endpoint: String = game.connected_server_url
	game.endpoint.text = "ws://127.0.0.1:1/ws"
	await process_frame
	if panel.endpoint != actual_endpoint:
		failure = "Editing an unconnected endpoint redirected frame inspection"
		finish(); return
	game.endpoint.text = actual_endpoint
	panel.popup_centered()
	panel.capture()
	if not await wait_for(func(): return not panel.capture_busy and not panel.captured_metadata.is_empty(), "fetching and decoding the same-frame comparison", 90):
		result["capture_error"] = panel.capture_error
		finish(); return
	var meta: Dictionary = panel.captured_metadata
	if int(meta.get("original_width", 0)) != 832 or int(meta.get("encoded_width", 0)) != 256:
		failure = "Original and stream comparison dimensions are wrong"
		finish(); return
	result["comparison_metadata"] = meta
	panel.zoom.select(1)
	panel._set_zoom()
	if panel.original_view.custom_minimum_size != Vector2(832, 464):
		failure = "Comparison 100% does not use source pixel dimensions"
		finish(); return
	panel.zoom.select(0)
	panel._set_zoom()
	panel.live_native_changed.emit(true)
	await process_frame
	if game.background.stretch_mode != TextureRect.STRETCH_KEEP_CENTERED:
		failure = "Live native pixel mode did not activate"
		finish(); return
	panel.live_native_changed.emit(false)
	if not original_path.is_empty():
		panel.save_original(original_path)
		var saved := Image.load_from_file(original_path)
		if saved == null or saved.get_data() != panel.original_image.get_data():
			failure = "Saved PNG differs from decoded model RGB"
			finish(); return
	# Ensure capture and PNG saving leave video responsive.
	var before: int = game.presented_total
	if not await wait_for(func(): return game.presented_total > before + 5, "checking live video after comparison"): finish(); return
	await create_timer(2.0).timeout
	result["session"] = initial_session
	result["model_loads"] = model_loads
	result["presented_frames"] = game.presented_total
	result["decode_errors"] = game.cached_snapshot.get("decode_errors", -1)
	result["process_p95_ms"] = game._percentile(game.process_intervals, 0.95)
	if not screenshot_path.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var viewport_image := root.get_texture().get_image()
		if viewport_image == null or viewport_image.save_png(screenshot_path) != OK:
			failure = "Could not save native comparison viewport"
	panel.hide()
	await process_frame
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = Vector2(650, 350)
	click.global_position = click.position
	click.pressed = true
	Input.parse_input_event(click)
	await process_frame
	click = click.duplicate()
	click.pressed = false
	Input.parse_input_event(click)
	if not game.captured:
		failure = "World click did not recapture the camera after closing quality panel"
		finish(); return
	var press := InputEventKey.new()
	press.physical_keycode = KEY_W
	press.keycode = KEY_W
	press.pressed = true
	Input.parse_input_event(press)
	var deadline := Time.get_ticks_msec() + 30000
	var camera_applied := false
	while Time.get_ticks_msec() < deadline:
		var motion := InputEventMouseMotion.new()
		motion.relative = Vector2(1, -0.5)
		Input.parse_input_event(motion)
		var applied: Dictionary = game.frame_metadata.get("applied", {})
		if float(applied.get("forward", 0)) > 0 and absf(float(applied.get("yaw", 0))) > 0:
			result["camera_after_panel"] = applied
			camera_applied = true
			break
		await process_frame
	game._release_input()
	if not camera_applied:
		failure = "Actual model did not consume movement/look after closing quality panel"
	result["first_frame_seconds"] = game.first_frame_seconds
	result["render_fps_at_finish"] = Engine.get_frames_per_second()
	result["presented_frames"] = game.presented_total
	result["process_p95_ms"] = game._percentile(game.process_intervals, 0.95)
	if not screenshot_path.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(screenshot_path.trim_suffix(".png") + "-hud.png")
	finish()


func finish() -> void:
	result["success"] = failure.is_empty()
	result["failure"] = failure
	result["headless"] = DisplayServer.get_name() == "headless"
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(result, "\t"))
	print("LIVE QUALITY ", "PASSED" if failure.is_empty() else "FAILED: " + failure)
	if game:
		game._release_input()
		if game.stream: game.stream.close()
		game.stream = null
		game.set_process(false)
	quit(0 if failure.is_empty() else 1)
