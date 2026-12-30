class_name PlaymanSim
extends Node2D

## 100% faithful GDScript port of Playman Extreme Running's original J2ME
## 144-state physics engine (m_ri / A / ai / P / h_rz / d_rz / StructC raycaster),
## with:
##   - Wall-climb top corner-grab bug fix ((var9 || var3 != 0) && (!var9 || var3 != 1024))
##   - True 60 / 90 / 120 / 144 / 240 FPS synchronized position + pose interpolation
##   - Responsive ~100 ms input buffering
##   - Original bot_bytes RLE replay for all 8 rivals

signal trick_performed(move_id: int, points: int, flow_value: int)
signal flow_changed(flow_value: int, flow_mult_idx: int)
signal flow_lost(old_flow: int, new_flow: int)
signal stumbled()
signal flag_collected(flag_index: int)
signal goal_reached()

# Maps original I_a1_i scoring state IDs -> localized move name IDs (33..52)
const STATE_TO_MOVE_ID := {
	2: 33,   # Run
	18: 34, 19: 34, # Jump
	24: 35, 25: 35, 131: 35, # Landing
	119: 36, # Ladder climb
	120: 37, # Ladder slide
	20: 38, 38: 38, 39: 38, 121: 38, # Wall jump
	31: 39, 33: 39, 36: 39, 37: 39, # Wall climb
	116: 40, # Climb to edge
	21: 41,  # Roll
	63: 42,  # Front flip
	64: 43,  # Back flip
	56: 44,  # Tiger vault
	48: 45,  # Wall flip
	51: 46,  # Monkey vault
	62: 47,  # Dash vault
	67: 48,  # Monkey to flip
	69: 49,  # Spider vault
	127: 50, # Pole slide
	123: 51, # Pole jump
	125: 52, # Pole spin
}

const FLOW_MULTS := [1, 2, 4, 6, 8, 10]


class EntityData:
	var a_i: int = 0
	var b_i: int = 0
	var c_i: int = 0
	var d_i: int = 8800
	var a_z: bool = false
	var e: int = 0
	var f: int = 0
	var g: int = 0
	var h: int = -1536
	var i: int = 0
	var j: int = 0
	var k: int = 0
	var l: int = 0
	var m: int = 0
	var n: int = 0
	var o: int = 0
	var p: int = 0
	var q: int = 0
	var r: int = 0
	var s: int = 0
	var t: int = 0
	var u: int = 0
	var v: int = 0
	var w: int = 0
	var b_z: bool = true
	var c_z: bool = false
	var x: int = 0
	var y: int = 0
	var d_z: bool = false
	var z: int = 0
	var A: int = 0
	var B: int = 0
	var C: int = 0
	var D: int = 0
	var E: int = 0
	var F: int = 0
	var G: int = 0
	var H: int = 0
	var I: int = 0
	var J: int = 0
	var K: int = 0
	var L: int = 0
	var M: int = 0
	var N: int = 0
	var O: int = 65536
	var P: int = 65536
	var Q: int = 0


class ProbeC:
	var a_z: bool = false
	var b_z: bool = false
	var a_i: int = 0
	var b_i: int = 0
	var c: int = 0
	var d: int = 0
	var e: int = 0
	var f: int = 0
	var g: int = 0
	var h: int = 0
	var i: int = 0
	var j: int = 0
	var k: int = 0


class AnimState:
	var a_i: int = 1
	var b_i: int = 0
	var c_i: int = 0
	var d: int = 0
	var e: int = 1
	var f: int = -1
	var g: int = 0
	var a_z: bool = false
	var h: int = 0
	var i: int = 0
	var j: int = 0
	var b_z: bool = false
	var c_z: bool = false
	var k: int = 0
	var l: int = 0
	var m: int = 0
	var n: int = 0


class BotReader:
	var bytes: PackedByteArray = PackedByteArray()
	var cursor: int = 118
	var rem_ticks: int = 0
	var cur_mask: int = 0
	var delay_ms: int = 0

	func setup(raw: Array, param_delay: int) -> void:
		bytes.resize(raw.size())
		for idx in range(raw.size()):
			bytes[idx] = int(raw[idx]) & 0xFF
		cursor = 118
		rem_ticks = 0
		cur_mask = 0
		delay_ms = param_delay

	func next_mask() -> int:
		if bytes.size() <= 122:
			return 0
		if rem_ticks <= 0:
			if cursor + 5 > bytes.size():
				return -1
			var count := (
				((int(bytes[cursor]) & 0xFF) << 24)
				| ((int(bytes[cursor + 1]) & 0xFF) << 16)
				| ((int(bytes[cursor + 2]) & 0xFF) << 8)
				| (int(bytes[cursor + 3]) & 0xFF)
			)
			var val := int(bytes[cursor + 4])
			if val >= 128:
				val -= 256
			cursor += 5
			if count <= 0:
				return -1
			rem_ticks = count
			cur_mask = val
		rem_ticks -= 1
		return cur_mask


# Level geometry (shared per district/mission)
var map_w: int = 0
var map_h: int = 0
var tiles: PackedInt32Array = PackedInt32Array()
var lowest_solid: PackedInt32Array = PackedInt32Array()
var flags_list: Array = []
var goal_tile: Variant = null
var mentor_tile: Variant = null
var mission_mode: int = 0
var district_id: int = 0

# Runner identity & control
@export var character_id: int = 0
@export var is_bot: bool = false
@export var ghost_mode: bool = false
var player_controlled: bool = true
var active_run: bool = false
var idle_paused: bool = false
var bot_reader: BotReader = BotReader.new()

# Core simulation state
var ent: EntityData = EntityData.new()
var probes: Array[ProbeC] = [ProbeC.new(), ProbeC.new(), ProbeC.new()]
var scratch_c: ProbeC = ProbeC.new()
var anim: AnimState = AnimState.new()
var state_id: int = 0
var state_timer: int = 0
var bB: int = 0
var bC: int = 0
var sim_time_ms: int = 0

# Mission & scoring
var score: int = 0
var flow_value: int = 0 # bz: 0..5120
var flow_shake: int = 0 # bA: -400..400
var collected_flags: PackedInt32Array = PackedInt32Array()
var goal_triggered: bool = false
var performed_moves: Dictionary = {}
var _cont_rate: int = 0 # StructF.d: base points per 30ms tick for continuous climb/slide states
var _cont_state: int = -1 # StructF.e: state ID owning active continuous score
var _cont_accum_total: int = 0 # Accumulated multiplied points for live HUD counter & exit popup

# Input buffering (~100 ms per direction, pure edge-triggered like J2ME f_rz!)
var _buf_up: float = 0.0
var _buf_down: float = 0.0
var _buf_left: float = 0.0
var _buf_right: float = 0.0

# Fixed 30 ms J2ME pacing with smooth monotonic 60..240 FPS interpolation!
var _scaled_ms_accum: float = 0.0
var _idle_ms_accum: float = 0.0
var _prev_draw_px: Vector2 = Vector2.ZERO
var _curr_draw_px: Vector2 = Vector2.ZERO
var _prev_body_px: Vector2 = Vector2.ZERO
var _curr_body_px: Vector2 = Vector2.ZERO
var _prev_c_z: bool = false
var _prev_pivot_blending: bool = false
var _curr_pivot_blending: bool = false
var _prev_pivot_target_px: Vector2 = Vector2.ZERO
var _curr_pivot_target_px: Vector2 = Vector2.ZERO
var _prev_anim_j: int = 0
var _curr_anim_j: int = 0
var _prev_b_i: int = 0
var _curr_b_i: int = 0
var _prev_pose_a: int = 0
var _prev_pose_b: int = 0
var _curr_pose_a: int = 0
var _curr_pose_b: int = 0
var _anim_stepped: bool = false
var _state_just_changed: bool = false
var _teleported_this_tick: bool = false
var _interp_alpha: float = 1.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

# Public read-only helpers for cameras/HUD
var facing_dir: int:
	get: return 1 if ent.b_z else -1
var velocity: Vector2:
	get: return Vector2(float(ent.q) * 32.0 / 1024.0, float(ent.r) * 32.0 / 1024.0)
var flow_tier: int:
	get: return 1 + mini(5, flow_value >> 10)
var flow_multiplier: int:
	get: return FLOW_MULTS[mini(5, flow_value >> 10)]
var grounded: bool:
	get: return _is_grounded()


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_rng.seed = 2007


func setup_level(dist_data: Dictionary, miss_idx: int) -> void:
	district_id = int(dist_data.get("id", 0))
	map_w = int(dist_data.get("width", 0))
	map_h = int(dist_data.get("height", 0))
	var raw_tiles: Array = dist_data.get("tiles", [])
	tiles.resize(raw_tiles.size())
	for idx in range(raw_tiles.size()):
		tiles[idx] = int(raw_tiles[idx])

	var missions: Array = dist_data.get("missions", [])
	var m: Dictionary = missions[clampi(miss_idx, 0, maxi(0, missions.size() - 1))] if not missions.is_empty() else {}
	mission_mode = int(m.get("mode", 0))
	goal_tile = m.get("goal", null)
	mentor_tile = m.get("bot_start", null)
	flags_list = (m.get("flags", []) as Array).duplicate(true)
	collected_flags.resize(flags_list.size())
	collected_flags.fill(0)
	goal_triggered = false

	# Mark flag tiles exactly like GameEngine.n(): 48 + (flag_idx + 1)
	for fi in range(flags_list.size()):
		var fp: Array = flags_list[fi]
		var fx := int(fp[0])
		var fy := int(fp[1])
		if fx >= 0 and fx < map_w:
			if fy >= 0 and fy < map_h:
				tiles[fy * map_w + fx] = 48 + fi + 1
			if fy - 1 >= 0 and fy - 1 < map_h:
				tiles[(fy - 1) * map_w + fx] = 48 + fi + 1

	# Precompute lowest solid row per column (l_a1_s)
	lowest_solid.resize(map_w)
	for x in range(map_w):
		var best := map_h - 1
		for y in range(map_h - 1, -1, -1):
			var tv := _g_ri(x, y)
			if tv in [1, 3, 5, 6, 7, 8]:
				best = y
				break
		lowest_solid[x] = best

	if is_bot:
		bot_reader.setup(dist_data.get("bot_bytes", []), int(dist_data.get("bot_param", 0)))


func _default_facing_right() -> bool:
	return not (ent.k >= (map_w << 9) and (district_id != 2 or mission_mode != 3))


func _sync_draw_cache() -> void:
	var px := _compute_draw_px()
	var bpx := _compute_body_px()
	_prev_draw_px = px
	_curr_draw_px = px
	_prev_body_px = bpx
	_curr_body_px = bpx
	_prev_c_z = ent.c_z
	_prev_pivot_blending = false
	_curr_pivot_blending = false
	_prev_pivot_target_px = px
	_curr_pivot_target_px = px
	var pp := _compute_pose_pair()
	_prev_pose_a = pp.x
	_prev_pose_b = pp.y
	_curr_pose_a = pp.x
	_curr_pose_b = pp.y
	_prev_b_i = anim.b_i
	_curr_b_i = anim.b_i
	_prev_anim_j = anim.j
	_curr_anim_j = anim.j
	_anim_stepped = false
	_state_just_changed = false
	_teleported_this_tick = false
	_interp_alpha = 1.0
	position = px
	queue_redraw()


func set_idle_pose(face_right_override: int = -1) -> void:
	## Exact port of GameEngine.z() (lines 6205-6211): upright breathing idle clip 228 (4 FPS).
	if face_right_override == 0:
		ent.b_z = false
	elif face_right_override == 1:
		ent.b_z = true
	_set_anim(228, 0, 3)
	anim.f = -1
	anim.c_z = false
	anim.b_z = false
	_sync_draw_cache()


func begin_run() -> void:
	## Exact port of GameEngine.ab() race/mission launch.
	sim_time_ms = 0
	_scaled_ms_accum = 0.0
	_idle_ms_accum = 0.0
	_clear_buffers()
	goal_triggered = false
	active_run = true
	if is_bot and bot_reader.bytes.size() >= 118:
		_apply_bot_header()
	else:
		ent.b_z = _default_facing_right()
		_enter_state(0)
		var I := AssetDb.i_a1_i_flat
		if I.size() >= 14:
			_setup_impulse(int(I[2]), int(I[3]), int(I[4]), int(I[5]), _p_ri(0))
		_sync_draw_cache()


func reset_runner(start_tx: int, start_ty: int, start_running: bool = true) -> void:
	ent = EntityData.new()
	probes = [ProbeC.new(), ProbeC.new(), ProbeC.new()]
	scratch_c = ProbeC.new()
	anim = AnimState.new()
	probes[0].b_z = true
	ent.d_i = 8800
	ent.h = -1536
	ent.k = start_tx * 1024
	ent.l = start_ty * 1024 + 1024
	ent.o = ent.k
	ent.p = ent.l
	ent.m = ent.g
	ent.n = ent.h
	ent.O = 65536
	ent.P = 65536
	ent.b_z = _default_facing_right()

	state_id = 0
	state_timer = 0
	bB = 0
	bC = 0
	sim_time_ms = 0
	_scaled_ms_accum = 0.0
	_idle_ms_accum = 0.0
	_clear_buffers()
	goal_triggered = false
	_reset_continuous_score()
	active_run = start_running

	if is_bot and bot_reader.bytes.size() >= 118:
		_apply_bot_header()
		active_run = start_running
	elif start_running:
		begin_run()
	else:
		active_run = false
		set_idle_pose()


func _read_be_i32(bytes: PackedByteArray, off: int) -> int:
	var v: int = (
		((int(bytes[off]) & 0xFF) << 24)
		| ((int(bytes[off + 1]) & 0xFF) << 16)
		| ((int(bytes[off + 2]) & 0xFF) << 8)
		| (int(bytes[off + 3]) & 0xFF)
	)
	if v >= 0x80000000:
		v -= 0x100000000
	return v


func _apply_bot_header() -> void:
	## Exact port of GameEngine.V() (lines 5290-5342) reading the 118-byte bot header.
	var b := bot_reader.bytes
	var off := 4 # skip cf (bytes 0..3)
	ent.a_i = _read_be_i32(b, off); off += 4
	state_id = clampi(_read_be_i32(b, off), 0, maxi(0, (AssetDb.i_a1_i_flat.size() / 14) - 1)); off += 4
	state_timer = _read_be_i32(b, off); off += 4
	ent.k = _read_be_i32(b, off); off += 4
	ent.l = _read_be_i32(b, off); off += 4
	ent.o = ent.k
	ent.p = ent.l
	ent.q = _read_be_i32(b, off); off += 4
	ent.r = _read_be_i32(b, off); off += 4
	ent.s = _read_be_i32(b, off); off += 4
	ent.t = _read_be_i32(b, off); off += 4
	ent.u = _read_be_i32(b, off); off += 4
	ent.v = _read_be_i32(b, off); off += 4
	ent.Q = _read_be_i32(b, off); off += 4
	ent.z = _read_be_i32(b, off); off += 4
	ent.A = _read_be_i32(b, off); off += 4
	ent.B = _read_be_i32(b, off); off += 4
	ent.C = _read_be_i32(b, off); off += 4
	ent.D = _read_be_i32(b, off); off += 4
	ent.E = _read_be_i32(b, off); off += 4
	ent.F = _read_be_i32(b, off); off += 4
	ent.G = _read_be_i32(b, off); off += 4
	ent.H = _read_be_i32(b, off); off += 4
	ent.I = _read_be_i32(b, off); off += 4
	ent.J = _read_be_i32(b, off); off += 4
	ent.K = _read_be_i32(b, off); off += 4
	ent.L = _read_be_i32(b, off); off += 4
	ent.M = _read_be_i32(b, off); off += 4
	ent.N = _read_be_i32(b, off); off += 4
	ent.b_z = (int(b[112]) == 1)
	ent.c_z = (int(b[113]) == 1)
	bot_reader.cursor = 118
	bot_reader.rem_ticks = 0
	# Exact GameEngine.X(): W(); z(0); — upright breathing idle clip 228 until delay_ms elapses!
	set_idle_pose()


func reset_score_and_flow() -> void:
	score = 0
	flow_value = 0
	flow_shake = 0
	performed_moves.clear()
	_reset_continuous_score()
	flow_changed.emit(flow_value, 0)


func get_active_continuous_score() -> int:
	return _cont_accum_total if _cont_rate > 0 else 0


func _reset_continuous_score() -> void:
	_cont_rate = 0
	_cont_state = -1
	_cont_accum_total = 0


func set_character(cid: int) -> void:
	character_id = clampi(cid, 0, RunnerSkeleton.CHARACTER_COUNT - 1)
	queue_redraw()


func _clear_buffers() -> void:
	_buf_up = 0.0
	_buf_down = 0.0
	_buf_left = 0.0
	_buf_right = 0.0


func inject_action(action_name: String) -> void:
	match action_name:
		"up":
			_buf_up = 0.11
		"down":
			_buf_down = 0.11
		"left":
			_buf_left = 0.11
		"right":
			_buf_right = 0.11
		"forward":
			if ent.b_z:
				_buf_right = 0.11
			else:
				_buf_left = 0.11
		"backward":
			if ent.b_z:
				_buf_left = 0.11
			else:
				_buf_right = 0.11


func _input(event: InputEvent) -> void:
	if not player_controlled or is_bot or not active_run:
		return
	if event.is_echo():
		return
	if event.is_action_pressed("move_up"):
		inject_action("up")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("move_down"):
		inject_action("down")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("move_left"):
		inject_action("left")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("move_right"):
		inject_action("right")
		get_viewport().set_input_as_handled()


func _build_input_mask() -> int:
	# Exact GameEngine.java:5684-5699 mapping:
	#   131072 (UP)    -> 1
	#   131074 (DOWN)  -> 2
	#   131078 (RIGHT) -> 4 + (16 if b_z else 32)
	#   131076 (LEFT)  -> 8 + (32 if b_z else 16)
	var mask := 0
	if _buf_up > 0.0:
		mask |= 1
	if _buf_down > 0.0:
		mask |= 2
	if _buf_right > 0.0:
		mask |= 4 + (16 if ent.b_z else 32)
	if _buf_left > 0.0:
		mask |= 8 + (32 if ent.b_z else 16)
	return mask


func _tick_idle_step(dt_scaled: int) -> void:
	_prev_draw_px = _curr_draw_px
	_prev_body_px = _curr_body_px
	_prev_anim_j = anim.j
	_prev_b_i = anim.b_i
	_prev_pose_a = _curr_pose_a
	_prev_pose_b = _curr_pose_b
	_state_just_changed = false
	_teleported_this_tick = false
	_tick_anim(dt_scaled)
	_curr_anim_j = anim.j
	_curr_b_i = anim.b_i
	var pp := _compute_pose_pair()
	_curr_pose_a = pp.x
	_curr_pose_b = pp.y
	_anim_stepped = (_curr_b_i != _prev_b_i or _curr_pose_b != _prev_pose_b or _curr_anim_j < _prev_anim_j)


func _process(delta: float) -> void:
	if flow_shake < 0:
		flow_shake = mini(0, flow_shake + int(roundf(delta * 1000.0)))
	elif flow_shake > 0:
		flow_shake = maxi(0, flow_shake - int(roundf(delta * 1000.0)))

	if active_run and map_w > 0:
		_buf_up = maxf(0.0, _buf_up - delta)
		_buf_down = maxf(0.0, _buf_down - delta)
		_buf_left = maxf(0.0, _buf_left - delta)
		_buf_right = maxf(0.0, _buf_right - delta)

		_scaled_ms_accum += minf(delta, 0.1) * 1000.0 * (900.0 / 1024.0)
		if _scaled_ms_accum > 150.0:
			_scaled_ms_accum = 150.0

		while _scaled_ms_accum >= 30.0:
			_scaled_ms_accum -= 30.0
			var mask := 0
			if is_bot:
				if mission_mode != 0 or sim_time_ms >= bot_reader.delay_ms:
					var bm := bot_reader.next_mask()
					if bm == -1:
						if state_id != 5:
							_enter_state(5)
							var I := AssetDb.i_a1_i_flat
							if I.size() >= 6 * 14:
								_setup_impulse(int(I[5 * 14 + 2]), int(I[5 * 14 + 3]), int(I[5 * 14 + 4]), int(I[5 * 14 + 5]), _p_ri(5))
						mask = 0
					else:
						mask = bm
				else:
					sim_time_ms += 30
					_tick_idle_step(30720)
					continue
			else:
				mask = _build_input_mask()
			step_30ms(mask)
			if not active_run:
				_scaled_ms_accum = 0.0
				break

		if active_run:
			_interp_alpha = clampf(_scaled_ms_accum / 30.0, 0.0, 1.0)
			position = get_interpolated_pos()
	elif not idle_paused and visible and map_w > 0 and anim.c_i == 229:
		_idle_ms_accum += minf(delta, 0.1) * 1000.0
		if _idle_ms_accum > 150.0:
			_idle_ms_accum = 150.0
		while _idle_ms_accum >= 30.0:
			_idle_ms_accum -= 30.0
			_tick_idle_step(30720)
		_interp_alpha = clampf(_idle_ms_accum / 30.0, 0.0, 1.0)

	queue_redraw()


func get_interpolated_pos() -> Vector2:
	if _anim_stepped and _prev_pivot_blending and not _curr_pivot_blending:
		var span := (256.0 - float(_prev_anim_j)) + float(_curr_anim_j)
		var alpha_split := clampf((256.0 - float(_prev_anim_j)) / maxf(span, 1.0), 0.01, 0.99)
		if _interp_alpha <= alpha_split:
			return _prev_draw_px.lerp(_prev_pivot_target_px, _interp_alpha / alpha_split)
		return _prev_pivot_target_px.lerp(_curr_draw_px, (_interp_alpha - alpha_split) / (1.0 - alpha_split))
	return _prev_draw_px.lerp(_curr_draw_px, _interp_alpha)


func get_camera_focus_pos() -> Vector2:
	## Invariant body-center camera target (exact GameEngine.java:10345-10346).
	## Never jumps by 48 px when ent.c_z flips between foot-anchor and hand-anchor!
	return _prev_body_px.lerp(_curr_body_px, _interp_alpha)


func _compute_body_px() -> Vector2:
	return Vector2(float(ent.o) * 32.0 / 1024.0, float(ent.p - 512) * 32.0 / 1024.0)


func step_30ms(input_mask: int) -> void:
	_prev_draw_px = _curr_draw_px
	_prev_body_px = _curr_body_px
	_prev_c_z = ent.c_z
	_prev_pivot_blending = _curr_pivot_blending
	_prev_pivot_target_px = _curr_pivot_target_px
	_prev_anim_j = anim.j
	_prev_b_i = anim.b_i
	_prev_pose_a = _curr_pose_a
	_prev_pose_b = _curr_pose_b

	var prev_state := state_id
	var prev_c_i := anim.c_i
	_teleported_this_tick = false
	sim_time_ms += 30
	bB = input_mask
	_m_ri(30)
	_check_flags_and_goal()
	if not is_bot and goal_triggered and mission_mode in [4, 5]:
		bB = 0
		return
	_tick_anim(30720)
	_tick_continuous_score()
	bB = 0

	# Consume buffered tap once it triggers a transition OR enters a buffered-input state (bit 64),
	# so g_rz (bB == 0 && (ent.Q & bit) != 0) works cleanly like J2ME!
	var st_flags := int(AssetDb.i_a1_i_flat[state_id * 14 + 8])
	if not is_bot:
		if state_id != prev_state or (input_mask != 0 and (st_flags & 64) != 0):
			_buf_up = 0.0
			_buf_down = 0.0
			_buf_left = 0.0
			_buf_right = 0.0

	_curr_draw_px = _compute_draw_px()
	_curr_body_px = _compute_body_px()
	_curr_pivot_blending = (anim.f != -1) and ((st_flags & 32) == 0) and (anim.c_z != anim.b_z)
	_curr_pivot_target_px = _compute_raw_anchor_px()
	_curr_anim_j = anim.j
	_curr_b_i = anim.b_i
	var pp := _compute_pose_pair()
	_curr_pose_a = pp.x
	_curr_pose_b = pp.y
	var state_changed := (state_id != prev_state)
	var clip_changed := (anim.c_i != prev_c_i)
	_state_just_changed = state_changed or clip_changed
	var draw_jump_px := _prev_draw_px.distance_to(_curr_draw_px)
	var pivot_jumped := (ent.c_z != _prev_c_z) and (draw_jump_px > 14.0) and not _curr_pivot_blending
	var snap_pos := _teleported_this_tick or pivot_jumped or (state_changed and draw_jump_px > 24.0 and not _curr_pivot_blending)
	if snap_pos:
		# Snap draw origin ONLY on true unblended teleports/pivots (e.g. ex=29 ledge drop, unblended ladder c_z flip, floor clamp)
		_prev_draw_px = _curr_draw_px
	elif _curr_pivot_blending and not _prev_pivot_blending:
		# Exact w=0.0 origin for blended pivot transitions (e.g. S67/S69->S2, S2->S56) so position stays locked to pose blend w
		_prev_draw_px = Vector2(float(anim.h) * 32.0 / 1024.0, float(anim.i) * 32.0 / 1024.0)
	if _state_just_changed:
		_anim_stepped = false
	else:
		_anim_stepped = (_curr_b_i != _prev_b_i or _curr_pose_b != _prev_pose_b or _curr_anim_j < _prev_anim_j)
	position = _curr_draw_px


func _compute_pose_pair() -> Vector2i:
	if AssetDb.i_a1_i_flat.is_empty() or AssetDb.h_a1_s.is_empty():
		return Vector2i(0, 0)
	var use_blend := anim.f != -1 and (AssetDb.i_a1_i_flat[state_id * 14 + 8] & 32) == 0
	var pose_b := int(AssetDb.h_a1_s[(anim.b_i % maxi(1, anim.a_i)) + anim.c_i]) if (anim.a_i > 0 and anim.c_i >= 0) else 0
	var pose_a := int(AssetDb.h_a1_s[(anim.f % maxi(1, anim.e)) + anim.g]) if (use_blend and anim.f >= 0 and anim.g >= 0) else pose_b
	return Vector2i(pose_a, pose_b)


func get_draw_pose_info() -> Dictionary:
	var use_blend := anim.f != -1 and (AssetDb.i_a1_i_flat[state_id * 14 + 8] & 32) == 0
	if not use_blend:
		return {"a": _curr_pose_b, "b": _curr_pose_b, "w": 0.0, "stepped": _anim_stepped}
	if not _anim_stepped:
		if _state_just_changed:
			var w_cut := clampf((float(_curr_anim_j) * _interp_alpha) / 256.0, 0.0, 1.0)
			return {"a": _curr_pose_a, "b": _curr_pose_b, "w": w_cut, "stepped": false}
		var w_same := clampf(lerpf(float(_prev_anim_j), float(_curr_anim_j), _interp_alpha) / 256.0, 0.0, 1.0)
		return {"a": _curr_pose_a, "b": _curr_pose_b, "w": w_same, "stepped": false}
	var span := (256.0 - float(_prev_anim_j)) + float(_curr_anim_j)
	var u := float(_prev_anim_j) + span * _interp_alpha
	if u < 256.0:
		return {"a": _prev_pose_a, "b": _prev_pose_b, "w": clampf(u / 256.0, 0.0, 1.0), "stepped": true}
	return {"a": _curr_pose_a, "b": _curr_pose_b, "w": clampf((u - 256.0) / 256.0, 0.0, 1.0), "stepped": true}


func _compute_raw_anchor_px() -> Vector2:
	var ox := ent.o + (ent.m if ent.c_z else 0)
	var oy := ent.p + (ent.n if ent.c_z else 0)
	return Vector2(float(ox) * 32.0 / 1024.0, float(oy) * 32.0 / 1024.0)


func _compute_draw_px() -> Vector2:
	var ox := ent.o
	var oy := ent.p
	if ent.c_z:
		ox += ent.m
		oy += ent.n
	if anim.f != -1 and (AssetDb.i_a1_i_flat[state_id * 14 + 8] & 32) == 0 and anim.c_z != anim.b_z:
		ox = (ox * anim.j + anim.h * (256 - anim.j)) >> 8
		oy = (oy * anim.j + anim.i * (256 - anim.j)) >> 8
	return Vector2(float(ox) * 32.0 / 1024.0, float(oy) * 32.0 / 1024.0)


func _draw() -> void:
	if AssetDb.i_a1_i_flat.is_empty():
		return
	var flip_flag := ent.b_z
	if (AssetDb.i_a1_i_flat[state_id * 14 + 8] & 4096) != 0 and ent.b_z != anim.a_z:
		flip_flag = not flip_flag
	var info := get_draw_pose_info()
	var mod := Color(0.65, 0.92, 1.0, 0.55) if ghost_mode else Color.WHITE
	KSceneRenderer.draw_object_interp(self, 0, int(info["a"]), int(info["b"]), float(info["w"]), Vector2.ZERO, 1024, not flip_flag, Rect2(), _skin_override, mod)


func _skin_override(cmd: int, params: PackedInt32Array) -> int:
	if (cmd >> 8) != 1:
		return int(params[2])
	var raw_ref := int(params[2])
	if raw_ref < 0:
		return raw_ref
	var sid := raw_ref >> 3
	var xform := raw_ref & 7

	# Exact GameEngine.a(int, int[]) mapping (var4 = 1 - by):
	#   skin_id == 0 -> BLAISE (k0 base sprites: red ponytail + bare midriff + v240 faces 76..79)
	#   skin_id == 1 -> PLAYMAN (c_idx == 0: orange spiky hair + blue eyes + full red shirt, hides ponytail)
	#   skin_id 2..9 -> Spike..Tung
	var skin_id := (1 - character_id) if (character_id == 0 or character_id == 1) else character_id

	# v240 exclusive facial expressions on base Blaise head
	if skin_id == 0 and sid == 25 and anim.n > sim_time_ms and anim.m >= 76 and anim.m <= 79:
		if xform == 0 or xform == 4:
			return (anim.m << 3) | xform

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
		return (sid << 3) | xform
	return raw_ref


# =============================================================================
# Faithful port of GameEngine.java physics (m_ri / h_rz / d_rz / P / StructC)
# =============================================================================

func _p_ri(st: int) -> int:
	var val := int(AssetDb.i_a1_i_flat[st * 14])
	return val if val >= 0 else 100 + (ent.w >> 3)


func _g_ri(tx: int, ty: int) -> int:
	return int(tiles[ty * map_w + tx]) if (tx >= 0 and ty >= 0 and tx < map_w and ty < map_h) else -1


func _h_ri(tx: int, ty: int) -> int:
	if tx >= 0 and ty >= 0 and tx < map_w and ty < map_h:
		var tv := int(tiles[ty * map_w + tx])
		return tv if tv <= 26 else 0
	return -1


func _abs_i(v: int) -> int:
	return -v if v < 0 else v


func _min_i(a: int, b: int) -> int:
	return a if a < b else b


func _isqrt(v: int) -> int:
	if v <= 0:
		return 0
	var res := 0
	var bit := 268435456
	var n := v
	while bit != 0:
		var t := res + bit
		res >>= 1
		if t <= n:
			n -= t
			res += bit
		bit >>= 2
	return res


func _hypot_approx(vx: int, vy: int) -> int:
	var ax_v := _abs_i(vx)
	var ay_v := _abs_i(vy)
	var mn := ax_v if ax_v < ay_v else ay_v
	var mx := ay_v if ax_v < ay_v else ax_v
	var ap := mn * 441 + mx * 1007
	if mx < (mn << 4):
		ap -= mx * 40
	return ap >> 10


func _m_ri(dt: int) -> void:
	var I := AssetDb.i_a1_i_flat
	var step_ms := 0
	var has_ext := false
	var do_tick := false
	ent.Q |= bB
	ent.u = ent.q
	ent.v = ent.r
	ent.a_i += dt
	if ent.a_i >= 30:
		step_ms = 30
		ent.a_i -= 30
		do_tick = true
	else:
		step_ms = ent.a_i
		do_tick = false

	_ray_update(step_ms)
	var free_move := false
	var prev_k := ent.k
	var prev_l := ent.l
	if probes[0].a_z or probes[1].a_z or probes[2].a_z:
		var update_vel := true
		if not probes[0].a_z or (probes[2].a_z and probes[0].g >= probes[2].g and (ent.c_z or probes[0].g != probes[2].g)):
			if probes[2].a_z and ((_is_grounded() and (not probes[1].a_z or probes[2].g < probes[1].g)) or not _is_grounded()):
				if probes[2].k != 0:
					ent.b_i = 2
					ent.k = probes[2].a_i + probes[2].c
					ent.l = probes[2].b_i + probes[2].d
					probes[0].k = 0
				else:
					free_move = true
					update_vel = false
			else:
				ent.b_i = 1
				ent.k = probes[1].a_i + probes[1].c - int(ent.g / 2)
				ent.l = probes[1].b_i + probes[1].d - int(ent.h / 2)
				probes[2].k = 0
				probes[0].k = 0
		elif probes[0].k != 0:
			if probes[0].k != 15 and probes[0].k != 16:
				ent.b_i = 0
				ent.k = probes[0].a_i + probes[0].c - ent.g
				ent.l = probes[0].b_i + probes[0].d - ent.h
				probes[2].k = 0
			else:
				ent.k = probes[0].a_i + probes[0].c - ent.g
				ent.l = probes[0].b_i + probes[0].d - ent.h
				update_vel = false
		else:
			free_move = true
			update_vel = false

		if update_vel:
			var pr := probes[ent.b_i]
			if pr.k not in [17, 14, 9, 8, 12, 11]:
				ent.q = int((ent.t * -pr.f) / 1024)
				ent.r = int((ent.t * pr.e) / 1024)
			else:
				var dot := int((ent.q * -pr.f + ent.r * pr.e) / 1024)
				ent.q = int((-dot * pr.f) / 1024)
				ent.r = int((dot * pr.e) / 1024)
				ent.t = -ent.t
		do_tick = true
	elif do_tick and not ent.a_z and _is_grounded():
		var active_pr := probes[0] if ent.c_z else probes[2]
		var slope := int(AssetDb.g_a1_i[active_pr.k]) if active_pr.k < AssetDb.g_a1_i.size() else 0
		var ref_x := (probes[0].a_i + probes[0].c - ent.g - ent.e) if ent.c_z else (probes[2].a_i + probes[2].c)
		var ref_y := (probes[0].b_i + probes[0].d - ent.h - ent.f) if ent.c_z else (probes[2].b_i + probes[2].d)
		if not ent.c_z or (probes[ent.b_i].k not in [11, 12] and probes[0].k not in [8, 9]):
			ent.k = ent.k + ent.i + int((ent.q * step_ms) / 1024)
			ent.l = int((slope * (ent.k - ref_x)) / 1024) + ref_y
		else:
			ent.l = ent.l + ent.j + int((ent.r * step_ms) / 1024)
			ent.k = ref_x
		ent.g += ent.e
		ent.h += ent.f
		ent.b_i = 0 if ent.c_z else 2
	elif do_tick:
		free_move = true

	if free_move:
		ent.k = ent.k + ent.i + int((ent.q * step_ms) / 1024)
		ent.l = ent.l + ent.j + int((ent.r * step_ms) / 1024)
		ent.g += ent.e
		ent.h += ent.f

	if do_tick:
		if ent.a_z:
			ent.g -= (ent.k - prev_k)
			ent.h -= (ent.l - prev_l)
		ent.i = 0
		ent.j = 0
		ent.e = 0
		ent.f = 0

	if _is_grounded():
		ent.P = 65536

	var flags := int(I[state_id * 14 + 8])
	var tr_dt := state_timer if (state_timer > 0 and state_timer < dt) else dt

	var guard := 0
	while guard < 12:
		guard += 1
		if _h_rz(tr_dt):
			flags = int(I[state_id * 14 + 8])
			if ent.d_z and (flags & 2048) == 0:
				ent.b_z = not ent.b_z
			ent.d_z = (flags & 16) != 0
			ent.Q = ent.Q if (flags & 64) != 0 else 0
			_apply_enter_x(int(I[state_id * 14 + 9]))
			_setup_impulse(int(I[state_id * 14 + 2]), int(I[state_id * 14 + 3]), int(I[state_id * 14 + 4]), int(I[state_id * 14 + 5]), _p_ri(state_id))
			ent.c_z = (flags & 1) != 0
			do_tick = true

		ent.O = mini(65536, ent.O + 20 * dt)
		ent.P = mini(65536, ent.P + 11 * dt)

		if state_timer == 0 or do_tick:
			_tick_x_motion(ent.x, 30)
			_tick_impulse(ent.z, 30, 30)
			ent.E = mini(ent.F, ent.E + 30)
			if (flags & 2) != 0 or ((flags & 4) != 1 and not _is_grounded()):
				probes[0].k = 0
				probes[2].k = 0
				has_ext = true

			var ax_ext := int((ent.c_i * 30) / 1024) if has_ext else 0
			var ay_ext := int((ent.d_i * 30) / 1024) if has_ext else 0
			var dvx := ent.M + ax_ext
			var dvy := ent.N + ay_ext

			if _is_grounded():
				var spd := _hypot_approx(ent.q, ent.r)
				var c_idx := int(AssetDb.c_a1_i[probes[ent.b_i].k])
				var up_bias := 1 if ent.r > 0 else 0
				var e_val := int(AssetDb.e_a1_i[c_idx + (1 - up_bias)])
				var max_acc_spd := int((3400 * e_val) / 1024)
				if int((ent.q * ent.M + ent.r * ent.N) / 1024) > 0:
					if spd > max_acc_spd and spd > 0:
						var drag := int(AssetDb.d_a1_i[c_idx >> 1])
						dvx -= int((drag * ent.q) / spd)
						dvy -= int((drag * ent.r) / spd)
					else:
						var step_s := maxi(1, int(max_acc_spd / 12))
						var f_idx := _min_i(int(spd / step_s), 11)
						dvx = int((dvx * int(AssetDb.f_a1_i[f_idx])) / 1024)
						dvy = int((dvy * int(AssetDb.f_a1_i[f_idx])) / 1024)

			ent.q += dvx
			ent.r += dvy

			if _is_grounded():
				var cap := 3400 if probes[ent.b_i].f == -1024 else (5250 if _abs_i(probes[ent.b_i].e) == 1024 else 4000)
				var spd_sq := ent.q * ent.q + ent.r * ent.r
				if spd_sq > cap * cap:
					var sq := maxi(1, _isqrt(spd_sq))
					ent.q = int((ent.q * cap) / sq)
					ent.r = int((ent.r * cap) / sq)
			elif ent.r > 17300:
				ent.r = 17300

			ent.t = ent.q
			if not ent.d_z:
				if not ent.a_z:
					if ent.q > 0:
						ent.b_z = true
					elif ent.q < 0:
						ent.b_z = false
			if (flags & 2048) != 0 and not ent.d_z:
				ent.b_z = not ent.b_z

		if do_tick:
			ent.m = ent.g
			ent.n = ent.h
			ent.o = ent.k
			ent.p = ent.l
		else:
			ent.m = ent.g + int((ent.e * step_ms) / 30)
			ent.n = ent.h + int((ent.f * step_ms) / 30)
			ent.o = ent.k + int((ent.i * step_ms) / 30) + int((ent.q * step_ms) / 1024)
			ent.p = ent.l + int((ent.j * step_ms) / 30) + int((ent.r * step_ms) / 1024)

		var col_x := clampi(ent.o >> 10, 0, maxi(0, map_w - 1))
		var floor_lim := int(lowest_solid[col_x]) << 10
		if ent.p + ent.n > floor_lim + 2048:
			ent.l = floor_lim - 2048
			ent.p = floor_lim - 2048
			_teleported_this_tick = true
			_enter_state(11)

		if _p_ri(state_id) != 0 or int(I[state_id * 14 + 1]) == -1:
			break


func _enter_state(new_state: int) -> void:
	var I := AssetDb.i_a1_i_flat
	var old_state := state_id
	var sc_type := int(I[old_state * 14 + 12])
	var sc_val := int(I[old_state * 14 + 13])
	var next_sc_type := int(I[new_state * 14 + 12])

	if not is_bot:
		if _cont_rate > 0 and new_state != _cont_state:
			if next_sc_type == 0:
				_reset_continuous_score()
			else:
				_finalize_continuous_score()
		if sc_type in [1, 3]:
			_award_score(sc_val, sc_type == 3, old_state)

	match new_state:
		20: bC |= 1
		48: bC |= 2
		62: bC |= 8
		67: bC |= 4
		69: bC |= 16
		123: bC |= 32
		125: bC |= 64

	state_id = new_state
	state_timer = _p_ri(new_state)
	if not is_bot and STATE_TO_MOVE_ID.has(state_id):
		var entered_mid := int(STATE_TO_MOVE_ID[state_id])
		performed_moves[entered_mid] = int(performed_moves.get(entered_mid, 0)) + 1
	if (int(I[state_id * 14 + 8]) & 32768) != 0:
		ent.w = ent.v

	var clip_off := int(I[state_id * 14 + 6])
	if clip_off != -1:
		_set_anim(clip_off, state_timer, int(I[state_id * 14 + 7]))

	if not is_bot:
		var new_sc_type := int(I[state_id * 14 + 12])
		var new_sc_val := int(I[state_id * 14 + 13])
		if new_sc_type == 0:
			_reset_continuous_score()
			stumbled.emit()
			_drop_flow()
			if AudioManager != null:
				AudioManager.play_sfx(3)
			if InputHelper != null:
				InputHelper.vibrate(45, 0.6)
		elif new_sc_type in [2, 5]:
			# Exact GameEngine.k() (L8148-8155): continuous per-tick scoring while climbing/sliding!
			_cont_rate = maxi(0, new_sc_val)
			_cont_state = state_id
			_cont_accum_total = 0
			_gain_flow(120)
		elif new_sc_type == 4:
			_gain_flow(60)


func _tick_continuous_score() -> void:
	if is_bot or _cont_rate <= 0:
		return
	if state_id != _cont_state:
		_finalize_continuous_score()
		return
	var I := AssetDb.i_a1_i_flat
	var sc_type := int(I[state_id * 14 + 12]) if (state_id * 14 + 12) < I.size() else -1
	# Exact GameEngine.aF() (line 8217): col12==2 always scores; col12==5 (wall climb) scores while moving UP (ent.r < 0)
	if sc_type != 5 or ent.r < 0:
		var gained := _cont_rate * flow_multiplier
		if gained > 0:
			score += gained
			_cont_accum_total += gained
		_gain_flow(8)


func _finalize_continuous_score() -> void:
	if _cont_accum_total > 0 and not is_bot:
		var mid := int(STATE_TO_MOVE_ID.get(_cont_state, 33))
		trick_performed.emit(mid, _cont_accum_total, flow_value)
	_reset_continuous_score()


func _award_score(pts: int, is_flip: bool, st: int) -> void:
	var gained := maxi(0, pts) * flow_multiplier
	if gained > 0:
		score += gained
	_gain_flow(260 if is_flip else maxi(80, pts * 2))
	var mid := int(STATE_TO_MOVE_ID.get(st, 33))
	performed_moves[mid] = int(performed_moves.get(mid, 0)) + 1
	if gained > 0:
		trick_performed.emit(mid, gained, flow_value)
	if pts >= 50:
		_trigger_expr(79 if (flow_value >> 10) >= 3 else 78, 350, true)
	if pts >= 100 and AudioManager != null:
		AudioManager.play_sfx(2)


func _gain_flow(amount: int) -> void:
	var old_tier := flow_value >> 10
	flow_value = mini(5120, flow_value + amount)
	var new_tier := flow_value >> 10
	if new_tier > old_tier:
		flow_shake = 400
	flow_changed.emit(flow_value, new_tier)


func _drop_flow() -> void:
	var old_val := flow_value
	var old_tier := flow_value >> 10
	flow_value = maxi(0, flow_value - 2048)
	var new_tier := flow_value >> 10
	if old_tier > new_tier:
		flow_shake = -400
		flow_lost.emit(old_val, flow_value)
	flow_changed.emit(flow_value, new_tier)


func _h_rz(dt: int) -> bool:
	var I := AssetDb.i_a1_i_flat
	var st := state_id
	while st != -1:
		var parent := int(I[st * 14 + 10])
		var tr_off := int(I[st * 14 + 11])
		if tr_off != -1:
			var cnt := int(I[tr_off])
			for i in range(cnt):
				var cond := int(I[tr_off + i * 2 + 1])
				if _d_rz(cond & 0xFF):
					var c1 := cond >> 8
					if c1 == 0 or (_d_rz(c1 & 0xFF) and ((c1 >> 8) == 0 or (_d_rz((c1 >> 8) & 0xFF) and ((c1 >> 16) == 0 or _d_rz((c1 >> 16) & 0xFF))))):
						_enter_state(int(I[tr_off + i * 2 + 2]))
						return true
		st = parent

	if state_timer != -1:
		state_timer = (state_timer - dt) if (state_timer - dt >= 0) else -2
		if state_timer == -2 and int(I[state_id * 14 + 1]) != -1:
			_enter_state(int(I[state_id * 14 + 1]))
			return true
	return false


func _is_grounded() -> bool:
	if not ent.c_z:
		var k := probes[2].k
		return k != 0 and k != 17 and k != 9 and k != 8
	var k0 := probes[0].k
	return k0 in [12, 11, 9, 8, 17]


func _apply_enter_x(kind: int) -> void:
	ent.x = kind
	ent.y = 0
	ent.i = 0
	ent.j = 0
	ent.e = 0
	ent.f = 0
	var use_head := probes[ent.b_i].b_z
	var px := ent.k + (ent.g if use_head else 0)
	var py := ent.l + (ent.h if use_head else 0)
	var pr := probes[0] if use_head else probes[2]
	if pr.k != 0:
		px -= pr.c
		py -= pr.d
	if kind == 25:
		px += ent.g
		py += ent.h
	var tx := _div_floor(px, 10, not ent.b_z)
	var ty := py >> 10
	if kind == 2:
		tx += 1 if ent.b_z else -1
		ty += 1
	elif kind == 23:
		tx += 1 if ent.b_z else -1
	elif kind == 27:
		tx += 1 if ent.b_z else 0
	elif kind == 25:
		ty += 1
	var wx := tx << 10
	var wy := ty << 10
	match kind:
		0, 4, 25:
			ent.a_z = true
			if kind == 0:
				ent.g = (wx - 1 - ent.k) if ent.b_z else (wx + 1025 - ent.k)
				ent.h = wy + 1 - ent.l
			else:
				ent.g = 0
				ent.h = -1536
				ent.k = (wx - 1) if ent.b_z else (wx + 1025)
				ent.l = wy + 1537
			_snap_wall(ent.b_z, wx, wy)
		1:
			ent.l += 3
			probes[2].k = 0
			probes[0].k = 0
		2, 5:
			ent.a_z = true
			ent.g = 0
			ent.h = -1536
			ent.k = (wx - 1) if ent.b_z else (wx + 1025)
			ent.l = wy + 1537
			_snap_wall(ent.b_z, wx, wy)
		3:
			ent.a_z = true
		6:
			ent.k += ent.g
			ent.l += ent.h
			ent.g = 0
			ent.h = -10
		7:
			ent.g = 0
			ent.h = -10
		8:
			ent.y = ent.l
			ent.a_z = true
		9:
			ent.a_z = true
			ent.g = 0
			ent.h = -1536
			ent.k = (wx + 767) if ent.b_z else (wx + 257)
			ent.l = wy + 1537
		10, 16, 17:
			pass
		11:
			ent.k += ent.g
			ent.l += ent.h + 1536
			ent.g = 0
			ent.h = -1536
		13:
			ent.l -= 384
			ent.h += 384
		14:
			ent.i = 192 if ent.b_z else -192
			ent.j = 96
			ent.g -= 192 if ent.b_z else -192
			ent.h -= 96
		15:
			_snap_wall(ent.b_z, wx, wy)
		18:
			ent.a_z = true
			ent.g = 0
			ent.h = -1536
			ent.k = (wx - 1) if ent.b_z else (wx + 1025)
			ent.l = wy + 1536
			_snap_wall(ent.b_z, wx, wy)
		19:
			ent.l -= 64
		20:
			ent.a_z = true
			ent.g = 0
			var sub := ent.k & 1023
			if sub > 32 and sub < 992:
				var off := 256 if sub >= 512 else 768
				if sub < 512 and not ent.b_z:
					off = -(1024 - off)
				_snap_wall(ent.b_z, wx - off, wy)
			else:
				_snap_wall(ent.b_z, wx, wy)
		21, 22:
			ent.a_z = true
			ent.g = 0
			ent.l = (ent.l + 512) if kind == 21 else (wy + 1536)
			var sgn := 1 if ent.b_z else -1
			probes[0].a_i = ent.k
			probes[0].b_i = ent.h
			probes[0].c = 0
			probes[0].e = 1024 * sgn
			probes[0].f = 0
			probes[0].k = 9 - (1 if ent.b_z else 0)
		23:
			ent.a_z = true
			ent.g = 0
			ent.k = (wx - 1) if ent.b_z else (wx + 1025)
			_snap_wall(ent.b_z, wx, wy)
		24:
			ent.h = -1536
			ent.l = wy + 1536
			if _abs_i(ent.k - wx) >= 1024 or _abs_i(ent.k - wx) == 0:
				ent.k += 1 if ent.b_z else -1
			_snap_floor_bar(false, wx, wy)
		26, 27:
			if kind == 27:
				ent.k = wx
			ent.a_z = false
			ent.l = wy
			_solve_horiz(probes[2], wx, wy, 0, 0, 1024, 0, true)
			probes[0].k = 0
		29:
			ent.h = -1536
			ent.l += 1536
			ent.k += 1024 if ent.b_z else -1024
			ent.a_z = false
			probes[2].k = 0
			probes[0].k = 0
			_teleported_this_tick = true
		30:
			ent.k = wx + (1 if ent.b_z else 1023)
			ent.a_z = false
			ent.l = wy - 2
			_solve_horiz(probes[2], ent.k, wy - 2, 0, 0, 1024, 0, true)
			probes[0].k = 0
		_:
			ent.g = 0
			ent.h = -1536
			ent.a_z = false


func _tick_x_motion(kind: int, dt: int) -> void:
	var crossed_mid := ent.E <= int(ent.F / 2) and ent.E + dt > int(ent.F / 2)
	if kind == 8:
		if ent.E == ent.F:
			ent.l = ent.y - 1537
	elif kind == 12:
		if crossed_mid:
			ent.j = -160
			ent.h += 160
	elif kind == 16 or kind == 17:
		if ent.E < ent.F and ent.F > 0:
			var ang := int((128 * ent.E) / ent.F) + (128 if kind == 17 else 0)
			var sgn := 1 if ent.b_z else -1
			ent.e = -ent.g + sgn * ((1536 * int(AssetDb.sin_lut_1024[ang & 511])) >> 10)
			ent.f = -ent.h - ((1536 * int(AssetDb.sin_lut_1024[(ang + 128) & 511])) >> 10)


func _setup_impulse(kind: int, b: int, c: int, d: int, dur: int) -> void:
	ent.z = kind
	ent.B = b
	ent.C = c
	ent.D = d
	ent.F = dur
	ent.E = 0
	ent.G = 0
	match kind:
		1:
			ent.G = 100 if ent.b_z else -100
			ent.H = int(((ent.G - ent.q) * 1024) / maxi(1, ent.F))
			ent.I = ent.q
		4, 12:
			ent.C = -ent.C if ent.C > 0 else 0
		5:
			ent.H = 1536
		13:
			ent.H = ent.q
			ent.I = ent.r
		19:
			ent.F = 1000


func _tick_impulse(kind: int, dt: int, dt2: int) -> void:
	var direct_world := false
	ent.M = 0
	ent.K = 0
	ent.N = 0
	ent.L = 0
	var fire := false
	if kind in [4, 9, 10, 20, 21]:
		fire = (ent.E == 0)
	elif kind in [11, 12, 13]:
		fire = (ent.E <= ent.D and ent.E + dt2 > ent.D)

	match kind:
		0, 15:
			if ent.E == 0:
				var sq_src := 1505536 if kind == 15 else (ent.q * ent.q + ent.r * ent.r)
				var mag := maxi(ent.B, (_isqrt(sq_src) * ent.C) >> 10)
				if kind == 15:
					mag = (mag * ent.P) >> 16
					ent.P -= 9050
				else:
					mag = (mag * ent.O) >> 16
					if ent.O < 35000:
						ent.O = 35000
				if ent.D == 1:
					ent.K = ((265 * mag) >> 10) * (1 if ent.b_z else -1)
					ent.L = -((989 * mag) >> 10)
				else:
					ent.K = ((658 * mag) >> 10) * (1 if ent.b_z else -1)
					ent.L = -((784 * mag) >> 10)
				if kind == 15 and ent.r > 0:
					ent.L += ((ent.r * 500) >> 10) - 100
				ent.q = 0
				ent.r = 0
		1:
			if ent.E < ent.F:
				var v0 := ent.I + ent.H * ent.E
				var v1 := ent.I + ent.H * _min_i(ent.E + dt, ent.F)
				ent.K = int((v1 - v0) / 1024)
			else:
				ent.M = -ent.q
				ent.N = -ent.r
				direct_world = true
		2:
			if ent.E == 0:
				ent.q = 0
				ent.r = 0
				ent.K = ent.B if ent.b_z else -ent.B
		3:
			if ent.E == 0 and ent.F > 0:
				ent.K = int((ent.g * 1024) / ent.F)
				ent.L = int(((ent.h + 1536) * 1024) / ent.F)
			elif ent.E == ent.F:
				ent.K = -ent.q
				ent.L = -ent.r
				ent.k += ent.g
				ent.l += 1536 + ent.h
				ent.g = 0
				ent.h = -1536
		5:
			if ent.E == 0 and ent.F > 0:
				ent.K = int(((1 if ent.b_z else -1) * ent.B * 1024) / ent.F)
				ent.L = int((-ent.H * 1024) / ent.F)
			elif ent.E == ent.F:
				ent.K = -ent.q
				ent.L = -ent.r
		6:
			if ent.E == 0:
				ent.K = -ent.q
				ent.L = -ent.r
		7:
			ent.K = -ent.q + int((ent.q * ent.B) / 1024)
		8:
			ent.K = (_abs_i(ent.q) - ent.B) * (-1 if ent.b_z else 1)
		9, 20:
			if fire:
				if kind == 9:
					ent.r = 0
				ent.K = ent.B if ent.b_z else -ent.B
				ent.L = ent.C
		10, 11:
			if fire:
				ent.K = (ent.B if ent.b_z else -ent.B) - ent.q
				ent.L = ent.C - ent.r
		12:
			if ent.E < ent.D:
				ent.L = -int((ent.d_i * dt) / 1024)
			if fire:
				var rv := ent.r
				var disc := rv * rv - (int((rv * rv) / 1024) + 17600 * ent.C)
				ent.K = ent.B if ent.b_z else -ent.B
				ent.L = -rv - _isqrt(maxi(0, disc))
		4:
			if fire:
				var rv4 := ent.r
				var disc4 := rv4 * rv4 - (int((rv4 * rv4) / 1024) + 17600 * ent.C)
				ent.K = ent.B if ent.b_z else -ent.B
				ent.L = -rv4 - _isqrt(maxi(0, disc4))
		13:
			if ent.E < ent.D and not fire:
				ent.K = -ent.q
				ent.L = -ent.r - int((ent.d_i * dt) / 1024)
			elif fire:
				ent.K = ent.B if ent.b_z else -ent.B
				ent.L = ent.C
		14:
			if ent.E == 0:
				ent.K = (_abs_i(ent.q) - ((_abs_i(ent.q) + ent.B) >> 1)) * (-1 if ent.b_z else 1)
				ent.L = _abs_i(ent.r) - ((_abs_i(ent.r) + ent.C) >> 1)
		16:
			if ent.E == 0:
				ent.K = 256 if ent.b_z else -256
				ent.L = 0
		17:
			if ent.E == 0:
				ent.K = -ent.q
			if ent.r > ent.C:
				ent.L = maxi(-ent.B, ent.C - ent.r)
		18:
			if ent.E == 0:
				ent.K = -ent.q
		19:
			if ent.E > 100:
				var cnt := int(ent.E / 100)
				ent.K = cnt * (ent.B if ent.b_z else -ent.B)
				ent.E -= 100 * cnt
		21:
			if fire:
				ent.K = ent.B if ent.b_z else -ent.B
				ent.L = ent.C
				var pr := probes[ent.b_i]
				var mx := int((-pr.f * ent.K) / 1024) + int((pr.e * ent.L) / 1024)
				var my := int((pr.e * ent.K) / 1024) + int((pr.f * ent.L) / 1024)
				ent.M = mx - ent.q
				ent.N = my - ent.r
				direct_world = true

	if not direct_world:
		if probes[ent.b_i].k != 0 and kind >= 19:
			var pr2 := probes[ent.b_i]
			ent.M = int((-pr2.f * ent.K) / 1024) + int((pr2.e * ent.L) / 1024)
			ent.N = int((pr2.e * ent.K) / 1024) + int((pr2.f * ent.L) / 1024)
		elif kind < 19:
			ent.M = ent.K
			ent.N = ent.L


func _ray_update(dt: int) -> void:
	var nx := ent.k + ent.i + int((ent.q * dt) / 1024)
	var ny := ent.l + ent.j + int((ent.r * dt) / 1024)
	var flags := int(AssetDb.i_a1_i_flat[state_id * 14 + 8])
	if (flags & 8) == 0:
		var eg := ent.g + ent.e
		var eh := ent.h + ent.f
		var do_corner := true
		if (flags & 128) == 0:
			probes[2].a_z = _cast_ray(probes[2], ent.k, ent.l, nx, ny, not ent.c_z, true, false, ent.b_z)
			probes[1].a_z = _cast_ray(probes[1], ent.k + int(ent.g / 2), ent.l + int(ent.h / 2), nx + int(eg / 2), ny + int(eh / 2), false, false, true, ent.b_z)
			probes[0].a_z = (not ent.a_z) and _cast_ray(probes[0], ent.k + ent.g, ent.l + ent.h, nx + eg, ny + eh, ent.c_z, false, false, ent.b_z)
		elif ent.c_z:
			probes[2].a_z = false
			probes[1].a_z = false
			probes[0].a_z = (not ent.a_z) and _cast_ray(probes[0], ent.k + ent.g, ent.l + ent.h, nx + eg, ny + eh, true, false, false, ent.b_z)
		else:
			probes[2].a_z = _cast_ray(probes[2], ent.k, ent.l, nx, ny, true, true, false, ent.b_z)
			probes[1].a_z = false
			probes[0].a_z = false
			do_corner = false

		if (flags & 256) != 0 and not probes[0].a_z and not ent.a_z and do_corner:
			probes[0].a_z = _cast_ray(probes[0], ent.k + ent.g, ent.l + ent.h, nx + eg + (32 if ent.b_z else -32), ny + eh, ent.c_z, false, false, ent.b_z)
			if (probes[0].a_z and probes[0].k != 11 and probes[0].k != 12) or probes[0].h == 1:
				probes[0].a_z = false
	else:
		probes[2].a_z = false
		probes[1].a_z = false
		probes[0].a_z = false

	if probes[2].a_z:
		var dx2 := ent.k - probes[2].a_i
		var dy2 := ent.l - probes[2].b_i
		probes[2].g = dx2 * dx2 + dy2 * dy2
	if probes[1].a_z:
		var dx1 := ent.k + int(ent.g / 2) - probes[1].a_i
		var dy1 := ent.l + int(ent.h / 2) - probes[1].b_i
		probes[1].g = dx1 * dx1 + dy1 * dy1
	if probes[0].a_z:
		var dx0 := ent.k + ent.g - probes[0].a_i
		var dy0 := ent.l + ent.h - probes[0].b_i
		probes[0].g = dx0 * dx0 + dy0 * dy0


func _ceil_grid(v: int, sh: int, pos_dir: bool) -> int:
	return (((v - 1) >> sh) + 1) << sh if pos_dir else ((v >> sh) << sh)


func _div_floor(v: int, sh: int, pos_dir: bool) -> int:
	return ((v - 1) >> sh) if pos_dir else (v >> sh)


func _cast_ray(pr: ProbeC, x0: int, y0: int, x1: int, y1: int, track_surf: bool, is_foot: bool, is_mid: bool, facing_r: bool) -> bool:
	var cx := x0
	var cy := y0
	var hy_x := x0
	var hy_y := y0
	var vx_x := x0
	var vx_y := y0
	var dx := x1 - x0
	var dy := y1 - y0
	var sx := 1024 if dx >= 0 else -1024
	var sy := 1024 if dy >= 0 else -1024
	var prev_tx := _div_floor(x0, 10, dx > 0)

	if dy != 0:
		hy_y = _ceil_grid(y0, 10, dy > 0)
		hy_x = int((dx * (hy_y - y0)) / dy) + x0
	if dx != 0:
		vx_x = _ceil_grid(x0, 10, dx > 0)
		vx_y = int((dy * (vx_x - x0)) / dx) + y0

	var guard := 0
	while (cx != x1 or cy != y1) and guard < 24:
		guard += 1
		var step_h := false
		var step_v := false
		var ox := cx
		var oy := cy
		if dx == 0 or (dy != 0 and _abs_i(x0 - hy_x) <= _abs_i(x0 - vx_x) and _abs_i(y0 - hy_y) <= _abs_i(y0 - vx_y)):
			cx = hy_x
			cy = hy_y
			step_h = true
		if dy == 0 or (dx != 0 and _abs_i(x0 - hy_x) >= _abs_i(x0 - vx_x) and _abs_i(y0 - hy_y) >= _abs_i(y0 - vx_y)):
			cx = vx_x
			cy = vx_y
			step_v = true

		if step_h:
			hy_y += sy
			hy_x = int((dx * (hy_y - y0)) / dy) + x0
		if step_v:
			vx_x += sx
			vx_y = int((dy * (vx_x - x0)) / dx) + y0

		if _abs_i(cx - x0) > _abs_i(x1 - x0) or _abs_i(cy - y0) > _abs_i(y1 - y0):
			cx = x1
			cy = y1

		var check_y := oy if (step_h and step_v) else cy
		var hit_surf := false
		var hit_tile := false
		var tx := _div_floor(cx, 10, dx > 0)
		var ty := _div_floor(cy, 10, dy > 0)
		var wx := tx << 10
		if track_surf and ((is_foot and (tx != prev_tx or pr.h == 13 or pr.h == 14)) or not is_foot) and pr.k != 0:
			hit_surf = _check_surface_transition(pr, cx - wx, tx, ty, dx, is_foot, facing_r)

		if not hit_surf or pr.k == 0:
			while true:
				tx = _div_floor(cx, 10, dx > 0)
				ty = _div_floor(check_y, 10, dy > 0)
				wx = tx << 10
				var wy := ty << 10
				var tv := _g_ri(tx, ty)
				if _check_tile_contact(pr, wx, wy, ox - wx, oy - wy, cx - wx, check_y - wy, tv, track_surf, is_foot, is_mid):
					pr.h = tv
					pr.i = tx
					pr.j = ty
					hit_tile = true
				if hit_tile or check_y == cy:
					break
				check_y = cy

		if hit_tile or hit_surf:
			return true
		prev_tx = tx
	return false


func _check_surface_transition(pr: ProbeC, lx: int, tx: int, ty: int, dx: int, is_foot: bool, facing_r: bool) -> bool:
	if is_foot:
		var base := 22 * pr.k if (pr.k not in [0, 17, 11, 12, 13, 14, 15, 16]) else 0
		var t0 := maxi(0, _g_ri(tx, ty))
		var t1 := maxi(0, _g_ri(tx, ty + 1))
		var b0 := int(AssetDb.b_a1_i[base + int(AssetDb.a_a1_i[t0])]) if t0 < AssetDb.a_a1_i.size() else 0
		var b1 := int(AssetDb.b_a1_i[base + int(AssetDb.a_a1_i[t1])]) if t1 < AssetDb.a_a1_i.size() else 0
		var k0 := int(AssetDb.b_a1_i[base + int(AssetDb.a_a1_i[t0]) + 1]) if (b0 & (1 if dx > 0 else 4)) != 0 else 0
		var k1 := int(AssetDb.b_a1_i[base + int(AssetDb.a_a1_i[t1]) + 1]) if (b1 & (2 if dx > 0 else 8)) != 0 else 0
		var res_k := k0
		var res_t := t0
		if not ((dx > 0 and k0 == 8) or (dx < 0 and k0 == 9)) and k1 != 0:
			res_k = k1
			res_t = t1
			ty += 1
		if ((res_t == 14 or res_t == 26) and lx > 768) or ((res_t == 13 or res_t == 26) and lx < 256):
			pr.a_i = (tx << 10) + lx
			pr.b_i = (ty << 10) + 1024
			pr.c = 0; pr.d = -1; pr.e = 0; pr.f = -1024
			pr.k = 1; pr.h = res_t; pr.i = tx; pr.j = ty
			return true
		if pr.k != res_k or (b0 != 0 and b1 != 0):
			var wx := tx << 10
			var wy := ty << 10
			var off_x := 4 if dx > 0 else -4
			match res_k:
				0: pr.k = 0
				1: _solve_horiz(pr, wx, wy, lx, 0, 1024, 0, true)
				6: _solve_slope(pr, wx, wy, lx + off_x, 0, lx + off_x, 1024, 1024, false)
				7: _solve_slope(pr, wx, wy, lx + off_x, 0, lx + off_x, 1024, 1024, true)
				10: _solve_horiz(pr, wx, wy, lx, 0, 1024, 512, true)
			if res_k != 8 and res_k != 9:
				pr.h = res_t; pr.i = tx; pr.j = ty
				return true
	else:
		var t_a := 0
		var t_b := 0
		if pr.k == 8 or pr.k == 9:
			t_a = _g_ri(tx + (1 if facing_r else -1), ty)
			t_b = _g_ri(tx + (1 if facing_r else -1), ty + 1)
		elif pr.k == 17:
			t_a = _g_ri(tx, ty)
		var ok := (
			(((t_a == 5 and t_b == 17) or t_a == 17) and pr.k == 8)
			or (((t_a == 6 and t_b == 18) or t_a == 18) and pr.k == 9)
			or (t_a == 19 and pr.k == 17)
		)
		if not ok:
			pr.k = 0
			return true
	return false


func _check_tile_contact(pr: ProbeC, wx: int, wy: int, x0: int, y0: int, x1: int, y1: int, tv: int, s: bool, f: bool, m: bool) -> bool:
	match tv:
		1:
			return (_solve_horiz(pr, wx, wy, x0, y0, y1, 0, true)
				or _solve_horiz(pr, wx, wy, x0, y0, y1, 1024, false)
				or _solve_vert(pr, wx, wy, x0, y0, x1, 0, true)
				or _solve_vert(pr, wx, wy, x0, y0, x1, 1024, false))
		2:
			return (s or m) and _solve_vert(pr, wx, wy, x0, y0, x1, 0, true)
		3:
			return (s or f) and _solve_horiz(pr, wx, wy, x0, y0, y1, 0, true)
		4:
			return (s or m) and _solve_vert(pr, wx, wy, x0, y0, x1, 1024, false)
		5:
			return ((s and _solve_horiz(pr, wx, wy, x0, y0, y1, 0, true))
				or (not f and not m and _solve_corner(pr, wx, wy, x0, y0, x1, y1, 512, 511, false))
				or (s and _solve_vert(pr, wx, wy, x0, y0, x1, 0, true)))
		6:
			return ((s and _solve_horiz(pr, wx, wy, x0, y0, y1, 0, true))
				or (not f and not m and _solve_corner(pr, wx, wy, x0, y0, x1, y1, 512, 511, true))
				or (s and _solve_vert(pr, wx, wy, x0, y0, x1, 1024, false)))
		7:
			return s and _solve_slope(pr, wx, wy, x0, y0, x1, y1, 1024, false)
		8:
			return s and _solve_slope(pr, wx, wy, x0, y0, x1, y1, 1024, true)
		13:
			if not f and not m and (_solve_corner(pr, wx, wy, x0, y0, x1, y1, 256, 511, false) or _solve_corner_off(pr, wx, wy, x0, y0, x1, y1, 256, 511, 768, true)):
				return true
			return (_solve_vert(pr, wx, wy, x0, y0, x1, 0, true)
				or _solve_vert(pr, wx, wy, x0, y0, x1, 256, false)
				or _solve_ledge_seg(pr, wx, wy, x0, y0, y1, 256, 0, true)
				or _solve_ledge_seg(pr, wx, wy, x0, y0, y1, 256, 0, false))
		14:
			if not f and not m and (_solve_corner(pr, wx, wy, x0, y0, x1, y1, 256, 511, true) or _solve_corner_off(pr, wx, wy, x0, y0, x1, y1, 256, 511, 768, false)):
				return true
			return (_solve_vert(pr, wx, wy, x0, y0, x1, 1024, false)
				or _solve_vert(pr, wx, wy, x0, y0, x1, 768, true)
				or _solve_ledge_seg(pr, wx, wy, x0, y0, y1, 256, 768, true)
				or _solve_ledge_seg(pr, wx, wy, x0, y0, y1, 256, 768, false))
		17:
			return s and _solve_vert(pr, wx, wy, x0, y0, x1, 0, true)
		18:
			return s and _solve_vert(pr, wx, wy, x0, y0, x1, 1024, false)
		19:
			return ((not f and not m and _solve_horiz(pr, wx, wy, x0, y0, y1, 0, false))
				or (not f and not m and _solve_horiz(pr, wx, wy, x0, y0, y1, 0, true))
				or (s and _solve_horiz(pr, wx, wy, x0, y0, y1, 0, true)))
		20:
			return s and f and _solve_horiz(pr, wx, wy, x0, y0, y1, 0, true)
		21:
			return (_solve_horiz(pr, wx, wy, x0, y0, y1, 256, false)
				or _solve_horiz(pr, wx, wy, x0, y0, y1, 0, true)
				or _solve_thin_vert(pr, wx, wy, x0, y0, x1, 256, true)
				or _solve_thin_vert(pr, wx, wy, x0, y0, x1, 256, false))
		22:
			return not f and not m and _solve_pole(pr, wx, wy, x0, y0, x1, y1)
	return false


func _solve_horiz(pr: ProbeC, wx: int, wy: int, x0: int, y0: int, y1: int, edge_y: int, from_above: bool) -> bool:
	var sgn := 1 if from_above else -1
	if y0 == y1 and y1 == edge_y and edge_y == 0 and from_above:
		return false
	if y0 != y1 and sgn * y0 <= sgn * edge_y and sgn * y1 >= sgn * edge_y:
		pr.a_i = wx + x0
		pr.b_i = wy + edge_y
		pr.c = 0; pr.d = -sgn; pr.e = 0; pr.f = -sgn * 1024
		pr.k = (1 if edge_y == 0 else 10) if from_above else 17
		return true
	return false


func _solve_vert(pr: ProbeC, wx: int, wy: int, x0: int, y0: int, x1: int, edge_x: int, from_left: bool) -> bool:
	var sgn := 1 if from_left else -1
	if x0 != x1 and sgn * x0 <= sgn * edge_x and sgn * x1 >= sgn * edge_x:
		pr.a_i = wx + edge_x
		pr.b_i = wy + y0
		pr.c = -sgn; pr.d = 0; pr.e = -sgn * 1024; pr.f = 0
		pr.k = 9 - (1 if from_left else 0)
		return true
	return false


func _solve_slope(pr: ProbeC, wx: int, wy: int, x0: int, y0: int, x1: int, y1: int, height_y: int, flip: bool) -> bool:
	var sgn := -1 if flip else 1
	var base_x := 1024 if flip else 0
	if y0 > height_y or sgn * x0 > sgn * base_x + (height_y - y0) or (y1 < height_y and sgn * x1 < sgn * base_x + (height_y - y1)):
		return false
	pr.a_i = wx + int((x1 + x0) / 2)
	pr.b_i = wy - int((x1 + x0) / 2) * sgn - (base_x - height_y)
	pr.c = 0; pr.d = -2; pr.e = int((-102400 * sgn) / 141); pr.f = -726
	pr.k = (1 if flip else 0) + 6
	return true


func _solve_corner(pr: ProbeC, wx: int, wy: int, x0: int, y0: int, x1: int, y1: int, grab_w: int, grab_h: int, flip: bool) -> bool:
	# Includes the verified wall-climb corner-grab fix!
	var sgn := -1 if flip else 1
	if y0 >= grab_h or x0 == x1 or ((flip or x0 != 0) and (not flip or x0 != 1024)):
		if y0 == 0 and y0 != y1 and ((not flip and x0 < grab_w) or (flip and x0 > 1024 - grab_w)):
			pr.a_i = wx + (1024 if flip else 0)
			pr.b_i = wy
			pr.c = -sgn; pr.d = -1; pr.e = 0; pr.f = -1024
			pr.k = (1 if flip else 0) + 11
			return true
		return false
	pr.a_i = wx + (1024 if flip else 0)
	pr.b_i = wy + y0
	pr.c = -sgn; pr.d = -1; pr.e = -sgn * 1024; pr.f = 0
	pr.k = (1 if flip else 0) + 11
	return true


func _solve_corner_off(pr: ProbeC, wx: int, wy: int, x0: int, y0: int, x1: int, y1: int, gw: int, gh: int, off_x: int, flip: bool) -> bool:
	var sgn := -1 if flip else 1
	if y0 == 0 and ((not flip and x0 >= off_x and x0 < gw + off_x) or (flip and x0 > 1024 - gw - off_x and x0 <= 1024 - off_x)):
		pr.a_i = wx + (1024 - off_x if flip else off_x)
		pr.b_i = wy + 1
		pr.c = -sgn; pr.d = 0; pr.e = 0; pr.f = -1024
		pr.k = (1 if flip else 0) + 11
		return true
	var cross_ok := ((not flip and x0 <= off_x and x1 >= off_x) or (flip and x0 >= 1024 - off_x and x1 <= 1024 - off_x))
	if cross_ok:
		var y_at := y0 if x0 == x1 else (int((y1 - y0) / (x1 - x0)) * ((1024 - off_x - x0) if flip else (off_x - x0)) + y0)
		if y_at < gh:
			pr.a_i = wx + (1024 - off_x if flip else off_x)
			pr.b_i = wy + y0 + (1 if y0 < 1024 else 0)
			pr.c = -sgn; pr.d = 0; pr.e = -sgn * 1024; pr.f = 0
			pr.k = (1 if flip else 0) + 11
			return true
	return false


func _solve_pole(pr: ProbeC, wx: int, wy: int, x0: int, y0: int, x1: int, y1: int) -> bool:
	if x0 <= 512 and x1 >= 512:
		pr.a_i = wx + 512; pr.b_i = wy + int((y0 + y1) / 2)
		pr.c = 1; pr.d = 0; pr.e = -1024; pr.f = 0; pr.k = 15
		return true
	if x0 >= 512 and x1 <= 512:
		pr.a_i = wx + 512; pr.b_i = wy + int((y0 + y1) / 2)
		pr.c = -1; pr.d = 0; pr.e = 1024; pr.f = 0; pr.k = 16
		return true
	return false


func _solve_ledge_seg(pr: ProbeC, wx: int, wy: int, x0: int, y0: int, y1: int, seg_w: int, seg_x: int, from_above: bool) -> bool:
	var sgn := 1 if from_above else -1
	var edge_y := 0 if from_above else 1024
	if y0 != y1 and sgn * y0 <= sgn * edge_y and sgn * y1 >= sgn * edge_y and x0 >= seg_x and x0 <= seg_w + seg_x:
		pr.a_i = wx + x0; pr.b_i = wy + edge_y
		pr.c = 0; pr.d = -sgn; pr.e = 0; pr.f = -sgn * 1024
		pr.k = 14 - (1 if from_above else 0)
		return true
	return false


func _solve_thin_vert(pr: ProbeC, wx: int, wy: int, x0: int, y0: int, x1: int, max_y: int, from_left: bool) -> bool:
	var sgn := 1 if from_left else -1
	var edge_x := 0 if from_left else 1024
	if y0 <= max_y and x0 != x1 and sgn * x0 <= sgn * edge_x and sgn * x1 >= sgn * edge_x:
		pr.a_i = wx + edge_x; pr.b_i = wy + y0
		pr.c = -sgn; pr.d = 0; pr.e = -sgn * 1024; pr.f = 0
		pr.k = 9 - (1 if from_left else 0)
		return true
	return false


func _snap_wall(facing_r: bool, wx: int, wy: int) -> void:
	if facing_r:
		_solve_vert(probes[0], wx, wy, 0, 0, 1024, 0, true)
	else:
		_solve_vert(probes[0], wx, wy, 1024, 0, 0, 1024, false)
	probes[2].k = 0


func _snap_floor_bar(facing_r: bool, wx: int, wy: int) -> void:
	if facing_r:
		_solve_horiz(probes[0], wx, wy, 0, 0, 1024, 0, true)
	else:
		_solve_horiz(probes[0], wx, wy, 0, 1024, 0, 0, false)
	probes[2].k = 0


func _n_ri(flags: int) -> int:
	var use_base := (flags & 16) != 0
	var use_head := (flags & 32) != 0
	var use_scratch := (flags & 64) != 0
	var px := ent.k + (ent.g if ((ent.c_z and not use_base) or use_head) else 0)
	var py := ent.l + (ent.h if ((ent.c_z and not use_base) or use_head) else 0)
	if (flags & 512) != 0:
		px += 5 if ent.b_z else -5
	if (flags & 1024) != 0:
		px += 512 if ent.b_z else -512
	var ox := 1 if (flags & 1) != 0 else (-1 if (flags & 2) != 0 else 0)
	var oy := 1 if (flags & 4) != 0 else (-1 if (flags & 8) != 0 else 0)
	oy = oy if ent.r > 0 else -oy
	if (flags & 128) != 0: oy = -1
	elif (flags & 256) != 0: oy = 1
	elif (flags & 2048) != 0: oy -= 2

	if use_scratch:
		return _h_ri(scratch_c.i + ox, scratch_c.j + oy)
	var pr := probes[0] if ent.c_z else probes[2]
	if pr.k != 0:
		px -= pr.c
		py -= pr.d
	var tx := _div_floor(px, 10, not ent.b_z) + (ox if ent.b_z else -ox)
	var ty := _div_floor(py, 10, ent.r > 0) + oy
	return _g_ri(tx, ty) if (tx >= 0 and tx <= map_w and ty >= 0 and ty <= map_h) else -1


func _c_rz_tile(tv: int, mask: int) -> bool:
	var h_val := int(AssetDb.h_a1_i[tv]) if (tv >= 0 and tv < AssetDb.h_a1_i.size()) else 1
	return (h_val & mask) != 0


func _d_rz_bit(k: int, mask: int) -> bool:
	return ((1 << k) & mask) != 0


func _g_rz_buf(bit: int) -> bool:
	return bB == 0 and (ent.Q & bit) != 0


func _a_rz_ray(dy: int, dt: int) -> bool:
	scratch_c.k = 0
	var x0 := ent.k + (ent.g if ent.c_z else 0)
	var y0 := ent.l + (ent.h if ent.c_z else 0)
	var x1 := x0 + int((ent.q * dt) / 1024)
	var y1 := y0 + dy
	return _cast_ray(scratch_c, x0, y0, x1, y1, true, ent.c_z, false, ent.b_z)


func _d_rz(cond: int) -> bool:
	match cond:
		0: return true
		1: return _is_grounded()
		2: return probes[2].a_z and _is_grounded()
		3: return probes[0].a_z and (probes[0].h == 1 or probes[0].h == 21)
		4: return probes[0].a_z
		5: return not probes[2].a_z
		6: return (bB & 32) != 0
		7: return (bB & 16) != 0
		8: return (bB & 1) != 0
		9: return (bB & 2) != 0
		10: return _g_rz_buf(32)
		11: return _g_rz_buf(16)
		12: return _g_rz_buf(1)
		13: return _g_rz_buf(2)
		14: return _c_rz_tile(_n_ri(0), 1) and _c_rz_tile(_n_ri(32), 3)
		15: return _c_rz_tile(_n_ri(0), 128 if ent.b_z else 64)
		16: return not _c_rz_tile(_n_ri(0), 128 if ent.b_z else 64)
		17: return _c_rz_tile(_n_ri(0), 64 if ent.b_z else 128)
		18: return not _c_rz_tile(_n_ri(0), 64 if ent.b_z else 128)
		19: return _c_rz_tile(_n_ri(0), 252)
		20: return (probes[2].a_z and not _d_rz_bit(probes[2].k, 1)) or (probes[0].a_z and not _d_rz_bit(probes[0].k, 1))
		21: return (probes[2].a_z and not _d_rz_bit(probes[2].k, 98305)) or (probes[0].a_z and not _d_rz_bit(probes[0].k, 98305))
		22:
			var t32 := _n_ri(32)
			var mod := (ent.h + ent.l) & 1023
			return (t32 in [5, 6, 23, 13, 14]) and (mod < 2 or mod > 1022)
		23: return not _c_rz_tile(_n_ri(160), 2304 if ent.b_z else 4608)
		24:
			var t160 := _n_ri(160)
			return t160 in [17, 18] or not _c_rz_tile(t160, 2304 if ent.b_z else 4608)
		25: return probes[0].a_z and ((not ent.b_z and probes[0].k == 12 and probes[0].h in [6, 23]) or (ent.b_z and probes[0].k == 11 and probes[0].h in [5, 23]))
		26: return probes[0].a_z and ((not ent.b_z and probes[0].k == 12 and probes[0].h == 14) or (ent.b_z and probes[0].k == 11 and probes[0].h == 13))
		27: return probes[0].a_z and ((not ent.b_z and probes[0].k == 12 and probes[0].h == 13) or (ent.b_z and probes[0].k == 11 and probes[0].h == 14))
		28: return not (probes[0].a_z and ((not ent.b_z and probes[0].k == 12 and probes[0].h in [6, 23]) or (ent.b_z and probes[0].k == 11 and probes[0].h in [5, 23])))
		29: return probes[2].a_z and ((probes[2].h == 17 and _n_ri(32) in [17, 5]) if ent.b_z else (probes[2].h == 18 and _n_ri(32) in [18, 6]))
		30: return _n_ri(33) == 18 - (1 if ent.b_z else 0)
		31: return probes[0].a_z and ((ent.b_z and probes[0].h == 17) or (not ent.b_z and probes[0].h == 18))
		32: return probes[ent.b_i].a_z and _d_rz_bit(probes[ent.b_i].k, 2304 if ent.b_z else 4608)
		33: return probes[ent.b_i].a_z and _d_rz_bit(probes[ent.b_i].k, 6912)
		34: return probes[ent.b_i].k == 1 and _n_ri(0) in [15, 16]
		35: return (not ent.b_z and _n_ri(0) == 5) or (ent.b_z and _n_ri(0) == 6)
		36: return probes[2].a_z
		37: return probes[0].a_z and probes[0].k in [1, 2, 3, 4, 5, 6, 7]
		38: return (not probes[ent.b_i].b_z) and _is_grounded()
		39:
			var sub := ent.k & 1023
			return (sub > 174 and sub < 1023) if ent.b_z else (sub < 850 and sub > 0)
		40: return _n_ri(16) not in [17, 18]
		41: return _n_ri(16) in [17, 18]
		42: return _n_ri(32) in [17, 18]
		43: return _n_ri(0) not in [17, 5, 18, 6]
		44: return (_n_ri(0) not in [5, 6, 17, 18]) and (_n_ri(9) in [5, 6])
		45: return _a_rz_ray(2000, 400)
		46: return probes[ent.b_i].a_z
		47: return probes[2].a_z and probes[2].h == 20
		48: return _n_ri(0) == 20
		49: return (not probes[ent.b_i].b_z) and _is_grounded() and _n_ri(0) != 20
		50: return probes[0].a_z and probes[0].h == 19
		51: return _n_ri(32) != 19
		52: return _abs_i(ent.u) > 2560
		53: return state_timer < 300
		54: return state_timer > 325 and state_id == 56
		55: return (_n_ri(290) == 1) if is_bot else (_n_ri(288) == 1)
		56: return _abs_i(ent.v) > 6750
		57: return _abs_i(ent.v) > 10200
		58: return _abs_i(ent.v) > 9500
		59: return _abs_i(ent.v) > 15000
		60: return _abs_i(ent.v) > 6400
		61: return _n_ri(0) != 22 and _n_ri(1) != 22
		62: return _n_ri(1) == 22 or (_n_ri(0) == 22 and (((ent.k & 1023) <= 512) if ent.b_z else ((ent.k & 1023) > 512)))
		63: return probes[0].a_z and probes[0].k in [15, 16]
		64: return probes[ent.b_i].h in [13, 14]
		65: return not (_c_rz_tile(_n_ri(1), 2) or _c_rz_tile(_n_ri(5), 2))
		66: return probes[2].a_z and (probes[2].k == 9 - (1 if ent.b_z else 0) or probes[2].k == 21) and _c_rz_tile(_n_ri(128), 98305) and _c_rz_tile(_n_ri(129), 98305)
		67: return _n_ri(0) in [13, 14, 25, 26]
		68:
			return ((_a_rz_ray(int((ent.r * 400) / 1024), 400) and _d_rz_bit(scratch_c.k, 6912) and _c_rz_tile(_n_ri(192), 2304 if ent.b_z else 4608))
				or (probes[ent.b_i].a_z and _d_rz_bit(probes[ent.b_i].k, 2304 if ent.b_z else 4608) and (_c_rz_tile(_n_ri(128), 2304 if ent.b_z else 4608) or _c_rz_tile(_n_ri(129), 2304 if ent.b_z else 4608))))
		69:
			return (probes[ent.b_i].a_z and probes[ent.b_i].k in [8, 9]
				and not _c_rz_tile(_n_ri(129), 2304 if ent.b_z else 4608)
				and not _c_rz_tile(_n_ri(128), 2304 if ent.b_z else 4608))
		70: return ent.r > 1250
		71: return _abs_i(ent.q) > 1750
		72: return _c_rz_tile(_n_ri(528), 2304 if ent.b_z else 4608) and not _c_rz_tile(_n_ri(528), 6144)
		73: return _c_rz_tile(_n_ri(544), 2304 if ent.b_z else 4608)
		74: return _c_rz_tile(_n_ri(129), 2304 if ent.b_z else 4608) or _c_rz_tile(_n_ri(2049), 2304 if ent.b_z else 4608)
		75: return _c_rz_tile(_n_ri(1), 1) and _c_rz_tile(_n_ri(129), 1)
		76: return _c_rz_tile(_n_ri(288), 1) if is_bot else _c_rz_tile(_n_ri(289), 1)
		77: return ((ent.k + ent.g + ent.q) >> 10) != ((ent.k + ent.g) >> 10)
		79: return ent.r > 0
		80: return ent.q != 0
	return false


# =============================================================================
# Exact RunnerG animator (c / A / af)
# =============================================================================

func _set_anim(clip_off: int, dur_ms: int, mode: int) -> void:
	anim.d = mode
	anim.l = dur_ms
	anim.a_i = int(AssetDb.h_a1_s[clip_off])
	anim.c_i = clip_off + 1
	if anim.d not in [0, 5, 6]:
		anim.b_i = 0
		anim.k = 0
		anim.a_z = not ent.b_z
	if anim.d in [1, 2, 9]:
		if anim.d not in [9, 10]:
			anim.j = 0
		if anim.c_z == ent.c_z:
			anim.h = ent.o + (ent.m if anim.c_z else 0)
			anim.i = ent.p + (ent.n if anim.c_z else 0)
	if anim.d in [2, 10]:
		anim.b_i = (anim.a_i << 10) - 1
	anim.c_z = (int(AssetDb.i_a1_i_flat[state_id * 14 + 8]) & 1) != 0
	if (int(AssetDb.i_a1_i_flat[state_id * 14 + 8]) & 8192) != 0:
		anim.f = -1
	if (int(AssetDb.i_a1_i_flat[state_id * 14 + 8]) & 16384) != 0 and anim.c_z != anim.b_z:
		anim.f = -1


func _trigger_expr(expr_id: int, dur_ms: int, force: bool) -> void:
	if force or sim_time_ms > anim.n:
		anim.m = expr_id
		anim.n = sim_time_ms + dur_ms


func _tick_anim(dt_scaled: int) -> void:
	var prev_b := anim.b_i
	if anim.d not in [0, 1, 9, 2, 10]:
		if anim.d == 6:
			anim.k -= dt_scaled
		elif anim.d == 8:
			anim.k += int((dt_scaled * (_abs_i((ent.q * 500) >> 10) + 1700)) / 3400)
		else:
			anim.k += dt_scaled

	if anim.d in [4, 7] and anim.l > 0:
		anim.b_i = int((anim.k * anim.a_i) / anim.l) >> 10
		if anim.d == 7:
			anim.b_i = anim.a_i - anim.b_i - 1
		anim.j = (int((anim.k * anim.a_i) / anim.l) >> 2) & 0xFF
	elif anim.d in [3, 5, 6, 8]:
		var fps := 13
		if anim.c_i == 229:
			fps = 4
		elif (int(AssetDb.i_a1_i_flat[state_id * 14 + 8]) & 512) != 0:
			fps = 15
		elif (int(AssetDb.i_a1_i_flat[state_id * 14 + 8]) & 1024) != 0:
			fps = 10
		var v := int((anim.k * fps) / 1000)
		anim.b_i = v >> 10
		anim.j = (v >> 2) & 0xFF
		if anim.d == 6:
			anim.j = 255 - anim.j
	elif anim.d in [1, 2, 9, 0, 10]:
		anim.j += dt_scaled >> 10
		if anim.j > 255:
			anim.f = -1

	if anim.d == 4 and anim.b_i >= anim.a_i:
		anim.b_i = maxi(0, anim.a_i - 1)
		anim.f = anim.b_i
	elif anim.d not in [3, 8]:
		if anim.d in [5, 6]:
			while anim.b_i < 0:
				anim.b_i += maxi(1, anim.a_i)
			if anim.a_i > 0:
				anim.b_i %= anim.a_i
		elif anim.d == 7 and anim.b_i < 0:
			anim.b_i = 0
			anim.f = 0
	elif anim.a_i > 0:
		anim.b_i %= anim.a_i

	# Ambient v240 expressions (only on base Blaise skin_id == 0, i.e. character_id == 1)
	if character_id == 1:
		if (_rng.randi() & 63) == 0:
			_trigger_expr(76, 250, false)
		elif (_rng.randi() & 63) == 0:
			_trigger_expr(77, 250, false)
		if _abs_i(ent.u - ent.q) > 5000 or _abs_i(ent.v - ent.r) > 5000:
			_trigger_expr(78, 400, true)

	if anim.b_i != prev_b:
		anim.f = prev_b
		anim.g = anim.c_i
		anim.e = anim.a_i
		if anim.d in [4, 7, 3, 8]:
			anim.h = ent.o + (ent.m if anim.c_z else 0)
			anim.i = ent.p + (ent.n if anim.c_z else 0)
		anim.b_z = anim.c_z
		anim.c_z = ent.c_z

	if ent.b_z == anim.a_z:
		match anim.g:
			459: anim.g = 470
			472: anim.g = 482
			287: anim.g = 296
			539: anim.g = 550
			144: anim.g = 158
			103: anim.g = 482
		if anim.g != 310:
			anim.f = 0
			anim.e = 1
			anim.a_z = not ent.b_z

	if anim.k < 0:
		anim.k = 0


func _check_flags_and_goal() -> void:
	var mid_x := (ent.k + (ent.g >> 1)) >> 10
	var mid_y := (ent.l + (ent.h >> 1)) >> 10

	if is_bot:
		if goal_tile is Array and (goal_tile as Array).size() >= 2:
			var gx := int(goal_tile[0])
			var gy := int(goal_tile[1])
			if not goal_triggered and sim_time_ms > bot_reader.delay_ms + 3000 and mid_x == gx and (mid_y == gy or mid_y == gy - 1):
				goal_triggered = true
				goal_reached.emit()
		return

	var samples := [
		Vector2i(mid_x, mid_y),
		Vector2i(ent.k >> 10, ent.l >> 10),
	]
	var first_uncollected := -1
	for fi in range(collected_flags.size()):
		if collected_flags[fi] == 0:
			first_uncollected = fi
			break

	for s in samples:
		var tv := _g_ri(s.x, s.y)
		if tv > 48:
			var fi := tv - 49
			if fi >= 0 and fi < collected_flags.size() and collected_flags[fi] == 0:
				if mission_mode != 0 or fi == first_uncollected:
					collected_flags[fi] = 1
					score += 200 * flow_multiplier
					_trigger_expr(79, 450, true)
					if AudioManager != null:
						AudioManager.play_sfx(1)
					flag_collected.emit(fi)

	if not goal_triggered and goal_tile is Array and (goal_tile as Array).size() >= 2:
		var gx := int(goal_tile[0])
		var gy := int(goal_tile[1])
		var all_done := true
		for cf in collected_flags:
			if cf == 0:
				all_done = false
				break
		if all_done or mission_mode == 2:
			if mid_x == gx and (mid_y == gy or mid_y == gy - 1):
				_finalize_continuous_score()
				if mission_mode in [4, 5]:
					ent.h = -1536
					ent.n = -1536
					ent.l = ((gy + 1) << 10) - 1
					ent.p = ent.l
					ent.c_z = false
					active_run = false
					var face_r := -1
					if mentor_tile is Array and (mentor_tile as Array).size() >= 2:
						var mentor_x_fp := int((mentor_tile as Array)[0]) * 1024 + 512
						face_r = 1 if ent.k < mentor_x_fp else 0
					set_idle_pose(face_r)
				goal_triggered = true
				goal_reached.emit()
