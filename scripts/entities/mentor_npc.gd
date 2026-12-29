class_name MentorNpc
extends Node2D

## Faithful port of GameEngine.aj() (lines 6437-6452):
## Renders the district mentor NPC (Spike in D0/D1, Trix in D2, etc.) standing at
## bot_start playing the idle loop clip h_a1_s[483..].

@export var character_id: int = 2
@export var active: bool = false
@export var facing_right: bool = true

var _anim_ms: float = 0.0


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _process(delta: float) -> void:
	if not visible or not active:
		return
	_anim_ms = fmod(_anim_ms + delta * 1000.0, 5000.0)
	queue_redraw()


func _skin_override(cmd: int, params: PackedInt32Array) -> int:
	if (cmd >> 8) != 1:
		return int(params[2])
	var raw_ref := int(params[2])
	if raw_ref < 0:
		return raw_ref
	var sid := raw_ref >> 3
	var xform := raw_ref & 7

	# Exact GameEngine.a(int, int[]) mapping (0=Playman->skin 1, 1=Blaise->skin 0, 2..9=Rivals)
	var skin_id := (1 - character_id) if (character_id == 0 or character_id == 1) else character_id
	if skin_id > 0:
		var c_idx := skin_id - 1
		if sid >= 25 and sid <= 29:
			sid = 82 + c_idx * 5 + (sid - 25)
		if c_idx in [0, 1, 3, 6, 8]:
			if sid >= 34 and sid <= 38:
				sid = 127 + (sid - 34)
			if sid >= 57 and sid <= 61:
				sid = 132 + (sid - 57)
		if sid >= 13 and sid <= 16:
			return -1
	return (sid << 3) | xform


func _draw() -> void:
	if AssetDb.h_a1_s.size() <= 484:
		return
	var cnt := int(AssetDb.h_a1_s[483])
	if cnt <= 0 or 484 + cnt > AssetDb.h_a1_s.size():
		return
	var f := (_anim_ms / 5000.0) * float(cnt)
	var i0 := int(floorf(f)) % cnt
	var i1 := (i0 + 1) % cnt
	var w := f - floorf(f)
	var pose_a := int(AssetDb.h_a1_s[484 + i0])
	var pose_b := int(AssetDb.h_a1_s[484 + i1])
	KSceneRenderer.draw_object_interp(self, 0, pose_a, pose_b, w, Vector2.ZERO, 1024, not facing_right, Rect2(), _skin_override, Color.WHITE)
