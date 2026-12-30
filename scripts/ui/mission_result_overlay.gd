class_name MissionResultOverlay
extends Control

signal retry_pressed()
signal next_pressed()
signal menu_pressed()

@onready var _center: CenterContainer = $Center
@onready var _title_label: Label = $Center/Panel/Margin/VBox/TitleLabel
@onready var _stats_label: RichTextLabel = $Center/Panel/Margin/VBox/StatsLabel
@onready var _retry_btn: Button = $Center/Panel/Margin/VBox/Buttons/RetryBtn
@onready var _next_btn: Button = $Center/Panel/Margin/VBox/Buttons/NextBtn
@onready var _menu_btn: Button = $Center/Panel/Margin/VBox/Buttons/MenuBtn

var _unlock_modal: CenterContainer = null
var _unlock_title: Label = null
var _unlock_polaroid: _DistrictPolaroid = null
var _unlock_body: Label = null
var _unlock_ok_btn: Button = null


class _DistrictPolaroid extends Control:
	var district_id: int = 0:
		set(v):
			district_id = v
			queue_redraw()

	func _ready() -> void:
		custom_minimum_size = Vector2(140, 108)
		size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var sid := 164 + clampi(district_id, 0, 11)
		var ssz := AssetDb.get_sprite_size(sid, 0)
		if ssz.x <= 0 or ssz.y <= 0:
			return
		var scale_f := minf(112.0 / float(ssz.x), 76.0 / float(ssz.y))
		var iw := float(ssz.x) * scale_f
		var ih := float(ssz.y) * scale_f
		var fw := iw + iw * 0.125
		var fh := ih + ih * 0.333
		var fx := (size.x - fw) * 0.5
		var fy := (size.y - fh) * 0.5
		var px := fx + iw * 0.0625
		var py := fy + ih * 0.0625
		draw_rect(Rect2(fx - 1.0, fy - 1.0, fw + 4.0, fh + 4.0), Color(0.0, 0.0, 0.0, 0.45), true)
		draw_rect(Rect2(fx, fy, fw, fh), Color.WHITE, true)
		draw_rect(Rect2(px - 1.0, py - 1.0, iw + 2.0, ih + 2.0), Color(0.55, 0.55, 0.55, 1.0), true)
		draw_set_transform(Vector2(px, py), 0.0, Vector2(scale_f, scale_f))
		AssetDb.draw_sprite(self, sid, Vector2.ZERO, 20, 0)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		var font := UiTheme.get_game_font()
		draw_string(font, Vector2(fx + 6.0, fy + fh - 5.0), "%02d" % (district_id + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UiTheme.BAR_DARK)


func _ready() -> void:
	visible = false
	_retry_btn.pressed.connect(func() -> void:
		visible = false
		retry_pressed.emit()
	)
	_next_btn.pressed.connect(func() -> void:
		visible = false
		next_pressed.emit()
	)
	_menu_btn.pressed.connect(func() -> void:
		visible = false
		menu_pressed.emit()
	)
	_build_unlock_modal()


func _build_unlock_modal() -> void:
	_unlock_modal = CenterContainer.new()
	_unlock_modal.name = "UnlockModal"
	_unlock_modal.set_anchors_preset(Control.PRESET_FULL_RECT)
	_unlock_modal.visible = false
	add_child(_unlock_modal)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(360, 0)
	_unlock_modal.add_child(panel)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 0)
	panel.add_child(outer)

	var header := PanelContainer.new()
	var hsb := StyleBoxFlat.new()
	hsb.bg_color = UiTheme.ORANGE_BG
	hsb.border_color = UiTheme.BAR_DARK
	hsb.border_width_bottom = 2
	hsb.content_margin_left = 14
	hsb.content_margin_right = 14
	hsb.content_margin_top = 8
	hsb.content_margin_bottom = 8
	header.add_theme_stylebox_override("panel", hsb)
	outer.add_child(header)

	_unlock_title = Label.new()
	_unlock_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_unlock_title.add_theme_font_size_override("font_size", 16)
	_unlock_title.add_theme_color_override("font_color", UiTheme.TITLE_DARK)
	_unlock_title.add_theme_constant_override("outline_size", 0)
	header.add_child(_unlock_title)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 14)
	outer.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	_unlock_polaroid = _DistrictPolaroid.new()
	vbox.add_child(_unlock_polaroid)

	_unlock_body = Label.new()
	_unlock_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_unlock_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_unlock_body.add_theme_font_size_override("font_size", 14)
	_unlock_body.add_theme_color_override("font_color", Color.WHITE)
	vbox.add_child(_unlock_body)

	_unlock_ok_btn = Button.new()
	_unlock_ok_btn.custom_minimum_size = Vector2(120, 32)
	_unlock_ok_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_unlock_ok_btn.pressed.connect(dismiss_unlock_modal)
	vbox.add_child(_unlock_ok_btn)


func is_unlock_modal_visible() -> bool:
	return _unlock_modal != null and _unlock_modal.visible


func dismiss_unlock_modal() -> void:
	if _unlock_modal != null:
		_unlock_modal.visible = false
	if _center != null:
		_center.visible = true


func _input(event: InputEvent) -> void:
	if not visible or not is_unlock_modal_visible():
		return
	if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		if (event as InputEventKey).physical_keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_ESCAPE]:
			dismiss_unlock_modal()
			get_viewport().set_input_as_handled()


func show_result(result: Dictionary) -> void:
	var won := bool(result.get("won", false))
	var title_id := int(result.get("title_id", 177 if won else 176))
	var hint_id := int(result.get("hint_id", -1))
	var score := int(result.get("score", 0))
	var time_ms := int(result.get("time_ms", 0))
	var new_sc := bool(result.get("new_score_record", false))
	var new_tm := bool(result.get("new_time_record", false))
	var unlocked_id := int(result.get("unlocked_district_id", -1))

	_title_label.text = LocaleManager.tr_id(title_id)
	_title_label.modulate = Color(0.35, 1.0, 0.5, 1.0) if won else Color(1.0, 0.38, 0.32, 1.0)

	var lines: Array[String] = []
	lines.append("[b]%s:[/b] %d%s" % [
		LocaleManager.tr_id(151),
		score,
		("  [color=#ffd93d]★ %s[/color]" % LocaleManager.tr_id(195)) if new_sc else "",
	])
	lines.append("[b]%s:[/b] %s%s" % [
		LocaleManager.tr_id(150),
		MissionManager.format_time_ms(time_ms),
		("  [color=#6bd6ff]★ %s[/color]" % LocaleManager.tr_id(196)) if new_tm else "",
	])
	if hint_id > 0:
		lines.append("")
		lines.append(LocaleManager.to_bbcode(LocaleManager.tr_id(hint_id)))

	var show_unlock := (unlocked_id >= 0 and unlocked_id < AssetDb.districts_summary.size())
	if show_unlock:
		var d_name := LocaleManager.tr_id(int(AssetDb.districts_summary[unlocked_id].get("name_string_id", 94 + unlocked_id)))
		lines.append("")
		lines.append("[color=#ffd93d]★ %s — %s[/color]" % [LocaleManager.tr_id(160), d_name])
		_unlock_title.text = LocaleManager.tr_id(160).to_upper()
		_unlock_polaroid.district_id = unlocked_id
		_unlock_body.text = LocaleManager.tr_id(161, [d_name])
		_unlock_ok_btn.text = LocaleManager.tr_id(26)
		if AudioManager != null:
			AudioManager.play_sfx(2)

	_stats_label.text = "\n".join(lines)

	_retry_btn.text = LocaleManager.tr_id(24)
	_retry_btn.visible = true
	_next_btn.text = LocaleManager.tr_id(147)
	_next_btn.visible = won and (bool(result.get("has_next", true)) or bool(result.get("trigger_ending", false)))
	_menu_btn.text = LocaleManager.tr_extra("to_menu", "Menu")
	_menu_btn.visible = true

	if show_unlock:
		_unlock_modal.visible = true
		_center.visible = false
	else:
		_unlock_modal.visible = false
		_center.visible = true
	visible = true


func show_mp_turn_result(player_name: String, score: int, time_ms: int, disqualified: bool, has_next_player: bool) -> void:
	_title_label.text = player_name
	_title_label.modulate = Color(1.0, 0.38, 0.32, 1.0) if disqualified else Color(0.35, 1.0, 0.5, 1.0)
	if disqualified:
		_stats_label.text = LocaleManager.to_bbcode(LocaleManager.tr_id(164, [player_name]))
	else:
		_stats_label.text = LocaleManager.to_bbcode(LocaleManager.tr_id(163, [player_name, score, MissionManager.format_time_ms(time_ms)]))
	_retry_btn.visible = false
	_next_btn.visible = true
	_next_btn.text = LocaleManager.tr_id(147) if has_next_player else LocaleManager.tr_id(149)
	_menu_btn.visible = true
	_menu_btn.text = LocaleManager.tr_extra("to_menu", "Menu")
	if _unlock_modal != null:
		_unlock_modal.visible = false
	if _center != null:
		_center.visible = true
	visible = true
