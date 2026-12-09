extends SceneTree
## State/input tests only: the recorder supplies no images or substitute world.
class Recorder extends RefCounted:
	var commands: Array[Dictionary] = []
	func send_command(value: Dictionary) -> void: commands.append(value.duplicate(true))
	func close() -> void: pass
	func discard_frames() -> void: pass

var failures: Array[String] = []
var checks := 0
func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var game = load("res://main.tscn").instantiate()
	game.server_arg = "ws://127.0.0.1:1/ws"
	root.add_child(game)
	game.set_process(false)
	game.stream.close()
	var recorder := Recorder.new()
	game.stream = recorder
	game.session = 7
	game.cached_snapshot = {"connection": "Connected", "session": 7, "server": {"owns_session": true, "phase": "streaming", "paused": false}}
	game.set_hud_collapsed(true)
	game.set_settings_collapsed(true)
	await process_frame
	await process_frame
	check(not game.hud_body.visible and game.hud_card.size.y < 100, "HUD collapses to a usable header")
	check(not game.controls_body.visible and game.controls_panel.size.y < 100 and game.controls_panel.size.x < 350, "World settings collapses both height and width")
	game.set_hud_collapsed(false)
	game.set_settings_collapsed(false)
	await process_frame
	await process_frame
	check(game.hud_body.visible and game.controls_body.visible and game.controls_panel.size.x > 800 and game.hud_card.size.y > 100, "Expand buttons restore both panel contents and sizes: HUD %s / settings %s" % [game.hud_card.size, game.controls_panel.size])
	game.set_hud_collapsed(true)
	game.set_settings_collapsed(true)
	await process_frame
	var panel = game.dialogue
	panel.update_target(Rect2(950, 400, 180, 130), true, true)
	panel.set_hovered(true)
	check(panel.bubble.visible, "Hover exposes the question bubble")
	game.captured = true
	game.held[KEY_W] = "KeyW"
	panel.hotspot.pressed.emit()
	check(panel.active and not game.captured and game.held.is_empty(), "Opening dialogue releases all controls")
	check(not game.controls_panel.visible and not game.hud_card.visible and game.world_dim.visible, "Dialogue gets an uncluttered dimmed world")
	check(recorder.commands.any(func(c: Dictionary): return c.get("command") == "pause" and c.get("session") == 7), "Dialogue requests pause for its own epoch")
	var key := InputEventKey.new()
	key.keycode = KEY_W
	key.physical_keycode = KEY_W
	key.pressed = true
	game._input(key)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(100, 90)
	game._input(motion)
	check(game.held.is_empty() and game.mouse_delta == Vector2.ZERO, "Typing and mouse motion cannot move the player in dialogue")
	game.captured = true
	game.held[KEY_W] = "KeyW"
	game.mouse_delta = Vector2(10, 10)
	game._push_input()
	check(recorder.commands.back().get("keys") == [] and recorder.commands.back().get("dx") == 0, "Network input lock also rejects stale held inputs")
	panel.input.text = "这里有一片湖，周围是高高的山。"
	panel.input.text_submitted.emit(panel.input.text)
	panel.input.text = "湖面还有波纹。"
	panel.send_button.pressed.emit()
	check(panel.messages.size() == 2 and panel.input.text.is_empty(), "Enter and Send share one submission path")
	panel.input.text = "   "
	panel.submit()
	check(panel.messages.size() == 2, "Empty/whitespace submissions are ignored")
	check(not recorder.commands.any(func(c: Dictionary): return c.get("command") == "apply_event"), "NPC messages do not become world prompts")
	panel.close_dialogue()
	check(recorder.commands.any(func(c: Dictionary): return c.get("command") == "resume" and c.get("session") == 7), "Closing resumes the world paused by this dialogue")
	check(game.hud_card.visible and game.controls_panel.visible and not game.hud_body.visible and not game.controls_body.visible, "Closing restores previous collapsed states")
	game.cached_snapshot["server"]["paused"] = true
	var count := recorder.commands.size()
	panel.open_dialogue()
	panel.close_dialogue()
	check(not recorder.commands.slice(count).any(func(c: Dictionary): return c.get("command") in ["pause", "resume"]), "Pre-existing pause is preserved")
	game.cached_snapshot["server"]["paused"] = false
	panel.open_dialogue()
	count = recorder.commands.size()
	game.session = 8
	game._cancel_dialogue()
	check(not panel.active and not recorder.commands.slice(count).any(func(c: Dictionary): return c.get("command") == "resume"), "World cancellation cannot resume a different epoch")
	var client = load("res://scripts/stream_client.gd").new()
	client._text('{"type":"reply","command":"pause","session":7,"request_id":1}'.to_utf8_buffer(), 7)
	client._text('{"type":"reply","command":"pause","session":6,"request_id":2}'.to_utf8_buffer(), 7)
	check(client.snapshot()["interaction_replies"]["pause"]["request_id"] == 1, "Worker rejects stale pause acknowledgements")
	client.close()
	if failures.is_empty(): print("DIALOGUE CHECKS PASSED (%d checks)" % checks)
	else:
		for message in failures: push_error(message)
	quit(0 if failures.is_empty() else 1)
