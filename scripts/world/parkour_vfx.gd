class_name ParkourVfx
extends Node2D

## Lightweight capped 2D particle emitter for dust puffs, trick sparks,
## flag bursts, and FLOW-loss shatter effects (60..240 FPS safe).

const MAX_PARTICLES := 160

var _particles: Array[Dictionary] = []
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 4242


func get_active_count() -> int:
	return _particles.size()


func clear_all() -> void:
	_particles.clear()
	queue_redraw()


func spawn_dust(world_pos: Vector2, count: int = 8, dir_x: float = 0.0) -> void:
	for _i in range(count):
		_push_particle({
			"pos": world_pos + Vector2(_rng.randf_range(-6.0, 6.0), _rng.randf_range(-3.0, 1.0)),
			"vel": Vector2(_rng.randf_range(-42.0, 42.0) - dir_x * 26.0, _rng.randf_range(-48.0, -10.0)),
			"life": _rng.randf_range(0.24, 0.48),
			"max_life": 0.48,
			"size": _rng.randf_range(2.5, 4.5),
			"col": Color(0.86, 0.84, 0.78, 0.85),
			"grav": 90.0,
		})


func spawn_trick_sparks(world_pos: Vector2, tier: int = 1, count: int = 12) -> void:
	var col := Color(1.0, 0.62, 0.14, 1.0)
	if tier >= 4:
		col = Color(0.35, 0.92, 1.0, 1.0)
	elif tier >= 3:
		col = Color(1.0, 0.88, 0.25, 1.0)
	for _i in range(count):
		var ang := _rng.randf_range(0.0, TAU)
		var spd := _rng.randf_range(45.0, 130.0)
		var life := _rng.randf_range(0.22, 0.45)
		_push_particle({
			"pos": world_pos + Vector2(0.0, -14.0),
			"vel": Vector2(cos(ang), sin(ang)) * spd,
			"life": life,
			"max_life": life,
			"size": _rng.randf_range(2.0, 3.8),
			"col": col,
			"grav": 160.0,
		})


func spawn_flow_burst(world_pos: Vector2) -> void:
	for _i in range(18):
		var ang := _rng.randf_range(0.0, TAU)
		var spd := _rng.randf_range(60.0, 155.0)
		var life := _rng.randf_range(0.30, 0.55)
		_push_particle({
			"pos": world_pos + Vector2(0.0, -18.0),
			"vel": Vector2(cos(ang), sin(ang)) * spd,
			"life": life,
			"max_life": life,
			"size": _rng.randf_range(3.0, 5.0),
			"col": Color(1.0, 0.28, 0.18, 1.0),
			"grav": 210.0,
		})


func _push_particle(p: Dictionary) -> void:
	if _particles.size() >= MAX_PARTICLES:
		_particles.pop_front()
	_particles.append(p)
	queue_redraw()


func step_vfx(delta: float) -> void:
	if _particles.is_empty():
		return
	var i := _particles.size() - 1
	while i >= 0:
		var p: Dictionary = _particles[i]
		p["life"] = float(p["life"]) - delta
		if float(p["life"]) <= 0.0:
			_particles.remove_at(i)
		else:
			var vel: Vector2 = p["vel"]
			vel.y += float(p["grav"]) * delta
			p["vel"] = vel
			p["pos"] = (p["pos"] as Vector2) + vel * delta
		i -= 1
	queue_redraw()


func _process(delta: float) -> void:
	step_vfx(delta)


func _draw() -> void:
	for p in _particles:
		var alpha := clampf(float(p["life"]) / maxf(0.001, float(p["max_life"])), 0.0, 1.0)
		var c: Color = p["col"]
		c.a *= alpha
		var sz := float(p["size"]) * (0.5 + 0.5 * alpha)
		var pos: Vector2 = p["pos"]
		draw_rect(Rect2(pos - Vector2(sz * 0.5, sz * 0.5), Vector2(sz, sz)), c, true)
