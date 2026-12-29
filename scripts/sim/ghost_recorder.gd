class_name GhostRecorder
extends RefCounted

## Records and replays best-run ghost trajectories from PlaymanSim.

const SAMPLE_INTERVAL := 1.0 / 30.0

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
			"t": _elapsed,
			"x": sim.position.x,
			"y": sim.position.y,
			"f": sim.ent.b_z,
			"a": pose_a,
			"b": pose_b,
			"w": clampf(float(sim.anim.j) / 256.0, 0.0, 1.0),
		})


func finish_recording(district_id: int, mission_idx: int, won: bool) -> bool:
	recording = false
	if not won or _current_frames.size() < 2:
		return false
	var key := "%d:%d" % [district_id, mission_idx]
	var prev: Dictionary = _best_by_key.get(key, {})
	if prev.is_empty() or _elapsed < float(prev.get("time_sec", INF)):
		_best_by_key[key] = {"time_sec": _elapsed, "char_id": _current_char_id, "frames": _current_frames.duplicate(true)}
		return true
	return false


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
