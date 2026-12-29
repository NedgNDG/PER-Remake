class_name SpeedLines
extends Node2D

## Screen-space kinetic speed lines at viewport edges during high FLOW / vaults.

var intensity: float = 0.0 # 0.0 .. 1.0
var _phase: float = 0.0


func _process(delta: float) -> void:
	if intensity > 0.01:
		_phase += delta * 18.0
		queue_redraw()


func set_intensity(val: float) -> void:
	intensity = clampf(val, 0.0, 1.0)
	queue_redraw()


func _draw() -> void:
	if intensity <= 0.01:
		return
	var vp := get_viewport_rect().size
	var line_count := 10
	for i in range(line_count):
		var side := -1.0 if (i % 2 == 0) else 1.0
		var y := fposmod(float(i) * 47.0 + _phase * 9.0, vp.y)
		var length := 45.0 + float((i * 19) % 55) * (0.6 + 0.7 * intensity)
		var x0 := 0.0 if side < 0.0 else vp.x
		var x1 := length if side < 0.0 else vp.x - length
		var col := Color(1.0, 0.92, 0.78, 0.28 * intensity)
		draw_line(Vector2(x0, y), Vector2(x1, y), col, 2.0)
