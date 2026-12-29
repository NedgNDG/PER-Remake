class_name LevelRenderer
extends Node2D

const TILE_PX := 32

var district_id: int = 0
var mission_index: int = 0
var district_data: Dictionary = {}
var map_width: int = 0
var map_height: int = 0
var tiles: PackedInt32Array = PackedInt32Array()
var scene_root: int = -1
var show_collision_debug: bool = false
var collected_flags: PackedInt32Array = PackedInt32Array()
var active_flag_index: int = 0
var last_render_stats: Dictionary = {}

var _anim_ms: int = 0


func load_district(dist_id: int, miss_idx: int = 0) -> bool:
	var count := AssetDb.get_district_count()
	if count <= 0:
		return false
	district_id = clampi(dist_id, 0, count - 1)
	district_data = AssetDb.get_district(district_id)
	if district_data.is_empty():
		return false

	map_width = int(district_data.get("width", 0))
	map_height = int(district_data.get("height", 0))
	scene_root = int(district_data.get("scene_root", -1))

	var raw_tiles: Array = district_data.get("tiles", [])
	tiles.resize(raw_tiles.size())
	for i in range(raw_tiles.size()):
		tiles[i] = int(raw_tiles[i])

	var missions: Array = district_data.get("missions", [])
	mission_index = clampi(miss_idx, 0, maxi(0, missions.size() - 1))
	collected_flags = PackedInt32Array()
	active_flag_index = 0
	queue_redraw()
	return true


func get_current_mission() -> Dictionary:
	var missions: Array = district_data.get("missions", [])
	if missions.is_empty():
		return {}
	return missions[clampi(mission_index, 0, missions.size() - 1)]


func get_world_pixel_size() -> Vector2:
	return Vector2(float(map_width * TILE_PX), float(map_height * TILE_PX))


func get_tile(tx: int, ty: int) -> int:
	if tx < 0 or ty < 0 or tx >= map_width or ty >= map_height:
		return -1
	return tiles[ty * map_width + tx]


func get_spawn_pixel_pos() -> Vector2:
	var m := get_current_mission()
	var s: Array = m.get("start", [map_width / 2, map_height / 2])
	return Vector2(float(s[0]) * float(TILE_PX) + 16.0, float(s[1]) * float(TILE_PX) + 16.0)


func _has_any_collected_flag() -> bool:
	for cf in collected_flags:
		if cf != 0:
			return true
	return false


func get_animated_scene_frames(mode_id: int) -> Vector2i:
	if _has_any_collected_flag():
		if mode_id == 4 or mode_id == 5 or (mode_id == 3 and district_id in [2, 3, 6]):
			return Vector2i(2, 3)
	return Vector2i(0, 1)


func get_scene_frame() -> int:
	# Matches GameEngine.aU() frame selection for district buildings/overlays
	match district_id:
		0, 2, 3, 6:
			return 4
		5:
			return 2
		_:
			return 0


func _process(_delta: float) -> void:
	_anim_ms = Time.get_ticks_msec()
	queue_redraw()


func _get_visible_world_rect() -> Rect2:
	var cam := get_viewport().get_camera_2d()
	if cam == null:
		return Rect2()
	var vp := get_viewport_rect().size
	var inv_zoom := Vector2(1.0 / maxf(cam.zoom.x, 0.01), 1.0 / maxf(cam.zoom.y, 0.01))
	var half := vp * inv_zoom * 0.5
	var center := cam.get_screen_center_position()
	return Rect2(center - half - Vector2(64.0, 64.0), half * 2.0 + Vector2(128.0, 128.0))


func _draw() -> void:
	if scene_root < 0:
		return

	var vis_rect := _get_visible_world_rect()
	var m := get_current_mission()
	var mode_id := int(m.get("mode", 0))
	var animated_scene := (
		mode_id == 4 or mode_id == 5
		or (mode_id == 3 and district_id in [2, 3, 5, 6])
	)

	if animated_scene:
		var frames := get_animated_scene_frames(mode_id)
		var pulse := 0.5 + 0.5 * sin(float(_anim_ms) * 0.004)
		last_render_stats = KSceneRenderer.draw_object_interp(
			self, scene_root, frames.x, frames.y, pulse, Vector2.ZERO, 1024, false, vis_rect
		)
	else:
		last_render_stats = KSceneRenderer.draw_object(
			self, scene_root, get_scene_frame(), Vector2.ZERO, 1024, false, vis_rect
		)

	_draw_mission_markers(m, mode_id)

	if show_collision_debug:
		_draw_collision_debug(vis_rect, m)


func _draw_mission_markers(m: Dictionary, mode_id: int) -> void:
	var flags: Array = m.get("flags", [])
	var anim_frame := (_anim_ms >> 7) % 3 # ~8 FPS waving flag
	for i in range(flags.size()):
		if i < collected_flags.size() and collected_flags[i] != 0:
			continue # already collected!
		var fpos: Array = flags[i]
		var wx := float(fpos[0]) * float(TILE_PX) + 16.0
		var wy := float(fpos[1]) * float(TILE_PX) + 16.0
		# In Sprint (mode 0), upcoming flags beyond active_flag_index show greyed-out (140)
		var sid := 140 if (mode_id == 0 and i != active_flag_index) else (137 + anim_frame)
		AssetDb.draw_sprite(self, sid, Vector2(wx, wy), 3, 0)

	var goal: Variant = m.get("goal", null)
	if goal is Array and (goal as Array).size() >= 2:
		var gx := float(goal[0]) * float(TILE_PX) + 16.0
		var gy := float(goal[1]) * float(TILE_PX) + 16.0
		AssetDb.draw_sprite(self, 191, Vector2(gx, gy), 3, 0)


func _draw_collision_debug(vis_rect: Rect2, m: Dictionary) -> void:
	var x0 := clampi(int(floorf(vis_rect.position.x / float(TILE_PX))) - 1, 0, map_width - 1) if vis_rect.size.x > 0 else 0
	var y0 := clampi(int(floorf(vis_rect.position.y / float(TILE_PX))) - 1, 0, map_height - 1) if vis_rect.size.y > 0 else 0
	var x1 := clampi(int(ceilf(vis_rect.end.x / float(TILE_PX))) + 1, 0, map_width - 1) if vis_rect.size.x > 0 else map_width - 1
	var y1 := clampi(int(ceilf(vis_rect.end.y / float(TILE_PX))) + 1, 0, map_height - 1) if vis_rect.size.y > 0 else map_height - 1

	for ty in range(y0, y1 + 1):
		for tx in range(x0, x1 + 1):
			var t := get_tile(tx, ty)
			if t <= 0:
				continue
			var col := _tile_debug_color(t)
			var r := Rect2(float(tx * TILE_PX), float(ty * TILE_PX), float(TILE_PX), float(TILE_PX))
			draw_rect(r, col, true)
			draw_rect(r, Color(col.r, col.g, col.b, 0.8), false, 1.0)

	# Start / Bot markers
	var s: Array = m.get("start", [])
	if s.size() >= 2:
		var sp := Vector2(float(s[0]) * float(TILE_PX) + 16.0, float(s[1]) * float(TILE_PX) + 16.0)
		draw_circle(sp, 8.0, Color(0.1, 1.0, 0.35, 0.85))
	var b: Variant = m.get("bot_start", null)
	if b is Array and (b as Array).size() >= 2:
		var bp := Vector2(float(b[0]) * float(TILE_PX) + 16.0, float(b[1]) * float(TILE_PX) + 16.0)
		draw_circle(bp, 8.0, Color(0.2, 0.75, 1.0, 0.85))


static func _tile_debug_color(t: int) -> Color:
	if t == 63: # pigeon trigger
		return Color(1.0, 0.9, 0.2, 0.40)
	if t in [1, 3, 5, 6, 7, 8]: # solid floors/walls
		return Color(1.0, 0.35, 0.15, 0.32)
	if t in [11, 12]: # ledge corners
		return Color(0.15, 0.95, 0.5, 0.40)
	if t <= 26: # other collidable (ladders, poles, low vaults)
		return Color(0.25, 0.65, 1.0, 0.32)
	return Color(0.8, 0.4, 1.0, 0.18)
