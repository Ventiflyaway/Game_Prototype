extends Control
## Local dialogue UI only. Message submission is a signal, not a world prompt/AI call.

signal opened
signal closed
signal hover_changed(value: bool)
signal message_submitted(text: String)

var active := false
var hovered := false
var available := false
var hotspot: Button
var bubble: Control
var bubble_panel: PanelContainer
var tail: Polygon2D
var shade: ColorRect
var card: PanelContainer
var name_tag: PanelContainer
var close_button: Button
var input: LineEdit
var send_button: Button
var user_line: Label
var info: Label
var target := Rect2()
var messages: Array[String] = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "Noto Sans CJK SC"])
	font.font_weight = 400
	theme = Theme.new()
	theme.default_font = font
	hotspot = Button.new()
	hotspot.name = "FairyInteractionTarget"
	hotspot.flat = true
	hotspot.focus_mode = Control.FOCUS_NONE
	hotspot.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		hotspot.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	hotspot.pressed.connect(open_dialogue)
	hotspot.mouse_entered.connect(func(): set_hovered(true))
	hotspot.mouse_exited.connect(func(): set_hovered(false))
	add_child(hotspot)
	bubble = Control.new()
	bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bubble.size = Vector2(330, 88)
	add_child(bubble)
	bubble_panel = PanelContainer.new()
	bubble_panel.size = Vector2(330, 72)
	bubble_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bubble_panel.add_theme_stylebox_override("panel", _style(Color("f7fbf1"), 18))
	bubble.add_child(bubble_panel)
	var question := _label("这里是什么样子的呢？", 23)
	question.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	question.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bubble_panel.add_child(question)
	tail = Polygon2D.new()
	tail.polygon = PackedVector2Array([Vector2(-12, 0), Vector2(0, 17), Vector2(12, 0)])
	tail.color = Color("f7fbf1")
	bubble.add_child(tail)
	shade = ColorRect.new()
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0.06, 0.13, 0.11, 0.25)
	add_child(shade)
	card = PanelContainer.new()
	card.add_theme_stylebox_override("panel", _style(Color("f3f7ed"), 27, 28, 20))
	add_child(card)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	card.add_child(box)
	box.add_child(_label("这里是什么样子的呢？", 25))
	user_line = _label("", 16)
	user_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	user_line.max_lines_visible = 1
	box.add_child(user_line)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	box.add_child(row)
	input = LineEdit.new()
	input.placeholder_text = "描述你看到的世界……"
	input.max_length = 1000
	input.custom_minimum_size.y = 52
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.add_theme_font_size_override("font_size", 20)
	input.add_theme_color_override("font_color", Color("304e43"))
	input.add_theme_color_override("caret_color", Color("304e43"))
	input.add_theme_color_override("font_placeholder_color", Color("839e90"))
	input.add_theme_stylebox_override("normal", _style(Color("fffef8"), 14, 16, 10))
	input.add_theme_stylebox_override("focus", _style(Color("ffffff"), 14, 16, 10))
	input.text_submitted.connect(func(_text: String): submit())
	input.text_changed.connect(func(text: String): send_button.disabled = text.strip_edges().is_empty())
	row.add_child(input)
	send_button = Button.new()
	send_button.text = "发送 ↗"
	send_button.custom_minimum_size = Vector2(116, 52)
	send_button.add_theme_font_size_override("font_size", 20)
	send_button.add_theme_color_override("font_color", Color.WHITE)
	send_button.add_theme_stylebox_override("normal", _style(Color("7bad95"), 15, 14, 8))
	send_button.add_theme_stylebox_override("hover", _style(Color("679c83"), 15, 14, 8))
	send_button.add_theme_stylebox_override("pressed", _style(Color("578c73"), 15, 14, 8))
	send_button.add_theme_stylebox_override("disabled", _style(Color("b5c6b2"), 15, 14, 8))
	send_button.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.7))
	send_button.pressed.connect(submit)
	row.add_child(send_button)
	info = _label("Enter 发送 · Esc 返回探索", 13)
	info.add_theme_color_override("font_color", Color("718c7d"))
	box.add_child(info)
	name_tag = PanelContainer.new()
	name_tag.add_theme_stylebox_override("panel", _style(Color("b2d69b"), 14, 20, 7))
	name_tag.add_child(_label("小精灵", 22))
	add_child(name_tag)
	close_button = Button.new()
	close_button.text = "返回探索 ×"
	close_button.add_theme_font_size_override("font_size", 16)
	close_button.add_theme_color_override("font_color", Color("365949"))
	close_button.add_theme_stylebox_override("normal", _style(Color("d8e7cf"), 12, 14, 6))
	close_button.pressed.connect(close_dialogue)
	add_child(close_button)
	resized.connect(_layout)
	_layout()
	reset_conversation()
	_refresh_visibility()


func _style(color: Color, radius: int, horizontal: int = 18, vertical: int = 12) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	style.border_color = Color("9cb9a8")
	style.set_border_width_all(1)
	style.content_margin_left = horizontal
	style.content_margin_right = horizontal
	style.content_margin_top = vertical
	style.content_margin_bottom = vertical
	return style


func _label(text: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color("365547"))
	return label


func _layout() -> void:
	if not card: return
	card.position = Vector2(42, maxf(20, size.y - 228))
	card.size = Vector2(maxf(300, size.x - 84), 206)
	name_tag.position = card.position + Vector2(28, -20)
	close_button.position = card.position + Vector2(card.size.x - 170, -18)
	close_button.size = Vector2(142, 36)


func update_target(rect: Rect2, can_interact: bool, cursor_free: bool) -> void:
	target = rect
	available = can_interact
	hotspot.position = rect.position
	hotspot.size = rect.size
	hotspot.visible = available and not active and cursor_free
	if not hotspot.visible: set_hovered(false)
	var center := rect.get_center()
	bubble.position = Vector2(clampf(center.x - 165, 12, maxf(12, size.x - 342)), maxf(12, rect.position.y - 100))
	tail.position = Vector2(clampf(center.x - bubble.position.x, 25, 305), 71)
	_refresh_visibility()


func set_hovered(value: bool) -> void:
	value = value and available and not active
	if hovered != value:
		hovered = value
		hover_changed.emit(value)
		queue_redraw()
	if bubble: bubble.visible = hovered


func open_dialogue() -> void:
	if active or not available: return
	active = true
	set_hovered(false)
	info.text = "Enter 发送 · Esc 返回探索"
	_refresh_visibility()
	opened.emit()
	_focus_input.call_deferred()


func _focus_input() -> void:
	if active and input.is_visible_in_tree(): input.grab_focus()


func close_dialogue() -> void:
	if not active: return
	active = false
	input.release_focus()
	_refresh_visibility()
	closed.emit()


func submit() -> void:
	var text := input.text.strip_edges()
	if not active or text.is_empty(): return
	messages.append(text)
	if messages.size() > 50: messages.pop_front()
	user_line.text = "你：" + text
	user_line.tooltip_text = text
	user_line.visible = true
	input.clear()
	send_button.disabled = true
	info.text = "已提交 · 可以继续描述，或按 Esc 返回探索"
	message_submitted.emit(text)
	input.grab_focus()
	queue_redraw()


func reset_conversation() -> void:
	messages.clear()
	if input: input.clear()
	if user_line: user_line.visible = false
	if send_button: send_button.disabled = true
	if info: info.text = "Enter 发送 · Esc 返回探索"


func _refresh_visibility() -> void:
	shade.visible = active
	card.visible = active
	name_tag.visible = active
	close_button.visible = active
	bubble.visible = hovered and not active
	if active: hotspot.visible = false
	queue_redraw()


func _draw() -> void:
	if not available or not (hovered or (active and not messages.is_empty())): return
	var origin := target.position + Vector2(8, -5)
	var color := Color("f8e99e") if active else Color("fffef1")
	for pair in [[Vector2(-12, -3), Vector2(-28, -9)], [Vector2(-4, -13), Vector2(-15, -29)], [Vector2(10, -18), Vector2(6, -37)]]:
		draw_line(origin + pair[0], origin + pair[1], color, 3.0, true)


func _process(_delta: float) -> void:
	# Also cover programmatic drafts/IME updates that do not emit text_changed.
	send_button.disabled = not active or input.text.strip_edges().is_empty()
