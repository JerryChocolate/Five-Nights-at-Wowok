extends CharacterBody3D
class_name AftermathEntity
## Entitas Night 6 — Stalker Uncanny Berkabut (Sprite3D Shaded: Idle + 5-Frame Run):
## - Menggunakan `soeharto_idle.png` (saat diam / STARE_FREEZE) dan `soeharto_run_sheet.png` (5-frame lari).
## - Shaded Sprite3D (bereaksi terhadap senter & lampu darurat merah) + aura merah halus & asap cerutu 3D.
## - Muncul tenang di batas kabut merah, mematung saat ditatap langsung lalu berpindah ke titik buta.
## - Eskalasi agresivitas meningkat tiap 1 bukti dihancurkan (0..4) dan memuncak saat Generator aktif.

enum St { LURK, STALK, STARE_FREEZE, HUNT }

const IDLE_TEX_PATH := "res://assets/img/soeharto_idle.png"
const RUN_SHEET_PATH := "res://assets/img/soeharto_run_sheet.png"
const FOOTSTEP_STREAMS := [
	preload("res://assets/audio/footstep-1.mp3"),
	preload("res://assets/audio/footstep-2.mp3"),
	preload("res://assets/audio/footstep-3.mp3"),
]

@export_group("Identity & Custom Overrides")
@export var entity_display_name: String = "SANG PEMBINA [DISENSOR]"
@export var custom_sprite_texture: Texture2D
@export var custom_run_sheet_texture: Texture2D
@export var custom_hum_stream: AudioStream
@export var custom_whisper_stream: AudioStream
@export var custom_footstep_stream: AudioStream

@export_group("Uncanny Stalker Tuning")
@export var base_stalk_speed: float = 2.65
@export var hunt_speed: float = 4.55
@export var catch_radius: float = 1.45
@export var stare_detect_distance: float = 17.5
@export var blindspot_teleport_cooldown: float = 14.0

@onready var visual: Node3D = %Visual
@onready var idle_sprite: Sprite3D = %IdleSprite
@onready var run_sprite: Sprite3D = %RunSprite
@onready var aura_light: OmniLight3D = %AuraLight
@onready var anim_player: AnimationPlayer = %AnimationPlayer
@onready var footstep_sfx: AudioStreamPlayer3D = %FootstepSFX
@onready var hum_sfx: AudioStreamPlayer3D = %HumSFX
@onready var whisper_sfx: AudioStreamPlayer3D = %WhisperSFX

var world: World
var player: Player
var nav: AStar3D
var patrol_ids := PackedInt32Array()

var st: int = St.LURK
var active := false
var freeze_ai := false

var _path := PackedVector3Array()
var _path_i := 0
var _repath_t := 0.0
var _teleport_cd := 8.0
var _stare_t := 0.0
var _unseen_t := 0.0
var _whisper_cd := 6.0
var _hover_t := 0.0
var _agitation := 0.25
var _escalation := 0 # 0..4 bukti hancur, 5 = generator aktif
var _saw_player_hide := false
var _investigate_pos := Vector3.INF
var _investigate_t := 0.0
var _is_running_anim := false


func setup(p_world: World, p_player: Player, p_nav: AStar3D, p_patrol: PackedInt32Array) -> void:
	world = p_world
	player = p_player
	nav = p_nav
	patrol_ids = p_patrol
	active = true
	visible = true
	_escalation = 0
	_agitation = 0.25
	_teleport_cd = 7.0
	_stare_t = 0.0
	_unseen_t = 0.0
	_saw_player_hide = false
	_investigate_pos = Vector3.INF
	_investigate_t = 0.0
	st = St.LURK
	_set_running_visual(false, 1.0)

	var spawn_pos := _pick_waypoint_in_band(18.0, 34.0)
	global_position = spawn_pos
	if hum_sfx and not hum_sfx.playing:
		hum_sfx.play()


func _ready() -> void:
	_setup_sprites()
	_setup_run_animation()
	_setup_audio()
	_spawn_cigar_smoke()
	Game.noise_made.connect(_on_noise)
	Game.hidden_changed.connect(_on_player_hidden)
	Game.aftermath_progress_changed.connect(_on_aftermath_progress)


func _setup_sprites() -> void:
	var idle_tex: Texture2D = custom_sprite_texture if custom_sprite_texture != null else (load(IDLE_TEX_PATH) as Texture2D)
	if idle_sprite and idle_tex != null:
		idle_sprite.texture = idle_tex
		idle_sprite.shaded = true
		idle_sprite.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		idle_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_OPAQUE_PREPASS
		idle_sprite.modulate = Color(1.0, 0.90, 0.88, 1.0)
		idle_sprite.visible = true

	var run_tex: Texture2D = custom_run_sheet_texture if custom_run_sheet_texture != null else (load(RUN_SHEET_PATH) as Texture2D)
	if run_sprite and run_tex != null:
		run_sprite.texture = run_tex
		run_sprite.hframes = 5
		run_sprite.vframes = 1
		run_sprite.frame = 0
		run_sprite.shaded = true
		run_sprite.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		run_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_OPAQUE_PREPASS
		run_sprite.modulate = Color(1.0, 0.88, 0.86, 1.0)
		run_sprite.visible = false


func _setup_run_animation() -> void:
	if anim_player == null:
		return
	var lib := AnimationLibrary.new()
	var run_anim := Animation.new()
	run_anim.length = 0.55
	run_anim.loop_mode = Animation.LOOP_LINEAR

	var t_frame := run_anim.add_track(Animation.TYPE_VALUE)
	run_anim.track_set_path(t_frame, NodePath("Visual/RunSprite:frame"))
	run_anim.value_track_set_update_mode(t_frame, Animation.UPDATE_DISCRETE)
	for i in 5:
		run_anim.track_insert_key(t_frame, float(i) * 0.11, i)

	var t_sfx := run_anim.add_track(Animation.TYPE_METHOD)
	run_anim.track_set_path(t_sfx, NodePath("."))
	run_anim.track_insert_key(t_sfx, 0.11, {"method": &"_play_footstep", "args": []})
	run_anim.track_insert_key(t_sfx, 0.385, {"method": &"_play_footstep", "args": []})
	lib.add_animation(&"run", run_anim)

	if anim_player.has_animation_library(&""):
		anim_player.remove_animation_library(&"")
	anim_player.add_animation_library(&"", lib)


func _set_running_visual(running: bool, speed_scale: float) -> void:
	if idle_sprite:
		idle_sprite.visible = not running
	if run_sprite:
		run_sprite.visible = running
	if anim_player:
		if running:
			anim_player.speed_scale = clampf(speed_scale, 0.65, 1.65)
			if not _is_running_anim or not anim_player.is_playing():
				anim_player.play(&"run")
		else:
			if anim_player.is_playing():
				anim_player.stop()
	_is_running_anim = running


func _play_footstep() -> void:
	if not active or Game.state != Game.S.PLAYING:
		return
	if footstep_sfx and footstep_sfx.stream != null:
		footstep_sfx.play()


func _spawn_cigar_smoke() -> void:
	if visual == null or visual.get_node_or_null("CigarSmoke") != null:
		return
	var ember_light := OmniLight3D.new()
	ember_light.name = "CigarEmberLight"
	ember_light.position = Vector3(0.32, 0.92, 0.16)
	ember_light.light_color = Color(1.0, 0.36, 0.10)
	ember_light.light_energy = 0.72
	ember_light.omni_range = 2.8
	ember_light.shadow_enabled = false
	visual.add_child(ember_light)

	var smoke := GPUParticles3D.new()
	smoke.name = "CigarSmoke"
	smoke.position = Vector3(0.32, 0.94, 0.14)
	smoke.amount = 16
	smoke.lifetime = 2.4
	smoke.preprocess = 1.0
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	smat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smat.albedo_color = Color(0.75, 0.30, 0.24, 0.26)
	var sq := QuadMesh.new()
	sq.size = Vector2(0.13, 0.13)
	sq.material = smat
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.04
	pm.gravity = Vector3(0.05, 0.30, 0.02)
	pm.initial_velocity_min = 0.04
	pm.initial_velocity_max = 0.12
	pm.scale_min = 0.5
	pm.scale_max = 1.7
	smoke.process_material = pm
	smoke.draw_pass_1 = sq
	visual.add_child(smoke)


func _setup_audio() -> void:
	if footstep_sfx:
		footstep_sfx.bus = &"SFX"
		footstep_sfx.max_polyphony = 3
		if custom_footstep_stream != null:
			footstep_sfx.stream = custom_footstep_stream
		else:
			var rnd := AudioStreamRandomizer.new()
			for strm in FOOTSTEP_STREAMS:
				if strm != null:
					rnd.add_stream(-1, strm)
			rnd.random_pitch_semitones = 0.8
			rnd.random_volume_offset_db = 1.0
			footstep_sfx.stream = rnd
		footstep_sfx.pitch_scale = 0.65
		footstep_sfx.volume_db = -5.5
		footstep_sfx.unit_size = 12.5
		footstep_sfx.max_distance = 50.0

	if hum_sfx:
		hum_sfx.bus = &"Ambience" if AudioServer.get_bus_index(&"Ambience") >= 0 else &"SFX"
		hum_sfx.stream = custom_hum_stream if custom_hum_stream != null else (load("res://assets/audio/soeharto_ambience.mp3") as AudioStream)
		if hum_sfx.stream is AudioStreamMP3:
			(hum_sfx.stream as AudioStreamMP3).loop = true
		hum_sfx.pitch_scale = 1.0
		hum_sfx.volume_db = -4.0
		hum_sfx.unit_size = 13.0
		hum_sfx.max_distance = 44.0

	if whisper_sfx:
		whisper_sfx.bus = &"Voice" if AudioServer.get_bus_index(&"Voice") >= 0 else &"SFX"
		whisper_sfx.stream = custom_whisper_stream if custom_whisper_stream != null else (load("res://assets/audio/sfx/horror_whisper.mp3") as AudioStream)
		whisper_sfx.pitch_scale = 0.78
		whisper_sfx.volume_db = -3.0
		whisper_sfx.unit_size = 14.0
		whisper_sfx.max_distance = 52.0


func _on_aftermath_progress(destroyed: int, _total: int, gen_active: bool, _exit_open: bool) -> void:
	if not active:
		return
	_escalation = 5 if gen_active else destroyed
	if gen_active:
		st = St.HUNT
		_teleport_cd = minf(_teleport_cd, 2.5)
	elif destroyed > 0:
		st = St.STALK
		_teleport_cd = minf(_teleport_cd, 4.0)
	_play_whisper(0.68 if gen_active else 0.78)


func _on_noise(pos: Vector3, radius: float) -> void:
	if not active or Game.state != Game.S.PLAYING:
		return
	var d := global_position.distance_to(pos)
	if d <= radius * 1.35 or radius >= 40.0:
		_investigate_pos = pos
		_investigate_t = 12.0
		_repath_t = 0.0
		if st == St.LURK:
			st = St.STALK


func _on_player_hidden(is_h: bool) -> void:
	if not active:
		return
	if is_h:
		_saw_player_hide = _has_line_of_sight_to_player() and global_position.distance_to(player.global_position) < 15.0
	else:
		_saw_player_hide = false


func _physics_process(delta: float) -> void:
	if not active or freeze_ai or player == null or not is_instance_valid(player):
		return
	if Game.state != Game.S.PLAYING:
		velocity = Vector3.ZERO
		_set_running_visual(false, 1.0)
		return

	_hover_t += delta
	_teleport_cd = maxf(0.0, _teleport_cd - delta)
	_whisper_cd = maxf(0.0, _whisper_cd - delta)
	_repath_t = maxf(0.0, _repath_t - delta)
	if _investigate_t > 0.0:
		_investigate_t = maxf(0.0, _investigate_t - delta)
		if _investigate_t <= 0.0:
			_investigate_pos = Vector3.INF

	var dist := global_position.distance_to(player.global_position)
	var player_looking := _is_player_looking_at_me(dist)

	# Update crimson aura & eerie agitation glow
	var target_agitation := clampf(0.20 + float(_escalation) * 0.14 + (0.35 if dist < 13.0 else 0.0) + (0.25 if player_looking else 0.0), 0.15, 1.0)
	_agitation = lerpf(_agitation, target_agitation, 1.0 - exp(-4.0 * delta))
	if aura_light:
		aura_light.light_energy = lerpf(0.85, 2.35, _agitation) + sin(_hover_t * 5.0) * 0.16
	var tint := Color(1.0, lerpf(0.92, 0.72, _agitation), lerpf(0.90, 0.68, _agitation), 1.0)
	if idle_sprite:
		idle_sprite.modulate = tint
	if run_sprite:
		run_sprite.modulate = tint

	if dist < 10.5 and (not Game.is_hidden or _saw_player_hide):
		Game.set_threat(2)
	elif dist < 20.0:
		Game.set_threat(1)
	else:
		Game.set_threat(0)

	# 1-hit kill check
	if dist <= catch_radius and (not Game.is_hidden or _saw_player_hide):
		_catch_player()
		return

	# Stare-freeze & blind-spot uncanny teleport logic
	if player_looking and not Game.is_hidden:
		_unseen_t = 0.0
		_stare_t += delta
		if st != St.HUNT and dist > 4.2 and _stare_t < 1.65:
			st = St.STARE_FREEZE
			velocity = Vector3.ZERO
			_set_running_visual(false, 1.0)
			if visual:
				visual.position.y = 0.0
			if _whisper_cd <= 0.0:
				_play_whisper(randf_range(0.66, 0.82))
				Game.add_trauma(0.14)
				_whisper_cd = 6.5
			return
		elif _stare_t >= 1.65 and _escalation < 5:
			_try_blindspot_reposition(false)
			_stare_t = 0.0
			return
	else:
		if st == St.STARE_FREEZE:
			st = St.HUNT if _escalation >= 5 else St.STALK
		_stare_t = maxf(0.0, _stare_t - delta * 1.5)
		_unseen_t += delta

		var eff_cd := maxf(6.5, blindspot_teleport_cooldown - float(_escalation) * 1.35)
		if _teleport_cd <= 0.0 and _unseen_t > 2.2 and dist > 16.5:
			if _try_blindspot_reposition(true):
				_teleport_cd = eff_cd
				return

	# Target & speed
	var target_pos := player.global_position
	var speed := base_stalk_speed + float(_escalation) * 0.34
	if st == St.HUNT:
		speed = hunt_speed
	elif Game.is_hidden and not _saw_player_hide:
		if _investigate_pos != Vector3.INF:
			target_pos = _investigate_pos
		else:
			target_pos = _pick_waypoint_in_band(12.0, 24.0)
			_investigate_pos = target_pos
			_investigate_t = 6.0
		speed = base_stalk_speed * 0.82
	elif st == St.LURK and _investigate_pos != Vector3.INF:
		target_pos = _investigate_pos

	if _repath_t <= 0.0 or _path.is_empty():
		_repath_t = 0.45 if st == St.HUNT else 0.75
		if world != null:
			_path = world.find_smooth_path(global_position, target_pos)
			_path_i = 1 if _path.size() > 1 else 0

	var move_dir := Vector3.ZERO
	if _path_i < _path.size():
		var wp := _path[_path_i]
		var to_wp := Vector3(wp.x - global_position.x, 0.0, wp.z - global_position.z)
		if to_wp.length() < 0.75:
			_path_i += 1
		else:
			move_dir = to_wp.normalized()
	else:
		var to_t := Vector3(target_pos.x - global_position.x, 0.0, target_pos.z - global_position.z)
		if to_t.length() > 0.35:
			move_dir = to_t.normalized()

	velocity.x = move_dir.x * speed
	velocity.z = move_dir.z * speed
	velocity.y = 0.0
	move_and_slide()

	var is_moving := Vector2(velocity.x, velocity.z).length() > 0.35
	_set_running_visual(is_moving, speed / 3.2)
	if visual:
		visual.position.y = absf(sin(_hover_t * speed * 2.4)) * 0.05 if is_moving else 0.0

	if _whisper_cd <= 0.0 and dist < 16.0:
		_play_whisper(randf_range(0.68, 0.85))
		_whisper_cd = randf_range(7.0, 12.5)


func _is_player_looking_at_me(dist: float) -> bool:
	if dist > stare_detect_distance or player == null or player.cam == null:
		return false
	var cam_fwd := -player.cam.global_transform.basis.z.normalized()
	var to_me := ((global_position + Vector3(0.0, 1.35, 0.0)) - player.cam.global_position).normalized()
	if cam_fwd.dot(to_me) < 0.72:
		return false
	return _has_line_of_sight_to_player()


func _has_line_of_sight_to_player() -> bool:
	if player == null or not is_inside_tree():
		return false
	var space := get_world_3d().direct_space_state
	var a := global_position + Vector3(0.0, 1.45, 0.0)
	var b := player.global_position + Vector3(0.0, 1.45, 0.0)
	var q := PhysicsRayQueryParameters3D.create(a, b, 1, [get_rid(), player.get_rid()])
	return space.intersect_ray(q).is_empty()


func _try_blindspot_reposition(prefer_behind: bool) -> bool:
	if player == null or nav == null or patrol_ids.is_empty():
		return false
	var cam_fwd := -player.global_transform.basis.z.normalized()
	var best_pos := Vector3.INF
	var best_score := -1e9
	var min_d := 9.5 if _escalation >= 4 else 11.5
	var max_d := 19.5

	for wid in patrol_ids:
		var p := nav.get_point_position(wid)
		var d := p.distance_to(player.global_position)
		if d < min_d or d > max_d:
			continue
		var dir := (p - player.global_position).normalized()
		var dot_f := cam_fwd.dot(dir)
		if prefer_behind and dot_f > 0.35:
			continue
		var score := (-dot_f if prefer_behind else -absf(dot_f)) * 2.0 - absf(d - 13.5) * 0.15 + randf() * 0.6
		if score > best_score:
			best_score = score
			best_pos = p

	if best_pos == Vector3.INF:
		return false

	global_position = best_pos
	_path = PackedVector3Array()
	_path_i = 0
	_repath_t = 0.0
	_play_whisper(randf_range(0.65, 0.80))
	if world and world.has_method("trigger_local_light_flicker"):
		world.trigger_local_light_flicker(best_pos, 18.0)
	return true


func _pick_waypoint_in_band(min_d: float, max_d: float) -> Vector3:
	if player == null or nav == null or patrol_ids.is_empty():
		return Vector3(0.0, 0.0, -8.0)
	var cands: Array[Vector3] = []
	for wid in patrol_ids:
		var p := nav.get_point_position(wid)
		var d := p.distance_to(player.global_position)
		if d >= min_d and d <= max_d:
			cands.append(p)
	if not cands.is_empty():
		return cands[randi() % cands.size()]
	return nav.get_point_position(patrol_ids[randi() % patrol_ids.size()])


func _play_whisper(pitch: float) -> void:
	if whisper_sfx and whisper_sfx.stream != null and not whisper_sfx.playing:
		whisper_sfx.pitch_scale = pitch
		whisper_sfx.play()


func _catch_player() -> void:
	active = false
	velocity = Vector3.ZERO
	_set_running_visual(false, 1.0)
	Game.caught_killer_id = &"entity_n6"
	Game.die(global_position + Vector3(0.0, 1.5, 0.0))
