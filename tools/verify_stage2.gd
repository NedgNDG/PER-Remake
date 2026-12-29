extends Node

## Automated Stage 2 verification scene script.
## Instanced or run via Godot headless to verify all autoloads, audio, locales,
## Android JSON backup import, and KSceneRenderer traversal across all 12 districts.

func _ready() -> void:
	var errors: Array[String] = []

	# 1. AssetDb checks
	if not AssetDb.is_ready:
		errors.append("AssetDb not ready")
	if AssetDb.slot_count != 1080:
		errors.append("Expected 1080 slots, got %d" % AssetDb.slot_count)
	if AssetDb.sprite_id_count != 314:
		errors.append("Expected 314 sprite IDs, got %d" % AssetDb.sprite_id_count)
	if AssetDb.get_district_count() != 12:
		errors.append("Expected 12 districts, got %d" % AssetDb.get_district_count())
	if AssetDb.m_a1_i.size() != 20:
		errors.append("Expected M_a1_i size 20, got %d" % AssetDb.m_a1_i.size())

	# 2. LocaleManager checks
	var locs := LocaleManager.get_available_locales()
	if locs.size() < 2:
		errors.append("Expected at least 2 locales, got %d" % locs.size())
	LocaleManager.set_locale("ru")
	var ru_name := LocaleManager.tr_id(94)
	LocaleManager.set_locale("en")
	var en_name := LocaleManager.tr_id(94)
	if ru_name.is_empty() or en_name.is_empty() or ru_name == en_name:
		errors.append("Locale switching failed: RU='%s' EN='%s'" % [ru_name, en_name])
	var bb := LocaleManager.to_bbcode("[color=orange]FLOW[/color]")
	if not bb.contains("#ff7f27"):
		errors.append("BBCode conversion failed: " + bb)
	LocaleManager.set_locale("ru")

	# 3. AudioManager checks (all 17 OGGs load & loop flags correct)
	for tid in range(17):
		var st := AudioManager.get_track_stream(tid)
		if st == null:
			errors.append("Audio track %02d failed to load" % tid)
		else:
			var want_loop := not (tid in [1, 2, 3])
			if AudioManager.is_track_looping(tid) != want_loop:
				errors.append("Track %02d loop mismatch" % tid)

	# 4. SaveManager roundtrip + Android backup v1 import check
	var old_path := SaveManager.save_path
	SaveManager.save_path = "user://_stage2_test_saves.json"
	SaveManager.reset_defaults()
	SaveManager.set_setting("camera_zoom", "wide", false)
	SaveManager.set_record(0, "TestRunner", 1, 12345)
	if not SaveManager.save():
		errors.append("SaveManager.save() failed")
	SaveManager.reset_defaults()
	if not SaveManager.load_saves():
		errors.append("SaveManager.load_saves() failed")
	if SaveManager.get_setting("camera_zoom") != "wide" or int(SaveManager.get_record(0)["value"]) != 12345:
		errors.append("SaveManager roundtrip mismatch")

	# Build a valid Java DataInputStream "accession" blob (120 records)
	var acc := PackedByteArray()
	for idx in range(120):
		var nm := "PlayerRU" if idx == 0 else ""
		var nb := nm.to_utf8_buffer()
		acc.append((nb.size() >> 8) & 0xFF)
		acc.append(nb.size() & 0xFF)
		acc.append_array(nb)
		var fl := 1 if idx == 0 else 0
		var vl := 4242 if idx == 0 else 0
		for sh in [24, 16, 8, 0]:
			acc.append((fl >> sh) & 0xFF)
		for sh in [24, 16, 8, 0]:
			acc.append((vl >> sh) & 0xFF)

	var android_backup := {
		"format": "playman_android_backup_v1",
		"settings": {
			"language": "en",
			"control_mode": "swipes",
			"camera_zoom": "close",
			"haptic_enabled": false,
			"btn_scale_pct": 115,
			"btn_opacity_pct": 55,
			"swipe_threshold_dp": 22,
		},
		"stores": {
			"accession": [Marshalls.raw_to_base64(acc)],
			"ropt": [Marshalls.raw_to_base64(PackedByteArray([1, 0]))],
		},
	}
	var res := SaveManager.import_backup_json(JSON.stringify(android_backup))
	if not bool(res.get("ok", false)) or int(res.get("records_imported", 0)) != 120:
		errors.append("Android backup import failed: " + str(res))
	elif SaveManager.get_record(0)["name"] != "PlayerRU" or int(SaveManager.get_record(0)["value"]) != 4242:
		errors.append("Android backup record 0 mismatch: " + str(SaveManager.get_record(0)))
	elif SaveManager.get_setting("touch_mode") != "swipes" or SaveManager.get_setting("camera_zoom") != "close":
		errors.append("Android backup settings mismatch")

	# Restore clean test state & delete temp file
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveManager.save_path))
	SaveManager.save_path = old_path
	SaveManager.reset_defaults()
	SaveManager.load_saves()
	SaveManager.apply_runtime_settings()

	# 5. KSceneRenderer traversal across all 12 districts
	for d in range(12):
		var dd := AssetDb.get_district(d)
		var root_id := int(dd.get("scene_root", -1))
		var frame := 4 if d in [0, 2, 3, 6] else (2 if d == 5 else 0)
		var st := KSceneRenderer.draw_object(null, root_id, frame, Vector2.ZERO, 1024, false, Rect2())
		var total := int(st["rects"]) + int(st["sprites"]) + int(st["tiled"])
		if total <= 0:
			errors.append("District %d scene_root=%d rendered 0 elements" % [d, root_id])
		else:
			print(
				"[KScene] D%02d (%s): rects=%d sprites=%d composites=%d tiled=%d" % [
					d, LocaleManager.tr_id(int(dd["name_string_id"])),
					int(st["rects"]), int(st["sprites"]), int(st["composites"]), int(st["tiled"]),
				]
			)

	if errors.is_empty():
		print("[VERIFY_STAGE2] ALL CHECKS PASSED!")
		get_tree().quit(0)
	else:
		for e in errors:
			push_error("[VERIFY_STAGE2] " + e)
		get_tree().quit(1)
