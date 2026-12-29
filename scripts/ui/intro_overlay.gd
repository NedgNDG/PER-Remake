class_name IntroOverlay
extends Control

## Faithful 13-second port of GameEngine.ap() (lines 6608-6715):
## - Skyscraper rises from bottom-right (sid 154)
## - Publisher & developer splash logos slide in/out (sid 152, 151)
## - Glitched title lockup settles with flash at 7000 ms (sid 157, 155, 156)
## - Playman & Blaise portraits appear (sid 159, 158)
## - Bursts apart after 12000 ms and finishes at 13000 ms (or instantly on skip)

signal finished()

const INTRO_DURATION_MS := 13000.0

var elapsed_ms: float = 0.0
var _active: bool = false
var _paused_capture: bool = false


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP


func start(play_audio: bool = true) -> void:
	elapsed_ms = 0.0
	_active = true
	_paused_capture = false
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	if play_audio and AudioManager != null:
		AudioManager.play_intro_music()
	queue_redraw()


func set_preview_ms(ms: float) -> void:
	elapsed_ms = ms
	_active = true
	_paused_capture = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	queue_redraw()


func skip() -> void:
	if not _active:
		return
	_active = false
	_paused_capture = false
	visible = false
	finished.emit()


func _process(delta: float) -> void:
	if not _active or _paused_capture:
		return
	elapsed_ms += minf(delta, 0.05) * 1000.0
	if elapsed_ms >= INTRO_DURATION_MS:
		if AudioManager != null:
			AudioManager.play_sfx(1)
		skip()
	else:
		queue_redraw()


func _input(event: InputEvent) -> void:
	if not visible or not _active or _paused_capture:
		return
	if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		var kc := (event as InputEventKey).physical_keycode
		if kc in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_ESCAPE]:
			skip()
			get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	if not visible or not _active or _paused_capture:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed and event.device != InputEvent.DEVICE_ID_EMULATION:
		if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			skip()
			accept_event()
	elif event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		skip()
		accept_event()


static func _i32(v: int) -> int:
	v &= 0xFFFFFFFF
	return v - 0x100000000 if (v & 0x80000000) != 0 else v


static func _h_ri(v: int) -> int:
	var x := _i32(_i32(v << 13) ^ v)
	var t1 := _i32(_i32(_i32(x * x) * 15731) + 789221)
	var t2 := _i32(_i32(x * t1) + 1376312589)
	return t2 & 0x7FFFFFFF


func _draw() -> void:
	var w := size.x
	var h := size.y
	var cx := w * 0.5
	var cy := h * 0.5
	var ox := cx - 120.0
	var oy := cy - 160.0
	var t := clampf(elapsed_ms, 0.0, INTRO_DURATION_MS)

	# Background color with white flash at 7000..7512 ms
	var bg := UiTheme.ORANGE_BG
	if t >= 7000.0 and t < 7512.0:
		bg = Color.WHITE.lerp(UiTheme.ORANGE_BG, (t - 7000.0) / 512.0)
	draw_rect(Rect2(0.0, 0.0, w, h), bg, true)

	# Skyscraper silhouette rising bottom-right (sid 154)
	var sky_y := h
	if t < 250.0:
		sky_y = h + 115.0
	elif t < 750.0:
		var dt250 := t - 250.0
		sky_y = h + 115.0 * (250000.0 - dt250 * dt250) / 250000.0
	AssetDb.draw_sprite(self, 154, Vector2(w, sky_y), 40, 0)

	# Publisher logo (sid 152) 1000..2500 ms
	if t >= 1000.0 and t < 2500.0:
		var x152 := cx
		if t >= 2000.0:
			var u := t - 2000.0
			x152 = cx + (173.0 * u / 3.0) * (-5.0 * u + 1000.0) / 250000.0
		AssetDb.draw_sprite(self, 152, Vector2(x152, cy), 3, 0)

	# Developer logo (sid 151) 3500..5000 ms
	if t >= 3500.0 and t < 5000.0:
		var x151 := cx
		if t >= 4500.0:
			var u := t - 4500.0
			x151 = cx + (173.0 * u / 3.0) * (-5.0 * u + 1000.0) / 250000.0
		AssetDb.draw_sprite(self, 151, Vector2(x151, cy), 3, 0)

	# Title lockup & portraits 2500..12512 ms
	if t >= 2500.0 and t < 12512.0:
		var v19 := 0.0
		var v20 := 0.0
		var v7 := 0.0
		var v8 := 0.0
		var v9 := 0.0
		var v10 := 0.0
		var v11 := 0.0
		var show12 := true
		var show13 := true
		var show14 := true

		if t <= 7000.0:
			var ti := int(t)
			var step15 := int((7000 - ti) / 300)
			var r6 := ti >> 6
			var r7 := ti >> 7
			var s30 := 30 * (step15 + 1)
			var s20 := 20 * (step15 + 1)
			var s60 := 60 * (step15 + 1)
			v19 = float((_h_ri(r6 + 53) % s30) - int(s30 / 2))
			v20 = float((_h_ri(r6 + 121) % s20) - int(s20 / 2))
			v7 = float((_h_ri(r6 + 43) % s60) - int(s60 / 2))
			v8 = float((_h_ri(r6 + 194) % s20) - int(s20 / 2))
			v9 = float((_h_ri(r6 + 75) % s60) - int(s60 / 2))
			v10 = float((_h_ri(r6 + 23) % s20) - int(s20 / 2))
			show12 = ((_h_ri(r7 + 73) >> 1) % (step15 + 5)) == 0
			show13 = ((_h_ri(r7 + 33) >> 1) % (step15 + 5)) == 0
			show14 = ((_h_ri(r7 + 23) >> 1) % (step15 + 5)) == 0

		if t >= 12000.0:
			var u16 := t - 12000.0
			var burst := (u16 * u16) / 512.0
			v19 -= burst * w / 512.0
			v7 += burst * w / 512.0
			v10 -= burst * h / 512.0
			v11 += burst * h / 512.0

		if show12:
			AssetDb.draw_sprite(self, 157, Vector2(ox + v19 + 59.0, oy + v20 + 141.0), 33, 0)
		if show13:
			AssetDb.draw_sprite(self, 155, Vector2(ox + v7 + 88.0, oy + v8 + 160.0), 3, 0)
		if show14:
			AssetDb.draw_sprite(self, 156, Vector2(ox + v9 + 147.0, oy + v10 + 176.0), 17, 0)
		if t >= 7000.0:
			AssetDb.draw_sprite(self, 159, Vector2(cx + v19 - 61.0, oy + 248.0), 33, 0)
			AssetDb.draw_sprite(self, 158, Vector2(ox + 169.0, oy + 181.0 + v11), 33, 0)

	# Bottom-left Skip softkey bar (exact GameEngine string 136)
	var bar_h := 26.0
	draw_rect(Rect2(0.0, h - bar_h, w, bar_h), Color(0.10, 0.06, 0.05, 0.72), true)
	draw_rect(Rect2(0.0, h - bar_h, w, 1.0), Color(1.0, 1.0, 1.0, 0.35), true)
	UiTheme.draw_outlined_string(
		self,
		UiTheme.get_game_font(),
		Vector2(14.0, h - 8.0),
		LocaleManager.tr_id(136),
		HORIZONTAL_ALIGNMENT_LEFT,
		220.0,
		14,
		Color.WHITE,
		Color.BLACK,
		1
	)
