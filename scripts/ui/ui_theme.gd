class_name UiTheme
extends RefCounted

## Authentic Playman Extreme Running UI theme using bundled bold Cyrillic/Latin font
## matching J2ME Font.getFont(FACE_PROPORTIONAL, STYLE_BOLD, SIZE_SMALL) with crisp pixel outline.

const ORANGE_BG := Color(0xFF / 255.0, 0x40 / 255.0, 0x0E / 255.0, 1.0) # #FF400E (16728334)
const CONCRETE_BG := Color(0xB8 / 255.0, 0xA9 / 255.0, 0xA3 / 255.0, 1.0) # #B8A9A3 (12102307)
const BAR_DARK := Color(0x2A / 255.0, 0x18 / 255.0, 0x15 / 255.0, 0.96) # #2A1815 (2758677)
const CARD_GRAY := Color(0x71 / 255.0, 0x62 / 255.0, 0x5C / 255.0, 1.0) # #71625C (7430492)
const TITLE_DARK := Color(0x91 / 255.0, 0x1E / 255.0, 0x00 / 255.0, 1.0) # #911E00 (9510656)

const ACCENT := ORANGE_BG
const ACCENT_BRIGHT := Color(1.0, 0.50, 0.16, 1.0)
const PANEL_BG := Color(0.14, 0.08, 0.07, 0.90)
const PANEL_BORDER := Color(1.0, 1.0, 1.0, 0.78)
const BTN_BG := Color(0.16, 0.09, 0.08, 0.92)
const BTN_HOVER := BAR_DARK
const BTN_PRESSED := Color(0.42, 0.13, 0.05, 1.0)

static var _cached_font: Font = null


static func get_game_font() -> Font:
	if _cached_font != null:
		return _cached_font
	var f: FontFile = load("res://assets/fonts/playman_bold.ttf") as FontFile
	if f != null:
		f.antialiasing = TextServer.FONT_ANTIALIASING_NONE
		f.hinting = TextServer.HINTING_NORMAL
		f.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
		f.generate_mipmaps = false
		f.multichannel_signed_distance_field = false
		f.oversampling = 1.0
		_cached_font = f
		return _cached_font
	_cached_font = ThemeDB.fallback_font
	return _cached_font


static func draw_outlined_string(
	canvas: CanvasItem,
	font: Font,
	pos: Vector2,
	text_val: String,
	align: HorizontalAlignment,
	width: float,
	font_size: int,
	color: Color,
	outline_color: Color = Color.BLACK,
	outline_px: int = 1
) -> void:
	## Exact 4-way crisp pixel outline matching GameEngine.a(1024, ...).
	if outline_px > 0 and outline_color.a > 0.0:
		var d := float(outline_px)
		canvas.draw_string(font, pos + Vector2(-d, 0), text_val, align, width, font_size, outline_color)
		canvas.draw_string(font, pos + Vector2(d, 0), text_val, align, width, font_size, outline_color)
		canvas.draw_string(font, pos + Vector2(0, -d), text_val, align, width, font_size, outline_color)
		canvas.draw_string(font, pos + Vector2(0, d), text_val, align, width, font_size, outline_color)
	canvas.draw_string(font, pos, text_val, align, width, font_size, color)


static func build_theme() -> Theme:
	var th := Theme.new()
	var game_font := get_game_font()
	th.default_font = game_font

	# PanelContainer style
	var panel_sb := StyleBoxFlat.new()
	panel_sb.bg_color = PANEL_BG
	panel_sb.border_color = PANEL_BORDER
	panel_sb.set_border_width_all(1)
	panel_sb.set_corner_radius_all(3)
	panel_sb.set_content_margin_all(6)
	th.set_stylebox("panel", "PanelContainer", panel_sb)

	# Labels (crisp white + 1px black outline)
	th.set_font("font", "Label", game_font)
	th.set_color("font_color", "Label", Color.WHITE)
	th.set_color("font_outline_color", "Label", Color.BLACK)
	th.set_constant("outline_size", "Label", 2)

	# Button styles (compact J2ME-faithful framing)
	var btn_normal := StyleBoxFlat.new()
	btn_normal.bg_color = BTN_BG
	btn_normal.border_color = Color(1.0, 1.0, 1.0, 0.55)
	btn_normal.set_border_width_all(1)
	btn_normal.set_corner_radius_all(2)
	btn_normal.content_margin_left = 8
	btn_normal.content_margin_right = 8
	btn_normal.content_margin_top = 3
	btn_normal.content_margin_bottom = 3

	var btn_hover := StyleBoxFlat.new()
	btn_hover.bg_color = BTN_HOVER
	btn_hover.border_color = Color.WHITE
	btn_hover.border_width_top = 2
	btn_hover.border_width_bottom = 2
	btn_hover.border_width_left = 1
	btn_hover.border_width_right = 1
	btn_hover.set_corner_radius_all(2)
	btn_hover.content_margin_left = 8
	btn_hover.content_margin_right = 8
	btn_hover.content_margin_top = 3
	btn_hover.content_margin_bottom = 3

	var btn_pressed := StyleBoxFlat.new()
	btn_pressed.bg_color = BTN_PRESSED
	btn_pressed.border_color = Color(1.0, 0.85, 0.25, 1.0)
	btn_pressed.set_border_width_all(1)
	btn_pressed.set_corner_radius_all(2)
	btn_pressed.content_margin_left = 8
	btn_pressed.content_margin_right = 8
	btn_pressed.content_margin_top = 3
	btn_pressed.content_margin_bottom = 3

	var btn_focus := btn_hover.duplicate()

	th.set_font("font", "Button", game_font)
	th.set_stylebox("normal", "Button", btn_normal)
	th.set_stylebox("hover", "Button", btn_hover)
	th.set_stylebox("pressed", "Button", btn_pressed)
	th.set_stylebox("focus", "Button", btn_focus)
	th.set_color("font_color", "Button", Color.WHITE)
	th.set_color("font_hover_color", "Button", ORANGE_BG)
	th.set_color("font_focus_color", "Button", ORANGE_BG)
	th.set_color("font_pressed_color", "Button", Color(1.0, 0.85, 0.25, 1.0))
	th.set_color("font_outline_color", "Button", Color.BLACK)
	th.set_constant("outline_size", "Button", 2)

	# RichTextLabel
	th.set_font("normal_font", "RichTextLabel", game_font)
	th.set_font("bold_font", "RichTextLabel", game_font)
	th.set_color("font_outline_color", "RichTextLabel", Color.BLACK)
	th.set_constant("outline_size", "RichTextLabel", 1)

	# ProgressBar
	var pb_bg := StyleBoxFlat.new()
	pb_bg.bg_color = Color(0.05, 0.05, 0.05, 0.9)
	pb_bg.border_color = Color(0.6, 0.6, 0.6, 0.8)
	pb_bg.set_border_width_all(1)
	pb_bg.set_corner_radius_all(2)

	var pb_fill := StyleBoxFlat.new()
	pb_fill.bg_color = ACCENT_BRIGHT
	pb_fill.set_corner_radius_all(1)

	th.set_stylebox("background", "ProgressBar", pb_bg)
	th.set_stylebox("fill", "ProgressBar", pb_fill)

	# HSlider (retro crisp Playman volume bars: dark charcoal track, orange fill, pixel handle)
	var sl_track := StyleBoxFlat.new()
	sl_track.bg_color = BAR_DARK
	sl_track.border_color = Color.WHITE
	sl_track.set_border_width_all(1)
	sl_track.set_corner_radius_all(0)
	sl_track.content_margin_top = 5
	sl_track.content_margin_bottom = 5

	var sl_fill := StyleBoxFlat.new()
	sl_fill.bg_color = ORANGE_BG
	sl_fill.border_color = Color.WHITE
	sl_fill.border_width_top = 1
	sl_fill.border_width_bottom = 1
	sl_fill.border_width_left = 1
	sl_fill.set_corner_radius_all(0)

	var sl_fill_hi := StyleBoxFlat.new()
	sl_fill_hi.bg_color = Color(1.0, 0.41, 0.16, 1.0)
	sl_fill_hi.border_color = Color(1.0, 0.85, 0.25, 1.0)
	sl_fill_hi.border_width_top = 1
	sl_fill_hi.border_width_bottom = 1
	sl_fill_hi.border_width_left = 1
	sl_fill_hi.set_corner_radius_all(0)

	var grab_n := _make_slider_grabber(false)
	var grab_h := _make_slider_grabber(true)
	th.set_stylebox("slider", "HSlider", sl_track)
	th.set_stylebox("grabber_area", "HSlider", sl_fill)
	th.set_stylebox("grabber_area_highlight", "HSlider", sl_fill_hi)
	th.set_icon("grabber", "HSlider", grab_n)
	th.set_icon("grabber_highlight", "HSlider", grab_h)
	th.set_icon("grabber_disabled", "HSlider", grab_n)

	return th


static func _make_slider_grabber(highlight: bool) -> ImageTexture:
	var w := 10
	var h := 18
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var border_col := Color(1.0, 0.85, 0.25, 1.0) if highlight else Color.WHITE
	var inner_col := BAR_DARK
	var fill_col := Color(1.0, 0.85, 0.25, 1.0) if highlight else ORANGE_BG
	for y in range(h):
		for x in range(w):
			if x == 0 or y == 0 or x == w - 1 or y == h - 1:
				img.set_pixel(x, y, border_col)
			elif x == 1 or y == 1 or x == w - 2 or y == h - 2:
				img.set_pixel(x, y, inner_col)
			else:
				img.set_pixel(x, y, fill_col)
	return ImageTexture.create_from_image(img)
