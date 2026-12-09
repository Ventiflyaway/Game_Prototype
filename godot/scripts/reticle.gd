extends Control
## Foreground canvas item, above the neural texture and below the interface panels.

func _draw() -> void:
	var point := size / 2
	draw_line(point - Vector2(7, 0), point + Vector2(7, 0), Color(0.85, 0.96, 0.93, 0.8), 1)
	draw_line(point - Vector2(0, 7), point + Vector2(0, 7), Color(0.85, 0.96, 0.93, 0.8), 1)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED: queue_redraw()
