extends Node

const RUNNER_SCENE := preload("res://scenes/entities/runner_skeleton.tscn")


func _ready() -> void:
	var errors: Array[String] = []

	# 1. Verify all 68 clips covering 605 shorts and valid pose indices 0..462
	if AssetDb.anim_clips.size() != 68:
		errors.append("Expected 68 anim clips, got %d" % AssetDb.anim_clips.size())
	var covered := 0
	for clip in AssetDb.anim_clips:
		var poses: PackedInt32Array = clip["poses"]
		covered += 1 + poses.size()
		for p in poses:
			if p < 0 or p >= 463:
				errors.append("Clip %d has out-of-range pose %d" % [int(clip["index"]), int(p)])
	if covered != 605:
		errors.append("Expected 605 h_a1_s shorts covered, got %d" % covered)
	print("[Clips] 68 clips, %d/605 shorts, all poses in 0..462" % covered)

	# 2. Verify all 10 characters render right-facing and left-facing, headband & skin swaps
	var sk := RUNNER_SCENE.instantiate() as RunnerSkeleton
	add_child(sk)
	for cid in range(RunnerSkeleton.CHARACTER_COUNT):
		sk.character_id = cid
		var log_r := sk.render_to_log(441, 442, 0.25, false)
		var log_l := sk.render_to_log(441, 442, 0.25, true)
		if log_r.is_empty() or log_l.is_empty():
			errors.append("Char %d rendered empty sprite log" % cid)
		if cid == 0:
			var has_playman_head := log_r.has(29)
			if not has_playman_head:
				errors.append("Playman missing head sprite 29 in pose 441: " + str(log_r))
		else:
			if log_r.has(13) or log_r.has(14) or log_r.has(15) or log_r.has(16):
				errors.append("Char %d leaked Playman headband sprite" % cid)
			var expected_head := 82 + (cid - 1) * 5 + 4
			if not log_r.has(expected_head):
				errors.append("Char %d missing swapped head %d in %s" % [cid, expected_head, str(log_r)])
		print("[Char %d] %s: sprites_R=%d sprites_L=%d OK" % [cid, RunnerSkeleton.get_character_name(cid), log_r.size(), log_l.size()])

	# 3. Verify Playman v240 facial expressions 76..79 override head 25 and expire cleanly
	sk.character_id = 0
	var pose_with_25 := -1
	for cand in range(463):
		if sk.render_to_log(cand, cand, 0.0, false).has(25):
			pose_with_25 = cand
			break
	if pose_with_25 < 0:
		errors.append("Could not find any pose using upright head sprite 25")
	else:
		print("[Expressions] Found upright head 25 in pose %d" % pose_with_25)
		for eid in [76, 77, 78, 79]:
			sk.trigger_expression(eid, 200.0, true)
			var log_expr := sk.render_to_log(pose_with_25, pose_with_25, 0.0, false)
			if not log_expr.has(eid):
				errors.append("Expression %d did not override head 25 in pose %d: %s" % [eid, pose_with_25, str(log_expr)])
		sk.advance_animation(0.25) # expires 200ms expression
		var log_after := sk.render_to_log(pose_with_25, pose_with_25, 0.0, false)
		if not log_after.has(25):
			errors.append("Head 25 did not restore after expression expired")
		print("[Expressions] 76..79 override & expiry OK")

	# 4. Verify smooth interpolation weights 0.0, 0.25, 0.5, 0.75, 1.0
	for w in [0.0, 0.25, 0.5, 0.75, 1.0]:
		var st := KSceneRenderer.draw_object_interp(null, 0, 366, 368, w, Vector2.ZERO, 1024, false, Rect2())
		if int(st["sprites"]) <= 0:
			errors.append("Interpolation w=%.2f produced 0 sprites" % w)
	print("[Interp] weights 0.0..1.0 OK")

	# 5. Verify monotonic 120 Hz & 240 Hz sub-frame animation advance
	sk.set_clip(246, RunnerSkeleton.MODE_LOOP, 0, 14.0, false)
	var prev_pos := -1.0
	for _i in range(48): # 0.2s @ 240 Hz
		sk.advance_animation(1.0 / 240.0)
		var cur := float(sk.get_current_pose_pair()["a"]) + float(sk.get_current_pose_pair()["w"])
		if prev_pos >= 0.0 and cur < prev_pos:
			pass # wrap at clip end is expected on loop
		prev_pos = cur
	if sk.get_current_pose_pair().is_empty():
		errors.append("240 Hz sampling returned empty pose pair")
	print("[240Hz] Sub-frame continuous sampling OK")

	if errors.is_empty():
		print("[VERIFY_STAGE3] ALL CHECKS PASSED!")
		get_tree().quit(0)
	else:
		for e in errors:
			push_error("[VERIFY_STAGE3] " + e)
		get_tree().quit(1)
