extends SceneTree
## Metadata-only UI/protocol checks, never a substitute video source.
var failures: Array[String] = []
var checks := 0

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition: failures.append(message)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var panel = load("res://scripts/event_controls.gd").new()
	root.add_child(panel)
	var snapshot := {"connection": "Connected", "session": 7, "server": {"owns_session": true, "phase": "streaming", "desired_prompt_revision": 1}}
	panel.input.text = "下雨"
	panel.observe("ws://local/ws", snapshot, {})
	panel.submit()
	check(panel.pending_id == 1 and panel.expected_revision < 0, "Submission waits for acknowledgement")
	snapshot["event_reply"] = {"request_id": 1, "session": 6, "result": {"prompt_revision": 1, "prompt_sha256": "hash"}}
	panel.observe("ws://local/ws", snapshot, {})
	check(panel.expected_revision < 0, "Old-session reply cannot acknowledge a change")
	snapshot["event_reply"]["session"] = 7
	panel.observe("ws://local/ws", snapshot, {})
	check(panel.expected_revision == 1 and panel.displayed_revision < 0, "Acceptance does not claim video changed")
	snapshot["server"]["applied_prompt_revision"] = 1
	panel.observe("ws://local/ws", snapshot, {})
	check(panel.adopted_ms >= 0 and panel.displayed_revision < 0, "Model adoption is separate from presented frames")
	panel.observe("ws://local/ws", snapshot, {"prompt_revision": 1, "conditioning_sha256": "wrong"})
	check(panel.displayed_revision < 0, "Wrong condition hash cannot mark a frame displayed")
	panel.observe("ws://local/ws", snapshot, {"prompt_revision": 1, "conditioning_sha256": "hash"})
	check(panel.displayed_revision == 1, "Matching presented frame confirms transport, not visual success")
	panel.input.text = "起雾"
	panel.submit()
	panel.observe("ws://local/ws", snapshot, {})
	check(panel.pending_id == 2 and panel.expected_revision < 0, "Previous reply cannot acknowledge the newer request")
	snapshot["session"] = 8
	panel.observe("ws://local/ws", snapshot, {})
	check(panel.pending_id < 0 and panel.displayed_revision < 0, "World change invalidates old pending state")
	snapshot["server"]["owns_session"] = false
	panel.observe("ws://local/ws", snapshot, {})
	panel.submit()
	check(panel.pending_id < 0 and panel.apply_button.disabled, "Observer cannot apply events")
	var client = load("res://scripts/stream_client.gd").new()
	client._text('{"type":"reply","command":"apply_event","session":7,"request_id":5}'.to_utf8_buffer(), 7)
	client._text('{"type":"reply","command":"apply_event","session":6,"request_id":6}'.to_utf8_buffer(), 7)
	check(client.snapshot()["event_reply"].get("request_id") == 5, "Worker rejects replies from obsolete worlds")
	client.close()
	panel.queue_free()
	if failures.is_empty(): print("Godot event checks PASSED (%d checks)" % checks)
	else:
		for message in failures: push_error(message)
	quit(0 if failures.is_empty() else 1)
