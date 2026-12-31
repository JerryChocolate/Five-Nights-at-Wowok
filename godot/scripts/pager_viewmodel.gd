extends Node3D
class_name PagerViewmodel
## Pager / HT Satpam 1998 3D Diegetik (pengganti HUD Pure Bodycam):
## - Tahan [Tab] atau [T] untuk mengangkat ke depan kamera (animasi pegas TRANS_BACK + inersia tangan).
## - Layar LCD hijau 1998 (SubViewport -> ViewportTexture) menampilkan Jam Realtime, Objektif + Timer, Daya, & Baterai.
## - Bip & getar otomatis saat tugas baru atau <10 detik — memicu add_noise() kecil ke Wowok!

const PAGER_MODEL := preload("res://assets/models/pager_ht.glb")
const PropShaderUtil := preload("res://scripts/prop_shader_util.gd")

const REST_POS := Vector3(0.22, -0.46, -0.26)
const REST_ROT := Vector3(-0.68, -0.32, -0.22)
const RAISED_POS := Vector3(0.14, -0.148, -0.315)
const RAISED_ROT := Vector3(0.11, -0.25, 0.05)

@export_group("Posisi & Animasi Viewmodel")
@export var rest_pos: Vector3 = REST_POS
@export var rest_rot: Vector3 = REST_ROT
@export var raised_pos: Vector3 = RAISED_POS
@export var raised_rot: Vector3 = RAISED_ROT

@export_group("Layar LCD")
@export var lcd_emission_energy: float = 0.78
@export var lcd_bg_normal: Color = Color(0.46, 0.56, 0.35)
@export var lcd_bg_alert: Color = Color(0.62, 0.36, 0.24)

@export_group("Audio Custom")
@export var custom_beep_sfx: AudioStream
@export var custom_urgent_beep_sfx: AudioStream
@export var custom_click_sfx: AudioStream

var player: Node3D
var raised := false
var _raise_alpha := 0.0
var _raise_tween: Tween
var _model_root: Node3D
var _lcd_quad: MeshInstance3D
var _lcd_mat: StandardMaterial3D
var _led_mat: StandardMaterial3D
var _screen_light: OmniLight3D

var _vp: SubViewport
var _bg_rect: ColorRect
var _hdr_lbl: Label
var _obj_lbl: Label
var _timer_lbl: Label
var _stat_lbl: Label
var _warn_lbl: Label

var _beep_sfx: AudioStreamPlayer
var _urgent_beep_sfx: AudioStreamPlayer
var _click_sfx: AudioStreamPlayer

var _buzz_t := 0.0
var _urgent_cd := 0.0
var _blink_t := 0.0
var _lcd_dirty := true
var _last_sec_drawn := -1
var _sway := Vector2.ZERO


func setup(p: Node3D) -> void:
	player = p


func _ready() -> void:
	position = rest_pos
	rotation = rest_rot
	visible = false

	_build_3d_model()
	_build_lcd_viewport()
	_build_audio()
	_connect_signals()
	_refresh_lcd()


func _exit_tree() -> void:
	if is_instance_valid(_lcd_quad):
		_lcd_quad.material_override = null
	if is_instance_valid(_model_root):
		var led_mesh := _model_root.find_child("LED_Status", true, false) as MeshInstance3D
		if led_mesh:
			led_mesh.material_override = null
	_lcd_mat = null
	_led_mat = null


func _build_3d_model() -> void:
	_model_root = get_node_or_null("PagerRig") as Node3D
	if _model_root == null:
		_model_root = Node3D.new()
		_model_root.name = "PagerRig"
		add_child(_model_root)

	var inst := _model_root.get_node_or_null("PagerModel")
	if inst == null:
		inst = PAGER_MODEL.instantiate()
		inst.name = "PagerModel"
		_model_root.add_child(inst)

	# Apply subtle viewmodel grime to body only (skip Screen_LCD & LED_Status so emission stays crisp)
	var body_node := inst.find_child("Pager_Body", true, false)
	if body_node:
		PropShaderUtil.apply_to_subtree(body_node, {
			"grime_strength": 0.22,
			"dust_strength": 0.08,
			"grime_scale": 6.0,
			"floor_ao_strength": 0.0,
			"under_ao_strength": 0.0,
			"desaturate_amount": 0.08,
			"min_roughness": 0.28,
			"max_metallic": 0.35,
		})

	# Duplicate LED material so we can animate its emission color/strength dynamically
	var led_mesh := inst.find_child("LED_Status", true, false) as MeshInstance3D
	if led_mesh:
		_led_mat = StandardMaterial3D.new()
		_led_mat.albedo_color = Color(0.10, 0.72, 0.22)
		_led_mat.roughness = 0.22
		_led_mat.emission_enabled = true
		_led_mat.emission = Color(0.18, 0.95, 0.32)
		_led_mat.emission_energy_multiplier = 1.6
		led_mesh.material_override = _led_mat

	_disable_shadows(self)

	_screen_light = _model_root.get_node_or_null("ScreenLight") as OmniLight3D
	if _screen_light == null:
		_screen_light = OmniLight3D.new()
		_screen_light.name = "ScreenLight"
		_screen_light.position = Vector3(0.0, 0.114, 0.045)
		_screen_light.light_color = Color(0.55, 0.88, 0.42)
		_screen_light.light_energy = 0.0
		_screen_light.omni_range = 0.42
		_screen_light.shadow_enabled = false
		_model_root.add_child(_screen_light)


func _build_lcd_viewport() -> void:
	_vp = get_node_or_null("LCDViewport") as SubViewport
	if _vp != null:
		_bg_rect = get_node_or_null("%BgRect") as ColorRect
		_hdr_lbl = get_node_or_null("%HdrLabel") as Label
		_obj_lbl = get_node_or_null("%ObjLabel") as Label
		_timer_lbl = get_node_or_null("%TimerLabel") as Label
		_warn_lbl = get_node_or_null("%WarnLabel") as Label
		_stat_lbl = get_node_or_null("%StatLabel") as Label
	else:
		_vp = SubViewport.new()
		_vp.name = "LCDViewport"
		_vp.size = Vector2i(256, 192)
		_vp.transparent_bg = false
		_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_vp.disable_3d = true
		add_child(_vp)

		_bg_rect = ColorRect.new()
		_bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_bg_rect.color = lcd_bg_normal
		_vp.add_child(_bg_rect)

		var pad := MarginContainer.new()
		pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		pad.add_theme_constant_override("margin_left", 10)
		pad.add_theme_constant_override("margin_right", 10)
		pad.add_theme_constant_override("margin_top", 8)
		pad.add_theme_constant_override("margin_bottom", 8)
		_vp.add_child(pad)

		var vbox := VBoxContainer.new()
		vbox.add_theme_constant_override("separation", 4)
		pad.add_child(vbox)

		_hdr_lbl = _make_lcd_label(18, HORIZONTAL_ALIGNMENT_LEFT)
		vbox.add_child(_hdr_lbl)

		var sep1 := ColorRect.new()
		sep1.custom_minimum_size = Vector2(0, 2)
		sep1.color = Color(0.08, 0.14, 0.07)
		vbox.add_child(sep1)

		_obj_lbl = _make_lcd_label(17, HORIZONTAL_ALIGNMENT_LEFT)
		_obj_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_obj_lbl.custom_minimum_size = Vector2(0, 44)
		vbox.add_child(_obj_lbl)

		_timer_lbl = _make_lcd_label(34, HORIZONTAL_ALIGNMENT_CENTER)
		vbox.add_child(_timer_lbl)

		_warn_lbl = _make_lcd_label(15, HORIZONTAL_ALIGNMENT_CENTER)
		vbox.add_child(_warn_lbl)

		var sep2 := ColorRect.new()
		sep2.custom_minimum_size = Vector2(0, 2)
		sep2.color = Color(0.08, 0.14, 0.07)
		vbox.add_child(sep2)

		_stat_lbl = _make_lcd_label(16, HORIZONTAL_ALIGNMENT_LEFT)
		vbox.add_child(_stat_lbl)

	# Mount crisp ViewportTexture quad flush in front of Screen_LCD
	_lcd_mat = StandardMaterial3D.new()
	_lcd_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lcd_mat.albedo_texture = _vp.get_texture()
	_lcd_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_lcd_mat.emission_enabled = true
	_lcd_mat.emission_texture = _vp.get_texture()
	_lcd_mat.emission_energy_multiplier = lcd_emission_energy

	_lcd_quad = _model_root.get_node_or_null("LCD_DisplayQuad") as MeshInstance3D
	if _lcd_quad == null:
		_lcd_quad = MeshInstance3D.new()
		_lcd_quad.name = "LCD_DisplayQuad"
		var qm := QuadMesh.new()
		qm.size = Vector2(0.0465, 0.0345)
		_lcd_quad.mesh = qm
		_lcd_quad.position = Vector3(0.0, 0.114, 0.0195)
		_lcd_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_model_root.add_child(_lcd_quad)
	_lcd_quad.material_override = _lcd_mat


func _make_lcd_label(font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", Color(0.06, 0.11, 0.05))
	return l


func _build_audio() -> void:
	_beep_sfx = get_node_or_null("BeepSFX") as AudioStreamPlayer
	if _beep_sfx == null:
		_beep_sfx = AudioStreamPlayer.new()
		_beep_sfx.name = "BeepSFX"
		_beep_sfx.bus = &"SFX"
		_beep_sfx.volume_db = -9.0
		add_child(_beep_sfx)
	if custom_beep_sfx != null:
		_beep_sfx.stream = custom_beep_sfx
	elif _beep_sfx.stream == null:
		_beep_sfx.stream = load("res://assets/audio/sfx/pager_beep.mp3") as AudioStream

	_urgent_beep_sfx = get_node_or_null("UrgentBeepSFX") as AudioStreamPlayer
	if _urgent_beep_sfx == null:
		_urgent_beep_sfx = AudioStreamPlayer.new()
		_urgent_beep_sfx.name = "UrgentBeepSFX"
		_urgent_beep_sfx.bus = &"SFX"
		_urgent_beep_sfx.volume_db = -7.0
		add_child(_urgent_beep_sfx)
	if custom_urgent_beep_sfx != null:
		_urgent_beep_sfx.stream = custom_urgent_beep_sfx
	elif _urgent_beep_sfx.stream == null:
		_urgent_beep_sfx.stream = load("res://assets/audio/sfx/pager_urgent.mp3") as AudioStream

	_click_sfx = get_node_or_null("ClickSFX") as AudioStreamPlayer
	if _click_sfx == null:
		_click_sfx = AudioStreamPlayer.new()
		_click_sfx.name = "ClickSFX"
		_click_sfx.bus = &"SFX"
		_click_sfx.volume_db = -12.5
		add_child(_click_sfx)
	if custom_click_sfx != null:
		_click_sfx.stream = custom_click_sfx
	elif _click_sfx.stream == null:
		_click_sfx.stream = load("res://assets/audio/flashlight-click.mp3") as AudioStream


func _connect_signals() -> void:
	Game.objective_changed.connect(_on_objective_changed)
	Game.power_changed.connect(func(_v: float) -> void: _lcd_dirty = true)
	Game.battery_changed.connect(func(_v: float) -> void: _lcd_dirty = true)
	Game.door_count_changed.connect(func(_c: int) -> void: _lcd_dirty = true)
	Game.generator_changed.connect(func(_cd: float, _sab: bool) -> void: _lcd_dirty = true)
	Game.power_out.connect(func() -> void: _lcd_dirty = true)
	Game.power_restored.connect(func() -> void: _lcd_dirty = true)
	Game.night_changed.connect(func(_n: int) -> void: _lcd_dirty = true)
	Game.aftermath_progress_changed.connect(func(_d: int, _t: int, _g: bool, _e: bool) -> void: _lcd_dirty = true)
	Game.phone_briefing_started.connect(func(_n: int) -> void: _lcd_dirty = true)
	Game.phone_answered.connect(func(_o: bool) -> void: _lcd_dirty = true)
	Game.phone_hung_up.connect(func() -> void: _lcd_dirty = true)
	Game.camera_toggled.connect(func(open: bool) -> void:
		if open and raised:
			set_raised(false, false))
	Game.state_changed.connect(func(s: int) -> void:
		if s != Game.S.PLAYING and raised:
			set_raised(false, false))


func _on_objective_changed(_title: String, time_left: float, active: bool, failed: bool) -> void:
	_lcd_dirty = true
	if Game.state != Game.S.PLAYING:
		return
	# New objective arrival beep + small noise risk
	if active and not failed and time_left > 20.0 and _urgent_cd <= 0.0:
		_trigger_pager_alert(false)


func _trigger_pager_alert(urgent: bool) -> void:
	_buzz_t = 0.28 if urgent else 0.20
	if urgent:
		_urgent_beep_sfx.pitch_scale = randf_range(0.98, 1.05)
		_urgent_beep_sfx.play()
		Game.add_trauma(0.085)
		if player and is_instance_valid(player):
			Game.add_noise(player.global_position, 11.5)
	else:
		_beep_sfx.pitch_scale = randf_range(0.97, 1.03)
		_beep_sfx.play()
		Game.add_trauma(0.055)
		if player and is_instance_valid(player):
			Game.add_noise(player.global_position, 8.5)
	Game.pager_beeped.emit(urgent)


func set_raised(want: bool, play_click: bool = true) -> void:
	if want == raised:
		return
	raised = want
	if _raise_tween:
		_raise_tween.kill()
	if raised:
		visible = true
		_lcd_dirty = true
		if play_click:
			_click_sfx.pitch_scale = 1.08
			_click_sfx.play()
		_raise_tween = create_tween()
		_raise_tween.set_ignore_time_scale(true)
		_raise_tween.tween_property(self, "_raise_alpha", 1.0, 0.24) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	else:
		if play_click:
			_click_sfx.pitch_scale = 0.88
			_click_sfx.play()
		_raise_tween = create_tween()
		_raise_tween.set_ignore_time_scale(true)
		_raise_tween.tween_property(self, "_raise_alpha", 0.0, 0.18) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		_raise_tween.tween_callback(func() -> void:
			if not raised:
				visible = false)


func update_feel(delta: float, look_vel: Vector2, bob_t: float, bob_w: float) -> void:
	_blink_t += delta
	_buzz_t = maxf(0.0, _buzz_t - delta)

	# Urgent <10s accelerating pager beep + noise risk (only stops when objective completes!)
	if Game.state == Game.S.PLAYING and Game.objective_active and not Game.objective_failed_flag:
		if Game.objective_timer <= 10.0 and Game.objective_timer > 0.0:
			_urgent_cd -= delta
			if _urgent_cd <= 0.0:
				_trigger_pager_alert(true)
				# Accelerates from 1.45s at 10s down to 0.55s at 2s
				_urgent_cd = clampf(0.45 + (Game.objective_timer / 10.0) * 1.0, 0.55, 1.45)
		else:
			_urgent_cd = 0.0
	else:
		_urgent_cd = 0.0

	# Refresh realtime clock minute on LCD
	var cur_sec := int(floorf(Game.elapsed))
	if cur_sec != _last_sec_drawn:
		_last_sec_drawn = cur_sec
		_lcd_dirty = true
	if _lcd_dirty and (visible or raised):
		_refresh_lcd()
		_lcd_dirty = false

	# Hand sway inertia + organic breathing + physical buzz vibration
	var sway_alpha := 1.0 - exp(-10.5 * delta)
	_sway.x = lerpf(_sway.x, clampf(-look_vel.x * 0.011, -0.022, 0.022), sway_alpha)
	_sway.y = lerpf(_sway.y, clampf(-look_vel.y * 0.009, -0.018, 0.018), sway_alpha)

	var buzz_off := Vector3.ZERO
	if _buzz_t > 0.0:
		var mag := 0.0032 * (_buzz_t / 0.28) * clampf(Game.shake_strength, 0.2, 1.2)
		buzz_off = Vector3(sin(_blink_t * 95.0) * mag, cos(_blink_t * 112.0) * mag, 0.0)

	var breath_y := sin(_blink_t * 1.7) * 0.0028 + sin(bob_t * 2.0) * 0.005 * bob_w
	var breath_x := cos(_blink_t * 1.1) * 0.0020 + cos(bob_t) * 0.004 * bob_w

	position = rest_pos.lerp(raised_pos, _raise_alpha) + Vector3(_sway.x + breath_x, _sway.y + breath_y, 0.0) + buzz_off
	rotation = rest_rot.lerp(raised_rot, _raise_alpha) + Vector3(_sway.y * 1.6, _sway.x * 2.2, -_sway.x * 1.4)

	# LED status + EMI LCD backlight flicker (WCAG / Reduce Flashing respected!)
	var urgent_active := Game.objective_active and Game.objective_timer <= 10.0 and not Game.objective_failed_flag
	var emi_factor := 1.0
	if not Game.reduce_flashing and (Game.threat >= 2 or Game.generator_sabotaged):
		var dip := 0.5 + 0.5 * sin(_blink_t * 11.5) * cos(_blink_t * 4.3)
		emi_factor = lerpf(0.55, 1.0, dip)

	var base_em := 0.18 if Game.power_is_out else lcd_emission_energy
	if _lcd_mat:
		_lcd_mat.emission_energy_multiplier = base_em * emi_factor
	if _screen_light:
		_screen_light.light_energy = 0.22 * clampf(_raise_alpha, 0.0, 1.0) * emi_factor

	if _led_mat:
		var led_on := true
		var led_col := Color(0.18, 0.95, 0.32)
		if Game.objective_failed_flag or Game.generator_sabotaged:
			led_col = Color(1.0, 0.14, 0.10)
			led_on = true if Game.reduce_flashing else (sin(_blink_t * 9.0) > 0.0)
		elif urgent_active:
			led_col = Color(1.0, 0.18, 0.10)
			led_on = true if Game.reduce_flashing else (sin(_blink_t * 12.0) > 0.0)
		elif Game.objective_active:
			led_col = Color(1.0, 0.72, 0.15)
			led_on = true if Game.reduce_flashing else (sin(_blink_t * 4.5) > -0.2)
		_led_mat.emission = led_col
		_led_mat.albedo_color = led_col * 0.75
		_led_mat.emission_energy_multiplier = 2.6 if led_on else 0.15


func _format_clock() -> String:
	var frac := clampf(Game.elapsed / maxf(Game.get_night_length(), 1.0), 0.0, 1.0)
	var total_mins := int(floor(frac * 360.0))
	var h := int(total_mins / 60)
	var m := total_mins % 60
	var dh := 12 if h == 0 else h
	return "%02d:%02d AM" % [dh, m]


func _refresh_lcd() -> void:
	if _hdr_lbl == null:
		return
	if Game.is_aftermath_night():
		_hdr_lbl.text = "MLM 6  13 NOV 91"
		_bg_rect.color = Color(0.54, 0.24, 0.22)
		if Game.aftermath_exit_open:
			_obj_lbl.text = "> GERBANG TERBUKA!"
			_timer_lbl.text = "KABUR"
			_warn_lbl.text = "LOBI GARUDA SELATAN"
		elif Game.aftermath_evidence_destroyed >= Game.AFTERMATH_EVIDENCE_TOTAL:
			_obj_lbl.text = "> NYALAKAN GENERATOR"
			_timer_lbl.text = "4 / 4"
			_warn_lbl.text = "RUANG SERVER BARAT LAUT"
		else:
			_obj_lbl.text = "> HANCURKAN BUKTI"
			_timer_lbl.text = "%d / %d" % [Game.aftermath_evidence_destroyed, Game.AFTERMATH_EVIDENCE_TOTAL]
			_warn_lbl.text = "CCTV & PINTU MATI"
		_stat_lbl.text = "SENTER:%3d%%  LOKER:OK" % int(roundf(Game.battery))
		return
	_hdr_lbl.text = "MLM %d   %s" % [Game.night, _format_clock()]

	var urgent := Game.objective_active and Game.objective_timer <= 10.0 and not Game.objective_failed_flag
	if Game.objective_failed_flag:
		_obj_lbl.text = "!! OBJEKTIF GAGAL !!"
		_timer_lbl.text = "BAHAYA"
		_bg_rect.color = Color(0.56, 0.32, 0.26)
	elif Game.objective_active:
		var short_title := Game.objective_title.replace(" [E]", "").replace(" [C]", "").to_upper()
		_obj_lbl.text = "> " + short_title
		_timer_lbl.text = "00:%02d" % int(ceilf(Game.objective_timer))
		if urgent:
			_bg_rect.color = Color(0.62, 0.44, 0.28)
		else:
			_bg_rect.color = Color(0.46, 0.56, 0.35)
	elif Game.phone_ringing:
		_obj_lbl.text = "> TELEPON POS BERDERING"
		_timer_lbl.text = "CALL"
		_bg_rect.color = Color(0.48, 0.58, 0.36)
	else:
		_obj_lbl.text = "SIAGA - PANTAU GEDUNG"
		_timer_lbl.text = "--:--"
		_bg_rect.color = Color(0.44, 0.54, 0.34)

	if Game.power_is_out:
		_warn_lbl.text = "!! LISTRIK PADAM !!"
	elif Game.generator_sabotaged:
		_warn_lbl.text = "! GEN DISABOTASE !"
	elif Game.threat >= 2:
		_warn_lbl.text = "! ANCAMAN DEKAT !"
	else:
		_warn_lbl.text = "PNT TUTUP: %d  |  USE:%d" % [Game.closed_doors, Game.usage]

	_stat_lbl.text = "DAYA:%3d%%   BAT:%3d%%" % [int(roundf(Game.power)), int(roundf(Game.battery))]


func _disable_shadows(node: Node) -> void:
	if node is MeshInstance3D:
		(node as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for ch in node.get_children():
		_disable_shadows(ch)
