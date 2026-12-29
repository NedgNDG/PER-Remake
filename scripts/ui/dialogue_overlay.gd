class_name DialogueOverlay
extends Control

## Adaptive multi-page dialogue speech bubble overlay.
## - Automatically adapts control wording for Keyboard, Gamepad, Touch Buttons, and Touch Swipes.
## - Reflows cleanly across 4:3, 16:9, 20:9, 21:9, and Portrait viewports.
## - Strictly consumes tap/click/Enter/Space so advancing dialogues NEVER triggers Pause!

signal finished(is_outro: bool)
signal page_changed(page_index: int, is_outro: bool)

@onready var _speaker_label: Label = $Panel/Margin/VBox/Header/SpeakerLabel
@onready var _page_label: Label = $Panel/Margin/VBox/Header/PageLabel
@onready var _body_label: RichTextLabel = $Panel/Margin/VBox/BodyLabel
@onready var _continue_btn: Button = $Panel/Margin/VBox/Footer/ContinueBtn

var _pages: Array[String] = []
var _page_idx: int = 0
var _is_outro: bool = false
var _speaker_name: String = ""


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	_continue_btn.pressed.connect(advance)
	if InputHelper != null:
		InputHelper.device_changed.connect(_on_device_changed)


func show_dialogue(speaker_name: String, _speaker_char_id: int, pages: Array[String], is_outro: bool = false) -> void:
	if pages.is_empty():
		finished.emit(is_outro)
		return
	_speaker_name = speaker_name
	_pages = pages.duplicate()
	_page_idx = 0
	_is_outro = is_outro
	visible = true
	_render_current_page()


func hide_dialogue() -> void:
	visible = false
	_pages.clear()
	_page_idx = 0


func advance() -> void:
	if not visible:
		return
	_page_idx += 1
	if _page_idx >= _pages.size():
		var outro_flag := _is_outro
		hide_dialogue()
		finished.emit(outro_flag)
	else:
		_render_current_page()


func _render_current_page() -> void:
	_speaker_label.text = _speaker_name
	_page_label.text = "%d / %d" % [_page_idx + 1, _pages.size()]
	var raw := _pages[_page_idx]
	var dev := InputHelper.active_device if InputHelper != null else InputHelper.Device.KEYBOARD
	var touch_mode := str(SaveManager.get_setting("touch_mode", "buttons")) if SaveManager != null else "buttons"
	var adapted := adapt_controls_text(raw, dev, touch_mode)
	_body_label.text = LocaleManager.to_bbcode(adapted)
	_continue_btn.text = LocaleManager.tr_id(18) if _page_idx + 1 < _pages.size() else LocaleManager.tr_id(26)
	page_changed.emit(_page_idx, _is_outro)


func _gui_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed and event.device != InputEvent.DEVICE_ID_EMULATION:
		if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			advance()
			accept_event()
	elif event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		advance()
		accept_event()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		var kc := (event as InputEventKey).physical_keycode
		if kc in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			advance()
			get_viewport().set_input_as_handled()


func _on_device_changed(_dev: int) -> void:
	if visible and not _pages.is_empty():
		_render_current_page()


static func adapt_controls_text(text: String, device: int, touch_mode: String = "buttons") -> String:
	## Rewrites generic control phrases to match the active input device cleanly.
	var out := text
	var ru_phrase := ""
	var en_phrase := ""
	match device:
		InputHelper.Device.KEYBOARD:
			ru_phrase = "клавиши WASD / стрелки"
			en_phrase = "WASD / Arrow keys"
		InputHelper.Device.GAMEPAD:
			ru_phrase = "крестовину / стик геймпада"
			en_phrase = "D-Pad / Left Stick"
		InputHelper.Device.TOUCH:
			if touch_mode == "swipes":
				ru_phrase = "свайпы по экрану"
				en_phrase = "screen swipes"
			else:
				ru_phrase = "экранные кнопки"
				en_phrase = "on-screen buttons"
	out = out.replace("экранные кнопки", ru_phrase)
	out = out.replace("on-screen buttons", en_phrase)
	if device == InputHelper.Device.TOUCH and touch_mode == "swipes":
		out = out.replace("соответствующую кнопку", "соответствующий свайп")
		out = out.replace("matching button", "matching swipe")
		out = out.replace("кнопку", "свайп")
		out = out.replace("button", "swipe")
	return out
