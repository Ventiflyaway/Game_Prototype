extends SceneTree

var failures: Array[String] = []
var checks := 0

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition: failures.append(message)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var picker = load("res://scripts/seed_image_picker.gd").new()
	root.add_child(picker)
	picker.set_server("ws://127.0.0.1:8765/ws")
	check(picker.api_url() == "http://127.0.0.1:8765/api/images", "Upload uses the WebSocket endpoint's origin/port")
	check(picker.is_ready(), "Preset is ready without an upload")
	picker.set_server("wss://localhost:9443/ws")
	check(picker.api_url() == "https://localhost:9443/api/images", "Secure endpoint remains HTTPS")
	picker.select_file("res://main.tscn")
	check(not picker.is_ready() and picker.image_id.is_empty(), "Rejected file cannot silently start preset")
	picker.clear()
	check(picker.is_ready() and picker.preview.texture == null, "Use preset clears the error and thumbnail")
	picker.select_file("user://missing-seed.png")
	check(not picker.is_ready(), "Unreadable file blocks Start")
	picker.clear()
	picker.busy = true
	picker.stage = "upload"
	picker._completed(HTTPRequest.RESULT_SUCCESS, 400, PackedStringArray(), '{"detail":"Image must be at least 64x64"}'.to_utf8_buffer())
	check(not picker.is_ready() and "64x64" in picker.info.text, "Server validation error remains visible and blocks Start")
	picker.clear()
	picker.busy = true
	picker.stage = "upload"
	picker._completed(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), '{"image_id":"../../bad"}'.to_utf8_buffer())
	check(not picker.is_ready() and picker.image_id.is_empty(), "Malformed upload token rejected")
	picker.clear()
	picker.busy = true
	picker.stage = "preview"
	picker._completed(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())
	check(not picker.is_ready(), "Failed preview cannot enable Start")
	picker.clear()
	picker.image_id = "0123456789abcdef0123456789abcdef"
	picker.set_server("wss://localhost:9443/ws")
	check(not picker.image_id.is_empty(), "Same-server reconnect retains the uploaded seed")
	picker.set_server("ws://localhost:8766/ws")
	check(picker.image_id.is_empty() and picker.is_ready(), "Different server clears server-specific upload state")
	picker._completed(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), '{}'.to_utf8_buffer())
	check(picker.is_ready() and picker.image_id.is_empty(), "Canceled completion cannot restore a seed")
	picker.queue_free()
	if failures.is_empty(): print("Godot seed picker PASSED (%d checks)" % checks)
	else:
		for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
