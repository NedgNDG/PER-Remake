class_name MenuRoot
extends Control

## Authentic 1-to-1 Playman Extreme Running menu system:
## - Silky-smooth 60..240 FPS animated PlaymanMenuCanvas (zero Control rebuild flicker!)
##   for Main Menu, Character Select, District Select (wavy Polaroid filmstrip + rival graffiti),
##   and Mission Select (bouncing mission icons + sliding sub-bar).
## - Uses bundled bold Cyrillic font (UiTheme.get_game_font()) with 4-way crisp pixel outline.
## - Exact GameEngine.java colors: #FF400E orange, #B8A9A3 concrete, #2A1815 highlight bar, #911E00 title.

signal start_single_mission(district_id: int, mission_idx: int)
signal start_multiplayer(district_id: int, mission_idx: int, players: Array)
signal close_options_only()
signal watch_ending_requested()

const ORANGE_BG := UiTheme.ORANGE_BG
const CONCRETE_BG := UiTheme.CONCRETE_BG
const BAR_DARK := UiTheme.BAR_DARK
const CARD_GRAY := UiTheme.CARD_GRAY
const TITLE_DARK := UiTheme.TITLE_DARK

const FPS_OPTIONS := [0, 60, 90, 120, 144, 240]
const ZOOM_OPTIONS := ["close", "normal", "wide"]
const TOD_OPTIONS := ["auto", "day", "sunset", "night"]
const TOUCH_OPTIONS := ["buttons", "left_handed", "dpad", "swipes"]
const BACKUP_FILE_PATH := "user://playman_backup.json"
const PRIMARY_SCREENS := ["main", "character", "districts", "missions", "multiplayer", "mp_results"]

var current_screen: String = "main"
var main_idx: int = 0
var selected_district: int = 0
var selected_mission: int = 0
var selected_move_id: int = 33
var selected_help_tab: int = 0
var mp_setup_mode: bool = false
var mp_player_count: int = 2
var mp_row: int = 0
var mp_players: Array[Dictionary] = []
var mp_edit_idx: int = -1
var mp_results_tab: int = 0
var options_overlay_mode: bool = false
var _last_mp_rankings: Array[Dictionary] = []
var _last_mp_tables: Dictionary = {}
var _mp_name_edit: LineEdit = null
var _backup_status: String = ""


static func character_head_sid(char_id: int) -> int:
	## Exact port of GameEngine.l_ri() (lines 7769-7793).
	## Playman (0) -> skin 1 -> sid 82; Blaise (1) -> skin 0 -> sid 81; Spike..Tung (2..9) -> 87..122
	match char_id:
		0: return 82
		1: return 81
		2: return 87
		3: return 92
		4: return 97
		5: return 102
		6: return 107
		7: return 112
		8: return 117
		9: return 122
		_: return 82

var _canvas: PlaymanMenuCanvas
var _content_root: Control
var _moves_scroll: TouchScrollContainer = null
var _move_buttons: Dictionary = {}
var _move_title_label: Label = null
var _move_preview: MovePreviewControl = null
var _move_desc_label: RichTextLabel = null
var _options_scroll_y: int = 0


class TouchScrollContainer extends ScrollContainer:
	var _active_touch_idx: int = -1
	var _dragging: bool = false
	var _drag_moved: bool = false
	var _press_pos: Vector2 = Vector2.ZERO
	var _last_y: float = 0.0
	var _velocity: float = 0.0
	var _suppress_until_ms: int = 0

	func _ready() -> void:
		horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		scroll_deadzone = 12
		follow_focus = false
		var vb := get_v_scroll_bar()
		if vb != null:
			vb.custom_minimum_size = Vector2(12, 0)
			var track := StyleBoxFlat.new()
			track.bg_color = Color(0.14, 0.09, 0.08, 0.75)
			track.corner_radius_top_left = 4
			track.corner_radius_top_right = 4
			track.corner_radius_bottom_left = 4
			track.corner_radius_bottom_right = 4
			var grab := StyleBoxFlat.new()
			grab.bg_color = MenuRoot.ORANGE_BG
			grab.corner_radius_top_left = 4
			grab.corner_radius_top_right = 4
			grab.corner_radius_bottom_left = 4
			grab.corner_radius_bottom_right = 4
			var grab_hl := grab.duplicate() as StyleBoxFlat
			grab_hl.bg_color = MenuRoot.ORANGE_BG.lightened(0.15)
			vb.add_theme_stylebox_override("scroll", track)
			vb.add_theme_stylebox_override("scroll_focus", track)
			vb.add_theme_stylebox_override("grabber", grab)
			vb.add_theme_stylebox_override("grabber_highlight", grab_hl)
			vb.add_theme_stylebox_override("grabber_pressed", grab_hl)

	func prepare_children(node: Node = null) -> void:
		var root_node: Node = self if node == null else node
		for child in root_node.get_children():
			if child is Control:
				if not (child is HSlider) and not (child is LineEdit) and not (child is VScrollBar):
					(child as Control).mouse_filter = Control.MOUSE_FILTER_PASS
			if not (child is HSlider) and not (child is LineEdit) and not (child is VScrollBar):
				prepare_children(child)

	func _max_scroll_y() -> int:
		var vb := get_v_scroll_bar()
		if vb == null:
			return 0
		return maxi(0, int(vb.max_value - vb.page))

	func _input(event: InputEvent) -> void:
		if not is_visible_in_tree():
			return
		if event is InputEventScreenTouch:
			var te := event as InputEventScreenTouch
			if te.pressed:
				if _active_touch_idx == -1 and get_global_rect().has_point(te.position):
					_active_touch_idx = te.index
					_dragging = true
					_drag_moved = false
					_press_pos = te.position
					_last_y = te.position.y
					_velocity = 0.0
			elif te.index == _active_touch_idx:
				var was_moved := _drag_moved
				_active_touch_idx = -1
				_dragging = false
				_drag_moved = false
				if was_moved:
					_suppress_until_ms = Time.get_ticks_msec() + 180
					get_viewport().set_input_as_handled()
		elif event is InputEventScreenDrag:
			var de := event as InputEventScreenDrag
			if de.index == _active_touch_idx and _dragging:
				if not _drag_moved and absf(de.position.y - _press_pos.y) >= 8.0:
					_drag_moved = true
					_suppress_until_ms = Time.get_ticks_msec() + 250
				if _drag_moved:
					var dy := de.position.y - _last_y
					scroll_vertical = clampi(scroll_vertical - int(roundf(dy)), 0, _max_scroll_y())
					_velocity = clampf(-dy * 60.0, -1800.0, 1800.0)
					get_viewport().set_input_as_handled()
				_last_y = de.position.y

	func _process(delta: float) -> void:
		if not _dragging and absf(_velocity) > 8.0:
			var max_y := _max_scroll_y()
			var next_y := scroll_vertical + int(roundf(_velocity * delta))
			if next_y <= 0 or next_y >= max_y:
				scroll_vertical = clampi(next_y, 0, max_y)
				_velocity = 0.0
			else:
				scroll_vertical = next_y
				_velocity *= exp(-8.0 * delta)

	func was_recently_dragged() -> bool:
		return _drag_moved or Time.get_ticks_msec() < _suppress_until_ms

	func scroll_to_control(ctrl: Control) -> void:
		if ctrl == null or not is_instance_valid(ctrl):
			return
		var top := int(ctrl.position.y)
		var bot := int(ctrl.position.y + ctrl.size.y)
		var view_h := int(size.y)
		if top < scroll_vertical:
			scroll_vertical = clampi(top, 0, _max_scroll_y())
		elif bot > scroll_vertical + view_h:
			scroll_vertical = clampi(bot - view_h, 0, _max_scroll_y())


class MovePreviewControl extends Control:
	signal swipe_step(delta: int)

	var move_index: int = 0
	var character_id: int = 0
	var _poses: PackedInt32Array = PackedInt32Array()
	var _bbox: Rect2 = Rect2(20, 20, 50, 60)
	var _anim_ms: float = 0.0
	var _swipe_touch_idx: int = -1
	var _swipe_start: Vector2 = Vector2.ZERO
	var _swipe_fired: bool = false

	func _ready() -> void:
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_STOP

	func set_move(mid: int, cid: int) -> void:
		move_index = clampi(mid - 33, 0, 19)
		character_id = clampi(cid, 0, RunnerSkeleton.CHARACTER_COUNT - 1)
		var def := AssetDb.get_move_def(move_index)
		_poses = def.get("poses", PackedInt32Array())
		_bbox = def.get("bbox", Rect2(20, 20, 50, 60))
		_anim_ms = 0.0
		queue_redraw()

	func get_computed_draw_scale() -> float:
		var pad := 8.0
		var avail_w := maxf(16.0, size.x - pad * 2.0)
		var avail_h := maxf(16.0, size.y - pad * 2.0)
		var extra_h := 6.0 if move_index == 17 else 0.0
		var bw := maxf(1.0, _bbox.size.x + 8.0)
		var bh := maxf(1.0, _bbox.size.y + 8.0 + extra_h)
		var fit := minf(avail_w / bw, avail_h / bh)
		return clampf(fit, 0.75, 2.0)

	func _skin_override(cmd: int, params: PackedInt32Array) -> int:
		if (cmd >> 8) != 1:
			return int(params[2])
		var raw_ref := int(params[2])
		if raw_ref < 0:
			return raw_ref
		var sid := raw_ref >> 3
		var xform := raw_ref & 7
		var skin_id := (1 - character_id) if (character_id == 0 or character_id == 1) else character_id
		if skin_id > 0:
			var r_idx := skin_id - 1
			if sid >= 25 and sid <= 29:
				return ((82 + r_idx * 5 + (sid - 25)) << 3) | xform
			if r_idx in [0, 1, 3, 6, 8]:
				if sid >= 34 and sid <= 38:
					return ((127 + (sid - 34)) << 3) | xform
				if sid >= 57 and sid <= 61:
					return ((132 + (sid - 57)) << 3) | xform
			if sid >= 13 and sid <= 16:
				return -1
		return raw_ref

	func _process(delta: float) -> void:
		_anim_ms += clampf(delta, 0.0, 0.05) * 1000.0
		queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventScreenTouch:
			var te := event as InputEventScreenTouch
			if te.pressed:
				if _swipe_touch_idx == -1:
					_swipe_touch_idx = te.index
					_swipe_start = te.position
					_swipe_fired = false
			elif te.index == _swipe_touch_idx:
				_swipe_touch_idx = -1
				_swipe_fired = false
		elif event is InputEventScreenDrag:
			var de := event as InputEventScreenDrag
			if de.index == _swipe_touch_idx and not _swipe_fired:
				var dx := de.position.x - _swipe_start.x
				var dy := de.position.y - _swipe_start.y
				if absf(dx) >= 36.0 and absf(dx) > absf(dy) * 1.4:
					_swipe_fired = true
					swipe_step.emit(-1 if dx > 0.0 else 1)
					accept_event()

	func _draw() -> void:
		var stage := Rect2(Vector2.ZERO, size)
		draw_rect(stage, Color(0.11, 0.08, 0.09, 0.55), true)
		draw_rect(stage.grow(-0.5), Color(1.0, 1.0, 1.0, 0.16), false, 1.0)
		if _poses.is_empty():
			return
		var cnt := _poses.size()
		var tick_f := _anim_ms / 128.0
		var idx_a := int(floorf(tick_f)) % cnt
		var idx_b := (idx_a + 1) % cnt
		var w := tick_f - floorf(tick_f)
		var pose_a := int(_poses[idx_a])
		var pose_b := int(_poses[idx_b])
		var slide_y := 0.0
		if move_index == 17 and AssetDb.sin_lut_1024.size() >= 512:
			slide_y = float(AssetDb.sin_lut_1024[(int(_anim_ms) << 1) & 511]) * 48.0 / 32768.0
		var s := get_computed_draw_scale()
		var center_local := _bbox.position + _bbox.size * 0.5
		var origin := (size * 0.5 - center_local * s + Vector2(0.0, slide_y * s)).round()
		draw_set_transform(origin, 0.0, Vector2(s, s))
		KSceneRenderer.draw_object_interp(self, 0, pose_a, pose_b, w, Vector2.ZERO, 20, false, Rect2(), _skin_override)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


class PlaymanMenuCanvas extends Control:
	var owner_menu: MenuRoot
	var screen_name: String = "main"
	var anim_time: float = 0.0

	# Smooth animation states (zero rebuild flicker!)
	var main_bar_y: float = 0.0
	var main_bar_init: bool = false
	var char_pop: float = 1.0
	var cam_x: float = 0.0
	var cam_y: float = 0.0
	var cam_init: bool = false
	var polaroid_alpha: float = 1.0
	var sub_slide_x: float = 0.0
	var sub_slide_dir: float = 1.0
	var marquee_time: float = 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS

	func trigger_slide(dir: float) -> void:
		sub_slide_dir = 1.0 if dir >= 0.0 else -1.0
		sub_slide_x = 1.0
		marquee_time = 0.0

	func trigger_char_pop() -> void:
		char_pop = 0.0

	func _polaroid_pos(d: int) -> Vector2:
		# Exact staggered wavy offsets matching GameEngine.as() (lines 7902-7905)
		var h_off := ((d * 431) >> 1)
		if h_off < 0:
			h_off = -h_off
		return Vector2(float(d * 128), float((d / 3) % 2) * 38.0 + float(h_off % 19))

	func _process(delta: float) -> void:
		anim_time += delta
		marquee_time += delta
		if not visible:
			return
		var dt := clampf(delta, 0.0, 0.05)
		var smooth_fast := 1.0 - exp(-18.0 * dt)
		var smooth_cam := 1.0 - exp(-10.0 * dt)

		sub_slide_x = lerpf(sub_slide_x, 0.0, smooth_fast)
		if absf(sub_slide_x) < 0.002:
			sub_slide_x = 0.0
		char_pop = lerpf(char_pop, 1.0, 1.0 - exp(-14.0 * dt))

		var target_pa := 1.0 if screen_name == "districts" else 0.0
		polaroid_alpha = lerpf(polaroid_alpha, target_pa, 1.0 - exp(-12.0 * dt))

		if screen_name == "districts" or screen_name == "missions":
			var tgt := _polaroid_pos(owner_menu.selected_district)
			if not cam_init:
				cam_x = tgt.x
				cam_y = tgt.y
				cam_init = true
			else:
				cam_x = lerpf(cam_x, tgt.x, smooth_cam)
				cam_y = lerpf(cam_y, tgt.y, smooth_cam)

		queue_redraw()

	func _mission_icon_sid(dist_id: int, m_idx: int, completed: bool, m_count: int) -> int:
		# Exact port of GameEngine.a_ri(dist, m, completed) (lines 5150-5162)
		if dist_id == 0:
			if m_idx < 2:
				return 142 if completed else 141
			return (146 + (m_idx - 2) * 2) if completed else (145 + (m_idx - 2) * 2)
		elif m_count == 4:
			return (144 + m_idx * 2) if completed else (143 + m_idx * 2)
		return (146 + m_idx * 2) if completed else (145 + m_idx * 2)

	func _is_mission_done(dist_id: int, m_idx: int) -> bool:
		var rec := SaveManager.get_record((dist_id * 5 + m_idx) * 2)
		return int(rec.get("flags", 0)) != 0

	func _draw_orange_header(title: String, font: Font) -> float:
		var w := size.x
		var bh := 24.0
		draw_rect(Rect2(0, 0, w, bh), MenuRoot.ORANGE_BG, true)
		draw_rect(Rect2(0, bh - 1.0, w, 1.0), MenuRoot.BAR_DARK, true)
		draw_string(font, Vector2(0, 17.0), title.to_upper(), HORIZONTAL_ALIGNMENT_CENTER, w, 14, MenuRoot.TITLE_DARK)
		return bh

	func _draw_sub_bar(y: float, label_txt: String, is_orange: bool, show_arrows: bool, has_prev: bool, has_next: bool, font: Font, slide_enabled: bool = true) -> float:
		var w := size.x
		var bh := 22.0
		var bg := MenuRoot.ORANGE_BG if is_orange else MenuRoot.BAR_DARK
		var border := MenuRoot.BAR_DARK if is_orange else Color.WHITE
		draw_rect(Rect2(0, y, w, bh), bg, true)
		draw_rect(Rect2(0, y - 1.0, w, 1.0), border, true)
		draw_rect(Rect2(0, y + bh - 1.0, w, 1.0), border, true)

		var sx := 0.0
		if slide_enabled and sub_slide_x > 0.0:
			sx = sub_slide_dir * sub_slide_x * w * 0.45

		UiTheme.draw_outlined_string(self, font, Vector2(sx, y + 16.0), label_txt, HORIZONTAL_ALIGNMENT_CENTER, w, 13, Color.WHITE, Color.BLACK, 1)

		if show_arrows:
			var blink := (int(anim_time * 3.2) & 1) == 0
			var alpha := 1.0 if blink else 0.35
			var col := Color(1, 1, 1, alpha)
			var arrow_span := minf(w * 0.46, 200.0)
			var cx := w * 0.5
			var ay := y + bh * 0.5
			if has_prev:
				AssetDb.draw_sprite(self, 162, Vector2(cx - arrow_span, ay), 3, 4, col)
			if has_next:
				AssetDb.draw_sprite(self, 162, Vector2(cx + arrow_span, ay), 3, 0, col)
		return y + bh

	func _draw_softkeys(left_txt: String, right_txt: String, font: Font, left_enabled: bool = true) -> void:
		var w := size.x
		var h := size.y
		var bar_h := 26.0
		draw_rect(Rect2(0, h - bar_h, w, bar_h), Color(0.10, 0.06, 0.05, 0.72), true)
		draw_rect(Rect2(0, h - bar_h, w, 1.0), Color(1, 1, 1, 0.35), true)
		if not left_txt.is_empty():
			var lc := Color.WHITE if left_enabled else Color(0.6, 0.6, 0.6, 0.7)
			UiTheme.draw_outlined_string(self, font, Vector2(14.0, h - 8.0), left_txt, HORIZONTAL_ALIGNMENT_LEFT, 220.0, 14, lc, Color.BLACK, 1)
		if not right_txt.is_empty():
			UiTheme.draw_outlined_string(self, font, Vector2(w - 234.0, h - 8.0), right_txt, HORIZONTAL_ALIGNMENT_RIGHT, 220.0, 14, Color.WHITE, Color.BLACK, 1)

	func _draw_wrapped_outlined(font: Font, rect: Rect2, text_val: String, font_size: int, color: Color, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_CENTER) -> void:
		var words := text_val.split(" ")
		var lines: Array[String] = []
		var cur := ""
		for w_str in words:
			var cand := w_str if cur.is_empty() else (cur + " " + w_str)
			if font.get_string_size(cand, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= rect.size.x:
				cur = cand
			else:
				if not cur.is_empty():
					lines.append(cur)
				cur = w_str
		if not cur.is_empty():
			lines.append(cur)
		var lh := float(font_size) + 4.0
		var total_h := float(lines.size()) * lh
		var y := rect.position.y + maxf(0.0, (rect.size.y - total_h) * 0.5) + float(font_size)
		for ln in lines:
			UiTheme.draw_outlined_string(self, font, Vector2(rect.position.x, y), ln, align, rect.size.x, font_size, color, Color.BLACK, 1)
			y += lh

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var font := UiTheme.get_game_font()
		var is_orange := (screen_name == "main")
		draw_rect(Rect2(0, 0, w, h), MenuRoot.ORANGE_BG if is_orange else MenuRoot.CONCRETE_BG, true)

		# Subtle skyscraper silhouette bottom-right (exact GameEngine.ar())
		AssetDb.draw_sprite(self, 154 if is_orange else 153, Vector2(w, h), 40, 0)

		if screen_name == "main":
			_draw_main_menu(font, w, h)
		elif screen_name == "character":
			_draw_character_select(font, w, h)
		elif screen_name == "districts" or screen_name == "missions":
			_draw_districts_and_missions(font, w, h)
		elif screen_name == "multiplayer":
			_draw_multiplayer(font, w, h)
		elif screen_name == "mp_results":
			_draw_mp_results(font, w, h)

	func _main_menu_items() -> Array[String]:
		var items: Array[String] = [
			LocaleManager.tr_id(22),
			LocaleManager.tr_id(23),
			LocaleManager.tr_id(87),
			LocaleManager.tr_id(141),
			LocaleManager.tr_id(12),
			LocaleManager.tr_id(143),
			LocaleManager.tr_id(142),
		]
		if SaveManager != null and SaveManager.are_all_missions_completed():
			items.append(LocaleManager.tr_id(159))
		items.append(LocaleManager.tr_id(8))
		return items

	func _main_menu_metrics() -> Dictionary:
		var cnt := _main_menu_items().size()
		var row_h := 28.0 if cnt <= 8 else 25.0
		var top_y := maxf(54.0, (size.y - row_h * float(cnt)) * 0.5 + 8.0)
		return {"row_h": row_h, "top_y": top_y, "count": cnt}

	func _draw_main_menu(font: Font, w: float, _h: float) -> void:
		# Exact GameEngine.ar() logos
		AssetDb.draw_sprite(self, 155, Vector2(4, 4), 20, 1)
		AssetDb.draw_sprite(self, 156, Vector2(4, 134), 20, 1)
		AssetDb.draw_sprite(self, 157, Vector2(54, 4), 20, 0)

		var items := _main_menu_items()
		var met := _main_menu_metrics()
		var row_h := float(met["row_h"])
		var top_y := float(met["top_y"])
		var target_y := top_y + float(owner_menu.main_idx) * row_h

		if not main_bar_init:
			main_bar_y = target_y
			main_bar_init = true
		else:
			var dt := get_process_delta_time()
			main_bar_y = lerpf(main_bar_y, target_y, 1.0 - exp(-22.0 * minf(dt, 0.05)))

		# Full-width dark charcoal highlight bar (exact GameEngine.ar() lines 7729-7731)
		draw_rect(Rect2(0, main_bar_y, w, row_h), MenuRoot.BAR_DARK, true)
		draw_rect(Rect2(0, main_bar_y, w, 1.0), Color.WHITE, true)
		draw_rect(Rect2(0, main_bar_y + row_h - 1.0, w, 1.0), Color.WHITE, true)

		var tx := 0.0
		var tw := w
		for i in range(items.size()):
			var ry := top_y + float(i) * row_h
			var is_sel := (i == owner_menu.main_idx)
			var col := Color.WHITE if not is_sel else Color(1.0, 0.90, 0.72, 1.0)
			UiTheme.draw_outlined_string(self, font, Vector2(tx, ry + 19.0), items[i], HORIZONTAL_ALIGNMENT_CENTER, tw, 15, col, Color.BLACK, 1)

	func _draw_character_select(font: Font, w: float, h: float) -> void:
		var sel := int(SaveManager.get_setting("selected_character", 0))
		var y := _draw_orange_header(LocaleManager.tr_id(132), font)
		var char_name := RunnerSkeleton.get_character_name(sel)
		y = _draw_sub_bar(y, char_name, false, true, sel > 0, sel < 1, font, true)

		var cx := w * 0.5
		var cy := y + (h - y - 102.0) * 0.45
		var pop_scale := 1.0 + sin(char_pop * PI) * 0.08
		var is_playman := (sel == 0)

		# Playman on LEFT (exact GameEngine.aq(): sid 159 active / 161 dim, graffiti 67)
		if is_playman:
			AssetDb.draw_sprite(self, 67, Vector2(cx - 72.0, cy + 50.0), 3, 0)
			draw_set_transform(Vector2(cx - 72.0, cy - 2.0), 0.0, Vector2(pop_scale, pop_scale))
			AssetDb.draw_sprite(self, 159, Vector2.ZERO, 3, 0)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			AssetDb.draw_sprite(self, 160, Vector2(cx + 72.0, cy + 4.0), 3, 0)
		else:
			AssetDb.draw_sprite(self, 161, Vector2(cx - 72.0, cy + 4.0), 3, 0)
			AssetDb.draw_sprite(self, 66, Vector2(cx + 72.0, cy + 50.0), 3, 0)
			draw_set_transform(Vector2(cx + 72.0, cy - 2.0), 0.0, Vector2(pop_scale, pop_scale))
			AssetDb.draw_sprite(self, 158, Vector2.ZERO, 3, 0)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

		# Bio directly on concrete with crisp pixel outline (exact GameEngine.aq())
		var bio_y := cy + 72.0
		var bio_h := maxf(34.0, h - bio_y - 30.0)
		_draw_wrapped_outlined(font, Rect2(26.0, bio_y, w - 52.0, bio_h), LocaleManager.tr_id(130 + sel), 12, Color.WHITE)
		_draw_softkeys(LocaleManager.tr_id(5), LocaleManager.tr_id(6), font, true)

	func _strip_tags(txt: String) -> String:
		var rx := RegEx.new()
		rx.compile("\\[[^\\]]*\\]")
		return rx.sub(txt, "", true).strip_edges()

	func _draw_districts_and_missions(font: Font, w: float, h: float) -> void:
		var sel_d := owner_menu.selected_district
		var sel_m := owner_menu.selected_mission
		var dc := AssetDb.get_district_count()
		if dc <= 0:
			return
		var summ: Dictionary = AssetDb.districts_summary[sel_d]
		var d_name := LocaleManager.tr_id(int(summ["name_string_id"]))
		var unlocked := owner_menu._is_district_accessible(sel_d)
		var m_count := int(summ.get("mission_count", 3))
		var dd := AssetDb.get_district(sel_d)
		var missions: Array = dd.get("missions", [])
		var selectable := owner_menu._get_selectable_mission_indices(sel_d)
		var sel_pos := maxi(0, selectable.find(sel_m))
		var is_missions := (screen_name == "missions")

		# 1. Draw staggered wavy Polaroid filmstrip FIRST (under headers, exact GameEngine.F(5)!)
		if polaroid_alpha > 0.02:
			var p_mod := Color(1, 1, 1, polaroid_alpha)
			var cx := w * 0.5
			var base_y := 134.0
			var rival_tag_idx := 0
			for d in range(dc):
				var ppos := _polaroid_pos(d)
				var d_summ: Dictionary = AssetDb.districts_summary[d]
				var d_unl := owner_menu._is_district_accessible(d)
				var sid := (164 + d) if d_unl else 163
				var ssz := AssetDb.get_sprite_size(sid, 0)
				var iw := float(ssz.x)
				var ih := float(ssz.y)
				var px := ppos.x + (cx - cam_x) - iw * 0.5
				var py := ppos.y - cam_y + base_y - ih * 0.5
				if int(d_summ.get("mission_count", 3)) > 3:
					var tag_sid := 66 + rival_tag_idx + 2
					if px > -140.0 and px < w + 80.0:
						AssetDb.draw_sprite(self, tag_sid, Vector2(px, py + ih * 1.48), 20, 0, p_mod)
					rival_tag_idx += 1
				if px < -iw - 24.0 or px > w + 24.0:
					continue
				# Drop shadow + white Polaroid frame + inner grey border (exact lines 7194-7199)
				var fw := iw + iw * 0.125
				var fh := ih + ih * 0.333
				var fx := px - iw * 0.0625
				var fy := py - ih * 0.0625
				draw_rect(Rect2(fx - 1.0, fy - 1.0, fw + 3.0, fh + 3.0), Color(0.60, 0.60, 0.60, polaroid_alpha), true)
				draw_rect(Rect2(fx, fy, fw, fh), Color(1.0, 1.0, 1.0, polaroid_alpha), true)
				draw_rect(Rect2(px - 1.0, py - 1.0, iw + 2.0, ih + 2.0), Color(0.60, 0.60, 0.60, polaroid_alpha), true)
				AssetDb.draw_sprite(self, sid, Vector2(px, py), 20, 0, p_mod)
				draw_string(font, Vector2(fx + 5.0, fy + fh - 4.0), "%02d" % (d + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.16, 0.10, 0.08, polaroid_alpha))

		# 2. Exact 2-row or 3-row header
		var y := 0.0
		if not is_missions:
			y = _draw_orange_header(LocaleManager.tr_id(92), font)
			y = _draw_sub_bar(y, d_name, false, true, sel_d > 0, sel_d < dc - 1, font, true)
		else:
			y = _draw_orange_header(LocaleManager.tr_id(93), font)
			y = _draw_sub_bar(y, d_name, true, false, false, false, font, false)
			var m_data: Dictionary = missions[clampi(sel_m, 0, maxi(0, missions.size() - 1))] if not missions.is_empty() else {}
			var m_mode := int(m_data.get("mode", 0))
			var m_title := LocaleManager.tr_id(118 + m_mode)
			y = _draw_sub_bar(y, m_title, false, true, sel_pos > 0, sel_pos < selectable.size() - 1, font, true)

		# 3. Mission Icons Strip (exact GameEngine.e() lines 6922-6945!)
		var display_indices: Array[int] = []
		if is_missions:
			display_indices = selectable
		else:
			for mi_all in range(m_count):
				display_indices.append(mi_all)
		var icon_y := (y + 8.0) if not is_missions else (y + 38.0)
		var icon_spacing := 34.0 if not is_missions else 48.0
		var total_w := float(display_indices.size()) * icon_spacing
		var icon_slide_x := 0.0
		if not is_missions and sub_slide_x > 0.0:
			icon_slide_x = sub_slide_dir * sub_slide_x * w * 0.5
		var start_x := w * 0.5 - total_w * 0.5 + icon_spacing * 0.5 + icon_slide_x

		for di in range(display_indices.size()):
			var mi := display_indices[di]
			var done := _is_mission_done(sel_d, mi)
			var isid := _mission_icon_sid(sel_d, mi, done, m_count)
			var iy := icon_y
			if is_missions and mi == sel_m:
				iy -= absf(sin(anim_time * 5.2)) * 8.0
			var ix := start_x + float(di) * icon_spacing
			if is_missions and mi == sel_m:
				draw_rect(Rect2(ix - 20.0, icon_y - 6.0, 40.0, 42.0), Color(1, 1, 1, 0.25), true)
				draw_rect(Rect2(ix - 20.0, icon_y - 6.0, 40.0, 42.0), MenuRoot.ORANGE_BG, false, 2.0)
			AssetDb.draw_sprite(self, isid, Vector2(ix, iy), 17, 0)

		# 4. Description / Records footer + Softkeys
		if not is_missions:
			var need := int(summ.get("unlock_missions", 0))
			var done_total := SaveManager.get_completed_missions_count()
			var desc := LocaleManager.tr_id(106 + sel_d) if unlocked else LocaleManager.tr_id(134, [maxi(1, need - done_total)])
			draw_rect(Rect2(0, h - 78.0, w, 52.0), Color(0.16, 0.10, 0.08, 0.72), true)
			_draw_wrapped_outlined(font, Rect2(20.0, h - 74.0, w - 40.0, 44.0), desc, 12, Color.WHITE)
			_draw_softkeys(LocaleManager.tr_id(5), LocaleManager.tr_id(6), font, unlocked)
		else:
			var rec_sc := SaveManager.get_record((sel_d * 5 + sel_m) * 2)
			var rec_tm := SaveManager.get_record((sel_d * 5 + sel_m) * 2 + 1)
			var time_lbl := _strip_tags(LocaleManager.tr_id(192, [""])).trim_suffix(":").strip_edges()
			if time_lbl.is_empty():
				time_lbl = "Время"
			var rec_line := "%s: %d   |   %s: %s" % [
				LocaleManager.tr_id(151), int(rec_sc.get("value", 0)),
				time_lbl,
				MissionManager.format_time_ms(absi(int(rec_tm.get("value", 0)))) if int(rec_tm.get("flags", 0)) != 0 else "--:--.--"
			]
			var m_data2: Dictionary = missions[clampi(sel_m, 0, maxi(0, missions.size() - 1))] if not missions.is_empty() else {}
			var m_mode2 := int(m_data2.get("mode", 0))
			var hint_txt := ""
			match m_mode2:
				0: hint_txt = _strip_tags(LocaleManager.tr_id(89))
				1: hint_txt = _strip_tags(LocaleManager.tr_id(90))
				2: hint_txt = _strip_tags(LocaleManager.tr_id(91))
				3: hint_txt = _strip_tags(LocaleManager.tr_id(88))
				_: hint_txt = ""
			var box_h := 56.0 if hint_txt.is_empty() else 78.0
			draw_rect(Rect2(0, h - 26.0 - box_h, w, box_h), Color(0.16, 0.10, 0.08, 0.78), true)
			var rec_y := (h - 26.0 - box_h * 0.5 + 5.0) if hint_txt.is_empty() else (h - 82.0)
			UiTheme.draw_outlined_string(self, font, Vector2(0, rec_y), rec_line, HORIZONTAL_ALIGNMENT_CENTER, w, 13, Color(1.0, 0.85, 0.25), Color.BLACK, 1)
			if not hint_txt.is_empty():
				_draw_wrapped_outlined(font, Rect2(24.0, h - 72.0, w - 48.0, 40.0), hint_txt, 12, Color.WHITE)
			_draw_softkeys(LocaleManager.tr_id(146), LocaleManager.tr_id(6), font, true)

	func _mp_metrics() -> Dictionary:
		var top_y := 28.0
		var bottom_y := size.y - 30.0
		var row_h := 26.0
		var vis := maxi(3, int(floorf((bottom_y - top_y) / row_h)))
		var first := 0
		if owner_menu.mp_row >= vis:
			first = owner_menu.mp_row - vis + 1
		return {"top_y": top_y, "bottom_y": bottom_y, "row_h": row_h, "vis": vis, "first": first}

	func _draw_multiplayer(font: Font, w: float, _h: float) -> void:
		_draw_orange_header(LocaleManager.tr_id(23), font)
		var met := _mp_metrics()
		var top_y := float(met["top_y"])
		var row_h := float(met["row_h"])
		var vis := int(met["vis"])
		var first := int(met["first"])
		var cx := w * 0.5
		var blink := (int(anim_time * 3.2) & 1) == 0
		var arrow_col := Color(1.0, 1.0, 1.0, 1.0 if blink else 0.35)
		var name_x := maxf(20.0, cx - 210.0)
		var head_x := minf(w - 118.0, cx + 92.0)
		var cnt := owner_menu.mp_player_count

		for r in range(first, mini(10, first + vis)):
			var ry := top_y + float(r - first) * row_h
			var is_sel := (r == owner_menu.mp_row and owner_menu.mp_edit_idx < 0)
			if is_sel:
				var bar_col := MenuRoot.BAR_DARK if r == 0 else Color(0.443, 0.380, 0.361, 1.0)
				draw_rect(Rect2(0.0, ry, w, row_h - 1.0), bar_col, true)
				draw_rect(Rect2(0.0, ry, w, 1.0), Color.WHITE, true)
				draw_rect(Rect2(0.0, ry + row_h - 2.0, w, 1.0), Color.WHITE, true)

			if r == 0:
				var col0 := Color(1.0, 0.90, 0.72, 1.0) if is_sel else Color.WHITE
				UiTheme.draw_outlined_string(self, font, Vector2(0.0, ry + 18.0), LocaleManager.tr_id(27), HORIZONTAL_ALIGNMENT_CENTER, w, 14, col0, Color.BLACK, 1)
			elif r == 1:
				if is_sel:
					if cnt > 2:
						AssetDb.draw_sprite(self, 162, Vector2(cx - 118.0, ry + row_h * 0.5), 3, 4, arrow_col)
					if cnt < 8:
						AssetDb.draw_sprite(self, 162, Vector2(cx + 118.0, ry + row_h * 0.5), 3, 0, arrow_col)
				UiTheme.draw_outlined_string(self, font, Vector2(0.0, ry + 18.0), LocaleManager.tr_id(148, [cnt]), HORIZONTAL_ALIGNMENT_CENTER, w, 13, Color.WHITE, Color.BLACK, 1)
			else:
				var pi := r - 2
				var active := pi < cnt
				var txt_col := Color.WHITE if active else Color(0.44, 0.38, 0.36, 0.72)
				var pname := owner_menu.get_mp_player_display_name(pi)
				if active:
					UiTheme.draw_outlined_string(self, font, Vector2(name_x, ry + 18.0), "%d. %s" % [pi + 1, pname], HORIZONTAL_ALIGNMENT_LEFT, head_x - name_x - 32.0, 13, txt_col, Color.BLACK, 1)
					var cid := int(owner_menu.mp_players[pi].get("char_id", pi))
					AssetDb.draw_sprite(self, MenuRoot.character_head_sid(cid), Vector2(head_x, ry + row_h * 0.5 - 1.0), 3, 0)
					var cname := RunnerSkeleton.get_character_name(cid)
					UiTheme.draw_outlined_string(self, font, Vector2(head_x + 40.0, ry + 17.0), cname, HORIZONTAL_ALIGNMENT_LEFT, w - (head_x + 48.0), 11, Color(1.0, 0.92, 0.72, 1.0), Color.BLACK, 1)
					if is_sel:
						if cid > 0:
							AssetDb.draw_sprite(self, 162, Vector2(head_x - 24.0, ry + row_h * 0.5), 3, 4, arrow_col)
						if cid < 9:
							AssetDb.draw_sprite(self, 162, Vector2(head_x + 24.0, ry + row_h * 0.5), 3, 0, arrow_col)
				else:
					draw_string(font, Vector2(name_x, ry + 18.0), "%d. %s" % [pi + 1, pname], HORIZONTAL_ALIGNMENT_LEFT, head_x - name_x, 12, txt_col)

		var left_lbl := ""
		var left_on := true
		if owner_menu.mp_row == 0:
			left_lbl = LocaleManager.tr_id(5)
		elif owner_menu.mp_row >= 2:
			left_lbl = LocaleManager.tr_id(7)
			left_on = (owner_menu.mp_row - 2) < cnt
		_draw_softkeys(left_lbl, LocaleManager.tr_id(6), font, left_on)

	func _draw_mp_results(font: Font, w: float, _h: float) -> void:
		var tab := clampi(owner_menu.mp_results_tab, 0, 2)
		var tab_titles := [LocaleManager.tr_id(150), LocaleManager.tr_id(151), LocaleManager.tr_id(152)]
		var y := _draw_orange_header(LocaleManager.tr_id(149), font)
		y = _draw_sub_bar(y, str(tab_titles[tab]), false, true, tab > 0, tab < 2, font, true)

		var key := "time" if tab == 0 else ("score" if tab == 1 else "overall")
		var rows: Array = owner_menu._last_mp_tables.get(key, [])
		var row_h := 30.0
		var top_y := y + 4.0
		var cx := w * 0.5
		var table_left := maxf(20.0, cx - 230.0)
		var table_right := minf(w - 20.0, cx + 230.0)
		var head_x := table_left + 48.0
		var name_x := table_left + 68.0
		var pts_x := table_right - 56.0
		var val_x := pts_x - 168.0

		for i in range(rows.size()):
			var entry: Dictionary = rows[i]
			var ry := top_y + float(i) * row_h
			var bg := Color(0.576, 0.514, 0.486, 1.0) if (i & 1) == 0 else MenuRoot.CONCRETE_BG
			draw_rect(Rect2(0.0, ry, w, row_h), bg, true)
			if i > 0:
				draw_rect(Rect2(0.0, ry, w, 1.0), Color.WHITE, true)

			var rk := int(entry.get("rank", i + 1))
			var is_first := (rk == 1 and not bool(entry.get("disqualified", false)))
			var rk_col := Color(1.0, 0.85, 0.25, 1.0) if is_first else Color.WHITE
			UiTheme.draw_outlined_string(self, font, Vector2(table_left, ry + 20.0), "%d." % rk, HORIZONTAL_ALIGNMENT_RIGHT, 30.0, 13, rk_col, Color.BLACK, 1)
			AssetDb.draw_sprite(self, MenuRoot.character_head_sid(int(entry.get("char_id", 0))), Vector2(head_x, ry + row_h * 0.5), 3, 0)
			UiTheme.draw_outlined_string(self, font, Vector2(name_x, ry + 20.0), str(entry.get("name", "")), HORIZONTAL_ALIGNMENT_LEFT, val_x - name_x - 8.0, 13, Color.WHITE, Color.BLACK, 1)

			var dq := bool(entry.get("disqualified", false))
			if tab == 0:
				var vt := LocaleManager.tr_id(155) if dq else MissionManager.format_time_ms(int(entry.get("time_ms", 0)))
				var vc := Color(1.0, 0.48, 0.42, 1.0) if dq else Color.WHITE
				UiTheme.draw_outlined_string(self, font, Vector2(val_x, ry + 20.0), vt, HORIZONTAL_ALIGNMENT_RIGHT, 160.0, 12, vc, Color.BLACK, 1)
				UiTheme.draw_outlined_string(self, font, Vector2(pts_x, ry + 20.0), "+%d" % int(entry.get("points", 0)), HORIZONTAL_ALIGNMENT_RIGHT, 56.0, 13, Color(1.0, 0.88, 0.30, 1.0), Color.BLACK, 1)
			elif tab == 1:
				var vt := LocaleManager.tr_id(155) if dq else str(int(entry.get("score", 0)))
				var vc := Color(1.0, 0.48, 0.42, 1.0) if dq else Color.WHITE
				UiTheme.draw_outlined_string(self, font, Vector2(val_x, ry + 20.0), vt, HORIZONTAL_ALIGNMENT_RIGHT, 160.0, 12, vc, Color.BLACK, 1)
				UiTheme.draw_outlined_string(self, font, Vector2(pts_x, ry + 20.0), "+%d" % int(entry.get("points", 0)), HORIZONTAL_ALIGNMENT_RIGHT, 56.0, 13, Color(1.0, 0.88, 0.30, 1.0), Color.BLACK, 1)
			else:
				var tot := int(entry.get("points", entry.get("rank_points", 0)))
				var tc := Color(1.0, 0.88, 0.25, 1.0) if is_first else Color.WHITE
				UiTheme.draw_outlined_string(self, font, Vector2(pts_x - 24.0, ry + 20.0), "%d" % tot, HORIZONTAL_ALIGNMENT_RIGHT, 80.0, 15, tc, Color.BLACK, 1)

		var left_txt := LocaleManager.tr_id(147) if tab < 2 else LocaleManager.tr_id(26)
		_draw_softkeys(left_txt, LocaleManager.tr_id(6), font, true)

	func _gui_input(event: InputEvent) -> void:
		if not visible or owner_menu == null or owner_menu.mp_edit_idx >= 0:
			return
		var w := size.x
		var h := size.y
		if event is InputEventMouseMotion:
			var mp := (event as InputEventMouseMotion).position
			if screen_name == "main":
				var met := _main_menu_metrics()
				var idx := int(floorf((mp.y - float(met["top_y"])) / float(met["row_h"])))
				var cnt_m := int(met.get("count", 8))
				if idx >= 0 and idx < cnt_m:
					owner_menu.main_idx = idx
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
				return
			var p := mb.position
			if screen_name == "main":
				var met := _main_menu_metrics()
				var idx := int(floorf((p.y - float(met["top_y"])) / float(met["row_h"])))
				var cnt_m := int(met.get("count", 8))
				if idx >= 0 and idx < cnt_m:
					owner_menu.main_idx = idx
					owner_menu._activate_main_item(idx)
			elif p.y >= h - 28.0:
				# Softkey bar
				if p.x < w * 0.5:
					owner_menu._confirm_current_primary()
				else:
					owner_menu._back_current_primary()
			elif screen_name == "character":
				var cur := int(SaveManager.get_setting("selected_character", 0))
				var want := 0 if p.x < w * 0.5 else 1
				if want == cur:
					owner_menu.open_screen("districts")
				else:
					SaveManager.set_setting("selected_character", want)
					trigger_slide(1.0 if want > cur else -1.0)
					trigger_char_pop()
			elif screen_name == "districts":
				if p.x < w * 0.34:
					owner_menu._step_district(-1)
				elif p.x > w * 0.66:
					owner_menu._step_district(1)
				else:
					owner_menu._confirm_current_primary()
			elif screen_name == "missions":
				var selectable := owner_menu._get_selectable_mission_indices(owner_menu.selected_district)
				var d_cnt := selectable.size()
				if p.y >= 90.0 and p.y <= 165.0 and d_cnt > 0:
					var sp := 48.0
					var sx := w * 0.5 - float(d_cnt) * sp * 0.5
					var di := int(floorf((p.x - sx) / sp))
					if di >= 0 and di < d_cnt:
						var mi := selectable[di]
						if mi == owner_menu.selected_mission:
							owner_menu._confirm_current_primary()
						else:
							var dir := 1.0 if mi > owner_menu.selected_mission else -1.0
							owner_menu.selected_mission = mi
							trigger_slide(dir)
						return
				if p.x < w * 0.34:
					owner_menu._step_mission(-1)
				elif p.x > w * 0.66:
					owner_menu._step_mission(1)
				else:
					owner_menu._confirm_current_primary()
			elif screen_name == "multiplayer":
				var met_m := _mp_metrics()
				var top_y := float(met_m["top_y"])
				var row_h := float(met_m["row_h"])
				var first := int(met_m["first"])
				var clicked_r := first + int(floorf((p.y - top_y) / row_h))
				var max_r := owner_menu.mp_player_count + 1
				if clicked_r >= 0 and clicked_r <= max_r:
					var cx := w * 0.5
					owner_menu.mp_row = clicked_r
					if clicked_r == 0:
						owner_menu._confirm_current_primary()
					elif clicked_r == 1:
						if p.x < cx - 20.0:
							owner_menu._step_mp_count(-1)
						elif p.x > cx + 20.0:
							owner_menu._step_mp_count(1)
					else:
						var pi := clicked_r - 2
						var head_x := minf(w - 118.0, cx + 92.0)
						if p.x < head_x - 36.0:
							owner_menu.open_mp_name_editor(pi)
						elif p.x < head_x:
							owner_menu._step_mp_char(pi, -1)
						else:
							owner_menu._step_mp_char(pi, 1)
			elif screen_name == "mp_results":
				if p.x < w * 0.34:
					owner_menu._step_mp_results_tab(-1)
				elif p.x > w * 0.66:
					owner_menu._step_mp_results_tab(1)
				else:
					owner_menu._confirm_current_primary()


func _ready() -> void:
	theme = UiTheme.build_theme()

	_canvas = PlaymanMenuCanvas.new()
	_canvas.owner_menu = self
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_canvas)

	_content_root = Control.new()
	_content_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_content_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_content_root)

	if LocaleManager != null:
		LocaleManager.locale_changed.connect(func(_c: String) -> void: refresh_locale())
	_load_mp_roster()
	open_screen("main")


func _load_mp_roster() -> void:
	mp_player_count = clampi(int(SaveManager.get_setting("mp_player_count", 2)), 2, 8)
	mp_players.clear()
	var saved: Variant = SaveManager.get_setting("mp_players", [])
	for i in range(8):
		var nm := ""
		var cid := i % RunnerSkeleton.CHARACTER_COUNT
		if saved is Array and i < (saved as Array).size() and (saved as Array)[i] is Dictionary:
			var d: Dictionary = (saved as Array)[i]
			nm = str(d.get("name", "")).strip_edges().substr(0, 12)
			cid = clampi(int(d.get("char_id", cid)), 0, RunnerSkeleton.CHARACTER_COUNT - 1)
		mp_players.append({"name": nm, "char_id": cid})


func _save_mp_roster() -> void:
	SaveManager.set_setting("mp_player_count", mp_player_count, false)
	var out: Array = []
	for p in mp_players:
		out.append({"name": str(p.get("name", "")), "char_id": int(p.get("char_id", 0))})
	SaveManager.set_setting("mp_players", out, true)


func get_mp_player_display_name(idx: int) -> String:
	if idx >= 0 and idx < mp_players.size():
		var custom := str(mp_players[idx].get("name", "")).strip_edges()
		if not custom.is_empty():
			return custom
	return LocaleManager.tr_id(32, [idx + 1])


func get_active_mp_players() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(clampi(mp_player_count, 2, 8)):
		out.append({
			"name": get_mp_player_display_name(i),
			"char_id": clampi(int(mp_players[i].get("char_id", i)), 0, RunnerSkeleton.CHARACTER_COUNT - 1),
		})
	return out


func _get_selectable_mission_indices(dist_id: int) -> Array[int]:
	var out: Array[int] = []
	var dd := AssetDb.get_district(dist_id)
	var ms: Array = dd.get("missions", [])
	for mi in range(ms.size()):
		if not mp_setup_mode:
			out.append(mi)
		else:
			var mode_id := int((ms[mi] as Dictionary).get("mode", 0))
			if mode_id in [0, 1, 2]:
				out.append(mi)
	if out.is_empty() and not ms.is_empty():
		out.append(0)
	return out


func _step_mp_count(delta: int) -> void:
	var nxt := clampi(mp_player_count + delta, 2, 8)
	if nxt != mp_player_count:
		mp_player_count = nxt
		if mp_row > mp_player_count + 1:
			mp_row = mp_player_count + 1
		_save_mp_roster()


func _step_mp_char(player_idx: int, delta: int) -> void:
	if player_idx < 0 or player_idx >= mp_players.size():
		return
	var cur := int(mp_players[player_idx].get("char_id", 0))
	var nxt := clampi(cur + delta, 0, RunnerSkeleton.CHARACTER_COUNT - 1)
	if nxt != cur:
		mp_players[player_idx]["char_id"] = nxt
		_save_mp_roster()


func _step_mp_results_tab(delta: int) -> void:
	var nxt := clampi(mp_results_tab + delta, 0, 2)
	if nxt != mp_results_tab:
		mp_results_tab = nxt
		_canvas.trigger_slide(float(delta))


func open_mp_name_editor(player_idx: int) -> void:
	if player_idx < 0 or player_idx >= mp_player_count:
		return
	_clear_content()
	mp_edit_idx = player_idx

	var backdrop := ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.0, 0.0, 0.0, 0.55)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_content_root.add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(320, 0)
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "%s — %s" % [LocaleManager.tr_id(30), LocaleManager.tr_id(32, [player_idx + 1])]
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", ORANGE_BG)
	vbox.add_child(title)

	var edit := LineEdit.new()
	edit.max_length = 12
	edit.text = get_mp_player_display_name(player_idx)
	edit.select_all()
	edit.custom_minimum_size = Vector2(260, 32)
	edit.add_theme_font_size_override("font_size", 14)
	edit.text_submitted.connect(func(_txt: String) -> void: _close_mp_name_editor(true))
	vbox.add_child(edit)
	_mp_name_edit = edit

	var btns := HBoxContainer.new()
	btns.alignment = BoxContainer.ALIGNMENT_CENTER
	btns.add_theme_constant_override("separation", 12)
	vbox.add_child(btns)
	var b_ok := _make_bar_btn(LocaleManager.tr_id(26), func() -> void: _close_mp_name_editor(true), 28.0)
	b_ok.custom_minimum_size = Vector2(100, 28)
	var b_cancel := _make_bar_btn(LocaleManager.tr_id(6), func() -> void: _close_mp_name_editor(false), 28.0)
	b_cancel.custom_minimum_size = Vector2(100, 28)
	btns.add_child(b_ok)
	btns.add_child(b_cancel)
	edit.grab_focus()


func _close_mp_name_editor(commit: bool) -> void:
	if mp_edit_idx < 0:
		return
	if commit and _mp_name_edit != null and mp_edit_idx < mp_players.size():
		var cleaned := _mp_name_edit.text.strip_edges().substr(0, 12)
		mp_players[mp_edit_idx]["name"] = cleaned
		_save_mp_roster()
	mp_edit_idx = -1
	_mp_name_edit = null
	_clear_content()
	_canvas.queue_redraw()


func open_screen(screen_name: String, as_options_overlay: bool = false) -> void:
	var prev_scr := current_screen
	current_screen = screen_name
	options_overlay_mode = as_options_overlay and screen_name == "options"
	visible = true

	if _canvas != null:
		_canvas.screen_name = screen_name
		_canvas.visible = true
		if screen_name in PRIMARY_SCREENS:
			_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
			if prev_scr != screen_name:
				_canvas.trigger_slide(1.0)
				if screen_name == "character":
					_canvas.trigger_char_pop()
				elif screen_name == "missions":
					var selectable := _get_selectable_mission_indices(selected_district)
					if not selectable.is_empty() and selected_mission not in selectable:
						selected_mission = selectable[0]
				elif screen_name == "multiplayer":
					mp_row = clampi(mp_row, 0, mp_player_count + 1)
				elif screen_name == "main":
					main_idx = clampi(main_idx, 0, maxi(0, _main_menu_count() - 1))
			mp_edit_idx = -1
			_mp_name_edit = null
			_clear_content()
			_canvas.queue_redraw()
			return
		else:
			_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_canvas.queue_redraw()

	_rebuild_screen()


func show_mp_results(tables: Dictionary) -> void:
	_last_mp_tables = tables.duplicate(true)
	var ov: Array = _last_mp_tables.get("overall", [])
	_last_mp_rankings = []
	for e in ov:
		if e is Dictionary:
			_last_mp_rankings.append(e)
	mp_results_tab = 0
	open_screen("mp_results")


func show_mp_rankings(rankings: Array[Dictionary]) -> void:
	var copy_arr: Array[Dictionary] = rankings.duplicate(true)
	show_mp_results({"time": copy_arr, "score": copy_arr, "overall": copy_arr})


func refresh_locale() -> void:
	if not visible:
		return
	if current_screen in PRIMARY_SCREENS:
		_canvas.queue_redraw()
	else:
		_rebuild_screen()


func _is_district_accessible(dist_id: int) -> bool:
	return bool(SaveManager.get_setting("unlock_all", false)) or SaveManager.is_district_unlocked(dist_id)


func _main_menu_count() -> int:
	return 9 if (SaveManager != null and SaveManager.are_all_missions_completed()) else 8


func _activate_main_item(idx: int) -> void:
	var has_ending := (SaveManager != null and SaveManager.are_all_missions_completed())
	match idx:
		0:
			mp_setup_mode = false
			open_screen("character")
		1:
			mp_setup_mode = true
			open_screen("multiplayer")
		2: open_screen("moves")
		3: open_screen("stats")
		4: open_screen("options")
		5: open_screen("help")
		6: open_screen("about")
		7:
			if has_ending:
				watch_ending_requested.emit()
			else:
				get_tree().quit(0)
		8:
			if has_ending:
				get_tree().quit(0)


func _step_district(delta: int) -> void:
	var dc := AssetDb.get_district_count()
	if dc <= 0:
		return
	var nxt := clampi(selected_district + delta, 0, dc - 1)
	if nxt != selected_district:
		selected_district = nxt
		var sel_list := _get_selectable_mission_indices(selected_district)
		selected_mission = sel_list[0] if not sel_list.is_empty() else 0
		_canvas.trigger_slide(float(delta))


func _step_mission(delta: int) -> void:
	var selectable := _get_selectable_mission_indices(selected_district)
	if selectable.is_empty():
		return
	var cur_pos := maxi(0, selectable.find(selected_mission))
	var nxt_pos := clampi(cur_pos + delta, 0, selectable.size() - 1)
	if nxt_pos != cur_pos:
		selected_mission = selectable[nxt_pos]
		_canvas.trigger_slide(float(delta))


func _confirm_current_primary() -> void:
	match current_screen:
		"main":
			_activate_main_item(main_idx)
		"character":
			open_screen("districts")
		"districts":
			if _is_district_accessible(selected_district):
				var selectable := _get_selectable_mission_indices(selected_district)
				selected_mission = selectable[0] if not selectable.is_empty() else 0
				open_screen("missions")
		"missions":
			visible = false
			if mp_setup_mode:
				start_multiplayer.emit(selected_district, selected_mission, get_active_mp_players())
			else:
				start_single_mission.emit(selected_district, selected_mission)
		"multiplayer":
			if mp_row == 0:
				mp_setup_mode = true
				open_screen("districts")
			elif mp_row >= 2 and (mp_row - 2) < mp_player_count:
				open_mp_name_editor(mp_row - 2)
		"mp_results":
			if mp_results_tab < 2:
				_step_mp_results_tab(1)
			else:
				mp_setup_mode = true
				open_screen("multiplayer")


func _back_current_primary() -> void:
	match current_screen:
		"character": open_screen("main")
		"districts": open_screen("multiplayer" if mp_setup_mode else "character")
		"missions": open_screen("districts")
		"multiplayer":
			mp_setup_mode = false
			open_screen("main")
		"mp_results":
			mp_setup_mode = true
			open_screen("multiplayer")


func _input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	var kc := ke.physical_keycode
	if mp_edit_idx >= 0:
		if kc == KEY_ESCAPE:
			_close_mp_name_editor(false)
			get_viewport().set_input_as_handled()
		return
	if kc == KEY_ESCAPE:
		match current_screen:
			"character", "moves", "stats", "help", "about":
				open_screen("main")
				get_viewport().set_input_as_handled()
			"multiplayer":
				mp_setup_mode = false
				open_screen("main")
				get_viewport().set_input_as_handled()
			"mp_results":
				mp_setup_mode = true
				open_screen("multiplayer")
				get_viewport().set_input_as_handled()
			"districts":
				open_screen("multiplayer" if mp_setup_mode else "character")
				get_viewport().set_input_as_handled()
			"missions":
				open_screen("districts")
				get_viewport().set_input_as_handled()
			"options":
				if options_overlay_mode:
					visible = false
					options_overlay_mode = false
					close_options_only.emit()
				else:
					open_screen("main")
				get_viewport().set_input_as_handled()
	elif current_screen == "main":
		var mc := _main_menu_count()
		if kc == KEY_UP or kc == KEY_W:
			main_idx = posmod(main_idx - 1, mc)
			get_viewport().set_input_as_handled()
		elif kc == KEY_DOWN or kc == KEY_S:
			main_idx = posmod(main_idx + 1, mc)
			get_viewport().set_input_as_handled()
		elif kc == KEY_ENTER or kc == KEY_KP_ENTER or kc == KEY_SPACE:
			_activate_main_item(main_idx)
			get_viewport().set_input_as_handled()
	elif current_screen == "character":
		if kc == KEY_LEFT or kc == KEY_A:
			if int(SaveManager.get_setting("selected_character", 0)) != 0:
				SaveManager.set_setting("selected_character", 0)
				_canvas.trigger_slide(-1.0)
				_canvas.trigger_char_pop()
			get_viewport().set_input_as_handled()
		elif kc == KEY_RIGHT or kc == KEY_D:
			if int(SaveManager.get_setting("selected_character", 0)) != 1:
				SaveManager.set_setting("selected_character", 1)
				_canvas.trigger_slide(1.0)
				_canvas.trigger_char_pop()
			get_viewport().set_input_as_handled()
		elif kc == KEY_ENTER or kc == KEY_KP_ENTER or kc == KEY_SPACE:
			_confirm_current_primary()
			get_viewport().set_input_as_handled()
	elif current_screen == "districts":
		if kc == KEY_LEFT or kc == KEY_A:
			_step_district(-1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_RIGHT or kc == KEY_D:
			_step_district(1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_ENTER or kc == KEY_KP_ENTER or kc == KEY_SPACE:
			_confirm_current_primary()
			get_viewport().set_input_as_handled()
	elif current_screen == "missions":
		if kc == KEY_LEFT or kc == KEY_A:
			_step_mission(-1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_RIGHT or kc == KEY_D:
			_step_mission(1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_ENTER or kc == KEY_KP_ENTER or kc == KEY_SPACE:
			_confirm_current_primary()
			get_viewport().set_input_as_handled()
	elif current_screen == "multiplayer":
		var max_r := mp_player_count + 2
		if kc == KEY_UP or kc == KEY_W:
			mp_row = posmod(mp_row - 1, max_r)
			get_viewport().set_input_as_handled()
		elif kc == KEY_DOWN or kc == KEY_S:
			mp_row = posmod(mp_row + 1, max_r)
			get_viewport().set_input_as_handled()
		elif kc == KEY_LEFT or kc == KEY_A:
			if mp_row == 1:
				_step_mp_count(-1)
			elif mp_row >= 2:
				_step_mp_char(mp_row - 2, -1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_RIGHT or kc == KEY_D:
			if mp_row == 1:
				_step_mp_count(1)
			elif mp_row >= 2:
				_step_mp_char(mp_row - 2, 1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_ENTER or kc == KEY_KP_ENTER or kc == KEY_SPACE:
			_confirm_current_primary()
			get_viewport().set_input_as_handled()
	elif current_screen == "moves":
		if kc == KEY_UP or kc == KEY_W or kc == KEY_LEFT or kc == KEY_A:
			_step_move(-1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_DOWN or kc == KEY_S or kc == KEY_RIGHT or kc == KEY_D:
			_step_move(1)
			get_viewport().set_input_as_handled()
	elif current_screen == "mp_results":
		if kc == KEY_LEFT or kc == KEY_A:
			_step_mp_results_tab(-1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_RIGHT or kc == KEY_D:
			_step_mp_results_tab(1)
			get_viewport().set_input_as_handled()
		elif kc == KEY_ENTER or kc == KEY_KP_ENTER or kc == KEY_SPACE:
			_confirm_current_primary()
			get_viewport().set_input_as_handled()


func _clear_content() -> void:
	_moves_scroll = null
	_move_buttons.clear()
	_move_title_label = null
	_move_preview = null
	_move_desc_label = null
	for c in _content_root.get_children():
		c.queue_free()


func _make_bar_btn(text_val: String, cb: Callable, min_h: float = 24.0) -> Button:
	var b := Button.new()
	b.text = text_val
	b.custom_minimum_size = Vector2(0, min_h)
	b.add_theme_font_size_override("font_size", 13)
	b.pressed.connect(cb)
	return b


func _make_header_banner(title_text: String, back_cb: Callable = Callable()) -> Control:
	var bar := PanelContainer.new()
	bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	bar.offset_bottom = 32
	var sb := StyleBoxFlat.new()
	sb.bg_color = ORANGE_BG
	sb.border_color = BAR_DARK
	sb.border_width_bottom = 2
	sb.content_margin_left = 14; sb.content_margin_right = 12
	sb.content_margin_top = 3; sb.content_margin_bottom = 3
	bar.add_theme_stylebox_override("panel", sb)
	_content_root.add_child(bar)

	var h := HBoxContainer.new()
	bar.add_child(h)
	var lbl := Label.new()
	lbl.text = title_text.to_upper()
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 15)
	lbl.add_theme_color_override("font_color", TITLE_DARK)
	lbl.add_theme_constant_override("outline_size", 0)
	h.add_child(lbl)
	if back_cb.is_valid():
		var bk := _make_bar_btn(LocaleManager.tr_id(6), back_cb, 22.0)
		bk.custom_minimum_size = Vector2(82, 22)
		h.add_child(bk)
	return h


func _rebuild_screen() -> void:
	_clear_content()
	match current_screen:
		"moves": _build_moves()
		"stats": _build_stats()
		"options": _build_options()
		"help": _build_help()
		"about": _build_about()
		"multiplayer": _build_multiplayer()
		"mp_results": _build_mp_results()


func _select_move(mid: int, ensure_visible: bool = false) -> void:
	selected_move_id = clampi(mid, 33, 52)
	var idx := selected_move_id - 33
	var active_sb := StyleBoxFlat.new()
	active_sb.bg_color = Color(0.24, 0.13, 0.10, 0.95)
	active_sb.border_color = ORANGE_BG
	active_sb.border_width_left = 2
	active_sb.border_width_top = 1
	active_sb.border_width_right = 2
	active_sb.border_width_bottom = 1
	active_sb.corner_radius_top_left = 3
	active_sb.corner_radius_top_right = 3
	active_sb.corner_radius_bottom_left = 3
	active_sb.corner_radius_bottom_right = 3
	active_sb.content_margin_left = 6
	active_sb.content_margin_right = 6
	active_sb.content_margin_top = 2
	active_sb.content_margin_bottom = 2
	for m_key in _move_buttons.keys():
		var m_id := int(m_key)
		var btn := _move_buttons[m_key] as Button
		if btn == null or not is_instance_valid(btn):
			continue
		var is_sel := (m_id == selected_move_id)
		btn.text = ("▸ " if is_sel else "  ") + LocaleManager.tr_id(m_id)
		if is_sel:
			btn.add_theme_stylebox_override("normal", active_sb)
			btn.add_theme_stylebox_override("hover", active_sb)
			btn.add_theme_stylebox_override("pressed", active_sb)
			btn.add_theme_color_override("font_color", ORANGE_BG)
		else:
			btn.remove_theme_stylebox_override("normal")
			btn.remove_theme_stylebox_override("hover")
			btn.remove_theme_stylebox_override("pressed")
			btn.remove_theme_color_override("font_color")
	if _move_title_label != null:
		_move_title_label.text = "%d/20  %s" % [idx + 1, LocaleManager.tr_id(selected_move_id)]
	if _move_preview != null:
		_move_preview.set_move(selected_move_id, int(SaveManager.get_setting("selected_character", 0)))
	if _move_desc_label != null:
		var def := AssetDb.get_move_def(idx)
		var raw_desc := LocaleManager.tr_id(int(def["desc_id"]))
		var dev := InputHelper.active_device if InputHelper != null else InputHelper.Device.KEYBOARD
		_move_desc_label.text = LocaleManager.to_bbcode(DialogueOverlay.adapt_controls_text(raw_desc, dev, str(SaveManager.get_setting("touch_mode", "buttons"))))
		_move_desc_label.scroll_to_line(0)
	if ensure_visible and _moves_scroll != null and _move_buttons.has(selected_move_id):
		_moves_scroll.call_deferred("scroll_to_control", _move_buttons[selected_move_id])


func _step_move(delta: int) -> void:
	var next_mid := 33 + posmod((selected_move_id - 33) + delta, 20)
	_select_move(next_mid, true)


func _build_moves() -> void:
	_make_header_banner(LocaleManager.tr_id(87), func() -> void: open_screen("main"))
	var hbox := HBoxContainer.new()
	hbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	hbox.offset_left = 14; hbox.offset_right = -14
	hbox.offset_top = 42; hbox.offset_bottom = -12
	hbox.add_theme_constant_override("separation", 10)
	_content_root.add_child(hbox)

	var scroll := TouchScrollContainer.new()
	scroll.custom_minimum_size = Vector2(204, 0)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hbox.add_child(scroll)
	_moves_scroll = scroll

	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroll.add_child(list)

	_move_buttons.clear()
	for mid in range(33, 53):
		var b := _make_bar_btn("  " + LocaleManager.tr_id(mid), func() -> void:
			if _moves_scroll != null and _moves_scroll.was_recently_dragged():
				return
			_select_move(mid, false), 30.0)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.mouse_filter = Control.MOUSE_FILTER_PASS
		list.add_child(b)
		_move_buttons[mid] = b
	scroll.prepare_children()

	var right_p := PanelContainer.new()
	right_p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hbox.add_child(right_p)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 6)
	right_p.add_child(rv)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 6)
	rv.add_child(title_row)

	var prev_btn := _make_bar_btn("◀", func() -> void: _step_move(-1), 26.0)
	prev_btn.custom_minimum_size = Vector2(34, 26)
	title_row.add_child(prev_btn)

	var m_title := Label.new()
	m_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	m_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	m_title.add_theme_font_size_override("font_size", 14)
	m_title.add_theme_color_override("font_color", ORANGE_BG)
	title_row.add_child(m_title)
	_move_title_label = m_title

	var next_btn := _make_bar_btn("▶", func() -> void: _step_move(1), 26.0)
	next_btn.custom_minimum_size = Vector2(34, 26)
	title_row.add_child(next_btn)

	var preview := MovePreviewControl.new()
	preview.custom_minimum_size = Vector2(0, 146)
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview.swipe_step.connect(_step_move)
	rv.add_child(preview)
	_move_preview = preview

	var desc := RichTextLabel.new()
	desc.bbcode_enabled = true
	desc.scroll_active = true
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	desc.add_theme_font_size_override("normal_font_size", 12)
	rv.add_child(desc)
	_move_desc_label = desc

	_select_move(selected_move_id, true)


func _build_stats() -> void:
	_make_header_banner(LocaleManager.tr_extra("stats_title", LocaleManager.tr_id(141)), func() -> void: open_screen("main"))
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 18; panel.offset_right = -18
	panel.offset_top = 42; panel.offset_bottom = -14
	_content_root.add_child(panel)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	var done_total := SaveManager.get_completed_missions_count()
	var total_score := 0
	for d in range(12):
		for m in range(5):
			total_score += int(SaveManager.get_record((d * 5 + m) * 2)["value"])

	var summary := Label.new()
	summary.text = "%s: %d / 45   |   %s: %d" % [LocaleManager.tr_id(177), done_total, LocaleManager.tr_id(151), total_score]
	summary.add_theme_color_override("font_color", ORANGE_BG)
	summary.add_theme_font_size_override("font_size", 14)
	vbox.add_child(summary)

	var prize := RichTextLabel.new()
	prize.bbcode_enabled = true; prize.fit_content = true
	prize.add_theme_font_size_override("normal_font_size", 12)
	prize.text = LocaleManager.to_bbcode(LocaleManager.tr_id(158 if done_total >= 45 else 157))
	vbox.add_child(prize)

	var scroll := TouchScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	for d in range(AssetDb.get_district_count()):
		var summ: Dictionary = AssetDb.districts_summary[d]
		var mc := int(summ["mission_count"])
		var dd := 0; var ds := 0
		for mi in range(mc):
			var rec := SaveManager.get_record((d * 5 + mi) * 2)
			if int(rec["flags"]) != 0: dd += 1
			ds += int(rec["value"])
		var lbl := Label.new()
		lbl.text = "%02d. %s — %d/%d  |  %d" % [d + 1, LocaleManager.tr_id(int(summ["name_string_id"])), dd, mc, ds]
		lbl.add_theme_font_size_override("font_size", 12)
		list.add_child(lbl)
	scroll.prepare_children()


func _add_option_row(parent: VBoxContainer, label_txt: String, ctrl: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = label_txt
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 12)
	row.add_child(lbl)
	ctrl.custom_minimum_size = Vector2(180, 24)
	row.add_child(ctrl)
	parent.add_child(row)


func _build_options() -> void:
	var back_cb := func() -> void:
		if options_overlay_mode:
			visible = false
			close_options_only.emit()
		else:
			open_screen("main")
	_make_header_banner(LocaleManager.tr_id(12), back_cb)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 18; panel.offset_right = -18
	panel.offset_top = 42; panel.offset_bottom = -14
	_content_root.add_child(panel)

	var scroll := TouchScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 5)
	scroll.add_child(list)

	var make_opt_btn := func(label_val: String, action_cb: Callable, min_h: float = 24.0) -> Button:
		return _make_bar_btn(label_val, func() -> void:
			if scroll.was_recently_dragged():
				return
			_options_scroll_y = scroll.scroll_vertical
			action_cb.call(), min_h)

	var cur_loc := LocaleManager.get_locale()
	var loc_name := cur_loc.to_upper()
	for l in LocaleManager.get_available_locales():
		if str(l["code"]) == cur_loc: loc_name = str(l["name"])
	_add_option_row(list, LocaleManager.tr_id(202), make_opt_btn.call(loc_name, func() -> void:
		SaveManager.set_setting("language", LocaleManager.cycle_locale())
		_rebuild_screen(), 24.0))

	var snd := bool(SaveManager.get_setting("sound_enabled", true))
	_add_option_row(list, LocaleManager.tr_id(20), make_opt_btn.call(LocaleManager.tr_id(10 if snd else 11), func() -> void:
		SaveManager.set_setting("sound_enabled", not snd)
		_rebuild_screen(), 24.0))

	var m_wrap := HBoxContainer.new()
	m_wrap.add_theme_constant_override("separation", 8)
	var m_vol := HSlider.new(); m_vol.min_value = 0.0; m_vol.max_value = 1.0; m_vol.step = 0.05
	m_vol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m_vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	m_vol.value = float(SaveManager.get_setting("music_volume", 0.85))
	var m_pct := Label.new()
	m_pct.text = "%d%%" % int(roundf(m_vol.value * 100.0))
	m_pct.custom_minimum_size = Vector2(40, 0)
	m_pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	m_pct.add_theme_font_size_override("font_size", 12)
	m_vol.value_changed.connect(func(v: float) -> void:
		m_pct.text = "%d%%" % int(roundf(v * 100.0))
		SaveManager.set_setting("music_volume", v))
	m_wrap.add_child(m_vol)
	m_wrap.add_child(m_pct)
	_add_option_row(list, LocaleManager.tr_extra("volume_music", "Music volume"), m_wrap)

	var s_wrap := HBoxContainer.new()
	s_wrap.add_theme_constant_override("separation", 8)
	var s_vol := HSlider.new(); s_vol.min_value = 0.0; s_vol.max_value = 1.0; s_vol.step = 0.05
	s_vol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s_vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s_vol.value = float(SaveManager.get_setting("sfx_volume", 0.90))
	var s_pct := Label.new()
	s_pct.text = "%d%%" % int(roundf(s_vol.value * 100.0))
	s_pct.custom_minimum_size = Vector2(40, 0)
	s_pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	s_pct.add_theme_font_size_override("font_size", 12)
	s_vol.value_changed.connect(func(v: float) -> void:
		s_pct.text = "%d%%" % int(roundf(v * 100.0))
		SaveManager.set_setting("sfx_volume", v))
	s_wrap.add_child(s_vol)
	s_wrap.add_child(s_pct)
	_add_option_row(list, LocaleManager.tr_extra("volume_sfx", "SFX volume"), s_wrap)

	var vib := bool(SaveManager.get_setting("vibration", true))
	_add_option_row(list, LocaleManager.tr_id(1), make_opt_btn.call(LocaleManager.tr_id(10 if vib else 11), func() -> void:
		SaveManager.set_setting("vibration", not vib)
		_rebuild_screen(), 24.0))

	var cur_fps := int(SaveManager.get_setting("fps_limit", 0))
	var fps_txt := LocaleManager.tr_extra("fps_unlimited", "Unlimited") if cur_fps <= 0 else str(cur_fps)
	_add_option_row(list, LocaleManager.tr_extra("fps_limit", "FPS limit"), make_opt_btn.call(fps_txt, func() -> void:
		SaveManager.set_setting("fps_limit", FPS_OPTIONS[(FPS_OPTIONS.find(cur_fps) + 1) % FPS_OPTIONS.size()])
		_rebuild_screen(), 24.0))

	var cur_zoom := str(SaveManager.get_setting("camera_zoom", "normal"))
	_add_option_row(list, LocaleManager.tr_extra("camera_zoom", "Camera zoom"), make_opt_btn.call(LocaleManager.tr_extra("zoom_" + cur_zoom, cur_zoom.capitalize()), func() -> void:
		SaveManager.set_setting("camera_zoom", ZOOM_OPTIONS[(ZOOM_OPTIONS.find(cur_zoom) + 1) % ZOOM_OPTIONS.size()])
		_rebuild_screen(), 24.0))

	var cur_tod := str(SaveManager.get_setting("time_of_day", "auto"))
	_add_option_row(list, LocaleManager.tr_extra("time_of_day", "Time of day"), make_opt_btn.call(LocaleManager.tr_extra("tod_" + cur_tod, cur_tod.capitalize()), func() -> void:
		SaveManager.set_setting("time_of_day", TOD_OPTIONS[(TOD_OPTIONS.find(cur_tod) + 1) % TOD_OPTIONS.size()])
		_rebuild_screen(), 24.0))

	var cur_tm := str(SaveManager.get_setting("touch_mode", "buttons"))
	_add_option_row(list, LocaleManager.tr_extra("touch_mode", "Touch controls"), make_opt_btn.call(LocaleManager.tr_extra("touch_" + cur_tm, cur_tm.capitalize()), func() -> void:
		SaveManager.set_setting("touch_mode", TOUCH_OPTIONS[(TOUCH_OPTIONS.find(cur_tm) + 1) % TOUCH_OPTIONS.size()])
		_rebuild_screen(), 24.0))

	var bs_wrap := HBoxContainer.new()
	bs_wrap.add_theme_constant_override("separation", 8)
	var bs_sl := HSlider.new(); bs_sl.min_value = 75.0; bs_sl.max_value = 135.0; bs_sl.step = 5.0
	bs_sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bs_sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bs_sl.value = float(SaveManager.get_setting("btn_scale_pct", 100))
	var bs_pct := Label.new()
	bs_pct.text = "%d%%" % int(roundf(bs_sl.value))
	bs_pct.custom_minimum_size = Vector2(40, 0)
	bs_pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	bs_pct.add_theme_font_size_override("font_size", 12)
	bs_sl.value_changed.connect(func(v: float) -> void:
		bs_pct.text = "%d%%" % int(roundf(v))
		SaveManager.set_setting("btn_scale_pct", int(roundf(v))))
	bs_wrap.add_child(bs_sl)
	bs_wrap.add_child(bs_pct)
	_add_option_row(list, LocaleManager.tr_extra("btn_scale", "Button size"), bs_wrap)

	var bo_wrap := HBoxContainer.new()
	bo_wrap.add_theme_constant_override("separation", 8)
	var bo_sl := HSlider.new(); bo_sl.min_value = 25.0; bo_sl.max_value = 100.0; bo_sl.step = 5.0
	bo_sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bo_sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bo_sl.value = float(SaveManager.get_setting("btn_opacity_pct", 75))
	var bo_pct := Label.new()
	bo_pct.text = "%d%%" % int(roundf(bo_sl.value))
	bo_pct.custom_minimum_size = Vector2(40, 0)
	bo_pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	bo_pct.add_theme_font_size_override("font_size", 12)
	bo_sl.value_changed.connect(func(v: float) -> void:
		bo_pct.text = "%d%%" % int(roundf(v))
		SaveManager.set_setting("btn_opacity_pct", int(roundf(v))))
	bo_wrap.add_child(bo_sl)
	bo_wrap.add_child(bo_pct)
	_add_option_row(list, LocaleManager.tr_extra("btn_opacity", "Button opacity"), bo_wrap)

	var ghost_on := bool(SaveManager.get_setting("ghost_enabled", true))
	_add_option_row(list, LocaleManager.tr_extra("ghost_replay", "Best-run ghost"), make_opt_btn.call(LocaleManager.tr_id(10 if ghost_on else 11), func() -> void:
		SaveManager.set_setting("ghost_enabled", not ghost_on)
		_rebuild_screen(), 24.0))

	var intro_on := bool(SaveManager.get_setting("show_intro", true))
	_add_option_row(list, LocaleManager.tr_extra("show_intro", "Startup intro"), make_opt_btn.call(LocaleManager.tr_id(10 if intro_on else 11), func() -> void:
		SaveManager.set_setting("show_intro", not intro_on)
		_rebuild_screen(), 24.0))

	var unlock_all := bool(SaveManager.get_setting("unlock_all", false))
	_add_option_row(list, LocaleManager.tr_extra("unlock_all", "Unlock all districts"), make_opt_btn.call(LocaleManager.tr_id(10 if unlock_all else 11), func() -> void:
		SaveManager.set_setting("unlock_all", not unlock_all)
		_rebuild_screen(), 24.0))

	var bk_row := HBoxContainer.new()
	bk_row.add_theme_constant_override("separation", 6)
	var b_exp: Button = make_opt_btn.call(LocaleManager.tr_extra("backup_export", "Export JSON"), func() -> void:
		var json_txt := SaveManager.export_backup_json()
		var f := FileAccess.open(BACKUP_FILE_PATH, FileAccess.WRITE)
		if f != null: f.store_string(json_txt)
		DisplayServer.clipboard_set(json_txt)
		_backup_status = "Exported: " + BACKUP_FILE_PATH
		_rebuild_screen(), 26.0)
	b_exp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var b_imp: Button = make_opt_btn.call(LocaleManager.tr_extra("backup_import", "Import JSON"), func() -> void:
		var txt := ""
		if FileAccess.file_exists(BACKUP_FILE_PATH):
			var f := FileAccess.open(BACKUP_FILE_PATH, FileAccess.READ)
			if f != null: txt = f.get_as_text()
		else:
			txt = DisplayServer.clipboard_get()
		var res := SaveManager.import_backup_json(txt)
		_backup_status = ("OK (" + str(res["imported_format"]) + ")") if bool(res["ok"]) else ("ERR: " + str(res["error"]))
		_rebuild_screen(), 26.0)
	b_imp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bk_row.add_child(b_exp)
	bk_row.add_child(b_imp)
	list.add_child(bk_row)
	if not _backup_status.is_empty():
		var sl := Label.new()
		sl.text = _backup_status
		sl.add_theme_font_size_override("font_size", 11)
		sl.add_theme_color_override("font_color", Color(0.55, 0.95, 0.65))
		list.add_child(sl)
	scroll.prepare_children()
	if _options_scroll_y > 0:
		scroll.set_deferred("scroll_vertical", _options_scroll_y)


func _build_help() -> void:
	_make_header_banner(LocaleManager.tr_id(143), func() -> void: open_screen("main"))
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 18; panel.offset_right = -18
	panel.offset_top = 42; panel.offset_bottom = -14
	_content_root.add_child(panel)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	vbox.add_child(tabs)
	var tab_defs := [[81, 82], [83, 84], [85, 86]]
	for i in range(tab_defs.size()):
		var t_pair: Array = tab_defs[i]
		var b := _make_bar_btn(("▸ " if i == selected_help_tab else "") + LocaleManager.tr_id(int(t_pair[0])), func() -> void:
			selected_help_tab = i
			_rebuild_screen(), 24.0)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tabs.add_child(b)

	var body := RichTextLabel.new()
	body.bbcode_enabled = true; body.scroll_active = true
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_font_size_override("normal_font_size", 12)
	body.text = LocaleManager.to_bbcode(LocaleManager.tr_id(int(tab_defs[selected_help_tab][1])))
	vbox.add_child(body)


func _build_about() -> void:
	_make_header_banner(LocaleManager.tr_id(142), func() -> void: open_screen("main"))
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 18; panel.offset_right = -18
	panel.offset_top = 42; panel.offset_bottom = -14
	_content_root.add_child(panel)
	var body := RichTextLabel.new()
	body.bbcode_enabled = true; body.scroll_active = true
	body.add_theme_font_size_override("normal_font_size", 12)
	body.text = LocaleManager.to_bbcode(LocaleManager.tr_id(137) + "\n\n" + LocaleManager.tr_id(139))
	panel.add_child(body)


func _build_multiplayer() -> void:
	_make_header_banner(LocaleManager.tr_id(23), func() -> void: open_screen("main"))
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -210; panel.offset_right = 210
	panel.offset_top = -90; panel.offset_bottom = 90
	_content_root.add_child(panel)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	panel.add_child(vbox)
	_add_option_row(vbox, LocaleManager.tr_id(148, [mp_player_count]), _make_bar_btn("+ / -", func() -> void:
		mp_player_count = 2 if mp_player_count >= 8 else mp_player_count + 1
		_rebuild_screen(), 26.0))
	var summ: Dictionary = AssetDb.districts_summary[selected_district]
	_add_option_row(vbox, LocaleManager.tr_id(92), _make_bar_btn(LocaleManager.tr_id(int(summ["name_string_id"])), func() -> void:
		selected_district = (selected_district + 1) % AssetDb.get_district_count()
		_rebuild_screen(), 26.0))
	vbox.add_child(_make_bar_btn(LocaleManager.tr_id(27), func() -> void:
		var pls: Array = []
		for i in range(mp_player_count):
			pls.append({"name": LocaleManager.tr_id(32, [i + 1]), "char_id": i % RunnerSkeleton.CHARACTER_COUNT})
		visible = false
		start_multiplayer.emit(selected_district, 0, pls), 34.0))


func _build_mp_results() -> void:
	_make_header_banner(LocaleManager.tr_id(149), func() -> void: open_screen("main"))
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -220; panel.offset_right = 220
	panel.offset_top = -110; panel.offset_bottom = 110
	_content_root.add_child(panel)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)
	for entry in _last_mp_rankings:
		var status_txt := LocaleManager.tr_id(155) if bool(entry["disqualified"]) else (
			"%s  |  %d" % [MissionManager.format_time_ms(int(entry["time_ms"])), int(entry["score"])]
		)
		var lbl := Label.new()
		lbl.text = "%d. %s — %s" % [int(entry["rank"]), str(entry["name"]), status_txt]
		lbl.add_theme_font_size_override("font_size", 14)
		vbox.add_child(lbl)
	vbox.add_child(_make_bar_btn(LocaleManager.tr_id(144), func() -> void: open_screen("main"), 30.0))
