class_name TileCollision
extends RefCounted

## Tile collision & parkour environment queries for Playman Extreme Running (32x32 tiles).
## Handles all 18 tile IDs present across all 12 original districts.

const TILE_PX := 32.0
const TILE_SIZE := 32

var width: int = 0
var height: int = 0
var tiles: PackedInt32Array = PackedInt32Array()
var lowest_solid_row: PackedInt32Array = PackedInt32Array()


func setup(w: int, h: int, tile_data: PackedInt32Array) -> void:
	width = maxi(0, w)
	height = maxi(0, h)
	tiles = tile_data.duplicate()
	_compute_lowest_solid_rows()


func setup_from_district(district_data: Dictionary) -> void:
	var w := int(district_data.get("width", 0))
	var h := int(district_data.get("height", 0))
	var raw: Array = district_data.get("tiles", [])
	var packed := PackedInt32Array()
	packed.resize(raw.size())
	for i in range(raw.size()):
		packed[i] = int(raw[i])
	setup(w, h, packed)


func _compute_lowest_solid_rows() -> void:
	lowest_solid_row.resize(width)
	for x in range(width):
		var best := height
		for y in range(height - 1, -1, -1):
			var t := get_tile(x, y)
			if t in [1, 3, 5, 6, 7, 8]:
				best = y
				break
		lowest_solid_row[x] = best


func get_lowest_solid_y(world_x: float) -> float:
	if width <= 0:
		return float(height * TILE_SIZE)
	var tx := clampi(int(floorf(world_x / TILE_PX)), 0, width - 1)
	var row := int(lowest_solid_row[tx])
	if row >= height:
		return float(height * TILE_SIZE)
	return float(row * TILE_SIZE)


func get_tile(tx: int, ty: int) -> int:
	if tx < 0 or ty < 0 or tx >= width or ty >= height:
		return -1
	return int(tiles[ty * width + tx])


func get_tile_at_world(pos: Vector2) -> int:
	return get_tile(int(floorf(pos.x / TILE_PX)), int(floorf(pos.y / TILE_PX)))


func get_floor_surface_y(tx: int, ty: int, local_x: float) -> float:
	## Returns the world Y of the walkable floor surface inside tile (tx, ty) at local_x in [0..32],
	## or -1.0 if this tile has no walkable top surface at local_x.
	var t := get_tile(tx, ty)
	var base_y := float(ty * TILE_SIZE)
	var lx := clampf(local_x, 0.0, TILE_PX)
	match t:
		1, 3, 5, 6:
			return base_y
		7: # 45° slope going up-right
			return base_y + (TILE_PX - lx)
		8: # 45° slope going down-right
			return base_y + lx
		13: # narrow box on left side of tile
			return base_y if lx <= 12.0 else -1.0
		14: # narrow box on right side of tile
			return base_y if lx >= 20.0 else -1.0
		20: # low vault obstacle top
			return base_y + 12.0
		21: # overhead beam top
			return base_y
		_:
			return -1.0


func find_floor_below(pos: Vector2, max_drop: float = 16.0, prev_y: float = -99999.0) -> Dictionary:
	## Finds nearest walkable surface near pos.y (within [prev_y - 12 .. pos.y + max_drop]).
	var tx := int(floorf(pos.x / TILE_PX))
	var local_x := pos.x - float(tx * TILE_SIZE)
	var start_ty := int(floorf((minf(pos.y, prev_y if prev_y > -9000.0 else pos.y) - 12.0) / TILE_PX))
	var end_ty := int(floorf((pos.y + max_drop) / TILE_PX))
	var best_y := 999999.0
	var best_tile := 0
	var best_tx := tx
	var best_ty := -1
	var found := false

	for ty in range(start_ty, end_ty + 1):
		var sy := get_floor_surface_y(tx, ty, local_x)
		if sy < 0.0:
			continue
		var check_from := (prev_y - 14.0) if prev_y > -9000.0 else (pos.y - 14.0)
		if sy >= check_from and sy <= pos.y + max_drop:
			if sy < best_y:
				best_y = sy
				best_tile = get_tile(tx, ty)
				best_tx = tx
				best_ty = ty
				found = true

	return {"hit": found, "y": best_y, "tile": best_tile, "tx": best_tx, "ty": best_ty}


func has_wall_blocking(tx: int, ty: int, move_dir: int, rolling: bool = false) -> bool:
	var t := get_tile(tx, ty)
	if t <= 0:
		return false
	if move_dir > 0:
		if t in [1, 2, 5, 13, 17]:
			return true
	elif move_dir < 0:
		if t in [1, 4, 6, 14, 18]:
			return true
	if t == 21 and not rolling:
		return true
	return false


func is_climbable_wall(tx: int, ty: int, dir: int) -> bool:
	var t := get_tile(tx, ty)
	if dir > 0:
		return t in [1, 2, 5, 17]
	return t in [1, 4, 6, 18]


func is_solid_body_wall(tx: int, ty: int, dir: int) -> bool:
	var t := get_tile(tx, ty)
	if dir > 0:
		return t in [1, 2, 5, 17]
	return t in [1, 4, 6, 18]


func is_ladder_tile(tx: int, ty: int, dir: int = 0) -> bool:
	var t := get_tile(tx, ty)
	if dir > 0:
		return t == 17
	if dir < 0:
		return t == 18
	return t == 17 or t == 18


func is_pole_tile(tx: int, ty: int) -> bool:
	return get_tile(tx, ty) == 22


func is_overhead_bar(tx: int, ty: int) -> bool:
	return get_tile(tx, ty) == 19


func is_low_obstacle(tx: int, ty: int) -> bool:
	var t := get_tile(tx, ty)
	return t == 20 or t == 13 or t == 14


func is_low_ceiling(tx: int, ty: int) -> bool:
	return get_tile(tx, ty) == 21


func is_ledge_corner(tx: int, ty: int, dir: int) -> bool:
	## Fixed corner detection: matches explicit roof corners (5/13 right, 6/14 left)
	## AND any climbable vertical wall tile whose tile directly above is open!
	var t := get_tile(tx, ty)
	var above := get_tile(tx, ty - 1)
	var open_above := above == 0 or above == 63 or above == -1
	if dir > 0:
		if t in [5, 13] and open_above:
			return true
		if t in [1, 2, 17] and open_above and get_floor_surface_y(tx, ty, 4.0) >= 0.0:
			return true
		# Also allow grabbing right wall corner from an adjacent side column when open above
		if t == 2 and open_above:
			return true
	else:
		if t in [6, 14] and open_above:
			return true
		if t in [1, 4, 18] and open_above and get_floor_surface_y(tx, ty, 28.0) >= 0.0:
			return true
		if t == 4 and open_above:
			return true
	return false


func find_wall_ahead(pos: Vector2, dir: int, max_dist: float = 18.0, check_low: bool = true) -> Dictionary:
	var sample_ys: Array[float] = [pos.y - 26.0, pos.y - 16.0]
	if check_low:
		sample_ys.append(pos.y - 6.0)
	var probe_x := pos.x + float(dir) * max_dist
	var tx_start := int(floorf(pos.x / TILE_PX))
	var tx_end := int(floorf(probe_x / TILE_PX))
	var step := 1 if dir > 0 else -1

	var tx := tx_start
	while true:
		for sy in sample_ys:
			var ty := int(floorf(sy / TILE_PX))
			if is_climbable_wall(tx, ty, dir):
				var wall_x := float(tx * TILE_SIZE) if dir > 0 else float((tx + 1) * TILE_SIZE)
				var dist := (wall_x - pos.x) * float(dir)
				if dist >= -10.0 and dist <= max_dist:
					return {
						"hit": true,
						"tx": tx,
						"ty": ty,
						"wall_x": wall_x,
						"tile": get_tile(tx, ty),
						"dist": dist,
					}
		if tx == tx_end:
			break
		tx += step
	return {"hit": false}


func find_ledge_corner(pos: Vector2, dir: int, max_dist: float = 20.0) -> Dictionary:
	## Generous corner grab window so climbing to the top of ANY wall cleanly mantles.
	var base_tx := int(floorf(pos.x / TILE_PX))
	var offsets: Array[int] = [0, dir]
	for off in offsets:
		var tx := base_tx + off
		var wall_x := float(tx * TILE_SIZE) if dir > 0 else float((tx + 1) * TILE_SIZE)
		var dist := (wall_x - pos.x) * float(dir)
		if dist < -14.0 or dist > max_dist:
			continue
		var min_ty := int(floorf((pos.y - 44.0) / TILE_PX))
		var max_ty := int(floorf((pos.y + 8.0) / TILE_PX))
		for ty in range(min_ty, max_ty + 1):
			if is_ledge_corner(tx, ty, dir):
				var corner_y := float(ty * TILE_SIZE)
				var hand_y := pos.y - 28.0
				# Hand is within [corner_y - 16 .. corner_y + 24]
				if hand_y >= corner_y - 16.0 and hand_y <= corner_y + 24.0:
					return {
						"hit": true,
						"tx": tx,
						"ty": ty,
						"wall_x": wall_x,
						"corner_y": corner_y,
						"roof_x": wall_x + float(dir) * 14.0,
					}
	return {"hit": false}


func find_ladder_nearby(pos: Vector2, dir: int = 0) -> Dictionary:
	var tx_center := int(floorf(pos.x / TILE_PX))
	var ty_center := int(floorf((pos.y - 16.0) / TILE_PX))
	for dx in [0, 1, -1]:
		for dy in [0, -1, 1]:
			var tx: int = tx_center + int(dx)
			var ty: int = ty_center + int(dy)
			if is_ladder_tile(tx, ty, dir):
				var t := get_tile(tx, ty)
				var face_dir := 1 if t == 17 else -1
				var lx := float(tx * TILE_SIZE) - 2.0 if face_dir > 0 else float((tx + 1) * TILE_SIZE) + 2.0
				if absf(lx - pos.x) <= 22.0:
					return {"hit": true, "tx": tx, "ty": ty, "x": lx, "dir": face_dir}
	return {"hit": false}


func find_pole_nearby(pos: Vector2, max_dist_x: float = 20.0) -> Dictionary:
	var tx_center := int(floorf(pos.x / TILE_PX))
	var ty_center := int(floorf((pos.y - 18.0) / TILE_PX))
	for dx in [0, 1, -1]:
		for dy in [0, -1, 1]:
			var tx: int = tx_center + int(dx)
			var ty: int = ty_center + int(dy)
			if is_pole_tile(tx, ty):
				var px := float(tx * TILE_SIZE) + 16.0
				if absf(px - pos.x) <= max_dist_x:
					return {"hit": true, "tx": tx, "ty": ty, "x": px}
	return {"hit": false}


func find_overhead_bar_nearby(pos: Vector2) -> Dictionary:
	var tx := int(floorf(pos.x / TILE_PX))
	var ty := int(floorf((pos.y - 34.0) / TILE_PX))
	for dy in [0, -1]:
		if is_overhead_bar(tx, ty + dy):
			return {"hit": true, "tx": tx, "ty": ty + dy, "y": float((ty + dy) * TILE_SIZE) + 34.0}
	return {"hit": false}


func find_low_obstacle_ahead(pos: Vector2, dir: int, max_dist: float = 34.0) -> Dictionary:
	var sample_ys: Array[float] = [pos.y - 6.0, pos.y + 4.0, pos.y + 16.0]
	var base_tx := int(floorf(pos.x / TILE_PX))
	for off in [0, dir, dir * 2]:
		var tx: int = base_tx + int(off)
		var ox := float(tx * TILE_SIZE) + 16.0
		var dist := (ox - pos.x) * float(dir)
		if dist < -18.0 or dist > max_dist:
			continue
		for sy in sample_ys:
			var ty := int(floorf(sy / TILE_PX))
			if is_low_obstacle(tx, ty):
				return {"hit": true, "tx": tx, "ty": ty, "x": ox, "y": float(ty * TILE_SIZE), "tile": get_tile(tx, ty)}
	return {"hit": false}


func is_near_dropoff(pos: Vector2, dir: int, ahead_dist: float = 28.0) -> bool:
	var cur := find_floor_below(pos, 10.0)
	if not bool(cur["hit"]):
		return false
	var ahead_pos := Vector2(pos.x + float(dir) * ahead_dist, pos.y)
	var fwd := find_floor_below(ahead_pos, 16.0)
	return not bool(fwd["hit"])


func has_low_ceiling_above(pos: Vector2) -> bool:
	var tx := int(floorf(pos.x / TILE_PX))
	var ty := int(floorf((pos.y - 24.0) / TILE_PX))
	return is_low_ceiling(tx, ty)
