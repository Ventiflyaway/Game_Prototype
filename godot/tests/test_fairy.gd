extends SceneTree
## Checks only the local character renderer; no model/background frame substitute.
var problems: Array[String] = []
var prefix := ""
var report_path := ""
var result := {"check": "local-procedural-fairy", "success": false}

func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture-prefix="): prefix = argument.trim_prefix("--capture-prefix=")
		elif argument.begins_with("--report="): report_path = argument.trim_prefix("--report=")
	call_deferred("run")

func run() -> void:
	var preview = load("res://npc/preview.tscn").instantiate()
	root.add_child(preview)
	await process_frame
	var overlay = preview.get_node("FairyOverlay")
	var fairy = overlay.fairy
	fairy.set_process(false)
	var expected: Vector3 = overlay.anchor.position
	overlay.player_rig.position = Vector3(6, 2, -8)
	overlay.player_rig.rotation = Vector3(0.1, 0.8, 0)
	var relative: Transform3D = overlay.camera.global_transform.affine_inverse() * overlay.anchor.global_transform
	if not relative.origin.is_equal_approx(expected): problems.append("Companion lost its camera-relative anchor")
	overlay.player_rig.transform = Transform3D.IDENTITY
	var before: float = fairy.wing_left.rotation.z
	fairy._process(0.05)
	if is_equal_approx(before, fairy.wing_left.rotation.z): problems.append("Wings did not animate without inference")
	if not is_equal_approx(fairy.wing_left.rotation.z, -fairy.wing_right.rotation.z): problems.append("Wing pair is not mirrored")
	overlay.set_player_motion(["KeyW", "KeyD"], true)
	fairy._process(0.02)
	if fairy.walk.length() <= 0 or not overlay.anchor.position.is_equal_approx(expected): problems.append("Walking changed the follow anchor")
	overlay.set_player_motion([], false)
	if fairy.walk != Vector3.ZERO: problems.append("Releasing control left the companion moving")
	if overlay.mouse_filter != Control.MOUSE_FILTER_IGNORE: problems.append("Companion intercepts game clicks")
	fairy.phase = 0.0
	fairy._process(0.0)
	await process_frame
	await process_frame
	if DisplayServer.get_name() != "headless":
		RenderingServer.force_draw(false)
		var image: Image = overlay.viewport.get_texture().get_image()
		if image == null: problems.append("No 3D character render")
		else:
			image.convert(Image.FORMAT_RGBA8)
			var bytes := image.get_data()
			var transparent := 0
			var solid := 0
			for i in range(3, bytes.size(), 4):
				if bytes[i] == 0: transparent += 1
				elif bytes[i] > 200: solid += 1
			result["transparent_pixels"] = transparent
			result["solid_pixels"] = solid
			if transparent < image.get_width() * image.get_height() / 2 or solid < 1000: problems.append("Transparent local render has wrong alpha coverage")
			if not prefix.is_empty():
				image.save_png(prefix + "-transparent.png")
				root.get_texture().get_image().save_png(prefix + "-studio.png")
			fairy._process(0.1)
			await process_frame
			await process_frame
			RenderingServer.force_draw(false)
			var second: Image = overlay.viewport.get_texture().get_image()
			if second.get_data() == image.get_data(): problems.append("Wing animation did not change rendered pixels")
			if not prefix.is_empty(): root.get_texture().get_image().save_png(prefix + "-wings.png")
	result["headless"] = DisplayServer.get_name() == "headless"
	result["camera_relative_offset"] = [expected.x, expected.y, expected.z]
	result["success"] = problems.is_empty()
	result["problems"] = problems
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		if file: file.store_string(JSON.stringify(result, "\t"))
	print("LOCAL FAIRY ", "PASSED" if problems.is_empty() else "FAILED: " + "; ".join(problems))
	quit(0 if problems.is_empty() else 1)
