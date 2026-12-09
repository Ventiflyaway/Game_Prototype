extends SceneTree
## Actual GPU/video and native Godot events; no mock/replay world source.
var game: Control
var prefix := ""
var report_path := ""
var failure := ""
var result := {"check": "fairy-dialogue-live", "success": false}

func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture-prefix="): prefix = argument.trim_prefix("--capture-prefix=")
		elif argument.begins_with("--report="): report_path = argument.trim_prefix("--report=")
	call_deferred("run")

func wait_for(predicate: Callable, label: String, seconds: float = 45) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		if predicate.call(): return true
		var snapshot: Dictionary = game.cached_snapshot
		if snapshot.get("server", {}).get("phase", "") == "error":
			failure = str(snapshot["server"].get("message", "Model error")); return false
		if snapshot.get("connection", "") in ["Error", "Disconnected"] and Time.get_ticks_msec() - game.connect_started > 15000:
			failure = "Disconnected while " + label; return false
		await process_frame
	failure = "Timed out while " + label
	return false

func click(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	Input.parse_input_event(motion)
	await process_frame
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		Input.parse_input_event(event)
		await process_frame

func key(code: Key, unicode: int = 0) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.unicode = unicode
		event.pressed = pressed
		Input.parse_input_event(event)
		await process_frame

func photo(name: String) -> void:
	if prefix.is_empty() or DisplayServer.get_name() == "headless": return
	RenderingServer.force_draw(false)
	root.get_texture().get_image().save_png(prefix + "-" + name + ".png")

func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	if not await wait_for(func(): return game.cached_snapshot.get("connection", "") == "Connected", "connecting", 20): finish(); return
	game._start_world()
	if not await wait_for(func(): return game.cached_snapshot.get("server", {}).get("owns_session", false), "owning a world"): finish(); return
	game.quality_panel._preset(256, 40)
	game.quality_panel.apply_quality()
	if not await wait_for(func(): return game.presented_total > 3, "waiting for real video", 1200): finish(); return
	var epoch: int = game.session
	await click(game.hud_toggle.get_global_rect().get_center())
	await click(game.controls_toggle.get_global_rect().get_center())
	await create_timer(0.5).timeout
	if not game.hud_collapsed or not game.settings_collapsed or game.controls_panel.size.y > 100 or game.hud_card.size.y > 100:
		failure = "Fold buttons did not shrink both panels"; finish(); return
	result["panels_folded"] = true
	photo("normal")
	var center: Vector2 = game.companion.screen_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = center
	Input.parse_input_event(motion)
	if not await wait_for(func(): return game.dialogue.hovered and game.dialogue.bubble.visible, "hovering the smaller fairy", 5): finish(); return
	photo("hover")
	await click(game.companion.screen_rect().get_center())
	if not await wait_for(func(): return game.dialogue.active and game.cached_snapshot.get("server", {}).get("paused", false), "opening and pausing dialogue"): finish(); return
	var count: int = game.presented_total
	var phase: float = game.companion.fairy.phase
	var frozen: PackedByteArray = game.video_texture.get_image().get_data()
	await key(KEY_W, 119)
	await key(KEY_D, 100)
	motion = InputEventMouseMotion.new()
	motion.position = game.dialogue.input.get_global_rect().get_center()
	motion.relative = Vector2(100, 70)
	Input.parse_input_event(motion)
	await create_timer(0.6).timeout
	if game.captured or not game.held.is_empty() or game.mouse_delta != Vector2.ZERO or game.presented_total != count or game.video_texture.get_image().get_data() != frozen:
		failure = "Dialogue did not freeze view and lock player input"; finish(); return
	if game.companion.fairy.phase - phase < 0.4:
		failure = "Dialogue paused the local character/UI animation"; finish(); return
	result["view_frozen_and_controls_locked"] = true
	result["typed_wasd_letters"] = game.dialogue.input.text
	if game.dialogue.input.text != "wd":
		failure = "Movement-key characters could not be typed into dialogue"; finish(); return
	game.dialogue.input.clear()
	photo("open")
	game.dialogue.input.clear()
	game.dialogue.input.insert_text_at_caret("这里有一片湖，周围是高高的山。")
	await key(KEY_ENTER)
	if not await wait_for(func(): return game.dialogue.messages.size() == 1, "submitting Enter text", 5): finish(); return
	game.dialogue.input.insert_text_at_caret("湖面还有波纹。")
	await process_frame
	await click(game.dialogue.send_button.get_global_rect().get_center())
	if not await wait_for(func(): return game.dialogue.messages.size() == 2, "submitting Send button text", 5): finish(); return
	if game.dialogue.messages[0] != "这里有一片湖，周围是高高的山。" or int(game.cached_snapshot["server"].get("desired_prompt_revision", -1)) != 0:
		failure = "NPC text was corrupted or changed world conditioning"; finish(); return
	result["local_messages"] = game.dialogue.messages.duplicate()
	photo("submitted")
	await key(KEY_ESCAPE)
	if not await wait_for(func(): return not game.dialogue.active and not game.cached_snapshot.get("server", {}).get("paused", true) and game.presented_total > count + 4, "resuming exploration"): finish(); return
	if game.session != epoch or not game.hud_collapsed or not game.settings_collapsed:
		failure = "Closing changed the world or lost fold states"; finish(); return
	# Fast open/close must not leave a delayed pause behind.
	game.dialogue.open_dialogue()
	game.dialogue.close_dialogue()
	var resume_id: int = game.dialogue_command_id
	if not await wait_for(func(): return int(game.cached_snapshot.get("interaction_replies", {}).get("resume", {}).get("request_id", -1)) == resume_id and not game.cached_snapshot["server"].get("paused", true), "checking rapid close"): finish(); return
	result["rapid_close_resumed"] = true
	# Reset while talking must clear the dialogue without resuming the new world.
	game.dialogue.open_dialogue()
	game._reset_world()
	if not await wait_for(func(): return game.session > epoch and game.companion.active and not game.dialogue.active, "resetting while in dialogue", 120): finish(); return
	if not game.dialogue.messages.is_empty() or game.cached_snapshot["server"].get("paused", true):
		failure = "Reset retained dialogue/pause state"; finish(); return
	result["reset_cleared_dialogue"] = true
	result["render_fps_at_finish"] = Engine.get_frames_per_second()
	result["process_p95_ms"] = game._percentile(game.process_intervals, 0.95)
	result["decode_errors"] = game.cached_snapshot.get("decode_errors", -1)
	result["model_loads"] = game.cached_snapshot["server"].get("model_loads", -1)
	result["presented_frames"] = game.presented_total
	result["npc_screen_center"] = [center.x, center.y]
	if int(result["decode_errors"]) != 0: failure = "Video decode errors"
	finish()

func finish() -> void:
	if not failure.is_empty() and game:
		result["debug"] = {"draft": game.dialogue.input.text, "send_disabled": game.dialogue.send_button.disabled, "messages": game.dialogue.messages.duplicate()}
		photo("failed")
	result["success"] = failure.is_empty()
	result["failure"] = failure
	result["headless"] = DisplayServer.get_name() == "headless"
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(result, "\t"))
	print("LIVE DIALOGUE ", "PASSED" if failure.is_empty() else "FAILED: " + failure)
	if game:
		game._cancel_dialogue()
		game._release_input()
		if game.stream: game.stream.close()
		game.stream = null
		game.set_process(false)
	quit(0 if failure.is_empty() else 1)
