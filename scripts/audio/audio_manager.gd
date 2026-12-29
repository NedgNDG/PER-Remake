extends Node

const AUDIO_DIR := "res://assets/audio/"
const TRACK_COUNT := 17
const SFX_IDS := [1, 2, 3]
const SFX_POOL_SIZE := 4
const INTRO_MUSIC_TRACK := 0
const MENU_MUSIC_TRACK := 4

var _music_player: AudioStreamPlayer
var _sfx_pool: Array[AudioStreamPlayer] = []
var _sfx_cursor: int = 0
var _stream_cache: Dictionary = {}
var _group_track_rot: Array[int] = [0, 0, 0, 0]

var _music_volume: float = 0.85
var _sfx_volume: float = 0.90
var _muted: bool = false
var _ducked: bool = false
var _current_track: int = -1
var _paused_by_focus: bool = false


func _ready() -> void:
	_music_player = AudioStreamPlayer.new()
	_music_player.name = "MusicPlayer"
	_music_player.max_polyphony = 1
	add_child(_music_player)

	for i in range(SFX_POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.name = "SfxPlayer%d" % i
		p.max_polyphony = 1
		add_child(p)
		_sfx_pool.append(p)

	_apply_volumes()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if _music_player != null and _music_player.playing:
			_music_player.stream_paused = true
			_paused_by_focus = true
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		if _paused_by_focus and _music_player != null:
			_music_player.stream_paused = false
			_paused_by_focus = false


func get_track_stream(track_id: int) -> AudioStream:
	if track_id < 0 or track_id >= TRACK_COUNT:
		return null
	if _stream_cache.has(track_id):
		return _stream_cache[track_id]
	var path := AUDIO_DIR + "track_%02d.ogg" % track_id
	var stream: AudioStream = null
	if ResourceLoader.exists(path):
		stream = load(path) as AudioStream
	if stream == null:
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty():
			stream = AudioStreamOggVorbis.load_from_buffer(bytes)
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = not SFX_IDS.has(track_id)
	_stream_cache[track_id] = stream
	return stream


func is_track_looping(track_id: int) -> bool:
	var stream := get_track_stream(track_id)
	if stream is AudioStreamOggVorbis:
		return (stream as AudioStreamOggVorbis).loop
	return false


func play_intro_music() -> void:
	play_music(INTRO_MUSIC_TRACK)


func play_menu_music() -> void:
	play_music(MENU_MUSIC_TRACK)


func reset_level_music_rotation() -> void:
	_group_track_rot = [0, 0, 0, 0]


func select_level_music_track(district_id: int, mission_mode: int, advance_rotation: bool = true) -> int:
	## Exact port of GameEngine.a(boolean) (lines 4985-4998):
	## - Warmup 1 & 2 (mode 4, 5): track 4
	## - All other modes (0, 1, 2, 3): 4 district groups (district_id / 3) x 3 rotating tracks (5..16)
	if mission_mode == 4 or mission_mode == 5:
		return MENU_MUSIC_TRACK
	var group := clampi(district_id / 3, 0, 3)
	if advance_rotation:
		_group_track_rot[group] = (_group_track_rot[group] + 1) % 3
	var offset := (_group_track_rot[group] + 2) % 3
	return 5 + group * 3 + offset


func play_level_music(district_id: int, mission_mode: int, advance_rotation: bool = true) -> int:
	var tid := select_level_music_track(district_id, mission_mode, advance_rotation)
	play_music(tid)
	return tid


func play_music(track_id: int) -> void:
	if _current_track == track_id and _music_player != null and _music_player.playing and not _muted:
		return
	var stream := get_track_stream(track_id)
	if stream == null:
		return
	if _music_player != null:
		_music_player.stop()
		_music_player.stream = null
	_current_track = track_id
	_music_player.stream = stream
	_music_player.stream_paused = false
	_paused_by_focus = false
	_apply_volumes()
	if not _muted:
		_music_player.play()


func stop_music() -> void:
	_current_track = -1
	_paused_by_focus = false
	if _music_player != null:
		_music_player.stop()
		_music_player.stream = null


func play_sfx(track_id: int) -> void:
	if _muted or _sfx_volume <= 0.001:
		return
	var stream := get_track_stream(track_id)
	if stream == null:
		return
	var player := _sfx_pool[_sfx_cursor]
	_sfx_cursor = (_sfx_cursor + 1) % _sfx_pool.size()
	player.stop()
	player.stream = stream
	player.volume_db = linear_to_db(maxf(_sfx_volume, 0.0001))
	player.play()


func set_ducked(ducked: bool) -> void:
	_ducked = ducked
	_apply_volumes()


func set_music_volume(v: float) -> void:
	_music_volume = clampf(v, 0.0, 1.0)
	_apply_volumes()


func set_sfx_volume(v: float) -> void:
	_sfx_volume = clampf(v, 0.0, 1.0)
	_apply_volumes()


func set_muted(muted: bool) -> void:
	_muted = muted
	if _muted:
		if _music_player != null and _music_player.playing:
			_music_player.stream_paused = true
	else:
		if _music_player != null and _current_track >= 0:
			if _music_player.playing:
				_music_player.stream_paused = false
			else:
				_music_player.play()
	_apply_volumes()


func is_muted() -> bool:
	return _muted


func get_current_track() -> int:
	return _current_track


func _apply_volumes() -> void:
	if _music_player == null:
		return
	var eff := _music_volume * (0.35 if _ducked else 1.0)
	if _muted or eff <= 0.001:
		_music_player.volume_db = -80.0
	else:
		_music_player.volume_db = linear_to_db(eff)
