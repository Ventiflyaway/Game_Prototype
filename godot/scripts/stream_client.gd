extends RefCounted
## Thread owns WebSocketPeer and CPU JPEG decode. Only the main thread uploads textures.
## Shared arrays/dictionaries are transferred under a short mutex; no scene-tree calls here.

const MAX_FRAMES := 12
const MAX_COMMANDS := 32
const MAX_PACKET_BYTES := 4 * 1024 * 1024
const MAX_HEADER_BYTES := 65536

var _thread := Thread.new()
var _mutex := Mutex.new()
var _quit := false
var _commands: Array[Dictionary] = []
var _frames: Array[Dictionary] = []
var _status: Dictionary = {}
var _session := -1
var _connection := "Disconnected"
var _error := ""
var _received := 0
var _dropped := 0
var _decode_errors := 0
var _last_receive_ms := 0
var _quality_reply: Dictionary = {}
var _event_reply: Dictionary = {}
var _interaction_replies: Dictionary = {}
var _min_quality_revision := 0
var _received_bytes := 0


func start(url: String) -> Error:
	_mutex.lock()
	_quit = false
	_connection = "Connecting"
	_mutex.unlock()
	return _thread.start(_run.bind(url))


func close() -> void:
	_mutex.lock()
	_quit = true
	_mutex.unlock()
	if _thread.is_started():
		_thread.wait_to_finish()


func send_command(message: Dictionary) -> void:
	_mutex.lock()
	# Keep UI actions and key transitions bounded even if the socket is disconnected.
	if _commands.size() >= MAX_COMMANDS:
		_commands.pop_front()
	_commands.push_back(message.duplicate(true))
	_mutex.unlock()


func snapshot() -> Dictionary:
	_mutex.lock()
	var result := {
		"server": _status.duplicate(true), "session": _session,
		"connection": _connection, "error": _error,
		"buffer_depth": _frames.size(), "received": _received,
		"dropped": _dropped, "decode_errors": _decode_errors,
		"last_receive_ms": _last_receive_ms,
		"quality_reply": _quality_reply.duplicate(), "received_bytes": _received_bytes,
		"event_reply": _event_reply.duplicate(true),
		"interaction_replies": _interaction_replies.duplicate(true),
	}
	_mutex.unlock()
	return result


func pop_frame() -> Dictionary:
	_mutex.lock()
	# Trim a burst to half a second of nominal model video; avoid growing control lag.
	while _frames.size() > 8:
		_frames.pop_front()
		_dropped += 1
	var frame: Dictionary = {} if _frames.is_empty() else _frames.pop_front()
	_mutex.unlock()
	return frame


func discard_frames() -> void:
	_mutex.lock()
	_dropped += _frames.size()
	_frames.clear()
	_mutex.unlock()


func _set_connection(state: String, detail: String = "") -> void:
	_mutex.lock()
	_connection = state
	_error = detail
	_mutex.unlock()


func _send(socket: WebSocketPeer, message: Dictionary, session: int) -> void:
	var envelope := message.duplicate()
	if envelope.get("type", "") in ["input", "heartbeat", "stop", "reset", "quality"]:
		envelope["session"] = session
	var result := socket.send_text(JSON.stringify(envelope))
	if result != OK:
		_set_connection("Error", "WebSocket send failed: %s" % error_string(result))


func _text(packet: PackedByteArray, current_session: int) -> int:
	var value = JSON.parse_string(packet.get_string_from_utf8())
	if not value is Dictionary:
		return current_session
	var message: Dictionary = value
	_mutex.lock()
	match str(message.get("type", "")):
		"hello":
			_connection = "Connected"
		"session":
			var acknowledged := int(message.get("session", -1))
			if acknowledged > current_session:
				current_session = acknowledged
				_session = current_session
				_frames.clear()
				_status = {"phase": "starting", "message": "Waiting for model"}
				_event_reply.clear()
				_interaction_replies.clear()
		"status":
			var reported := int(message.get("session", current_session))
			# A status prepared before Reset may arrive after its session acknowledgement.
			if reported >= current_session:
				_status = message
			if reported > current_session:
				current_session = reported
				_session = reported
				_frames.clear()
				_event_reply.clear()
				_interaction_replies.clear()
		"quality":
			_quality_reply = message
			if not message.has("error"):
				_min_quality_revision = int(message.get("quality_revision", 0))
				_frames.clear()
		"reply":
			if message.get("command", "") == "apply_event" and int(message.get("session", -2)) == current_session:
				_event_reply = message
			elif message.get("command", "") in ["pause", "resume"] and int(message.get("session", -2)) == current_session:
				_interaction_replies[str(message["command"])] = message
		"warning":
			_error = str(message.get("message", "Server warning"))
	_mutex.unlock()
	return current_session


func _binary(socket: WebSocketPeer, packet: PackedByteArray, session: int) -> void:
	_mutex.lock()
	_received_bytes += packet.size()
	_mutex.unlock()
	if packet.size() < 5 or packet.size() > MAX_PACKET_BYTES:
		_set_connection("Error", "Invalid frame packet length")
		return
	# Python packs !I (network byte order), whereas PackedByteArray.decode_u32 is LE.
	var length: int = (int(packet[0]) << 24) | (int(packet[1]) << 16) | (int(packet[2]) << 8) | int(packet[3])
	if length < 2 or length > MAX_HEADER_BYTES or 4 + length >= packet.size():
		_set_connection("Error", "Invalid frame header length")
		return
	var value = JSON.parse_string(packet.slice(4, 4 + length).get_string_from_utf8())
	if not value is Dictionary:
		_set_connection("Error", "Invalid frame metadata")
		return
	var metadata: Dictionary = value
	# Receipt credit is released even when an obsolete session or failed JPEG is discarded.
	_send(socket, {"type": "ack", "session": metadata.get("session"), "frame_id": metadata.get("frame_id")}, session)
	if int(metadata.get("session", -2)) != session:
		return
	if int(metadata.get("quality_revision", 0)) < _min_quality_revision:
		return
	var image := Image.new()
	var decode_start := Time.get_ticks_usec()
	var result := image.load_jpg_from_buffer(packet.slice(4 + length))
	if result != OK or image.is_empty():
		_mutex.lock()
		_decode_errors += 1
		_error = "JPEG decode failed: %s" % error_string(result)
		_mutex.unlock()
		return
	metadata["client_decode_ms"] = (Time.get_ticks_usec() - decode_start) / 1000.0
	metadata["received_width"] = image.get_width()
	metadata["received_height"] = image.get_height()
	metadata["client_receive_ms"] = Time.get_ticks_msec()
	_mutex.lock()
	while _frames.size() >= MAX_FRAMES:
		_frames.pop_front()
		_dropped += 1
	_frames.push_back({"image": image, "metadata": metadata})
	_received += 1
	_last_receive_ms = Time.get_ticks_msec()
	_mutex.unlock()


func _run(url: String) -> void:
	var socket := WebSocketPeer.new()
	socket.inbound_buffer_size = 8 * 1024 * 1024
	socket.outbound_buffer_size = 65536
	socket.max_queued_packets = 64
	# SSH keepalive and server pings cover liveness without adding a short client timer.
	socket.heartbeat_interval = 0.0
	var result := socket.connect_to_url(url)
	if result != OK:
		_set_connection("Error", "Connection failed: %s" % error_string(result))
		return
	var session := -1
	var configured := false
	var connected_at := Time.get_ticks_msec()
	while true:
		_mutex.lock()
		var quitting := _quit
		var commands: Array[Dictionary] = []
		if socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
			commands = _commands
			_commands = []
		_mutex.unlock()
		if quitting:
			if socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
				_send(socket, {"type": "input", "keys": [], "dx": 0, "dy": 0}, session)
				_send(socket, {"type": "stop"}, session)
				socket.close(1000, "Godot client closed")
				var deadline := Time.get_ticks_msec() + 250
				while socket.get_ready_state() != WebSocketPeer.STATE_CLOSED and Time.get_ticks_msec() < deadline:
					socket.poll()
					OS.delay_msec(2)
			break
		socket.poll()
		var state := socket.get_ready_state()
		if state == WebSocketPeer.STATE_OPEN:
			if not configured:
				socket.set_no_delay(true)
				configured = true
			for command in commands:
				_send(socket, command, session)
			while socket.get_available_packet_count() > 0:
				var packet := socket.get_packet()
				if socket.was_string_packet():
					session = _text(packet, session)
				else:
					_binary(socket, packet, session)
		elif state == WebSocketPeer.STATE_CLOSED:
			_set_connection("Disconnected", "Socket closed (%d): %s. Check SSH tunnel, then Reconnect." % [socket.get_close_code(), socket.get_close_reason()])
			break
		elif state == WebSocketPeer.STATE_CONNECTING and Time.get_ticks_msec() - connected_at > 15000:
			_set_connection("Error", "Connection timed out. Check the SSH tunnel.")
			break
		OS.delay_msec(2)
