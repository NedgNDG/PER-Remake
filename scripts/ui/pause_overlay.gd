class_name PauseOverlay
extends Control

signal resume_pressed()
signal retry_pressed()
signal options_pressed()
signal main_menu_pressed()

@onready var _title: Label = $Center/Panel/Margin/VBox/TitleLabel
@onready var _btn_resume: Button = $Center/Panel/Margin/VBox/ResumeBtn
@onready var _btn_retry: Button = $Center/Panel/Margin/VBox/RetryBtn
@onready var _btn_options: Button = $Center/Panel/Margin/VBox/OptionsBtn
@onready var _btn_menu: Button = $Center/Panel/Margin/VBox/MenuBtn


func _ready() -> void:
	visible = false
	_btn_resume.pressed.connect(func() -> void: resume_pressed.emit())
	_btn_retry.pressed.connect(func() -> void: retry_pressed.emit())
	_btn_options.pressed.connect(func() -> void: options_pressed.emit())
	_btn_menu.pressed.connect(func() -> void: main_menu_pressed.emit())
	if LocaleManager != null:
		LocaleManager.locale_changed.connect(func(_c: String) -> void: refresh_locale())
	refresh_locale()


func refresh_locale() -> void:
	if _title == null:
		return
	_title.text = LocaleManager.tr_id(17)
	_btn_resume.text = LocaleManager.tr_id(9)
	_btn_retry.text = LocaleManager.tr_id(24)
	_btn_options.text = LocaleManager.tr_id(12)
	_btn_menu.text = LocaleManager.tr_id(144)
