extends Node2D

var failures: Array[String] = []


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures.append(msg)
		push_error("[FAIL] " + msg)
	else:
		print("[PASS] " + msg)


func _ready() -> void:
	# Isolate SaveManager so verification NEVER touches the user's real user://saves.json!
	var orig_save_path := SaveManager.save_path
	var tmp_save_path := "user://_verify_overhaul_tmp.json"
	SaveManager.save_path = tmp_save_path
	SaveManager.reset_defaults()

	# 1. Verify I_a1_i physics tables & bold font loaded cleanly
	_check(AssetDb.i_a1_i_flat.size() >= 144 * 14, "I_a1_i flat table loaded (%d)" % AssetDb.i_a1_i_flat.size())
	_check(AssetDb.sin_lut_1024.size() == 512, "sin_lut_1024 loaded (%d)" % AssetDb.sin_lut_1024.size())
	_check(AssetDb.i_a1_i_flat[2 * 14 + 6] == 277, "State 2 clip == 277 (real RUN, got %d)" % AssetDb.i_a1_i_flat[2 * 14 + 6])
	var gf := UiTheme.get_game_font()
	_check(gf != null and gf != ThemeDB.fallback_font, "Bold Playman font loaded (playman_bold.ttf)")

	# 2. Verify Playman/Blaise skin mapping matches GameEngine.java:6462 (var4 = 1 - by)
	var sk := RunnerSkeleton.new()
	add_child(sk)
	sk.character_id = 0 # Playman -> skin_id 1 -> sid 25->82, 34->127, 13->-1
	var p_head := PackedInt32Array([0, 0, 25 << 3, 0, 0, 0, 0, 0, 25 << 3, 0, 0, 0])
	var p_body := PackedInt32Array([0, 0, 34 << 3, 0, 0, 0, 0, 0, 34 << 3, 0, 0, 0])
	var p_pony := PackedInt32Array([0, 0, 13 << 3, 0, 0, 0, 0, 0, 13 << 3, 0, 0, 0])
	_check((sk._skin_override(1 << 8, p_head) >> 3) == 82, "Playman (0) head sid 25 -> 82")
	_check((sk._skin_override(1 << 8, p_body) >> 3) == 127, "Playman (0) torso sid 34 -> 127")
	_check(sk._skin_override(1 << 8, p_pony) == -1, "Playman (0) hides ponytail sid 13 -> -1")
	sk.character_id = 1 # Blaise -> skin_id 0 -> keeps base sid 25, 34, 13
	_check((sk._skin_override(1 << 8, p_head) >> 3) == 25, "Blaise (1) keeps base head sid 25")
	_check((sk._skin_override(1 << 8, p_body) >> 3) == 34, "Blaise (1) keeps base torso sid 34")
	_check((sk._skin_override(1 << 8, p_pony) >> 3) == 13, "Blaise (1) keeps ponytail sid 13")
	sk.queue_free()

	# 3. Authentic run transition S0 -> S2 (clip 277) + movement on District 0
	var sim := PlaymanSim.new()
	add_child(sim)
	var d0 := AssetDb.get_district(0)
	var m0: Dictionary = (d0.get("missions", []) as Array)[0]
	var s0: Array = m0.get("start", [3, 8])
	sim.setup_level(d0, 0)
	sim.reset_runner(int(s0[0]), int(s0[1]), true)
	sim.set_character(0)
	sim.reset_score_and_flow()
	_check((sim._skin_override(1 << 8, p_head) >> 3) == 82, "PlaymanSim Playman (0) head sid 25 -> 82")
	var start_x := sim.position.x
	var saw_state_0 := (sim.state_id == 0)
	var saw_state_2 := false
	var saw_clip_277 := false
	var nan_seen := false
	var mono_ok := true
	for t in range(90):
		sim.step_30ms(0)
		if sim.state_id == 0:
			saw_state_0 = true
		if sim.state_id == 2:
			saw_state_2 = true
			if AssetDb.i_a1_i_flat[sim.state_id * 14 + 6] == 277:
				saw_clip_277 = true
			# Test monotonic interpolation across 5 sub-frames
			var prev_u := -1.0
			for sub in range(5):
				sim._interp_alpha = float(sub) / 4.0
				var info := sim.get_draw_pose_info()
				var u := float(info["w"]) + (1.0 if (bool(info["stepped"]) and int(info["b"]) == sim._curr_pose_b and int(info["a"]) == sim._curr_pose_a) else 0.0)
				if prev_u >= 0.0 and u + 0.001 < prev_u:
					mono_ok = false
				prev_u = u
		if is_nan(sim.position.x) or is_nan(sim.position.y):
			nan_seen = true
	var delta_x := sim.position.x - start_x
	_check(saw_state_0, "Runner starts in S0 (running start)")
	_check(saw_state_2 and saw_clip_277, "Runner transitions S0 -> S2 (real RUN clip=277)")
	_check(delta_x > 120.0, "Runner advances authentically right (dx=%.1f px)" % delta_x)
	_check(not nan_seen, "No NaN positions during D0 run")
	_check(mono_ok, "Monotonic cross-keyframe limb interpolation across S2 frames")

	# 4. Controls check (EXACT GameEngine.java:5684-5699 bitmasks!)
	# 4a. Pressing RIGHT (4|16) while running right must NOT turn around!
	sim.reset_runner(int(s0[0]), int(s0[1]), true)
	for _t in range(40):
		sim.step_30ms(0)
	var dir_before := sim.ent.b_z
	sim.inject_action("right")
	var r_mask := sim._build_input_mask()
	_check((r_mask & 4) != 0 and (r_mask & 16) != 0 and (r_mask & 32) == 0, "RIGHT facing right builds mask 4|16 (got %d)" % r_mask)
	sim.step_30ms(r_mask)
	var turned_on_right := (sim.state_id in [6, 8]) or (sim.ent.b_z != dir_before)
	_check(not turned_on_right, "Pressing RIGHT while running right does NOT turn around (st=%d, bz=%s)" % [sim.state_id, str(sim.ent.b_z)])

	# 4b. Pressing LEFT (8|32) while running right triggers turn-around S6/S8!
	sim.reset_runner(int(s0[0]), int(s0[1]), true)
	for _t in range(40):
		sim.step_30ms(0)
	sim.inject_action("left")
	var l_mask := sim._build_input_mask()
	_check((l_mask & 8) != 0 and (l_mask & 32) != 0 and (l_mask & 16) == 0, "LEFT facing right builds mask 8|32 (got %d)" % l_mask)
	var saw_turn := false
	for t in range(10):
		sim.step_30ms(l_mask if t == 0 else 0)
		if sim.state_id in [6, 8]:
			saw_turn = true
	_check(saw_turn, "Pressing LEFT while running right triggers turn-around S6/S8")

	# 4c. Jump + RIGHT triggers Front Flip (S63), Jump + LEFT triggers Back Flip (S64)!
	sim.reset_runner(int(s0[0]), int(s0[1]), true)
	for _t in range(40):
		sim.step_30ms(0)
	var saw_front_flip := false
	for t in range(20):
		var mk := 1 if t == 0 else ((4 | 16) if t == 4 else 0)
		sim.step_30ms(mk)
		if sim.state_id == 63:
			saw_front_flip = true
	_check(saw_front_flip, "Jump + RIGHT triggers Front Flip (S63)")

	sim.reset_runner(int(s0[0]), int(s0[1]), true)
	for _t in range(40):
		sim.step_30ms(0)
	var saw_back_flip := false
	for t in range(20):
		var mk := 1 if t == 0 else ((8 | 32) if t == 4 else 0)
		sim.step_30ms(mk)
		if sim.state_id == 64:
			saw_back_flip = true
	_check(saw_back_flip, "Jump + LEFT triggers Back Flip (S64)")

	# 4d. Ladder grab & climb continuity check (no 48-px jump in camera focus or draw interp!)
	var lad_dist := -1
	var lad_x := -1
	var lad_y := -1
	for did in range(AssetDb.get_district_count()):
		var ld := AssetDb.get_district(did)
		var lw := int(ld.get("width", 0))
		var lh := int(ld.get("height", 0))
		var lt: Array = ld.get("tiles", [])
		for y in range(2, lh - 2):
			for x in range(2, lw - 2):
				if int(lt[y * lw + x]) == 17 and int(lt[(y - 1) * lw + x]) == 17 and int(lt[y * lw + (x - 1)]) == 0 and int(lt[(y + 1) * lw + (x - 1)]) in [1, 3, 5, 6]:
					lad_dist = did; lad_x = x; lad_y = y; break
			if lad_dist >= 0: break
		if lad_dist >= 0: break
	if lad_dist >= 0:
		sim.setup_level(AssetDb.get_district(lad_dist), 0)
		sim.reset_runner(lad_x - 1, lad_y, true)
		sim.ent.b_z = true
		var prev_focus := sim.get_camera_focus_pos()
		var max_cam_step := 0.0
		var saw_cz_flip := false
		var cz_snap_ok := true
		for t in range(80):
			var prev_cz := sim.ent.c_z
			var mk := 1 if (t == 6 or (sim.ent.c_z and t % 8 == 0)) else 0
			sim.step_30ms(mk)
			var cur_focus := sim.get_camera_focus_pos()
			var step_d := prev_focus.distance_to(cur_focus)
			if step_d > max_cam_step:
				max_cam_step = step_d
			prev_focus = cur_focus
			if sim.ent.c_z != prev_cz:
				saw_cz_flip = true
				if sim._prev_draw_px.distance_to(sim._curr_draw_px) > 0.01:
					cz_snap_ok = false
		_check(max_cam_step < 18.0, "Ladder D%02d (%d,%d) camera focus smooth (max_step=%.1f px, cz_flip=%s)" % [lad_dist, lad_x, lad_y, max_cam_step, str(saw_cz_flip)])
		_check(cz_snap_ok, "Pivot switch (c_z flip) snaps _prev_draw_px to eliminate 48px smear")
	else:
		print("[INFO] No standalone ladder test tile found")

	# 5. All 12 districts simulate 240 ticks with zero NaNs
	for did in range(AssetDb.get_district_count()):
		var dd := AssetDb.get_district(did)
		var ms: Array = dd.get("missions", [])
		if ms.is_empty():
			continue
		var mm: Dictionary = ms[0]
		var sp: Array = mm.get("start", [4, 10])
		sim.setup_level(dd, 0)
		sim.reset_runner(int(sp[0]), int(sp[1]), true)
		var ok := true
		for t in range(240):
			var mask := 1 if (t % 35 == 10) else (2 if (t % 55 == 25) else 0)
			sim.step_30ms(mask)
			if is_nan(sim.position.x) or is_nan(sim.position.y):
				ok = false
				break
		_check(ok, "District %02d simulates 240 ticks with zero NaNs (end=%.0f,%.0f)" % [did, sim.position.x, sim.position.y])

	# 6. Original bot_bytes replay on D0, D2, D5, D9
	for did in [0, 2, 5, 9]:
		var dd := AssetDb.get_district(did)
		var ms: Array = dd.get("missions", [])
		var mm: Dictionary = ms[0]
		var bs_v: Variant = mm.get("bot_start", null)
		var bs: Array = bs_v if (bs_v is Array and (bs_v as Array).size() >= 2) else mm.get("start", [4, 10])
		var bot := PlaymanSim.new()
		bot.is_bot = true
		add_child(bot)
		bot.setup_level(dd, 0)
		bot.reset_runner(int(bs[0]), int(bs[1]), true)
		var p0 := bot.position
		var bot_ok := true
		for t in range(300):
			var bm := bot.bot_reader.next_mask()
			if bm < 0:
				break
			bot.step_30ms(bm)
			if is_nan(bot.position.x) or is_nan(bot.position.y):
				bot_ok = false
				break
		var moved := p0.distance_to(bot.position)
		_check(bot_ok and moved > 60.0, "Bot rival D%02d replays bot_bytes cleanly (moved=%.1f px, len=%d)" % [did, moved, bot.bot_reader.bytes.size()])
		bot.queue_free()

	# 7. Check OriginalFlowHud & MenuRoot across all 11 screens in RU and EN
	var hud := OriginalFlowHud.new()
	add_child(hud)
	for fv in [0, 512, 1024, 2500, 4096, 5120]:
		hud.update_flow(fv, 0)
	_check(hud.flow_value == 5120, "OriginalFlowHud accepts all flow values 0..5120")
	hud.queue_free()

	var menu := MenuRoot.new()
	add_child(menu)
	var screens := ["main", "character", "districts", "missions", "moves", "stats", "options", "help", "about", "multiplayer", "mp_results"]
	for loc in ["ru", "en"]:
		LocaleManager.set_locale(loc)
		for sc in screens:
			menu.open_screen(sc)
	_check(menu.current_screen == "mp_results", "MenuRoot opened all 11 screens in RU and EN")
	menu.queue_free()

	# 8. Check Main scene instantiates, MentorNpc (Spike!) appears on D0M0 at [1, 8]
	var main_packed: PackedScene = load("res://scenes/main/main.tscn")
	_check(main_packed != null, "main.tscn loaded cleanly")
	if main_packed != null:
		var main_inst := main_packed.instantiate()
		add_child(main_inst)
		await get_tree().process_frame
		main_inst._start_gameplay(0, 0, false)
		await get_tree().process_frame
		var runner_node := main_inst.get_node_or_null("WorldView/Runner")
		var rival_node := main_inst.get_node_or_null("WorldView/RivalRunner")
		var mentor_node := main_inst.get_node_or_null("WorldView/MentorNpc")
		var flow_node := main_inst.get_node_or_null("HudLayer/OriginalFlowHud")
		_check(runner_node is PlaymanSim, "WorldView/Runner is PlaymanSim")
		_check(rival_node is PlaymanSim and (rival_node as PlaymanSim).is_bot, "WorldView/RivalRunner is PlaymanSim (is_bot=true)")
		_check(mentor_node is MentorNpc and (mentor_node as MentorNpc).visible and (mentor_node as MentorNpc).character_id == 2, "WorldView/MentorNpc shows Spike (char_id=2) on D0M0")
		if mentor_node is MentorNpc:
			_check(absf((mentor_node as MentorNpc).position.x - 48.0) < 1.0 and absf((mentor_node as MentorNpc).position.y - 288.0) < 1.0, "Spike MentorNpc positioned at tile [1,8] (48,288 px)")
		_check(flow_node is OriginalFlowHud, "HudLayer/OriginalFlowHud is OriginalFlowHud")

		# 9. Verify Round-4 fixes:
		# 9a. RU localization: "Блейз" present, zero "Блэйзи"/"Блейзи", translated Options keys
		LocaleManager.set_locale("ru")
		_check(LocaleManager.tr_id(129) == "Блейз", "RU id 129 == 'Блейз' (got '%s')" % LocaleManager.tr_id(129))
		_check(LocaleManager.tr_id(82).find("Блейз") >= 0 and LocaleManager.tr_id(82).find("Блэйзи") < 0 and LocaleManager.tr_id(82).find("Блейзи") < 0, "RU id 82 uses 'Блейз' only")
		_check(LocaleManager.tr_id(131).find("Блейз") >= 0 and LocaleManager.tr_id(131).find("Блэйзи") < 0 and LocaleManager.tr_id(131).find("Блейзи") < 0, "RU id 131 uses 'Блейз' only")
		_check(LocaleManager.tr_extra("tod_auto", "") == "Как в уровне", "RU tod_auto translated")
		_check(LocaleManager.tr_extra("tod_day", "") == "День", "RU tod_day translated")
		_check(LocaleManager.tr_extra("tod_sunset", "") == "Закат", "RU tod_sunset translated")
		_check(LocaleManager.tr_extra("tod_night", "") == "Ночь", "RU tod_night translated")
		_check(LocaleManager.tr_extra("unlock_all", "") == "Открыть все районы", "RU unlock_all translated")
		_check(LocaleManager.tr_extra("tour_hint", "").find("Обзор трассы") >= 0, "RU tour_hint translated")

		# 9b. Ledge-edge press-DOWN (S94 -> S95 -> S22 ex=29 teleport) snaps _prev_draw_px == _curr_draw_px with zero NaNs
		var ledge_dist := -1
		var ledge_x := -1
		var ledge_y := -1
		for did in range(AssetDb.get_district_count()):
			var ld := AssetDb.get_district(did)
			var lw := int(ld.get("width", 0))
			var lh := int(ld.get("height", 0))
			var lt: Array = ld.get("tiles", [])
			for y in range(2, lh - 3):
				for x in range(2, lw - 3):
					var tv := int(lt[y * lw + x])
					var below := int(lt[(y + 1) * lw + x])
					if tv == 0 and below == 6 and int(lt[(y + 1) * lw + (x + 1)]) == 0 and int(lt[(y + 2) * lw + (x + 1)]) == 0:
						ledge_dist = did; ledge_x = x; ledge_y = y; break
				if ledge_dist >= 0: break
			if ledge_dist >= 0: break
		if ledge_dist >= 0:
			sim.setup_level(AssetDb.get_district(ledge_dist), 0)
			sim.reset_runner(ledge_x, ledge_y, true)
			sim.ent.b_z = true
			sim.ent.k = ledge_x * 1024 + 900
			sim.ent.l = ledge_y * 1024 + 1024
			sim.ent.o = sim.ent.k
			sim.ent.p = sim.ent.l
			sim._curr_draw_px = sim._compute_draw_px()
			sim._prev_draw_px = sim._curr_draw_px
			sim._enter_state(94)
			var saw_snap_on_cut := false
			var ledge_nan := false
			for t in range(40):
				var p_before := sim._curr_draw_px
				var prev_st := sim.state_id
				sim.step_30ms(0)
				if is_nan(sim.position.x) or is_nan(sim.position.y):
					ledge_nan = true
				var djump := p_before.distance_to(sim._curr_draw_px)
				if sim._teleported_this_tick or (sim.state_id != prev_st and djump > 24.0):
					if sim._prev_draw_px.distance_to(sim._curr_draw_px) < 0.01:
						saw_snap_on_cut = true
					else:
						saw_snap_on_cut = false
						break
			_check(not ledge_nan and saw_snap_on_cut, "Ledge-edge DOWN S94->S95->S22 snaps draw origin on teleport only (D%02d %d,%d)" % [ledge_dist, ledge_x, ledge_y])
		else:
			print("[INFO] No standalone ledge tile found for S94 test")

		# 9c. Warmup 2 (D0M1) dialogue page 1 pans camera to Flag 0, page 2 returns toward start
		main_inst._start_gameplay(0, 1, true)
		await get_tree().process_frame
		var dlg_node := main_inst.get_node("HudLayer/DialogueOverlay") as DialogueOverlay
		var cam_node := main_inst.get_node("WorldView/AdaptiveCamera") as AdaptiveCamera
		var mm_node := main_inst.get_node("MissionManager") as MissionManager
		var runner_node2 := main_inst.get_node("WorldView/Runner") as PlaymanSim
		var start_focus_x := cam_node._clamp_target(runner_node2.get_camera_focus_pos() + Vector2(60.0, -12.0)).x
		dlg_node.advance() # -> page 1
		await get_tree().process_frame
		var pan_p1_x := cam_node.target_pos.x
		dlg_node.advance() # -> page 2
		await get_tree().process_frame
		var pan_p2_x := cam_node.target_pos.x
		_check(pan_p1_x > start_focus_x + 400.0, "Warmup 2 (D0M1) page 1 pans camera to Flag 0 (start=%.1f -> target_x=%.1f)" % [start_focus_x, pan_p1_x])
		_check(absf(pan_p2_x - start_focus_x) < 5.0, "Warmup 2 (D0M1) page 2 returns camera toward start (target_x=%.1f, start=%.1f)" % [pan_p2_x, start_focus_x])

		# 9d. Sprint (D2M1) intro close enters COURSE_TOUR, finish_course_tour() transitions to RUNNING
		main_inst._start_gameplay(2, 1, true)
		await get_tree().process_frame
		dlg_node.advance() # closes 1-page intro -> COURSE_TOUR
		await get_tree().process_frame
		var entered_tour := (mm_node.phase == MissionManager.Phase.COURSE_TOUR) and cam_node.is_tour_active()
		_check(entered_tour, "Sprint (D2M1) intro close enters COURSE_TOUR (phase=%d, tour=%s)" % [mm_node.phase, str(cam_node.is_tour_active())])
		main_inst._finish_course_tour()
		await get_tree().process_frame
		_check(mm_node.phase == MissionManager.Phase.RUNNING and not cam_node.is_tour_active(), "finish_course_tour() transitions to RUNNING")

		# 10. Round-5 fixes verification:
		# 10a. Roof climb-up (S115) & fast fall (S22 -> S23 -> S15) keep smooth interpolation active
		sim.setup_level(AssetDb.get_district(0), 0)
		sim.reset_runner(10, 8, true)
		sim.ent.b_z = true
		sim._enter_state(115)
		sim._prev_draw_px = sim._curr_draw_px
		var s115_stepped := false
		for t in range(20):
			sim.step_30ms(0)
			if sim.state_id == 115 and sim._anim_stepped:
				s115_stepped = true
		_check(s115_stepped, "S115 climb-up advances keyframes smoothly without forcing _anim_stepped=false")

		if ledge_dist >= 0:
			sim.setup_level(AssetDb.get_district(ledge_dist), 0)
			sim.reset_runner(ledge_x, ledge_y, true)
			sim.ent.b_z = true
			sim.ent.k = ledge_x * 1024 + 900
			sim.ent.l = ledge_y * 1024 + 1024
			sim.ent.o = sim.ent.k
			sim.ent.p = sim.ent.l
			sim._curr_draw_px = sim._compute_draw_px()
			sim._prev_draw_px = sim._curr_draw_px
			sim._enter_state(94)
			var interp_active_ticks := 0
			for t in range(55):
				sim.step_30ms(0)
				if sim.state_id in [22, 23, 15] and not sim._teleported_this_tick:
					if sim._prev_draw_px.distance_to(sim._curr_draw_px) > 0.5:
						interp_active_ticks += 1
			_check(interp_active_ticks >= 3, "S22->S23->S15 fall keeps 60..240 FPS draw interpolation active (%d ticks)" % interp_active_ticks)

		# 10b. Tutorial/challenge hint arrows switch (0,1) -> (2,3) after flag pickup
		var lr := LevelRenderer.new()
		add_child(lr)
		for pair in [[0, 0, 4], [0, 1, 5], [2, 0, 3], [3, 0, 3], [6, 0, 3]]:
			lr.load_district(pair[0], pair[1])
			var before := lr.get_animated_scene_frames(pair[2])
			lr.collected_flags = PackedInt32Array([1])
			var after := lr.get_animated_scene_frames(pair[2])
			_check(before == Vector2i(0, 1) and after == Vector2i(2, 3), "Arrows D%02dM%d (mode %d) switch (0,1)->(2,3) on flag pickup" % [pair[0], pair[1], pair[2]])
		lr.load_district(5, 0)
		lr.collected_flags = PackedInt32Array([1])
		_check(lr.get_animated_scene_frames(3) == Vector2i(0, 1), "Arrows D05M0 (mode 3) stay (0,1) on flag pickup")
		lr.queue_free()

		# 10c. Startup intro default setting, locales, lifecycle, and main launch flow
		SaveManager.reset_defaults()
		_check(bool(SaveManager.get_setting("show_intro", false)) == true, "SaveManager default show_intro == true")
		LocaleManager.set_locale("ru")
		_check(LocaleManager.tr_extra("show_intro", "") == "Заставка при запуске", "RU show_intro translated")
		LocaleManager.set_locale("en")
		_check(LocaleManager.tr_extra("show_intro", "") == "Startup intro", "EN show_intro translated")
		LocaleManager.set_locale("ru")
		var io := IntroOverlay.new()
		add_child(io)
		var fin_hit := [false]
		io.finished.connect(func() -> void: fin_hit[0] = true)
		io.start(false)
		_check(io.visible, "IntroOverlay visible after start()")
		io.set_preview_ms(8200.0)
		io.queue_redraw()
		io.skip()
		_check(not io.visible and bool(fin_hit[0]), "IntroOverlay skip() hides and emits finished")
		io.queue_free()

		var main_intro := main_packed.instantiate()
		SaveManager.set_setting("show_intro", true, false)
		add_child(main_intro)
		await get_tree().process_frame
		var intro_node := main_intro.get_node_or_null("MenuLayer/IntroOverlay") as IntroOverlay
		_check(intro_node != null and intro_node.visible, "Main launches into IntroOverlay when show_intro=true")
		main_intro.queue_free()

		var main_nointro := main_packed.instantiate()
		SaveManager.set_setting("show_intro", false, false)
		add_child(main_nointro)
		await get_tree().process_frame
		var intro_node2 := main_nointro.get_node_or_null("MenuLayer/IntroOverlay") as IntroOverlay
		var menu_node2 := main_nointro.get_node_or_null("MenuLayer/MenuRoot") as MenuRoot
		_check(intro_node2 != null and not intro_node2.visible and menu_node2 != null and menu_node2.visible, "Main skips IntroOverlay to MenuRoot when show_intro=false")
		main_nointro.queue_free()

		# 11. Round-6 fixes verification:
		# 11a. Sprint (D2M1) pre-race poses: both Playman & Trix stand upright in clip 228 (c_i==229) facing each other
		main_inst._start_gameplay(2, 1, true)
		await get_tree().process_frame
		var r_p := main_inst.get_node("WorldView/Runner") as PlaymanSim
		var r_b := main_inst.get_node("WorldView/RivalRunner") as PlaymanSim
		_check(r_p.anim.c_i == 229 and not r_p.ent.b_z, "Sprint D2M1 intro: Playman in idle clip 228 facing left toward rival (c_i=%d, bz=%s)" % [r_p.anim.c_i, str(r_p.ent.b_z)])
		_check(r_b.anim.c_i == 229 and r_b.ent.b_z, "Sprint D2M1 intro: Rival in idle clip 228 facing right toward player (c_i=%d, bz=%s)" % [r_b.anim.c_i, str(r_b.ent.b_z)])
		dlg_node.advance() # closes intro -> COURSE_TOUR
		await get_tree().process_frame
		_check(r_p.anim.c_i == 229 and r_b.anim.c_i == 229, "Sprint D2M1 course tour: both remain in idle clip 228")
		main_inst._finish_course_tour()
		await get_tree().process_frame
		_check(r_p.state_id == 0 and r_p.anim.c_i == 400 and r_p.ent.b_z, "Sprint D2M1 launch: Playman enters S0 clip 399 facing right (st=%d, c_i=%d, bz=%s)" % [r_p.state_id, r_p.anim.c_i, str(r_p.ent.b_z)])
		_check(r_b.anim.c_i == 229, "Sprint D2M1 launch: Rival stays in idle clip 228 during start delay (delay=%d ms)" % r_b.bot_reader.delay_ms)
		for _t in range(40):
			if r_b.sim_time_ms >= r_b.bot_reader.delay_ms:
				var bm := r_b.bot_reader.next_mask()
				r_b.step_30ms(0 if bm < 0 else bm)
			else:
				r_b.sim_time_ms += 30
		_check(r_b.state_id == 2 and r_b.anim.c_i == 278, "Sprint D2M1 post-delay: Rival enters S2 RUN clip 277 (st=%d, c_i=%d)" % [r_b.state_id, r_b.anim.c_i])

		# 11b. MissionResultOverlay "В меню" button returns to Mission Select
		var res_node := main_inst.get_node("HudLayer/MissionResultOverlay") as MissionResultOverlay
		var menu_btn := res_node.get_node_or_null("Center/Panel/Margin/VBox/Buttons/MenuBtn") as Button
		var menu_node3 := main_inst.get_node("MenuLayer/MenuRoot") as MenuRoot
		LocaleManager.set_locale("ru")
		res_node.show_result({"won": true, "title_id": 177, "score": 1000, "time_ms": 5000})
		_check(menu_btn != null and menu_btn.visible and menu_btn.text == "В меню", "Result overlay MenuBtn visible and RU == 'В меню' (got '%s')" % (menu_btn.text if menu_btn else "null"))
		LocaleManager.set_locale("en")
		res_node.show_result({"won": false, "title_id": 176, "score": 500, "time_ms": 8000})
		_check(menu_btn != null and menu_btn.visible and menu_btn.text == "Menu", "Result overlay MenuBtn visible on loss and EN == 'Menu' (got '%s')" % (menu_btn.text if menu_btn else "null"))
		LocaleManager.set_locale("ru")
		res_node.menu_pressed.emit()
		await get_tree().process_frame
		_check(menu_node3.visible and menu_node3.current_screen == "missions" and menu_node3.selected_district == 2 and not main_inst._in_gameplay, "Result MenuBtn returns to Mission Select for D02")

		# 12. Round-7 Multiplayer overhaul verification
		# 12a. Exact J2ME rank_points_for_place & compute_tab_tables (10, 6, 5, 4, 0 DQ, shared tie rank)
		_check(MultiplayerSession.rank_points_for_place(0, false) == 10, "MP 1st place == 10 pts")
		_check(MultiplayerSession.rank_points_for_place(1, false) == 6, "MP 2nd place == 6 pts")
		_check(MultiplayerSession.rank_points_for_place(2, false) == 5, "MP 3rd place == 5 pts")
		_check(MultiplayerSession.rank_points_for_place(3, false) == 4, "MP 4th place == 4 pts")
		_check(MultiplayerSession.rank_points_for_place(0, true) == 0, "MP DQ == 0 pts")
		var mps := MultiplayerSession.new()
		mps.setup_players([
			{"name": "P1", "char_id": 0},
			{"name": "P2", "char_id": 1},
			{"name": "P3", "char_id": 2},
			{"name": "P4", "char_id": 3},
		])
		mps.current_index = 0; mps.record_turn_result(4000, 10000, false) # time 1st(10) + score 2nd(6) = 16
		mps.current_index = 1; mps.record_turn_result(5000, 12000, false) # time 2nd(6) + score 1st(10) = 16 (tie!)
		mps.current_index = 2; mps.record_turn_result(2000, 15000, false) # time 3rd(5) + score 3rd(5) = 10
		mps.current_index = 3; mps.record_turn_result(0, 60000, true)     # DQ = 0
		var tabs := mps.compute_tab_tables()
		var ov: Array = tabs["overall"]
		_check(int(ov[0]["points"]) == 16 and int(ov[1]["points"]) == 16 and int(ov[0]["rank"]) == 1 and int(ov[1]["rank"]) == 1, "MP overall shared rank 1 on tie (16 vs 16)")
		_check(int(ov[2]["points"]) == 10 and int(ov[2]["rank"]) == 3, "MP overall skips rank 2 after tie (rank 3)")
		_check(int(ov[3]["points"]) == 0 and bool(ov[3]["disqualified"]), "MP DQ player last with 0 pts")

		# 12b. Character head sprite IDs (GameEngine.l_ri)
		var expected_heads := [82, 81, 87, 92, 97, 102, 107, 112, 117, 122]
		var heads_ok := true
		for ci in range(10):
			if MenuRoot.character_head_sid(ci) != expected_heads[ci]:
				heads_ok = false
		_check(heads_ok, "MenuRoot.character_head_sid(0..9) matches GameEngine.l_ri()")

		# 12c. Lobby roster, character cycling, name editing persistence, MP mission filter & 3-tab results
		SaveManager.reset_defaults()
		var mp_menu := MenuRoot.new()
		add_child(mp_menu)
		mp_menu.mp_setup_mode = true
		mp_menu.open_screen("multiplayer")
		mp_menu._step_mp_count(2) # 2 -> 4
		_check(mp_menu.mp_player_count == 4 and int(SaveManager.get_setting("mp_player_count", 0)) == 4, "MP lobby count change persists (4)")
		mp_menu._step_mp_char(1, 3) # 1 -> 4
		_check(int(mp_menu.mp_players[1]["char_id"]) == 4, "MP lobby cycles player character (1 -> 4)")
		mp_menu.open_mp_name_editor(0)
		_check(mp_menu.mp_edit_idx == 0 and mp_menu._mp_name_edit != null, "MP name editor opens")
		mp_menu._mp_name_edit.text = "ТестИмя"
		mp_menu._close_mp_name_editor(true)
		_check(mp_menu.mp_edit_idx == -1 and mp_menu.get_mp_player_display_name(0) == "ТестИмя", "MP name editor saves custom Cyrillic name")
		var d0_mp_modes := mp_menu._get_selectable_mission_indices(0)
		var d0_ms: Array = AssetDb.get_district(0).get("missions", [])
		var filter_ok := not d0_mp_modes.is_empty()
		for mi in d0_mp_modes:
			if int((d0_ms[mi] as Dictionary).get("mode", -1)) not in [0, 1, 2]:
				filter_ok = false
		_check(filter_ok and d0_mp_modes.size() < d0_ms.size(), "MP mission filter on D0 excludes warmups/challenges (%s)" % str(d0_mp_modes))
		mp_menu.show_mp_results(tabs)
		mp_menu._step_mp_results_tab(1)
		mp_menu._step_mp_results_tab(1)
		_check(mp_menu.current_screen == "mp_results" and mp_menu.mp_results_tab == 2, "MP 3-tab results switches cleanly 0->1->2")
		mp_menu.queue_free()

		# 12d. Full main.gd multiplayer turn flow (Get Ready -> Turn Result -> Next -> 3-Tab Results)
		main_inst._start_multiplayer_session(2, 1, [
			{"name": "Алиса", "char_id": 1},
			{"name": "Боб", "char_id": 2},
		])
		await get_tree().process_frame
		_check(main_inst._mp_active and mm_node.phase == MissionManager.Phase.INTRO_DIALOGUE and r_p.anim.c_i == 229, "MP turn 1 opens Get Ready dialogue in idle clip 228")
		main_inst._on_mission_finished({"won": true, "score": 3000, "time_ms": 15000})
		await get_tree().process_frame
		_check(res_node.visible and res_node._title_label.text == "Алиса", "MP turn 1 result overlay displays player name")
		main_inst._on_results_next()
		await get_tree().process_frame
		_check(main_inst._mp.current_index == 1 and mm_node.phase == MissionManager.Phase.INTRO_DIALOGUE, "MP advances cleanly to turn 2 Get Ready")
		main_inst._on_mission_finished({"won": true, "score": 4000, "time_ms": 14000})
		main_inst._on_results_next()
		await get_tree().process_frame
		_check(not main_inst._mp_active and menu_node3.visible and menu_node3.current_screen == "mp_results", "MP final turn opens 3-tab mp_results")

		# 13. Round-8 Music mapping verification (exact GameEngine.java)
		_check(AudioManager.INTRO_MUSIC_TRACK == 0 and AudioManager.MENU_MUSIC_TRACK == 4, "AudioManager INTRO==0 and MENU==4")
		_check(AudioManager.select_level_music_track(0, 4) == 4 and AudioManager.select_level_music_track(0, 5) == 4, "Warmup 1/2 use track 4")
		AudioManager.reset_level_music_rotation()
		var g0 := [
			AudioManager.select_level_music_track(0, 0),
			AudioManager.select_level_music_track(0, 0),
			AudioManager.select_level_music_track(0, 0),
			AudioManager.select_level_music_track(0, 0),
		]
		var g1 := [
			AudioManager.select_level_music_track(3, 0),
			AudioManager.select_level_music_track(3, 0),
			AudioManager.select_level_music_track(3, 0),
		]
		var g2 := [
			AudioManager.select_level_music_track(6, 0),
			AudioManager.select_level_music_track(6, 0),
			AudioManager.select_level_music_track(6, 0),
		]
		var g3 := [
			AudioManager.select_level_music_track(9, 0),
			AudioManager.select_level_music_track(10, 0),
			AudioManager.select_level_music_track(11, 0),
		]
		_check(g0 == [5, 6, 7, 5], "Group 0 (D0..D2) rotates [5,6,7,5] (got %s)" % str(g0))
		_check(g1 == [8, 9, 10], "Group 1 (D3..D5) rotates [8,9,10] (got %s)" % str(g1))
		_check(g2 == [11, 12, 13], "Group 2 (D6..D8) rotates [11,12,13] (got %s)" % str(g2))
		_check(g3 == [14, 15, 16], "Group 3 (D9..D11) rotates [14,15,16] (got %s)" % str(g3))
		AudioManager.reset_level_music_rotation()
		main_inst._capture_out = ""
		main_inst._enter_main_menu()
		_check(AudioManager.get_current_track() == 4, "Main Menu plays track 4 (got %d)" % AudioManager.get_current_track())
		main_inst._start_intro()
		_check(AudioManager.get_current_track() == 0, "Startup Intro plays track 0 (got %d)" % AudioManager.get_current_track())
		main_inst._start_gameplay(0, 0, false)
		_check(AudioManager.get_current_track() == 4, "Warmup D0M0 plays track 4 (got %d)" % AudioManager.get_current_track())
		main_inst._start_gameplay(0, 2, false)
		_check(AudioManager.get_current_track() in [5, 6, 7], "D0M2 Sprint plays group 0 track 5..7 (got %d)" % AudioManager.get_current_track())
		AudioManager.stop_music()

		# 14. Round-9 Finish sign hitbox precision (exact GameEngine.c_rz(): mid_x == gx && (mid_y == gy || mid_y == gy - 1))
		sim.is_bot = false
		sim.setup_level(AssetDb.get_district(0), 0) # goal = [2, 8], mode 4
		sim.reset_runner(3, 8, false)
		if sim.collected_flags.size() > 0:
			sim.collected_flags[0] = 1
		sim._check_flags_and_goal()
		_check(not sim.goal_triggered, "Finish hitbox ignores 1 tile right (3,8 vs goal 2,8)")
		sim.reset_runner(2, 9, false)
		if sim.collected_flags.size() > 0:
			sim.collected_flags[0] = 1
		sim._check_flags_and_goal()
		_check(not sim.goal_triggered, "Finish hitbox ignores 1 tile below (2,9 vs goal 2,8)")
		sim.reset_runner(2, 8, false)
		if sim.collected_flags.size() > 0:
			sim.collected_flags[0] = 1
		sim._check_flags_and_goal()
		_check(sim.goal_triggered, "Finish hitbox triggers cleanly at goal tile (2,8)")

		var bot_d0 := PlaymanSim.new()
		bot_d0.is_bot = true
		add_child(bot_d0)
		bot_d0.setup_level(AssetDb.get_district(0), 2) # D00 M2: bot=[30,10], goal=[29,10]
		bot_d0.reset_runner(30, 10, true)
		bot_d0.sim_time_ms = 0
		bot_d0._check_flags_and_goal()
		_check(not bot_d0.goal_triggered, "Bot on D00 M2 does NOT false-finish at start near goal")
		bot_d0.queue_free()

		# 15. Ghost rendering z-order regression check (in front of LevelRenderer, behind Runner)
		var lvl_node := main_inst.get_node("WorldView/LevelRenderer") as Node2D
		var ghost_node := main_inst.get_node("WorldView/GhostSkeleton") as RunnerSkeleton
		var player_node := main_inst.get_node("WorldView/Runner") as Node2D
		_check(ghost_node.z_index == 0, "GhostSkeleton default z_index == 0 (in front of background)")
		_check(ghost_node.get_index() > lvl_node.get_index() and ghost_node.get_index() < player_node.get_index(), "GhostSkeleton sits between LevelRenderer and Runner")
		var grec := GhostRecorder.new()
		grec.ghosts_path = "user://_verify_overhaul_ghosts_tmp.json"
		grec.start_recording()
		sim.set_character(1)
		grec.record_step(0.05, sim)
		grec.record_step(0.05, sim)
		grec.finish_recording(0, 0, true)
		var grec2 := GhostRecorder.new()
		grec2.ghosts_path = grec.ghosts_path
		var g_loaded := grec2.load_from_disk()
		var applied := grec2.apply_to_skeleton(ghost_node, 0, 0, 0.05)
		_check(g_loaded and applied and ghost_node.visible and ghost_node.z_index == 0 and ghost_node.character_id == 1, "GhostRecorder persists to disk, keeps z_index==0 and preserves character_id")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(grec.ghosts_path))

		# 16. Regression checks: quit_on_go_back disabled, retry restores controls, pause button resets press state, RU names
		_check(not get_tree().is_quit_on_go_back(), "SceneTree quit_on_go_back is disabled on main.tscn")
		main_inst._force_touch_preview = true
		main_inst._start_gameplay(0, 0, false)
		await get_tree().process_frame
		main_inst._on_mission_finished({"won": true, "score": 1000, "time_ms": 10000})
		await get_tree().process_frame
		var tc_node := main_inst.get_node("HudLayer/TouchControls") as TouchControls
		_check(not tc_node.visible, "TouchControls hidden on MissionResultOverlay")
		res_node._retry_btn.pressed.emit()
		await get_tree().process_frame
		_check(tc_node.visible and r_p.active_run and mm_node.phase == MissionManager.Phase.RUNNING, "Retry from finish restores TouchControls, active_run, and RUNNING phase")
		tc_node._btn_pause._touch_id = 3
		tc_node._btn_pause.is_pressed_visual = true
		tc_node._btn_pause._press_anim = 0.85
		tc_node.refresh_visibility(false, false)
		_check(not tc_node._btn_pause.is_pressed_visual and tc_node._btn_pause._touch_id == -1 and tc_node._btn_pause._press_anim == 0.0, "Pause button press state resets cleanly on hide")
		main_inst._force_touch_preview = false
		_check(LocaleManager.tr_id(77) == "Ниндзя", "RU id 77 == 'Ниндзя'")
		_check(LocaleManager.tr_id(78) == "Биг Ди", "RU id 78 == 'Биг Ди'")
		_check(LocaleManager.tr_id(108).contains("территория Трикс") and LocaleManager.tr_id(108).contains("она"), "RU id 108 uses 'территория Трикс' + 'она'")
		_check(LocaleManager.tr_id(111).contains("Территория Вайпер") and LocaleManager.tr_id(111).contains("Она"), "RU id 111 uses 'Территория Вайпер' + 'Она'")
		_check(LocaleManager.tr_id(112).contains("Территория Ниндзя"), "RU id 112 uses 'Территория Ниндзя'")
		_check(LocaleManager.tr_id(114).contains("Биг Ди") and not LocaleManager.tr_id(114).contains("Больш"), "RU id 114 uses 'Биг Ди' only")
		_check(not LocaleManager.tr_id(130).contains("(Playman)") and not LocaleManager.tr_id(131).contains("(Blaise)"), "RU bios 130/131 have no English names in parentheses")

		# 17. Save/reload persistence regression test (isolated temp file!)
		SaveManager.reset_defaults()
		SaveManager.set_setting("selected_character", 1, false)
		SaveManager.set_record((0 * 5 + 0) * 2, "Блейз", 1, 1500)
		SaveManager.set_record((0 * 5 + 0) * 2 + 1, "Блейз", 1, -12340)
		SaveManager.set_record((0 * 5 + 1) * 2, "Блейз", 1, 1900)
		SaveManager.set_record((0 * 5 + 2) * 2, "Блейз", 1, 4200)
		SaveManager.set_record((0 * 5 + 3) * 2, "Блейз", 1, 3100)
		var save_ok := SaveManager.save()
		SaveManager.reset_defaults()
		var load_ok := SaveManager.load_saves()
		_check(save_ok and load_ok and SaveManager.get_completed_missions_count() == 4 and SaveManager.is_district_unlocked(1), "SaveManager atomic save/reload preserves 4 missions & unlocks District 1")
		_check(int(SaveManager.get_setting("selected_character", 0)) == 1 and int(SaveManager.get_record(0).get("value", 0)) == 1500 and int(SaveManager.get_record(1).get("value", 0)) == -12340, "SaveManager reload preserves character, score & time records")

		# 18. Regression tests: continuous wall/ladder scoring & warmup finish idle pose
		var trick_log: Array[Dictionary] = []
		var on_trick_cb := func(mid: int, pts: int, _fv: int) -> void:
			trick_log.append({"mid": mid, "pts": pts})
		sim.is_bot = false
		sim.trick_performed.connect(on_trick_cb)
		sim.setup_level(AssetDb.get_district(0), 0)
		sim.reset_runner(10, 8, false)
		sim.reset_score_and_flow()

		# 18a. Wall climb (S33, col12==5): scores while ent.r < 0, NOT when ent.r >= 0
		sim._enter_state(33)
		sim.ent.r = -1000
		var w_sc0 := sim.score
		for _i in range(15):
			sim._tick_continuous_score()
		var w_gain_up := sim.score - w_sc0
		var w_active := sim.get_active_continuous_score()
		sim.ent.r = 500
		var w_sc1 := sim.score
		for _i in range(5):
			sim._tick_continuous_score()
		var w_gain_down := sim.score - w_sc1
		trick_log.clear()
		sim._enter_state(2) # leave S33 -> finalize popup
		var w_popup_ok := (trick_log.size() == 1 and int(trick_log[0]["pts"]) == w_active and int(trick_log[0]["mid"]) == 39)
		_check(w_gain_up >= 30 and w_active >= 30, "Wall climb S33 awards continuous score moving UP (gain=%d, active=%d)" % [w_gain_up, w_active])
		_check(w_gain_down == 0, "Wall climb S33 does NOT award score when ent.r >= 0 (gain=%d)" % w_gain_down)
		_check(w_popup_ok and sim.get_active_continuous_score() == 0, "Leaving S33 emits trick_performed popup (%s) & resets active score" % str(trick_log))

		# 18b. Ladder climb (S119, col12==2): continuous score ticks upward & finalizes on exit
		sim.reset_score_and_flow()
		sim._enter_state(119)
		var l_sc0 := sim.score
		for _i in range(15):
			sim._tick_continuous_score()
		var l_gain := sim.score - l_sc0
		var l_active := sim.get_active_continuous_score()
		trick_log.clear()
		sim._enter_state(2) # leave S119
		var l_popup_ok := (trick_log.size() == 1 and int(trick_log[0]["pts"]) == l_active and int(trick_log[0]["mid"]) == 36)
		_check(l_gain >= 30 and l_active >= 30, "Ladder climb S119 awards continuous score (gain=%d, active=%d)" % [l_gain, l_active])
		_check(l_popup_ok and sim.get_active_continuous_score() == 0, "Leaving S119 emits trick_performed popup (%s) & resets active score" % str(trick_log))
		sim.trick_performed.disconnect(on_trick_cb)

		# 18c. Warmup 1 (D0M0) & Warmup 2 (D0M1) finish idle pose facing Spike (mentor)
		for wcase in [[0, 2, 8, "Warmup 1 (D0M0)"], [1, 30, 10, "Warmup 2 (D0M1)"]]:
			var wm_idx: int = wcase[0]
			var w_gx: int = wcase[1]
			var w_gy: int = wcase[2]
			var w_lbl: String = wcase[3]
			main_inst._start_gameplay(0, wm_idx, false)
			await get_tree().process_frame
			var wr := main_inst.get_node("WorldView/Runner") as PlaymanSim
			if wr.collected_flags.size() > 0:
				wr.collected_flags[0] = 1
			wr.reset_runner(w_gx, w_gy, true)
			wr._enter_state(2)
			wr.ent.b_z = true # intentionally facing away right before crossing finish
			wr.step_30ms(0)
			await get_tree().process_frame
			_check(
				wr.goal_triggered
				and not wr.active_run
				and wr.anim.c_i == 229
				and not wr.ent.b_z
				and mm_node.phase == MissionManager.Phase.OUTRO_DIALOGUE,
				"%s finish enters idle clip 228 facing Spike (goal=%s, run=%s, c_i=%d, bz=%s, phase=%d)" % [w_lbl, str(wr.goal_triggered), str(wr.active_run), wr.anim.c_i, str(wr.ent.b_z), mm_node.phase]
			)

		# 18d. Flag Hunt (D0M3, mode 1) must NOT point to flags via arrow OR intro camera pan
		main_inst._start_gameplay(0, 3, true)
		await get_tree().process_frame
		_check(
			mm_node.mode == MissionManager.Mode.FLAG_HUNT and mm_node.get_active_target_world_pos(Vector2.ZERO) == null,
			"Flag Hunt (D0M3) returns null target (no off-screen arrow)"
		)
		_check(
			absf(cam_node.target_pos.x - (69.0 * 32.0 + 16.0)) > 60.0,
			"Flag Hunt (D0M3) intro does not pan camera to Flag 0 (target_x=%.1f)" % cam_node.target_pos.x
		)
		main_inst._start_gameplay(0, 3, false)
		await get_tree().process_frame
		var arrow_node := main_inst.get_node("HudLayer/CheckpointArrow") as CheckpointArrow
		_check(
			arrow_node != null and arrow_node.target_world_pos == null,
			"Flag Hunt (D0M3) running leaves CheckpointArrow.target_world_pos == null"
		)

		# 19. Regression tests: Trix Wall-Jump Challenge (D02M0), D05/D06 evaluators, & New District Unlock modal
		main_inst._start_gameplay(2, 0, false)
		await get_tree().process_frame
		r_p.performed_moves.clear()
		r_p.bC = 0
		r_p._enter_state(20) # Wall Jump (col12 == -1!)
		_check(
			r_p.performed_moves.has(RunnerController.MoveId.WALL_JUMP) and (r_p.bC & 1) != 0,
			"Entering S20 records MoveId.WALL_JUMP immediately (bC=%d, moves=%s)" % [r_p.bC, str(r_p.performed_moves)]
		)
		var d2_eval := mm_node.evaluate_goal_attempt(0, r_p.performed_moves)
		_check(bool(d2_eval["won"]), "Trix D02M0 Wall-Jump Challenge passes after S20 (%s)" % str(d2_eval))

		mm_node.configure(AssetDb.get_district(5), 0, r_p)
		_check(
			bool(mm_node.evaluate_goal_attempt(0, {RunnerController.MoveId.MONKEY_TO_FLIP: 1, RunnerController.MoveId.SPIDER_VAULT: 1, RunnerController.MoveId.DASH_VAULT: 1})["won"])
			and bool(mm_node.evaluate_goal_attempt(0, {RunnerController.MoveId.MONKEY_TO_FLIP: 1, RunnerController.MoveId.SPIDER_VAULT: 1, RunnerController.MoveId.MONKEY_VAULT: 1})["won"]),
			"D05 Challenge accepts both DASH_VAULT and MONKEY_VAULT combos"
		)
		mm_node.configure(AssetDb.get_district(6), 0, r_p)
		_check(
			bool(mm_node.evaluate_goal_attempt(0, {RunnerController.MoveId.POLE_JUMP: 1, RunnerController.MoveId.POLE_SPIN: 1})["won"]),
			"D06 Challenge accepts POLE_JUMP + POLE_SPIN (exact GameEngine.java)"
		)

		# 19b. New District Unlock notification triggers once when crossing threshold (3 -> 4 unlocks District 1)
		LocaleManager.set_locale("ru")
		SaveManager.reset_defaults()
		SaveManager.set_record((0 * 5 + 0) * 2, "Плеймэн", 1, 1000)
		SaveManager.set_record((0 * 5 + 1) * 2, "Плеймэн", 1, 1000)
		SaveManager.set_record((0 * 5 + 2) * 2, "Плеймэн", 1, 1000)
		main_inst._start_gameplay(0, 3, false)
		await get_tree().process_frame
		mm_node._complete_mission(true, 177, -1)
		await get_tree().process_frame
		_check(
			int(mm_node._pending_result.get("unlocked_district_id", -1)) == 1
			and res_node.visible
			and res_node.is_unlock_modal_visible()
			and res_node._unlock_body.text.contains("Северный холм"),
			"New District Unlock modal displays for District 1 ('%s')" % res_node._unlock_body.text
		)
		res_node.dismiss_unlock_modal()
		_check(
			not res_node.is_unlock_modal_visible() and (res_node.get_node("Center") as Control).visible,
			"dismiss_unlock_modal() reveals standard MissionResultOverlay"
		)
		# Replay same mission (4 -> 4): must NOT spam unlock modal again
		mm_node._complete_mission(true, 177, -1)
		await get_tree().process_frame
		_check(
			int(mm_node._pending_result.get("unlocked_district_id", -1)) == -1 and not res_node.is_unlock_modal_visible(),
			"Replaying already completed mission does NOT re-trigger unlock modal"
		)

		# 20. Authentic original timers & targets across ALL 12 districts (GameEngine.java:7495-7503, 10447-10515)
		var all_timers_ok := true
		var sf_cnt := 0
		var fh_cnt := 0
		var ch_cnt := 0
		for did in range(AssetDb.get_district_count()):
			var dd_t := AssetDb.get_district(did)
			var raw_t: Array = dd_t.get("raw_z_a1_i", [])
			var ms_t: Array = dd_t.get("missions", [])
			for mi in range(ms_t.size()):
				var md_t := int((ms_t[mi] as Dictionary).get("mode", 0))
				mm_node.configure(dd_t, mi, r_p)
				var mp_t := int(raw_t[13 + mi * 3])
				if md_t == MissionManager.Mode.SCORE_FLOW:
					sf_cnt += 1
					if mm_node.time_limit_ms != int(raw_t[4]) or mm_node.time_limit_ms <= 0 or mm_node.target_score != mp_t:
						all_timers_ok = false
						push_error("SCORE_FLOW mismatch D%02dM%d: lim=%d exp=%d tgt=%d exp=%d" % [did, mi, mm_node.time_limit_ms, int(raw_t[4]), mm_node.target_score, mp_t])
				elif md_t == MissionManager.Mode.FLAG_HUNT:
					fh_cnt += 1
					var exp_fh := mp_t & 0x7FFFFFFF
					if mm_node.time_limit_ms != exp_fh or exp_fh <= 0:
						all_timers_ok = false
						push_error("FLAG_HUNT mismatch D%02dM%d: lim=%d exp=%d" % [did, mi, mm_node.time_limit_ms, exp_fh])
				elif md_t == MissionManager.Mode.CHALLENGE:
					ch_cnt += 1
					var exp_ch := mp_t & 0x7FFFFFFF
					if mm_node.time_limit_ms != exp_ch or exp_ch <= 0:
						all_timers_ok = false
						push_error("CHALLENGE mismatch D%02dM%d: lim=%d exp=%d" % [did, mi, mm_node.time_limit_ms, exp_ch])
		_check(all_timers_ok and sf_cnt == 12 and fh_cnt == 12 and ch_cnt == 7, "All 12 districts match original z_a1_i timers & targets (SF=%d, FH=%d, CH=%d)" % [sf_cnt, fh_cnt, ch_cnt])

		# Spot checks + SCORE_FLOW timeout on D06M3 (30000 ms, 2000 pts)
		mm_node.configure(AssetDb.get_district(0), 4, r_p)
		_check(mm_node.time_limit_ms == 120000 and mm_node.target_score == 500, "D00M4 SCORE_FLOW == 120000 ms / 500 pts")
		mm_node.configure(AssetDb.get_district(11), 3, r_p)
		_check(mm_node.time_limit_ms == 70000 and mm_node.target_score == 8500, "D11M3 SCORE_FLOW == 70000 ms / 8500 pts")
		mm_node.configure(AssetDb.get_district(11), 2, r_p)
		_check(mm_node.time_limit_ms == 49000, "D11M2 FLAG_HUNT == 49000 ms")
		mm_node.configure(AssetDb.get_district(2), 0, r_p)
		_check(mm_node.time_limit_ms == 25000, "D02M0 CHALLENGE == 25000 ms")
		mm_node.configure(AssetDb.get_district(5), 0, r_p)
		_check(mm_node.time_limit_ms == 40000, "D05M0 CHALLENGE == 40000 ms")
		mm_node.configure(AssetDb.get_district(8), 0, r_p)
		_check(mm_node.time_limit_ms == 30000, "D08M0 CHALLENGE == 30000 ms")
		mm_node.configure(AssetDb.get_district(6), 3, r_p)
		_check(mm_node.time_limit_ms == 30000 and mm_node.target_score == 2000, "D06M3 SCORE_FLOW == 30000 ms / 2000 pts")
		mm_node.start_mission(false)
		mm_node.elapsed_ms = 29990
		mm_node.tick_running(0.05)
		_check(
			mm_node.phase == MissionManager.Phase.RESULTS
			and not bool(mm_node._pending_result.get("won", true))
			and int(mm_node._pending_result.get("title_id", -1)) == 179,
			"D06M3 SCORE_FLOW times out with title_id=179 (phase=%d, res=%s)" % [mm_node.phase, str(mm_node._pending_result)]
		)

		# 21. Regression tests: Monkey to Flip (S66->S67->S70->S2) & Spider Vault (S68->S69->S70->S2) — no upward teleport
		var vault_cases := [
			{"label": "Monkey to Flip (right)", "tx": 40, "ty": 7, "right": true, "input": 1, "state": 67, "move_id": RunnerController.MoveId.MONKEY_TO_FLIP},
			{"label": "Monkey to Flip (left)", "tx": 50, "ty": 7, "right": false, "input": 1, "state": 67, "move_id": RunnerController.MoveId.MONKEY_TO_FLIP},
			{"label": "Spider Vault (right)", "tx": 40, "ty": 7, "right": true, "input": 2, "state": 69, "move_id": RunnerController.MoveId.SPIDER_VAULT},
			{"label": "Spider Vault (left)", "tx": 50, "ty": 7, "right": false, "input": 2, "state": 69, "move_id": RunnerController.MoveId.SPIDER_VAULT},
		]
		var box_cx := 45 * 1024 + 512
		var floor_y := 8 * 1024
		for vc in vault_cases:
			var v_lbl: String = vc["label"]
			var v_right: bool = vc["right"]
			var v_in: int = vc["input"]
			var v_state: int = vc["state"]
			var v_mid: int = vc["move_id"]
			sim.is_bot = false
			sim.setup_level(AssetDb.get_district(5), 0)
			sim.reset_runner(int(vc["tx"]), int(vc["ty"]), true)
			sim.reset_score_and_flow()
			sim.ent.b_z = v_right
			sim._enter_state(2)
			var fwd_mask := 16 + (4 if v_right else 8)
			var saw_target := false
			var b_i_ok := true
			var saw_s2_after := false
			var follow_ticks := 0
			var tapped_vault_combo := false
			var max_floor_err := 0
			var landed_grounded := true
			var s2_first_l := -1
			var ungrounded_ticks: Array[String] = []
			var s2_entry_pivot_ok := false
			var peak_fwd_torso := -1e9
			var max_backward_kick := 0.0
			var v_dir := 1.0 if v_right else -1.0
			var torso_off_map := {237: 63.0, 259: 63.0, 0: 0.0, 1: 0.0, 2: 0.0, 3: 0.0, 4: 0.0, 5: 0.0, 6: 0.0, 7: 0.0}
			for _tick in range(120):
				var mask := 0
				if not saw_target:
					if sim.state_id == 2:
						var dist_x := absi(sim.ent.k - box_cx)
						if dist_x <= 2600 and absi(sim.ent.q) > 1750:
							mask = fwd_mask
					elif sim.state_id == 56 and not tapped_vault_combo:
						mask = v_in
						tapped_vault_combo = true
				sim.step_30ms(mask)
				if sim.state_id == v_state:
					saw_target = true
					if sim.ent.b_i != 2:
						b_i_ok = false
				elif saw_target and sim.state_id == 2:
					if not saw_s2_after:
						saw_s2_after = true
						s2_first_l = sim.ent.l
						s2_entry_pivot_ok = sim._curr_pivot_blending and sim._prev_draw_px.distance_to(sim._curr_draw_px) > 10.0
					for a_val in [0.0, 0.25, 0.5, 0.75, 1.0]:
						sim._interp_alpha = a_val
						var ip := sim.get_interpolated_pos()
						var pi := sim.get_draw_pose_info()
						var off_a := float(torso_off_map.get(int(pi["a"]), 0.0))
						var off_b := float(torso_off_map.get(int(pi["b"]), 0.0))
						var torso_x := ip.x + v_dir * lerpf(off_a, off_b, float(pi["w"]))
						var fwd_torso := torso_x * v_dir
						if fwd_torso > peak_fwd_torso:
							peak_fwd_torso = fwd_torso
						var kick := peak_fwd_torso - fwd_torso
						if kick > max_backward_kick:
							max_backward_kick = kick
					sim._interp_alpha = 1.0
					var err := absi(sim.ent.l - floor_y)
					if err > max_floor_err:
						max_floor_err = err
					if not sim.grounded:
						ungrounded_ticks.append("%d(k=%d,l=%d,p2k=%d)" % [follow_ticks, sim.ent.k, sim.ent.l, sim.probes[2].k])
						if follow_ticks >= 1:
							landed_grounded = false
					follow_ticks += 1
					if follow_ticks >= 10:
						break
			_check(
				saw_target and saw_s2_after and follow_ticks >= 10,
				"%s entered S%d and returned to S2 (saw=%s, s2=%s, follow=%d, end_s=%d)" % [v_lbl, v_state, str(saw_target), str(saw_s2_after), follow_ticks, sim.state_id]
			)
			_check(
				b_i_ok,
				"%s kept ent.b_i == 2 during S%d" % [v_lbl, v_state]
			)
			_check(
				saw_s2_after and max_floor_err <= 4 and landed_grounded,
				"%s landed cleanly on floor y=%d without upward teleport (first_l=%d, max_err=%d, grounded=%s, ungrounded=%s)" % [v_lbl, floor_y, s2_first_l, max_floor_err, str(landed_grounded), str(ungrounded_ticks)]
			)
			_check(
				s2_entry_pivot_ok and max_backward_kick <= 5.0,
				"%s keeps blended pivot locked with no backward kick (pivot_ok=%s, max_kick=%.2f px)" % [v_lbl, str(s2_entry_pivot_ok), max_backward_kick]
			)
			_check(
				sim.performed_moves.has(v_mid) and sim.score >= 250,
				"%s recorded MoveId %d and awarded >= 250 pts (score=%d, moves=%s)" % [v_lbl, v_mid, sim.score, str(sim.performed_moves)]
			)

		# 22. Camera top boundary is never locked across all 12 districts (matches GameEngine.java: bE > maxCamY ? maxCamY : bE)
		var top_unlock_ok := true
		var bottom_clamp_ok := true
		for did_c in range(AssetDb.get_district_count()):
			var dd_c := AssetDb.get_district(did_c)
			var w_px := float(int(dd_c.get("width", 80)) * 32)
			var h_px := float(int(dd_c.get("height", 17)) * 32)
			cam_node.set_world_bounds(Vector2(w_px, h_px))
			for zp in ["close", "normal", "wide"]:
				cam_node.set_zoom_preset(zp)
				var y0 := cam_node._clamp_target(Vector2(600.0, 0.0)).y
				var yn := cam_node._clamp_target(Vector2(600.0, -120.0)).y
				var yb := cam_node._clamp_target(Vector2(600.0, 99999.0)).y
				if absf(y0 - 0.0) >= 0.01 or absf(yn - (-120.0)) >= 0.01:
					top_unlock_ok = false
					push_error("Top clamp still active D%02d (%s): y0=%.2f yn=%.2f" % [did_c, zp, y0, yn])
				if yb >= h_px:
					bottom_clamp_ok = false
					push_error("Bottom clamp broken D%02d (%s): yb=%.2f h_px=%.2f" % [did_c, zp, yb, h_px])
		cam_node.set_zoom_preset("normal")
		_check(top_unlock_ok and bottom_clamp_ok, "All 12 districts allow unbounded upward camera travel while keeping bottom clamp")

		# 23. Next button locked-district guard
		SaveManager.reset_defaults()
		main_inst._start_gameplay(0, 4, false) # D0M4 (last mission in D0), only 1 mission done -> D1 locked!
		await get_tree().process_frame
		mm_node._complete_mission(true, 177, -1)
		await get_tree().process_frame
		_check(
			not bool(mm_node._pending_result.get("has_next", true)) and not res_node._next_btn.visible,
			"D0M4 win with D1 locked sets has_next=false and hides Next button"
		)
		main_inst._on_results_next()
		await get_tree().process_frame
		_check(
			not main_inst._in_gameplay and (main_inst.get_node("MenuLayer/MenuRoot") as MenuRoot).visible,
			"Calling _on_results_next() with locked D1 returns to menu instead of entering D1"
		)
		# Unlock D1 (4 missions done) -> Next button appears & enters D1
		SaveManager.set_record((0 * 5 + 0) * 2, "Плеймэн", 1, 1000)
		SaveManager.set_record((0 * 5 + 1) * 2, "Плеймэн", 1, 1000)
		SaveManager.set_record((0 * 5 + 2) * 2, "Плеймэн", 1, 1000)
		main_inst._start_gameplay(0, 4, false)
		await get_tree().process_frame
		mm_node._complete_mission(true, 177, -1)
		await get_tree().process_frame
		_check(
			bool(mm_node._pending_result.get("has_next", false)) and res_node._next_btn.visible,
			"D0M4 win with D1 unlocked sets has_next=true and shows Next button"
		)

		# 24. Lighthouse & Fireworks ending cutscene (45/45 missions complete)
		SaveManager.reset_defaults()
		for d_e in range(AssetDb.districts_summary.size()):
			var mc_e := int(AssetDb.districts_summary[d_e].get("mission_count", 0))
			for m_e in range(mc_e):
				if d_e == 11 and m_e == 3:
					continue
				SaveManager.set_record((d_e * 5 + m_e) * 2, "Плеймэн", 1, 1000)
		_check(not SaveManager.are_all_missions_completed(), "are_all_missions_completed() == false at 44/45")
		main_inst._start_gameplay(11, 3, false)
		await get_tree().process_frame
		mm_node._complete_mission(true, 177, -1)
		await get_tree().process_frame
		_check(
			SaveManager.are_all_missions_completed() and bool(mm_node._pending_result.get("trigger_ending", false)) and bool(SaveManager.get_setting("ending_seen", false)),
			"Completing 45/45 sets trigger_ending=true and persists ending_seen=true"
		)
		var eo := main_inst.get_node("HudLayer/EndingOverlay") as EndingOverlay
		var eb := main_inst.get_node("WorldView/EndingBlaise") as RunnerSkeleton
		main_inst._on_results_next()
		await get_tree().process_frame
		_check(
			main_inst._ending_active and eo != null and eo.is_active() and eb != null and eb.visible and eb.get_clip_offset() == 483 and eb.position.distance_to(Vector2(1648.0, 160.0)) < 1.0 and eo.get_bird_count() >= 4,
			"Ending cutscene starts on D11 lighthouse with Blaise clip 483 & birds (birds=%d)" % (eo.get_bird_count() if eo != null else -1)
		)
		_check(
			r_p.visible and r_p.character_id == 0 and not r_p.ent.b_z and r_p.position.distance_to(Vector2(1696.0, 160.0)) < 1.0 and r_p.anim.c_i == 229 and not r_p.idle_paused,
			"Ending cutscene displays Playman alongside Blaise facing left (pos=%s, cid=%d, bz=%s, c_i=%d, paused=%s)" % [str(r_p.position), r_p.character_id, str(r_p.ent.b_z), r_p.anim.c_i, str(r_p.idle_paused)]
		)
		eo.set_preview_s(13.5)
		await get_tree().process_frame
		_check(
			eo.is_trophy_panel_visible() and (eo.get_rocket_count() + eo.get_burst_count() > 0) and cam_node.position.y < 0.0,
			"Ending at t=13.5s pans camera to sky (y=%.1f), spawns fireworks (r=%d, b=%d), shows trophy panel" % [cam_node.position.y, eo.get_rocket_count(), eo.get_burst_count()]
		)
		eo.finish()
		await get_tree().process_frame
		var mroot_end := main_inst.get_node("MenuLayer/MenuRoot") as MenuRoot
		_check(
			not main_inst._ending_active and mroot_end.visible and mroot_end._main_menu_count() == 9,
			"Finishing ending returns to main menu with replay entry (count=%d)" % mroot_end._main_menu_count()
		)

		# 26. v1.0.1 Regression Tests
		# 26a. Hover over item 8 ("Exit") highlights properly when 9 items ("Congratulations!") are shown
		var met9 := mroot_end._canvas._main_menu_metrics()
		var exit_hover := InputEventMouseMotion.new()
		exit_hover.position = Vector2(120.0, float(met9["top_y"]) + 8.0 * float(met9["row_h"]) + float(met9["row_h"]) * 0.5)
		mroot_end.main_idx = 0
		mroot_end._canvas._gui_input(exit_hover)
		_check(
			mroot_end.main_idx == 8,
			"Hovering Exit (item 8) with 9-item menu sets main_idx=8 (got %d)" % mroot_end.main_idx
		)

		# 26b. Ending cutscene must NOT re-trigger after ending_seen is already true (including D11M3 and D0M0)
		for re_case in [[0, 0, "D0M0"], [11, 3, "D11M3"]]:
			main_inst._start_gameplay(int(re_case[0]), int(re_case[1]), false)
			await get_tree().process_frame
			mm_node._complete_mission(true, 177, -1)
			await get_tree().process_frame
			var trig := bool(mm_node._pending_result.get("trigger_ending", true))
			var pend := bool(main_inst._pending_ending_trigger)
			main_inst._on_results_next()
			await get_tree().process_frame
			_check(
				not trig and not pend and not main_inst._ending_active,
				"Replaying %s after ending_seen=true does NOT re-trigger ending (trig=%s, pend=%s, active=%s)" % [str(re_case[2]), str(trig), str(pend), str(main_inst._ending_active)]
			)

		# 26c. Calling _start_ending_cutscene() directly on 45/45 save persists ending_seen=true
		SaveManager.set_setting("ending_seen", false, false)
		main_inst._start_ending_cutscene()
		await get_tree().process_frame
		var seen_direct := bool(SaveManager.get_setting("ending_seen", false))
		eo.finish()
		await get_tree().process_frame
		main_inst._start_gameplay(11, 3, false)
		await get_tree().process_frame
		mm_node._complete_mission(true, 177, -1)
		await get_tree().process_frame
		_check(
			seen_direct and not bool(mm_node._pending_result.get("trigger_ending", true)) and not bool(main_inst._pending_ending_trigger),
			"Direct _start_ending_cutscene() persists ending_seen=true and prevents re-trigger on D11M3"
		)

		# 26d. Challenge (D2M0, D3M0, D5M0, D6M0) and Warmup (D0M0, D0M1): no off-screen arrow & no Challenge intro flag pan
		for ch_case in [[2, 0, "D2M0"], [3, 0, "D3M0"], [5, 0, "D5M0"], [6, 0, "D6M0"]]:
			var cd := int(ch_case[0]); var cm := int(ch_case[1]); var clbl := str(ch_case[2])
			main_inst._start_gameplay(cd, cm, true)
			await get_tree().process_frame
			var tgt: Variant = mm_node.get_active_target_world_pos(Vector2.ZERO)
			var flags_ch: Array = mm_node.mission_data.get("flags", [])
			var f0_x := (float((flags_ch[0] as Array)[0]) * 32.0 + 16.0) if (not flags_ch.is_empty() and flags_ch[0] is Array) else -99999.0
			var no_pan := (f0_x < -9000.0) or (absf(cam_node.target_pos.x - f0_x) > 40.0)
			_check(
				tgt == null and no_pan,
				"Challenge %s has no off-screen arrow and no intro pan to Flag 0 (tgt=%s, cam_tx=%.1f, f0_x=%.1f)" % [clbl, str(tgt), cam_node.target_pos.x, f0_x]
			)
		for wu_case in [[0, 0, "D0M0"], [0, 1, "D0M1"]]:
			main_inst._start_gameplay(int(wu_case[0]), int(wu_case[1]), false)
			await get_tree().process_frame
			_check(
				mm_node.get_active_target_world_pos(Vector2.ZERO) == null,
				"Warmup %s has no off-screen arrow" % str(wu_case[2])
			)

		# 26e. Single-player Sprint has NO time limit across all 12 districts; Multiplayer Sprint keeps rec[5] limit
		var sp_sprint_ok := true
		var sp_sprint_cnt := 0
		for did_s in range(AssetDb.get_district_count()):
			var dd_s := AssetDb.get_district(did_s)
			var ms_s: Array = dd_s.get("missions", [])
			for mi_s in range(ms_s.size()):
				if int((ms_s[mi_s] as Dictionary).get("mode", -1)) == MissionManager.Mode.SPRINT:
					sp_sprint_cnt += 1
					mm_node.configure(dd_s, mi_s, r_p)
					mm_node.start_mission(false)
					if mm_node.time_limit_ms != 0:
						sp_sprint_ok = false
					mm_node.elapsed_ms = 300000
					mm_node.tick_running(0.05)
					if mm_node.phase != MissionManager.Phase.RUNNING:
						sp_sprint_ok = false
		_check(
			sp_sprint_ok and sp_sprint_cnt == 12,
			"All %d Single-Player Sprint missions have no time limit and stay RUNNING at 300s" % sp_sprint_cnt
		)

		var d0_mp := AssetDb.get_district(0)
		var raw_d0: Array = d0_mp.get("raw_z_a1_i", [])
		var exp_mp_lim := int(raw_d0[5]) if raw_d0.size() > 5 else 120000
		mm_node.configure(d0_mp, 2, r_p) # D0M2 is Sprint
		mm_node.start_mp_turn_intro("Player 1", 0, false)
		mm_node.on_dialogue_finished(false)
		var mp_lim_ok := (mm_node.time_limit_ms == exp_mp_lim and exp_mp_lim == 120000 and mm_node.phase == MissionManager.Phase.RUNNING)
		mm_node.elapsed_ms = exp_mp_lim - 10
		mm_node.tick_running(0.05)
		_check(
			mp_lim_ok
			and mm_node.phase == MissionManager.Phase.RESULTS
			and not bool(mm_node._pending_result.get("won", true))
			and int(mm_node._pending_result.get("title_id", -1)) == 179,
			"Multiplayer Sprint keeps %d ms limit and times out with title_id=179 (phase=%d, res=%s)" % [exp_mp_lim, mm_node.phase, str(mm_node._pending_result)]
		)

		# 25. Moves menu original i_a1_s/j_a1_s tables, crisp non-SubViewport preview, zero clipping & Android touch scroll
		_check(AssetDb.i_a1_s.size() == 60 and AssetDb.j_a1_s.size() == 1852, "AssetDb loads i_a1_s (60) and j_a1_s (1852)")
		var key_offsets := {2: 324, 6: 523, 7: 30, 13: 254, 14: 47, 15: 159, 16: 0, 17: 307}
		var moves_tbl_ok := true
		for m_i in range(20):
			var md := AssetDb.get_move_def(m_i)
			var ps: PackedInt32Array = md.get("poses", PackedInt32Array())
			var bb: Rect2 = md.get("bbox", Rect2())
			if ps.is_empty() or bb.size.x <= 0.0 or bb.size.y <= 0.0:
				moves_tbl_ok = false
			if key_offsets.has(m_i) and int(md.get("clip_offset", -1)) != int(key_offsets[m_i]):
				moves_tbl_ok = false
				push_error("Move %d offset mismatch: got %d exp %d" % [m_i, int(md.get("clip_offset", -1)), int(key_offsets[m_i])])
		_check(moves_tbl_ok, "All 20 AssetDb.get_move_def() entries have valid poses, bboxes & exact original offsets")

		mroot_end.open_screen("moves")
		await get_tree().process_frame
		await get_tree().process_frame
		var has_subvp := not mroot_end._content_root.find_children("*", "SubViewport", true, false).is_empty()
		_check(
			mroot_end._move_preview != null and mroot_end._move_preview.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST and not has_subvp,
			"Moves menu uses direct NEAREST MovePreviewControl with zero SubViewports"
		)
		var fit_ok := true
		for mid_chk in range(33, 53):
			mroot_end._select_move(mid_chk, false)
			var sc := mroot_end._move_preview.get_computed_draw_scale()
			var bsz: Vector2 = mroot_end._move_preview._bbox.size
			if bsz.x * sc > mroot_end._move_preview.size.x + 0.01 or bsz.y * sc > mroot_end._move_preview.size.y + 0.01:
				fit_ok = false
				push_error("Move %d clips: bbox=%s scale=%.2f box=%s" % [mid_chk, str(bsz), sc, str(mroot_end._move_preview.size)])
		_check(fit_ok, "All 20 moves fit completely inside MovePreviewControl with zero clipping")

		var max_sc := mroot_end._moves_scroll._max_scroll_y()
		var target_sc := clampi(int(max_sc / 2), 10, max_sc)
		mroot_end._moves_scroll.scroll_vertical = target_sc
		mroot_end._select_move(49, false)
		await get_tree().process_frame
		_check(
			max_sc > 20 and mroot_end._moves_scroll.scroll_vertical == target_sc,
			"Selecting a move preserves scroll_vertical=%d (got %d, max=%d, box=%s)" % [target_sc, mroot_end._moves_scroll.scroll_vertical, max_sc, str(mroot_end._moves_scroll.size)]
		)

		var s_before := mroot_end._moves_scroll.scroll_vertical
		var s_rect := mroot_end._moves_scroll.get_global_rect()
		var t_pos := s_rect.position + s_rect.size * 0.5
		var t_down := InputEventScreenTouch.new()
		t_down.index = 0; t_down.pressed = true; t_down.position = t_pos
		mroot_end._moves_scroll._input(t_down)
		var t_drag := InputEventScreenDrag.new()
		t_drag.index = 0; t_drag.position = t_pos + Vector2(0.0, -80.0)
		mroot_end._moves_scroll._input(t_drag)
		var t_up := InputEventScreenTouch.new()
		t_up.index = 0; t_up.pressed = false; t_up.position = t_pos + Vector2(0.0, -80.0)
		mroot_end._moves_scroll._input(t_up)
		_check(
			mroot_end._moves_scroll.scroll_vertical > s_before and mroot_end._moves_scroll.was_recently_dragged(),
			"TouchScrollContainer drags smoothly upward (before=%d, after=%d, max=%d, recently_dragged=%s)" % [s_before, mroot_end._moves_scroll.scroll_vertical, max_sc, str(mroot_end._moves_scroll.was_recently_dragged())]
		)

		main_inst.queue_free()

	sim.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_save_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_save_path + ".tmp"))
	SaveManager.save_path = orig_save_path
	SaveManager._initialized = false
	await get_tree().process_frame
	if failures.is_empty():
		print("=== OVERHAUL VERIFICATION: ALL PASSED ===")
		get_tree().quit(0)
	else:
		print("=== OVERHAUL VERIFICATION FAILED (%d) ===" % failures.size())
		get_tree().quit(1)
