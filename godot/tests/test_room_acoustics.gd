extends Node
## Headless verification for RoomAcoustics & Random Horror Cues:
## godot --headless --path godot res://tests/test_room_acoustics.tscn

var _fails := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_fails += 1
		push_error("FAIL: " + msg)
		print("  FAIL ", msg)


func _ready() -> void:
	_run_tests.call_deferred()


func _run_tests() -> void:
	# 1. Klasifikasi 5 zona akustik
	_check(RoomAcoustics.classify_zone(Vector3(0.0, 0.0, 0.0)) == &"rotunda", "zona tengah = rotunda")
	_check(RoomAcoustics.classify_zone(Vector3(14.0, 0.0, 0.0)) == &"corridor", "koridor cincin = corridor")
	_check(RoomAcoustics.classify_zone(Vector3(-24.0, 0.0, -20.0)) == &"server", "barat laut = server")
	_check(RoomAcoustics.classify_zone(Vector3(24.0, 0.0, 20.0)) == &"booth", "pos sekuriti = booth")
	_check(RoomAcoustics.classify_zone(Vector3(0.0, 0.0, -22.0)) == &"small_room", "ruang pimpinan = small_room")

	# 2. Instansiasi & efek bus
	var ra := RoomAcoustics.new()
	add_child(ra)
	await get_tree().process_frame

	var sfx_idx := AudioServer.get_bus_index(&"SFX")
	var amb_idx := AudioServer.get_bus_index(&"Ambience")
	_check(sfx_idx != -1 and amb_idx != -1, "bus SFX & Ambience terdefinisi")
	_check(AudioServer.get_bus_effect_count(sfx_idx) >= 3, "bus SFX punya Reverb + LPF + HPF")

	var sfx_rev := AudioServer.get_bus_effect(sfx_idx, 0) as AudioEffectReverb
	var sfx_lpf := AudioServer.get_bus_effect(sfx_idx, 1) as AudioEffectLowPassFilter
	var sfx_hpf := AudioServer.get_bus_effect(sfx_idx, 2) as AudioEffectHighPassFilter
	var amb_lpf := AudioServer.get_bus_effect(amb_idx, 1) as AudioEffectLowPassFilter

	# Simulasi di booth vs rotunda
	Game.state = Game.S.PLAYING
	Game.is_hidden = false
	Game.camera_open = false
	Game.power_is_out = false
	ra.current_zone = &"booth"
	for _i in 25:
		ra._update_bus_effects(0.1)
	var booth_room := sfx_rev.room_size
	var booth_wet := sfx_rev.wet

	ra.current_zone = &"rotunda"
	for _i in 25:
		ra._update_bus_effects(0.1)
	var rotunda_room := sfx_rev.room_size
	var rotunda_wet := sfx_rev.wet
	_check(rotunda_room > booth_room + 0.4, "reverb room_size rotunda (%.2f) > booth (%.2f)" % [rotunda_room, booth_room])
	_check(rotunda_wet > booth_wet + 0.2, "reverb wet rotunda (%.2f) > booth (%.2f)" % [rotunda_wet, booth_wet])

	# Simulasi redam loker
	Game.is_hidden = true
	for _i in 25:
		ra._update_bus_effects(0.1)
	_check(sfx_lpf.cutoff_hz < 1800.0, "loker meredam SFX LPF (%.0f Hz)" % sfx_lpf.cutoff_hz)
	_check(amb_lpf.cutoff_hz < 1400.0, "loker meredam Ambience LPF (%.0f Hz)" % amb_lpf.cutoff_hz)

	# Simulasi filter CCTV
	Game.is_hidden = false
	Game.camera_open = true
	for _i in 25:
		ra._update_bus_effects(0.1)
	_check(sfx_hpf.cutoff_hz > 250.0 and sfx_lpf.cutoff_hz < 6000.0, "CCTV mengaktifkan bandpass tipis (HPF=%.0f, LPF=%.0f)" % [sfx_hpf.cutoff_hz, sfx_lpf.cutoff_hz])
	Game.camera_open = false

	# 3. Verifikasi room-tone & blackout
	ra.current_zone = &"server"
	for _i in 25:
		ra._update_room_tones(0.1)
	var server_player: AudioStreamPlayer = ra.get_node("RoomTone_server")
	_check(server_player != null and server_player.playing, "room-tone server aktif saat di ruang server")
	Game.power_is_out = true
	for _i in 45:
		ra._update_room_tones(0.1)
	_check(not server_player.playing, "room-tone server berhenti saat listrik padam")
	Game.power_is_out = false

	# 4. Verifikasi Random Horror Cues suppression, pacing, & non-AI-triggering
	Game.threat = 0
	Game.phone_ringing = false
	Game.phone_in_call = false
	Game.jokowi_summoned_this_night = false
	_check(not ra.is_cue_suppressed(), "cue aktif saat kondisi normal bermain")

	Game.threat = 2
	_check(ra.is_cue_suppressed(), "cue ditahan saat dikejar (threat >= 2)")
	Game.threat = 0

	Game.phone_ringing = true
	_check(ra.is_cue_suppressed(), "cue ditahan saat telepon berdering")
	Game.phone_ringing = false

	Game.jokowi_summoned_this_night = true
	_check(ra.is_cue_suppressed(), "cue ditahan saat Jokowi muncul")
	Game.jokowi_summoned_this_night = false

	Game.hour = 0
	Game.power = 90.0
	var pace_early := ra.compute_cue_pace_multiplier()
	Game.hour = 5
	Game.power = 20.0
	var pace_late := ra.compute_cue_pace_multiplier()
	_check(pace_late > pace_early * 1.5, "pacing adaptif meningkat di malam larut & daya rendah (%.2fx vs %.2fx)" % [pace_late, pace_early])

	var noise_emitted := [false]
	Game.noise_made.connect(func(_p: Vector3, _r: float) -> void: noise_emitted[0] = true)
	var triggered_count := [0]
	ra.horror_cue_triggered.connect(func(_id: StringName, _pos: Vector3) -> void: triggered_count[0] += 1)

	for cid in RoomAcoustics.CUE_IDS:
		var played := ra.trigger_random_cue(cid)
		_check(played == cid, "cue '%s' dapat diputar tanpa error" % String(cid))
	_check(triggered_count[0] == RoomAcoustics.CUE_IDS.size(), "sinyal horror_cue_triggered terpancar untuk semua 6 cue")
	_check(not noise_emitted[0], "random horror cue TIDAK memicu Game.noise_made (AI aman)")

	# 5. Reset bus saat keluar tree
	ra.queue_free()
	ra.reset_bus_effects()
	_check(sfx_lpf.cutoff_hz >= 20000.0 and sfx_hpf.cutoff_hz <= 25.0, "reset_bus_effects() mengembalikan filter bus ke default")

	print("HASIL TEST ROOM ACOUSTICS: ", "LULUS" if _fails == 0 else ("GAGAL (%d)" % _fails))
	get_tree().quit(1 if _fails > 0 else 0)
