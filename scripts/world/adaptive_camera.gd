class_name AdaptiveCamera
extends Camera2D

## Adaptive multi-aspect camera with physics interpolation.
## Works cleanly across 4:3, 16:9, 20:9, 21:9 Ultrawide, and Portrait viewports.

const ZOOM_HEIGHTS := {
	"close": 230.0,
	"normal": 290.0,
	"wide": 370.0,
}

var zoom_preset: String = "normal"
var world_bounds: Rect2 = Rect2(0.0, 0.0, 2560.0, 544.0)
var target_pos: Vector2 = Vector2.ZERO
var smooth_follow: bool = true
var follow_speed: float = 12.0

var _tour_active: bool = false
var _tour_waypoints: Array[Vector2] = []
var _tour_leg_idx: int = 0
var _tour_leg_t: float = 0.0
var _tour_leg_dur: float = 1.5
var _pan_speed_override: float = -1.0


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	get_viewport().size_changed.connect(_update_zoom)
	_update_zoom()


func set_zoom_preset(preset: String) -> void:
	if ZOOM_HEIGHTS.has(preset):
		zoom_preset = preset
	_update_zoom()


func cycle_zoom_preset() -> String:
	var order := ["close", "normal", "wide"]
	var idx := order.find(zoom_preset)
	var next_p: String = order[(idx + 1) % order.size()]
	set_zoom_preset(next_p)
	return next_p


func set_world_bounds(world_size: Vector2) -> void:
	world_bounds = Rect2(Vector2.ZERO, world_size)
	_update_zoom()
	target_pos = _clamp_target(target_pos)
	position = target_pos


func snap_to(pos: Vector2) -> void:
	target_pos = _clamp_target(pos)
	position = target_pos


func pan_by(world_delta: Vector2) -> void:
	target_pos = _clamp_target(target_pos + world_delta)


func start_pan_to(world_pos: Vector2, speed: float = 3.2) -> void:
	_tour_active = false
	_tour_waypoints.clear()
	_pan_speed_override = speed
	target_pos = _clamp_target(world_pos)


func start_course_tour(waypoints: Array[Vector2]) -> void:
	stop_scripted_camera()
	var clamped: Array[Vector2] = []
	for wp in waypoints:
		clamped.append(_clamp_target(wp))
	if clamped.size() < 2:
		return
	_tour_waypoints = clamped
	_tour_leg_idx = 0
	_tour_leg_t = 0.0
	var dist := _tour_waypoints[0].distance_to(_tour_waypoints[1])
	_tour_leg_dur = clampf(dist / 220.0, 1.3, 3.2)
	_tour_active = true
	target_pos = _tour_waypoints[0]
	position = target_pos


func stop_scripted_camera() -> void:
	_tour_active = false
	_tour_waypoints.clear()
	_tour_leg_idx = 0
	_tour_leg_t = 0.0
	_pan_speed_override = -1.0


func is_tour_active() -> bool:
	return _tour_active


func _update_zoom() -> void:
	var vp := get_viewport_rect().size
	if vp.x <= 1.0 or vp.y <= 1.0:
		return
	var target_h: float = float(ZOOM_HEIGHTS.get(zoom_preset, 290.0))
	var z := vp.y / target_h

	# Ensure at least ~240 logical px width stays visible in Portrait / narrow 4:3
	var min_w := 240.0
	if vp.x / z < min_w:
		z = vp.x / min_w

	zoom = Vector2(z, z)
	target_pos = _clamp_target(target_pos)


func _clamp_target(p: Vector2) -> Vector2:
	var vp := get_viewport_rect().size
	var half_w := (vp.x / maxf(zoom.x, 0.01)) * 0.5
	var half_h := (vp.y / maxf(zoom.y, 0.01)) * 0.5

	var out := p
	if world_bounds.size.x <= half_w * 2.0:
		out.x = world_bounds.position.x + world_bounds.size.x * 0.5
	else:
		out.x = clampf(out.x, world_bounds.position.x + half_w, world_bounds.end.x - half_w)

	# Never clamp the top boundary (matches original GameEngine.java: bE = bE > maxCamY ? maxCamY : bE),
	# so high rooftops (e.g. D05 y=0, D06 poles, D07..D11) and jumps into open sky stay freely framed.
	var max_y := world_bounds.end.y - half_h
	if out.y > max_y:
		out.y = max_y

	return out


func _process(delta: float) -> void:
	if _tour_active and _tour_waypoints.size() >= 2:
		_tour_leg_t += minf(delta, 0.05)
		var u := clampf(_tour_leg_t / maxf(_tour_leg_dur, 0.1), 0.0, 1.0)
		var s := u * u * (3.0 - 2.0 * u)
		var a := _tour_waypoints[_tour_leg_idx]
		var nxt_idx := (_tour_leg_idx + 1) % _tour_waypoints.size()
		var b := _tour_waypoints[nxt_idx]
		target_pos = a.lerp(b, s)
		position = target_pos
		if u >= 1.0:
			_tour_leg_idx = nxt_idx
			_tour_leg_t = 0.0
			var after_idx := (_tour_leg_idx + 1) % _tour_waypoints.size()
			var dist := _tour_waypoints[_tour_leg_idx].distance_to(_tour_waypoints[after_idx])
			_tour_leg_dur = clampf(dist / 220.0, 1.3, 3.2)
		return
	if smooth_follow:
		var spd := _pan_speed_override if _pan_speed_override > 0.0 else follow_speed
		var t := 1.0 - exp(-spd * minf(delta, 0.05))
		position = position.lerp(target_pos, t)
	else:
		position = target_pos
