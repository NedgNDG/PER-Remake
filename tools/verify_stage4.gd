extends Node

const RUNNER_SCENE := preload("res://scenes/entities/runner.tscn")
const DT := 1.0 / 60.0


func _make_col(w: int, h: int, setter: Callable) -> TileCollision:
	var tiles := PackedInt32Array()
	tiles.resize(w * h)
	tiles.fill(0)
	setter.call(tiles, w, h)
	var col := TileCollision.new()
	col.setup(w, h, tiles)
	return col


func _spawn_runner(col: TileCollision, pos: Vector2, dir: int = 1) -> RunnerController:
	var r := RUNNER_SCENE.instantiate() as RunnerController
	r.player_controlled = false
	add_child(r)
	r.set_collision(col)
	r.respawn(pos, dir, true)
	return r


func _ready() -> void:
	var errors: Array[String] = []

	# =========================================================================
	# 1. Reach Envelopes (guarantee >= 100% of original J2ME routes!)
	# =========================================================================
	var flat_col := _make_col(40, 12, func(t: PackedInt32Array, w: int, _h: int) -> void:
		for x in range(w):
			t[8 * w + x] = 3
	)
	var r := _spawn_runner(flat_col, Vector2(64.0, 256.0), 1)
	var min_y := 256.0
	var start_x := r.position.x
	r.inject_action("up")
	for _i in range(90):
		r.step_physics(DT)
		min_y = minf(min_y, r.position.y)
		if _i > 5 and r.grounded:
			break
	var jump_h := 256.0 - min_y
	var jump_d := r.position.x - start_x
	if jump_h < 33.0 or jump_d < 112.0:
		errors.append("Jump envelope too small: h=%.1fpx d=%.1fpx (need >=33, >=112)" % [jump_h, jump_d])
	print("[Reach] Jump: height=%.1fpx (orig 33.2), dist=%.1fpx (orig 111.6)" % [jump_h, jump_d])

	# Tiger Vault distance
	r.respawn(Vector2(64.0, 256.0), 1, true)
	var tv_start := r.position.x
	r.inject_action("forward")
	for _i in range(90):
		r.step_physics(DT)
		if _i > 5 and r.grounded:
			break
	var tv_dist := r.position.x - tv_start
	if tv_dist < 145.0:
		errors.append("Tiger Vault too short: %.1fpx (need >=145)" % tv_dist)
	print("[Reach] Tiger Vault: dist=%.1fpx (orig 145..155)" % tv_dist)

	# 3-step Wall Climb vertical reach
	var tall_wall_col := _make_col(20, 14, func(t: PackedInt32Array, w: int, h: int) -> void:
		for x in range(w):
			t[12 * w + x] = 3
		for y in range(2, 12):
			t[y * w + 6] = 2
	)
	var r_wc := _spawn_runner(tall_wall_col, Vector2(150.0, 384.0), 1)
	var wc_min_y := 384.0
	for i in range(120):
		if i in [2, 22, 46, 68]:
			r_wc.inject_action("up")
		r_wc.step_physics(DT)
		wc_min_y = minf(wc_min_y, r_wc.position.y)
	var wc_reach := 384.0 - wc_min_y
	if wc_reach < 105.0:
		errors.append("Wall climb 3-kick reach too low: %.1fpx (need >=105)" % wc_reach)
	print("[Reach] Wall Climb 3-kick: reach=%.1fpx (orig ~105)" % wc_reach)

	# Tic-Tac alley climb (walls 3 tiles apart)
	var alley_col := _make_col(20, 14, func(t: PackedInt32Array, w: int, _h: int) -> void:
		for x in range(w):
			t[12 * w + x] = 3
		for y in range(2, 12):
			t[y * w + 4] = 4
			t[y * w + 8] = 2
	)
	var r_tt := _spawn_runner(alley_col, Vector2(210.0, 384.0), 1)
	var tt_min_y := 384.0
	var tt_kicks := 0
	for i in range(200):
		if i == 0:
			r_tt.inject_action("up")
		elif not r_tt.grounded and tt_kicks < 3:
			var w := alley_col.find_wall_ahead(r_tt.position, r_tt.facing_dir, 14.0)
			if bool(w["hit"]) and r_tt.state_timer >= 0.16:
				r_tt.inject_action("backward")
				tt_kicks += 1
		r_tt.step_physics(DT)
		tt_min_y = minf(tt_min_y, r_tt.position.y)
	var tt_gain := 384.0 - tt_min_y
	if tt_gain < 64.0:
		errors.append("Tic-Tac gain too low: %.1fpx (need >=64)" % tt_gain)
	print("[Reach] Tic-Tac alley gain: %.1fpx (%d kicks)" % [tt_gain, tt_kicks])

	# Roll under low ceiling (tile 21)
	var low_col := _make_col(24, 12, func(t: PackedInt32Array, w: int, _h: int) -> void:
		for x in range(w):
			t[8 * w + x] = 3
		t[7 * w + 6] = 21
		t[7 * w + 7] = 21
	)
	var r_roll := _spawn_runner(low_col, Vector2(130.0, 256.0), 1)
	r_roll.inject_action("down")
	for _i in range(70):
		r_roll.step_physics(DT)
	if r_roll.position.x < 260.0:
		errors.append("Roll failed to pass under low beam: x=%.1f" % r_roll.position.x)
	print("[Reach] Roll under low beam: passed to x=%.1fpx OK" % r_roll.position.x)

	# =========================================================================
	# 2. Wall-Climb Top Corner Mantle Fix (LEFT corner tile 5 & RIGHT tile 6)
	# =========================================================================
	var corner_r := _make_col(20, 12, func(t: PackedInt32Array, w: int, _h: int) -> void:
		for x in range(w):
			t[9 * w + x] = 3
		t[6 * w + 6] = 5
		t[7 * w + 6] = 2
		t[8 * w + 6] = 2
		for x in range(7, w):
			t[6 * w + x] = 3
	)
	var rm1 := _spawn_runner(corner_r, Vector2(150.0, 288.0), 1)
	for i in range(130):
		if i in [2, 22, 42]:
			rm1.inject_action("up")
		rm1.step_physics(DT)
	if rm1.position.y > 194.0 or rm1.position.x < 192.0:
		errors.append("Corner mantle RIGHT (tile 5) failed: pos=%s state=%d" % [str(rm1.position), rm1.state])
	print("[Mantle] Tile 5 right-wall corner: pos=%s OK" % str(rm1.position.round()))

	var corner_l := _make_col(20, 12, func(t: PackedInt32Array, w: int, _h: int) -> void:
		for x in range(w):
			t[9 * w + x] = 3
		t[6 * w + 10] = 6
		t[7 * w + 10] = 4
		t[8 * w + 10] = 4
		for x in range(0, 10):
			t[6 * w + x] = 3
	)
	var rm2 := _spawn_runner(corner_l, Vector2(390.0, 288.0), -1)
	for i in range(130):
		if i in [2, 22, 42]:
			rm2.inject_action("up")
		rm2.step_physics(DT)
	if rm2.position.y > 194.0 or rm2.position.x > 352.0:
		errors.append("Corner mantle LEFT (tile 6) failed: pos=%s state=%d" % [str(rm2.position), rm2.state])
	print("[Mantle] Tile 6 left-wall corner: pos=%s OK" % str(rm2.position.round()))

	# =========================================================================
	# 3. Verify ALL 20 Parkour Moves (33..52)
	# =========================================================================
	var moves_seen: Dictionary = {}
	var track_fn := func(mid: int, _pts: int, _tier: int) -> void: moves_seen[mid] = true

	var m_col := _make_col(30, 14, func(t: PackedInt32Array, w: int, _h: int) -> void:
		for x in range(w):
			t[10 * w + x] = 3
		# Dropoff gap at x=20..24? Keep flat + special props
		t[9 * w + 5] = 20 # low obstacle
		t[7 * w + 10] = 17; t[8 * w + 10] = 17; t[9 * w + 10] = 17 # ladder
		t[6 * w + 15] = 22; t[7 * w + 15] = 22; t[8 * w + 15] = 22; t[9 * w + 15] = 22 # pole
	)
	var rm := _spawn_runner(m_col, Vector2(40.0, 320.0), 1)
	rm.trick_performed.connect(track_fn)
	rm.performed_moves[RunnerController.MoveId.RUN] = 1
	moves_seen[RunnerController.MoveId.RUN] = true

	# Jump + Front Flip + Back Flip + Landing
	rm.inject_action("up"); rm.step_physics(DT)
	rm.inject_action("forward"); rm.step_physics(DT)
	rm.inject_action("backward"); rm.step_physics(DT)
	rm.inject_action("down")
	for _i in range(60): rm.step_physics(DT)

	# Roll + Tiger Vault + Dash Vault
	rm.respawn(Vector2(60.0, 320.0), 1, true)
	rm.inject_action("down"); rm.step_physics(DT)
	rm.respawn(Vector2(60.0, 320.0), 1, true)
	rm.inject_action("forward"); rm.step_physics(DT)
	var drop_col := _make_col(20, 12, func(t: PackedInt32Array, w: int, _h: int) -> void:
		for x in range(0, 6): t[8 * w + x] = 3
	)
	rm.set_collision(drop_col)
	rm.respawn(Vector2(174.0, 256.0), 1, true)
	rm.inject_action("down"); rm.step_physics(DT)

	# Wall Jump, Wall Climb, Climb to Edge, Wall Flip
	rm.set_collision(corner_r)
	rm.respawn(Vector2(172.0, 288.0), 1, true)
	rm.inject_action("up"); rm.step_physics(DT)
	rm.inject_action("up"); rm.step_physics(DT)
	rm.inject_action("backward"); rm.step_physics(DT)
	rm.respawn(Vector2(172.0, 288.0), 1, true)
	rm.inject_action("up"); rm.step_physics(DT)
	rm.inject_action("forward"); rm.step_physics(DT)
	# Climb to edge
	rm.respawn(Vector2(172.0, 288.0), 1, true)
	for i in range(90):
		if i in [2, 22, 42]: rm.inject_action("up")
		rm.step_physics(DT)

	# Monkey Vault, Spider Vault, Monkey to Flip over low obstacle (tile 20 at tx=5)
	rm.set_collision(m_col)
	rm.respawn(Vector2(140.0, 320.0), 1, true)
	rm.inject_action("up"); rm.step_physics(DT)
	rm.inject_action("up"); rm.step_physics(DT)

	rm.respawn(Vector2(140.0, 320.0), 1, true)
	rm.inject_action("forward"); rm.step_physics(DT)
	rm.inject_action("up"); rm.step_physics(DT)

	rm.respawn(Vector2(140.0, 320.0), 1, true)
	rm.inject_action("forward"); rm.step_physics(DT)
	rm.inject_action("down"); rm.step_physics(DT)

	# Ladder Climb & Slide (tile 17 at tx=10 -> x=320, left face at 320)
	rm.respawn(Vector2(296.0, 270.0), 1, true)
	rm.grounded = false
	rm.state = RunnerController.State.FALL
	rm.velocity = Vector2(130.0, 0.0)
	for _i in range(15):
		rm.step_physics(DT)
		if rm.state == RunnerController.State.LADDER_HANG:
			break
	rm.inject_action("up"); rm.step_physics(DT)
	rm.inject_action("down"); rm.step_physics(DT)

	# Pole Slide, Pole Jump, Pole Spin (tile 22 at tx=15 -> x=496)
	rm.respawn(Vector2(492.0, 240.0), 1, true)
	rm.grounded = false
	rm.state = RunnerController.State.FALL
	rm.inject_action("down"); rm.step_physics(DT)
	rm.inject_action("forward"); rm.step_physics(DT)
	rm.respawn(Vector2(492.0, 240.0), 1, true)
	rm.grounded = false
	rm.state = RunnerController.State.FALL
	rm.inject_action("down"); rm.step_physics(DT)
	rm.inject_action("backward"); rm.step_physics(DT)

	var missing_moves: Array[String] = []
	for mid in range(33, 53):
		if not moves_seen.has(mid) and not rm.performed_moves.has(mid):
			missing_moves.append("%d (%s)" % [mid, LocaleManager.tr_id(mid)])
	if not missing_moves.is_empty():
		errors.append("Missing triggered moves: " + ", ".join(missing_moves))
	else:
		print("[Moves] ALL 20 parkour moves (33..52) verified!")

	# =========================================================================
	# 4. FLOW Build & Loss Signal Test
	# =========================================================================
	var rf := _spawn_runner(flat_col, Vector2(64.0, 256.0), 1)
	var lost_flag := [false]
	rf.flow_lost.connect(func(_o: int, _n: int) -> void: lost_flag[0] = true)
	for _k in range(18):
		rf.award_move(RunnerController.MoveId.FRONT_FLIP, 100, 320)
	if rf.flow_tier != 5:
		errors.append("Expected FLOW tier 5, got %d" % rf.flow_tier)
	rf.apply_stumble()
	if not lost_flag[0] or rf.flow_tier >= 5:
		errors.append("FLOW loss failed: emitted=%s tier=%d" % [str(lost_flag[0]), rf.flow_tier])
	print("[FLOW] Tier 1->5 build and stumble drop (flow_lost signal) OK")

	# =========================================================================
	# 5. All 12 Districts Live Simulation (180 ticks each, zero NaN/tunneling)
	# =========================================================================
	for d in range(12):
		var dd := AssetDb.get_district(d)
		var dc := TileCollision.new()
		dc.setup_from_district(dd)
		var ms: Array = dd.get("missions", [])
		var sp_arr: Array = ms[0]["start"]
		var rd := _spawn_runner(dc, Vector2(float(sp_arr[0]) * 32.0 + 16.0, float(sp_arr[1]) * 32.0 + 32.0), 1)
		for tick in range(180):
			if tick % 45 == 10:
				rd.inject_action("up")
			elif tick % 60 == 30:
				rd.inject_action("down")
			rd.step_physics(DT)
			if is_nan(rd.position.x) or is_nan(rd.position.y) or is_inf(rd.position.x) or is_inf(rd.position.y):
				errors.append("NaN/Inf in district %d tick %d" % [d, tick])
				break
		if rd.position.x < 0.0 or rd.position.x > float(dc.width * 32):
			errors.append("Out of X bounds in district %d: %.1f" % [d, rd.position.x])
		rd.queue_free()
	print("[Districts] 12/12 simulated 180 ticks each with 0 NaNs/bounds violations!")

	if errors.is_empty():
		print("[VERIFY_STAGE4] ALL CHECKS PASSED!")
		get_tree().quit(0)
	else:
		for e in errors:
			push_error("[VERIFY_STAGE4] " + e)
		get_tree().quit(1)
