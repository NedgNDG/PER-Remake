class_name EndingOverlay
extends Control

## Faithful port of GameEngine.java ending cutscene (aM == 11):
## Playman & Blaise atop the District 11 Lighthouse, seagulls taking flight,
## smooth camera pan upward into open sky, multi-salvo fireworks with sky flashes,
## "Congratulations!" title (tr_id 159), and Trophy unlocked message (tr_id 158).

signal finished()

const START_CAM := Vector2(1680.0, 108.0)
const SKY_CAM := Vector2(1680.0, -170.0)
const FLASH_COLORS := [
	Color(0.60, 0.0, 0.49),
	Color(0.0, 0.57, 0.66),
	Color(0.07, 0.57, 0.07),
]

var _active: bool = false
var _elapsed_s: float = 0.0
var _cam: AdaptiveCamera = null
var _sky: ParallaxSky = null
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _birds: Array[Dictionary] = []
var _rockets: Array[Dictionary] = []
var _bursts: Array[Dictionary] = []
var _salvo_stage: int = 0
var _flash_color: Color = Color.TRANSPARENT
var _flash_age_s: float = 10.0

var _panel_wrap: CenterContainer = null
var _panel: PanelContainer = null
var _body_label: RichTextLabel = null
var _ok_btn: Button = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build_trophy_panel()


func _build_trophy_panel() -> void:
	_panel_wrap = CenterContainer.new()
	_panel_wrap.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel_wrap.visible = false
	add_child(_panel_wrap)

	_panel = PanelContainer.new()
	_panel.custom_minimum_size = Vector2(380, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.09, 0.11, 0.88)
	sb.border_color = UiTheme.ORANGE_BG
	sb.border_width_left = 2
	sb.border_width_top = 2
	sb.border_width_right = 2
	sb.border_width_bottom = 2
	sb.corner_radius_top_left = 6
	sb.corner_radius_top_right = 6
	sb.corner_radius_bottom_left = 6
	sb.corner_radius_bottom_right = 6
	sb.content_margin_left = 20
	sb.content_margin_right = 20
	sb.content_margin_top = 16
	sb.content_margin_bottom = 16
	_panel.add_theme_stylebox_override("panel", sb)
	_panel_wrap.add_child(_panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	_panel.add_child(vb)

	_body_label = RichTextLabel.new()
	_body_label.bbcode_enabled = true
	_body_label.fit_content = true
	_body_label.scroll_active = false
	_body_label.custom_minimum_size = Vector2(340, 0)
	_body_label.add_theme_font_size_override("normal_font_size", 14)
	_body_label.add_theme_color_override("default_color", Color.WHITE)
	vb.add_child(_body_label)

	_ok_btn = Button.new()
	_ok_btn.custom_minimum_size = Vector2(120, 32)
	_ok_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_ok_btn.pressed.connect(finish)
	vb.add_child(_ok_btn)


func is_active() -> bool:
	return _active


func get_bird_count() -> int:
	return _birds.size()


func get_rocket_count() -> int:
	return _rockets.size()


func get_burst_count() -> int:
	return _bursts.size()


func is_trophy_panel_visible() -> bool:
	return _panel_wrap != null and _panel_wrap.visible


func start(cam: AdaptiveCamera, sky: ParallaxSky, dist11: Dictionary) -> void:
	_cam = cam
	_sky = sky
	_active = true
	_elapsed_s = 0.0
	_salvo_stage = 0
	_flash_age_s = 10.0
	_rockets.clear()
	_bursts.clear()
	_birds.clear()
	_rng.seed = 200711

	var w := int(dist11.get("width", 99))
	var h := int(dist11.get("height", 50))
	var tiles: Array = dist11.get("tiles", [])
	for ty in range(mini(6, h)):
		for tx in range(44, mini(62, w)):
			if int(tiles[ty * w + tx]) == 63:
				_birds.append({
					"pos": Vector2(float(tx) * 32.0 + 16.0, float(ty) * 32.0 + 32.0),
					"flying": false,
					"fly_t": 0.0,
					"delay": _rng.randf_range(0.0, 1.0),
					"dir": 1.0 if ((_birds.size() & 1) == 1) else -1.0,
					"phase": float(_birds.size()) * 1.17,
				})

	if _body_label != null:
		_body_label.text = LocaleManager.to_bbcode(LocaleManager.tr_id(158))
	if _ok_btn != null:
		_ok_btn.text = LocaleManager.tr_id(26)
	if _panel_wrap != null:
		_panel_wrap.visible = false
	if _cam != null:
		_cam.stop_scripted_camera()
		_cam.snap_to(START_CAM)
	if _sky != null:
		_sky.sky_flash_alpha = 0.0

	visible = true
	queue_redraw()


func stop() -> void:
	_active = false
	visible = false
	if _panel_wrap != null:
		_panel_wrap.visible = false
	if _sky != null:
		_sky.sky_flash_alpha = 0.0
	_rockets.clear()
	_bursts.clear()


func finish() -> void:
	if not _active:
		return
	stop()
	finished.emit()


func set_preview_s(target_s: float) -> void:
	if not _active:
		return
	var steps := int(ceilf(maxf(0.0, target_s - _elapsed_s) / 0.05))
	for _i in range(steps):
		var dt := minf(0.05, maxf(0.0, target_s - _elapsed_s))
		if dt > 0.0:
			_advance(dt)
	queue_redraw()


func _input(event: InputEvent) -> void:
	if not _active:
		return
	if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		if (event as InputEventKey).physical_keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_ESCAPE]:
			finish()
			get_viewport().set_input_as_handled()


func _spawn_rocket() -> void:
	var vp := get_viewport_rect().size
	var x_off := _rng.randf_range(-vp.x * 0.34, vp.x * 0.34)
	var drift := _rng.randf_range(-10.0, 10.0)
	var dur := _rng.randf_range(2.2, 3.2)
	var target_y := vp.y * _rng.randf_range(0.14, 0.42)
	_rockets.append({
		"age": 0.0,
		"dur": dur,
		"x0": vp.x * 0.5 + x_off,
		"drift": drift,
		"target_y": target_y,
		"seed": _rng.randi(),
	})


func _spawn_burst(screen_pos: Vector2, seed_val: int) -> void:
	var parts: Array[Dictionary] = []
	var brng := RandomNumberGenerator.new()
	brng.seed = seed_val
	for i in range(25):
		var ang := brng.randf_range(0.0, TAU)
		var spd := brng.randf_range(42.0, 138.0)
		parts.append({
			"vx": cos(ang) * spd,
			"vy": sin(ang) * spd - 18.0,
			"max_age": brng.randf_range(2.3, 3.4),
			"phase": brng.randf_range(0.0, 0.45),
		})
	var col: Color = FLASH_COLORS[posmod(seed_val, FLASH_COLORS.size())]
	_bursts.append({
		"origin": screen_pos,
		"age": 0.0,
		"max_age": 3.4,
		"color": col,
		"parts": parts,
	})
	_flash_color = col
	_flash_age_s = 0.0
	if AudioManager != null:
		AudioManager.play_sfx(2)


func _advance(dt: float) -> void:
	_elapsed_s += dt
	_flash_age_s += dt

	# 4.0s+: Seagulls take flight upward (exact GameEngine.java case 2)
	if _elapsed_s >= 4.0:
		for b in _birds:
			if not bool(b["flying"]) and (_elapsed_s - 4.0) >= float(b["delay"]):
				b["flying"] = true
				b["fly_t"] = 0.0
			if bool(b["flying"]):
				var ft := float(b["fly_t"]) + dt
				b["fly_t"] = ft
				var bp: Vector2 = b["pos"]
				bp.x += float(b["dir"]) * dt * 36.0
				bp.y -= dt * (38.0 + sin(ft * 6.0 + float(b["phase"])) * 14.0)
				b["pos"] = bp

	# 6.0s: Launch first salvo of 4 rockets
	if _elapsed_s >= 6.0 and _salvo_stage == 0:
		_salvo_stage = 1
		for _i in range(4):
			_spawn_rocket()

	# 6.0..9.0s: Smoothstep pan upward from lighthouse roof into open sky
	if _cam != null:
		if _elapsed_s < 6.0:
			_cam.snap_to(START_CAM)
		elif _elapsed_s < 9.0:
			var u := clampf((_elapsed_s - 6.0) / 3.0, 0.0, 1.0)
			var s := u * u * (3.0 - 2.0 * u)
			_cam.snap_to(START_CAM.lerp(SKY_CAM, s))
		else:
			_cam.snap_to(SKY_CAM)

	# 9.0s+: Launch a new salvo every 4.0s
	if _elapsed_s >= 9.0:
		var stage_want := 2 + int((_elapsed_s - 9.0) / 4.0)
		if stage_want > _salvo_stage:
			_salvo_stage = stage_want
			var cnt := 4 + (_salvo_stage % 4)
			for _i in range(cnt):
				_spawn_rocket()

	# Advance rockets
	var vp := get_viewport_rect().size
	var keep_rockets: Array[Dictionary] = []
	for rk in _rockets:
		var age := float(rk["age"]) + dt
		rk["age"] = age
		var dur := float(rk["dur"])
		var u := clampf(age / maxf(0.1, dur), 0.0, 1.0)
		var ease_u := 1.0 - (1.0 - u) * (1.0 - u)
		var sx := float(rk["x0"]) + float(rk["drift"]) * ease_u * 2.5
		var sy := lerpf(vp.y + 8.0, float(rk["target_y"]), ease_u)
		rk["screen_pos"] = Vector2(sx, sy)
		if age >= dur:
			_spawn_burst(Vector2(sx, sy), int(rk["seed"]))
		else:
			keep_rockets.append(rk)
	_rockets = keep_rockets

	# Advance bursts
	var keep_bursts: Array[Dictionary] = []
	for br in _bursts:
		var b_age := float(br["age"]) + dt
		br["age"] = b_age
		if b_age < float(br["max_age"]):
			keep_bursts.append(br)
	_bursts = keep_bursts

	# Sky flash fade over 0.512s (matching GameEngine.java: aW)
	if _sky != null:
		if _flash_age_s < 0.512:
			_sky.sky_flash_color = _flash_color
			_sky.sky_flash_alpha = (1.0 - _flash_age_s / 0.512) * 0.65
		else:
			_sky.sky_flash_alpha = 0.0

	# 13.0s+: Show trophy congratulation panel centered over viewport
	if _panel_wrap != null:
		_panel_wrap.position = Vector2.ZERO
		_panel_wrap.size = vp
		_panel_wrap.visible = (_elapsed_s >= 13.0)


func _process(delta: float) -> void:
	if not _active:
		return
	_advance(minf(delta, 0.05))
	queue_redraw()


func _world_to_screen(world_pos: Vector2) -> Vector2:
	if _cam == null:
		return world_pos
	var vp := get_viewport_rect().size
	return (world_pos - _cam.get_screen_center_position()) * _cam.zoom + vp * 0.5


func _draw() -> void:
	if not _active:
		return
	var vp := get_viewport_rect().size
	var zoom_scale := _cam.zoom.x if _cam != null else 1.0

	# 1. Seagulls (perched sid 296 -> flapping sid 297/298)
	var flap_idx := int(_elapsed_s * 8.0) & 1
	for b in _birds:
		var sp := _world_to_screen(b["pos"] as Vector2)
		if sp.x < -40.0 or sp.x > vp.x + 40.0 or sp.y < -40.0 or sp.y > vp.y + 40.0:
			continue
		var sid := (297 + flap_idx) if bool(b["flying"]) else 296
		var xform := 0 if (float(b["dir"]) > 0.0) else 4
		draw_set_transform(sp, 0.0, Vector2(zoom_scale, zoom_scale))
		AssetDb.draw_sprite(self, sid, Vector2.ZERO, 33, xform)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# 2. Ascending firework rockets (sid 179)
	for rk in _rockets:
		var pos: Vector2 = rk.get("screen_pos", Vector2(vp.x * 0.5, vp.y))
		AssetDb.draw_sprite(self, 179, pos, 3, 0, Color(1.0, 0.96, 0.72))

	# 3. Bursting firework sparks (sid 179, 180, 181)
	for br in _bursts:
		var age := float(br["age"])
		var orig: Vector2 = br["origin"]
		var col: Color = br["color"]
		for p in br["parts"]:
			var max_a := float(p["max_age"])
			if age > max_a:
				continue
			var t := age / max_a
			var px := orig.x + float(p["vx"]) * age * (1.0 - t * 0.25)
			var py := orig.y + float(p["vy"]) * age + 42.0 * age * age
			var fade := clampf(1.0 - t, 0.0, 1.0)
			var stage := mini(2, int(clampf((age - float(p["phase"])) * 3.0, 0.0, 2.0)))
			var sid := 181 - stage
			var tint := col.lerp(Color.WHITE, 0.55) * Color(1.0, 1.0, 1.0, fade)
			draw_set_transform(Vector2(px, py), 0.0, Vector2(2.0, 2.0))
			AssetDb.draw_sprite(self, sid, Vector2.ZERO, 3, 0, tint)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# 4. Top "Congratulations!" header (tr_id 159) at 11.0s+
	if _elapsed_s >= 11.0:
		var font := UiTheme.get_game_font()
		var txt := LocaleManager.tr_id(159)
		UiTheme.draw_outlined_string(self, font, Vector2(0.0, 44.0), txt, HORIZONTAL_ALIGNMENT_CENTER, vp.x, 22, Color(1.0, 0.92, 0.35), Color.BLACK, 2)
