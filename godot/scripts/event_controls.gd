extends VBoxContainer
## Acknowledgement, actual model adoption and presented frames are distinct states.

signal submitted(text: String, request_id: int)
signal editing

var input: LineEdit
var apply_button: Button
var status: Label
var request_id := 0
var pending_id := -1
var expected_revision := -1
var expected_hash := ""
var displayed_revision := -1
var epoch := -1
var endpoint := ""
var can_apply := false
var submitted_ms := -1
var acknowledged_ms := -1
var adopted_ms := -1
var displayed_ms := -1


func _ready() -> void:
	add_theme_constant_override("separation", 4)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	add_child(row)
	input = LineEdit.new()
	input.placeholder_text = "Live change: 下雨 / 雨停 / 起雾 / or describe any change"
	input.max_length = 2000
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.custom_minimum_size.y = 34
	input.focus_entered.connect(func(): editing.emit())
	input.text_submitted.connect(func(_text: String): submit())
	row.add_child(input)
	apply_button = Button.new()
	apply_button.text = "Apply change"
	apply_button.pressed.connect(submit)
	row.add_child(apply_button)
	status = Label.new()
	status.add_theme_font_size_override("font_size", 13)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.text = "Start a world, then type a change and Apply. Scene and camera stay active."
	add_child(status)


func _clear_request() -> void:
	pending_id = -1
	expected_revision = -1
	expected_hash = ""
	displayed_revision = -1
	submitted_ms = -1
	acknowledged_ms = -1
	adopted_ms = -1
	displayed_ms = -1


func submit() -> void:
	if not can_apply or input.text.strip_edges().is_empty(): return
	editing.emit()
	_clear_request()
	request_id += 1
	pending_id = request_id
	submitted_ms = Time.get_ticks_msec()
	status.text = "Sending change... New submissions replace the pending change."
	submitted.emit(input.text.strip_edges(), request_id)


func observe(url: String, snapshot: Dictionary, frame: Dictionary) -> void:
	var next_epoch := int(snapshot.get("session", -1))
	if next_epoch != epoch or url != endpoint:
		_clear_request()
		status.text = "World changed. Live instructions reset; enter a new change after video starts."
	epoch = next_epoch
	endpoint = url
	var server: Dictionary = snapshot.get("server", {})
	var connected: bool = snapshot.get("connection", "") == "Connected"
	var owns: bool = server.get("owns_session", false)
	can_apply = connected and owns and server.get("phase", "") == "streaming"
	apply_button.disabled = not can_apply or input.text.strip_edges().is_empty()
	if not connected or not owns:
		if submitted_ms >= 0:
			_clear_request()
			status.text = "Connection/control changed. This request is no longer tracked; Reconnect and Start if needed."
		return
	var reply: Dictionary = snapshot.get("event_reply", {})
	if pending_id >= 0 and int(reply.get("request_id", -2)) == pending_id and int(reply.get("session", -2)) == epoch:
		pending_id = -1
		if reply.has("error"):
			status.text = "Change rejected: " + str(reply["error"])
			return
		var accepted: Dictionary = reply.get("result", {})
		expected_revision = int(accepted.get("prompt_revision", -1))
		expected_hash = str(accepted.get("prompt_sha256", ""))
		acknowledged_ms = Time.get_ticks_msec()
	if pending_id >= 0:
		if Time.get_ticks_msec() - submitted_ms > 10000:
			status.text = "Still waiting for acknowledgement. Connection may be slow; this is not confirmation of a change."
		return
	if expected_revision < 0: return
	if int(server.get("prompt_error_revision", -2)) == expected_revision and not str(server.get("prompt_error", "")).is_empty():
		status.text = "Text encoding failed; previous condition continues. " + str(server["prompt_error"])
		return
	if int(server.get("desired_prompt_revision", -1)) > expected_revision:
		status.text = "This change was replaced by a newer instruction."
		return
	if int(frame.get("prompt_revision", -2)) == expected_revision and frame.get("conditioning_sha256", "") == expected_hash:
		displayed_revision = expected_revision
		if displayed_ms < 0: displayed_ms = Time.get_ticks_msec()
		status.text = "Showing frames using change #%d (%.1f s). Visual effect still depends on the model." % [expected_revision, (displayed_ms - submitted_ms) / 1000.0]
	elif int(server.get("applied_prompt_revision", -2)) == expected_revision:
		if adopted_ms < 0: adopted_ms = Time.get_ticks_msec()
		status.text = "Model adopted change #%d. Waiting for its video frames..." % expected_revision
	elif int(server.get("prompt_encoding_revision", -2)) == expected_revision:
		status.text = "Encoding change #%d. Video generation may pause; UI and camera input remain responsive." % expected_revision
	else:
		status.text = "Change #%d accepted. Waiting for the next generation chunk..." % expected_revision
