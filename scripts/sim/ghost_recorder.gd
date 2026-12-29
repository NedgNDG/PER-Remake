class_name GhostRecorder
extends RefCounted

## Records and replays best-run ghost trajectories from PlaymanSim.

const SAMPLE_INTERVAL := 1.0 / 30.0
const DEFAULT_GHOSTS_PATH := "user://ghosts.json"

var ghosts_path: String = DEFAULT_GHOSTS_PATH
var recording: bool = false
var _elapsed: float = 0.0
var _sample_accum: float = 0.0
var _current_frames: Array[Dictionary] = []
var _current_char_id: int = 0
var _best_by_key: Dictionary = {}


func start_recording() -> void:
	recording = true
	_elapsed = 0.0
	_sample_accum = 0.0
	_current_char_id = 0
	_current_frames.clear()


func record_step(delta: float, sim: PlaymanSim) -> void:
	if not recording or sim == null:
		return
	_current_char_id = sim.character_id
	_elapsed += delta
	_sample_accum += delta
	if _sample_accum >= SAMPLE_INTERVAL or _current_frames.is_empty():
		_sample_accum = 0.0
		var pose_a := int(AssetDb.h_a1_s[(sim.anim.f % maxi(1, sim.anim.e)) + sim.anim.g]) if (sim.anim.f >= 0 and sim.anim.g >= 0) else 0
		var pose_b := int(AssetDb.h_a1_s[(sim.anim.b_i % maxi(1, sim.anim.a_i)) + sim.anim.c_i]) if (sim.anim.a_i > 0 and sim.anim.c_i >= 0) else 0
		_current_frames.append({
			"t": snappedf(_elapsed, 0.001),
			"x": snappedf(sim.position.x, 0.1),
			"y": snappedf(sim.position.y, 0.1),
			"f": sim.ent.b_z,
			"a": pose_a,
			"b": pose_b,
			"w": snappedf(clampf(float(sim.anim.j) / 256.0, 0.0, 1.0), 0.01),
		})


func finish_recording(district_id: int, mission_idx: int, won: bool) -> bool:
	recording = false
	if not won or _current_frames.size() < 2:
		return false
	var key := "%d:%d" % [district_id, mission_idx]
	var prev: Dictionary = _best_by_key.get(key, {})
	if prev.is_empty() or _elapsed < float(prev.get("time_sec", INF)):
		_best_by_key[key] = {"time_sec": snappedf(_elapsed, 0.001), "char_id": _current_char_id, "frames": _current_frames.duplicate(true)}
		if not ghosts_path.is_empty():
			save_to_disk()
		return true
	return false


func load_from_disk() -> bool:
	if ghosts_path.is_empty() or not FileAccess.file_exists(ghosts_path):
		return false
	var f := FileAccess.open(ghosts_path, FileAccess.READ)
	if f == null:
		return false
	var raw_txt := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(raw_txt)
	if not (parsed is Dictionary):
		return false
	var root: Dictionary = parsed
	var data_v: Variant = root.get("ghosts", root)
	if not (data_v is Dictionary):
		return false
	_best_by_key.clear()
	for k in (data_v as Dictionary).keys():
		var entry: Variant = (data_v as Dictionary)[k]
		if entry is Dictionary and (entry as Dictionary).get("frames", []) is Array:
			_best_by_key[str(k)] = {
				"time_sec": float((entry as Dictionary).get("time_sec", 0.0)),
				"char_id": int((entry as Dictionary).get("char_id", 0)),
				"frames": (entry as Dictionary).get("frames", []),
			}
	return true


func save_to_disk() -> bool:
	if ghosts_path.is_empty():
		return false
	var payload := {"format": "playman_ghosts_v1", "ghosts": _best_by_key}
	var json_text := JSON.stringify(payload)
	var abs_dst := ProjectSettings.globalize_path(ghosts_path)
	var parent_dir := abs_dst.get_base_dir()
	if not parent_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(parent_dir)
	var tmp_path := ghosts_path + ".tmp"
	var abs_tmp := ProjectSettings.globalize_path(tmp_path)
	var f := FileAccess.open(tmp_path, FileAccess.WRITE)
	if f != null:
		f.store_string(json_text)
		f.flush()
		f.close()
		if DirAccess.rename_absolute(abs_tmp, abs_dst) == OK:
			return true
		DirAccess.remove_absolute(abs_tmp)
	var f2 := FileAccess.open(ghosts_path, FileAccess.WRITE)
	if f2 == null:
		return false
	f2.store_string(json_text)
	f2.flush()
	f2.close()
	return true


func has_ghost(district_id: int, mission_idx: int) -> bool:
	return _best_by_key.has("%d:%d" % [district_id, mission_idx])


func apply_to_skeleton(skel: RunnerSkeleton, district_id: int, mission_idx: int, time_sec: float) -> bool:
	if skel == null:
		return false
	var key := "%d:%d" % [district_id, mission_idx]
	if not _best_by_key.has(key):
		skel.visible = false
		return false
	var frames: Array = _best_by_key[key]["frames"]
	if frames.is_empty():
		skel.visible = false
		return false
	skel.visible = true
	skel.ghost_mode = true
	skel.z_index = 0
	skel.character_id = int(_best_by_key[key].get("char_id", 0))
	var target_t := clampf(time_sec, 0.0, float(frames[frames.size() - 1]["t"]))
	var idx := 0
	for i in range(frames.size() - 1):
		if float(frames[i + 1]["t"]) >= target_t:
			idx = i
			break
		idx = i
	var f0: Dictionary = frames[idx]
	var f1: Dictionary = frames[mini(idx + 1, frames.size() - 1)]
	var alpha := clampf((target_t - float(f0["t"])) / maxf(0.0001, float(f1["t"]) - float(f0["t"])), 0.0, 1.0)
	skel.position = Vector2(lerpf(float(f0["x"]), float(f1["x"]), alpha), lerpf(float(f0["y"]), float(f1["y"]), alpha))
	skel.facing_right = bool(f0["f"])
	skel.set_pose_direct(int(f0["a"]), int(f0["b"]), float(f0["w"]))
	return true
