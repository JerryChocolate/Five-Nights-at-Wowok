extends Interactable
class_name DeskPhone
## Telepon Meja Pos Sekuriti 1991 ("Phone Guy" Lokal + Objektif Mendadak):
## - Berdering di awal malam (briefing senior arsip 1991, opsional/tidak summon Jokowi).
## - Berdering mendadak di tengah malam sebagai objektif wajib (gagal angkat = summon Jokowi!).
## - Menggunakan dering bel telepon kabel analog era 1991 (bukan ringtone HP 1994).

const PHONE_MODEL := preload("res://assets/models/desk_phone.glb")
const PropShaderUtil := preload("res://scripts/prop_shader_util.gd")
const DEFAULT_BRIEFING_PATH := "res://assets/audio/jokowi-call-wiwok-detok.mp3"
const DEFAULT_URGENT_PATH := "res://assets/audio/jokowi-call-saya-masih-sanggup-v2.mp3"

const BRIEFING_SUBTITLE := "[TELEPON POS 1991] \"We walk the talk, not only talk the talk\""
const URGENT_SUBTITLE := "[TELEPON POS 1991] \"saya masih sanggup\""

@export_group("Custom Phone Audio (.mp3 / .wav)")
@export var custom_ringtone: AudioStream
@export var briefing_night_1: AudioStream
@export var briefing_night_2: AudioStream
@export var briefing_night_3: AudioStream
@export var briefing_night_4: AudioStream
@export var briefing_night_5: AudioStream
@export var briefing_night_6: AudioStream
@export var emergency_call_streams: Array[AudioStream] = []

var _handset: Node3D
var _handset_rest_pos := Vector3.ZERO
var _handset_rest_rot := Vector3.ZERO
var _handset_tween: Tween
var _led_mat: StandardMaterial3D
var _led_light: OmniLight3D

var _ring_sfx: AudioStreamPlayer3D
var _click_sfx: AudioStreamPlayer3D
var _voice_sfx: AudioStreamPlayer3D

var _ring_t := 0.0
var _ring_pulse := 0.0
var _briefing_rings_left := 0
var _urgent_ring_count := 0
var _call_is_briefing := false
var _call_timer := 0.0


func _ready() -> void:
	collision_layer = 2
	collision_mask = 0
	_col = get_node_or_null("Col") as CollisionShape3D
	_visual = get_node_or_null("Visual") as Node3D

	_setup_model()
	_setup_audio()
	_connect_signals()


func _setup_model() -> void:
	var model_parent: Node = _visual if _visual else self
	var inst := model_parent.get_node_or_null("PhoneModel")
	if inst == null:
		inst = PHONE_MODEL.instantiate()
		inst.name = "PhoneModel"
		model_parent.add_child(inst)

	var base_mesh := inst.find_child("Phone_Base", true, false)
	if base_mesh:
		PropShaderUtil.apply_to_subtree(base_mesh, {
			"grime_strength": 0.36,
			"dust_strength": 0.24,
			"grime_scale": 3.5,
			"floor_ao_strength": 0.0,
			"desaturate_amount": 0.14,
		})

	_handset = inst.find_child("Phone_Handset", true, false) as Node3D
	if _handset:
		_handset_rest_pos = _handset.position
		_handset_rest_rot = _handset.rotation

	var led_mesh := inst.find_child("Phone_LED", true, false) as MeshInstance3D
	if led_mesh:
		_led_mat = StandardMaterial3D.new()
		_led_mat.albedo_color = Color(0.45, 0.06, 0.05)
		_led_mat.roughness = 0.22
		_led_mat.emission_enabled = true
		_led_mat.emission = Color(1.0, 0.12, 0.08)
		_led_mat.emission_energy_multiplier = 0.0
		led_mesh.material_override = _led_mat

	_led_light = OmniLight3D.new()
	_led_light.position = Vector3(-0.06, 0.13, 0.0)
	_led_light.light_color = Color(1.0, 0.16, 0.10)
	_led_light.light_energy = 0.0
	_led_light.omni_range = 1.65
	_led_light.shadow_enabled = false
	add_child(_led_light)


func _exit_tree() -> void:
	var led_mesh := find_child("Phone_LED", true, false) as MeshInstance3D
	if led_mesh:
		led_mesh.material_override = null
	_led_mat = null


func _setup_audio() -> void:
	var cues: AudioCuesConfig = Game.audio_cues
	_ring_sfx = AudioStreamPlayer3D.new()
	_ring_sfx.bus = &"SFX"
	var ring_stream := custom_ringtone
	if ring_stream == null and cues != null:
		ring_stream = cues.phone_ringtone
	if ring_stream == null:
		ring_stream = load("res://assets/audio/sfx/phone_ring_1991.mp3") as AudioStream
	_ring_sfx.stream = ring_stream
	_ring_sfx.volume_db = -3.0
	_ring_sfx.unit_size = 9.5
	_ring_sfx.max_distance = 36.0
	add_child(_ring_sfx)

	_click_sfx = AudioStreamPlayer3D.new()
	_click_sfx.bus = &"SFX"
	var click_stream := cues.phone_handset if cues != null else null
	if click_stream == null:
		click_stream = load("res://assets/audio/sfx/phone_handset.mp3") as AudioStream
	_click_sfx.stream = click_stream
	_click_sfx.volume_db = -5.5
	_click_sfx.unit_size = 6.0
	_click_sfx.max_distance = 18.0
	add_child(_click_sfx)

	_voice_sfx = AudioStreamPlayer3D.new()
	_voice_sfx.bus = &"Voice"
	_voice_sfx.volume_db = -2.0
	_voice_sfx.unit_size = 8.0
	_voice_sfx.max_distance = 22.0
	_voice_sfx.finished.connect(_on_voice_finished)
	add_child(_voice_sfx)


func _connect_signals() -> void:
	Game.phone_briefing_started.connect(_on_briefing_started)
	Game.phone_objective_started.connect(_on_objective_started)
	Game.objective_failed.connect(_on_objective_failed)
	Game.state_changed.connect(_on_state_changed)


func _on_state_changed(s: int) -> void:
	if s != Game.S.PLAYING:
		_stop_all()


func _on_briefing_started(_night_num: int) -> void:
	if Game.state != Game.S.PLAYING:
		return
	_call_is_briefing = true
	_briefing_rings_left = 4
	_ring_t = 0.0
	_trigger_ring()


func _on_objective_started(_time_left: float) -> void:
	if Game.state != Game.S.PLAYING:
		return
	_call_is_briefing = false
	_briefing_rings_left = 0
	_urgent_ring_count = 0
	if _voice_sfx.playing:
		_voice_sfx.stop()
	Game.phone_transcript_changed.emit("")
	_set_handset_lifted(false)
	_ring_t = 0.0
	_trigger_ring()


func _on_objective_failed(_reason: String) -> void:
	if Game.phone_is_objective:
		Game.phone_ringing = false
		Game.phone_is_objective = false
		_ring_sfx.stop()
		_set_handset_lifted(false)


func _stop_all() -> void:
	_ring_sfx.stop()
	_voice_sfx.stop()
	_briefing_rings_left = 0
	_call_timer = 0.0
	_set_handset_lifted(false)


func _trigger_ring() -> void:
	if not is_inside_tree() or Game.state != Game.S.PLAYING:
		return
	_ring_sfx.pitch_scale = 1.06 if Game.phone_is_objective else 0.98
	_ring_sfx.play()
	_ring_pulse = 1.05
	if Game.phone_is_objective:
		_urgent_ring_count += 1
		if _urgent_ring_count % 2 == 1:
			Game.add_noise(global_position, 15.0)
	else:
		_briefing_rings_left -= 1


func _process(delta: float) -> void:
	if Game.state != Game.S.PLAYING:
		return

	if Game.phone_ringing:
		_ring_t += delta
		_ring_pulse = maxf(0.0, _ring_pulse - delta)
		var ring_len := _ring_sfx.stream.get_length() if _ring_sfx.stream != null else 1.2
		var ring_interval := maxf(ring_len + 0.55, 2.35 if Game.phone_is_objective else 3.1)
		if _ring_t >= ring_interval and not _ring_sfx.playing:
			_ring_t = 0.0
			if not Game.phone_is_objective and _briefing_rings_left <= 0:
				# Optional briefing unanswered -> quietly stop ringing (does NOT summon Jokowi)
				Game.phone_ringing = false
			else:
				_trigger_ring()

		# Handset physical vibration while ringing (Game Feel!)
		if _handset:
			if _ring_pulse > 0.0:
				var vib := 0.0045 * clampf(Game.shake_strength, 0.25, 1.2)
				_handset.position = _handset_rest_pos + Vector3(
					sin(_ring_t * 115.0) * vib,
					absf(cos(_ring_t * 95.0)) * vib * 0.7,
					cos(_ring_t * 105.0) * vib * 0.5
				)
				_handset.rotation = _handset_rest_rot + Vector3(0.0, 0.0, sin(_ring_t * 120.0) * 0.035)
			else:
				_handset.position = _handset_rest_pos
				_handset.rotation = _handset_rest_rot

		# Blinking crimson call LED (respects Reduce Flashing!)
		var blink_on := true if Game.reduce_flashing else (sin(_ring_t * 14.0) > 0.0)
		if _led_mat:
			_led_mat.emission_energy_multiplier = 3.2 if blink_on else 0.2
		if _led_light:
			_led_light.light_energy = (1.15 if Game.phone_is_objective else 0.75) if blink_on else 0.08
	elif Game.phone_in_call:
		if _led_mat:
			_led_mat.emission_energy_multiplier = 1.8
		if _led_light:
			_led_light.light_energy = 0.45
		if _call_timer > 0.0:
			_call_timer -= delta
			if _call_timer <= 0.0 and not _voice_sfx.playing:
				_finish_call()
	else:
		if _led_mat:
			_led_mat.emission_energy_multiplier = 0.0
		if _led_light:
			_led_light.light_energy = 0.0


func prompt_text() -> String:
	if Game.phone_ringing:
		return "Angkat Telepon Pos (DARURAT!)" if Game.phone_is_objective else "Angkat Telepon Pos"
	if Game.phone_in_call:
		return "Tutup / Mute Telepon"
	return "Telepon Pos Sekuriti (Siaga)"


func interact(_p: Node) -> void:
	if Game.phone_ringing:
		var was_obj := Game.phone_is_objective
		_ring_sfx.stop()
		_click_sfx.pitch_scale = 1.05
		_click_sfx.play()
		Game.answer_phone()
		_set_handset_lifted(true)
		_play_call_audio(was_obj)
		Game.add_trauma(0.06)
	elif Game.phone_in_call:
		_click_sfx.pitch_scale = 0.86
		_click_sfx.play()
		_finish_call()
	else:
		_click_sfx.pitch_scale = 0.92
		_click_sfx.play()
		Game.toast.emit("Saluran telepon tenang — tidak ada panggilan masuk.")


func _play_call_audio(is_objective: bool) -> void:
	var stream := _resolve_audio_stream(is_objective)
	if stream != null:
		_voice_sfx.stream = stream
		_voice_sfx.play()
		_call_timer = maxf(2.0, stream.get_length())
	else:
		var fallback := load("res://assets/audio/sfx/cctv_static.mp3") as AudioStream
		_voice_sfx.stream = fallback
		_voice_sfx.play()
		_call_timer = 4.2 if is_objective else 5.5

	var nc := Game.get_night_config()
	if is_objective:
		var u_sub := nc.urgent_subtitle if (nc != null and not nc.urgent_subtitle.is_empty()) else URGENT_SUBTITLE
		Game.phone_transcript_changed.emit(u_sub)
	else:
		var b_sub := nc.briefing_subtitle if (nc != null and not nc.briefing_subtitle.is_empty()) else BRIEFING_SUBTITLE
		Game.phone_transcript_changed.emit(b_sub)


func _resolve_audio_stream(is_objective: bool) -> AudioStream:
	var nc := Game.get_night_config()
	if is_objective:
		if not emergency_call_streams.is_empty():
			return emergency_call_streams[randi() % emergency_call_streams.size()]
		if nc != null and nc.urgent_audio != null:
			return nc.urgent_audio
		if ResourceLoader.exists(DEFAULT_URGENT_PATH):
			return load(DEFAULT_URGENT_PATH) as AudioStream
		return null

	var slots: Array[AudioStream] = [
		briefing_night_1, briefing_night_2, briefing_night_3,
		briefing_night_4, briefing_night_5, briefing_night_6,
	]
	var idx := clampi(Game.night - 1, 0, slots.size() - 1)
	if slots[idx] != null:
		return slots[idx]
	if nc != null and nc.briefing_audio != null:
		return nc.briefing_audio
	if ResourceLoader.exists(DEFAULT_BRIEFING_PATH):
		return load(DEFAULT_BRIEFING_PATH) as AudioStream
	return null


func _on_voice_finished() -> void:
	if Game.phone_in_call:
		_finish_call()


func _finish_call() -> void:
	if _voice_sfx.playing:
		_voice_sfx.stop()
	_call_timer = 0.0
	_set_handset_lifted(false)
	Game.hang_up_phone()


func _set_handset_lifted(lifted: bool) -> void:
	if _handset == null:
		return
	if _handset_tween:
		_handset_tween.kill()
	_handset_tween = create_tween().set_parallel(true)
	if lifted:
		var lift_pos := _handset_rest_pos + Vector3(0.055, 0.045, 0.055)
		var lift_rot := _handset_rest_rot + Vector3(0.35, -0.45, -0.22)
		_handset_tween.tween_property(_handset, "position", lift_pos, 0.24) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_handset_tween.tween_property(_handset, "rotation", lift_rot, 0.24) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	else:
		_handset_tween.tween_property(_handset, "position", _handset_rest_pos, 0.18) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_handset_tween.tween_property(_handset, "rotation", _handset_rest_rot, 0.18) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
