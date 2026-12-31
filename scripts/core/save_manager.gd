extends Node

signal settings_changed(key: String, value: Variant)

const DEFAULT_SAVE_PATH := "user://saves.json"
const GODOT_BACKUP_FORMAT := "playman_godot_backup_v1"
const ANDROID_BACKUP_FORMAT := "playman_android_backup_v1"
const RECORD_COUNT := 120

var save_path: String = DEFAULT_SAVE_PATH
var settings: Dictionary = {}
var records: Array[Dictionary] = []
var _initialized: bool = false


func _ready() -> void:
	reset_defaults()
	if not load_saves():
		_try_import_legacy_user_saves()
	apply_runtime_settings()
	_initialized = true


func _notification(what: int) -> void:
	if not _initialized or save_path != DEFAULT_SAVE_PATH:
		return
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		save()


func _exit_tree() -> void:
	if _initialized and save_path == DEFAULT_SAVE_PATH:
		save()


func reset_defaults() -> void:
	settings = {
		"language": "ru",
		"sound_enabled": true,
		"music_volume": 0.85,
		"sfx_volume": 0.90,
		"vibration": true,
		"fps_limit": 0, # 0 = unlimited / vsync
		"camera_zoom": "normal", # close / normal / wide
		"time_of_day": "auto", # auto / day / sunset / night
		"touch_mode": "buttons", # buttons / left_handed / dpad / swipes
		"btn_scale_pct": 100,
		"btn_opacity_pct": 75,
		"swipe_threshold_dp": 26,
		"ghost_enabled": true,
		"show_intro": true,
		"unlock_all": false,
		"ending_seen": false,
		"selected_character": 0,
		"mp_player_count": 2,
		"mp_players": [],
	}
	records.resize(RECORD_COUNT)
	for i in range(RECORD_COUNT):
		records[i] = {"name": "", "flags": 0, "value": 0}


func get_setting(key: String, fallback: Variant = null) -> Variant:
	return settings.get(key, fallback)


func set_setting(key: String, value: Variant, auto_save: bool = true) -> void:
	settings[key] = value
	apply_single_setting(key, value)
	settings_changed.emit(key, value)
	if auto_save:
		save()


func apply_runtime_settings() -> void:
	for k in settings.keys():
		apply_single_setting(str(k), settings[k])


func apply_single_setting(key: String, value: Variant) -> void:
	match key:
		"language":
			if LocaleManager != null:
				LocaleManager.set_locale(str(value))
		"sound_enabled":
			if AudioManager != null:
				AudioManager.set_muted(not bool(value))
		"music_volume":
			if AudioManager != null:
				AudioManager.set_music_volume(float(value))
		"sfx_volume":
			if AudioManager != null:
				AudioManager.set_sfx_volume(float(value))
		"fps_limit":
			var lim := int(value)
			Engine.max_fps = maxf(0.0, float(lim)) as int


func _parse_save_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var raw_txt := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(raw_txt)
	if not (parsed is Dictionary):
		return false
	var root: Dictionary = parsed
	var loaded_settings: Variant = root.get("settings", {})
	if loaded_settings is Dictionary:
		for k in (loaded_settings as Dictionary).keys():
			settings[str(k)] = (loaded_settings as Dictionary)[k]
	var loaded_records: Variant = root.get("records", [])
	if loaded_records is Array:
		var arr: Array = loaded_records
		for i in range(mini(arr.size(), RECORD_COUNT)):
			var item: Variant = arr[i]
			if item is Dictionary:
				records[i] = {
					"name": str(item.get("name", "")),
					"flags": int(item.get("flags", 0)),
					"value": int(item.get("value", 0)),
				}
	return true


func load_saves() -> bool:
	if _parse_save_file(save_path):
		return true
	# Crash-recovery fallback if an atomic .tmp write was interrupted
	if _parse_save_file(save_path + ".tmp"):
		save()
		return true
	return false


func _try_import_legacy_user_saves() -> void:
	if save_path != DEFAULT_SAVE_PATH:
		return
	var cur_dir := ProjectSettings.globalize_path("user://").rstrip("/\\")
	var legacy_path := cur_dir.get_base_dir().path_join("Playman Extreme Running/saves.json")
	if not FileAccess.file_exists(legacy_path):
		return
	if _parse_save_file(legacy_path) and get_completed_missions_count() > 0:
		save()


func save() -> bool:
	var payload := {
		"format": GODOT_BACKUP_FORMAT,
		"saved_at": int(Time.get_unix_time_from_system()),
		"settings": settings,
		"records": records,
	}
	var json_text := JSON.stringify(payload, "  ")
	var abs_dst := ProjectSettings.globalize_path(save_path)
	var parent_dir := abs_dst.get_base_dir()
	if not parent_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(parent_dir)

	var tmp_path := save_path + ".tmp"
	var abs_tmp := ProjectSettings.globalize_path(tmp_path)
	var f := FileAccess.open(tmp_path, FileAccess.WRITE)
	if f != null:
		f.store_string(json_text)
		f.flush()
		f.close()
		if DirAccess.rename_absolute(abs_tmp, abs_dst) == OK:
			return true
		# Windows fallback if destination is temporarily held or rename refuses overwrite
		var f_direct := FileAccess.open(save_path, FileAccess.WRITE)
		if f_direct != null:
			f_direct.store_string(json_text)
			f_direct.flush()
			f_direct.close()
			DirAccess.remove_absolute(abs_tmp)
			return true
		DirAccess.remove_absolute(abs_tmp)

	var f2 := FileAccess.open(save_path, FileAccess.WRITE)
	if f2 == null:
		push_error("SaveManager: cannot write " + save_path)
		return false
	f2.store_string(json_text)
	f2.flush()
	f2.close()
	return true


func get_record(index: int) -> Dictionary:
	if index < 0 or index >= records.size():
		return {"name": "", "flags": 0, "value": 0}
	return records[index]


func set_record(index: int, player_name: String, flags: int, value: int) -> void:
	if index < 0 or index >= records.size():
		return
	records[index] = {"name": player_name, "flags": flags, "value": value}


func get_completed_missions_count() -> int:
	var done := 0
	for d in range(12):
		for m in range(5):
			var rec: Dictionary = records[(d * 5 + m) * 2]
			if int(rec["flags"]) != 0:
				done += 1
	return done


func are_all_missions_completed() -> bool:
	var total := 0
	if not AssetDb.districts_summary.is_empty():
		for d in range(AssetDb.districts_summary.size()):
			var mc := int(AssetDb.districts_summary[d].get("mission_count", 0))
			for m in range(mc):
				total += 1
				var rec: Dictionary = records[(d * 5 + m) * 2]
				if int(rec["flags"]) == 0:
					return false
		return total > 0
	return get_completed_missions_count() >= 45


func is_district_unlocked(dist_id: int) -> bool:
	if dist_id < 0 or dist_id >= AssetDb.districts_summary.size():
		return false
	var need := int(AssetDb.districts_summary[dist_id].get("unlock_missions", 0))
	return get_completed_missions_count() >= need


func export_backup_json() -> String:
	var payload := {
		"format": GODOT_BACKUP_FORMAT,
		"exported_at": int(Time.get_unix_time_from_system()),
		"settings": settings,
		"records": records,
	}
	return JSON.stringify(payload, "  ")


func import_backup_json(json_text: String) -> Dictionary:
	if json_text.strip_edges().is_empty():
		return {"ok": false, "imported_format": "", "records_imported": 0, "error": "Empty backup JSON"}
	var parsed: Variant = JSON.parse_string(json_text)
	if not (parsed is Dictionary):
		return {"ok": false, "imported_format": "", "records_imported": 0, "error": "Invalid JSON syntax"}

	var root: Dictionary = parsed
	var fmt := str(root.get("format", ""))

	if fmt == GODOT_BACKUP_FORMAT:
		var s: Dictionary = root.get("settings", {})
		for k in s.keys():
			settings[str(k)] = s[k]
		var recs: Array = root.get("records", [])
		var count := 0
		for i in range(mini(recs.size(), RECORD_COUNT)):
			if recs[i] is Dictionary:
				records[i] = {
					"name": str(recs[i].get("name", "")),
					"flags": int(recs[i].get("flags", 0)),
					"value": int(recs[i].get("value", 0)),
				}
				count += 1
		apply_runtime_settings()
		save()
		return {"ok": true, "imported_format": fmt, "records_imported": count, "error": ""}

	if fmt == ANDROID_BACKUP_FORMAT:
		return _import_android_backup(root)

	return {"ok": false, "imported_format": fmt, "records_imported": 0, "error": "Unsupported backup format: " + fmt}


func _import_android_backup(root: Dictionary) -> Dictionary:
	var stores: Dictionary = root.get("stores", {})
	var recs_imported := 0

	# Decode Java DataInputStream "accession" store: 120 x (writeUTF + int32 b + int32 a_i)
	if stores.has("accession") and stores["accession"] is Array:
		var arr: Array = stores["accession"]
		if not arr.is_empty() and arr[0] is String:
			var raw: PackedByteArray = Marshalls.base64_to_raw(str(arr[0]))
			var parsed_recs := decode_java_accession(raw)
			if parsed_recs.is_empty():
				return {"ok": false, "imported_format": ANDROID_BACKUP_FORMAT, "records_imported": 0, "error": "Failed to decode Android accession store"}
			for i in range(mini(parsed_recs.size(), RECORD_COUNT)):
				records[i] = parsed_recs[i]
				recs_imported += 1

	# Decode "ropt" store (sound = byte[0], vibra = byte[1])
	if stores.has("ropt") and stores["ropt"] is Array:
		var ropt_arr: Array = stores["ropt"]
		if not ropt_arr.is_empty() and ropt_arr[0] is String:
			var ropt_raw: PackedByteArray = Marshalls.base64_to_raw(str(ropt_arr[0]))
			if ropt_raw.size() >= 1:
				settings["sound_enabled"] = ropt_raw[0] != 0
			if ropt_raw.size() >= 2:
				settings["vibration"] = ropt_raw[1] != 0

	# Import Android settings
	var s: Dictionary = root.get("settings", {})
	if s.has("language"):
		settings["language"] = "en" if str(s["language"]).to_lower() == "en" else "ru"
	if s.has("control_mode"):
		var cm := str(s["control_mode"]).to_lower()
		settings["touch_mode"] = "swipes" if cm == "swipes" else "buttons"
	if s.has("camera_zoom"):
		var cz := str(s["camera_zoom"]).to_lower()
		if cz in ["close", "normal", "wide"]:
			settings["camera_zoom"] = cz
	if s.has("haptic_enabled"):
		settings["vibration"] = bool(s["haptic_enabled"])
	if s.has("btn_scale_pct"):
		settings["btn_scale_pct"] = clampi(int(s["btn_scale_pct"]), 75, 135)
	if s.has("btn_opacity_pct"):
		settings["btn_opacity_pct"] = clampi(int(s["btn_opacity_pct"]), 20, 100)
	if s.has("swipe_threshold_dp"):
		settings["swipe_threshold_dp"] = clampi(int(s["swipe_threshold_dp"]), 16, 44)

	apply_runtime_settings()
	save()
	return {"ok": true, "imported_format": ANDROID_BACKUP_FORMAT, "records_imported": recs_imported, "error": ""}


static func decode_java_accession(raw: PackedByteArray) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var pos := 0
	var length := raw.size()
	for _i in range(RECORD_COUNT):
		if pos + 2 > length:
			return []
		var utf_len := (int(raw[pos]) << 8) | int(raw[pos + 1])
		pos += 2
		if pos + utf_len + 8 > length:
			return []
		var name_bytes := raw.slice(pos, pos + utf_len)
		var pname := name_bytes.get_string_from_utf8()
		pos += utf_len
		var flags := _read_i32_be(raw, pos)
		pos += 4
		var val := _read_i32_be(raw, pos)
		pos += 4
		out.append({"name": pname, "flags": flags, "value": val})
	return out


static func _read_i32_be(buf: PackedByteArray, off: int) -> int:
	var u := (int(buf[off]) << 24) | (int(buf[off + 1]) << 16) | (int(buf[off + 2]) << 8) | int(buf[off + 3])
	if u >= 0x80000000:
		u -= 0x100000000
	return u
