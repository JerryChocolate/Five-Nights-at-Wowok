extends Node
class_name RoomAcoustics
## Sistem Akustik Ruangan Dinamis & Random Horror Cue Director untuk Gedung Paripurna:
## - Mengubah parameter Reverb & LPF/HPF secara halus berdasarkan zona posisi pemain
##   (Aula Paripurna, Koridor Marmer, Ruang Server, Pos Sekuriti, Ruang Kecil),
##   ditambah efek redam saat sembunyi di loker dan filter tipis saat melihat Tablet CCTV.
## - Memutar lapisan room-tone halus per zona di bus Ambience (otomatis padam saat blackout).
## - Memicu Random Horror Cues spasial 3D secara adaptif & sadar situasi, dengan slot
##   override `.mp3/.wav` di Inspector dan tidak pernah memancing AI musuh.

signal zone_changed(zone_id: StringName)
signal horror_cue_triggered(cue_id: StringName, world_pos: Vector3)

const PROFILES := {
	&"rotunda": {
		"sfx_room": 0.90, "sfx_damp": 0.34, "sfx_wet": 0.38, "sfx_dry": 0.86,
		"foot_room": 0.94, "foot_damp": 0.30, "foot_wet": 0.54, "foot_dry": 0.72,
		"voice_room": 0.88, "voice_damp": 0.36, "voice_wet": 0.42, "voice_dry": 0.82,
		"amb_lpf": 4200.0,
		"tone_rotunda": 0.24, "tone_server": 0.0, "tone_booth": 0.0,
	},
	&"corridor": {
		"sfx_room": 0.64, "sfx_damp": 0.48, "sfx_wet": 0.24, "sfx_dry": 0.90,
		"foot_room": 0.76, "foot_damp": 0.42, "foot_wet": 0.38, "foot_dry": 0.78,
		"voice_room": 0.62, "voice_damp": 0.46, "voice_wet": 0.26, "voice_dry": 0.86,
		"amb_lpf": 3500.0,
		"tone_rotunda": 0.09, "tone_server": 0.0, "tone_booth": 0.0,
	},
	&"server": {
		"sfx_room": 0.36, "sfx_damp": 0.32, "sfx_wet": 0.20, "sfx_dry": 0.90,
		"foot_room": 0.44, "foot_damp": 0.34, "foot_wet": 0.24, "foot_dry": 0.84,
		"voice_room": 0.40, "voice_damp": 0.38, "voice_wet": 0.18, "voice_dry": 0.88,
		"amb_lpf": 2900.0,
		"tone_rotunda": 0.0, "tone_server": 0.34, "tone_booth": 0.0,
	},
	&"booth": {
		"sfx_room": 0.22, "sfx_damp": 0.74, "sfx_wet": 0.07, "sfx_dry": 0.96,
		"foot_room": 0.26, "foot_damp": 0.72, "foot_wet": 0.10, "foot_dry": 0.92,
		"voice_room": 0.24, "voice_damp": 0.70, "voice_wet": 0.09, "voice_dry": 0.94,
		"amb_lpf": 3100.0,
		"tone_rotunda": 0.0, "tone_server": 0.0, "tone_booth": 0.22,
	},
	&"small_room": {
		"sfx_room": 0.32, "sfx_damp": 0.66, "sfx_wet": 0.11, "sfx_dry": 0.94,
		"foot_room": 0.36, "foot_damp": 0.64, "foot_wet": 0.15, "foot_dry": 0.88,
		"voice_room": 0.32, "voice_damp": 0.62, "voice_wet": 0.12, "voice_dry": 0.92,
		"amb_lpf": 3000.0,
		"tone_rotunda": 0.04, "tone_server": 0.0, "tone_booth": 0.0,
	},
}

const CUE_IDS: Array[StringName] = [
	&"creak",
	&"distant_slam",
	&"wall_knock",
	&"pipe_hiss",
	&"dome_groan",
	&"whisper_static",
]

@export_group("Acoustics Tuning")
@export var enabled: bool = true
@export var blend_speed: float = 4.2
@export var cues_enabled: bool = true
@export var base_cue_min_interval: float = 22.0
@export var base_cue_max_interval: float = 40.0

@export_group("Custom Room-Tone Overrides (.mp3 / .wav)")
@export var custom_tone_rotunda: AudioStream
@export var custom_tone_server: AudioStream
@export var custom_tone_booth: AudioStream

@export_group("Custom Horror Cue Overrides (.mp3 / .wav)")
@export var custom_creak: AudioStream
@export var custom_distant_slam: AudioStream
@export var custom_wall_knock: AudioStream
@export var custom_pipe_hiss: AudioStream
@export var custom_dome_groan: AudioStream
@export var custom_whisper_static: AudioStream

var world: World
var player: Player
var current_zone: StringName = &"booth"
var last_cue_id: StringName = &""

var _sfx_reverb: AudioEffectReverb
var _sfx_lpf: AudioEffectLowPassFilter
var _sfx_hpf: AudioEffectHighPassFilter
var _amb_lpf: AudioEffectLowPassFilter
var _voice_reverb: AudioEffectReverb
var _foot_reverb: AudioEffectReverb

var _tone_players: Dictionary = {} # StringName -> AudioStreamPlayer
var _tone_gains: Dictionary = {&"rotunda": 0.0, &"server": 0.0, &"booth": 0.0}
var _cue_streams: Dictionary = {} # StringName -> AudioStream
var _cue_player: AudioStreamPlayer3D

var _cue_timer: float = 18.0
var _idle_anchor: Vector3 = Vector3.INF
var _idle_time: float = 0.0


func bind(p_world: World, p_player: Player) -> void:
	world = p_world
	player = p_player
	if player and is_instance_valid(player):
		current_zone = classify_zone(player.global_position)
		_idle_anchor = player.global_position


func _ready() -> void:
	_cache_bus_effects()
	_setup_room_tones()
	_setup_cue_player()
	_cue_timer = randf_range(14.0, 24.0)


func _exit_tree() -> void:
	reset_bus_effects()


func _process(delta: float) -> void:
	if not enabled:
		return
	var listener_pos := _get_listener_position()
	var z := classify_zone(listener_pos)
	if z != current_zone:
		current_zone = z
		zone_changed.emit(current_zone)

	_update_bus_effects(delta)
	_update_room_tones(delta)
	_update_horror_cues(delta, listener_pos)


static func classify_zone(world_pos: Vector3) -> StringName:
	var zone_str := ParipurnaMinimap.get_zone_name(world_pos)
	match zone_str:
		"SIDANG PARIPURNA":
			return &"rotunda"
		"RUANG SERVER & GEN":
			return &"server"
		"POS SEKURITI":
			return &"booth"
		"RUANG PIMPINAN", "GUDANG BARAT DAYA", "LOUNGE TIMUR LAUT":
			return &"small_room"
		_:
			return &"corridor"


func _get_listener_position() -> Vector3:
	if player and is_instance_valid(player):
		return player.global_position
	if world and world.player and is_instance_valid(world.player):
		player = world.player
		return player.global_position
	return Vector3(23.5, 0.0, 20.8)


func _cache_bus_effects() -> void:
	var sfx_idx := AudioServer.get_bus_index(&"SFX")
	if sfx_idx != -1:
		for i in AudioServer.get_bus_effect_count(sfx_idx):
			var fx := AudioServer.get_bus_effect(sfx_idx, i)
			if fx is AudioEffectReverb and _sfx_reverb == null:
				_sfx_reverb = fx
			elif fx is AudioEffectLowPassFilter and _sfx_lpf == null:
				_sfx_lpf = fx
			elif fx is AudioEffectHighPassFilter and _sfx_hpf == null:
				_sfx_hpf = fx

	var amb_idx := AudioServer.get_bus_index(&"Ambience")
	if amb_idx != -1:
		for i in AudioServer.get_bus_effect_count(amb_idx):
			var fx := AudioServer.get_bus_effect(amb_idx, i)
			if fx is AudioEffectLowPassFilter and _amb_lpf == null:
				_amb_lpf = fx

	var voice_idx := AudioServer.get_bus_index(&"Voice")
	if voice_idx != -1:
		for i in AudioServer.get_bus_effect_count(voice_idx):
			var fx := AudioServer.get_bus_effect(voice_idx, i)
			if fx is AudioEffectReverb and _voice_reverb == null:
				_voice_reverb = fx

	var foot_idx := AudioServer.get_bus_index(&"Footsteps")
	if foot_idx != -1:
		for i in AudioServer.get_bus_effect_count(foot_idx):
			var fx := AudioServer.get_bus_effect(foot_idx, i)
			if fx is AudioEffectReverb and _foot_reverb == null:
				_foot_reverb = fx


func reset_bus_effects() -> void:
	if _sfx_reverb:
		_sfx_reverb.room_size = 0.48
		_sfx_reverb.damping = 0.56
		_sfx_reverb.dry = 0.92
		_sfx_reverb.wet = 0.16
	if _sfx_lpf:
		_sfx_lpf.cutoff_hz = 20500.0
	if _sfx_hpf:
		_sfx_hpf.cutoff_hz = 20.0
	if _amb_lpf:
		_amb_lpf.cutoff_hz = 3400.0
	if _voice_reverb:
		_voice_reverb.room_size = 0.58
		_voice_reverb.damping = 0.48
		_voice_reverb.dry = 0.88
		_voice_reverb.wet = 0.22
	if _foot_reverb:
		_foot_reverb.room_size = 0.74
		_foot_reverb.damping = 0.44
		_foot_reverb.dry = 0.78
		_foot_reverb.wet = 0.36


func _setup_room_tones() -> void:
	var specs := {
		&"rotunda": custom_tone_rotunda if custom_tone_rotunda != null else (load("res://assets/audio/sfx/room_tone_rotunda.mp3") as AudioStream),
		&"server": custom_tone_server if custom_tone_server != null else (load("res://assets/audio/sfx/room_tone_server.mp3") as AudioStream),
		&"booth": custom_tone_booth if custom_tone_booth != null else (load("res://assets/audio/sfx/room_tone_booth.mp3") as AudioStream),
	}
	for k: StringName in specs.keys():
		var strm: AudioStream = specs[k]
		if strm is AudioStreamMP3:
			(strm as AudioStreamMP3).loop = true
		var p := AudioStreamPlayer.new()
		p.name = "RoomTone_" + String(k)
		p.bus = &"Ambience"
		p.stream = strm
		p.volume_db = -60.0
		add_child(p)
		_tone_players[k] = p


func _setup_cue_player() -> void:
	_cue_streams = {
		&"creak": custom_creak if custom_creak != null else (load("res://assets/audio/sfx/horror_creak.mp3") as AudioStream),
		&"distant_slam": custom_distant_slam if custom_distant_slam != null else (load("res://assets/audio/sfx/door_metal_slam.mp3") as AudioStream),
		&"wall_knock": custom_wall_knock if custom_wall_knock != null else (load("res://assets/audio/sfx/horror_knock.mp3") as AudioStream),
		&"pipe_hiss": custom_pipe_hiss if custom_pipe_hiss != null else (load("res://assets/audio/sfx/horror_hiss.mp3") as AudioStream),
		&"dome_groan": custom_dome_groan if custom_dome_groan != null else (load("res://assets/audio/sfx/horror_groan.mp3") as AudioStream),
		&"whisper_static": custom_whisper_static if custom_whisper_static != null else (load("res://assets/audio/sfx/horror_whisper.mp3") as AudioStream),
	}
	_cue_player = AudioStreamPlayer3D.new()
	_cue_player.name = "RandomHorrorCue3D"
	_cue_player.bus = &"SFX"
	_cue_player.max_polyphony = 2
	_cue_player.unit_size = 11.0
	_cue_player.max_distance = 52.0
	_cue_player.volume_db = -5.5
	add_child(_cue_player)


func _update_bus_effects(delta: float) -> void:
	var prof: Dictionary = PROFILES.get(current_zone, PROFILES[&"corridor"])
	var k := 1.0 - exp(-blend_speed * delta)

	var in_locker := Game.is_hidden
	var in_cctv := Game.camera_open

	var wet_mult := 0.45 if in_locker else (0.72 if in_cctv else 1.0)
	var target_sfx_lpf := 1150.0 if in_locker else (4800.0 if in_cctv else 20500.0)
	var target_sfx_hpf := 20.0 if in_locker else (380.0 if in_cctv else 20.0)
	var target_amb_lpf := 950.0 if in_locker else (2100.0 if in_cctv else float(prof["amb_lpf"]))

	if _sfx_reverb:
		_sfx_reverb.room_size = lerpf(_sfx_reverb.room_size, float(prof["sfx_room"]), k)
		_sfx_reverb.damping = lerpf(_sfx_reverb.damping, float(prof["sfx_damp"]), k)
		_sfx_reverb.dry = lerpf(_sfx_reverb.dry, float(prof["sfx_dry"]), k)
		_sfx_reverb.wet = lerpf(_sfx_reverb.wet, float(prof["sfx_wet"]) * wet_mult, k)
	if _sfx_lpf:
		_sfx_lpf.cutoff_hz = lerpf(_sfx_lpf.cutoff_hz, target_sfx_lpf, k)
	if _sfx_hpf:
		_sfx_hpf.cutoff_hz = lerpf(_sfx_hpf.cutoff_hz, target_sfx_hpf, k)
	if _amb_lpf:
		_amb_lpf.cutoff_hz = lerpf(_amb_lpf.cutoff_hz, target_amb_lpf, k)
	if _voice_reverb:
		_voice_reverb.room_size = lerpf(_voice_reverb.room_size, float(prof["voice_room"]), k)
		_voice_reverb.damping = lerpf(_voice_reverb.damping, float(prof["voice_damp"]), k)
		_voice_reverb.dry = lerpf(_voice_reverb.dry, float(prof["voice_dry"]), k)
		_voice_reverb.wet = lerpf(_voice_reverb.wet, float(prof["voice_wet"]) * wet_mult, k)
	if _foot_reverb:
		_foot_reverb.room_size = lerpf(_foot_reverb.room_size, float(prof["foot_room"]), k)
		_foot_reverb.damping = lerpf(_foot_reverb.damping, float(prof["foot_damp"]), k)
		_foot_reverb.dry = lerpf(_foot_reverb.dry, float(prof["foot_dry"]), k)
		_foot_reverb.wet = lerpf(_foot_reverb.wet, float(prof["foot_wet"]) * wet_mult, k)


func _update_room_tones(delta: float) -> void:
	var prof: Dictionary = PROFILES.get(current_zone, PROFILES[&"corridor"])
	var playing := Game.state == Game.S.PLAYING
	var cctv_duck := 0.45 if Game.camera_open else 1.0
	var elec_on := 0.0 if Game.power_is_out else 1.0
	var k := 1.0 - exp(-2.8 * delta)

	var targets := {
		&"rotunda": float(prof["tone_rotunda"]) * cctv_duck if playing else 0.0,
		&"server": float(prof["tone_server"]) * cctv_duck * elec_on if playing else 0.0,
		&"booth": float(prof["tone_booth"]) * cctv_duck * elec_on if playing else 0.0,
	}
	for name_key: StringName in _tone_players.keys():
		var p: AudioStreamPlayer = _tone_players[name_key]
		if not is_instance_valid(p):
			continue
		var g := lerpf(float(_tone_gains[name_key]), float(targets[name_key]), k)
		_tone_gains[name_key] = g
		if g <= 0.0025:
			if p.playing:
				p.stop()
		else:
			p.volume_linear = g
			if not p.playing:
				p.play()


func is_cue_suppressed() -> bool:
	if not cues_enabled or Game.state != Game.S.PLAYING:
		return true
	if Game.threat >= 2:
		return true
	if Game.phone_ringing or Game.phone_in_call:
		return true
	if Game.jokowi_summoned_this_night:
		return true
	return false


func compute_cue_pace_multiplier() -> float:
	var mult := 1.0
	# Malam makin larut (12 AM -> 6 AM)
	mult *= lerpf(1.0, 1.35, clampf(float(Game.hour) / 6.0, 0.0, 1.0))
	# Daya menipis atau blackout
	if Game.power_is_out:
		mult *= 1.75
	elif Game.power < 35.0:
		mult *= 1.45
	# Pemain diam / camping terlalu lama di tempat sama
	if _idle_time > 10.0:
		mult *= lerpf(1.0, 1.35, clampf((_idle_time - 10.0) / 25.0, 0.0, 1.0))
	return mult


func _update_horror_cues(delta: float, listener_pos: Vector3) -> void:
	if _idle_anchor == Vector3.INF or listener_pos.distance_squared_to(_idle_anchor) > 2.25:
		_idle_anchor = listener_pos
		_idle_time = 0.0
	elif Game.state == Game.S.PLAYING:
		_idle_time += delta

	if is_cue_suppressed():
		return

	_cue_timer -= delta * compute_cue_pace_multiplier()
	if _cue_timer <= 0.0:
		trigger_random_cue()
		_cue_timer = randf_range(base_cue_min_interval, base_cue_max_interval)


func trigger_random_cue(forced_cue: StringName = &"") -> StringName:
	if _cue_player == null or not is_instance_valid(_cue_player):
		return &""
	var cue_id := forced_cue if (forced_cue != &"" and _cue_streams.has(forced_cue)) else _pick_contextual_cue()
	var strm: AudioStream = _cue_streams.get(cue_id)
	if strm == null:
		return &""

	var pos := _choose_cue_position(cue_id)
	_cue_player.global_position = pos
	_cue_player.stream = strm
	_cue_player.pitch_scale = randf_range(0.90, 1.10)
	_cue_player.volume_db = _cue_volume_db(cue_id)
	_cue_player.play()
	last_cue_id = cue_id

	_apply_micro_effect(cue_id, pos)
	horror_cue_triggered.emit(cue_id, pos)
	return cue_id


func _pick_contextual_cue() -> StringName:
	var pool: Array[StringName] = []
	match current_zone:
		&"rotunda":
			pool = [&"dome_groan", &"dome_groan", &"creak", &"distant_slam", &"whisper_static"]
		&"server":
			pool = [&"pipe_hiss", &"pipe_hiss", &"wall_knock", &"distant_slam", &"whisper_static"]
		&"booth":
			pool = [&"wall_knock", &"distant_slam", &"creak", &"pipe_hiss", &"whisper_static"]
		_:
			pool = [&"creak", &"distant_slam", &"wall_knock", &"pipe_hiss", &"dome_groan", &"whisper_static"]

	if Game.power_is_out or Game.power < 30.0:
		pool.append(&"whisper_static")
		pool.append(&"dome_groan")

	var pick: StringName = pool[randi() % pool.size()]
	if pick == last_cue_id and pool.size() > 1:
		pick = pool[(pool.find(pick) + 1) % pool.size()]
	return pick


func _choose_cue_position(cue_id: StringName) -> Vector3:
	var p_pos := _get_listener_position()
	var back_dir := Vector3(0.0, 0.0, 1.0)
	if player and is_instance_valid(player):
		back_dir = player.global_transform.basis.z # belakang arah pandang (-Z adalah depan)
		back_dir.y = 0.0
		if back_dir.length_squared() < 0.01:
			back_dir = Vector3(0.0, 0.0, 1.0)
		else:
			back_dir = back_dir.normalized()

	var pos := p_pos
	match cue_id:
		&"dome_groan":
			# Datang dari atas kubah Paripurna atau langit-langit tinggi dekat pemain
			pos = Vector3(lerpf(p_pos.x, 0.0, 0.55), randf_range(8.5, 11.5), lerpf(p_pos.z, 0.0, 0.55))
		&"distant_slam":
			var ang := randf_range(0.0, TAU)
			var dist := randf_range(14.0, 22.0)
			pos = p_pos + Vector3(cos(ang) * dist, 1.4, sin(ang) * dist)
		&"pipe_hiss":
			var side := back_dir.rotated(Vector3.UP, randf_range(-1.4, 1.4))
			pos = p_pos + side * randf_range(4.5, 9.5) + Vector3(0.0, 3.2, 0.0)
		_:
			# creak, wall_knock, whisper_static -> belakang atau sisi blindspot pemain
			var offset_ang := randf_range(-1.15, 1.15)
			var dir := back_dir.rotated(Vector3.UP, offset_ang)
			pos = p_pos + dir * randf_range(4.5, 10.5) + Vector3(0.0, 1.35, 0.0)

	pos.x = clampf(pos.x, -33.0, 33.0)
	pos.z = clampf(pos.z, -28.0, 28.0)
	return pos


func _cue_volume_db(cue_id: StringName) -> float:
	match cue_id:
		&"distant_slam":
			return -2.5
		&"dome_groan":
			return -3.0
		&"whisper_static":
			return -7.5
		_:
			return -5.5


func _apply_micro_effect(cue_id: StringName, pos: Vector3) -> void:
	# Tidak pernah memanggil Game.add_noise() agar AI Prabowo tidak terpancing!
	if cue_id == &"distant_slam" or cue_id == &"dome_groan":
		Game.add_trauma(0.055 if cue_id == &"dome_groan" else 0.04)
	elif (cue_id == &"pipe_hiss" or cue_id == &"whisper_static") and not Game.reduce_flashing:
		if world and is_instance_valid(world) and world.has_method("trigger_local_light_flicker"):
			world.trigger_local_light_flicker(pos)
