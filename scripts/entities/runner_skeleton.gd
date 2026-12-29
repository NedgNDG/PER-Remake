class_name RunnerSkeleton
extends Node2D

## Composite 32-angle parkour runner skeleton renderer (k0 object 0, 463 poses).
## Supports all 10 characters (Playman, Blaise, 8 rivals), v240 facial expressions
## (76..79), all 68 animation clips from h_a1_s, crossfade blending, and smooth
## continuous interpolation at 60 / 90 / 120 / 144 / 240+ FPS.

const CHARACTER_COUNT := 10
const CHAR_NAME_STRING_IDS := [128, 129, 73, 74, 75, 76, 77, 78, 79, 80]

# Playback modes mirroring GameEngine.c(clipOffset, durationMs, mode)
const MODE_HOLD := 0
const MODE_TRANS_FWD := 1
const MODE_TRANS_REV := 2
const MODE_LOOP := 3
const MODE_ONCE := 4
const MODE_LOOP_REV := 5
const MODE_ONCE_REV := 7
const MODE_RUN_SCALED := 8

@export var character_id: int = 0
@export var facing_right: bool = true
@export var ghost_mode: bool = false
@export var speed_scale: float = 1.0
@export var sync_to_physics: bool = false

var expression_id: int = 0
var expression_timer_ms: float = 0.0
var last_render_stats: Dictionary = {}

var _clip_offset: int = 228
var _clip_index: int = 23
var _clip_poses: PackedInt32Array = PackedInt32Array()
var _playback_mode: int = MODE_LOOP
var _base_fps: float = 13.0
var _duration_ms: float = 0.0
var _play_pos: float = 0.0

var _use_direct_pose: bool = false
var _direct_pose_a: int = 0
var _direct_pose_b: int = 0
var _direct_weight: float = 0.0

var _blend_from_pose: int = -1
var _blend_t: float = 1.0
var _blend_duration: float = 0.085

var _prev_play_pos: float = 0.0
var _cur_override_log: Array[int] = []


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON
	if _clip_poses.is_empty() and not _use_direct_pose:
		set_clip(228, MODE_LOOP, 0, 4.5, false)


static func get_character_name(char_id: int) -> String:
	var cid := clampi(char_id, 0, CHARACTER_COUNT - 1)
	if LocaleManager != null:
		return LocaleManager.tr_id(CHAR_NAME_STRING_IDS[cid])
	return "Char %d" % cid


func get_clip_index() -> int:
	return _clip_index


func get_clip_offset() -> int:
	return _clip_offset


func get_current_pose_pair() -> Dictionary:
	if _use_direct_pose:
		return {"a": _direct_pose_a, "b": _direct_pose_b, "w": _direct_weight}
	if _clip_poses.is_empty():
		return {"a": 0, "b": 0, "w": 0.0}

	var cnt := _clip_poses.size()
	if cnt == 1:
		var single := int(_clip_poses[0])
		if _blend_from_pose >= 0 and _blend_t < 1.0:
			return {"a": _blend_from_pose, "b": single, "w": _blend_t}
		return {"a": single, "b": single, "w": 0.0}

	var pos := _play_pos
	if sync_to_physics:
		var frac := Engine.get_physics_interpolation_fraction()
		pos = lerpf(_prev_play_pos, _play_pos, frac)

	var idx_a := 0
	var idx_b := 0
	var w := 0.0
	if _playback_mode == MODE_ONCE or _playback_mode == MODE_ONCE_REV:
		var clamped := clampf(pos, 0.0, float(cnt - 1))
		idx_a = int(floorf(clamped))
		idx_b = mini(cnt - 1, idx_a + 1)
		w = clamped - float(idx_a)
	else:
		var wrapped := fposmod(pos, float(cnt))
		idx_a = int(floorf(wrapped))
		idx_b = (idx_a + 1) % cnt
		w = wrapped - float(idx_a)

	var pa := int(_clip_poses[idx_a])
	var pb := int(_clip_poses[idx_b])
	if _blend_from_pose >= 0 and _blend_t < 1.0:
		return {"a": _blend_from_pose, "b": pb, "w": _blend_t}
	return {"a": pa, "b": pb, "w": w}


func set_clip(clip_offset: int, mode: int = MODE_LOOP, duration_ms: int = 0, fps: float = 13.0, crossfade: bool = true) -> void:
	var clip := AssetDb.get_anim_clip(clip_offset)
	if clip.is_empty():
		return

	if crossfade and not _clip_poses.is_empty():
		var cur := get_current_pose_pair()
		_blend_from_pose = int(cur["b"]) if float(cur["w"]) > 0.5 else int(cur["a"])
		_blend_t = 0.0
	else:
		_blend_from_pose = -1
		_blend_t = 1.0

	_use_direct_pose = false
	_clip_offset = clip_offset
	_clip_index = int(clip.get("index", -1))
	_clip_poses = clip["poses"]
	_playback_mode = mode
	_base_fps = fps
	_duration_ms = float(duration_ms)

	if mode == MODE_ONCE_REV:
		_play_pos = float(maxi(0, _clip_poses.size() - 1))
	else:
		_play_pos = 0.0
	_prev_play_pos = _play_pos
	queue_redraw()


func set_clip_by_index(clip_idx: int, mode: int = MODE_LOOP, fps: float = 13.0, crossfade: bool = true) -> void:
	if AssetDb.anim_clips.is_empty():
		return
	var wrapped := posmod(clip_idx, AssetDb.anim_clips.size())
	var clip: Dictionary = AssetDb.anim_clips[wrapped]
	set_clip(int(clip["offset"]), mode, 0, fps, crossfade)


func set_pose_direct(pose_a: int, pose_b: int = -1, weight: float = 0.0) -> void:
	_use_direct_pose = true
	_direct_pose_a = clampi(pose_a, 0, 462)
	_direct_pose_b = _direct_pose_a if pose_b < 0 else clampi(pose_b, 0, 462)
	_direct_weight = clampf(weight, 0.0, 1.0)
	_blend_from_pose = -1
	_blend_t = 1.0
	queue_redraw()


func trigger_expression(expr_id: int, duration_ms: float = 300.0, force: bool = false) -> void:
	if expr_id < 76 or expr_id > 79:
		return
	if force or expression_timer_ms <= 0.0:
		expression_id = expr_id
		expression_timer_ms = maxf(0.0, duration_ms)
		queue_redraw()


func clear_expression() -> void:
	expression_id = 0
	expression_timer_ms = 0.0
	queue_redraw()


func tick_ambient_expressions(delta: float, accel_spike: bool = false) -> void:
	if character_id != 0:
		return
	if accel_spike:
		trigger_expression(78, 400.0, true)
		return
	if expression_timer_ms <= 0.0:
		var roll := randi() & 255
		if roll == 0:
			trigger_expression(76, 250.0, false)
		elif roll == 1:
			trigger_expression(77, 250.0, false)


func advance_animation(delta: float) -> void:
	if expression_timer_ms > 0.0:
		expression_timer_ms = maxf(0.0, expression_timer_ms - delta * 1000.0)
		if expression_timer_ms <= 0.0:
			expression_id = 0

	if _blend_t < 1.0:
		_blend_t = minf(1.0, _blend_t + delta / maxf(0.001, _blend_duration))
		if _blend_t >= 1.0:
			_blend_from_pose = -1

	if _use_direct_pose or _clip_poses.size() <= 1:
		return

	var cnt := float(_clip_poses.size())
	var step := 0.0
	match _playback_mode:
		MODE_HOLD:
			step = 0.0
		MODE_ONCE:
			var rate := (cnt / (_duration_ms / 1000.0)) if _duration_ms > 1.0 else _base_fps
			_play_pos = minf(cnt - 1.0, _play_pos + delta * rate)
			return
		MODE_ONCE_REV:
			var rate_r := (cnt / (_duration_ms / 1000.0)) if _duration_ms > 1.0 else _base_fps
			_play_pos = maxf(0.0, _play_pos - delta * rate_r)
			return
		MODE_LOOP_REV:
			step = -delta * _base_fps * maxf(0.1, speed_scale)
		MODE_RUN_SCALED:
			step = delta * _base_fps * maxf(0.25, speed_scale)
		_:
			step = delta * _base_fps * maxf(0.1, speed_scale)

	_play_pos = fposmod(_play_pos + step, cnt)


func _physics_process(delta: float) -> void:
	if sync_to_physics:
		_prev_play_pos = _play_pos
		advance_animation(delta)
		queue_redraw()


func _process(delta: float) -> void:
	if not sync_to_physics:
		advance_animation(delta)
	queue_redraw()


func _skin_override(cmd: int, params: PackedInt32Array) -> int:
	if (cmd >> 8) != 1:
		return int(params[2])
	var raw_ref := int(params[2])
	if raw_ref < 0:
		return raw_ref
	var sid := raw_ref >> 3
	var xform := raw_ref & 7

	# Exact GameEngine.a(int, int[]) mapping:
	# k0 base sprites (skin_id == 0) are BLAISE (red ponytail + bare midriff + v240 expressions 76..79).
	# skin_id == 1 (c_idx == 0) is PLAYMAN (orange spiky hair + blue eyes + full red shirt, no ponytail).
	# skin_id 2..9 are rivals Spike..Tung.
	var skin_id := (1 - character_id) if (character_id == 0 or character_id == 1) else character_id

	# Blaise facial expressions (v240 exclusive sprites 76..79)
	if skin_id == 0 and sid == 25 and expression_timer_ms > 0.0 and expression_id >= 76 and expression_id <= 79:
		if xform == 0 or xform == 4:
			if _cur_override_log != null:
				_cur_override_log.append(expression_id)
			return (expression_id << 3) | xform

	if skin_id > 0:
		var c_idx := skin_id - 1
		if sid >= 25 and sid <= 29:
			sid = 82 + c_idx * 5 + (sid - 25)
		if c_idx in [0, 1, 3, 6, 8]:
			if sid >= 34 and sid <= 38:
				sid = 127 + (sid - 34)
			if sid >= 57 and sid <= 61:
				sid = 132 + (sid - 57)
		if sid >= 13 and sid <= 16:
			return -1

	var out_ref := (sid << 3) | xform
	if _cur_override_log != null:
		_cur_override_log.append(sid)
	return out_ref


func render_to_log(pose_a: int, pose_b: int, weight: float, flip_h: bool = false) -> Array[int]:
	## Headless helper for automated verification of skin/expression sprite swaps.
	_cur_override_log = []
	KSceneRenderer.draw_object_interp(null, 0, pose_a, pose_b, weight, Vector2.ZERO, 1024, flip_h, Rect2(), _skin_override)
	var copy := _cur_override_log.duplicate()
	_cur_override_log = []
	return copy


func _draw() -> void:
	var pair := get_current_pose_pair()
	var mod := Color(0.65, 0.92, 1.0, 0.55) if ghost_mode else Color.WHITE
	last_render_stats = KSceneRenderer.draw_object_interp(
		self,
		0,
		int(pair["a"]),
		int(pair["b"]),
		float(pair["w"]),
		Vector2.ZERO,
		1024,
		not facing_right,
		Rect2(),
		_skin_override,
		mod
	)
