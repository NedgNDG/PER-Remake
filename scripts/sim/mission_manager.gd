class_name MissionManager
extends Node

## Manages all 6 Playman Extreme Running game modes across all 12 districts,
## including authentic Challenge requirements, timers, intro/outro dialogues,
## off-screen target projection, and SaveManager record persistence.

signal phase_changed(new_phase: int)
signal dialogue_requested(speaker_name: String, speaker_char_id: int, pages: Array[String], is_outro: bool)
signal course_tour_requested()
signal mission_finished(result: Dictionary)
signal flags_updated(collected: PackedInt32Array, active_flag_idx: int)
signal timer_updated(elapsed_ms: int, remaining_ms: int)

enum Phase { IDLE, INTRO_DIALOGUE, COURSE_TOUR, RUNNING, OUTRO_DIALOGUE, RESULTS }
enum Mode {
	SPRINT = 0,
	FLAG_HUNT = 1,
	SCORE_FLOW = 2,
	CHALLENGE = 3,
	WARMUP_1 = 4,
	WARMUP_2 = 5,
}

var phase: int = Phase.IDLE
var district_id: int = 0
var mission_index: int = 0
var mode: int = Mode.SPRINT
var district_data: Dictionary = {}
var mission_data: Dictionary = {}

var rival_char_id: int = 2
var time_limit_ms: int = 0
var _sprint_mp_time_limit_ms: int = 0
var target_score: int = 0
var elapsed_ms: int = 0
var rival_finished_ms: int = -1
var is_multiplayer: bool = false

var _player: Node = null
var _pending_result: Dictionary = {}
var _skip_course_tour_once: bool = false


func configure(dist_data: Dictionary, miss_idx: int, player: Node) -> void:
	district_data = dist_data
	district_id = int(dist_data.get("id", 0))
	var missions: Array = dist_data.get("missions", [])
	mission_index = clampi(miss_idx, 0, maxi(0, missions.size() - 1))
	mission_data = missions[mission_index] if not missions.is_empty() else {}
	mode = int(mission_data.get("mode", Mode.SPRINT))
	rival_char_id = int(district_data.get("theme_id", 2))
	_player = player
	elapsed_ms = 0
	rival_finished_ms = -1
	_pending_result = {}
	is_multiplayer = false
	if mode == Mode.SPRINT:
		time_limit_ms = 0
	_skip_course_tour_once = false

	# Configure authentic time limits & score targets from z_a1_i (GameEngine.java:7495-7503, 10447-10515)
	time_limit_ms = 0
	_sprint_mp_time_limit_ms = 0
	target_score = 0
	var raw_rec: Array = district_data.get("raw_z_a1_i", [])
	var param_idx := 13 + mission_index * 3
	var m_param := int(raw_rec[param_idx]) if param_idx < raw_rec.size() else -1
	var m_param_time := (m_param & 0x7FFFFFFF) if (m_param < -2) else 0
	match mode:
		Mode.SPRINT:
			# GameEngine.java:10447 / 10839: time limit (rec[5] = 120000 ms) applies ONLY in Multiplayer (G_z)!
			_sprint_mp_time_limit_ms = int(raw_rec[5]) if raw_rec.size() > 5 else int(district_data.get("flag_time_ms", 120000))
			time_limit_ms = 0
		Mode.FLAG_HUNT:
			# GameEngine.java:7499 / 10467 / 10848 uses aR = z_a1_i[d*28 + 13 + m*3] & 0x7FFFFFFF
			time_limit_ms = m_param_time if m_param_time > 0 else int(district_data.get("flag_time_ms", 120000))
		Mode.SCORE_FLOW:
			# GameEngine.java:10484 / 10858 uses z_a1_i[d*28 + 4] for time limit, and z_a1_i[d*28 + 13 + m*3] for target score!
			time_limit_ms = int(raw_rec[4]) if raw_rec.size() > 4 else int(district_data.get("sprint_time_ms", 60000))
			if m_param > 0:
				target_score = m_param
			else:
				target_score = 2000 + district_id * 500
		Mode.CHALLENGE:
			# GameEngine.java:7499 / 10510 / 10869 uses aR = z_a1_i[d*28 + 13 + m*3] & 0x7FFFFFFF for ALL 7 challenges
			time_limit_ms = m_param_time
			match district_id:
				8:
					if time_limit_ms <= 0:
						time_limit_ms = 30000
					target_score = 2000
				10:
					if time_limit_ms <= 0:
						time_limit_ms = 20000
					target_score = 3200
				11:
					if time_limit_ms <= 0:
						time_limit_ms = 20000
					target_score = 5000
		Mode.WARMUP_1, Mode.WARMUP_2:
			time_limit_ms = 0

	if _player != null:
		if _player.has_method("setup_mission"):
			_player.call("setup_mission", mission_data.get("flags", []), mission_data.get("goal", null), mode)
		flags_updated.emit(_player.collected_flags, get_active_flag_index())


func get_intro_pages() -> Array[String]:
	var pages: Array[String] = []
	match mode:
		Mode.SPRINT:
			pages.append(LocaleManager.tr_id(180))
		Mode.FLAG_HUNT:
			pages.append(LocaleManager.tr_id(181))
		Mode.SCORE_FLOW:
			pages.append(LocaleManager.tr_id(182, [target_score]))
		Mode.CHALLENGE:
			var sid := 183
			match district_id:
				2: sid = 183
				3: sid = 184
				5: sid = 185
				6: sid = 186
				8: sid = 187
				10: sid = 188
				11: sid = 189
			pages.append(LocaleManager.tr_id(sid))
		Mode.WARMUP_1:
			pages.append(LocaleManager.tr_id(167))
			pages.append(LocaleManager.tr_id(168))
			pages.append(LocaleManager.tr_id(169))
		Mode.WARMUP_2:
			pages.append(LocaleManager.tr_id(171))
			pages.append(LocaleManager.tr_id(172))
			pages.append(LocaleManager.tr_id(173))
	return pages


func get_outro_pages() -> Array[String]:
	var pages: Array[String] = []
	if mode == Mode.WARMUP_1:
		pages.append(LocaleManager.tr_id(170))
	elif mode == Mode.WARMUP_2:
		pages.append(LocaleManager.tr_id(174))
		pages.append(LocaleManager.tr_id(175))
	return pages


func start_mission(show_intro: bool = true) -> void:
	elapsed_ms = 0
	rival_finished_ms = -1
	_pending_result = {}
	is_multiplayer = false
	if mode == Mode.SPRINT:
		time_limit_ms = 0
	_skip_course_tour_once = false
	if show_intro:
		var pages := get_intro_pages()
		if not pages.is_empty():
			_set_phase(Phase.INTRO_DIALOGUE)
			dialogue_requested.emit(RunnerSkeleton.get_character_name(rival_char_id), rival_char_id, pages, false)
			return
	_set_phase(Phase.RUNNING)


func start_mp_turn_intro(player_name: String, player_char_id: int, allow_course_tour: bool = true) -> void:
	elapsed_ms = 0
	rival_finished_ms = -1
	_pending_result = {}
	is_multiplayer = true
	if mode == Mode.SPRINT:
		time_limit_ms = _sprint_mp_time_limit_ms
	_skip_course_tour_once = not allow_course_tour
	var txt := LocaleManager.tr_id(162, [player_name])
	if time_limit_ms > 0:
		txt += "\n\n" + LocaleManager.tr_id(192, [format_time_ms(time_limit_ms)])
	var pages: Array[String] = [txt]
	_set_phase(Phase.INTRO_DIALOGUE)
	dialogue_requested.emit(player_name, player_char_id, pages, false)


func on_dialogue_finished(is_outro: bool) -> void:
	if is_outro:
		_set_phase(Phase.RESULTS)
		mission_finished.emit(_pending_result)
	elif mode == Mode.SPRINT and not _skip_course_tour_once:
		_skip_course_tour_once = false
		_set_phase(Phase.COURSE_TOUR)
		course_tour_requested.emit()
	else:
		_skip_course_tour_once = false
		_set_phase(Phase.RUNNING)


func finish_course_tour() -> void:
	if phase == Phase.COURSE_TOUR:
		_set_phase(Phase.RUNNING)


func tick_running(delta: float) -> void:
	if phase != Phase.RUNNING:
		return
	elapsed_ms += int(roundf(delta * 1000.0))
	var rem := maxi(0, time_limit_ms - elapsed_ms) if time_limit_ms > 0 else 0
	timer_updated.emit(elapsed_ms, rem)

	if time_limit_ms > 0 and elapsed_ms >= time_limit_ms:
		if mode == Mode.CHALLENGE and district_id in [8, 10, 11]:
			var sc: int = int(_player.get("score")) if _player != null else 0
			if sc >= target_score:
				_complete_mission(true, 177, -1)
			else:
				_complete_mission(false, 176, 201)
		else:
			_complete_mission(false, 179, -1)


func on_flag_collected(_idx: int) -> void:
	if _player == null:
		return
	flags_updated.emit(_player.collected_flags, get_active_flag_index())
	if mode == Mode.FLAG_HUNT and _all_flags_collected():
		_complete_mission(true, 177, -1)


func on_rival_finished() -> void:
	if rival_finished_ms < 0:
		rival_finished_ms = elapsed_ms


func on_goal_reached() -> void:
	if phase != Phase.RUNNING or _player == null:
		return
	var eval := evaluate_goal_attempt(_player.score, _player.performed_moves)
	_complete_mission(bool(eval["won"]), int(eval["title_id"]), int(eval["hint_id"]))


func evaluate_goal_attempt(player_score: int, performed_moves: Dictionary) -> Dictionary:
	## Pure rule evaluator (also directly unit-tested across all 7 Challenge rules!).
	match mode:
		Mode.SPRINT:
			return {"won": true, "title_id": 177, "hint_id": -1}
		Mode.FLAG_HUNT:
			return {"won": _all_flags_collected(), "title_id": 177 if _all_flags_collected() else 176, "hint_id": -1}
		Mode.SCORE_FLOW:
			if is_multiplayer or player_score >= target_score:
				return {"won": true, "title_id": 177, "hint_id": -1}
			return {"won": false, "title_id": 176, "hint_id": 201}
		Mode.CHALLENGE:
			match district_id:
				2:
					if performed_moves.has(RunnerController.MoveId.WALL_JUMP) or performed_moves.has(RunnerController.MoveId.WALL_CLIMB):
						return {"won": true, "title_id": 177, "hint_id": -1}
					return {"won": false, "title_id": 176, "hint_id": 183}
				3:
					if performed_moves.has(RunnerController.MoveId.WALL_FLIP):
						return {"won": true, "title_id": 177, "hint_id": -1}
					return {"won": false, "title_id": 176, "hint_id": 198}
				5:
					var ok5 := (
						performed_moves.has(RunnerController.MoveId.MONKEY_TO_FLIP)
						and performed_moves.has(RunnerController.MoveId.SPIDER_VAULT)
						and (
							performed_moves.has(RunnerController.MoveId.MONKEY_VAULT)
							or performed_moves.has(RunnerController.MoveId.DASH_VAULT)
						)
					)
					if ok5:
						return {"won": true, "title_id": 177, "hint_id": -1}
					return {"won": false, "title_id": 176, "hint_id": 199}
				6:
					var ok6 := (
						performed_moves.has(RunnerController.MoveId.POLE_JUMP)
						and performed_moves.has(RunnerController.MoveId.POLE_SPIN)
					)
					if ok6:
						return {"won": true, "title_id": 177, "hint_id": -1}
					return {"won": false, "title_id": 176, "hint_id": 200}
				8, 10, 11:
					if player_score >= target_score:
						return {"won": true, "title_id": 177, "hint_id": -1}
					return {"won": false, "title_id": 176, "hint_id": 201}
		Mode.WARMUP_1, Mode.WARMUP_2:
			return {"won": true, "title_id": 177, "hint_id": -1}
	return {"won": true, "title_id": 177, "hint_id": -1}


func _complete_mission(won: bool, title_id: int, hint_id: int) -> void:
	var final_score: int = int(_player.get("score")) if _player != null else 0
	var new_score_rec := false
	var new_time_rec := false
	var beat_rival := (mode == Mode.SPRINT and won and (rival_finished_ms < 0 or elapsed_ms <= rival_finished_ms))

	var unlocked_district_id := -1
	var trigger_ending := false
	var has_next := false
	var mcount: int = (district_data.get("missions", []) as Array).size()
	if won and not is_multiplayer and SaveManager != null:
		var prev_done := SaveManager.get_completed_missions_count()
		var base_idx := (district_id * 5 + mission_index) * 2
		var prev_score_rec := SaveManager.get_record(base_idx)
		var prev_time_rec := SaveManager.get_record(base_idx + 1)
		var prev_best_score := int(prev_score_rec.get("value", 0))
		var prev_best_time := int(prev_time_rec.get("value", 0)) # stored negative (-ms) like J2ME
		var p_name := RunnerSkeleton.get_character_name(int(SaveManager.get_setting("selected_character", 0)))

		if int(prev_score_rec.get("flags", 0)) == 0 or final_score > prev_best_score:
			SaveManager.set_record(base_idx, p_name, 1, maxi(final_score, prev_best_score))
			new_score_rec = final_score > prev_best_score
		if int(prev_time_rec.get("flags", 0)) == 0 or prev_best_time == 0 or -elapsed_ms > prev_best_time:
			SaveManager.set_record(base_idx + 1, p_name, 1, -elapsed_ms)
			new_time_rec = true
		SaveManager.save()
		var new_done := SaveManager.get_completed_missions_count()
		if new_done > prev_done:
			for d in range(AssetDb.districts_summary.size()):
				var need := int(AssetDb.districts_summary[d].get("unlock_missions", 0))
				if need > 0 and prev_done < need and new_done >= need:
					unlocked_district_id = d
					break

		var all_done := SaveManager.are_all_missions_completed()
		var ending_seen := bool(SaveManager.get_setting("ending_seen", false))
		trigger_ending = all_done and not ending_seen
		if trigger_ending:
			SaveManager.set_setting("ending_seen", true, true)

	if won and not is_multiplayer:
		if mission_index + 1 < mcount:
			has_next = true
		elif district_id + 1 < AssetDb.get_district_count():
			has_next = (SaveManager != null and SaveManager.is_district_unlocked(district_id + 1)) or (SaveManager != null and bool(SaveManager.get_setting("unlock_all", false)))
		else:
			has_next = false

	_pending_result = {
		"won": won,
		"title_id": title_id,
		"hint_id": hint_id,
		"score": final_score,
		"time_ms": elapsed_ms,
		"rival_time_ms": rival_finished_ms,
		"beat_rival": beat_rival,
		"new_score_record": new_score_rec,
		"new_time_record": new_time_rec,
		"unlocked_district_id": unlocked_district_id,
		"has_next": has_next,
		"trigger_ending": trigger_ending,
		"district_id": district_id,
		"mission_index": mission_index,
		"mode": mode,
	}

	if won and not is_multiplayer:
		var outro := get_outro_pages()
		if not outro.is_empty():
			_set_phase(Phase.OUTRO_DIALOGUE)
			dialogue_requested.emit(RunnerSkeleton.get_character_name(rival_char_id), rival_char_id, outro, true)
			return

	_set_phase(Phase.RESULTS)
	mission_finished.emit(_pending_result)


func get_active_flag_index() -> int:
	if _player == null:
		return -1
	for i in range(_player.collected_flags.size()):
		if _player.collected_flags[i] == 0:
			return i
	return -1


func _all_flags_collected() -> bool:
	if _player == null:
		return true
	for cf in _player.collected_flags:
		if cf == 0:
			return false
	return true


func get_active_target_world_pos(_player_pos: Vector2) -> Variant:
	if mode not in [Mode.SPRINT, Mode.SCORE_FLOW]:
		return null
	if _player == null:
		return null
	var flags: Array = mission_data.get("flags", [])
	var fi := get_active_flag_index()
	if fi >= 0 and fi < flags.size():
		var fp2: Array = flags[fi]
		return Vector2(float(fp2[0]) * TileCollision.TILE_PX + 16.0, float(fp2[1]) * TileCollision.TILE_PX + 16.0)
	if mission_data.get("goal", null) is Array:
		var g: Array = mission_data["goal"]
		return Vector2(float(g[0]) * TileCollision.TILE_PX + 16.0, float(g[1]) * TileCollision.TILE_PX + 16.0)
	return null


func _set_phase(new_phase: int) -> void:
	phase = new_phase
	phase_changed.emit(phase)


static func format_time_ms(ms: int) -> String:
	var clamped := maxi(0, ms)
	var mins := clamped / 60000
	var secs := (clamped % 60000) / 1000
	var cs := (clamped % 1000) / 10
	return "%02d:%02d.%02d" % [mins, secs, cs]
