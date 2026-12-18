extends Node
## Headless test untuk paket Diegetic UI (#1):
##   godot --headless --path godot res://tests/test_diegetic_ui.tscn

var fails := 0

func check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		print("  FAIL ", msg)
		push_error("FAIL: " + msg)
		fails += 1

func _ready() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child.call_deferred(main)
	_run.call_deferred(main)

func frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame

func _run(main: Node) -> void:
	var game: Node = get_tree().root.get_node("Game")
	await frames(4)

	main.start_night(1)
	await frames(10)

	var w: World = main.world as World
	var p: Player = w.player
	check(w != null and p != null, "World & Player aktif")

	print("== 1. Pager / HT 3D Diegetik")
	check(p.pager != null, "PagerViewmodel terpasang di Camera3D")
	check(p.pager.find_child("Pager_Body", true, false) != null, "Model Blender Pager_Body ter-load")
	check(p.pager.find_child("LCD_DisplayQuad", true, false) != null, "Quad layar LCD SubViewport terpasang")
	Input.action_press(&"pager_check")
	await frames(6)
	check(p.pager.visible and p.pager.raised, "Pager 3D terangkat saat menahan [Tab]/[T]")

	var seen := {"beep": false, "noise": false, "transcript": ""}
	var on_beep := func(urg: bool) -> void:
		if urg:
			seen["beep"] = true
	var on_noise := func(_pos: Vector3, rad: float) -> void:
		if rad >= 10.0:
			seen["noise"] = true
	game.pager_beeped.connect(on_beep)
	game.noise_made.connect(on_noise)

	game.objective_active = true
	game.objective_failed_flag = false
	game.objective_kind = &"cctv"
	game.objective_title = "Cek Tablet CCTV [C]"
	game.objective_timer = 7.5
	await frames(5)
	check(seen["beep"], "Pager berbunyi bip kritis saat timer objektif < 10 detik")
	check(seen["noise"], "Bip kritis Pager memicu add_noise() ke Wowok")
	check(p.trauma > 0.0, "Bip Pager memberi micro-trauma Game Feel")
	Input.action_release(&"pager_check")
	await frames(2)
	game.pager_beeped.disconnect(on_beep)
	game.noise_made.disconnect(on_noise)

	print("== 2. Telepon Pos Sekuriti (Briefing & Objektif Mendadak)")
	check(w.desk_phone != null, "DeskPhone terpasang di PosSekuritiTenggara")
	check(w.desk_phone.find_child("Phone_Handset", true, false) != null, "Model Blender Phone_Handset ter-load")
	check(w.desk_phone.find_child("Phone_LED", true, false) != null, "Model Blender Phone_LED ter-load")

	# Simulasikan objektif telepon mendadak
	game.objective_active = true
	game.objective_failed_flag = false
	game.objective_kind = &"phone"
	game.objective_title = "Angkat Telepon Pos [E]"
	game.objective_timer = 32.0
	game.phone_ringing = true
	game.phone_is_objective = true
	game.phone_objective_started.emit(32.0)
	await frames(3)
	check(game.phone_ringing and game.phone_is_objective, "Telepon berdering sebagai objektif wajib")

	var on_tr := func(t: String) -> void: seen["transcript"] = t
	game.phone_transcript_changed.connect(on_tr)
	w.desk_phone.interact(p)
	await frames(4)
	check(not game.phone_ringing and game.phone_in_call, "Mengangkat telepon menghentikan dering & masuk panggilan")
	check(not game.objective_active, "Objektif telepon selesai saat diangkat")
	check(not String(seen["transcript"]).is_empty(), "Transkrip panggilan tampil di HUD bodycam")

	w.desk_phone.interact(p)
	await frames(3)
	check(not game.phone_in_call, "Tekan [E] lagi menutup/mute telepon")
	check(String(seen["transcript"]).is_empty(), "Transkrip hilang setelah telepon ditutup")
	game.phone_transcript_changed.disconnect(on_tr)

	print("== 3. Lampu Darurat & Sirine PA Sabotase + Reduce Flashing")
	check(w._beacons.size() >= 6, "Prop 3D Suar+PA terpasang di koridor (%d unit)" % w._beacons.size())
	game.sabotage_generator()
	await frames(6)
	var any_em_vis := false
	for e in w._emergency:
		if is_instance_valid(e) and e.visible:
			any_em_vis = true
			break
	check(any_em_vis, "Lampu darurat merah menyala saat generator disabotase")
	var dome_em: float = (w._beacons[0].dome_mat as StandardMaterial3D).emission_energy_multiplier
	check(dome_em > 0.5, "Kubah suar darurat 3D menyala merah saat sabotase")

	game.set_reduce_flashing(true)
	await frames(2)
	var rot_before: float = (w._beacons[0].reflector as Node3D).rotation.y
	await frames(4)
	var rot_after: float = (w._beacons[0].reflector as Node3D).rotation.y
	check(is_equal_approx(rot_before, rot_after), "Opsi Kurangi Kedipan menghentikan putaran strobo suar")
	game.set_reduce_flashing(false)

	game.use_generator(Vector3.ZERO)
	await frames(4)
	check(not game.generator_sabotaged, "Perbaikan generator membersihkan status sabotase")
	var dome_em_off: float = (w._beacons[0].dome_mat as StandardMaterial3D).emission_energy_multiplier
	check(dome_em_off <= 0.01, "Suar darurat kembali mati setelah generator diperbaiki")

	print("== 4. Arah Objek 3D CCTV & Flashlight Kamera [F]")
	var cc := w.get_node_or_null("CCTVCameras")
	var mounts := w.get_node_or_null("CCTVWallMounts")
	check(cc != null and mounts != null, "Node CCTVCameras & CCTVWallMounts ditemukan")
	var all_aligned := true
	for ch in cc.get_children():
		if ch is Node3D:
			var cn := ch as Node3D
			var mn := mounts.get_node_or_null("Mount_" + String(cn.name)) as Node3D
			if mn == null:
				all_aligned = false
				break
			var dot_fwd := (-cn.global_transform.basis.z.normalized()).dot(-mn.global_transform.basis.z.normalized())
			if dot_fwd < 0.999 or cn.position.distance_to(mn.position) > 0.01:
				all_aligned = false
				break
	check(all_aligned, "Semua 8 objek 3D CCTV sejajar posisi & arah dengan Camera3D")

	var cctv_node: CCTV = main.cctv as CCTV
	game.set_camera(true)
	await frames(3)
	var base_usage: int = game.usage
	Input.action_press(&"flashlight")
	await frames(4)
	check(game.cctv_flash_on and cctv_node._flash_light.visible, "Menahan [F] di CCTV menyalakan SpotLight3D kamera")
	check(game.usage == base_usage + 1, "Flashlight CCTV menambah +1 beban daya gedung")
	Input.action_release(&"flashlight")
	await frames(4)
	check(not game.cctv_flash_on and not cctv_node._flash_light.visible, "Melepas [F] mematikan Flashlight CCTV")
	check(game.usage == base_usage, "Beban daya kembali normal saat [F] dilepas")
	game.set_camera(false)

	print("== Ringkasan Diegetic UI Test: %d gagal" % fails)
	get_tree().quit(0 if fails == 0 else 1)
