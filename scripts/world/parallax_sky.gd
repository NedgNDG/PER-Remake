class_name ParallaxSky
extends Node2D

## Dynamic sky, clouds, far/near parallax skylines, and harbour water reflections
## ported from GameEngine.ba() with seamless full-viewport support for any aspect ratio.

var district_id: int = 0
var level_height_tiles: int = 17
var cam_px: Vector2 = Vector2.ZERO
var time_of_day: String = "auto" # auto / day / sunset / night
var sky_flash_color: Color = Color.TRANSPARENT
var sky_flash_alpha: float = 0.0
var _elapsed_ms: int = 0


func set_context(dist_id: int, height_tiles: int, camera_px: Vector2) -> void:
	district_id = dist_id
	level_height_tiles = maxi(1, height_tiles)
	cam_px = camera_px
	queue_redraw()


func _process(_delta: float) -> void:
	_elapsed_ms = Time.get_ticks_msec()
	queue_redraw()


func _get_theme_colors(ce: int) -> Dictionary:
	var m := AssetDb.m_a1_i
	var base_idx := ce * 5
	var ground_col := AssetDb.rgb24_to_color(m[base_idx]) if base_idx + 4 < m.size() else Color(0.25, 0.28, 0.35)
	var horizon_col := AssetDb.rgb24_to_color(m[base_idx + 1]) if base_idx + 4 < m.size() else Color(0.75, 0.85, 0.95)
	var sky_col := AssetDb.rgb24_to_color(m[base_idx + 2]) if base_idx + 4 < m.size() else Color(0.35, 0.62, 0.92)
	var far_sid := int(m[base_idx + 3]) if base_idx + 4 < m.size() else -1
	var cloud_sid := int(m[base_idx + 4]) if base_idx + 4 < m.size() else -1

	match time_of_day:
		"day":
			sky_col = Color(0.24, 0.56, 0.92)
			horizon_col = Color(0.76, 0.90, 0.99)
		"sunset":
			sky_col = Color(0.28, 0.14, 0.38)
			horizon_col = Color(0.98, 0.45, 0.18)
		"night":
			sky_col = Color(0.05, 0.08, 0.18)
			horizon_col = Color(0.16, 0.22, 0.38)

	return {
		"ground": ground_col,
		"horizon": horizon_col,
		"sky": sky_col,
		"far_sid": far_sid,
		"cloud_sid": cloud_sid,
	}


func _draw() -> void:
	var vp_size := get_viewport_rect().size
	var w := maxf(1.0, vp_size.x)
	var h := maxf(1.0, vp_size.y)
	var ce := clampi(district_id / 3, 0, 3)
	var t := _get_theme_colors(ce)
	if sky_flash_alpha > 0.001:
		t["sky"] = (t["sky"] as Color).lerp(sky_flash_color, clampf(sky_flash_alpha, 0.0, 1.0))

	var b_d := cam_px.x * 32.0 # fixed-point equivalent (* 1024 / 32)
	var b_e := cam_px.y * 32.0

	# Scale skyline vertically with viewport height while preserving aspect
	var horizon_y := (h - 72.0) - (b_e / float(level_height_tiles) / 16.0)
	if ce == 3:
		horizon_y -= 44.0
	horizon_y = clampf(horizon_y, h * 0.45, h * 0.85)

	var grad_h := 160.0
	var grad_top := horizon_y - grad_h

	# Upper sky solid fill
	if grad_top > 0.0:
		draw_rect(Rect2(0.0, 0.0, w, grad_top + 1.0), t["sky"], true)

	# Banded sky gradient (smooth modern feel matching original 12-band aesthetic)
	var bands := 16
	for i in range(bands):
		var f0 := float(i) / float(bands)
		var f1 := float(i + 1) / float(bands)
		var y0 := grad_top + f0 * grad_h
		var band_col: Color = (t["sky"] as Color).lerp(t["horizon"] as Color, f0)
		draw_rect(Rect2(0.0, y0, w, (f1 - f0) * grad_h + 1.0), band_col, true)

	# Lower ground / haze fill below horizon
	if horizon_y < h:
		draw_rect(Rect2(0.0, horizon_y, w, h - horizon_y + 1.0), t["ground"], true)

	# Tint multiplier for sprites under sunset/night overrides
	var spr_tint := Color.WHITE
	if time_of_day == "sunset":
		spr_tint = Color(1.0, 0.78, 0.65, 1.0)
	elif time_of_day == "night":
		spr_tint = Color(0.55, 0.62, 0.82, 1.0)

	# Clouds (slow parallax + gentle drift)
	var cloud_sid := int(t["cloud_sid"])
	if cloud_sid >= 0:
		var cloud_sz := AssetDb.get_sprite_size(cloud_sid, 0)
		if cloud_sz.x > 0:
			var span := w + float(cloud_sz.x) * 2.0
			var base_scroll := -b_d * (w / 131072.0) + float(_elapsed_ms) * 0.008
			for i in range(3):
				var cx := fposmod(base_scroll + float(i) * (span / 3.0) + float(i) * 53.0, span) - float(cloud_sz.x)
				var cy := horizon_y - 105.0 - float(i) * 26.0
				AssetDb.draw_sprite(self, cloud_sid, Vector2(cx, cy), 36, 0, spr_tint)

	# Far skyline repeating every 200 px
	var far_sid := int(t["far_sid"])
	if far_sid >= 0:
		var far_offset := fposmod(-b_d * 0.0018, 200.0) - 200.0
		var fx := far_offset
		while fx < w + 200.0:
			AssetDb.draw_sprite(self, far_sid, Vector2(fx, horizon_y), 36, 0, spr_tint)
			fx += 200.0

	# Near skyline repeating every 200 px
	var near_y := (h - 14.0) - (b_e / float(level_height_tiles) / 16.0) - (b_e / float(level_height_tiles) / 32.0)
	if ce == 3:
		near_y -= 38.0
	near_y = clampf(near_y, horizon_y + 12.0, h + 16.0)

	if far_sid >= 0:
		var near_offset := fposmod(-b_d * 0.0036, 200.0) - 200.0
		var nx := near_offset
		while nx < w + 200.0:
			AssetDb.draw_sprite(self, far_sid + 1, Vector2(nx, near_y), 36, 0, spr_tint)
			nx += 200.0

	# Animated shimmering harbour water reflections for districts 9..11 (ce == 3)
	if ce == 3 and near_y < h:
		var water_offset := fposmod(-b_d * 0.0036, 200.0) - 200.0
		var max_rows := mini(51, int(ceilf(h - near_y)))
		var wx := water_offset
		while wx < w + 200.0:
			for row in range(max_rows):
				var wave_arg := int(float(row) * 24.0 + float(_elapsed_ms) * 0.22)
				var src_y := clampi(51 - row + int(AssetDb.sin_512(wave_arg) * 4.0), 0, 50)
				var x_shift := AssetDb.sin_512(wave_arg + row * 7) * (1.5 + float(row) * 0.04)
				AssetDb.draw_sprite_subrect(
					self,
					222,
					Vector2(wx + x_shift, near_y + float(row)),
					Rect2(0.0, float(src_y), 200.0, 1.0),
					0,
					spr_tint
				)
			wx += 200.0
