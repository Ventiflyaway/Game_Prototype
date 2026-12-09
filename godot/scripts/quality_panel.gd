extends Window
## Live transport controls and an on-demand, same-frame PNG/JPEG comparison.

signal quality_requested(width: int, jpeg_quality: int, request_id: int)
signal live_native_changed(enabled: bool)

const WIDTHS := [256, 512, 832]
var endpoint := ""
var epoch := -1
var picker: OptionButton
var slider: HSlider
var value_label: Label
var telemetry: Label
var status: Label
var capture_info: Label
var apply_button: Button
var capture_button: Button
var save_button: Button
var original_view: TextureRect
var stream_view: TextureRect
var zoom: OptionButton
var request: HTTPRequest
var save_dialog: FileDialog
var original_image: Image
var captured_metadata: Dictionary = {}
var capture_error := ""
var capture_busy := false
var capture_epoch := -1
var decoder := Thread.new()
var request_id := 0
var pending_id := -1
var pending_since := 0
var initialized := false
var owns := false
var connected := false
var bandwidth_mbps := 0.0
var previous_bytes := 0
var byte_clock := 0


func _ready() -> void:
	title = "World image quality / original frame"
	size = Vector2i(1120, 650)
	min_size = Vector2i(850, 560)
	visible = false
	transient = true
	close_requested.connect(hide)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]: margin.add_theme_constant_override("margin_" + side, 16)
	add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)
	telemetry = _label("Start a world to see actual image sizes.")
	telemetry.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(telemetry)
	var presets := HBoxContainer.new()
	box.add_child(presets)
	for preset in [["Smooth", 256, 40], ["Balanced", 512, 60], ["Native quality", 832, 80]]:
		presets.add_child(_button(preset[0], _preset.bind(preset[1], preset[2])))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	row.add_child(_label("Stream width"))
	picker = OptionButton.new()
	for width in WIDTHS: picker.add_item(str(width))
	row.add_child(picker)
	row.add_child(_label("JPEG quality"))
	slider = HSlider.new()
	slider.min_value = 40
	slider.max_value = 95
	slider.step = 1
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(slider)
	value_label = _label("40 / 100")
	row.add_child(value_label)
	slider.value_changed.connect(func(value: float): value_label.text = "%d / 100" % int(value))
	apply_button = _button("Apply to live stream", apply_quality)
	row.add_child(apply_button)
	status = _label("Changes affect transport only. Model resolution stays unchanged.")
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(status)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	box.add_child(actions)
	capture_button = _button("Compare model frame", capture)
	actions.add_child(capture_button)
	save_button = _button("Save original PNG...", func(): save_dialog.popup_centered_ratio(0.7))
	save_button.disabled = true
	actions.add_child(save_button)
	var native := CheckButton.new()
	native.text = "Live video at 1:1 pixels"
	native.toggled.connect(func(enabled: bool): live_native_changed.emit(enabled))
	actions.add_child(native)
	zoom = OptionButton.new()
	for text in ["Comparison: Fit", "Comparison: 100%", "Comparison: 200%"]: zoom.add_item(text)
	zoom.item_selected.connect(func(_index: int): _set_zoom())
	actions.add_child(zoom)
	capture_info = _label("Compare fetches a new model frame and its matching transmitted JPEG. This is a still image; live video continues.")
	capture_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(capture_info)
	var images := HBoxContainer.new()
	images.add_theme_constant_override("separation", 12)
	images.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(images)
	original_view = _image_column(images, "MODEL ORIGINAL / lossless PNG")
	stream_view = _image_column(images, "SAME FRAME / transmitted JPEG")
	box.add_child(_label("Fit scales both images to compare appearance. 100% shows actual pixels; scroll to inspect. Higher quality needs more bandwidth."))
	request = HTTPRequest.new()
	request.use_threads = true
	request.timeout = 60
	request.body_size_limit = 8 * 1024 * 1024
	request.request_completed.connect(_completed)
	add_child(request)
	save_dialog = FileDialog.new()
	save_dialog.access = FileDialog.ACCESS_FILESYSTEM
	save_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	save_dialog.filters = PackedStringArray(["*.png ; Original PNG"])
	save_dialog.file_selected.connect(save_original)
	add_child(save_dialog)
	_preset(256, 40)


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 14)
	return label


func _button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size.y = 34
	button.pressed.connect(callback)
	return button


func _image_column(parent: HBoxContainer, caption: String) -> TextureRect:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	box.add_child(_label(caption))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)
	var image := TextureRect.new()
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	image.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(image)
	return image


func _preset(width: int, quality: int) -> void:
	picker.select(maxi(0, WIDTHS.find(width)))
	slider.value = quality


func observe(url: String, snapshot: Dictionary, frame: Dictionary, display_size: Vector2, playback_fps: float = 0.0) -> void:
	var next_epoch := int(snapshot.get("session", -1))
	if endpoint != url or epoch != next_epoch:
		request.cancel_request()
		capture_busy = false
		original_image = null
		captured_metadata.clear()
		original_view.texture = null
		stream_view.texture = null
		save_button.disabled = true
		capture_info.text = "World changed. Compare fetches a fresh frame; live video continues."
		pending_id = -1
		if endpoint != url: initialized = false
	endpoint = url
	epoch = next_epoch
	var server: Dictionary = snapshot.get("server", {})
	connected = snapshot.get("connection", "") == "Connected"
	owns = server.get("owns_session", false)
	if not initialized and server.has("stream_width"):
		_preset(int(server["stream_width"]), int(server.get("jpeg_quality", 40)))
		initialized = true
	var reply: Dictionary = snapshot.get("quality_reply", {})
	if pending_id >= 0 and int(reply.get("request_id", -2)) == pending_id:
		status.text = "Quality error: " + str(reply["error"]) if reply.has("error") else "Accepted. New frames use width %d / JPEG %d; world and model stay loaded." % [int(reply.get("stream_width", 0)), int(reply.get("jpeg_quality", 0))]
		pending_id = -1
	if pending_id >= 0 and Time.get_ticks_msec() - pending_since > 10000:
		pending_id = -1
		status.text = "Quality acknowledgement timed out. Check connection and apply again."
	apply_button.disabled = not connected or not owns or pending_id >= 0
	capture_button.disabled = not connected or not owns or server.get("phase", "") != "streaming" or capture_busy or decoder.is_started()
	var now := Time.get_ticks_msec()
	if now - byte_clock >= 1000:
		var count := int(snapshot.get("received_bytes", 0))
		bandwidth_mbps = maxf(0, count - previous_bytes) * 8.0 / maxf(1, now - byte_clock) / 1000.0
		previous_bytes = count
		byte_clock = now
	telemetry.text = "Model %d x %d  |  Received %d x %d / JPEG %d  |  Window %d x %d\nTarget width %d / JPEG %d  |  Video receive %.2f Mbps (excludes comparison downloads)" % [int(server.get("model_width", server.get("width", 0))), int(server.get("model_height", server.get("height", 0))), int(frame.get("received_width", 0)), int(frame.get("received_height", 0)), int(frame.get("jpeg_quality", 0)), int(display_size.x), int(display_size.y), int(server.get("stream_width", 0)), int(server.get("jpeg_quality", 0)), bandwidth_mbps]
	telemetry.text += "\nRender %.1f FPS  |  Video shown %.1f FPS  |  Generated %.1f FPS  |  Chunk %.0f ms / frame ready %.0f ms" % [Engine.get_frames_per_second(), playback_fps, float(server.get("generation_fps", 0.0)), float(server.get("chunk_ms", 0.0)), float(server.get("frame_ready_ms", 0.0))]


func apply_quality() -> void:
	if not connected or not owns: return
	request_id += 1
	pending_id = request_id
	pending_since = Time.get_ticks_msec()
	status.text = "Applying transport quality..."
	quality_requested.emit(WIDTHS[picker.selected], int(slider.value), request_id)


func capture() -> void:
	if capture_busy or decoder.is_started() or not connected or not owns: return
	var url := endpoint.replace("wss://", "https://").replace("ws://", "http://")
	var path := url.find("/", url.find("://") + 3)
	url = (url.substr(0, path) if path >= 0 else url) + "/api/frame?session=" + str(epoch)
	capture_epoch = epoch
	capture_error = ""
	capture_busy = true
	capture_info.text = "Downloading a same-frame original / stream pair..."
	var result := request.request(url)
	if result != OK: _capture_failed(error_string(result))


func _capture_failed(message: String) -> void:
	capture_busy = false
	capture_error = message
	capture_info.text = "Capture error: " + message


static func _decode(body: PackedByteArray) -> Dictionary:
	var payload = JSON.parse_string(body.get_string_from_utf8())
	if not payload is Dictionary or not payload.get("metadata") is Dictionary or not payload.get("original_png") is String or not payload.get("stream_jpeg") is String:
		return {"error": "Invalid comparison response"}
	var original := Image.new()
	var transmitted := Image.new()
	if original.load_png_from_buffer(Marshalls.base64_to_raw(payload["original_png"])) != OK or transmitted.load_jpg_from_buffer(Marshalls.base64_to_raw(payload["stream_jpeg"])) != OK:
		return {"error": "Cannot decode comparison images"}
	original.convert(Image.FORMAT_RGB8)
	var digest := HashingContext.new()
	var metadata: Dictionary = payload["metadata"]
	digest.start(HashingContext.HASH_SHA256)
	digest.update(original.get_data())
	if digest.finish().hex_encode() != metadata.get("original_rgb_sha256", ""):
		return {"error": "Original RGB checksum mismatch"}
	if original.get_width() != int(metadata.get("original_width", 0)) or original.get_height() != int(metadata.get("original_height", 0)) or transmitted.get_width() != int(metadata.get("encoded_width", 0)) or transmitted.get_height() != int(metadata.get("stream_height", 0)):
		return {"error": "Comparison dimensions do not match metadata"}
	return {"original": original, "stream": transmitted, "metadata": payload["metadata"]}


func _completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if not capture_busy or capture_epoch != epoch: return
	if result != HTTPRequest.RESULT_SUCCESS:
		_capture_failed("Connection failed (%d). Check SSH tunnel." % result)
		return
	if code != 200:
		var error_data = JSON.parse_string(body.get_string_from_utf8())
		_capture_failed(str(error_data.get("detail", "HTTP %d" % code)) if error_data is Dictionary else "HTTP %d" % code)
		return
	var error := decoder.start(_decode.bind(body))
	if error != OK: _capture_failed(error_string(error))


func _process(_delta: float) -> void:
	if not decoder.is_started() or decoder.is_alive(): return
	var decoded: Dictionary = decoder.wait_to_finish()
	if not capture_busy or capture_epoch != epoch: return
	if decoded.has("error"):
		_capture_failed(str(decoded["error"]))
		return
	var metadata: Dictionary = decoded["metadata"]
	if int(metadata.get("session", -2)) != epoch:
		_capture_failed("World changed. Fetch a new frame.")
		return
	original_image = decoded["original"]
	captured_metadata = metadata
	original_view.texture = ImageTexture.create_from_image(original_image)
	stream_view.texture = ImageTexture.create_from_image(decoded["stream"])
	capture_busy = false
	save_button.disabled = false
	save_dialog.current_file = "lingbot-original-session-%d-frame-%d.png" % [epoch, int(metadata.get("frame_id", 0))]
	capture_info.text = "Still frame %d / session %d: original %d x %d, transmitted %d x %d / JPEG %d. Both panels show the SAME frame." % [int(metadata.get("frame_id", 0)), epoch, original_image.get_width(), original_image.get_height(), int(metadata.get("encoded_width", 0)), int(metadata.get("stream_height", 0)), int(metadata.get("jpeg_quality", 0))]
	_set_zoom()


func _set_zoom() -> void:
	for view in [original_view, stream_view]:
		if view.texture == null: continue
		view.custom_minimum_size = Vector2.ZERO if zoom.selected == 0 else view.texture.get_size() * float(zoom.selected)
		view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED if zoom.selected == 0 else TextureRect.STRETCH_KEEP_CENTERED


func save_original(path: String) -> void:
	if original_image == null: return
	if path.get_extension().to_lower() != "png": path += ".png"
	var error := original_image.save_png(path)
	status.text = "Original PNG saved: " + path if error == OK else "Save failed: " + error_string(error)


func _exit_tree() -> void:
	if request: request.cancel_request()
	if decoder.is_started(): decoder.wait_to_finish()
