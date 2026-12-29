extends Node

const RUNNER_SCENE := preload("res://scenes/entities/runner.tscn")
const DT := 1.0 / 60.0


func _ready() -> void:
	var errors: Array[String] = []
	var old_save := SaveManager.save_path
	SaveManager.save_path = "user://_stage5_test_saves.json"
	SaveManager.reset_defaults()

	var mm := MissionManager.new()
	add_child(mm)
	var player := RUNNER_SCENE.instantiate() as RunnerController
	player.player_controlled = false
	add_child(player)

	# 1. Verify all 6 modes configure intro/outro dialogues & timers cleanly
	var mode_seen: Dictionary = {}
	for d in range(12):
		var dd := AssetDb.get_district(d)
		for m_idx in range((dd["missions"] as Array).size()):
			mm.configure(dd, m_idx, player)
			mode_seen[mm.mode] = true
			var intro := mm.get_intro_pages()
			if intro.is_empty():
				errors.append("D%d M%d mode=%d missing intro dialogue" % [d, m_idx, mm.mode])
	if mode_seen.size() != 6:
		errors.append("Expected all 6 modes seen across 12 districts, got %d" % mode_seen.size())
	print("[Modes] All 6 modes (0..5) configured with dialogues OK")

	# 2. Verify all 7 Challenge districts (D2, D3, D5, D6, D8, D10, D11)
	var ch_cases := [
		{"d": 2, "fail_hint": 183, "pass_moves": {RunnerController.MoveId.WALL_JUMP: 1}, "pass_score": 0},
		{"d": 3, "fail_hint": 198, "pass_moves": {RunnerController.MoveId.WALL_FLIP: 1}, "pass_score": 0},
		{"d": 5, "fail_hint": 199, "pass_moves": {
			RunnerController.MoveId.MONKEY_VAULT: 1,
			RunnerController.MoveId.SPIDER_VAULT: 1,
			RunnerController.MoveId.MONKEY_TO_FLIP: 1,
		}, "pass_score": 0},
		{"d": 6, "fail_hint": 200, "pass_moves": {
			RunnerController.MoveId.POLE_JUMP: 1,
			RunnerController.MoveId.POLE_SLIDE: 1,
			RunnerController.MoveId.POLE_SPIN: 1,
		}, "pass_score": 0},
		{"d": 8, "fail_hint": 201, "pass_moves": {}, "pass_score": 2000},
		{"d": 10, "fail_hint": 201, "pass_moves": {}, "pass_score": 3200},
		{"d": 11, "fail_hint": 201, "pass_moves": {}, "pass_score": 5000},
	]
	for c in ch_cases:
		var dd := AssetDb.get_district(int(c["d"]))
		mm.configure(dd, 0, player)
		var fail_res := mm.evaluate_goal_attempt(0, {})
		if bool(fail_res["won"]) or int(fail_res["hint_id"]) != int(c["fail_hint"]):
			errors.append("Challenge D%d fail mismatch: %s" % [int(c["d"]), str(fail_res)])
		var pass_res := mm.evaluate_goal_attempt(int(c["pass_score"]), c["pass_moves"])
		if not bool(pass_res["won"]):
			errors.append("Challenge D%d pass mismatch: %s" % [int(c["d"]), str(pass_res)])
	print("[Challenges] All 7 Challenge districts (D2/D3/D5/D6/D8/D10/D11) pass/fail hints OK")

	# 3. Verify RivalAI across D0, D2, D5, D9 for 240 ticks (real physics, zero NaNs)
	for d in [0, 2, 5, 9]:
		var dd := AssetDb.get_district(d)
		var col := TileCollision.new()
		col.setup_from_district(dd)
		var rival := RUNNER_SCENE.instantiate() as RunnerController
		add_child(rival)
		var ai := RivalAI.new()
		var ms: Array = dd["missions"]
		ai.setup(rival, col, dd, ms[0])
		var start_p := rival.position
		for tick in range(240):
			ai.step_ai(DT)
			if is_nan(rival.position.x) or is_nan(rival.position.y):
				errors.append("RivalAI NaN in D%d tick %d" % [d, tick])
				break
		var moved := rival.position.distance_to(start_p)
		if moved < 60.0:
			errors.append("RivalAI barely moved in D%d: %.1fpx" % [d, moved])
		print("[RivalAI] D%02d (%s): moved %.1fpx OK" % [d, RunnerSkeleton.get_character_name(rival.skeleton.character_id), moved])
		rival.queue_free()

	# 4. Verify GhostRecorder records and replays cleanly
	var gr := GhostRecorder.new()
	gr.start_recording()
	for _i in range(30):
		player.position += Vector2(2.0, 0.0)
		gr.record_step(DT, player)
	if not gr.finish_recording(0, 0, true) or not gr.has_ghost(0, 0):
		errors.append("GhostRecorder failed to save winning run")
	var g_skel := preload("res://scenes/entities/runner_skeleton.tscn").instantiate() as RunnerSkeleton
	add_child(g_skel)
	if not gr.apply_to_skeleton(g_skel, 0, 0, 0.25):
		errors.append("GhostRecorder failed playback")
	g_skel.queue_free()
	print("[Ghost] Record & playback OK")

	# 5. Verify device-aware dialogue control adaptation
	var sample_ru := "Нажимай экранные кнопки вверх и соответствующую кнопку."
	var kb := DialogueOverlay.adapt_controls_text(sample_ru, InputHelper.Device.KEYBOARD, "buttons")
	var gp := DialogueOverlay.adapt_controls_text(sample_ru, InputHelper.Device.GAMEPAD, "buttons")
	var sw := DialogueOverlay.adapt_controls_text(sample_ru, InputHelper.Device.TOUCH, "swipes")
	if not kb.contains("WASD") or not gp.contains("геймпада") or not sw.contains("свайп"):
		errors.append("Dialogue adaptation failed: kb='%s' gp='%s' sw='%s'" % [kb, gp, sw])
	print("[Dialogue] Device-aware text adaptation (KB / Gamepad / Swipes) OK")

	# 6. Verify MultiplayerSession rankings (3 players, 1 disqualified)
	var mp := MultiplayerSession.new()
	mp.setup_players([
		{"name": "FastLow", "char_id": 0},
		{"name": "BalancedPro", "char_id": 1},
		{"name": "DroppedOut", "char_id": 2},
	])
	mp.record_turn_result(500, 12000, false) # time rank 1, score rank 2 -> 3
	mp.advance_turn()
	mp.record_turn_result(2500, 14000, false) # time rank 2, score rank 1 -> 3 (tie-break higher score!)
	mp.advance_turn()
	mp.record_turn_result(9999, 10000, true) # DQ -> last
	var ranked := mp.compute_rankings()
	if ranked[0]["name"] != "BalancedPro" or ranked[2]["name"] != "DroppedOut":
		errors.append("Multiplayer ranking mismatch: " + str(ranked))
	print("[Multiplayer] Ranking & tie-break & DQ handling OK")

	# 7. Verify SaveManager persistence on mission completion
	mm.configure(AssetDb.get_district(0), 2, player) # Sprint
	mm.start_mission(false)
	player.score = 1850
	mm.elapsed_ms = 24500
	mm.on_goal_reached()
	if SaveManager.get_completed_missions_count() < 1:
		errors.append("Mission win did not persist completion in SaveManager")
	print("[Save] Mission win persisted score=%d time=%s OK" % [
		int(SaveManager.get_record((0 * 5 + 2) * 2)["value"]),
		MissionManager.format_time_ms(-int(SaveManager.get_record((0 * 5 + 2) * 2 + 1)["value"])),
	])

	# Clean up test save
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveManager.save_path))
	SaveManager.save_path = old_save
	SaveManager.reset_defaults()
	SaveManager.load_saves()

	if errors.is_empty():
		print("[VERIFY_STAGE5] ALL CHECKS PASSED!")
		get_tree().quit(0)
	else:
		for e in errors:
			push_error("[VERIFY_STAGE5] " + e)
		get_tree().quit(1)
