class_name KSceneRenderer
extends RefCounted

## Faithful GDScript port of Playman Extreme Running's scene-graph renderer
## (GameEngine.b / GameEngine.a in GameEngine.java lines 3706-3945).

const MAX_DEPTH := 12


static func get_object_size(obj_id: int) -> Vector2i:
	if obj_id < 0:
		return Vector2i.ZERO
	var k_pack := obj_id >> 11
	var idx := obj_id & 2047
	var arr := AssetDb.get_k_pack(k_pack)
	if idx + 1 >= arr.size():
		return Vector2i.ZERO
	var ptr := int(arr[1 + idx])
	if ptr + 4 >= arr.size():
		return Vector2i.ZERO
	return Vector2i(int(arr[ptr + 3]), int(arr[ptr + 4]))


static func draw_object(
	canvas: CanvasItem,
	obj_id: int,
	frame: int,
	pos: Vector2,
	anchor: int = 1024,
	flip_h: bool = false,
	visible_rect: Rect2 = Rect2(),
	override_cb: Callable = Callable(),
	modulate: Color = Color.WHITE
) -> Dictionary:
	var stats := {"rects": 0, "sprites": 0, "composites": 0, "tiled": 0, "skipped": 0}
	_draw_impl(canvas, obj_id, frame, frame, 0.0, pos, anchor, flip_h, visible_rect, override_cb, 0, stats, modulate)
	return stats


static func draw_object_interp(
	canvas: CanvasItem,
	obj_id: int,
	frame_a: int,
	frame_b: int,
	weight: float,
	pos: Vector2,
	anchor: int = 1024,
	flip_h: bool = false,
	visible_rect: Rect2 = Rect2(),
	override_cb: Callable = Callable(),
	modulate: Color = Color.WHITE
) -> Dictionary:
	var stats := {"rects": 0, "sprites": 0, "composites": 0, "tiled": 0, "skipped": 0}
	var w := clampf(weight, 0.0, 1.0)
	_draw_impl(canvas, obj_id, frame_a, frame_b, w, pos, anchor, flip_h, visible_rect, override_cb, 0, stats, modulate)
	return stats


static func _draw_impl(
	canvas: CanvasItem,
	obj_id: int,
	frame_a: int,
	frame_b: int,
	weight: float,
	pos: Vector2,
	anchor: int,
	flip_h: bool,
	visible_rect: Rect2,
	override_cb: Callable,
	depth: int,
	stats: Dictionary,
	modulate: Color = Color.WHITE
) -> void:
	if depth > MAX_DEPTH or obj_id < 0:
		return
	var fa := frame_a
	var fb := frame_b
	var w := weight
	if w > 0.5:
		var tmp := fa
		fa = fb
		fb = tmp
		w = 1.0 - w

	var k_pack := obj_id >> 11
	var idx := obj_id & 2047
	var arr := AssetDb.get_k_pack(k_pack)
	if arr.is_empty() or 1 + idx >= arr.size():
		return
	var ptr := int(arr[1 + idx])
	if ptr + 4 >= arr.size():
		return

	var frame_count := int(arr[ptr])
	ptr += 1
	var ox := float(arr[ptr])
	var oy := float(arr[ptr + 1])
	var obj_w := float(arr[ptr + 2])
	var obj_h := float(arr[ptr + 3])
	ptr += 4

	var draw_x := pos.x
	var draw_y := pos.y
	if anchor == 1024:
		draw_x -= (obj_w - ox) if flip_h else ox
		draw_y -= oy
	elif anchor == 3:
		draw_x -= obj_w * 0.5
		draw_y -= obj_h * 0.5
	elif anchor == 33:
		draw_x -= obj_w * 0.5
		draw_y -= obj_h
	elif anchor == 36:
		draw_y -= obj_h
	# anchor == 20 / 0: top-left at pos

	var has_vis := visible_rect.size.x > 0.0 and visible_rect.size.y > 0.0
	if has_vis:
		var obj_rect := Rect2(draw_x, draw_y, obj_w, obj_h)
		if not obj_rect.intersects(visible_rect):
			stats["skipped"] = int(stats["skipped"]) + 1
			return

	var fa_safe := clampi(fa, 0, maxi(0, frame_count - 1))
	var fb_safe := clampi(fb, 0, maxi(0, frame_count - 1))

	var params := PackedInt32Array()
	params.resize(12)

	var safety := 0
	while ptr < arr.size() and safety < 20000:
		safety += 1
		var header := int(arr[ptr])
		ptr += 1
		if header == 0:
			return

		var mask := 0
		if frame_count > 1:
			mask = int(arr[ptr])
			ptr += 1

		var param_count := header & 0xFF
		var m := mask
		for p in range(param_count):
			if (m & 1) == 0:
				var v := int(arr[ptr])
				ptr += 1
				params[p] = v
				params[p + 6] = v
			else:
				params[p] = int(arr[ptr + fa_safe])
				params[p + 6] = int(arr[ptr + fb_safe])
				ptr += frame_count
			m >>= 1

		# Skip bit (0x4000) means metadata / non-renderable entry
		if (header & 0x4000) == 0x4000:
			continue

		var has_override := (header & 0x8000) != 0
		var cmd := header & 0x3FFF
		var elem_type := cmd >> 8

		var c_a := AssetDb.rgb565_to_color(params[2])
		var c_b := AssetDb.rgb565_to_color(params[8])
		var rect_color := c_a.lerp(c_b, w) if w > 0.0 else c_a

		var px := float(params[0])
		var py := float(params[1])
		var pw := float(params[3])
		var ph := float(params[4])
		if w > 0.0:
			px = lerpf(float(params[0]), float(params[6]), w)
			py = lerpf(float(params[1]), float(params[7]), w)
			pw = lerpf(float(params[3]), float(params[9]), w)
			ph = lerpf(float(params[4]), float(params[10]), w)

		var spr_ref := params[2]
		if has_override and override_cb.is_valid():
			var res: Variant = override_cb.call(cmd, params)
			if res is int:
				spr_ref = int(res)
				if spr_ref == -1:
					continue

		var ex := px
		var ey := py
		var xform := spr_ref & 7
		if flip_h:
			match elem_type:
				0:
					ex = obj_w - ex - pw
				1:
					if spr_ref == -1:
						continue
					var sid_f := spr_ref >> 3
					var sz_f := AssetDb.get_sprite_size(sid_f, 0)
					var eff_w := sz_f.y if ((1 << xform) & 202) != 0 else sz_f.x
					ex = obj_w - ex - float(eff_w & 1)
					xform = xform ^ (7 if ((xform - 1) & 2) == 0 else 4)
				2:
					var sub_sz := get_object_size(params[2])
					ex = obj_w - ex - float(sub_sz.x)

		var fx := ex + draw_x
		var fy := ey + draw_y

		match elem_type:
			0: # Filled rectangle
				if pw <= 0.0 or ph <= 0.0:
					continue
				var r := Rect2(fx, fy, pw, ph)
				if has_vis and not r.intersects(visible_rect):
					stats["skipped"] = int(stats["skipped"]) + 1
					continue
				if canvas != null:
					var final_col := rect_color * modulate
					canvas.draw_rect(r, final_col, true)
				stats["rects"] = int(stats["rects"]) + 1

			1: # Sprite centered at (fx, fy)
				if spr_ref == -1:
					continue
				var sid := spr_ref >> 3
				var ssz := AssetDb.get_sprite_size(sid, xform)
				if ssz.x <= 0 or ssz.y <= 0:
					continue
				if has_vis:
					var sr := Rect2(fx - float(ssz.x) * 0.5, fy - float(ssz.y) * 0.5, float(ssz.x), float(ssz.y))
					if not sr.intersects(visible_rect):
						stats["skipped"] = int(stats["skipped"]) + 1
						continue
				if canvas != null:
					AssetDb.draw_sprite(canvas, sid, Vector2(fx, fy), 3, xform, modulate)
				stats["sprites"] = int(stats["sprites"]) + 1

			2: # Nested composite object (top-left anchored)
				stats["composites"] = int(stats["composites"]) + 1
				_draw_impl(
					canvas,
					params[2],
					0,
					0,
					0.0,
					Vector2(fx, fy),
					20,
					false,
					visible_rect,
					override_cb,
					depth + 1,
					stats,
					modulate
				)

			3: # Tiled sprite clipped to (fx, fy, pw, ph)
				if spr_ref == -1 or pw <= 0.0 or ph <= 0.0:
					continue
				var t_sid := spr_ref >> 3
				var t_sz := AssetDb.get_sprite_size(t_sid, xform)
				if t_sz.x <= 0 or t_sz.y <= 0:
					continue
				var box := Rect2(fx, fy, pw, ph)
				var draw_box := box.intersection(visible_rect) if has_vis else box
				if draw_box.size.x <= 0.0 or draw_box.size.y <= 0.0:
					stats["skipped"] = int(stats["skipped"]) + 1
					continue
				var tw := float(t_sz.x)
				var th := float(t_sz.y)
				var start_tx := floorf((draw_box.position.x - fx) / tw)
				var start_ty := floorf((draw_box.position.y - fy) / th)
				var end_tx := ceilf((draw_box.end.x - fx) / tw)
				var end_ty := ceilf((draw_box.end.y - fy) / th)
				var ty := start_ty
				while ty < end_ty:
					var tx := start_tx
					while tx < end_tx:
						var tile_pos := Vector2(fx + tx * tw, fy + ty * th)
						var tile_rect := Rect2(tile_pos, Vector2(tw, th))
						var clipped := tile_rect.intersection(draw_box)
						if clipped.size.x > 0.0 and clipped.size.y > 0.0:
							if canvas != null:
								var sub := Rect2(
									clipped.position.x - tile_pos.x,
									clipped.position.y - tile_pos.y,
									clipped.size.x,
									clipped.size.y
								)
								AssetDb.draw_sprite_subrect(canvas, t_sid, clipped.position, sub, xform, modulate)
						tx += 1.0
					ty += 1.0
				stats["tiled"] = int(stats["tiled"]) + 1

			_:
				push_warning("KSceneRenderer: unexpected elem_type %d in obj %d" % [elem_type, obj_id])
