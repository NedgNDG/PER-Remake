class_name OriginalFlowHud
extends Node2D

## Complete 1-to-1 port of Playman Extreme Running's in-game HUD:
## - GameEngine.a(String, x, y, anchor): sprite digits sid 194..203 + punctuation (204,205,209,210,211)
## - GameEngine.aV(): top-left timer (blinking <10s) + mini-flag pips (192/193)
## - GameEngine.O(): top-right score + rising floating trick score popups
## - GameEngine.aw(): FLOW cutout (184) + yellow->orange->red bar + x1..x10 multiplier (185..190)

const TIER_COLORS := [
	Color(1.0, 1.0, 0.0),       # x1 yellow
	Color(0.95, 0.75, 0.05),    # x2 gold
	Color(1.0, 0.59, 0.0),      # x4 orange
	Color(1.0, 0.35, 0.0),      # x6 deep orange
	Color(0.98, 0.02, 0.01),    # x8/x10 red
]

var score_val: int = 0
var mission_mode: int = 0
var elapsed_ms: int = 0
var time_limit_ms: int = 0
var collected_flags: PackedInt32Array = PackedInt32Array()
var flow_value: int = 0
var flow_shake: int = 0
var floating_popups: Array[Dictionary] = []
var active_cont_score: int = 0
var show_debug_fps: bool = false
var tour_hint_text: String = ""

var _sys_ms: int = 0


func update_flow(val: int, shake_val: int) -> void:
	flow_value = clampi(val, 0, 5120)
	flow_shake = shake_val
	queue_redraw()


func update_hud(
	p_score: int,
	p_mode: int,
	p_elapsed_ms: int,
	p_time_limit_ms: int,
	p_flags: PackedInt32Array,
	p_flow: int,
	p_shake: int
) -> void:
	score_val = p_score
	mission_mode = p_mode
	elapsed_ms = p_elapsed_ms
	time_limit_ms = p_time_limit_ms
	collected_flags = p_flags.duplicate()
	flow_value = clampi(p_flow, 0, 5120)
	flow_shake = p_shake
	queue_redraw()


func clear_popups() -> void:
	floating_popups.clear()
	active_cont_score = 0
	queue_redraw()


func push_score_popup(points: int) -> void:
	if points <= 0:
		return
	floating_popups.append({"text": str(points), "age_ms": 0.0})
	if floating_popups.size() > 8:
		floating_popups.pop_front()
	queue_redraw()


func _process(delta: float) -> void:
	_sys_ms = Time.get_ticks_msec()
	var d_ms := delta * 1000.0
	var write_idx := 0
	for i in range(floating_popups.size()):
		var p: Dictionary = floating_popups[i]
		var age := float(p["age_ms"]) + d_ms
		if age < 1800.0:
			p["age_ms"] = age
			floating_popups[write_idx] = p
			write_idx += 1
	floating_popups.resize(write_idx)
	queue_redraw()


func _format_j2me_time(ms: int) -> String:
	var c := maxi(0, ms)
	var mins := c / 60000
	var secs := (c % 60000) / 1000
	var cs := (c % 1000) / 10
	return "%d:%02d.%02d" % [mins, secs, cs]


func _glyph_info(ch: String) -> Vector2i:
	## Returns (sprite_id, advance_w), or (-1, 4) for space, (-2, 0) for unknown.
	var code := ch.unicode_at(0)
	if code >= 48 and code <= 57:
		var sid := 194 + (code - 48)
		return Vector2i(sid, AssetDb.get_sprite_size(sid, 0).x)
	match ch:
		" ": return Vector2i(-1, 4)
		".": return Vector2i(211, 12)
		":": return Vector2i(204, 12)
		"*": return Vector2i(210, 18)
		"-": return Vector2i(205, 16)
		"/": return Vector2i(209, 18)
	return Vector2i(-2, 0)


func _measure_sprite_number(text_val: String) -> float:
	var total := 0.0
	for i in range(text_val.length()):
		var gi := _glyph_info(text_val[i])
		if gi.x == -1:
			total += float(gi.y)
		elif gi.x >= 0:
			total += float(gi.y - 2)
	return total


func draw_sprite_number(text_val: String, pos: Vector2, anchor: int = 20) -> void:
	## Exact port of GameEngine.a(String, x, y, anchor) (GameEngine.java:4045-4086).
	var x := pos.x
	var y := pos.y + 20.0
	var w := _measure_sprite_number(text_val)
	if (anchor & 8) != 0:
		x -= w
	elif (anchor & 1) != 0:
		x -= w * 0.5
	if (anchor & 32) != 0:
		y -= 20.0
	elif (anchor & 2) != 0:
		y -= 10.0

	for i in range(text_val.length()):
		var gi := _glyph_info(text_val[i])
		if gi.x == -1:
			x += float(gi.y)
		elif gi.x >= 0:
			AssetDb.draw_sprite(self, gi.x, Vector2(x, y), 36, 0)
			x += float(gi.y - 2)


func _draw() -> void:
	var vp := get_viewport_rect().size
	var hud_left := 8.0
	var hud_right := vp.x - 8.0
	var hud_top := 6.0

	# --- TOP-LEFT: Timer + Mini-flag pips (GameEngine.aV()) ---
	if mission_mode in [0, 1, 2, 3]:
		var show_timer := true
		var display_ms := elapsed_ms
		if mission_mode != 0 and time_limit_ms > 0:
			display_ms = maxi(0, time_limit_ms - elapsed_ms)
			if display_ms <= 10000 and (display_ms % 1000) >= 750:
				show_timer = false
		elif mission_mode == 0 and time_limit_ms > 0:
			var rem_s := time_limit_ms - elapsed_ms
			if rem_s <= 10000 and rem_s > 0 and (rem_s % 1000) >= 750:
				show_timer = false
		if show_timer:
			draw_sprite_number(_format_j2me_time(display_ms), Vector2(hud_left, hud_top), 20)

	for i in range(collected_flags.size()):
		var f_sid := 193 if collected_flags[i] != 0 else 192
		AssetDb.draw_sprite(self, f_sid, Vector2(hud_left + float(i) * 11.0, hud_top + 23.0), 20, 0)

	# --- TOP-RIGHT: Score (GameEngine.O()) ---
	draw_sprite_number(str(score_val), Vector2(hud_right, hud_top), 24)

	# --- TOP-RIGHT: FLOW meter (GameEngine.aw()) ---
	var tier := mini(5, flow_value >> 10)
	var frac := flow_value & 1023
	if tier >= 5:
		frac = 1023

	var base_y := 28.0
	var mult_sid := 185 + tier
	var mult_sz := AssetDb.get_sprite_size(mult_sid, 0)
	var flow_x := floorf(hud_right - float(mult_sz.x) + float(mult_sz.x >> 2))
	var shake_x := 0.0

	if flow_shake < 0:
		base_y += float(posmod(_sys_ms >> 4, 9) - 4)
	elif flow_shake > 0:
		var ang := int((flow_shake * 256) / 400) & 511
		shake_x = sin(float(ang) * TAU / 512.0) * 14.0
		flow_x += shake_x

	var bar_col: Color = TIER_COLORS[mini(tier, 4)]
	if tier >= 5:
		var pulse := 0.5 + 0.5 * sin(float(_sys_ms) * 0.012)
		bar_col = TIER_COLORS[0].lerp(TIER_COLORS[4], pulse)

	var fill_w := 38.0 if tier >= 5 else floorf(float(frac) * 38.0 / 1024.0)
	draw_rect(Rect2(flow_x - 40.0, base_y + 3.0, fill_w, 18.0), bar_col, true)
	draw_rect(Rect2(flow_x - 40.0 + fill_w, base_y + 3.0, 38.0 - fill_w, 18.0), Color(0.73, 0.73, 0.73, 1.0), true)

	AssetDb.draw_sprite(self, 184, Vector2(flow_x, base_y), 24, 0)
	AssetDb.draw_sprite(self, mult_sid, Vector2(hud_right + shake_x, base_y + 2.0), 24, 0)

	# --- TOP-CENTER: Rising score popups (GameEngine.O()) ---
	for p in floating_popups:
		var age := float(p["age_ms"])
		var py := 80.0 - (age / 1800.0) * 54.0
		if py > 24.0:
			draw_sprite_number(str(p["text"]), Vector2(vp.x * 0.5, py), 17)
	if active_cont_score > 0:
		draw_sprite_number(str(active_cont_score), Vector2(vp.x * 0.5, 80.0), 17)

	# --- BOTTOM-CENTER: Course preview hint ---
	if not tour_hint_text.is_empty():
		var pulse_a := 0.7 + 0.3 * sin(float(_sys_ms) * 0.006)
		UiTheme.draw_outlined_string(
			self,
			UiTheme.get_game_font(),
			Vector2(16.0, vp.y - 20.0),
			tour_hint_text,
			HORIZONTAL_ALIGNMENT_CENTER,
			vp.x - 32.0,
			14,
			Color(1.0, 1.0, 1.0, pulse_a),
			Color.BLACK,
			1
		)

	# --- Optional F3 debug FPS ---
	if show_debug_fps:
		UiTheme.draw_outlined_string(self, UiTheme.get_game_font(), Vector2(8.0, vp.y - 8.0), "%d FPS" % Engine.get_frames_per_second(), HORIZONTAL_ALIGNMENT_LEFT, 120.0, 11, Color(0.95, 0.95, 0.35), Color.BLACK, 1)
