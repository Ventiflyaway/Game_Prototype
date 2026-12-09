extends SceneTree
## Real GPU only. A condition hash is not a visual judgement of weather success.
var game: Control
var report_path := ""
var prefix := ""
var failure := ""
var result := {"check": "godot-live-text-events", "success": false, "events": []}
var world := -1

func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--report="): report_path = argument.trim_prefix("--report=")
		elif argument.begins_with("--capture-prefix="): prefix = argument.trim_prefix("--capture-prefix=")
	call_deferred("run")

func wait_for(predicate: Callable, label: String, seconds: float = 180) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		if predicate.call(): return true
		if world >= 0 and game.session != world:
			failure = "World changed while " + label
			return false
		var snapshot: Dictionary = game.cached_snapshot
		if snapshot.get("connection", "") in ["Error", "Disconnected"] and Time.get_ticks_msec() - game.connect_started > 15000:
			failure = "Disconnected while " + label
			return false
		if snapshot.get("server", {}).get("phase", "") == "error":
			failure = str(snapshot["server"].get("message", "Model error"))
			return false
		await process_frame
	failure = "Timeout while " + label
	return false

func photo(name: String, revision: int) -> Dictionary:
	var viewer = game.quality_panel
	viewer.capture()
	if not await wait_for(func(): return not viewer.capture_busy, "fetching original " + name, 90): return {}
	if not viewer.capture_error.is_empty():
		failure = viewer.capture_error
		return {}
	var meta: Dictionary = viewer.captured_metadata.duplicate(true)
	if int(meta.get("prompt_revision", -1)) != revision:
		failure = "Original image tagged with the wrong prompt revision"
		return {}
	if not prefix.is_empty():
		viewer.save_original(prefix + "-" + name + ".png")
		if DisplayServer.get_name() != "headless":
			# A minimized/occluded Windows viewport may not emit frame_post_draw.
			RenderingServer.force_draw(false)
			var viewport_image := root.get_texture().get_image()
			if viewport_image == null or viewport_image.save_png(prefix + "-" + name + "-ui.png") != OK:
				failure = "Could not save the native event viewport"
	return meta

func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	if not await wait_for(func(): return game.cached_snapshot.get("connection", "") == "Connected", "connecting", 20): finish(); return
	game._start_world()
	if not await wait_for(func(): return game.presented_total > 0, "waiting for real GPU video", 1200): finish(); return
	world = game.session
	result["initial"] = await photo("before", 0)
	if not failure.is_empty(): finish(); return
	var model_loads: int = int(game.cached_snapshot["server"].get("model_loads", -1))
	var names := ["rain", "dry", "fog", "free"]
	var texts := ["下雨", "雨停", "起雾", "A flock of white birds flies over the lake above the tree. The fog lifts enough to see the birds clearly."]
	for i in range(texts.size()):
		var controls = game.event_controls
		controls.input.grab_focus()
		controls.input.text = texts[i]
		controls.apply_button.pressed.emit()
		if not await wait_for(func(): return controls.expected_revision > 0 and controls.displayed_revision == controls.expected_revision, "applying " + names[i], 300): finish(); return
		var revision: int = controls.expected_revision
		var frame: Dictionary = game.frame_metadata.duplicate(true)
		if game.session != world or int(game.cached_snapshot["server"].get("model_loads", -1)) != model_loads:
			failure = "Event restarted the world or reloaded the model"
			finish(); return
		var row := {"text": texts[i], "revision": revision, "ack_ms": controls.acknowledged_ms - controls.submitted_ms, "first_conditioned_frame_ms": controls.displayed_ms - controls.submitted_ms, "first_frame": frame}
		# Allow the neural video to evolve; captures are evidence, not an automated visual verdict.
		await create_timer(8).timeout
		row["original"] = await photo(names[i], revision)
		result["events"].append(row)
		if not failure.is_empty(): finish(); return
		print("EVENT ", names[i], " revision ", revision, " reached actual model frames")
	# Confirm camera control still works after editing text.
	controls_release()
	game.captured = true
	var press := InputEventKey.new()
	press.physical_keycode = KEY_W
	press.keycode = KEY_W
	press.pressed = true
	Input.parse_input_event(press)
	if not await wait_for(func(): return float(game.frame_metadata.get("applied", {}).get("forward", 0)) > 0, "checking movement after text updates", 40): finish(); return
	result["camera_after_events"] = game.frame_metadata.get("applied", {}).duplicate(true)
	result["session"] = world
	result["model_loads"] = model_loads
	result["presented_frames"] = game.presented_total
	result["render_fps_at_finish"] = Engine.get_frames_per_second()
	result["process_p95_ms"] = game._percentile(game.process_intervals, 0.95)
	result["decode_errors"] = game.cached_snapshot.get("decode_errors", -1)
	result["final_state"] = game.cached_snapshot.get("server", {}).duplicate(true)
	if int(result["decode_errors"]) != 0: failure = "Video decode errors"
	finish()

func controls_release() -> void:
	root.gui_release_focus()
	game._release_input()

func finish() -> void:
	result["success"] = failure.is_empty()
	result["failure"] = failure
	result["headless"] = DisplayServer.get_name() == "headless"
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(result, "\t"))
	print("LIVE EVENTS ", "PASSED" if failure.is_empty() else "FAILED: " + failure)
	if game:
		game._release_input()
		if game.stream: game.stream.close()
		game.stream = null
		game.set_process(false)
	quit(0 if failure.is_empty() else 1)
