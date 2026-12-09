extends SceneTree
## Local 3D companion over actual GPU-generated video; no replacement world source.
var game: Control
var failure := ""
var report_path := ""
var screenshot_path := ""
var result := {"check": "fairy-over-live-lingbot", "success": false}

func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--report="): report_path = argument.trim_prefix("--report=")
		elif argument.begins_with("--screenshot="): screenshot_path = argument.trim_prefix("--screenshot=")
	call_deferred("run")

func wait_for(predicate: Callable, description: String, seconds: float = 45) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		if predicate.call(): return true
		var snapshot: Dictionary = game.cached_snapshot
		if snapshot.get("server", {}).get("phase", "") == "error":
			failure = str(snapshot["server"].get("message", "Model error"))
			return false
		if snapshot.get("connection", "") in ["Error", "Disconnected"] and Time.get_ticks_msec() - game.connect_started > 15000:
			failure = "Disconnected while " + description
			return false
		await process_frame
	failure = "Timed out while " + description
	return false

func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	if not await wait_for(func(): return game.cached_snapshot.get("connection", "") == "Connected", "connecting", 20): finish(); return
	game.scene_picker.select(6)
	game._start_world()
	if not await wait_for(func(): return game.cached_snapshot.get("server", {}).get("owns_session", false), "acquiring world"): finish(); return
	game.quality_panel._preset(256, 40)
	game.quality_panel.apply_quality()
	if not await wait_for(func(): return game.presented_total > 3 and game.companion.active, "waiting for real video and local companion", 1200): finish(); return
	var epoch: int = game.session
	var offset: Vector3 = game.companion.relative_offset
	root.gui_release_focus()
	game.captured = true
	for code in [KEY_W, KEY_D]:
		var key := InputEventKey.new()
		key.physical_keycode = code
		key.keycode = code
		key.pressed = true
		Input.parse_input_event(key)
	var deadline := Time.get_ticks_msec() + 30000
	var applied: Dictionary = {}
	while Time.get_ticks_msec() < deadline:
		var motion := InputEventMouseMotion.new()
		motion.relative = Vector2(1, -0.5)
		Input.parse_input_event(motion)
		applied = game.frame_metadata.get("applied", {})
		if float(applied.get("forward", 0)) > 0 and float(applied.get("strafe", 0)) > 0 and float(applied.get("yaw", 0)) > 0: break
		await process_frame
	if float(applied.get("forward", 0)) <= 0 or float(applied.get("strafe", 0)) <= 0 or float(applied.get("yaw", 0)) <= 0:
		failure = "Movement/look did not reach actual neural video"
		finish(); return
	result["model_applied_camera"] = applied.duplicate(true)
	if not game.companion.anchor.position.is_equal_approx(offset):
		failure = "Movement changed the camera-relative follow anchor"
		finish(); return
	game._release_input()
	game.stream.send_command({"type": "command", "command": "pause", "request_id": 83001, "session": epoch, "payload": {}})
	if not await wait_for(func(): return game.cached_snapshot.get("server", {}).get("paused", false) and Time.get_ticks_usec() - game.last_present_usec > 1200000, "draining the paused real video", 30): finish(); return
	var count: int = game.presented_total
	var phase: float = game.companion.fairy.phase
	var angle: float = game.companion.fairy.wing_left.rotation.z
	await create_timer(0.53).timeout
	result["wings_continue_without_new_video"] = game.presented_total == count and game.companion.fairy.phase - phase > 0.4 and not is_equal_approx(angle, game.companion.fairy.wing_left.rotation.z)
	if not result["wings_continue_without_new_video"]:
		failure = "Companion animation depended on inference/video frames"
		finish(); return
	game.stream.send_command({"type": "command", "command": "resume", "request_id": 83002, "session": epoch, "payload": {}})
	if not await wait_for(func(): return game.presented_total > count + 8, "resuming actual video"): finish(); return
	await create_timer(1).timeout
	if not screenshot_path.is_empty() and DisplayServer.get_name() != "headless":
		RenderingServer.force_draw(false)
		root.get_texture().get_image().save_png(screenshot_path)
	result["session"] = game.session
	result["relative_offset"] = [offset.x, offset.y, offset.z]
	result["render_fps_at_finish"] = Engine.get_frames_per_second()
	result["presented_frames"] = game.presented_total
	result["process_p95_ms"] = game._percentile(game.process_intervals, 0.95)
	result["decode_errors"] = game.cached_snapshot.get("decode_errors", -1)
	result["model_loads"] = game.cached_snapshot.get("server", {}).get("model_loads", -1)
	if game.session != epoch: failure = "World changed during companion test"
	if int(result["decode_errors"]) != 0: failure = "Video decode errors"
	finish()

func finish() -> void:
	result["success"] = failure.is_empty()
	result["failure"] = failure
	result["headless"] = DisplayServer.get_name() == "headless"
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(result, "\t"))
	print("LIVE FAIRY ", "PASSED" if failure.is_empty() else "FAILED: " + failure)
	if game:
		game._release_input()
		if game.stream: game.stream.close()
		game.stream = null
		game.set_process(false)
	quit(0 if failure.is_empty() else 1)
