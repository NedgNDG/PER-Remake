extends Node

signal locale_changed(code: String)

const LOCALES_RES_DIR := "res://assets/locales/"
const LOCALES_USER_DIR := "user://locales/"
const LOCALES_INDEX_PATH := "res://assets/locales/locales_index.json"

const BBCODE_COLORS := {
	"orange": "#ff7f27",
	"yellow": "#ffd93d",
	"cyan": "#6bd6ff",
	"gray": "#b0b8c4",
	"light": "#ffffff",
	"white": "#ffffff",
}

var _locales: Dictionary = {} # code -> {code, name, strings, ui_extra}
var _order: Array[String] = []
var _current: String = "ru"
var _tag_re: RegEx
var _color_re: RegEx


func _ready() -> void:
	_tag_re = RegEx.new()
	_tag_re.compile("\\[/?[a-zA-Z0-9_=%#]+\\]")
	_color_re = RegEx.new()
	_color_re.compile("\\[color=([a-zA-Z0-9_]+)\\]")
	reload_locales()


func reload_locales() -> void:
	_locales.clear()
	_order.clear()
	var default_code := "ru"

	# 1. Explicit index first (reliable on packed Android APKs where DirAccess may skip files)
	if FileAccess.file_exists(LOCALES_INDEX_PATH):
		var idx := _read_json(LOCALES_INDEX_PATH)
		default_code = str(idx.get("default", "ru"))
		for entry in (idx.get("locales", []) as Array):
			if entry is Dictionary:
				var fname: String = str(entry.get("file", ""))
				if not fname.is_empty():
					_load_locale_file(LOCALES_RES_DIR + fname)

	# 2. Dynamically scan res://assets/locales/ and user://locales/ for community packs
	_scan_dir(LOCALES_RES_DIR)
	_scan_dir(LOCALES_USER_DIR)

	if _locales.has(default_code):
		_current = default_code
	elif not _order.is_empty():
		_current = _order[0]


func _scan_dir(dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var fname := dir.get_next()
	while not fname.is_empty():
		if not dir.current_is_dir() and fname.ends_with(".json") and fname != "locales_index.json":
			_load_locale_file(dir_path + fname)
		fname = dir.get_next()
	dir.list_dir_end()


func _load_locale_file(path: String) -> void:
	if not FileAccess.file_exists(path):
		return
	var data := _read_json(path)
	var code := str(data.get("code", "")).to_lower()
	if code.is_empty():
		return
	_locales[code] = {
		"code": code,
		"name": str(data.get("name", code.to_upper())),
		"strings": data.get("strings", {}),
		"ui_extra": data.get("ui_extra", {}),
	}
	if not _order.has(code):
		_order.append(code)


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func get_locale() -> String:
	return _current


func get_available_locales() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for code in _order:
		var d: Dictionary = _locales[code]
		out.append({"code": code, "name": str(d["name"])})
	return out


func set_locale(code: String) -> void:
	var norm := code.to_lower()
	if not _locales.has(norm):
		return
	if _current == norm:
		return
	_current = norm
	locale_changed.emit(_current)


func cycle_locale() -> String:
	if _order.is_empty():
		return _current
	var idx := _order.find(_current)
	var next_code := _order[(idx + 1) % _order.size()]
	set_locale(next_code)
	return next_code


func tr_id(id: int, args: Array = []) -> String:
	var loc: Dictionary = _locales.get(_current, {})
	var strs: Dictionary = loc.get("strings", {})
	var key := str(id)
	var text: String = str(strs.get(key, ""))
	if text.is_empty() and _locales.has("en"):
		text = str((_locales["en"]["strings"] as Dictionary).get(key, key))
	for i in range(args.size()):
		text = text.replace("%%%d" % (i + 1), str(args[i]))
	return text


func tr_extra(key: String, fallback: String = "") -> String:
	var loc: Dictionary = _locales.get(_current, {})
	var extra: Dictionary = loc.get("ui_extra", {})
	if extra.has(key):
		return str(extra[key])
	if _locales.has("en"):
		var en_extra: Dictionary = _locales["en"].get("ui_extra", {})
		if en_extra.has(key):
			return str(en_extra[key])
	return fallback if not fallback.is_empty() else key


func strip_tags(text: String) -> String:
	if _tag_re == null:
		return text
	return _tag_re.sub(text, "", true)


func to_bbcode(text: String) -> String:
	var s := text
	for tok in ["[left]", "[/left]", "[right]", "[/right]", "[row]"]:
		s = s.replace(tok, "")
	# Drop [font=N], [tab=N], [space=N]
	var strip_custom := RegEx.new()
	strip_custom.compile("\\[(font|tab|space)=[^\\]]+\\]")
	s = strip_custom.sub(s, "", true)
	# Map named palette colors to hex and balance [/color] tags cleanly
	var open_colors := 0
	var out := ""
	var pos := 0
	var any_tag := RegEx.new()
	any_tag.compile("\\[color=([a-zA-Z0-9_%]+)\\]|\\[/color\\]")
	for m in any_tag.search_all(s):
		out += s.substr(pos, m.get_start() - pos)
		var raw_tag := m.get_string()
		if raw_tag == "[/color]":
			if open_colors > 0:
				out += "[/color]"
				open_colors -= 1
		else:
			var cname := m.get_string(1)
			var hex: String = str(BBCODE_COLORS.get(cname, "#ffffff"))
			if open_colors > 0:
				out += "[/color]"
				open_colors -= 1
			out += "[color=%s]" % hex
			open_colors += 1
		pos = m.get_end()
	out += s.substr(pos)
	while open_colors > 0:
		out += "[/color]"
		open_colors -= 1
	return out
