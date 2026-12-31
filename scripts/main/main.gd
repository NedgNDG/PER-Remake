extends Node2D

const TOD_ORDER := ["auto", "day", "sunset", "night"]

@onready var _mm: MissionManager = $MissionManager
@onready var _sky: ParallaxSky = $WorldView/SkyLayer/ParallaxSky
@onready var _level: LevelRenderer = $WorldView/LevelRenderer
@onready var _ghost_skel: RunnerSkeleton = $WorldView/GhostSkeleton
@onready var _mentor: MentorNpc = $WorldView/MentorNpc
@onready var _rival_runner: PlaymanSim = $WorldView/RivalRunner
@onready var _runner: PlaymanSim = $WorldView/Runner
@onready var _vfx: ParkourVfx = $WorldView/ParkourVfx
@onready var _cam: AdaptiveCamera = $WorldView/AdaptiveCamera

@onready var _flow_hud: OriginalFlowHud = $HudLayer/OriginalFlowHud
@onready var _hud_root: Control = $HudLayer/HudRoot
@onready var _arrow: CheckpointArrow = $HudLayer/CheckpointArrow
@onready var _touch: TouchControls = $HudLayer/TouchControls
@onready var _dialogue: DialogueOverlay = $HudLayer/DialogueOverlay
@onready var _results: MissionResultOverlay = $HudLayer/MissionResultOverlay
@onready var _pause: PauseOverlay = $HudLayer/PauseOverlay
@onready var _menu: MenuRoot = $MenuLayer/MenuRoot
@onready var _intro: IntroOverlay = $MenuLayer/IntroOverlay

var _ghost_rec: GhostRecorder = GhostRecorder.new()
var _mp: MultiplayerSession = MultiplayerSession.new()
var _mp_active: bool = false
var _rival_active: bool = false
var _in_gameplay: bool = false
var _paused: bool = false
var _force_touch_preview: bool = false
var _ending_active: bool = false
var _pending_ending_trigger: bool = false
var _ending_overlay: EndingOverlay = null
var _ending_blaise: RunnerSkeleton = null

var _district_id: int = 0
var _mission_idx: int = 0

var _capture_out: String = ""
var _capture_frames: int = -1


func _ready() -> void:
	get_tree().set_quit_on_go_back(false)
	var shared_theme := UiTheme.build_theme()
	_hud_root.theme = shared_theme
	_touch.theme = shared_theme
	_dialogue.theme = shared_theme
	_results.theme = shared_theme
	_pause.theme = shared_theme

	LocaleManager.locale_changed.connect(_on_locale_changed)
	SaveManager.settings_changed.connect(_on_setting_changed)
	InputHelper.device_changed.connect(func(_d: int) -> void:
		_touch.refresh_visibility(_in_gameplay and not _paused and not _dialogue.visible and not _results.visible, _force_touch_preview)
	)

	_runner.trick_performed.connect(_on_trick_performed)
	_runner.flow_changed.connect(_on_flow_changed)
	_runner.flow_lost.connect(_on_flow_lost)
	_runner.stumbled.connect(func() -> void: _vfx.spawn_dust(_runner.get_interpolated_pos(), 10, float(_runner.facing_dir)))
	_runner.flag_collected.connect(_on_flag_collected)
	_runner.goal_reached.connect(_on_goal_reached)

	_mm.dialogue_requested.connect(_dialogue.show_dialogue)
	_mm.course_tour_requested.connect(_on_course_tour_requested)
	_mm.mission_finished.connect(_on_mission_finished)
	_mm.flags_updated.connect(_on_flags_updated)
	_dialogue.finished.connect(_on_dialogue_finished)
	_dialogue.page_changed.connect(_on_dialogue_page_changed)

	_results.retry_pressed.connect(func() -> void: _restart_current_level())
	_results.next_pressed.connect(_on_results_next)
	_results.menu_pressed.connect(_return_to_mission_select)

	_touch.action_triggered.connect(func(act: String) -> void:
		if _in_gameplay and not _paused and _mm.phase == MissionManager.Phase.RUNNING:
			_runner.inject_action(act)
	)
	_touch.pause_requested.connect(request_pause_toggle)

	_pause.resume_pressed.connect(func() -> void: _set_paused(false))
	_pause.retry_pressed.connect(func() -> void:
		_set_paused(false)
		_restart_current_level()
	)
	_pause.options_pressed.connect(func() -> void:
		_pause.visible = false
		_menu.open_screen("options", true)
	)
	_pause.main_menu_pressed.connect(_return_to_main_menu)

	_menu.start_single_mission.connect(func(d: int, m: int) -> void:
		_mp_active = false
		_start_gameplay(d, m, true)
	)
	_menu.start_multiplayer.connect(_start_multiplayer_session)
	_menu.close_options_only.connect(func() -> void:
		if _in_gameplay and _paused:
			_pause.visible = true
	)
	_menu.watch_ending_requested.connect(_start_ending_cutscene)
	_intro.finished.connect(_enter_main_menu)

	_ending_overlay = EndingOverlay.new()
	_ending_overlay.name = "EndingOverlay"
	_ending_overlay.theme = shared_theme
	_ending_overlay.finished.connect(_on_ending_finished)
	$HudLayer.add_child(_ending_overlay)

	_ending_blaise = (load("res://scenes/entities/runner_skeleton.tscn") as PackedScene).instantiate() as RunnerSkeleton
	_ending_blaise.name = "EndingBlaise"
	_ending_blaise.character_id = 1
	_ending_blaise.facing_right = true
	_ending_blaise.visible = false
	$WorldView.add_child(_ending_blaise)

	_rival_runner.is_bot = true
	_rival_runner.player_controlled = false
	_rival_runner.goal_reached.connect(_mm.on_rival_finished)

	_cam.set_zoom_preset(str(SaveManager.get_setting("camera_zoom", "normal")))
	_sky.time_of_day = str(SaveManager.get_setting("time_of_day", "auto"))
	_ghost_rec.load_from_disk()

	var args := OS.get_cmdline_user_args()
	var win_w := 0
	var win_h := 0
	var mode_menu := false
	var mode_character := false
	var mode_blaise := false
	var mode_districts := false
	var mode_missions := false
	var mode_options := false
	var mode_run := false
	var mode_sprint := false
	var mode_warmup_pan := false
	var mode_intro := false
	var mode_warmup_arrows := false
	var mode_sprint_start := false
	var mode_results := false
	var mode_mp_lobby := false
	var mode_mp_rename := false
	var mode_mp_results := false
	var mode_touch := false
	var mode_touch_dpad := false
	var mode_moves := false
	var capture_move_id := 33
	var i := 0
	while i < args.size():
		match args[i]:
			"--capture-out":
				if i + 1 < args.size():
					_capture_out = args[i + 1]; _capture_frames = 6; i += 1
			"--capture-size":
				if i + 1 < args.size():
					var p := args[i + 1].split("x")
					if p.size() == 2:
						win_w = int(p[0]); win_h = int(p[1])
					i += 1
			"--capture-menu":
				mode_menu = true
			"--capture-character":
				mode_character = true
			"--capture-blaise":
				mode_blaise = true
			"--capture-districts":
				mode_districts = true
			"--capture-missions":
				mode_missions = true
			"--capture-options":
				mode_options = true
			"--capture-gameplay-run":
				mode_run = true
			"--capture-sprint-race":
				mode_sprint = true
			"--capture-warmup-pan":
				mode_warmup_pan = true
			"--capture-intro":
				mode_intro = true
			"--capture-warmup-arrows":
				mode_warmup_arrows = true
			"--capture-sprint-start":
				mode_sprint_start = true
			"--capture-results":
				mode_results = true
			"--capture-mp-lobby":
				mode_mp_lobby = true
			"--capture-mp-rename":
				mode_mp_rename = true
			"--capture-mp-results":
				mode_mp_results = true
			"--capture-touch":
				mode_touch = true
			"--capture-touch-dpad":
				mode_touch_dpad = true
			"--capture-moves":
				mode_moves = true
			"--capture-move-id":
				if i + 1 < args.size():
					capture_move_id = clampi(int(args[i + 1]), 33, 52)
					i += 1
		i += 1

	if win_w > 0 and win_h > 0:
		DisplayServer.window_set_size(Vector2i(win_w, win_h))

	_load_level(0, 0, false, true)

	if mode_intro:
		_start_intro()
		_intro.set_preview_ms(8200.0)
		_capture_frames = 4
	elif mode_menu:
		_enter_main_menu()
		_capture_frames = 10
	elif mode_character:
		SaveManager.set_setting("selected_character", 0, false)
		_enter_main_menu()
		_menu.open_screen("character")
		_capture_frames = 12
	elif mode_blaise:
		SaveManager.set_setting("selected_character", 1, false)
		_enter_main_menu()
		_menu.open_screen("character")
		_capture_frames = 12
	elif mode_districts:
		_enter_main_menu()
		_menu.selected_district = 2
		_menu.open_screen("districts")
		_capture_frames = 18
	elif mode_missions:
		_enter_main_menu()
		_menu.selected_district = 0
		_menu.open_screen("missions")
		_capture_frames = 18
	elif mode_options:
		_enter_main_menu()
		_menu.open_screen("options")
		_capture_frames = 8
	elif mode_moves:
		SaveManager.set_setting("selected_character", 0, false)
		_enter_main_menu()
		_menu.selected_move_id = capture_move_id
		_menu.open_screen("moves")
		_capture_frames = 12
	elif mode_warmup_pan:
		SaveManager.set_setting("selected_character", 0, false)
		_start_gameplay(0, 1, true)
		_dialogue.advance()
		_cam.snap_to(_cam.target_pos)
		_sky.set_context(_district_id, _level.map_height, _cam.get_screen_center_position())
		_capture_frames = 6
	elif mode_warmup_arrows:
		SaveManager.set_setting("selected_character", 0, false)
		_start_gameplay(0, 1, false)
		if _runner.collected_flags.size() > 0:
			_runner.collected_flags[0] = 1
			_on_flag_collected(0)
		_cam.snap_to(Vector2(1500.0, 290.0))
		_sky.set_context(_district_id, _level.map_height, _cam.get_screen_center_position())
		_capture_frames = 6
	elif mode_sprint_start:
		SaveManager.set_setting("selected_character", 0, false)
		_start_gameplay(2, 1, true)
		_cam.set_zoom_preset("close")
		_cam.snap_to(_runner.get_camera_focus_pos() + Vector2(-16.0, -8.0))
		_sky.set_context(_district_id, _level.map_height, _cam.get_screen_center_position())
		_capture_frames = 8
	elif mode_results:
		SaveManager.set_setting("selected_character", 0, false)
		_start_gameplay(0, 0, false)
		_runner.active_run = false
		_touch.refresh_visibility(false, false)
		_results.show_result({
			"won": true,
			"title_id": 177,
			"hint_id": -1,
			"score": 4850,
			"time_ms": 12340,
			"new_score_record": true,
			"new_time_record": true,
		})
		_capture_frames = 6
	elif mode_mp_lobby or mode_mp_rename:
		_enter_main_menu()
		_menu.mp_setup_mode = true
		_menu.mp_player_count = 4
		_menu.mp_players[0] = {"name": "Игрок 1", "char_id": 0}
		_menu.mp_players[1] = {"name": "Анна", "char_id": 1}
		_menu.mp_players[2] = {"name": "Спайк", "char_id": 2}
		_menu.mp_players[3] = {"name": "Макс", "char_id": 6}
		_menu.mp_row = 2
		_menu.open_screen("multiplayer")
		if mode_mp_rename:
			_menu.open_mp_name_editor(0)
		_capture_frames = 10
	elif mode_mp_results:
		_enter_main_menu()
		var sess := MultiplayerSession.new()
		sess.setup_players([
			{"name": "Игрок 1", "char_id": 0},
			{"name": "Анна", "char_id": 1},
			{"name": "Спайк", "char_id": 2},
			{"name": "Макс", "char_id": 6},
		])
		sess.current_index = 0; sess.record_turn_result(4850, 21340, false)
		sess.current_index = 1; sess.record_turn_result(5200, 24110, false)
		sess.current_index = 2; sess.record_turn_result(3100, 29450, false)
		sess.current_index = 3; sess.record_turn_result(0, 60000, true)
		_menu.show_mp_results(sess.compute_tab_tables())
		_menu.mp_results_tab = 2
		_capture_frames = 10
	elif mode_run or mode_touch or mode_touch_dpad:
		SaveManager.set_setting("selected_character", 0, false)
		_start_gameplay(0, 0, false)
		if mode_touch or mode_touch_dpad:
			_force_touch_preview = true
			_touch.set_mode_direct("dpad" if mode_touch_dpad else "buttons", true)
			_touch.refresh_visibility(true, true)
		_runner.score = 1250
		_runner.flow_value = 2500
		_flow_hud.push_score_popup(250)
		_flow_hud.update_hud(_runner.score, _mm.mode, _mm.elapsed_ms, _mm.time_limit_ms, _runner.collected_flags, _runner.flow_value, 0)
		for _t in range(14):
			_runner.step_30ms(0)
		_cam.set_zoom_preset("close")
		_cam.snap_to(_runner.get_camera_focus_pos() + Vector2(10.0, -8.0))
		_sky.set_context(_district_id, _level.map_height, _cam.get_screen_center_position())
		_capture_frames = 8 if (mode_touch or mode_touch_dpad) else 6
	elif mode_sprint:
		SaveManager.set_setting("selected_character", 0, false)
		_start_gameplay(2, 1, false)
		_runner.score = 4850
		if _runner.collected_flags.size() >= 2:
			_runner.collected_flags[0] = 1
			_runner.collected_flags[1] = 1
		_mm.elapsed_ms = 12340
		_flow_hud.push_score_popup(600)
		for _t in range(36):
			var mask := 1 if _t == 24 else 0
			_runner.step_30ms(mask)
			if _rival_active:
				if _rival_runner.sim_time_ms >= _rival_runner.bot_reader.delay_ms:
					var bm := _rival_runner.bot_reader.next_mask()
					_rival_runner.step_30ms(0 if bm < 0 else bm)
				else:
					_rival_runner.sim_time_ms += 30
		_runner.flow_value = 3600
		_flow_hud.update_hud(_runner.score, _mm.mode, _mm.elapsed_ms, _mm.time_limit_ms, _runner.collected_flags, _runner.flow_value, 0)
		_cam.set_zoom_preset("normal")
		_cam.snap_to(_runner.get_camera_focus_pos() + Vector2(56.0, -12.0))
		_sky.set_context(_district_id, _level.map_height, _cam.get_screen_center_position())
		_capture_frames = 5
	else:
		if bool(SaveManager.get_setting("show_intro", true)):
			_start_intro()
		else:
			_enter_main_menu()


func _start_intro() -> void:
	_in_gameplay = false
	_paused = false
	_hud_root.visible = false
	_flow_hud.visible = false
	_pause.visible = false
	_dialogue.hide_dialogue()
	_results.visible = false
	_touch.refresh_visibility(false, false)
	_arrow.set_target(null, _cam)
	_menu.visible = false
	_intro.start(_capture_out.is_empty())


func _enter_main_menu() -> void:
	_in_gameplay = false
	_ending_active = false
	_pending_ending_trigger = false
	_paused = false
	_intro.visible = false
	_hud_root.visible = false
	_flow_hud.visible = false
	_pause.visible = false
	_dialogue.hide_dialogue()
	_results.visible = false
	if _ending_overlay != null:
		_ending_overlay.stop()
	if _ending_blaise != null:
		_ending_blaise.visible = false
	_sky.sky_flash_alpha = 0.0
	_cam.stop_scripted_camera()
	_flow_hud.tour_hint_text = ""
	_touch.refresh_visibility(false, false)
	_arrow.set_target(null, _cam)
	_menu.open_screen("main")
	if _capture_out.is_empty():
		AudioManager.play_menu_music()


func _start_ending_cutscene() -> void:
	_mp_active = false
	_in_gameplay = false
	_ending_active = true
	_pending_ending_trigger = false
	if SaveManager != null and not bool(SaveManager.get_setting("ending_seen", false)):
		SaveManager.set_setting("ending_seen", true, true)
	_paused = false
	_intro.visible = false
	_menu.visible = false
	_hud_root.visible = false
	_flow_hud.visible = false
	_pause.visible = false
	_dialogue.hide_dialogue()
	_results.visible = false
	_touch.refresh_visibility(false, false)
	_arrow.set_target(null, _cam)
	_vfx.clear_all()
	_ghost_skel.visible = false
	_mentor.visible = false
	_rival_runner.visible = false
	_rival_runner.active_run = false
	_rival_active = false

	_district_id = 11
	_level.load_district(11, 0)
	_runner.setup_level(_level.district_data, 0)
	_runner.set_character(0)
	_runner.reset_runner(53, 4, false)
	_runner.idle_paused = false
	_runner.player_controlled = false
	_runner.active_run = false
	_runner.set_idle_pose(0) # Playman facing left toward Blaise
	_runner.visible = true

	if _ending_blaise != null:
		_ending_blaise.character_id = 1
		_ending_blaise.facing_right = true
		_ending_blaise.position = Vector2(1648.0, 160.0)
		_ending_blaise.visible = true
		_ending_blaise.set_clip(483, RunnerSkeleton.MODE_HOLD, 0, 6.0, false)

	_cam.set_world_bounds(_level.get_world_pixel_size())
	_cam.snap_to(EndingOverlay.START_CAM)
	_sky.set_context(11, _level.map_height, _cam.get_screen_center_position())
	if _capture_out.is_empty():
		AudioManager.play_music(0)
	_ending_overlay.start(_cam, _sky, _level.district_data)


func _on_ending_finished() -> void:
	_ending_active = false
	if _ending_blaise != null:
		_ending_blaise.visible = false
	_sky.sky_flash_alpha = 0.0
	_enter_main_menu()


func _return_to_main_menu() -> void:
	_set_paused(false)
	_mp_active = false
	_enter_main_menu()


func _return_to_mission_select() -> void:
	if _pending_ending_trigger and not _mp_active:
		_start_ending_cutscene()
		return
	var was_mp := _mp_active
	_set_paused(false)
	_mp_active = false
	_in_gameplay = false
	_intro.visible = false
	_hud_root.visible = false
	_flow_hud.visible = false
	_pause.visible = false
	_dialogue.hide_dialogue()
	_results.visible = false
	_cam.stop_scripted_camera()
	_flow_hud.tour_hint_text = ""
	_touch.refresh_visibility(false, false)
	_arrow.set_target(null, _cam)
	if was_mp:
		_menu.mp_setup_mode = true
		_menu.open_screen("multiplayer")
	else:
		_menu.selected_district = _district_id
		_menu.selected_mission = _mission_idx
		_menu.open_screen("missions")
	if _capture_out.is_empty():
		AudioManager.play_menu_music()


func _restart_current_level() -> void:
	_in_gameplay = true
	_paused = false
	_intro.visible = false
	_menu.visible = false
	_pause.visible = false
	_results.visible = false
	_hud_root.visible = true
	_flow_hud.visible = true
	_load_level(_district_id, _mission_idx, false, false)
	_touch.apply_settings()
	_touch.refresh_visibility(true, _force_touch_preview)
	get_viewport().gui_release_focus()


func _start_gameplay(dist_id: int, miss_idx: int, show_intro: bool) -> void:
	_in_gameplay = true
	_paused = false
	_intro.visible = false
	_menu.visible = false
	_pause.visible = false
	_hud_root.visible = true
	_flow_hud.visible = true
	_load_level(dist_id, miss_idx, show_intro, false)
	_touch.apply_settings()
	_touch.refresh_visibility(not show_intro, _force_touch_preview)
	if not show_intro:
		get_viewport().gui_release_focus()


func _start_multiplayer_session(dist_id: int, miss_idx: int, players: Array) -> void:
	var typed: Array[Dictionary] = []
	for p in players:
		if p is Dictionary:
			typed.append(p)
	_mp.setup_players(typed)
	_mp_active = true
	_start_mp_turn(dist_id, miss_idx)


func _start_mp_turn(dist_id: int, miss_idx: int) -> void:
	var cur := _mp.get_current_player()
	if cur.is_empty():
		return
	SaveManager.set_setting("selected_character", int(cur["char_id"]), false)
	_in_gameplay = true
	_paused = false
	_menu.visible = false
	_pause.visible = false
	_hud_root.visible = true
	_flow_hud.visible = true
	_load_level(dist_id, miss_idx, false, false)
	_mm.is_multiplayer = true
	_runner.set_idle_pose()
	_runner.active_run = false
	_touch.apply_settings()
	_touch.refresh_visibility(false, false)
	_mm.start_mp_turn_intro(str(cur["name"]), int(cur["char_id"]), _mp.current_index == 0)


func _load_level(dist_id: int, miss_idx: int, show_intro: bool, background_only: bool = false) -> void:
	_pending_ending_trigger = false
	_dialogue.hide_dialogue()
	_results.visible = false
	_cam.stop_scripted_camera()
	_flow_hud.tour_hint_text = ""
	_vfx.clear_all()
	_district_id = clampi(dist_id, 0, maxi(0, AssetDb.get_district_count() - 1))
	_level.load_district(_district_id, miss_idx)
	_mission_idx = _level.mission_index

	_runner.setup_level(_level.district_data, _mission_idx)
	_runner.set_character(int(SaveManager.get_setting("selected_character", 0)))

	_mm.configure(_level.district_data, _mission_idx, _runner)
	_runner.reset_score_and_flow()

	var m := _level.get_current_mission()
	var m_mode := int(m.get("mode", 0))
	var start_arr: Array = m.get("start", [_level.map_width / 2, _level.map_height / 2])
	var sx := int(start_arr[0])
	var sy := int(start_arr[1])
	var bot_start: Variant = m.get("bot_start", null)
	_runner.reset_runner(sx, sy, not background_only and not show_intro)
	_runner.player_controlled = not background_only
	_runner.idle_paused = false
	if not background_only and show_intro:
		if m_mode in [MissionManager.Mode.SPRINT, MissionManager.Mode.WARMUP_1, MissionManager.Mode.WARMUP_2] and bot_start is Array and (bot_start as Array).size() >= 2:
			var face_r := 1 if sx < int((bot_start as Array)[0]) else 0
			_runner.set_idle_pose(face_r)
		else:
			_runner.set_idle_pose()

	var has_rival := (m_mode == MissionManager.Mode.SPRINT) and not _mp_active
	_rival_active = has_rival and not background_only
	_rival_runner.visible = _rival_active
	_rival_runner.idle_paused = false
	if _rival_active:
		_rival_runner.setup_level(_level.district_data, _mission_idx)
		_rival_runner.set_character(int(_level.district_data.get("theme_id", 2)))
		var bs: Array = bot_start if (bot_start is Array and (bot_start as Array).size() >= 2) else start_arr
		_rival_runner.reset_runner(int(bs[0]), int(bs[1]), not show_intro)

	# Exact GameEngine.aj(): show district mentor NPC (Spike in D0/D1, Trix in D2, etc.) on non-Sprint missions!
	var mentor_start: Variant = m.get("bot_start", null)
	if not background_only and m_mode != MissionManager.Mode.SPRINT and mentor_start is Array and (mentor_start as Array).size() >= 2:
		var mbs: Array = mentor_start
		_mentor.character_id = int(_level.district_data.get("theme_id", 2))
		_mentor.position = Vector2((float(mbs[0]) * 1024.0 + 512.0) * 32.0 / 1024.0, (float(mbs[1]) * 1024.0 + 1024.0) * 32.0 / 1024.0)
		_mentor.facing_right = (sx >= int(mbs[0]))
		_mentor.visible = true
		_mentor.active = true
	else:
		_mentor.visible = false
		_mentor.active = false

	_ghost_rec.start_recording()
	_ghost_skel.visible = false

	_cam.set_world_bounds(_level.get_world_pixel_size())
	_cam.snap_to(_runner.get_camera_focus_pos() + Vector2(60.0, -12.0))
	_sky.set_context(_district_id, _level.map_height, _cam.get_screen_center_position())
	_flow_hud.clear_popups()
	_flow_hud.update_hud(_runner.score, _mm.mode, _mm.elapsed_ms, _mm.time_limit_ms, _runner.collected_flags, _runner.flow_value, _runner.flow_shake)

	if not background_only:
		if _capture_out.is_empty():
			if show_intro or _mp_active:
				AudioManager.play_menu_music()
			else:
				AudioManager.play_level_music(_district_id, m_mode, true)
		_mm.start_mission(show_intro)
		_touch.refresh_visibility(_in_gameplay and not _paused and not show_intro and not _mp_active, _force_touch_preview)


func _tile_to_world_center(tile_arr: Array) -> Vector2:
	return Vector2(float(tile_arr[0]) * 32.0 + 16.0, float(tile_arr[1]) * 32.0 + 16.0)


func _on_dialogue_page_changed(page_idx: int, is_outro: bool) -> void:
	if is_outro:
		return
	var flags: Array = _mm.mission_data.get("flags", [])
	var start_focus := _runner.get_camera_focus_pos() + Vector2(60.0, -12.0)
	if _mm.mode in [MissionManager.Mode.WARMUP_1, MissionManager.Mode.WARMUP_2]:
		# Exact GameEngine.aa(): page 1 pans smoothly across the map to Flag 0!
		if page_idx == 1 and not flags.is_empty() and flags[0] is Array:
			_cam.start_pan_to(_tile_to_world_center(flags[0]), 3.0)
		else:
			_cam.start_pan_to(start_focus, 3.6)


func _on_course_tour_requested() -> void:
	var waypoints: Array[Vector2] = []
	waypoints.append(_runner.get_camera_focus_pos() + Vector2(60.0, -12.0))
	var flags: Array = _mm.mission_data.get("flags", [])
	for fl in flags:
		if fl is Array and (fl as Array).size() >= 2:
			waypoints.append(_tile_to_world_center(fl))
	var goal_v: Variant = _mm.mission_data.get("goal", null)
	if goal_v is Array and (goal_v as Array).size() >= 2:
		waypoints.append(_tile_to_world_center(goal_v))
	if waypoints.size() < 2:
		_finish_course_tour()
		return
	_cam.start_course_tour(waypoints)
	_flow_hud.tour_hint_text = LocaleManager.tr_extra("tour_hint", "Course preview — Enter / Space / click to start")
	_runner.active_run = false
	if _rival_active:
		_rival_runner.active_run = false
	_touch.refresh_visibility(false, false)


func _finish_course_tour() -> void:
	_cam.stop_scripted_camera()
	_flow_hud.tour_hint_text = ""
	_cam.snap_to(_runner.get_camera_focus_pos() + Vector2(60.0, -12.0))
	_mm.finish_course_tour()
	_runner.begin_run()
	if _rival_active:
		_rival_runner.begin_run()
	_touch.refresh_visibility(_in_gameplay and not _paused, _force_touch_preview)
	if _capture_out.is_empty():
		AudioManager.play_level_music(_district_id, _mm.mode, true)
	get_viewport().gui_release_focus()


func _on_dialogue_finished(is_outro: bool) -> void:
	if not is_outro:
		_cam.stop_scripted_camera()
	_mm.on_dialogue_finished(is_outro)
	if not is_outro and _mm.phase == MissionManager.Phase.RUNNING:
		_runner.begin_run()
		if _rival_active:
			_rival_runner.begin_run()
		_touch.refresh_visibility(_in_gameplay and not _paused, _force_touch_preview)
		if _capture_out.is_empty():
			AudioManager.play_level_music(_district_id, _mm.mode, true)
		get_viewport().gui_release_focus()


func _on_results_next() -> void:
	if _mp_active:
		if _mp.advance_turn():
			_start_mp_turn(_district_id, _mission_idx)
		else:
			_mp_active = false
			_in_gameplay = false
			_hud_root.visible = false
			_flow_hud.visible = false
			_cam.stop_scripted_camera()
			_flow_hud.tour_hint_text = ""
			_arrow.set_target(null, _cam)
			_touch.refresh_visibility(false, false)
			_menu.show_mp_results(_mp.compute_tab_tables())
			if _capture_out.is_empty():
				AudioManager.play_menu_music()
		return
	if _pending_ending_trigger:
		_start_ending_cutscene()
		return
	var mcount: int = (_level.district_data.get("missions", []) as Array).size()
	if _mission_idx + 1 < mcount:
		_start_gameplay(_district_id, _mission_idx + 1, true)
	elif _district_id + 1 < AssetDb.get_district_count() and (SaveManager.is_district_unlocked(_district_id + 1) or bool(SaveManager.get_setting("unlock_all", false))):
		_start_gameplay(_district_id + 1, 0, true)
	else:
		_return_to_mission_select()


func request_pause_toggle() -> bool:
	## Strictly isolated from Dialogues, Results, Menus, Ending, and Intro.
	if not _in_gameplay or _ending_active or _dialogue.visible or _results.visible or _menu.visible or _intro.visible:
		return false
	_set_paused(not _paused)
	return true


func _set_paused(p: bool) -> void:
	_paused = p
	_pause.visible = p
	_runner.idle_paused = p
	_rival_runner.idle_paused = p
	_runner.active_run = not p and _mm.phase == MissionManager.Phase.RUNNING
	if _rival_active:
		_rival_runner.active_run = _runner.active_run
	AudioManager.set_ducked(p)
	_touch.refresh_visibility(_in_gameplay and not p and not _dialogue.visible and not _results.visible, _force_touch_preview)
	if not p:
		get_viewport().gui_release_focus()


func _physics_process(delta: float) -> void:
	if not _in_gameplay or _paused:
		return

	if _mm.phase == MissionManager.Phase.RUNNING:
		_runner.player_controlled = true
		_runner.active_run = true
		if _rival_active:
			_rival_runner.active_run = true
		_mm.tick_running(delta)
		_ghost_rec.record_step(delta, _runner)
		if bool(SaveManager.get_setting("ghost_enabled", true)):
			_ghost_rec.apply_to_skeleton(_ghost_skel, _district_id, _mission_idx, float(_mm.elapsed_ms) / 1000.0)
	else:
		_runner.player_controlled = false
		_runner.active_run = false
		if _rival_active:
			_rival_runner.active_run = false


func _process(_delta: float) -> void:
	if _ending_active:
		_sky.set_context(11, _level.map_height, _cam.get_screen_center_position())
	elif not _in_gameplay:
		var pan_x := 640.0 + sin(float(Time.get_ticks_msec()) * 0.00018) * 320.0
		_cam.target_pos = _cam._clamp_target(Vector2(pan_x, 260.0))
		_sky.set_context(_district_id, _level.map_height, _cam.get_screen_center_position())
	elif not _paused:
		if _mm.phase == MissionManager.Phase.RUNNING:
			var cpos := _runner.get_camera_focus_pos()
			var lookahead := Vector2(
				float(_runner.facing_dir) * 48.0 + clampf(_runner.velocity.x * 0.14, -40.0, 40.0),
				clampf(_runner.velocity.y * 0.06, -24.0, 24.0)
			)
			_cam.target_pos = _cam._clamp_target(cpos + lookahead)
			_arrow.set_target(_mm.get_active_target_world_pos(cpos), _cam)
		else:
			_arrow.set_target(null, _cam)
		_sky.set_context(_district_id, _level.map_height, _cam.get_screen_center_position())
		_flow_hud.active_cont_score = _runner.get_active_continuous_score()
		_flow_hud.update_hud(_runner.score, _mm.mode, _mm.elapsed_ms, _mm.time_limit_ms, _runner.collected_flags, _runner.flow_value, _runner.flow_shake)

	if _capture_frames >= 0:
		_capture_frames -= 1
		if _capture_frames == 0:
			var img := get_viewport().get_texture().get_image()
			if img != null:
				img.save_png(_capture_out)
				print("[CAPTURE] Saved %s (%dx%d)" % [_capture_out, img.get_width(), img.get_height()])
			else:
				push_error("[CAPTURE] Viewport image was null")
			get_tree().quit(0)


func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_GO_BACK_REQUEST:
		return
	if _ending_active and _ending_overlay != null:
		_ending_overlay.finish()
		return
	if _intro != null and _intro.visible:
		_intro.skip()
		return
	if _menu != null and _menu.visible:
		if _menu.mp_edit_idx >= 0:
			_menu._close_mp_name_editor(false)
		elif _menu.current_screen == "options" and _menu.options_overlay_mode:
			_menu.visible = false
			_menu.options_overlay_mode = false
			_menu.close_options_only.emit()
		elif _menu.current_screen in ["character", "districts", "missions", "multiplayer", "mp_results"]:
			_menu._back_current_primary()
		elif _menu.current_screen != "main":
			_menu.open_screen("main")
		return
	if _in_gameplay and _results.visible:
		if _results.is_unlock_modal_visible():
			_results.dismiss_unlock_modal()
			return
		_return_to_mission_select()
		return
	if _in_gameplay and not _dialogue.visible and not _results.visible:
		request_pause_toggle()


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_fullscreen"):
		var mode := DisplayServer.window_get_mode()
		DisplayServer.window_set_mode(
			DisplayServer.WINDOW_MODE_WINDOWED if mode == DisplayServer.WINDOW_MODE_FULLSCREEN
			else DisplayServer.WINDOW_MODE_FULLSCREEN
		)
		return

	if event.is_action_pressed("pause"):
		request_pause_toggle()
		return

	if not _in_gameplay or _paused or _dialogue.visible:
		return

	if _mm.phase == MissionManager.Phase.COURSE_TOUR:
		var skip_tour := false
		if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
			if (event as InputEventKey).physical_keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
				skip_tour = true
		elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and event.device != InputEvent.DEVICE_ID_EMULATION:
			skip_tour = true
		elif event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
			skip_tour = true
		if skip_tour:
			_finish_course_tour()
			get_viewport().set_input_as_handled()
		return

	if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		match (event as InputEventKey).physical_keycode:
			KEY_R:
				_restart_current_level()
			KEY_Z:
				SaveManager.set_setting("camera_zoom", _cam.cycle_zoom_preset())
			KEY_T:
				var cur := TOD_ORDER.find(_sky.time_of_day)
				var nxt: String = TOD_ORDER[(cur + 1) % TOD_ORDER.size()]
				_sky.time_of_day = nxt
				SaveManager.set_setting("time_of_day", nxt)
			KEY_F3:
				_level.show_collision_debug = not _level.show_collision_debug
				_flow_hud.show_debug_fps = _level.show_collision_debug
				_level.queue_redraw()


func _on_trick_performed(move_id: int, points: int, flow_val: int) -> void:
	_flow_hud.push_score_popup(points)
	var tier := 1 + mini(5, flow_val >> 10)
	var pos := _runner.get_interpolated_pos()
	_vfx.spawn_trick_sparks(pos, tier, 10)
	if move_id in [35, 38, 41]:
		_vfx.spawn_dust(pos, 7, float(_runner.facing_dir))


func _on_flow_changed(flow_val: int, _mult_idx: int) -> void:
	_flow_hud.update_flow(flow_val, _runner.flow_shake)


func _on_flow_lost(_old_flow: int, _new_flow: int) -> void:
	_vfx.spawn_flow_burst(_runner.get_interpolated_pos())


func _on_flag_collected(idx: int) -> void:
	_mm.on_flag_collected(idx)
	_vfx.spawn_trick_sparks(_runner.get_interpolated_pos(), 4, 16)


func _on_flags_updated(collected: PackedInt32Array, active_idx: int) -> void:
	_level.collected_flags = collected.duplicate()
	_level.active_flag_index = active_idx
	_level.queue_redraw()


func _on_goal_reached() -> void:
	if _mm.mode in [MissionManager.Mode.WARMUP_1, MissionManager.Mode.WARMUP_2]:
		_runner.active_run = false
		if _runner.anim.c_i != 229:
			_runner.set_idle_pose(1 if (_mentor.visible and _runner.position.x < _mentor.position.x) else 0)
	_mm.on_goal_reached()


func _on_mission_finished(result: Dictionary) -> void:
	_runner.active_run = false
	_flow_hud.active_cont_score = 0
	if _rival_active:
		_rival_runner.active_run = false
	_touch.refresh_visibility(false, false)
	_ghost_rec.finish_recording(_district_id, _mission_idx, bool(result.get("won", false)))
	if _mp_active:
		var cur := _mp.get_current_player()
		var sc := int(result.get("score", 0))
		var tm := int(result.get("time_ms", 0))
		var dq := not bool(result.get("won", false))
		_mp.record_turn_result(sc, tm, dq)
		_results.show_mp_turn_result(str(cur.get("name", "")), sc, tm, dq, _mp.current_index + 1 < _mp.players.size())
	else:
		_pending_ending_trigger = bool(result.get("trigger_ending", false))
		_results.show_result(result)


func _on_locale_changed(_code: String) -> void:
	pass


func _on_setting_changed(key: String, value: Variant) -> void:
	if key == "camera_zoom":
		_cam.set_zoom_preset(str(value))
	elif key == "time_of_day":
		_sky.time_of_day = str(value)
	elif key in ["touch_mode", "btn_scale_pct", "btn_opacity_pct", "swipe_threshold_dp"]:
		_touch.apply_settings()
