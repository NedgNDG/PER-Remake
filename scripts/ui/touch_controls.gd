class_name TouchControls
extends Control

## Playman-styled multi-touch controls overlay supporting 4 modes:
## "buttons", "left_handed", "dpad", and single-fire "swipes".
## Draws custom vector circular pads with orange accent rims, glass highlights,
## tactile press animations, crisp geometric arrows/pause bars, D-pad backing disc,
## and directional swipe trail feedback.

signal action_triggered(action_name: String)
signal pause_requested()


class TouchPadButton extends Control:
	signal triggered()

	var kind: String = "right"
	var action_name: String = "right"
	var is_dpad_style: bool = false
	var base_alpha: float = 0.78
	var is_pressed_visual: bool = false
	var _press_anim: float = 0.0
	var _touch_id: int = -1

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		focus_mode = Control.FOCUS_NONE

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			if is_pressed_visual or _press_anim > 0.0 or _touch_id != -1:
				reset_press_state()
			return
		var target := 1.0 if is_pressed_visual else 0.0
		if absf(_press_anim - target) > 0.002:
			_press_anim = lerpf(_press_anim, target, 1.0 - exp(-22.0 * minf(delta, 0.05)))
			queue_redraw()
		elif _press_anim != target:
			_press_anim = target
			queue_redraw()

	func reset_press_state() -> void:
		_touch_id = -1
		is_pressed_visual = false
		_press_anim = 0.0
		queue_redraw()

	func _notification(what: int) -> void:
		if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
			reset_press_state()

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventScreenTouch:
			var st := event as InputEventScreenTouch
			if st.pressed:
				if kind == "pause":
					if InputHelper != null:
						InputHelper.vibrate(10, 0.22)
					triggered.emit()
					reset_press_state()
					call_deferred("reset_press_state")
				elif _touch_id == -1:
					_touch_id = st.index
					is_pressed_visual = true
					if InputHelper != null:
						InputHelper.vibrate(10, 0.22)
					triggered.emit()
					queue_redraw()
				accept_event()
			elif st.index == _touch_id:
				_touch_id = -1
				is_pressed_visual = false
				queue_redraw()
				accept_event()
		elif event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and event.device != InputEvent.DEVICE_ID_EMULATION:
			var mb := event as InputEventMouseButton
			if mb.pressed:
				if kind == "pause":
					if InputHelper != null:
						InputHelper.vibrate(10, 0.22)
					triggered.emit()
					reset_press_state()
					call_deferred("reset_press_state")
				else:
					is_pressed_visual = true
					if InputHelper != null:
						InputHelper.vibrate(10, 0.22)
					triggered.emit()
					queue_redraw()
			else:
				is_pressed_visual = false
				queue_redraw()
			accept_event()

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.48
		if r <= 2.0:
			return
		var sc := lerpf(1.0, 0.90, _press_anim)
		var rr := r * sc
		var a := clampf(base_alpha, 0.25, 1.0)

		# 1. Soft drop shadow
		draw_circle(c + Vector2(0.0, 2.5), rr, Color(0.0, 0.0, 0.0, 0.35 * a))

		# 2. Warm orange press glow
		if _press_anim > 0.02:
			draw_circle(c, rr + 3.5 * _press_anim, Color(1.0, 0.35, 0.08, 0.32 * _press_anim * a))

		# 3. Playman charcoal -> orange body fill
		var body_idle := Color(0.14, 0.08, 0.07, 0.78 * a)
		var body_press := Color(1.0, 0.27, 0.06, 0.92 * a)
		var body_col := body_idle.lerp(body_press, _press_anim)
		draw_circle(c, rr, body_col, true, -1.0, true)

		# 4. Subtle glass top highlight arc
		draw_arc(
			c,
			maxf(2.0, rr - 3.0),
			-PI * 0.80,
			-PI * 0.20,
			18,
			Color(1.0, 1.0, 1.0, (0.24 - 0.08 * _press_anim) * a),
			2.0,
			true
		)

		# 5. Inner Playman orange accent ring (fades out when pressed)
		if _press_anim < 0.98:
			draw_arc(
				c,
				maxf(2.0, rr - 2.6),
				0.0,
				TAU,
				32,
				Color(1.0, 0.25, 0.05, 0.62 * (1.0 - _press_anim) * a),
				1.4,
				true
			)

		# 6. Crisp outer border ring (white -> warm gold on press)
		var rim_col := Color(1.0, 1.0, 1.0, 0.88 * a).lerp(Color(1.0, 0.88, 0.32, 1.0 * a), _press_anim)
		draw_arc(c, rr, 0.0, TAU, 36, rim_col, 2.0, true)

		# 7. Crisp geometric icon (no Unicode glyphs)
		var icon_col := Color.WHITE.lerp(Color(1.0, 0.96, 0.75, 1.0), _press_anim)
		icon_col.a = minf(1.0, a + 0.22)
		var shadow_col := Color(0.0, 0.0, 0.0, 0.65 * a)

		if kind == "pause":
			var bw := rr * 0.26
			var bh := rr * 0.82
			var sep := rr * 0.22
			var r_left := Rect2(c.x - sep - bw * 0.5, c.y - bh * 0.5, bw, bh)
			var r_right := Rect2(c.x + sep - bw * 0.5, c.y - bh * 0.5, bw, bh)
			draw_rect(Rect2(r_left.position + Vector2(0.0, 1.5), r_left.size), shadow_col, true)
			draw_rect(Rect2(r_right.position + Vector2(0.0, 1.5), r_right.size), shadow_col, true)
			draw_rect(r_left, icon_col, true)
			draw_rect(r_right, icon_col, true)
			draw_rect(r_left, Color(0.0, 0.0, 0.0, 0.45 * a), false, 1.0)
			draw_rect(r_right, Color(0.0, 0.0, 0.0, 0.45 * a), false, 1.0)
			return

		var base_pts := PackedVector2Array([
			Vector2(0.88, 0.0),
			Vector2(-0.18, -0.78),
			Vector2(-0.48, -0.50),
			Vector2(0.08, -0.18),
			Vector2(-0.82, -0.18),
			Vector2(-0.82, 0.18),
			Vector2(0.08, 0.18),
			Vector2(-0.48, 0.50),
			Vector2(-0.18, 0.78),
		])
		var rot := 0.0
		match kind:
			"left": rot = PI
			"up": rot = -PI * 0.5
			"down": rot = PI * 0.5
			_: rot = 0.0
		var icon_sc := rr * 0.56
		var poly := PackedVector2Array()
		var poly_shadow := PackedVector2Array()
		for p in base_pts:
			var rp := p.rotated(rot) * icon_sc
			poly.append(c + rp)
			poly_shadow.append(c + Vector2(0.0, 1.8) + rp)
		draw_colored_polygon(poly_shadow, shadow_col)
		draw_colored_polygon(poly, icon_col)
		var outline_pts := PackedVector2Array(poly)
		outline_pts.append(poly[0])
		draw_polyline(outline_pts, Color(0.0, 0.0, 0.0, 0.55 * a), 1.2, true)


const SWIPE_FX_DURATION := 0.26

var mode: String = "buttons"
var scale_pct: int = 100
var opacity_pct: int = 75
var swipe_threshold_dp: int = 26

var _btn_left: TouchPadButton
var _btn_right: TouchPadButton
var _btn_up: TouchPadButton
var _btn_down: TouchPadButton
var _btn_pause: TouchPadButton

var _swipe_active: bool = false
var _swipe_consumed: bool = false
var _swipe_start: Vector2 = Vector2.ZERO
var _swipe_fx_start: Vector2 = Vector2.ZERO
var _swipe_fx_end: Vector2 = Vector2.ZERO
var _swipe_fx_age: float = 99.0
var _dpad_center: Vector2 = Vector2.ZERO
var _dpad_disc_radius: float = 0.0
var _force_show: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	_btn_left = _make_btn("left", "left")
	_btn_right = _make_btn("right", "right")
	_btn_up = _make_btn("up", "up")
	_btn_down = _make_btn("down", "down")

	_btn_pause = TouchPadButton.new()
	_btn_pause.kind = "pause"
	_btn_pause.action_name = "pause"
	_btn_pause.triggered.connect(func() -> void: pause_requested.emit())
	add_child(_btn_pause)

	resized.connect(_layout_buttons)
	apply_settings()
	refresh_visibility(false, false)


func _make_btn(kind_name: String, action_name: String) -> TouchPadButton:
	var b := TouchPadButton.new()
	b.kind = kind_name
	b.action_name = action_name
	b.triggered.connect(func() -> void: action_triggered.emit(action_name))
	add_child(b)
	return b


func _process(delta: float) -> void:
	if _swipe_fx_age < SWIPE_FX_DURATION:
		_swipe_fx_age += delta
		queue_redraw()


func apply_settings() -> void:
	if SaveManager != null:
		mode = str(SaveManager.get_setting("touch_mode", "buttons"))
		scale_pct = clampi(int(SaveManager.get_setting("btn_scale_pct", 100)), 75, 135)
		opacity_pct = clampi(int(SaveManager.get_setting("btn_opacity_pct", 75)), 25, 100)
		swipe_threshold_dp = clampi(int(SaveManager.get_setting("swipe_threshold_dp", 26)), 16, 44)
	_layout_buttons()


func set_mode_direct(new_mode: String, force_show: bool = false) -> void:
	mode = new_mode
	_force_show = force_show
	_layout_buttons()
	visible = force_show or visible


func reset_all_buttons() -> void:
	for b in [_btn_left, _btn_right, _btn_up, _btn_down, _btn_pause]:
		if b != null:
			b.reset_press_state()
	_swipe_active = false
	_swipe_consumed = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or (what == NOTIFICATION_VISIBILITY_CHANGED and not visible):
		reset_all_buttons()


func refresh_visibility(gameplay_active: bool, force_show: bool = false) -> void:
	_force_show = force_show
	reset_all_buttons()
	if not gameplay_active:
		visible = false
		return
	var is_touch_dev := OS.has_feature("mobile") or (InputHelper != null and InputHelper.active_device == InputHelper.Device.TOUCH)
	visible = force_show or is_touch_dev
	_layout_buttons()


func _layout_buttons() -> void:
	if _btn_left == null:
		return
	var vp := size if size.x > 1.0 else get_viewport_rect().size
	var bsz := 54.0 * (float(scale_pct) / 100.0)
	var gap := 12.0 * (float(scale_pct) / 100.0)
	var side_pad := 20.0
	var bot_pad := 16.0
	var alpha := clampf(float(opacity_pct) / 100.0, 0.25, 1.0)
	var show_dirs := (mode != "swipes")
	var is_dpad := (mode == "dpad")

	for b in [_btn_left, _btn_right, _btn_up, _btn_down]:
		b.visible = show_dirs
		b.size = Vector2(bsz, bsz)
		b.base_alpha = alpha
		b.is_dpad_style = is_dpad
		b.queue_redraw()

	_btn_pause.visible = true
	_btn_pause.size = Vector2(34.0, 34.0)
	_btn_pause.position = Vector2(vp.x - side_pad - 34.0, 58.0)
	_btn_pause.base_alpha = maxf(0.55, alpha)
	_btn_pause.queue_redraw()

	var bot_y := vp.y - bot_pad - bsz
	match mode:
		"left_handed":
			# Up/Down on bottom-left, Left/Right on bottom-right
			_btn_up.position = Vector2(side_pad, bot_y - bsz - gap)
			_btn_down.position = Vector2(side_pad, bot_y)
			_btn_left.position = Vector2(vp.x - side_pad - bsz * 2.0 - gap, bot_y)
			_btn_right.position = Vector2(vp.x - side_pad - bsz, bot_y)
			_dpad_disc_radius = 0.0
		"dpad":
			# Compact symmetric cross pad on bottom-left with translucent backing disc
			var dsz := bsz * 0.84
			var step := dsz * 0.96
			var cx := side_pad + dsz * 1.44
			var cy := vp.y - 12.0 - dsz * 1.44
			_dpad_center = Vector2(cx, cy)
			_dpad_disc_radius = dsz * 1.54
			var half := Vector2(dsz * 0.5, dsz * 0.5)
			for b in [_btn_left, _btn_right, _btn_up, _btn_down]:
				b.size = Vector2(dsz, dsz)
			_btn_left.position = Vector2(cx - step, cy) - half
			_btn_right.position = Vector2(cx + step, cy) - half
			_btn_up.position = Vector2(cx, cy - step) - half
			_btn_down.position = Vector2(cx, cy + step) - half
		_:
			# Standard "buttons": Left/Right on bottom-left, Up/Down on bottom-right
			_btn_left.position = Vector2(side_pad, bot_y)
			_btn_right.position = Vector2(side_pad + bsz + gap, bot_y)
			_btn_up.position = Vector2(vp.x - side_pad - bsz, bot_y - bsz - gap)
			_btn_down.position = Vector2(vp.x - side_pad - bsz, bot_y)
			_dpad_disc_radius = 0.0
	queue_redraw()


func _draw() -> void:
	if not visible:
		return
	var alpha := clampf(float(opacity_pct) / 100.0, 0.25, 1.0)
	if mode == "dpad" and _dpad_disc_radius > 4.0:
		draw_circle(_dpad_center, _dpad_disc_radius, Color(0.08, 0.04, 0.04, 0.36 * alpha), true, -1.0, true)
		draw_arc(_dpad_center, _dpad_disc_radius, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, 0.22 * alpha), 1.5, true)
		draw_circle(_dpad_center, 5.0, Color(1.0, 0.27, 0.06, 0.72 * alpha), true, -1.0, true)
		draw_arc(_dpad_center, 5.0, 0.0, TAU, 16, Color(1.0, 1.0, 1.0, 0.55 * alpha), 1.0, true)

	if _swipe_fx_age < SWIPE_FX_DURATION:
		var t := clampf(_swipe_fx_age / SWIPE_FX_DURATION, 0.0, 1.0)
		var fade := 1.0 - t
		var head := _swipe_fx_start.lerp(_swipe_fx_end, minf(1.0, t * 1.4))
		draw_line(_swipe_fx_start, head, Color(1.0, 0.30, 0.06, 0.65 * fade), 6.0 * fade + 2.0, true)
		draw_line(_swipe_fx_start.lerp(head, 0.35), head, Color(1.0, 0.96, 0.80, 0.90 * fade), 2.5 * fade + 1.0, true)
		draw_circle(head, 5.0 * fade + 2.0, Color(1.0, 0.88, 0.35, 0.85 * fade), true, -1.0, true)


func _gui_input(event: InputEvent) -> void:
	if not visible or mode != "swipes":
		return
	var thresh := float(swipe_threshold_dp) * 2.0
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			_swipe_active = true
			_swipe_consumed = false
			_swipe_start = st.position
		else:
			_swipe_active = false
			_swipe_consumed = false
	elif event is InputEventScreenDrag and _swipe_active and not _swipe_consumed:
		_check_swipe_vector((event as InputEventScreenDrag).position - _swipe_start, thresh)
	elif event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and event.device != InputEvent.DEVICE_ID_EMULATION:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			_swipe_active = true
			_swipe_consumed = false
			_swipe_start = mb.position
		else:
			_swipe_active = false
			_swipe_consumed = false
	elif event is InputEventMouseMotion and _swipe_active and not _swipe_consumed and event.device != InputEvent.DEVICE_ID_EMULATION:
		_check_swipe_vector((event as InputEventMouseMotion).position - _swipe_start, thresh)


func simulate_swipe_for_test(from_pos: Vector2, to_pos: Vector2) -> void:
	## Deterministic single-gesture test helper for verify_stage6.gd.
	_swipe_active = true
	_swipe_consumed = false
	_swipe_start = from_pos
	var thresh := float(swipe_threshold_dp) * 2.0
	var mid := from_pos.lerp(to_pos, 0.7)
	_check_swipe_vector(mid - _swipe_start, thresh)
	_check_swipe_vector(to_pos - _swipe_start, thresh)
	_swipe_active = false
	_swipe_consumed = false


func _check_swipe_vector(delta_vec: Vector2, thresh: float) -> void:
	if _swipe_consumed or delta_vec.length() < thresh:
		return
	_swipe_consumed = true # STRICTLY 1 action per touch gesture!
	_swipe_fx_start = _swipe_start
	_swipe_fx_end = _swipe_start + delta_vec.limit_length(96.0)
	_swipe_fx_age = 0.0
	queue_redraw()
	if absf(delta_vec.x) >= absf(delta_vec.y):
		action_triggered.emit("right" if delta_vec.x > 0.0 else "left")
	else:
		action_triggered.emit("down" if delta_vec.y > 0.0 else "up")
