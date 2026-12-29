class_name CheckpointArrow
extends Node2D

## Edge-clamped off-screen checkpoint directional arrow (sprite 182)
## ported from GameEngine.S(int).

const MARGIN_PX := 20.0
const TOP_SAFE_PX := 56.0

var target_world_pos: Variant = null # Vector2 or null
var camera: Camera2D = null


func set_target(world_pos: Variant, cam: Camera2D) -> void:
	target_world_pos = world_pos
	camera = cam
	queue_redraw()


func _draw() -> void:
	if not (target_world_pos is Vector2) or camera == null:
		return
	var vp := get_viewport_rect().size
	var target: Vector2 = target_world_pos
	var cam_center := camera.get_screen_center_position()
	var screen_pos := (target - cam_center) * camera.zoom + vp * 0.5

	var min_x := MARGIN_PX
	var max_x := vp.x - MARGIN_PX
	var min_y := TOP_SAFE_PX
	var max_y := vp.y - MARGIN_PX

	if screen_pos.x >= min_x and screen_pos.x <= max_x and screen_pos.y >= min_y and screen_pos.y <= max_y:
		return # On-screen; no edge arrow needed

	var origin := vp * 0.5
	var dir := screen_pos - origin
	if dir.length_squared() < 1.0:
		return

	var x := screen_pos.x
	var y := screen_pos.y
	var xform := 0 # 0=right, 1=down, 3=up, 4=left

	if absf(dir.x) > 0.001:
		if x > max_x:
			var t_r := (max_x - origin.x) / dir.x
			x = max_x
			y = origin.y + dir.y * t_r
			xform = 0
		elif x < min_x:
			var t_l := (min_x - origin.x) / dir.x
			x = min_x
			y = origin.y + dir.y * t_l
			xform = 4

	if absf(dir.y) > 0.001:
		if y > max_y:
			var t_b := (max_y - origin.y) / dir.y
			y = max_y
			x = clampf(origin.x + dir.x * t_b, min_x, max_x)
			xform = 1
		elif y < min_y:
			var t_t := (min_y - origin.y) / dir.y
			y = min_y
			x = clampf(origin.x + dir.x * t_t, min_x, max_x)
			xform = 3

	AssetDb.draw_sprite(self, 182, Vector2(x, y), 3, xform)
