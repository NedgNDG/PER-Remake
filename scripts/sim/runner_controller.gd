class_name RunnerController
extends Node2D

## Modernized, responsive parkour physics controller for Playman Extreme Running.
## Calibrated directly from original J2ME I_a1_i envelopes (k = 1.15x snappier pace +
## gentle +5% forgiveness) so 100% of original routes, jumps, wall-climbs, and tricks work!

signal trick_performed(move_id: int, points: int, flow_tier: int)
signal flow_changed(flow_value: int, flow_tier: int)
signal flow_lost(old_tier: int, new_tier: int)
signal stumbled()
signal flag_collected(flag_index: int)
signal goal_reached()

# Exact string IDs from ru.json / en.json (33..52)
enum MoveId {
	RUN = 33,
	JUMP = 34,
	LANDING = 35,
	LADDER_CLIMB = 36,
	LADDER_SLIDE = 37,
	WALL_JUMP = 38,
	WALL_CLIMB = 39,
	CLIMB_TO_EDGE = 40,
	ROLL = 41,
	FRONT_FLIP = 42,
	BACK_FLIP = 43,
	TIGER_VAULT = 44,
	WALL_FLIP = 45,
	MONKEY_VAULT = 46,
	DASH_VAULT = 47,
	MONKEY_TO_FLIP = 48,
	SPIDER_VAULT = 49,
	POLE_SLIDE = 50,
	POLE_JUMP = 51,
	POLE_SPIN = 52,
}

enum State {
	IDLE,
	RUN,
	JUMP,
	FALL,
	LANDING,
	ROLL,
	TIGER_VAULT,
	FRONT_FLIP,
	BACK_FLIP,
	WALL_CLIMB,
	WALL_JUMP,
	WALL_FLIP,
	LEDGE_HANG,
	CLIMB_TO_EDGE,
	LADDER_HANG,
	LADDER_CLIMB,
	LADDER_SLIDE,
	POLE_SLIDE,
	POLE_JUMP,
	POLE_SPIN,
	MONKEY_VAULT,
	DASH_VAULT,
	MONKEY_TO_FLIP,
	SPIDER_VAULT,
	STUMBLE,
	BAR_HANG,
}

# Calibrated physics constants (preserve >=100% of original J2ME reach envelopes!)
const GRAVITY := 347.0
const MAX_FALL_SPEED := 520.0
const SAFE_FALL_SPEED := 245.0

const RUN_SPEED_BASE := 128.0
const RUN_SPEED_MAX := 152.0
const BOOST_SPEED_MAX := 196.0
const RUN_ACCEL := 420.0
const RUN_FRICTION := 360.0

const JUMP_VX := 136.0
const JUMP_VY := -162.0 # peak 37.8 px (orig 33.2), flat dist 127 px (orig 111.6)
const TIGER_VX := 186.0
const TIGER_VY := -148.0 # flat dist ~159 px (orig 145-155)
const WALL_JUMP_VX := 138.0
const WALL_JUMP_VY := -165.0 # peak 39.2 px
const WALL_CLIMB_VYS := [-182.0, -158.0, -132.0] # 3-kick total ~109 px (>=105 px)
const WALL_FLIP_VX := -110.0
const WALL_FLIP_VY := -148.0
const POLE_JUMP_VX := 138.0
const POLE_JUMP_VY := -162.0
const POLE_SPIN_VX := -142.0
const POLE_SPIN_VY := -142.0
const MONKEY_VAULT_VX := 150.0
const MONKEY_VAULT_VY := -142.0
const SPIDER_VAULT_VX := 178.0
const SPIDER_VAULT_VY := -152.0
const MONKEY_FLIP_VX := 172.0
const MONKEY_FLIP_VY := -160.0
const DASH_VAULT_VX := 182.0
const DASH_VAULT_VY := -75.0

const LADDER_CLIMB_SPEED := 86.0
const LADDER_SLIDE_SPEED := 148.0
const POLE_SLIDE_SPEED := 128.0

const COYOTE_TIME := 0.11
const INPUT_BUFFER_TIME := 0.13
const FLOW_MAX := 5120
const FLOW_STEP := 1024

@onready var skeleton: RunnerSkeleton = $Skeleton

var collision: TileCollision = null
var player_controlled: bool = true
var ai_mode: bool = false

var state: int = State.RUN
var velocity: Vector2 = Vector2.ZERO
var facing_dir: int = 1 # +1 right, -1 left
var grounded: bool = true
var state_timer: float = 0.0
var state_duration: float = 0.0

var score: int = 0
var flow_value: int = 0
var flow_tier: int = 1
var flip_chain: int = 0
var wall_climb_count: int = 0
var _flow_decay_delay: float = 0.0
var _peak_fall_speed: float = 0.0
var _coyote_timer: float = 0.0
var _wall_cooldown: float = 0.0
var _pole_cooldown: float = 0.0
var _ladder_cooldown: float = 0.0
var _climb_queued: bool = false
var _landing_ready: bool = false

# Ledge mantle interpolation anchors
var _mantle_start: Vector2 = Vector2.ZERO
var _mantle_end: Vector2 = Vector2.ZERO

# Mission markers
var mission_flags: Array = []
var collected_flags: PackedInt32Array = PackedInt32Array()
var mission_goal: Variant = null
var mission_mode: int = 0
var goal_triggered: bool = false

# Input buffers (relative to facing_dir: up, down, forward, backward)
var _buf_up: float = 0.0
var _buf_down: float = 0.0
var _buf_fwd: float = 0.0
var _buf_back: float = 0.0
var _hold_up: bool = false
var _hold_down: bool = false

# Move tracking (for tests & Challenge mode checks)
var performed_moves: Dictionary = {}


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON
	if skeleton != null:
		skeleton.sync_to_physics = true
		skeleton.facing_right = facing_dir > 0
	_enter_state(State.RUN)


func set_collision(col: TileCollision) -> void:
	collision = col


func set_character(char_id: int) -> void:
	if skeleton != null:
		skeleton.character_id = clampi(char_id, 0, RunnerSkeleton.CHARACTER_COUNT - 1)
		skeleton.queue_redraw()


func setup_mission(flags: Array, goal: Variant, mode_id: int) -> void:
	mission_flags = flags.duplicate(true)
	collected_flags.resize(mission_flags.size())
	collected_flags.fill(0)
	mission_goal = goal
	mission_mode = mode_id
	goal_triggered = false


func respawn(spawn_pos: Vector2, start_facing: int = 1, start_running: bool = true) -> void:
	position = spawn_pos
	velocity = Vector2.ZERO
	facing_dir = 1 if start_facing >= 0 else -1
	grounded = true
	state_timer = 0.0
	_peak_fall_speed = 0.0
	_coyote_timer = COYOTE_TIME
	_wall_cooldown = 0.0
	_pole_cooldown = 0.0
	_ladder_cooldown = 0.0
	_climb_queued = false
	_landing_ready = false
	flip_chain = 0
	wall_climb_count = 0
	_clear_buffers()
	if skeleton != null:
		skeleton.facing_right = facing_dir > 0
		skeleton.clear_expression()
	reset_physics_interpolation()
	_enter_state(State.RUN if start_running else State.IDLE)


func reset_score_and_flow() -> void:
	score = 0
	flow_value = 0
	flow_tier = 1
	_flow_decay_delay = 0.0
	performed_moves.clear()
	flow_changed.emit(flow_value, flow_tier)


func _clear_buffers() -> void:
	_buf_up = 0.0
	_buf_down = 0.0
	_buf_fwd = 0.0
	_buf_back = 0.0


func inject_action(action_name: String) -> void:
	## Programmatic input API for automated tests, touch swipes, and AI rivals.
	match action_name:
		"up":
			_buf_up = INPUT_BUFFER_TIME
		"down":
			_buf_down = INPUT_BUFFER_TIME
		"forward":
			_buf_fwd = INPUT_BUFFER_TIME
		"backward":
			_buf_back = INPUT_BUFFER_TIME
		"left":
			if facing_dir > 0:
				_buf_back = INPUT_BUFFER_TIME
			else:
				_buf_fwd = INPUT_BUFFER_TIME
		"right":
			if facing_dir > 0:
				_buf_fwd = INPUT_BUFFER_TIME
			else:
				_buf_back = INPUT_BUFFER_TIME


func _unhandled_input(event: InputEvent) -> void:
	if not player_controlled or ai_mode:
		return
	if event.is_action_pressed("move_up"):
		inject_action("up")
	elif event.is_action_pressed("move_down"):
		inject_action("down")
	elif event.is_action_pressed("move_left"):
		inject_action("left")
	elif event.is_action_pressed("move_right"):
		inject_action("right")


func _physics_process(delta: float) -> void:
	if collision == null:
		return
	if player_controlled and not ai_mode:
		_hold_up = Input.is_action_pressed("move_up")
		_hold_down = Input.is_action_pressed("move_down")
	step_physics(delta)


func step_physics(delta: float) -> void:
	## Deterministic single physics step (called by _physics_process or headless tests).
	_buf_up = maxf(0.0, _buf_up - delta)
	_buf_down = maxf(0.0, _buf_down - delta)
	_buf_fwd = maxf(0.0, _buf_fwd - delta)
	_buf_back = maxf(0.0, _buf_back - delta)
	_coyote_timer = maxf(0.0, _coyote_timer - delta)
	_wall_cooldown = maxf(0.0, _wall_cooldown - delta)
	_pole_cooldown = maxf(0.0, _pole_cooldown - delta)
	_ladder_cooldown = maxf(0.0, _ladder_cooldown - delta)
	state_timer += delta

	_tick_flow_decay(delta)
	_handle_inputs()
	_update_state_motion(delta)
	_integrate_and_collide(delta)
	_check_mission_triggers()

	if skeleton != null:
		skeleton.facing_right = facing_dir > 0
		var speed_ratio := clampf(absf(velocity.x) / RUN_SPEED_BASE, 0.4, 1.8)
		skeleton.speed_scale = speed_ratio
		skeleton.tick_ambient_expressions(delta, false)


func _tick_flow_decay(delta: float) -> void:
	if flow_value <= 0:
		return
	if _flow_decay_delay > 0.0:
		_flow_decay_delay -= delta
		return
	var old_tier := flow_tier
	flow_value = maxi(0, flow_value - int(roundf(160.0 * delta)))
	flow_tier = 1 + mini(4, flow_value / FLOW_STEP)
	if flow_tier != old_tier:
		flow_changed.emit(flow_value, flow_tier)


func award_move(move_id: int, base_points: int, flow_gain: int = 260) -> void:
	performed_moves[move_id] = int(performed_moves.get(move_id, 0)) + 1
	var mult := flow_tier
	var gained := base_points * mult
	if gained > 0:
		score += gained
	if flow_gain > 0:
		flow_value = mini(FLOW_MAX, flow_value + flow_gain)
		flow_tier = 1 + mini(4, flow_value / FLOW_STEP)
		_flow_decay_delay = 2.6
		flow_changed.emit(flow_value, flow_tier)
	if base_points > 0:
		trick_performed.emit(move_id, gained, flow_tier)
	if skeleton != null and (base_points >= 100 or flow_tier >= 4):
		skeleton.trigger_expression(79 if flow_tier >= 4 else 78, 350.0, true)
	if AudioManager != null and base_points >= 50:
		AudioManager.play_sfx(2)
	if InputHelper != null and base_points >= 100:
		InputHelper.vibrate(22, 0.35)


func apply_stumble() -> void:
	var old_tier := flow_tier
	var had_flow := flow_value > 0
	stumbled.emit()
	if had_flow:
		flow_value = maxi(0, flow_value - FLOW_STEP * 2)
		flow_tier = 1 + mini(4, flow_value / FLOW_STEP)
		flow_changed.emit(flow_value, flow_tier)
		flow_lost.emit(old_tier, flow_tier)
	if skeleton != null:
		skeleton.trigger_expression(78, 450.0, true)
	if AudioManager != null:
		AudioManager.play_sfx(3)
	if InputHelper != null:
		InputHelper.vibrate(45, 0.65)
	_enter_state(State.STUMBLE)


func _enter_state(new_state: int) -> void:
	state = new_state
	state_timer = 0.0
	if skeleton == null:
		return
	match new_state:
		State.IDLE:
			state_duration = 0.0
			skeleton.set_clip(228, RunnerSkeleton.MODE_LOOP, 0, 4.5, true)
		State.RUN:
			state_duration = 0.0
			performed_moves[MoveId.RUN] = int(performed_moves.get(MoveId.RUN, 0)) + 1
			skeleton.set_clip(246, RunnerSkeleton.MODE_RUN_SCALED, 0, 14.0, true)
		State.JUMP:
			state_duration = 0.55
			skeleton.set_clip(203, RunnerSkeleton.MODE_ONCE, 520, 13.0, true)
		State.FALL:
			state_duration = 0.0
			skeleton.set_clip(203, RunnerSkeleton.MODE_HOLD, 0, 10.0, true)
		State.LANDING:
			state_duration = 0.24
			skeleton.set_clip(327, RunnerSkeleton.MODE_ONCE, 240, 13.0, true)
		State.ROLL:
			state_duration = 0.58
			skeleton.set_clip(382, RunnerSkeleton.MODE_ONCE, 580, 14.0, true)
		State.TIGER_VAULT:
			state_duration = 0.50
			skeleton.set_clip(433, RunnerSkeleton.MODE_ONCE, 500, 14.0, true)
		State.FRONT_FLIP:
			state_duration = 0.52
			skeleton.set_clip(63, RunnerSkeleton.MODE_ONCE, 520, 16.0, true)
		State.BACK_FLIP:
			state_duration = 0.62
			skeleton.set_clip(374, RunnerSkeleton.MODE_ONCE, 620, 14.0, true)
		State.WALL_CLIMB:
			state_duration = 0.42
			skeleton.set_clip(528 if wall_climb_count <= 1 else 523, RunnerSkeleton.MODE_LOOP, 0, 14.0, true)
		State.WALL_JUMP:
			state_duration = 0.45
			skeleton.set_clip(555, RunnerSkeleton.MODE_ONCE, 450, 13.0, true)
		State.WALL_FLIP:
			state_duration = 0.62
			skeleton.set_clip(577, RunnerSkeleton.MODE_ONCE, 620, 15.0, true)
		State.LEDGE_HANG:
			state_duration = 0.0
			skeleton.set_clip(168, RunnerSkeleton.MODE_HOLD, 0, 10.0, true)
		State.CLIMB_TO_EDGE:
			state_duration = 0.26
			skeleton.set_clip(21, RunnerSkeleton.MODE_ONCE, 260, 14.0, true)
		State.LADDER_HANG:
			state_duration = 0.0
			skeleton.set_clip(219, RunnerSkeleton.MODE_HOLD, 0, 8.0, true)
		State.LADDER_CLIMB:
			state_duration = 0.0
			skeleton.set_clip(219, RunnerSkeleton.MODE_LOOP, 0, 12.0, true)
		State.LADDER_SLIDE:
			state_duration = 0.0
			skeleton.set_clip(394, RunnerSkeleton.MODE_LOOP, 0, 12.0, true)
		State.POLE_SLIDE:
			state_duration = 0.0
			skeleton.set_clip(307, RunnerSkeleton.MODE_LOOP, 0, 10.0, true)
		State.POLE_JUMP:
			state_duration = 0.50
			skeleton.set_clip(297, RunnerSkeleton.MODE_ONCE, 500, 14.0, true)
		State.POLE_SPIN:
			state_duration = 0.42
			skeleton.set_clip(309, RunnerSkeleton.MODE_ONCE, 420, 15.0, true)
		State.MONKEY_VAULT:
			state_duration = 0.48
			skeleton.set_clip(589, RunnerSkeleton.MODE_ONCE, 480, 14.0, true)
		State.DASH_VAULT:
			state_duration = 0.44
			skeleton.set_clip(254, RunnerSkeleton.MODE_ONCE, 440, 15.0, true)
		State.MONKEY_TO_FLIP:
			state_duration = 0.58
			skeleton.set_clip(0, RunnerSkeleton.MODE_ONCE, 580, 15.0, true)
		State.SPIDER_VAULT:
			state_duration = 0.52
			skeleton.set_clip(159, RunnerSkeleton.MODE_ONCE, 520, 14.0, true)
		State.STUMBLE:
			state_duration = 0.52
			skeleton.set_clip(143, RunnerSkeleton.MODE_ONCE, 520, 14.0, true)
		State.BAR_HANG:
			state_duration = 0.0
			skeleton.set_clip(347, RunnerSkeleton.MODE_HOLD, 0, 10.0, true)


func _handle_inputs() -> void:
	# Grounded / coyote-time actions
	if state == State.RUN or (state in [State.FALL, State.JUMP] and _coyote_timer > 0.0 and state == State.FALL):
		if _buf_up > 0.0:
			_buf_up = 0.0
			_do_jump()
			return
		if _buf_fwd > 0.0:
			_buf_fwd = 0.0
			_do_tiger_vault()
			return
		if _buf_down > 0.0 and state == State.RUN:
			_buf_down = 0.0
			if collision.is_near_dropoff(position, facing_dir, 26.0):
				_do_dash_vault()
			else:
				_do_roll()
			return
		if _buf_back > 0.0 and state == State.RUN:
			_buf_back = 0.0
			facing_dir = -facing_dir
			velocity.x = float(facing_dir) * RUN_SPEED_BASE * 0.65
			return

	# Hanging on Ledge
	if state == State.LEDGE_HANG:
		if _buf_up > 0.0 or _climb_queued:
			_buf_up = 0.0
			_climb_queued = false
			_start_mantle()
		elif _buf_down > 0.0:
			_buf_down = 0.0
			_enter_state(State.FALL)
			velocity.y = 30.0
		elif _buf_back > 0.0:
			_buf_back = 0.0
			facing_dir = -facing_dir
			_do_wall_jump()
		return

	# Ladder states
	if state in [State.LADDER_HANG, State.LADDER_CLIMB, State.LADDER_SLIDE]:
		if _buf_up > 0.0:
			_buf_up = 0.0
			_enter_state(State.LADDER_CLIMB)
			award_move(MoveId.LADDER_CLIMB, 10, 80)
		elif _buf_down > 0.0:
			_buf_down = 0.0
			_enter_state(State.LADDER_SLIDE)
			award_move(MoveId.LADDER_SLIDE, 15, 100)
		elif _buf_back > 0.0:
			_buf_back = 0.0
			_ladder_cooldown = 0.25
			facing_dir = -facing_dir
			_do_wall_jump()
		return

	# Pole slide state
	if state == State.POLE_SLIDE:
		if _buf_fwd > 0.0:
			_buf_fwd = 0.0
			_do_pole_jump()
		elif _buf_back > 0.0:
			_buf_back = 0.0
			_do_pole_spin()
		elif _buf_up > 0.0:
			_buf_up = 0.0
			_do_pole_jump()
		return

	# Bar hang state
	if state == State.BAR_HANG:
		if _buf_down > 0.0:
			_buf_down = 0.0
			_enter_state(State.FALL)
		elif _buf_up > 0.0 or _buf_fwd > 0.0:
			_buf_up = 0.0
			_buf_fwd = 0.0
			_do_jump()
		return

	# Tiger Vault -> Spider Vault / Monkey to Flip over low obstacle!
	if state == State.TIGER_VAULT:
		var obs := collision.find_low_obstacle_ahead(position, facing_dir, 36.0)
		if bool(obs["hit"]):
			if _buf_up > 0.0:
				_buf_up = 0.0
				_do_spider_vault()
				return
			if _buf_down > 0.0:
				_buf_down = 0.0
				_do_monkey_to_flip()
				return

	# Airborne tricks, wall interaction, pole interaction & landing prep
	if state in [State.JUMP, State.FALL, State.TIGER_VAULT, State.WALL_JUMP, State.WALL_CLIMB,
			State.FRONT_FLIP, State.BACK_FLIP, State.POLE_JUMP, State.POLE_SPIN,
			State.MONKEY_VAULT, State.SPIDER_VAULT, State.MONKEY_TO_FLIP, State.DASH_VAULT]:
		# Pole actions nearby
		if _pole_cooldown <= 0.0:
			var pole := collision.find_pole_nearby(position, 22.0)
			if bool(pole["hit"]):
				if _buf_down > 0.0:
					_buf_down = 0.0
					position.x = float(pole["x"])
					velocity = Vector2(0.0, POLE_SLIDE_SPEED)
					grounded = false
					_enter_state(State.POLE_SLIDE)
					award_move(MoveId.POLE_SLIDE, 50, 220)
					return
				if _buf_fwd > 0.0 and state != State.POLE_JUMP:
					_buf_fwd = 0.0
					_do_pole_jump()
					return
				if _buf_back > 0.0 and state != State.POLE_SPIN:
					_buf_back = 0.0
					_do_pole_spin()
					return

		# Wall interactions ahead
		var wall := collision.find_wall_ahead(position, facing_dir, 22.0)
		if bool(wall["hit"]) and _wall_cooldown <= 0.0:
			if _buf_back > 0.0:
				_buf_back = 0.0
				facing_dir = -facing_dir
				_do_wall_jump()
				return
			if _buf_up > 0.0 and wall_climb_count < 3:
				_buf_up = 0.0
				_do_wall_climb(float(wall["wall_x"]))
				return
			if _buf_fwd > 0.0:
				_buf_fwd = 0.0
				_do_wall_flip()
				return

		# Monkey Vault over low obstacle during Jump
		if state == State.JUMP and _buf_up > 0.0:
			var low := collision.find_low_obstacle_ahead(position, facing_dir, 34.0)
			if bool(low["hit"]):
				_buf_up = 0.0
				_do_monkey_vault()
				return

		# Mid-air Flips (Front / Back)
		if state in [State.JUMP, State.FALL, State.WALL_JUMP, State.FRONT_FLIP, State.BACK_FLIP]:
			if _buf_fwd > 0.0 and state != State.WALL_FLIP:
				_buf_fwd = 0.0
				_do_front_flip()
				return
			if _buf_back > 0.0 and (absf(velocity.x) >= 65.0 or position.y < collision.get_lowest_solid_y(position.x) - 24.0):
				_buf_back = 0.0
				_do_back_flip()
				return

		# Landing roll prep
		if _buf_down > 0.0:
			_buf_down = 0.0
			_landing_ready = true


func _do_jump() -> void:
	grounded = false
	_coyote_timer = 0.0
	flip_chain = 0
	wall_climb_count = 0
	velocity.x = float(facing_dir) * maxf(absf(velocity.x), JUMP_VX)
	velocity.y = JUMP_VY
	_enter_state(State.JUMP)
	award_move(MoveId.JUMP, 15, 100)


func _do_tiger_vault() -> void:
	grounded = false
	_coyote_timer = 0.0
	flip_chain = 0
	velocity.x = float(facing_dir) * TIGER_VX
	velocity.y = TIGER_VY
	_enter_state(State.TIGER_VAULT)
	award_move(MoveId.TIGER_VAULT, 100, 320)


func _do_roll() -> void:
	grounded = true
	velocity.x = float(facing_dir) * maxf(absf(velocity.x), RUN_SPEED_BASE * 1.05)
	_enter_state(State.ROLL)
	award_move(MoveId.ROLL, 20, 120)


func _do_dash_vault() -> void:
	grounded = false
	_coyote_timer = 0.0
	velocity.x = float(facing_dir) * DASH_VAULT_VX
	velocity.y = DASH_VAULT_VY
	_enter_state(State.DASH_VAULT)
	award_move(MoveId.DASH_VAULT, 200, 360)


func _do_front_flip() -> void:
	flip_chain += 1
	velocity.x = float(facing_dir) * maxf(absf(velocity.x), RUN_SPEED_BASE)
	_enter_state(State.FRONT_FLIP)
	award_move(MoveId.FRONT_FLIP, 100 * flip_chain, 300)


func _do_back_flip() -> void:
	flip_chain += 1
	_enter_state(State.BACK_FLIP)
	award_move(MoveId.BACK_FLIP, 150 * flip_chain, 380)


func _do_wall_jump() -> void:
	grounded = false
	_wall_cooldown = 0.14
	wall_climb_count = 0
	flip_chain = 0
	velocity.x = float(facing_dir) * WALL_JUMP_VX
	velocity.y = WALL_JUMP_VY
	_enter_state(State.WALL_JUMP)
	award_move(MoveId.WALL_JUMP, 80, 260)


func _do_wall_climb(wall_x: float) -> void:
	grounded = false
	position.x = wall_x - float(facing_dir) * 8.0
	var kick_idx := clampi(wall_climb_count, 0, WALL_CLIMB_VYS.size() - 1)
	velocity.x = 0.0
	velocity.y = float(WALL_CLIMB_VYS[kick_idx])
	wall_climb_count += 1
	_climb_queued = true # auto-mantle cleanly when reaching the top corner!
	_enter_state(State.WALL_CLIMB)
	award_move(MoveId.WALL_CLIMB, 40, 220)


func _do_wall_flip() -> void:
	grounded = false
	_wall_cooldown = 0.18
	velocity.x = float(facing_dir) * WALL_FLIP_VX
	velocity.y = WALL_FLIP_VY
	facing_dir = -facing_dir
	_enter_state(State.WALL_FLIP)
	award_move(MoveId.WALL_FLIP, 250, 520)


func _do_monkey_vault() -> void:
	grounded = false
	velocity.x = float(facing_dir) * MONKEY_VAULT_VX
	velocity.y = MONKEY_VAULT_VY
	_enter_state(State.MONKEY_VAULT)
	award_move(MoveId.MONKEY_VAULT, 100, 340)


func _do_spider_vault() -> void:
	grounded = false
	velocity.x = float(facing_dir) * SPIDER_VAULT_VX
	velocity.y = SPIDER_VAULT_VY
	_enter_state(State.SPIDER_VAULT)
	award_move(MoveId.SPIDER_VAULT, 250, 480)


func _do_monkey_to_flip() -> void:
	grounded = false
	velocity.x = float(facing_dir) * MONKEY_FLIP_VX
	velocity.y = MONKEY_FLIP_VY
	_enter_state(State.MONKEY_TO_FLIP)
	award_move(MoveId.MONKEY_TO_FLIP, 250, 480)


func _do_pole_jump() -> void:
	grounded = false
	_pole_cooldown = 0.25
	velocity.x = float(facing_dir) * POLE_JUMP_VX
	velocity.y = POLE_JUMP_VY
	_enter_state(State.POLE_JUMP)
	award_move(MoveId.POLE_JUMP, 80, 260)


func _do_pole_spin() -> void:
	grounded = false
	_pole_cooldown = 0.25
	velocity.x = float(facing_dir) * POLE_SPIN_VX
	velocity.y = POLE_SPIN_VY
	facing_dir = -facing_dir
	_enter_state(State.POLE_SPIN)
	award_move(MoveId.POLE_SPIN, 120, 340)


func _start_mantle() -> void:
	var corner := collision.find_ledge_corner(position, facing_dir, 24.0)
	if bool(corner["hit"]):
		_mantle_start = position
		_mantle_end = Vector2(float(corner["roof_x"]), float(corner["corner_y"]))
	else:
		_mantle_start = position
		_mantle_end = position + Vector2(float(facing_dir) * 20.0, -28.0)
	velocity = Vector2.ZERO
	grounded = false
	_climb_queued = false
	_enter_state(State.CLIMB_TO_EDGE)
	award_move(MoveId.CLIMB_TO_EDGE, 40, 200)


func _update_state_motion(delta: float) -> void:
	match state:
		State.IDLE:
			velocity.x = move_toward(velocity.x, 0.0, RUN_FRICTION * delta)
			velocity.y = minf(velocity.y + GRAVITY * delta, MAX_FALL_SPEED)

		State.RUN:
			var target_speed := RUN_SPEED_BASE + float(flow_tier - 1) * 6.0
			target_speed = minf(target_speed, RUN_SPEED_MAX)
			velocity.x = move_toward(velocity.x, float(facing_dir) * target_speed, RUN_ACCEL * delta)
			velocity.y = 0.0

		State.ROLL:
			velocity.x = float(facing_dir) * maxf(absf(velocity.x), RUN_SPEED_BASE * 0.92)
			if state_timer >= state_duration and not collision.has_low_ceiling_above(position):
				_enter_state(State.RUN)

		State.LANDING:
			velocity.x = move_toward(velocity.x, float(facing_dir) * RUN_SPEED_BASE, RUN_ACCEL * delta)
			if state_timer >= state_duration:
				_enter_state(State.RUN)

		State.STUMBLE:
			velocity.x = move_toward(velocity.x, 0.0, RUN_FRICTION * 1.6 * delta)
			if state_timer >= state_duration:
				_enter_state(State.RUN)

		State.CLIMB_TO_EDGE:
			var t := clampf(state_timer / maxf(0.01, state_duration), 0.0, 1.0)
			# Smooth ease-out curve up onto the rooftop
			var ease_y := 1.0 - pow(1.0 - t, 2.0)
			var ease_x := t * t
			position = Vector2(
				lerpf(_mantle_start.x, _mantle_end.x, ease_x),
				lerpf(_mantle_start.y, _mantle_end.y, ease_y)
			)
			velocity = Vector2.ZERO
			if t >= 1.0:
				grounded = true
				wall_climb_count = 0
				velocity = Vector2(float(facing_dir) * RUN_SPEED_BASE * 0.85, 0.0)
				_enter_state(State.RUN)

		State.LEDGE_HANG, State.BAR_HANG:
			velocity = Vector2.ZERO

		State.LADDER_HANG:
			velocity = Vector2.ZERO

		State.LADDER_CLIMB:
			velocity = Vector2(0.0, -LADDER_CLIMB_SPEED)
			if not bool(collision.find_ladder_nearby(position, 0)["hit"]):
				_start_mantle()

		State.LADDER_SLIDE:
			velocity = Vector2(0.0, LADDER_SLIDE_SPEED)
			var fl := collision.find_floor_below(position, 4.0, position.y)
			if bool(fl["hit"]):
				position.y = float(fl["y"])
				grounded = true
				_enter_state(State.RUN)

		State.POLE_SLIDE:
			velocity = Vector2(0.0, POLE_SLIDE_SPEED)
			var fl2 := collision.find_floor_below(position, 4.0, position.y)
			if bool(fl2["hit"]):
				position.y = float(fl2["y"])
				grounded = true
				_enter_state(State.RUN)

		_: # Airborne states
			velocity.y = minf(velocity.y + GRAVITY * delta, MAX_FALL_SPEED)
			_peak_fall_speed = maxf(_peak_fall_speed, velocity.y)
			if state == State.WALL_CLIMB and state_timer >= state_duration and velocity.y >= 0.0:
				_enter_state(State.FALL)


func _integrate_and_collide(delta: float) -> void:
	if state in [State.CLIMB_TO_EDGE, State.LEDGE_HANG, State.LADDER_HANG, State.BAR_HANG]:
		return

	var prev_pos := position
	var next_pos := position + velocity * delta

	# Horizontal wall checks
	var is_rolling := (state == State.ROLL)
	var move_dir := 1 if velocity.x > 0.5 else (-1 if velocity.x < -0.5 else facing_dir)
	var ahead_x := next_pos.x + float(move_dir) * 8.0
	var tx_ahead := int(floorf(ahead_x / TileCollision.TILE_PX))
	var wall_hit := false
	var sample_ys: Array = [next_pos.y - 6.0] if is_rolling else [next_pos.y - 26.0, next_pos.y - 12.0]

	if state not in [State.LADDER_CLIMB, State.LADDER_SLIDE, State.POLE_SLIDE]:
		for sy in sample_ys:
			var ty := int(floorf(sy / TileCollision.TILE_PX))
			if collision.has_wall_blocking(tx_ahead, ty, move_dir, is_rolling):
				wall_hit = true
				break

	if wall_hit:
		var wall_edge_x := float(tx_ahead * TileCollision.TILE_SIZE) if move_dir > 0 else float((tx_ahead + 1) * TileCollision.TILE_SIZE)
		next_pos.x = wall_edge_x - float(move_dir) * 8.0
		velocity.x = 0.0

		# Check ladder auto-grab
		if _ladder_cooldown <= 0.0:
			var lad := collision.find_ladder_nearby(next_pos, move_dir)
			if bool(lad["hit"]):
				position = Vector2(float(lad["x"]), next_pos.y)
				facing_dir = int(lad["dir"])
				velocity = Vector2.ZERO
				grounded = false
				_enter_state(State.LADDER_HANG)
				return

		# Check wall-climb top corner grab BEFORE stopping/turning!
		if not grounded:
			var corner := collision.find_ledge_corner(next_pos, move_dir, 22.0)
			if bool(corner["hit"]):
				position = Vector2(float(corner["wall_x"]) - float(move_dir) * 8.0, float(corner["corner_y"]) + 28.0)
				velocity = Vector2.ZERO
				if _climb_queued or _hold_up or _buf_up > 0.0:
					_start_mantle()
				else:
					_enter_state(State.LEDGE_HANG)
				return

		# Wall run rebound / turn if running into solid wall
		if state in [State.RUN, State.ROLL]:
			facing_dir = -facing_dir
			velocity.x = float(facing_dir) * RUN_SPEED_BASE * 0.55

	# Clamp inside world horizontal bounds
	var max_world_x := float(collision.width * TileCollision.TILE_SIZE) - 8.0
	if next_pos.x < 8.0:
		next_pos.x = 8.0
		facing_dir = 1
		velocity.x = RUN_SPEED_BASE * 0.5
	elif next_pos.x > max_world_x:
		next_pos.x = max_world_x
		facing_dir = -1
		velocity.x = -RUN_SPEED_BASE * 0.5

	# Airborne top-corner grab (fixes wall-climb climbing into air past corner!)
	if not grounded and state in [State.WALL_CLIMB, State.JUMP, State.FALL, State.WALL_JUMP]:
		var corner_air := collision.find_ledge_corner(next_pos, facing_dir, 22.0)
		if bool(corner_air["hit"]) and (state == State.WALL_CLIMB or velocity.y >= -40.0):
			position = Vector2(float(corner_air["wall_x"]) - float(facing_dir) * 8.0, float(corner_air["corner_y"]) + 28.0)
			velocity = Vector2.ZERO
			if state == State.WALL_CLIMB or _climb_queued or _hold_up or _buf_up > 0.0:
				_start_mantle()
			else:
				_enter_state(State.LEDGE_HANG)
			return

	# Vertical floor check
	if state in [State.LADDER_CLIMB, State.LADDER_SLIDE, State.POLE_SLIDE]:
		position = next_pos
		return

	if velocity.y >= 0.0:
		var floor_hit := collision.find_floor_below(next_pos, 10.0 if grounded else 6.0, prev_pos.y)
		if bool(floor_hit["hit"]):
			next_pos.y = float(floor_hit["y"])
			var impact_vy := _peak_fall_speed
			velocity.y = 0.0
			_peak_fall_speed = 0.0
			if not grounded:
				grounded = true
				wall_climb_count = 0
				_climb_queued = false
				_coyote_timer = COYOTE_TIME
				if _landing_ready:
					_landing_ready = false
					_enter_state(State.LANDING)
					award_move(MoveId.LANDING, 50, 180)
				elif impact_vy > SAFE_FALL_SPEED:
					apply_stumble()
				elif state != State.ROLL:
					_enter_state(State.RUN)
			else:
				_coyote_timer = COYOTE_TIME
		else:
			if grounded:
				grounded = false
				_coyote_timer = COYOTE_TIME
				if state in [State.RUN, State.LANDING]:
					_enter_state(State.FALL)

	# Bottom-of-level safety clamp matching GameEngine l_a1_s
	var safety_y := collision.get_lowest_solid_y(next_pos.x) + 64.0
	if next_pos.y > safety_y:
		next_pos.y = collision.get_lowest_solid_y(next_pos.x)
		velocity.y = 0.0
		grounded = true
		apply_stumble()

	position = next_pos


func _check_mission_triggers() -> void:
	# Sprint (0) enforces sequential flag order; other modes allow any order
	var first_uncollected := -1
	for i in range(collected_flags.size()):
		if collected_flags[i] == 0:
			first_uncollected = i
			break

	for i in range(mission_flags.size()):
		if collected_flags[i] != 0:
			continue
		if mission_mode == 0 and i != first_uncollected:
			continue
		var fpos: Array = mission_flags[i]
		var wx := float(fpos[0]) * TileCollision.TILE_PX + 16.0
		var wy := float(fpos[1]) * TileCollision.TILE_PX + 16.0
		if position.distance_to(Vector2(wx, wy - 8.0)) <= 32.0:
			collected_flags[i] = 1
			score += 200 * flow_tier
			if skeleton != null:
				skeleton.trigger_expression(79, 450.0, true)
			if AudioManager != null:
				AudioManager.play_sfx(1)
			flag_collected.emit(i)
			if mission_mode == 0:
				break

	if not goal_triggered and mission_goal is Array and (mission_goal as Array).size() >= 2:
		var gx := float(mission_goal[0]) * TileCollision.TILE_PX + 16.0
		var gy := float(mission_goal[1]) * TileCollision.TILE_PX + 16.0
		if position.distance_to(Vector2(gx, gy - 8.0)) <= 36.0:
			var all_flags := true
			for cf in collected_flags:
				if cf == 0:
					all_flags = false
					break
			if all_flags or mission_mode == 2:
				goal_triggered = true
				goal_reached.emit()
