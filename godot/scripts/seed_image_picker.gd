extends HBoxContainer
## Raw HTTP upload on a worker; preview is the server-normalized model seed.

signal upload_failed(message: String)

const MAX_BYTES := 8 * 1024 * 1024
var image_id := ""
var busy := false
var blocked := false
var source_name := ""
var seed_sha256 := ""
var server_url := ""
var info: Label
var preview: TextureRect
var dialog: FileDialog
var request: HTTPRequest
var clear_button: Button
var stage := ""


func _ready() -> void:
	add_theme_constant_override("separation", 10)
	preview = TextureRect.new()
	preview.custom_minimum_size = Vector2(104, 60)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	add_child(preview)
	var choose := Button.new()
	choose.text = "Choose image..."
	choose.pressed.connect(func(): dialog.popup_centered_ratio(0.75))
	add_child(choose)
	clear_button = Button.new()
	clear_button.text = "Use preset"
	clear_button.pressed.connect(clear)
	add_child(clear_button)
	info = Label.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.custom_minimum_size.x = 240
	info.add_theme_font_size_override("font_size", 13)
	add_child(info)
	dialog = FileDialog.new()
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters = PackedStringArray(["*.png,*.jpg,*.jpeg ; PNG / JPEG image"])
	dialog.title = "Choose a world seed (PNG/JPEG, up to 8 MiB)"
	dialog.file_selected.connect(select_file)
	add_child(dialog)
	request = HTTPRequest.new()
	request.use_threads = true
	request.timeout = 60.0
	request.body_size_limit = MAX_BYTES
	request.request_completed.connect(_completed)
	add_child(request)
	clear()


func set_server(url: String) -> void:
	if server_url != url:
		clear()
		server_url = url


func api_url() -> String:
	var url := server_url.strip_edges()
	if not (url.begins_with("ws://") or url.begins_with("wss://")): return ""
	url = url.replace("wss://", "https://").replace("ws://", "http://")
	var path := url.find("/", url.find("://") + 3)
	return (url.substr(0, path) if path >= 0 else url) + "/api/images"


func clear() -> void:
	if request: request.cancel_request()
	busy = false
	blocked = false
	image_id = ""
	source_name = ""
	seed_sha256 = ""
	stage = ""
	if preview: preview.texture = null
	if info: info.text = "Preset scene selected. PNG / JPEG up to 8 MiB."
	if clear_button: clear_button.disabled = true


func is_ready() -> bool:
	return not busy and not blocked


func _fail(message: String) -> void:
	busy = false
	blocked = true
	image_id = ""
	stage = ""
	preview.texture = null
	info.text = "Image error: " + message + " Choose again or Use preset."
	clear_button.disabled = false
	upload_failed.emit(message)


func select_file(path: String) -> void:
	clear()
	clear_button.disabled = false
	source_name = path.get_file()
	if path.get_extension().to_lower() not in ["png", "jpg", "jpeg"]:
		_fail("Only PNG / JPEG are supported.")
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		_fail("Cannot open the selected file.")
		return
	if file.get_length() == 0 or file.get_length() > MAX_BYTES:
		_fail("Choose a nonempty image no larger than 8 MiB.")
		return
	var url := api_url()
	if url.is_empty():
		_fail("Reconnect to a valid ws:// or wss:// server first.")
		return
	busy = true
	stage = "upload"
	info.text = "Uploading and validating " + source_name + "..."
	var result := request.request_raw(url, PackedStringArray(["Content-Type: application/octet-stream"]), HTTPClient.METHOD_POST, file.get_buffer(file.get_length()))
	if result != OK: _fail(error_string(result))


func _completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if not busy: return
	if result != HTTPRequest.RESULT_SUCCESS:
		_fail("Upload/preview connection failed (%s). Check the SSH tunnel." % result)
		return
	if code < 200 or code >= 300:
		var error_data = JSON.parse_string(body.get_string_from_utf8())
		_fail(str(error_data.get("detail", "HTTP %d" % code)) if error_data is Dictionary else "HTTP %d" % code)
		return
	if stage == "upload":
		var data = JSON.parse_string(body.get_string_from_utf8())
		if not data is Dictionary or not data.get("image_id") is String or str(data["image_id"]).length() != 32 or not str(data["image_id"]).is_valid_hex_number(false):
			_fail("Invalid image response from server.")
			return
		image_id = data["image_id"]
		stage = "preview"
		info.text = "Loading normalized preview..."
		var error := request.request(api_url() + "/" + image_id)
		if error != OK: _fail(error_string(error))
	else:
		var image := Image.new()
		if image.load_jpg_from_buffer(body) != OK:
			_fail("Cannot decode the normalized preview.")
			return
		preview.texture = ImageTexture.create_from_image(image)
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(body)
		seed_sha256 = digest.finish().hex_encode()
		busy = false
		stage = ""
		info.text = "%s · %d × %d cropped seed ready. Click Start world." % [source_name, image.get_width(), image.get_height()]
