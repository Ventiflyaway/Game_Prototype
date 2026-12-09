extends Control
## Studio preview only; never used as a replacement model/video source.

func _ready() -> void:
	get_window().title = "Mint Fairy - Local 3D Preview"
	Engine.max_fps = 60
	var backdrop := ColorRect.new()
	backdrop.color = Color("233c42")
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	var model := Control.new()
	model.name = "FairyOverlay"
	model.set_script(preload("res://npc/fairy_overlay.gd"))
	model.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(model)
	model.anchor.position = Vector3(0, 0.03, -1.45)
	model.fairy.scale = Vector3.ONE
	model.set_active(true)
	var caption := Label.new()
	caption.text = "MINT FAIRY / LOCAL 3D CHARACTER PREVIEW\nSphere meshes + toon materials + procedural wing animation"
	caption.position = Vector2(30, 25)
	caption.add_theme_font_size_override("font_size", 19)
	add_child(caption)
