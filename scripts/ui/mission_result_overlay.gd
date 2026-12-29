class_name MissionResultOverlay
extends Control

signal retry_pressed()
signal next_pressed()
signal menu_pressed()

@onready var _title_label: Label = $Center/Panel/Margin/VBox/TitleLabel
@onready var _stats_label: RichTextLabel = $Center/Panel/Margin/VBox/StatsLabel
@onready var _retry_btn: Button = $Center/Panel/Margin/VBox/Buttons/RetryBtn
@onready var _next_btn: Button = $Center/Panel/Margin/VBox/Buttons/NextBtn
@onready var _menu_btn: Button = $Center/Panel/Margin/VBox/Buttons/MenuBtn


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


func show_result(result: Dictionary) -> void:
	var won := bool(result.get("won", false))
	var title_id := int(result.get("title_id", 177 if won else 176))
	var hint_id := int(result.get("hint_id", -1))
	var score := int(result.get("score", 0))
	var time_ms := int(result.get("time_ms", 0))
	var new_sc := bool(result.get("new_score_record", false))
	var new_tm := bool(result.get("new_time_record", false))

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
	_stats_label.text = "\n".join(lines)

	_retry_btn.text = LocaleManager.tr_id(24)
	_retry_btn.visible = true
	_next_btn.text = LocaleManager.tr_id(147)
	_next_btn.visible = won
	_menu_btn.text = LocaleManager.tr_extra("to_menu", "Menu")
	_menu_btn.visible = true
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
	visible = true
