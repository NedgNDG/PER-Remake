class_name MultiplayerSession
extends RefCounted

## Hot-seat local multiplayer session manager (up to 8 players)
## ranking participants by combined Time and Score just like original Playman.

const MAX_PLAYERS := 8

var players: Array[Dictionary] = []
var current_index: int = 0


func setup_players(player_list: Array[Dictionary]) -> void:
	players.clear()
	current_index = 0
	for i in range(mini(player_list.size(), MAX_PLAYERS)):
		var p: Dictionary = player_list[i]
		players.append({
			"index": i,
			"name": str(p.get("name", "Player %d" % (i + 1))),
			"char_id": clampi(int(p.get("char_id", i)), 0, RunnerSkeleton.CHARACTER_COUNT - 1),
			"score": 0,
			"time_ms": 0,
			"completed": false,
			"disqualified": false,
		})


func get_current_player() -> Dictionary:
	if players.is_empty():
		return {}
	return players[clampi(current_index, 0, players.size() - 1)]


func record_turn_result(score: int, time_ms: int, disqualified: bool = false) -> void:
	if current_index < 0 or current_index >= players.size():
		return
	players[current_index]["score"] = score
	players[current_index]["time_ms"] = time_ms
	players[current_index]["completed"] = not disqualified
	players[current_index]["disqualified"] = disqualified


func advance_turn() -> bool:
	## Returns true if another player remains, false when all turns are finished.
	current_index += 1
	return current_index < players.size()


static func rank_points_for_place(place_zero_based: int, disqualified: bool) -> int:
	## Exact port of GameEngine.d_ri(rank_0based, completed) (line 5050).
	if disqualified:
		return 0
	return 10 if place_zero_based == 0 else maxi(0, 7 - place_zero_based)


func compute_tab_tables() -> Dictionary:
	## Returns exact GameEngine.L(12..14) tables: "time", "score", and "overall".
	var active: Array[Dictionary] = []
	var dq: Array[Dictionary] = []
	for p in players:
		var cp := p.duplicate(true)
		if bool(cp["disqualified"]) or not bool(cp["completed"]):
			dq.append(cp)
		else:
			active.append(cp)

	var time_pts: Dictionary = {}
	var score_pts: Dictionary = {}

	# Tab 0: Time (ascending, DQ last)
	var by_time := active.duplicate(true)
	by_time.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["time_ms"]) < int(b["time_ms"]))
	var time_table: Array[Dictionary] = []
	for i in range(by_time.size()):
		var e: Dictionary = by_time[i]
		var pts := rank_points_for_place(i, false)
		time_pts[int(e["index"])] = pts
		e["rank"] = i + 1
		e["points"] = pts
		e["disqualified"] = false
		time_table.append(e)
	for p in dq:
		var e2: Dictionary = p.duplicate(true)
		time_pts[int(e2["index"])] = 0
		e2["rank"] = players.size()
		e2["points"] = 0
		e2["disqualified"] = true
		time_table.append(e2)

	# Tab 1: Score (descending, DQ last)
	var by_score := active.duplicate(true)
	by_score.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["score"]) > int(b["score"]))
	var score_table: Array[Dictionary] = []
	for i in range(by_score.size()):
		var e: Dictionary = by_score[i]
		var pts := rank_points_for_place(i, false)
		score_pts[int(e["index"])] = pts
		e["rank"] = i + 1
		e["points"] = pts
		e["disqualified"] = false
		score_table.append(e)
	for p in dq:
		var e2: Dictionary = p.duplicate(true)
		score_pts[int(e2["index"])] = 0
		e2["rank"] = players.size()
		e2["points"] = 0
		e2["disqualified"] = true
		score_table.append(e2)

	# Tab 2: Overall (sum of time_points + score_points descending; shared ranks on ties)
	var overall: Array[Dictionary] = []
	for p in players:
		var e: Dictionary = p.duplicate(true)
		var idx := int(e["index"])
		var tp := int(time_pts.get(idx, 0))
		var sp := int(score_pts.get(idx, 0))
		var tot := tp + sp
		e["time_points"] = tp
		e["score_points"] = sp
		e["points"] = tot
		e["rank_points"] = tot
		e["disqualified"] = bool(e["disqualified"]) or not bool(e["completed"])
		overall.append(e)

	overall.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa := int(a["points"])
		var pb := int(b["points"])
		if pa != pb:
			return pa > pb
		var sa := int(a["score"])
		var sb := int(b["score"])
		if sa != sb:
			return sa > sb
		return int(a["time_ms"]) < int(b["time_ms"])
	)

	var cur_rank := 0
	var tie_step := 1
	var prev_pts := 999999
	for i in range(overall.size()):
		var pts := int(overall[i]["points"])
		if pts < prev_pts:
			cur_rank += tie_step
			tie_step = 1
		else:
			tie_step += 1
		overall[i]["rank"] = cur_rank
		prev_pts = pts

	return {
		"time": time_table,
		"score": score_table,
		"overall": overall,
	}


func compute_rankings() -> Array[Dictionary]:
	var tables := compute_tab_tables()
	var out: Array[Dictionary] = tables["overall"]
	return out
