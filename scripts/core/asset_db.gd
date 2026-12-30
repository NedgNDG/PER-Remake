extends Node

const MANIFEST_PATH := "res://assets/raw_extracted/sprites/sprites_manifest.json"
const TABLES_PATH := "res://assets/raw_extracted/meta/game_tables.json"
const DISTRICTS_INDEX_PATH := "res://assets/raw_extracted/levels/districts.json"
const SPRITES_DIR := "res://assets/raw_extracted/sprites/"
const SCENES_K_DIR := "res://assets/raw_extracted/scenes_k/"
const LEVELS_DIR := "res://assets/raw_extracted/levels/"

var is_ready: bool = false
var slot_count: int = 0
var sprite_id_count: int = 0
var pack_slots: PackedInt32Array = PackedInt32Array()
var atlas_textures: Array[Texture2D] = []
var slots_meta: Array[Dictionary] = []
var sprite_variants: Dictionary = {}

var game_tables: Dictionary = {}
var m_a1_i: PackedInt32Array = PackedInt32Array()
var i_a1_i: Array = []
var i_a1_i_flat: PackedInt32Array = PackedInt32Array()
var a_a1_i: PackedInt32Array = PackedInt32Array()
var b_a1_i: PackedInt32Array = PackedInt32Array()
var c_a1_i: PackedInt32Array = PackedInt32Array()
var d_a1_i: PackedInt32Array = PackedInt32Array()
var e_a1_i: PackedInt32Array = PackedInt32Array()
var f_a1_i: PackedInt32Array = PackedInt32Array()
var g_a1_i: PackedInt32Array = PackedInt32Array()
var h_a1_i: PackedInt32Array = PackedInt32Array()
var sin_lut_1024: PackedInt32Array = PackedInt32Array()
var h_a1_s: PackedInt32Array = PackedInt32Array()
var i_a1_s: PackedInt32Array = PackedInt32Array()
var j_a1_s: PackedInt32Array = PackedInt32Array()
var anim_clips: Array[Dictionary] = []
var anim_clip_by_offset: Dictionary = {}
var districts_summary: Array[Dictionary] = []

var _k_cache: Dictionary = {}
var _district_cache: Dictionary = {}
var _sin_lut: PackedFloat32Array = PackedFloat32Array()


func _ready() -> void:
	_build_sin_lut()
	_load_manifest()
	_load_tables()
	_load_districts_index()
	is_ready = true


func _build_sin_lut() -> void:
	_sin_lut.resize(512)
	sin_lut_1024.resize(512)
	for i in range(512):
		var s := sin(float(i) * TAU / 512.0)
		_sin_lut[i] = s
		sin_lut_1024[i] = int(roundf(s * 1024.0))


static func _to_packed_i32(arr: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(arr.size())
	for i in range(arr.size()):
		out[i] = int(arr[i])
	return out


func sin_512(idx: int) -> float:
	return _sin_lut[idx & 511]


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("AssetDb: failed to open " + path)
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed is Dictionary:
		return parsed
	push_error("AssetDb: invalid JSON in " + path)
	return {}


func _load_texture_any(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		var loaded := load(path) as Texture2D
		if loaded != null:
			return loaded
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return null
	var img := Image.new()
	var err := img.load_png_from_buffer(bytes)
	if err != OK:
		push_error("AssetDb: failed to decode raw PNG %s (err=%d)" % [path, err])
		return null
	return ImageTexture.create_from_image(img)


func _load_manifest() -> void:
	var manifest := _read_json(MANIFEST_PATH)
	if manifest.is_empty():
		return
	slot_count = int(manifest.get("slot_count", 0))
	sprite_id_count = int(manifest.get("sprite_id_count", 0))
	pack_slots.clear()
	for v in (manifest.get("pack_slots", []) as Array):
		pack_slots.append(int(v))

	atlas_textures.resize(9)
	var atlases: Dictionary = manifest.get("atlases", {})
	for p_idx in range(9):
		var a_info: Dictionary = atlases.get(str(p_idx), {})
		var fname: String = str(a_info.get("file", "atlas_g%d.png" % p_idx))
		var tex: Texture2D = _load_texture_any(SPRITES_DIR + fname)
		atlas_textures[p_idx] = tex
		if tex == null:
			push_error("AssetDb: failed to load atlas " + fname)

	slots_meta.resize(slot_count)
	var raw_slots: Dictionary = manifest.get("slots", {})
	for s_idx in range(slot_count):
		var sm: Dictionary = raw_slots.get(str(s_idx), {})
		slots_meta[s_idx] = {
			"pack": int(sm.get("pack", 0)),
			"x": int(sm.get("x", 0)),
			"y": int(sm.get("y", 0)),
			"w": int(sm.get("w", 0)),
			"h": int(sm.get("h", 0)),
			"is_rgba": bool(sm.get("is_rgba", false)),
			"base_slot": int(sm.get("base_slot", s_idx)),
			"transform_code": int(sm.get("transform_code", 0)),
			"next_transform_code": int(sm.get("next_transform_code", 0)),
		}

	sprite_variants = manifest.get("sprite_id_to_variants", {})


func _load_tables() -> void:
	game_tables = _read_json(TABLES_PATH)
	var b0: Dictionary = game_tables.get("b0", {})
	i_a1_s = _to_packed_i32(b0.get("i_a1_s", []))
	j_a1_s = _to_packed_i32(b0.get("j_a1_s", []))
	var b1: Dictionary = game_tables.get("b1", {})
	m_a1_i.clear()
	for v in (b1.get("M_a1_i", []) as Array):
		m_a1_i.append(int(v))
	i_a1_i = b1.get("I_a1_i", [])
	i_a1_i_flat.resize(i_a1_i.size() * 14)
	for r_idx in range(i_a1_i.size()):
		var row: Array = i_a1_i[r_idx]
		for c_idx_i in range(14):
			i_a1_i_flat[r_idx * 14 + c_idx_i] = int(row[c_idx_i])
	a_a1_i = _to_packed_i32(b1.get("A_a1_i", []))
	b_a1_i = _to_packed_i32(b1.get("B_a1_i", []))
	c_a1_i = _to_packed_i32(b1.get("C_a1_i", []))
	d_a1_i = _to_packed_i32(b1.get("D_a1_i", []))
	e_a1_i = _to_packed_i32(b1.get("E_a1_i", []))
	f_a1_i = _to_packed_i32(b1.get("F_a1_i", []))
	g_a1_i = _to_packed_i32(b1.get("G_a1_i", []))
	h_a1_i = _to_packed_i32(b1.get("H_a1_i", []))

	h_a1_s.clear()
	for v in (b1.get("h_a1_s", []) as Array):
		h_a1_s.append(int(v))

	anim_clips.clear()
	anim_clip_by_offset.clear()
	var pos := 0
	var c_idx := 0
	while pos < h_a1_s.size():
		var cnt := int(h_a1_s[pos])
		if cnt <= 0 or pos + 1 + cnt > h_a1_s.size():
			break
		var poses := PackedInt32Array()
		poses.resize(cnt)
		for j in range(cnt):
			poses[j] = int(h_a1_s[pos + 1 + j])
		anim_clips.append({
			"index": c_idx,
			"offset": pos,
			"length": cnt,
			"poses": poses,
		})
		anim_clip_by_offset[pos] = c_idx
		pos += 1 + cnt
		c_idx += 1


func get_anim_clip(offset: int) -> Dictionary:
	if anim_clip_by_offset.has(offset):
		return anim_clips[int(anim_clip_by_offset[offset])]
	# Fallback: treat arbitrary h_a1_s index as clip header
	if offset >= 0 and offset < h_a1_s.size():
		var cnt := int(h_a1_s[offset])
		if cnt > 0 and offset + 1 + cnt <= h_a1_s.size():
			var poses := PackedInt32Array()
			poses.resize(cnt)
			for j in range(cnt):
				poses[j] = int(h_a1_s[offset + 1 + j])
			return {"index": -1, "offset": offset, "length": cnt, "poses": poses}
	return {}


func get_clip_pose(offset: int, frame_idx: int) -> int:
	var clip := get_anim_clip(offset)
	if clip.is_empty():
		return 0
	var poses: PackedInt32Array = clip["poses"]
	if poses.is_empty():
		return 0
	return int(poses[posmod(frame_idx, poses.size())])


func get_move_def(move_index: int) -> Dictionary:
	## Exact port of GameEngine.java i_a1_s + j_a1_s move table lookup (lines 6562-6595).
	var idx := clampi(move_index, 0, 19)
	var off := 0
	var cnt := 0
	var desc_id := 53 + idx
	if idx * 3 + 2 < i_a1_s.size():
		off = int(i_a1_s[idx * 3])
		cnt = int(i_a1_s[idx * 3 + 1])
		desc_id = int(i_a1_s[idx * 3 + 2])
	var poses := PackedInt32Array()
	var bb := 715517
	var bc := 715517
	var bd := 0
	var be := 0
	for k in range(cnt):
		var h_idx := off + 1 + k
		if h_idx < 0 or h_idx >= h_a1_s.size():
			break
		var pose := int(h_a1_s[h_idx])
		poses.append(pose)
		if pose >= 0 and pose * 4 + 3 < j_a1_s.size():
			var x0 := int(j_a1_s[pose * 4])
			var y0 := int(j_a1_s[pose * 4 + 1])
			var x1 := int(j_a1_s[pose * 4 + 2])
			var y1 := int(j_a1_s[pose * 4 + 3])
			if x0 < bb: bb = x0
			if y0 < bc: bc = y0
			if x1 > bd: bd = x1
			if y1 > be: be = y1
	if poses.is_empty() or bb > bd or bc > be:
		bb = 20; bc = 20; bd = 70; be = 80
	return {
		"index": idx,
		"name_id": 33 + idx,
		"desc_id": desc_id,
		"clip_offset": off,
		"frame_count": cnt,
		"poses": poses,
		"bbox": Rect2(float(bb), float(bc), float(maxi(1, bd - bb)), float(maxi(1, be - bc))),
	}


func _load_districts_index() -> void:
	var idx := _read_json(DISTRICTS_INDEX_PATH)
	districts_summary.clear()
	for item in (idx.get("districts", []) as Array):
		if item is Dictionary:
			districts_summary.append(item)


func get_k_pack(k_idx: int) -> PackedInt32Array:
	if _k_cache.has(k_idx):
		return _k_cache[k_idx]
	var data := _read_json(SCENES_K_DIR + "k%02d.json" % k_idx)
	var arr := PackedInt32Array()
	var raw: Array = data.get("shorts", [])
	arr.resize(raw.size())
	for i in range(raw.size()):
		arr[i] = int(raw[i])
	_k_cache[k_idx] = arr
	return arr


func get_district(district_id: int) -> Dictionary:
	if _district_cache.has(district_id):
		return _district_cache[district_id]
	var data := _read_json(LEVELS_DIR + "district_%02d.json" % district_id)
	_district_cache[district_id] = data
	return data


func get_district_count() -> int:
	return districts_summary.size()


func get_sprite_slot(sprite_id: int, transform: int = 0) -> int:
	var key := str(sprite_id)
	if not sprite_variants.has(key):
		return -1
	var vars: Dictionary = sprite_variants[key]
	var t_key := str(transform)
	if transform != 0 and vars.has(t_key):
		return int(vars[t_key])
	return int(vars.get("0", -1))


func get_slot_texture(slot: int) -> Texture2D:
	if slot < 0 or slot >= slot_count:
		return null
	var pack: int = int(slots_meta[slot]["pack"])
	return atlas_textures[pack] if pack >= 0 and pack < atlas_textures.size() else null


func get_slot_rect(slot: int) -> Rect2:
	if slot < 0 or slot >= slot_count:
		return Rect2()
	var sm: Dictionary = slots_meta[slot]
	return Rect2(float(sm["x"]), float(sm["y"]), float(sm["w"]), float(sm["h"]))


func get_sprite_size(sprite_id: int, transform: int = 0) -> Vector2i:
	var slot := get_sprite_slot(sprite_id, transform)
	if slot < 0:
		return Vector2i.ZERO
	var sm: Dictionary = slots_meta[slot]
	return Vector2i(int(sm["w"]), int(sm["h"]))


func draw_sprite(
	canvas: CanvasItem,
	sprite_id: int,
	pos: Vector2,
	anchor: int = 20,
	transform: int = 0,
	modulate: Color = Color.WHITE
) -> void:
	var slot := get_sprite_slot(sprite_id, transform)
	if slot < 0:
		return
	var sm: Dictionary = slots_meta[slot]
	var tex: Texture2D = atlas_textures[int(sm["pack"])]
	if tex == null:
		return
	var w: float = float(sm["w"])
	var h: float = float(sm["h"])
	var draw_pos := pos
	match anchor:
		3: # HCENTER | VCENTER
			draw_pos.x -= w * 0.5
			draw_pos.y -= h * 0.5
		17: # HCENTER | TOP
			draw_pos.x -= w * 0.5
		33: # HCENTER | BOTTOM
			draw_pos.x -= w * 0.5
			draw_pos.y -= h
		36: # LEFT | BOTTOM
			draw_pos.y -= h
		24: # RIGHT | TOP
			draw_pos.x -= w
		40: # RIGHT | BOTTOM
			draw_pos.x -= w
			draw_pos.y -= h
		_:
			pass # 0 or 20: LEFT | TOP
	var src := Rect2(float(sm["x"]), float(sm["y"]), w, h)
	var dst := Rect2(floorf(draw_pos.x), floorf(draw_pos.y), w, h)
	canvas.draw_texture_rect_region(tex, dst, src, modulate)


func draw_sprite_subrect(
	canvas: CanvasItem,
	sprite_id: int,
	dst_pos: Vector2,
	src_subrect: Rect2,
	transform: int = 0,
	modulate: Color = Color.WHITE
) -> void:
	var slot := get_sprite_slot(sprite_id, transform)
	if slot < 0:
		return
	var sm: Dictionary = slots_meta[slot]
	var tex: Texture2D = atlas_textures[int(sm["pack"])]
	if tex == null:
		return
	var w: float = float(sm["w"])
	var h: float = float(sm["h"])
	var clipped := src_subrect.intersection(Rect2(0.0, 0.0, w, h))
	if clipped.size.x <= 0.0 or clipped.size.y <= 0.0:
		return
	var src := Rect2(float(sm["x"]) + clipped.position.x, float(sm["y"]) + clipped.position.y, clipped.size.x, clipped.size.y)
	var dst := Rect2(
		floorf(dst_pos.x + (clipped.position.x - src_subrect.position.x)),
		floorf(dst_pos.y + (clipped.position.y - src_subrect.position.y)),
		clipped.size.x,
		clipped.size.y
	)
	canvas.draw_texture_rect_region(tex, dst, src, modulate)


static func rgb565_to_color(val: int) -> Color:
	var c := val & 0xFFFF
	var r := float((c >> 11) & 0x1F) / 31.0
	var g := float((c >> 5) & 0x3F) / 63.0
	var b := float(c & 0x1F) / 31.0
	return Color(r, g, b, 1.0)


static func rgb24_to_color(val: int) -> Color:
	var r := float((val >> 16) & 0xFF) / 255.0
	var g := float((val >> 8) & 0xFF) / 255.0
	var b := float(val & 0xFF) / 255.0
	return Color(r, g, b, 1.0)
