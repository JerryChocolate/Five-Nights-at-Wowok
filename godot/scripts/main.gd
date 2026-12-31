extends Node
## Alur utama: menu CRT (codWaw.mp3 + Night 6) -> malam (ambiance.mp3) -> jumpscare hibrida 3D->2D / menang.
## Semua komponen utama tampil di Scene Tree Godot Editor (`main.tscn`), lengkap opsi Debug di Inspector.

const WORLD_SCENE := preload("res://scenes/world.tscn")
const HUD_SCENE := preload("res://scenes/hud.tscn")
const CCTV_SCENE := preload("res://scenes/cctv.tscn")
const RUSDI_DEATH_SPLASH_SCENE := preload("res://scenes/rusdi_death_splash.tscn")
const MENU_BG := "res://assets/img/wowok_menu.jpg"
const MENU_FLICKER_BG := "res://assets/img/jokowi_menu_flicker.jpg"
const KILLER_DEATH_INFO := {
	&"siege": {"name": "RUSDI", "tip": "IKUTI SUARA MEREKA & BIDIK KEPALA.", "poster": "res://assets/img/rusdi_death_splash.jpg"},
	&"post": {"name": "MONITOR HANCUR", "tip": "UTAMAKAN ANCAMAN BERTANDA CRT.", "poster": "res://assets/img/wowok_menu.jpg"},
	&"wowok": {"name": "PRABOWO", "tip": "JAGA JARAK.", "poster": "res://assets/img/wowok_menu.jpg"},
	&"jokowi": {"name": "JOKOWI", "tip": "SELESAIKAN OBJEKTIF.", "poster": "res://assets/img/jokowi_death_poster.jpg"},
	&"entity_n6": {"name": "SANG PEMBINA [DISENSOR]", "tip": "JANGAN MENATAP TERLALU LAMA DI KABUT. GUNAKAN LOKER SAAT BISIKAN MENDEKAT.", "poster": "res://assets/img/entity_n6_portrait.jpg"},
}

@export_group("Editor Debug & Quick Test")
@export_range(0, 6, 1) var skip_menu_to_night: int = 0
@export var unlock_all_nights_debug: bool = false
@export var infinite_power_debug: bool = false
@export var god_mode_debug: bool = false

@export_group("Data Config (.tres Overrides)")
@export var audio_cues_override: AudioCuesConfig
@export var death_screens_override: DeathScreensConfig

@export_group("Custom Audio Cues (.mp3 / .wav)")
@export var custom_ambience_music: AudioStream
@export var custom_chase_stinger: AudioStream
@export var custom_alert_cue: AudioStream
@export var custom_chase_loop: AudioStream
@export var custom_jumpscare_scream: AudioStream
@export var custom_power_down: AudioStream
@export var custom_power_up: AudioStream

@export_group("Night 6 Entity Custom Overrides")
@export var custom_night6_jumpscare_texture: Texture2D
@export var custom_night6_jumpscare_scream: AudioStream
@export var custom_night6_death_poster: Texture2D

@onready var editor_preview: Control = %EditorMenuPreview
@onready var ui: UIStack = %UI
@onready var fx_layer: CanvasLayer = %FXLayer
@onready var vignette_fx: ColorRect = %VignetteFX
@onready var menu_music: AudioStreamPlayer = %MenuMusic
@onready var music: AudioStreamPlayer = %AmbienceMusic

var world: World
var hud: HUD
var cctv: CCTV
var fx_mat: ShaderMaterial
var scare_layer: CanvasLayer
var stinger_sfx: AudioStreamPlayer
var alert_sfx: AudioStreamPlayer
var power_sfx: AudioStreamPlayer
var chase_pulse_music: AudioStreamPlayer
var _fx_tween: Tween
var _chase_music_tween: Tween
var _stinger_cd := 0.0
var _alert_cd := 0.0
var _prev_threat := 0
var _death_seq := 0
var _killcam_seq := 0
var _killcam_skip := false
var _killcam_layer: CanvasLayer
var _killcam_cam: Camera3D
var _killcam_bullet: MeshInstance3D


func _ready() -> void:
	if is_instance_valid(editor_preview):
		editor_preview.queue_free()

	var cues: AudioCuesConfig = audio_cues_override if audio_cues_override != null else Game.audio_cues
	fx_mat = vignette_fx.material as ShaderMaterial
	if cues != null and cues.menu_music != null and menu_music.stream == null:
		menu_music.stream = cues.menu_music
	if custom_ambience_music != null:
		music.stream = custom_ambience_music
	elif cues != null and cues.ambience_music != null:
		music.stream = cues.ambience_music
	var mms := menu_music.stream as AudioStreamMP3
	if mms:
		mms.loop = true
	var ms := music.stream as AudioStreamMP3
	if ms:
		ms.loop = true

	stinger_sfx = AudioStreamPlayer.new()
	stinger_sfx.bus = &"SFX"
	var stinger_s := custom_chase_stinger if custom_chase_stinger != null else (cues.chase_stinger if cues != null and cues.chase_stinger != null else (load("res://assets/audio/sfx/chase_stinger.mp3") as AudioStream))
	stinger_sfx.stream = stinger_s
	stinger_sfx.volume_db = -3.0
	add_child(stinger_sfx)

	alert_sfx = AudioStreamPlayer.new()
	alert_sfx.bus = &"SFX"
	var alert_s := custom_alert_cue if custom_alert_cue != null else (cues.alert_cue if cues != null and cues.alert_cue != null else (load("res://assets/audio/sfx/alert_cue.mp3") as AudioStream))
	alert_sfx.stream = alert_s
	alert_sfx.volume_db = -6.5
	add_child(alert_sfx)

	power_sfx = AudioStreamPlayer.new()
	power_sfx.bus = &"SFX"
	power_sfx.volume_db = -3.5
	add_child(power_sfx)

	chase_pulse_music = AudioStreamPlayer.new()
	chase_pulse_music.bus = &"Music"
	var chase_s := custom_chase_loop if custom_chase_loop != null else (cues.chase_loop if cues != null and cues.chase_loop != null else (load("res://assets/audio/sfx/chase_pulse.mp3") as AudioStream))
	chase_pulse_music.stream = chase_s
	if chase_pulse_music.stream is AudioStreamMP3:
		(chase_pulse_music.stream as AudioStreamMP3).loop = true
	chase_pulse_music.volume_db = -28.0
	add_child(chase_pulse_music)

	if unlock_all_nights_debug:
		Game.unlocked_night = Game.MAX_NIGHT
	Game.debug_infinite_power = infinite_power_debug
	Game.debug_god_mode = god_mode_debug

	ui.changed.connect(_update_mouse)
	Game.player_caught.connect(_on_caught)
	Game.state_changed.connect(_on_state)
	Game.power_out.connect(func() -> void:
		if music.playing:
			music.stop()
		var pdown := custom_power_down if custom_power_down != null else (cues.power_down if cues != null and cues.power_down != null else (load("res://assets/audio/sfx/power_down.mp3") as AudioStream))
		power_sfx.stream = pdown
		power_sfx.play())
	Game.power_restored.connect(func() -> void:
		if Game.state == Game.S.PLAYING and not music.playing:
			music.play()
		var pup := custom_power_up if custom_power_up != null else (cues.power_up if cues != null and cues.power_up != null else (load("res://assets/audio/sfx/power_up.mp3") as AudioStream))
		power_sfx.stream = pup
		power_sfx.play())
	Game.camera_toggled.connect(func(o: bool) -> void:
		if fx_layer:
			fx_layer.visible = (Game.state == Game.S.PLAYING) and not o
		_update_mouse())
	Game.threat_changed.connect(_on_threat_audio_and_fx)
	Game.cam_lens_updated.connect(func(z: float, fb: float) -> void:
		if fx_mat:
			fx_mat.set_shader_parameter("zoom_amount", z)
			fx_mat.set_shader_parameter("focus_blur", fb))
	Game.player_hp_changed.connect(_on_player_hp_changed)
	Game.night_changed.connect(_on_night_fx)

	if skip_menu_to_night > 0:
		start_night(skip_menu_to_night)
	else:
		show_main_menu()


func _process(delta: float) -> void:
	_stinger_cd = maxf(0.0, _stinger_cd - delta)
	_alert_cd = maxf(0.0, _alert_cd - delta)


func _on_threat_audio_and_fx(l: int) -> void:
	if _fx_tween:
		_fx_tween.kill()
	_fx_tween = create_tween()
	_fx_tween.tween_method(func(v: float) -> void: fx_mat.set_shader_parameter("intensity", v), float(fx_mat.get_shader_parameter("intensity")), l * 0.5, 0.5)

	if Game.state == Game.S.PLAYING:
		if l == 2 and _prev_threat < 2:
			if not Game.suppress_next_threat_stinger and _stinger_cd <= 0.0:
				_stinger_cd = 7.0
				stinger_sfx.pitch_scale = randf_range(0.95, 1.06)
				stinger_sfx.play()
			_fade_chase_pulse(true)
		elif l == 1 and _prev_threat == 0:
			if _alert_cd <= 0.0:
				_alert_cd = 6.5
				alert_sfx.pitch_scale = randf_range(0.94, 1.05)
				alert_sfx.play()
			_fade_chase_pulse(false)
		elif l < 2:
			_fade_chase_pulse(false)
	_prev_threat = l


func _fade_chase_pulse(active: bool) -> void:
	if chase_pulse_music == null:
		return
	if _chase_music_tween:
		_chase_music_tween.kill()
	if active:
		if not chase_pulse_music.playing:
			chase_pulse_music.volume_db = -26.0
			chase_pulse_music.play()
		_chase_music_tween = create_tween()
		_chase_music_tween.tween_property(chase_pulse_music, "volume_db", -5.5, 0.45)
	elif chase_pulse_music.playing:
		_chase_music_tween = create_tween()
		_chase_music_tween.tween_property(chase_pulse_music, "volume_db", -30.0, 0.85)
		_chase_music_tween.tween_callback(func() -> void:
			if chase_pulse_music:
				chase_pulse_music.stop())


# ---------- Mouse ----------
func _update_mouse() -> void:
	var play := Game.state == Game.S.PLAYING and ui.is_empty() and not Game.camera_open
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if play else Input.MOUSE_MODE_VISIBLE


# ---------- Layar ----------
func show_main_menu() -> void:
	_teardown_world()
	get_tree().paused = false
	ui.clear()
	if music.playing:
		music.stop()
	if not menu_music.playing:
		menu_music.play()
	Game.set_state(Game.S.MENU)
	var cont_night := mini(Game.unlocked_night, Game.MAX_MAIN_NIGHT)
	var items := [
		{"text": "MALAM BARU (8 NOV 1991)", "cb": func() -> void: start_night(1)},
		{"text": "LANJUTKAN (MALAM %d • %s)" % [cont_night, Game.get_night_date_short(cont_night)], "cb": func() -> void: start_night(cont_night), "disabled": Game.unlocked_night <= 1},
		{"text": "MALAM 6 (13 NOV 1991 • EPILOG)", "cb": func() -> void: start_night(Game.SECRET_NIGHT), "disabled": Game.unlocked_night < Game.SECRET_NIGHT, "danger": true},
		{"text": "PENGATURAN", "cb": _open_settings},
		{"text": "KELUAR", "cb": func() -> void: get_tree().quit()},
	]
	var bg: Texture2D = load(MENU_BG)
	var bg_alt: Texture2D = load(MENU_FLICKER_BG)
	ui.push(ui.make_title_menu("FIVE NIGHTS", "AT WOWOK", "ARSIP RAHASIA • 8–12 NOVEMBER 1991 • Bertahan sampai 06:00 pagi", items, bg, bg_alt))

func _open_settings() -> void:
	ui.push(ui.make_settings(func() -> void: ui.pop()))

func _show_pause() -> void:
	get_tree().paused = true
	var items := [
		{"text": "LANJUT", "cb": _resume},
		{"text": "PENGATURAN", "cb": _open_settings},
		{"text": "MENU UTAMA", "cb": show_main_menu},
	]
	ui.push(ui.make_menu("JEDA", "Malam %d • %s" % [Game.night, Game.get_night_date_full(Game.night)], items, null, _resume))

func _resume() -> void:
	ui.clear()
	get_tree().paused = false

func _unhandled_input(event: InputEvent) -> void:
	if Game.killcam_active:
		if event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"fire"):
			_killcam_skip = true
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed(&"pause") and Game.state == Game.S.PLAYING and ui.is_empty() and not Game.camera_open:
		_show_pause()
		get_viewport().set_input_as_handled()


# ---------- Malam ----------
func _teardown_world() -> void:
	_prev_threat = 0
	if _chase_music_tween:
		_chase_music_tween.kill()
	if chase_pulse_music and chase_pulse_music.playing:
		chase_pulse_music.stop()
	for n in [world, hud, cctv, scare_layer]:
		if is_instance_valid(n):
			n.process_mode = Node.PROCESS_MODE_DISABLED
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			n.queue_free()
	world = null
	hud = null
	cctv = null
	scare_layer = null
	if fx_mat:
		fx_mat.set_shader_parameter("intensity", 0.0)
		fx_mat.set_shader_parameter("zoom_amount", 0.0)
		fx_mat.set_shader_parameter("focus_blur", 0.0)
		fx_mat.set_shader_parameter("blood_damage", 0.0)
		fx_mat.set_shader_parameter("aftermath_red", 0.0)
		fx_mat.set_shader_parameter("tape_wear", 0.25)

func _exit_tree() -> void:
	Engine.time_scale = 1.0
	Game.killcam_active = false


func _cleanup_killcam() -> void:
	_killcam_seq += 1
	_killcam_skip = false
	Engine.time_scale = 1.0
	Game.killcam_active = false
	if is_instance_valid(_killcam_cam):
		_killcam_cam.queue_free()
	_killcam_cam = null
	if is_instance_valid(_killcam_bullet):
		_killcam_bullet.queue_free()
	_killcam_bullet = null
	if is_instance_valid(_killcam_layer):
		_killcam_layer.queue_free()
	_killcam_layer = null
	if is_instance_valid(world) and is_instance_valid(world.player) and is_instance_valid(world.player.cam):
		world.player.cam.make_current()


func start_night(n: int) -> void:
	_death_seq += 1
	_cleanup_killcam()
	_teardown_world()
	get_tree().paused = false
	ui.clear()
	if menu_music.playing:
		menu_music.stop()
	if not music.playing:
		music.play()

	Game.night = clampi(n, 1, Game.MAX_NIGHT)
	world = WORLD_SCENE.instantiate() as World
	world.managed_by_main = true
	if Game.is_fps_night():
		world.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(world)
	world.build(Game.night)

	cctv = CCTV_SCENE.instantiate() as CCTV
	cctv.bind(world)
	add_child(cctv)

	hud = HUD_SCENE.instantiate() as HUD
	add_child(hud)

	Game.start_night(Game.night)
	hud.bind(world.player)
	_update_mouse()


func _on_night_fx(n: int) -> void:
	if fx_mat:
		fx_mat.set_shader_parameter("tape_wear", Game.get_night_tape_wear(n))
		fx_mat.set_shader_parameter("blood_damage", 0.0)
		fx_mat.set_shader_parameter("aftermath_red", 1.0 if Game.is_aftermath_night(n) else 0.0)


func _on_player_hp_changed(hp: float, max_hp: float, _damaged: bool) -> void:
	if fx_mat:
		var blood := clampf(1.0 - (hp / maxf(1.0, max_hp)), 0.0, 1.0)
		fx_mat.set_shader_parameter("blood_damage", blood)


# ---------- Hasil ----------
func _on_state(s: int) -> void:
	if fx_layer:
		fx_layer.visible = (s == Game.S.PLAYING) and not Game.camera_open
	if is_instance_valid(hud):
		hud.visible = (s == Game.S.PLAYING)
	_update_mouse()
	if s == Game.S.WON:
		if Game.boss_defeated and is_instance_valid(world) and is_instance_valid(world.enemy):
			_play_boss_killcam()
		else:
			_show_win()


func _play_boss_killcam() -> void:
	_cleanup_killcam()
	_killcam_seq += 1
	var my := _killcam_seq
	Game.killcam_active = true
	_killcam_skip = false

	if chase_pulse_music and chase_pulse_music.playing:
		chase_pulse_music.stop()
	if music and music.playing:
		music.stop()
	if Game.camera_open:
		Game.camera_open = false
		Game.camera_toggled.emit(false)
	if fx_layer:
		fx_layer.visible = true
	if fx_mat:
		fx_mat.set_shader_parameter("intensity", 0.35)
		fx_mat.set_shader_parameter("blood_damage", 0.0)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	var boss: Enemy = world.enemy
	var boss_pos := boss.global_position
	var impact_pos := Game.killcam_shot_to
	if impact_pos == Vector3.ZERO or impact_pos.distance_to(boss_pos) > 4.0:
		impact_pos = boss_pos + Vector3.UP * (1.62 if Game.killcam_headshot else 1.28)
	var shot_from := Game.killcam_shot_from
	if shot_from == Vector3.ZERO or shot_from.distance_to(impact_pos) < 0.8:
		var fwd := -boss.global_transform.basis.z
		shot_from = impact_pos + fwd * 5.2 + Vector3.UP * 0.15

	# Dedicated cinematic Killcam Camera3D
	_killcam_cam = Camera3D.new()
	_killcam_cam.name = "BossKillcamCamera"
	_killcam_cam.fov = 54.0
	_killcam_cam.near = 0.05
	world.add_child(_killcam_cam)
	_killcam_cam.make_current()

	# Glowing slow-motion golden bullet mesh
	_killcam_bullet = MeshInstance3D.new()
	_killcam_bullet.name = "KillcamBullet"
	var bmesh := CapsuleMesh.new()
	bmesh.radius = 0.022
	bmesh.height = 0.18
	_killcam_bullet.mesh = bmesh
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = Color(1.0, 0.88, 0.42, 1.0)
	bmat.emission_enabled = true
	bmat.emission = Color(1.0, 0.72, 0.22, 1.0)
	bmat.emission_energy_multiplier = 4.5
	_killcam_bullet.material_override = bmat
	world.add_child(_killcam_bullet)

	# Cinematic VHS Killcam Letterbox & Banner HUD
	_killcam_layer = CanvasLayer.new()
	_killcam_layer.layer = 35
	add_child(_killcam_layer)

	var top_bar := ColorRect.new()
	top_bar.color = Color(0.02, 0.02, 0.02, 0.94)
	top_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_bar.offset_bottom = 86.0
	_killcam_layer.add_child(top_bar)

	var bot_bar := ColorRect.new()
	bot_bar.color = Color(0.02, 0.02, 0.02, 0.94)
	bot_bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bot_bar.offset_top = -86.0
	_killcam_layer.add_child(bot_bar)

	var title_lbl := Label.new()
	title_lbl.text = "● REC   FINAL KILLCAM  •  12 NOV 1991"
	title_lbl.set_anchors_preset(Control.PRESET_TOP_WIDE)
	title_lbl.offset_left = 40.0
	title_lbl.offset_top = 24.0
	title_lbl.offset_bottom = 64.0
	title_lbl.add_theme_font_size_override("font_size", 24)
	title_lbl.add_theme_color_override("font_color", Color(1.0, 0.36, 0.28, 1.0))
	_killcam_layer.add_child(title_lbl)

	var badge_lbl := Label.new()
	badge_lbl.text = "HEADSHOT  •  PRABOWO DILUMPUHKAN" if Game.killcam_headshot else "TARGET DILUMPUHKAN  •  PRABOWO"
	badge_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge_lbl.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	badge_lbl.offset_top = -62.0
	badge_lbl.offset_bottom = -18.0
	badge_lbl.add_theme_font_size_override("font_size", 26)
	badge_lbl.add_theme_color_override("font_color", Color(1.0, 0.84, 0.35, 1.0))
	_killcam_layer.add_child(badge_lbl)

	var skip_lbl := Label.new()
	skip_lbl.text = "[SPASI / KLIK] LEWATI"
	skip_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	skip_lbl.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	skip_lbl.offset_right = -36.0
	skip_lbl.offset_top = -54.0
	skip_lbl.offset_bottom = -22.0
	skip_lbl.add_theme_font_size_override("font_size", 16)
	skip_lbl.add_theme_color_override("font_color", Color(0.75, 0.82, 0.78, 0.75))
	_killcam_layer.add_child(skip_lbl)

	var flash_rect := ColorRect.new()
	flash_rect.color = Color(1.0, 0.88, 0.62, 0.0)
	flash_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	flash_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_killcam_layer.add_child(flash_rect)

	Engine.time_scale = 0.22
	var shot_dir := (impact_pos - shot_from).normalized()
	var side_vec := shot_dir.cross(Vector3.UP)
	if side_vec.length_squared() < 0.01:
		side_vec = Vector3.RIGHT
	else:
		side_vec = side_vec.normalized()

	# Phase 1: Slow-motion bullet follow (1.15s real time)
	var p1_dur := 1.15
	var t_real := 0.0
	var last_usec := Time.get_ticks_usec()
	while t_real < p1_dur:
		await get_tree().process_frame
		if my != _killcam_seq or not is_inside_tree() or not is_instance_valid(_killcam_cam):
			return
		var now := Time.get_ticks_usec()
		var dt := clampf(float(now - last_usec) / 1000000.0, 0.0, 0.08)
		last_usec = now
		t_real += dt
		if _killcam_skip and t_real >= 0.65:
			break
		var u := clampf(t_real / p1_dur, 0.0, 1.0)
		var bpos := shot_from.lerp(impact_pos, u)
		if is_instance_valid(_killcam_bullet):
			_killcam_bullet.global_position = bpos
			if bpos.distance_to(impact_pos) > 0.05:
				_killcam_bullet.look_at(impact_pos, Vector3.UP)
				_killcam_bullet.rotate_object_local(Vector3.RIGHT, PI * 0.5)
		var cam_pos := bpos - shot_dir * lerpf(1.15, 1.55, u) + side_vec * lerpf(0.65, 0.95, u) + Vector3.UP * lerpf(0.18, 0.05, u)
		_killcam_cam.global_position = cam_pos
		_killcam_cam.fov = lerpf(54.0, 40.0, u)
		var look_pt := bpos.lerp(impact_pos, 0.65)
		if cam_pos.distance_to(look_pt) > 0.05:
			_killcam_cam.look_at(look_pt, Vector3.UP)

	if my != _killcam_seq or not is_inside_tree():
		return

	# Impact moment: hide bullet, trigger flash + stinger + Wowok collapse!
	if is_instance_valid(_killcam_bullet):
		_killcam_bullet.visible = false
	if stinger_sfx and stinger_sfx.stream != null:
		stinger_sfx.pitch_scale = 0.78
		stinger_sfx.play()
	if not Game.reduce_flashing:
		flash_rect.color.a = 0.75
		var ftw := create_tween().set_ignore_time_scale(true)
		ftw.tween_property(flash_rect, "color:a", 0.0, 0.35)
	if is_instance_valid(boss):
		boss.play_boss_death_collapse()

	# Phase 2: Slow-motion orbiting hero shot around collapsing Wowok (2.25s real time)
	var p2_dur := 2.25
	var t2 := 0.0
	var base_angle := atan2(side_vec.x, side_vec.z)
	last_usec = Time.get_ticks_usec()
	while t2 < p2_dur:
		await get_tree().process_frame
		if my != _killcam_seq or not is_inside_tree() or not is_instance_valid(_killcam_cam):
			return
		var now := Time.get_ticks_usec()
		var dt := clampf(float(now - last_usec) / 1000000.0, 0.0, 0.08)
		last_usec = now
		t2 += dt
		if _killcam_skip:
			break
		var u2 := clampf(t2 / p2_dur, 0.0, 1.0)
		var ang := base_angle + u2 * 1.65
		var radius := lerpf(2.35, 3.05, u2)
		var focus_pos := boss_pos
		if is_instance_valid(boss):
			focus_pos = boss._ragdoll_body.global_position if is_instance_valid(boss._ragdoll_body) else (boss.global_position + Vector3.UP * lerpf(1.25, 0.55, u2))
		var center := focus_pos
		var cam_pos := center + Vector3(sin(ang) * radius, lerpf(0.25, 0.75, u2), cos(ang) * radius)
		_killcam_cam.global_position = cam_pos
		_killcam_cam.fov = lerpf(40.0, 46.0, u2)
		if cam_pos.distance_to(center) > 0.05:
			_killcam_cam.look_at(center, Vector3.UP)

	if my != _killcam_seq or not is_inside_tree():
		return
	_cleanup_killcam()
	if fx_layer:
		fx_layer.visible = false
	_show_win()

func _show_win() -> void:
	if chase_pulse_music and chase_pulse_music.playing:
		chase_pulse_music.stop()
	if music.playing:
		music.stop()
	if not menu_music.playing:
		menu_music.play()
	var items: Array = []
	if Game.night < Game.MAX_MAIN_NIGHT:
		items.append({"text": "MALAM BERIKUTNYA", "cb": func() -> void: start_night(Game.night + 1)})
	elif Game.night == Game.MAX_MAIN_NIGHT:
		items.append({"text": "MASUK MALAM 6 (MIMPI BURUK)", "cb": func() -> void: start_night(Game.SECRET_NIGHT), "danger": true})
	items.append({"text": "MENU UTAMA", "cb": show_main_menu})
	var sub := "Arsip %s selesai — kamu selamat sampai 06:00 pagi!" % Game.get_night_date_full(Game.night)
	var heading := "06:00 AM"
	if Game.night == Game.MAX_MAIN_NIGHT:
		heading = "12 NOV 1991 • SELESAI" if Game.boss_defeated else "06:00 AM • 12 NOV 1991"
		sub = ("Prabowo dilumpuhkan di malam 12 November 1991! Epilog 13 Nov (Malam 6) kini terbuka."
				if Game.boss_defeated else "Kamu bertahan melewati kontak senjata 12 November 1991! Epilog Malam 6 terbuka.")
	elif Game.night >= Game.SECRET_NIGHT:
		heading = "EVAKUASI BERHASIL • 13 NOV 1991"
		sub = "Seluruh bukti hangus dan kamu berhasil lolos dari kabut merah Gedung Paripurna."
	ui.push(ui.make_menu(heading, sub, items))

func _on_caught() -> void:
	_death_seq += 1
	var my := _death_seq
	if chase_pulse_music and chase_pulse_music.playing:
		chase_pulse_music.stop()
	if music.playing:
		music.stop()
	if menu_music.playing:
		menu_music.stop()
	if Game.camera_open:
		Game.camera_open = false
		Game.camera_toggled.emit(false)

	fx_mat.set_shader_parameter("intensity", 1.0)
	scare_layer = CanvasLayer.new()
	scare_layer.layer = 40
	add_child(scare_layer)

	if Game.caught_killer_id == &"siege":
		var splash := RUSDI_DEATH_SPLASH_SCENE.instantiate() as RusdiDeathSplash
		scare_layer.add_child(splash)
		splash.play_splash()
		await get_tree().create_timer(splash.duration).timeout
		if my == _death_seq and is_inside_tree():
			_show_retry()
		return

	if Game.caught_killer_id == &"post":
		# A short loss cue keeps repeated attempts quick.
		power_sfx.stream = preload("res://assets/audio/sfx/power_down.mp3")
		power_sfx.play()
		await get_tree().create_timer(0.75).timeout
		if my == _death_seq and is_inside_tree():
			_show_retry()
		return

	var ds_cfg: DeathScreensConfig = death_screens_override if death_screens_override != null else Game.death_screens
	var ds_entry: DeathScreenEntry = ds_cfg.get_entry(Game.caught_killer_id) if ds_cfg != null else null
	var is_jokowi := (Game.caught_killer_id == &"jokowi")
	var is_entity_n6 := (Game.caught_killer_id == &"entity_n6")
	if is_entity_n6:
		_stop_all_audio_except(scare_layer)
		var a_n6 := AudioStreamPlayer.new()
		a_n6.bus = &"SFX"
		var n6_sfx := custom_night6_jumpscare_scream if custom_night6_jumpscare_scream != null else (ds_entry.jumpscare_audio if ds_entry != null and ds_entry.jumpscare_audio != null else (load("res://assets/audio/jump-scare-sound.mp3") as AudioStream))
		a_n6.stream = n6_sfx
		a_n6.pitch_scale = 1.0
		a_n6.volume_db = 2.0
		scare_layer.add_child(a_n6)
		a_n6.play()
	elif is_jokowi:
		# Hentikan SELURUH audio lain di game agar hanya 2 audio jumpscare Jokowi yang terdengar!
		_stop_all_audio_except(scare_layer)
		# 2 audio jumpscare Jokowi diputar bersamaan!
		var a_line := AudioStreamPlayer.new()
		a_line.bus = &"Voice"
		a_line.stream = ds_entry.jumpscare_audio if (ds_entry != null and ds_entry.jumpscare_audio != null) else load("res://assets/audio/jokowi-jumpscare-line.mp3")
		a_line.volume_db = 2.5
		scare_layer.add_child(a_line)
		a_line.play()

		var a_scare := AudioStreamPlayer.new()
		a_scare.bus = &"SFX"
		a_scare.stream = ds_entry.jumpscare_audio_2 if (ds_entry != null and ds_entry.jumpscare_audio_2 != null) else load("res://assets/audio/frickbears-3-jumpscare-normal.mp3")
		a_scare.volume_db = 2.0
		scare_layer.add_child(a_scare)
		a_scare.play()
	else:
		var a := AudioStreamPlayer.new()
		a.bus = &"Voice"
		a.stream = custom_jumpscare_scream if custom_jumpscare_scream != null else (ds_entry.jumpscare_audio if ds_entry != null and ds_entry.jumpscare_audio != null else load("res://assets/audio/antek-antek.mp3"))
		a.volume_db = 2.0
		scare_layer.add_child(a)
		a.play()

	# Tahap 1: Kamera 3D pemain terkunci menatap sosok musuh dengan trauma shake
	await get_tree().create_timer(0.18 if is_jokowi else 0.45).timeout
	if my != _death_seq or not is_inside_tree():
		return

	# Tahap 2: Smash-cut jumpscare (Wowok tetap utuh prabowo.jpg; Jokowi animasi 2-frame; Night 6 entitas uncanny merah)
	var tr := TextureRect.new()
	var t: Tween
	if is_entity_n6:
		# Transisi 2 tahap: foto realistis menerjang (~0.45s) -> mendadak pecah ke sketsa tinta hitam-putih!
		var dark_bg := ColorRect.new()
		dark_bg.color = Color(0.09, 0.0, 0.0, 0.97)
		dark_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		dark_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scare_layer.add_child(dark_bg)

		var n6_f1: Texture2D = custom_night6_jumpscare_texture if custom_night6_jumpscare_texture != null else (ds_entry.jumpscare_texture if ds_entry != null and ds_entry.jumpscare_texture != null else (load("res://assets/img/soeharto_jumpscare.png") as Texture2D))
		var n6_f2: Texture2D = ds_entry.jumpscare_texture_2 if (ds_entry != null and ds_entry.jumpscare_texture_2 != null) else (load("res://assets/img/soeharto_jumpscare_2.png") as Texture2D)
		tr.texture = n6_f1
		tr.modulate = Color(1.0, 0.92, 0.90, 1.0)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tr.pivot_offset = get_viewport().get_visible_rect().size * 0.5
		tr.scale = Vector2(0.86, 0.86)
		scare_layer.add_child(tr)

		var red_flash := ColorRect.new()
		red_flash.color = Color(0.88, 0.03, 0.03, 0.24)
		red_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		red_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scare_layer.add_child(red_flash)

		var stage_tw := create_tween()
		# Tahap 1: Foto realistis menerjang maju (0.45s)
		stage_tw.tween_property(tr, "scale", Vector2(1.18, 1.18), 0.45).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
		# Tahap 2: Pecah mendadak ke sketsa tinta hitam-putih pada layar merah-putih!
		stage_tw.tween_callback(func() -> void:
			if is_instance_valid(dark_bg):
				dark_bg.color = Color(0.86, 0.14, 0.12, 0.98) if Game.reduce_flashing else Color(0.98, 0.90, 0.88, 0.99)
			if is_instance_valid(tr) and n6_f2 != null:
				tr.texture = n6_f2
				tr.modulate = Color.WHITE
				tr.scale = Vector2(1.12, 1.12)
			if is_instance_valid(red_flash):
				red_flash.color = Color(0.92, 0.04, 0.04, 0.22 if Game.reduce_flashing else 0.42))
		stage_tw.tween_property(tr, "scale", Vector2(1.32, 1.32), 0.24).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		stage_tw.parallel().tween_property(dark_bg, "color", Color(0.75, 0.06, 0.06, 0.98), 0.55)

		var shake_amp := 36.0 * maxf(0.25, Game.shake_strength)
		t = create_tween().set_loops(22)
		t.tween_property(scare_layer, "offset", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.035)
		t.tween_property(scare_layer, "offset", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.035)
		await get_tree().create_timer(1.48).timeout
		if stage_tw:
			stage_tw.kill()
	elif is_jokowi:
		var dark_bg := ColorRect.new()
		dark_bg.color = Color(0.05, 0.0, 0.0, 0.92)
		dark_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		dark_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scare_layer.add_child(dark_bg)

		var f1 := ds_entry.jumpscare_texture if (ds_entry != null and ds_entry.jumpscare_texture != null) else (load("res://assets/img/jokowi_jumpscare_1.png") as Texture2D)
		var f2 := ds_entry.jumpscare_texture_2 if (ds_entry != null and ds_entry.jumpscare_texture_2 != null) else (load("res://assets/img/jokowi_jumpscare_2.png") as Texture2D)
		tr.texture = f1
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tr.pivot_offset = get_viewport().get_visible_rect().size * 0.5
		tr.scale = Vector2(0.80, 0.80)
		scare_layer.add_child(tr)

		var red_flash := ColorRect.new()
		red_flash.color = Color(0.9, 0.0, 0.0, 0.24)
		red_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		red_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scare_layer.add_child(red_flash)

		var shake_amp := 36.0 * maxf(0.25, Game.shake_strength)
		var scale_tw := create_tween()
		scale_tw.tween_property(tr, "scale", Vector2(1.06, 1.06), 0.22).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
		scale_tw.tween_callback(func() -> void:
			if is_instance_valid(tr) and f2 != null:
				tr.texture = f2
				tr.scale = Vector2(1.08, 1.08)
			if is_instance_valid(red_flash):
				red_flash.color = Color(1.0, 0.05, 0.0, 0.44))
		scale_tw.tween_property(tr, "scale", Vector2(1.32, 1.32), 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		scale_tw.parallel().tween_property(red_flash, "color:a", 0.22, 0.35)

		t = create_tween().set_loops(20)
		t.tween_property(tr, "position", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.035)
		t.tween_property(tr, "position", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.035)

		await get_tree().create_timer(1.45).timeout
		if scale_tw:
			scale_tw.kill()
	else:
		tr.texture = ds_entry.jumpscare_texture if (ds_entry != null and ds_entry.jumpscare_texture != null) else load("res://assets/img/prabowo.jpg")
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		scare_layer.add_child(tr)

		var red_flash := ColorRect.new()
		red_flash.color = Color(0.85, 0.0, 0.0, 0.28)
		red_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		red_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scare_layer.add_child(red_flash)

		var shake_amp := 32.0 * maxf(0.25, Game.shake_strength)
		t = create_tween().set_loops(18)
		t.tween_property(tr, "position", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.038)
		t.tween_property(tr, "position", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.038)

		await get_tree().create_timer(1.35).timeout
	if my != _death_seq or not is_inside_tree():
		return
	t.kill()
	_show_retry()


func _show_retry() -> void:
	if is_instance_valid(scare_layer):
		scare_layer.queue_free()
	var items := [
		{"text": "COBA LAGI", "cb": func() -> void: start_night(Game.night)},
		{"text": "MENU UTAMA", "cb": show_main_menu},
	]
	var ds_cfg: DeathScreensConfig = death_screens_override if death_screens_override != null else Game.death_screens
	var ds_entry: DeathScreenEntry = ds_cfg.get_entry(Game.caught_killer_id) if ds_cfg != null else null
	var info: Dictionary = KILLER_DEATH_INFO.get(Game.caught_killer_id, KILLER_DEATH_INFO[&"wowok"])
	var killer_name: String = ds_entry.killer_name if ds_entry != null else String(info.name)
	var killer_tip: String = ds_entry.tip_text if ds_entry != null else String(info.tip)
	var poster: Texture2D = null
	if Game.caught_killer_id == &"entity_n6" and custom_night6_death_poster != null:
		poster = custom_night6_death_poster
	elif ds_entry != null and ds_entry.poster_texture != null:
		poster = ds_entry.poster_texture
	else:
		poster = load(String(info.poster)) as Texture2D
	var sub := "Malam %d (%s), jam %s" % [Game.night, Game.get_night_date_short(Game.night), "12 AM" if Game.hour == 0 else "%d AM" % Game.hour]
	if Game.is_aftermath_night():
		sub = "Malam 6 (13 NOV 1991 • Pasca-Penembakan) — Bukti: %d/%d" % [Game.aftermath_evidence_destroyed, Game.get_aftermath_evidence_total()]
	ui.push(ui.make_death_screen(killer_name, killer_tip, sub, items, poster))


func _stop_all_audio_except(keep_root: Node) -> void:
	_stop_audio_walk(get_tree().root, keep_root)


func _stop_audio_walk(n: Node, keep_root: Node) -> void:
	if n == keep_root:
		return
	if n is AudioStreamPlayer:
		var ap := n as AudioStreamPlayer
		if ap.playing:
			ap.stop()
	elif n is AudioStreamPlayer3D:
		var ap3 := n as AudioStreamPlayer3D
		if ap3.playing:
			ap3.stop()
	for ch in n.get_children():
		_stop_audio_walk(ch, keep_root)
