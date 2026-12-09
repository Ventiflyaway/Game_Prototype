extends SceneTree
## Lifecycle/envelope tests only. No substitute model or video source is used.
const StreamClient = preload("res://scripts/stream_client.gd")
var failures: Array[String] = []

func check(condition: bool, description: String) -> void:
	if not condition: failures.append(description)

func _initialize() -> void:
	var client = StreamClient.new()
	var session: int = client._text(JSON.stringify({"type": "session", "session": 7}).to_utf8_buffer(), -1)
	check(session == 7 and client.snapshot()["session"] == 7, "Session acknowledgement reaches main thread")
	client._frames.push_back({"protocol_test": true})
	session = client._text(JSON.stringify({"type": "session", "session": 8}).to_utf8_buffer(), session)
	check(client.pop_frame().is_empty(), "Reset discards old-session queue")
	client._frames.push_back({"protocol_test": true})
	session = client._text(JSON.stringify({"type": "status", "session": 9, "phase": "idle"}).to_utf8_buffer(), session)
	check(session == 9 and client.pop_frame().is_empty(), "Stop status invalidates queued frames")
	session = client._text(JSON.stringify({"type": "status", "session": 8, "phase": "streaming"}).to_utf8_buffer(), session)
	check(session == 9 and client.snapshot()["server"]["phase"] == "idle", "Delayed status cannot regress the session epoch")
	check(client._text("[]".to_utf8_buffer(), session) == session, "Non-object metadata cannot change session")
	for i in range(1000): client.send_command({"type": "input", "seq": i})
	check(client._commands.size() == client.MAX_COMMANDS, "Outbound commands have a fixed bound")
	check(client._commands.back()["seq"] == 999, "Congestion retains latest input")
	var socket := WebSocketPeer.new()
	client._binary(socket, PackedByteArray([0, 0]), session)
	check(client.snapshot()["error"] == "Invalid frame packet length", "Truncated envelope rejected")
	client._binary(socket, PackedByteArray([255, 255, 255, 255, 1]), session)
	check(client.snapshot()["error"] == "Invalid frame header length", "Oversize big-endian header rejected")
	client._binary(socket, PackedByteArray([2, 0, 0, 0, 123, 125, 1]), session)
	check(client.snapshot()["error"] == "Invalid frame header length", "Little-endian header cannot be misread")
	for i in range(12): client._frames.push_back({"protocol_test": i})
	var newest: Dictionary = client.pop_frame()
	check(newest.get("protocol_test") == 4 and client.snapshot()["buffer_depth"] == 7, "Burst trimming bounds presentation backlog")
	client.close()
	var closing = StreamClient.new()
	closing.start("ws://127.0.0.1:1/ws")
	var start := Time.get_ticks_msec()
	closing.close()
	check(Time.get_ticks_msec() - start < 1000, "Disconnected worker joins promptly")
	if failures.is_empty(): print("Godot protocol/lifecycle tests PASSED (12 checks)")
	else:
		for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
