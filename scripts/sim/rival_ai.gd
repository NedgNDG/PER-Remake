class_name RivalAI
extends RefCounted

## Parkour AI controller driving a rival RunnerController using real physics
## (zero teleporting or cheating) across flags and goal waypoints.

var runner: RunnerController = null
var collision: TileCollision = null
var waypoints: Array[Vector2] = []
var current_waypoint_idx: int = 0
var finished: bool = false
var target_time_ms: int = 0

var _decision_cooldown: float = 0.0
var _turn_cooldown: float = 0.0
var _stuck_timer: float = 0.0
var _last_pos: Vector2 = Vector2.ZERO
var _flip_rng: RandomNumberGenerator = RandomNumberGenerator.new()


func setup(
	rival_runner: RunnerController,
	col: TileCollision,
	district_data: Dictionary,
	mission_data: Dictionary
) -> void:
	runner = rival_runner
	collision = col
	runner.ai_mode = true
	runner.player_controlled = false
	runner.set_collision(col)
	runner.set_character(int(district_data.get("theme_id", 2)))

	_flip_rng.seed = 1337 + int(district_data.get("id", 0)) * 97
	waypoints.clear()
	current_waypoint_idx = 0
	finished = false
	_decision_cooldown = 0.0
	_turn_cooldown = 0.0
	_stuck_timer = 0.0

	# Read target race duration from bot_bytes[114..117] + bot_param if present
	var bot_bytes: Array = district_data.get("bot_bytes", [])
	target_time_ms = int(district_data.get("sprint_time_ms", 60000))
	if bot_bytes.size() >= 118:
		var t_raw := (
			((int(bot_bytes[114]) & 0xFF) << 24)
			| ((int(bot_bytes[115]) & 0xFF) << 16)
			| ((int(bot_bytes[116]) & 0xFF) << 8)
			| (int(bot_bytes[117]) & 0xFF)
		)
		if t_raw > 5000:
			target_time_ms = t_raw + int(district_data.get("bot_param", 0))

	var flags: Array = mission_data.get("flags", [])
	for fpos in flags:
		if fpos is Array and (fpos as Array).size() >= 2:
			waypoints.append(Vector2(float(fpos[0]) * TileCollision.TILE_PX + 16.0, float(fpos[1]) * TileCollision.TILE_PX + 32.0))
	var goal: Variant = mission_data.get("goal", null)
	if goal is Array and (goal as Array).size() >= 2:
		waypoints.append(Vector2(float(goal[0]) * TileCollision.TILE_PX + 16.0, float(goal[1]) * TileCollision.TILE_PX + 32.0))

	var bot_start: Variant = mission_data.get("bot_start", null)
	var sp_arr: Array = bot_start if (bot_start is Array and (bot_start as Array).size() >= 2) else mission_data.get("start", [4, 10])
	var sp := Vector2(float(sp_arr[0]) * TileCollision.TILE_PX + 16.0, float(sp_arr[1]) * TileCollision.TILE_PX + 32.0)
	var start_dir := 1
	if not waypoints.is_empty() and waypoints[0].x < sp.x - 16.0:
		start_dir = -1
	runner.respawn(sp, start_dir, true)
	_last_pos = sp


func step_ai(delta: float) -> void:
	if runner == null or collision == null or finished:
		return
	_decision_cooldown = maxf(0.0, _decision_cooldown - delta)
	_turn_cooldown = maxf(0.0, _turn_cooldown - delta)

	# Advance waypoints when reached
	if current_waypoint_idx < waypoints.size():
		var wp := waypoints[current_waypoint_idx]
		if runner.position.distance_to(wp) <= 40.0:
			current_waypoint_idx += 1
			if current_waypoint_idx >= waypoints.size():
				finished = true

	var target := waypoints[current_waypoint_idx] if current_waypoint_idx < waypoints.size() else runner.position + Vector2(float(runner.facing_dir) * 200.0, 0.0)
	var dx := target.x - runner.position.x
	var dy := target.y - runner.position.y
	var dir := runner.facing_dir

	# Stuck detection: jump or reverse if barely moving
	if runner.position.distance_to(_last_pos) < 0.35:
		_stuck_timer += delta
	else:
		_stuck_timer = 0.0
	_last_pos = runner.position

	if _decision_cooldown <= 0.0:
		# 1. Hanging on ledge -> always mantle cleanly!
		if runner.state == RunnerController.State.LEDGE_HANG:
			runner.inject_action("up")
			_decision_cooldown = 0.12
		# 2. Ladder navigation
		elif runner.state in [RunnerController.State.LADDER_HANG, RunnerController.State.LADDER_CLIMB, RunnerController.State.LADDER_SLIDE]:
			runner.inject_action("up" if dy <= 16.0 else "down")
			_decision_cooldown = 0.25
		# 3. Pole slide navigation
		elif runner.state == RunnerController.State.POLE_SLIDE:
			if dy <= 24.0:
				runner.inject_action("forward" if dx * float(dir) >= 0.0 else "backward")
				_decision_cooldown = 0.22
		# 4. Falling fast -> Landing Roll!
		elif not runner.grounded and runner.velocity.y > 205.0:
			runner.inject_action("down")
			_decision_cooldown = 0.2
		# 5. Wall ahead while airborne -> climb, tic-tac, or wall jump
		elif not runner.grounded and bool(collision.find_wall_ahead(runner.position, dir, 18.0)["hit"]):
			if dy < -12.0 and runner.wall_climb_count < 3:
				runner.inject_action("up")
				_decision_cooldown = 0.18
			elif dy < -20.0:
				runner.inject_action("backward")
				_decision_cooldown = 0.22
		# 6. Grounded reactions
		elif runner.grounded and runner.state == RunnerController.State.RUN:
			var wall_ahead := collision.find_wall_ahead(runner.position, dir, 24.0)
			var low_obs := collision.find_low_obstacle_ahead(runner.position, dir, 28.0)
			var ceil_ahead := collision.has_low_ceiling_above(runner.position + Vector2(float(dir) * 20.0, 0.0))
			var dropoff := collision.is_near_dropoff(runner.position, dir, 22.0)

			if ceil_ahead:
				runner.inject_action("down")
				_decision_cooldown = 0.35
			elif bool(low_obs["hit"]):
				runner.inject_action("forward" if _flip_rng.randf() > 0.45 else "up")
				_decision_cooldown = 0.28
			elif bool(wall_ahead["hit"]):
				runner.inject_action("up")
				_decision_cooldown = 0.22
			elif dropoff:
				if dy > 48.0:
					runner.inject_action("down") # Dash Vault down!
				elif absf(dx) > 100.0:
					runner.inject_action("forward") # Tiger Vault across wide gap!
				else:
					runner.inject_action("up")
				_decision_cooldown = 0.30
			elif _stuck_timer > 0.45:
				runner.inject_action("up")
				_stuck_timer = 0.0
				_decision_cooldown = 0.25
			elif _turn_cooldown <= 0.0 and dx * float(dir) < -64.0 and absf(dy) < 96.0:
				runner.inject_action("backward")
				_turn_cooldown = 0.65
				_decision_cooldown = 0.20
			elif _flip_rng.randf() < 0.015 and absf(dx) > 120.0 and dy <= 16.0:
				runner.inject_action("forward")
				_decision_cooldown = 0.60

		# 7. Occasional mid-air flip when high & safe
		elif runner.state == RunnerController.State.JUMP and runner.velocity.y < -60.0 and _flip_rng.randf() < 0.03:
			runner.inject_action("forward")
			_decision_cooldown = 0.35

	runner.step_physics(delta)
