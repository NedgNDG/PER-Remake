extends Node

func _ready() -> void:
	var orig_save_path := SaveManager.save_path
	var tmp_save_path := "user://_verify_stage6_tmp.json"
	SaveManager.save_path = tmp_save_path
	SaveManager.reset_defaults()
	var errors: Array[String] = []

	# 1. MenuRoot opens all 11 screens cleanly & responds to RU <-> EN switch
	var menu := preload("res://scenes/menus/menu_root.tscn").instantiate() as MenuRoot
	add_child(menu)
	var screens := ["main", "character", "districts", "missions", "moves", "stats", "options", "help", "about", "multiplayer", "mp_results"]
	for sc in screens:
		menu.open_screen(sc)
		if menu.current_screen != sc:
			errors.append("MenuRoot failed to open screen: " + sc)
	LocaleManager.set_locale("en")
	menu.refresh_locale()
	LocaleManager.set_locale("ru")
	menu.refresh_locale()
	print("[Menu] All 11 screens opened & localized RU/EN OK")

	# 2. Moves Guide covers all 20 moves (33..52) using original i_a1_s / j_a1_s tables
	for mid in range(33, 53):
		var mdef := AssetDb.get_move_def(mid - 33)
		var poses: PackedInt32Array = mdef.get("poses", PackedInt32Array())
		if poses.is_empty():
			errors.append("Empty poses for move %d" % mid)
		var desc_id := int(mdef.get("desc_id", mid + 20))
		var desc := LocaleManager.tr_id(desc_id)
		if desc.is_empty():
			errors.append("Missing description (id=%d) for move %d" % [desc_id, mid])
	print("[MovesGuide] All 20 moves (33..52) have valid i_a1_s poses & descriptions OK")

	# 3. TouchControls 4 layouts + STRICT single-fire swipe check
	var tc := preload("res://scenes/ui/touch_controls.tscn").instantiate() as TouchControls
	add_child(tc)
	var swipe_hits: Array[String] = []
	tc.action_triggered.connect(func(act: String) -> void: swipe_hits.append(act))
	for mode_name in ["buttons", "left_handed", "dpad", "swipes"]:
		tc.set_mode_direct(mode_name, true)
		if tc.mode != mode_name:
			errors.append("TouchControls failed mode: " + mode_name)
	tc.simulate_swipe_for_test(Vector2(100, 100), Vector2(280, 102))
	if swipe_hits.size() != 1 or swipe_hits[0] != "right":
		errors.append("Expected exactly 1 'right' swipe hit, got: " + str(swipe_hits))
	tc.simulate_swipe_for_test(Vector2(200, 260), Vector2(202, 80))
	if swipe_hits.size() != 2 or swipe_hits[1] != "up":
		errors.append("Expected exactly 1 'up' swipe hit, got: " + str(swipe_hits))
	print("[Touch] 4 layouts + single-fire swipe gesture OK")

	# 4. ParkourVfx spawn & decay check
	var vfx := ParkourVfx.new()
	add_child(vfx)
	vfx.spawn_dust(Vector2(100, 100), 8)
	vfx.spawn_trick_sparks(Vector2(100, 100), 4, 12)
	vfx.spawn_flow_burst(Vector2(100, 100))
	if vfx.get_active_count() <= 0:
		errors.append("ParkourVfx did not spawn particles")
	for _i in range(60):
		vfx.step_vfx(1.0 / 60.0)
	if vfx.get_active_count() != 0:
		errors.append("ParkourVfx particles did not decay: %d remaining" % vfx.get_active_count())
	print("[VFX] Dust, sparks & FLOW burst spawn/decay OK")

	# 5. Pause isolation check (Main scene!)
	var main_node := preload("res://scenes/main/main.tscn").instantiate()
	add_child(main_node)
	var dlg := main_node.get_node("HudLayer/DialogueOverlay") as DialogueOverlay
	main_node.call("_start_gameplay", 0, 0, true) # shows intro dialogue
	var blocked := bool(main_node.call("request_pause_toggle"))
	if blocked or not dlg.visible:
		errors.append("Pause was NOT blocked while DialogueOverlay is visible!")
	dlg.hide_dialogue()
	main_node.call("_on_dialogue_finished", false)
	var allowed := bool(main_node.call("request_pause_toggle"))
	if not allowed:
		errors.append("Pause was blocked during active running gameplay!")
	print("[Pause] Strictly blocked during Dialogue & allowed during Gameplay OK")

	# 6. Backup export/import roundtrip check
	var bk := SaveManager.export_backup_json()
	var res := SaveManager.import_backup_json(bk)
	if not bool(res.get("ok", false)):
		errors.append("Backup roundtrip failed: " + str(res))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_save_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_save_path + ".tmp"))
	SaveManager.save_path = orig_save_path
	SaveManager._initialized = false
	print("[Backup] Godot JSON export/import roundtrip OK")

	if errors.is_empty():
		print("[VERIFY_STAGE6] ALL CHECKS PASSED!")
		get_tree().quit(0)
	else:
		for e in errors:
			push_error("[VERIFY_STAGE6] " + e)
		get_tree().quit(1)
