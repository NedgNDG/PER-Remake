extends Node

enum Device { KEYBOARD, GAMEPAD, TOUCH }

signal device_changed(device: int)

var active_device: int = Device.KEYBOARD


func _input(event: InputEvent) -> void:
	var next_dev := active_device
	if event is InputEventKey:
		next_dev = Device.KEYBOARD
	elif event is InputEventJoypadButton:
		next_dev = Device.GAMEPAD
	elif event is InputEventJoypadMotion:
		if absf((event as InputEventJoypadMotion).axis_value) >= 0.25:
			next_dev = Device.GAMEPAD
	elif event is InputEventScreenTouch or event is InputEventScreenDrag:
		next_dev = Device.TOUCH

	if next_dev != active_device:
		active_device = next_dev
		device_changed.emit(active_device)


func get_device_name() -> String:
	match active_device:
		Device.GAMEPAD:
			return "Gamepad"
		Device.TOUCH:
			return "Touch"
		_:
			return "Keyboard"


func vibrate(duration_ms: int = 30, strength: float = 0.4) -> void:
	if SaveManager != null and not bool(SaveManager.get_setting("vibration", true)):
		return
	if active_device == Device.GAMEPAD:
		var pads := Input.get_connected_joypads()
		if not pads.is_empty():
			Input.start_joy_vibration(pads[0], strength * 0.6, strength, float(duration_ms) / 1000.0)
	elif active_device == Device.TOUCH or OS.has_feature("mobile"):
		Input.vibrate_handheld(duration_ms)
