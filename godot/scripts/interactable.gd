extends StaticBody3D
class_name Interactable
## Objek interaktif yang tampil penuh di Godot Editor: pintu, loker, terminal CCTV, baterai, generator.
## Pintu sekuriti memiliki panel sakelar di kedua sisi kusen (layer 2) sehingga selalu mudah ditutup/dibuka.

enum Kind { DOOR, LOCKER, TERMINAL, BATTERY, GENERATOR, AMMO, EVIDENCE, EXIT_GATE }

const OPEN_LIFT := 2.65

@export_group("Interactable")
@export var kind: Kind = Kind.DOOR
@export var door_id: int = -1
@export var custom_model: PackedScene
@export var evidence_title: String = "Arsip Rahasia"
@export var burn_duration: float = 2.5

var closed := false
var cooling_down := false
var destroyed := false
var burn_progress := 0.0
var _burn_sfx: AudioStreamPlayer3D
var _burn_light: OmniLight3D
var _burn_mat: StandardMaterial3D
var _exit_light: OmniLight3D
var _exit_mat: StandardMaterial3D
var _col: CollisionShape3D
var _visual: Node3D
var _closed_vis_y := 0.0
var _tween: Tween
var _bang_tween: Tween
var _bang: AudioStreamPlayer3D
var _sfx: AudioStreamPlayer3D
var _door_click_sfx: AudioStreamPlayer3D
var _status_mat: StandardMaterial3D
var _status_light: OmniLight3D
var _door_lamp_mat: StandardMaterial3D


## Kompatibilitas bila dipanggil lewat skrip prosedural.
func setup(k: Kind, size: Vector3, material: Material, p_door_id: int = -1) -> void:
	kind = k
	door_id = p_door_id
	collision_layer = 2 if (k == Kind.BATTERY or k == Kind.DOOR or k == Kind.AMMO or k == Kind.EVIDENCE or k == Kind.EXIT_GATE) else 3
	collision_mask = 0
	var vis := Node3D.new()
	vis.name = "Visual"
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = material
	vis.add_child(mi)
	add_child(vis)
	_col = CollisionShape3D.new()
	_col.name = "Col"
	var bs := BoxShape3D.new()
	bs.size = size
	_col.shape = bs
	add_child(_col)


func _ready() -> void:
	_col = get_node_or_null("Col") as CollisionShape3D
	_visual = get_node_or_null("Visual") as Node3D

	if custom_model != null:
		if _visual:
			_visual.visible = false
		var slot := Node3D.new()
		slot.name = "CustomModel"
		slot.add_child(custom_model.instantiate())
		add_child(slot)
		_visual = slot

	collision_layer = 2 if (kind == Kind.BATTERY or kind == Kind.DOOR or kind == Kind.AMMO or kind == Kind.EVIDENCE or kind == Kind.EXIT_GATE) else 3
	collision_mask = 0

	match kind:
		Kind.DOOR:
			if not is_in_group("doors"):
				add_to_group("doors")
			_bang = AudioStreamPlayer3D.new()
			_bang.bus = &"SFX"
			_bang.stream = load("res://assets/audio/sfx/door_bang.mp3") as AudioStream
			_bang.unit_size = 12.0
			_bang.max_distance = 58.0
			add_child(_bang)
			_sfx = AudioStreamPlayer3D.new()
			_sfx.bus = &"SFX"
			_sfx.stream = load("res://assets/audio/sfx/door_slide.mp3") as AudioStream
			_sfx.unit_size = 9.0
			_sfx.max_distance = 38.0
			add_child(_sfx)
			_door_click_sfx = AudioStreamPlayer3D.new()
			_door_click_sfx.bus = &"SFX"
			if ResourceLoader.exists("res://assets/audio/clicksoundeffect.mp3"):
				_door_click_sfx.stream = load("res://assets/audio/clicksoundeffect.mp3") as AudioStream
			_door_click_sfx.volume_db = -4.0
			_door_click_sfx.unit_size = 7.5
			_door_click_sfx.max_distance = 24.0
			add_child(_door_click_sfx)
			_door_lamp_mat = StandardMaterial3D.new()
			_door_lamp_mat.emission_enabled = true
			_door_lamp_mat.emission_energy_multiplier = 1.6
			for lp in ["SwitchPanelFront/SwitchLampFront", "SwitchPanelBack/SwitchLampBack"]:
				var lm := get_node_or_null(lp) as MeshInstance3D
				if lm:
					lm.material_override = _door_lamp_mat
			if _visual:
				_closed_vis_y = _visual.position.y
				_visual.position.y = _closed_vis_y + OPEN_LIFT
			if _col:
				_col.disabled = true
			collision_layer = 2
			_refresh_door_lamp()
			if door_id >= 0:
				Game.door_states[door_id] = false
			Game.power_out.connect(force_open)
		Kind.LOCKER:
			if not is_in_group("lockers"):
				add_to_group("lockers")
			_sfx = AudioStreamPlayer3D.new()
			_sfx.bus = &"SFX"
			_sfx.stream = load("res://assets/audio/sfx/locker_creak.mp3") as AudioStream
			_sfx.unit_size = 7.0
			_sfx.max_distance = 26.0
			add_child(_sfx)
		Kind.GENERATOR:
			if not is_in_group("generators"):
				add_to_group("generators")
			_sfx = AudioStreamPlayer3D.new()
			_sfx.bus = &"SFX"
			_sfx.stream = load("res://assets/audio/sfx/generator_start.mp3") as AudioStream
			_sfx.unit_size = 15.0
			_sfx.max_distance = 72.0
			add_child(_sfx)
			var ind := get_node_or_null("Visual/StatusLamp") as MeshInstance3D
			if ind:
				_status_mat = (ind.material_override as StandardMaterial3D)
				if _status_mat:
					_status_mat = _status_mat.duplicate() as StandardMaterial3D
					ind.material_override = _status_mat
			if _status_mat == null:
				_status_mat = StandardMaterial3D.new()
				_status_mat.emission_enabled = true
				_status_mat.emission_energy_multiplier = 2.6
			_status_light = get_node_or_null("StatusLight") as OmniLight3D
			Game.generator_changed.connect(func(_cd: float, _sab: bool) -> void: _refresh_gen_visual())
			Game.power_out.connect(_refresh_gen_visual)
			Game.power_restored.connect(_refresh_gen_visual)
			Game.aftermath_progress_changed.connect(func(_d: int, _t: int, _g: bool, _e: bool) -> void: _refresh_gen_visual())
			_refresh_gen_visual()
		Kind.EVIDENCE:
			if not is_in_group("evidence_nodes"):
				add_to_group("evidence_nodes")
			_burn_sfx = AudioStreamPlayer3D.new()
			_burn_sfx.bus = &"SFX"
			_burn_sfx.stream = load("res://assets/audio/sfx/electric_spark.mp3") as AudioStream
			_burn_sfx.volume_db = -5.0
			_burn_sfx.unit_size = 10.0
			_burn_sfx.max_distance = 45.0
			add_child(_burn_sfx)
			_burn_light = OmniLight3D.new()
			_burn_light.position = Vector3(0.0, 0.35, 0.0)
			_burn_light.light_color = Color(1.0, 0.38, 0.14)
			_burn_light.light_energy = 0.75
			_burn_light.omni_range = 4.5
			_burn_light.shadow_enabled = false
			add_child(_burn_light)
			var mesh_n := get_node_or_null("Visual/Mesh") as MeshInstance3D
			if mesh_n and mesh_n.material_override is StandardMaterial3D:
				_burn_mat = (mesh_n.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
				mesh_n.material_override = _burn_mat
		Kind.EXIT_GATE:
			if not is_in_group("exit_gates"):
				add_to_group("exit_gates")
			_exit_light = OmniLight3D.new()
			_exit_light.position = Vector3(0.0, 1.35, -0.65)
			_exit_light.omni_range = 9.0
			_exit_light.shadow_enabled = false
			add_child(_exit_light)
			var mesh_g := get_node_or_null("Visual/Mesh") as MeshInstance3D
			if mesh_g and mesh_g.material_override is StandardMaterial3D:
				_exit_mat = (mesh_g.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
				mesh_g.material_override = _exit_mat
			Game.aftermath_progress_changed.connect(func(_d: int, _t: int, _g: bool, _e: bool) -> void: _refresh_exit_visual())
			_refresh_exit_visual()


func _refresh_door_lamp() -> void:
	if _door_lamp_mat == null:
		return
	var col := Color(0.95, 0.18, 0.15) if closed else Color(0.22, 0.95, 0.45)
	_door_lamp_mat.albedo_color = col
	_door_lamp_mat.emission = col


func _refresh_gen_visual() -> void:
	if kind != Kind.GENERATOR or _status_mat == null:
		return
	var col := Color(0.2, 0.95, 0.4)
	if Game.is_aftermath_night():
		if Game.aftermath_generator_active:
			col = Color(0.2, 0.95, 0.4)
		elif Game.aftermath_evidence_destroyed >= Game.AFTERMATH_EVIDENCE_TOTAL:
			col = Color(1.0, 0.72, 0.18)
		else:
			col = Color(1.0, 0.14, 0.12)
	elif Game.power_is_out or Game.generator_sabotaged:
		col = Color(1.0, 0.18, 0.12)
	elif Game.gen_cooldown > 0.0:
		col = Color(1.0, 0.72, 0.18)
	_status_mat.albedo_color = col
	_status_mat.emission = col
	if _status_light:
		_status_light.light_color = col
		_status_light.light_energy = 1.4 if (Game.power_is_out or Game.generator_sabotaged or Game.is_aftermath_night()) else 0.65


func _refresh_exit_visual() -> void:
	if kind != Kind.EXIT_GATE:
		return
	var open := Game.aftermath_exit_open
	var col := Color(0.22, 0.98, 0.42) if open else Color(0.95, 0.12, 0.10)
	if _exit_light:
		_exit_light.light_color = col
		_exit_light.light_energy = 2.4 if open else 1.1
	if _exit_mat:
		_exit_mat.emission_enabled = true
		_exit_mat.emission = col
		_exit_mat.emission_energy_multiplier = 1.6 if open else 0.55


func prompt_text() -> String:
	match kind:
		Kind.DOOR:
			if Game.is_aftermath_night():
				return "Pintu sekuriti rusak total (daya mati)"
			if cooling_down:
				return "Motor pintu terlalu panas!"
			return "Buka pintu sekuriti" if closed else "Tutup pintu sekuriti (boros daya)"
		Kind.LOCKER:
			return "Sembunyi di loker (tahan napas terbatas)"
		Kind.TERMINAL:
			if Game.is_aftermath_night():
				return "Monitor CCTV hancur pasca-insiden"
			return "Buka monitor CCTV"
		Kind.BATTERY:
			return "Ambil baterai senter"
		Kind.AMMO:
			return "Ambil kotak amunisi 9mm (+12 peluru)"
		Kind.EVIDENCE:
			if destroyed:
				return "%s (Sudah dihancurkan)" % evidence_title
			return "Tahan untuk membakar/hancurkan %s" % evidence_title
		Kind.EXIT_GATE:
			if Game.aftermath_exit_open:
				return "KABUR lewat Gerbang Lobi Garuda Selatan!"
			if Game.aftermath_evidence_destroyed >= Game.AFTERMATH_EVIDENCE_TOTAL:
				return "Gerbang terkunci — Nyalakan Generator di Ruang Server Barat Laut!"
			return "Gerbang terkunci — Hancurkan bukti (%d/%d) & nyalakan Generator NW" % [
				Game.aftermath_evidence_destroyed, Game.AFTERMATH_EVIDENCE_TOTAL]
		Kind.GENERATOR:
			if Game.is_aftermath_night():
				if Game.aftermath_generator_active:
					return "Generator aktif — menuju Gerbang Keluar Lobi Garuda!"
				if Game.aftermath_evidence_destroyed < Game.AFTERMATH_EVIDENCE_TOTAL:
					return "Hancurkan seluruh bukti dulu (%d/%d)" % [
						Game.aftermath_evidence_destroyed, Game.AFTERMATH_EVIDENCE_TOTAL]
				return "Nyalakan Generator Darurat untuk buka Gerbang Keluar (BISING!)"
			if Game.power_is_out:
				return "Nyalakan Generator Darurat (+35% daya, BISING!)"
			if Game.generator_sabotaged:
				return "Perbaiki Sekring & Isi Daya (+35%, BISING!)"
			if Game.gen_cooldown > 0.0:
				return "Generator mendingin (%ds)" % int(ceilf(Game.gen_cooldown))
			return "Pompa Generator (+35% daya, BISING!)"
	return ""


func play_creak() -> void:
	if _sfx:
		_sfx.pitch_scale = randf_range(0.88, 1.12)
		_sfx.play()


func interact(player: Player) -> void:
	match kind:
		Kind.DOOR:
			if Game.is_aftermath_night():
				Game.toast.emit("Pintu sekuriti rusak total pasca-penembakan!")
				return
			if Game.power_is_out:
				Game.toast.emit("Daya mati: nyalakan Generator di Ruang Server Barat Laut!")
				return
			set_closed(not closed)
			Game.add_noise(global_position, 12.0)
		Kind.LOCKER:
			play_creak()
			player.enter_hide(self)
		Kind.TERMINAL:
			if Game.is_aftermath_night():
				Game.toast.emit("Monitor CCTV hancur pasca-penembakan!")
				return
			Game.set_camera(true)
		Kind.BATTERY:
			Game.add_battery(45.0)
			Game.toast.emit("+ Baterai senter (+45%)")
			queue_free()
		Kind.AMMO:
			Game.add_ammo_reserve(12)
			queue_free()
		Kind.EVIDENCE:
			if destroyed:
				Game.toast.emit("Berkas ini sudah hangus.")
		Kind.EXIT_GATE:
			if Game.aftermath_exit_open:
				Game.trigger_aftermath_escape()
			elif Game.aftermath_evidence_destroyed >= Game.AFTERMATH_EVIDENCE_TOTAL:
				Game.toast.emit("Gerbang masih terkunci — nyalakan Generator di Ruang Server Barat Laut!")
			else:
				Game.toast.emit("Hancurkan seluruh bukti (%d/%d) lalu nyalakan Generator!" % [
					Game.aftermath_evidence_destroyed, Game.AFTERMATH_EVIDENCE_TOTAL])
		Kind.GENERATOR:
			Game.complete_objective(&"generator")
			if Game.use_generator(global_position):
				if _sfx:
					_sfx.pitch_scale = randf_range(0.92, 1.06)
					_sfx.play()
				_refresh_gen_visual()


func advance_burn(delta: float) -> float:
	if kind != Kind.EVIDENCE or destroyed:
		return 1.0
	burn_progress = minf(1.0, burn_progress + delta / maxf(0.5, burn_duration))
	if _burn_sfx and not _burn_sfx.playing:
		_burn_sfx.pitch_scale = randf_range(0.85, 1.15)
		_burn_sfx.play()
	if _burn_light:
		_burn_light.light_color = Color(1.0, 0.45, 0.12)
		_burn_light.light_energy = lerpf(0.9, 3.6, burn_progress)
	if _burn_mat:
		_burn_mat.emission_enabled = true
		_burn_mat.emission = Color(1.0, 0.35, 0.08)
		_burn_mat.emission_energy_multiplier = lerpf(0.5, 3.2, burn_progress)
	if burn_progress >= 1.0:
		destroyed = true
		if _burn_light:
			_burn_light.light_energy = 0.25
			_burn_light.light_color = Color(0.5, 0.08, 0.05)
		if _burn_mat:
			_burn_mat.albedo_color = Color(0.08, 0.07, 0.07)
			_burn_mat.emission_energy_multiplier = 0.08
		Game.register_evidence_destroyed(evidence_title, global_position)
	return burn_progress


func decay_burn(delta: float) -> void:
	if kind != Kind.EVIDENCE or destroyed or burn_progress <= 0.0:
		return
	burn_progress = maxf(0.0, burn_progress - delta * 0.45)
	if _burn_light:
		_burn_light.light_energy = lerpf(0.75, 2.2, burn_progress)
	if _burn_mat:
		_burn_mat.emission_energy_multiplier = lerpf(0.45, 2.2, burn_progress)


func set_closed(c: bool) -> void:
	if c == closed or kind != Kind.DOOR or (c and cooling_down):
		return
	closed = c
	collision_layer = 3 if c else 2
	Game.change_doors(1 if c else -1, door_id, c)
	_refresh_door_lamp()
	if _col:
		_col.set_deferred("disabled", not c)
	if _door_click_sfx and _door_click_sfx.stream != null and is_inside_tree():
		_door_click_sfx.pitch_scale = 0.96 if c else 1.05
		_door_click_sfx.play()
	if _sfx and is_inside_tree():
		_sfx.pitch_scale = 0.85 if c else 1.1
		_sfx.play()
	if _visual:
		if _tween:
			_tween.kill()
		_tween = create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_tween.tween_property(_visual, "position:y", _closed_vis_y if c else _closed_vis_y + OPEN_LIFT, 0.32)


func force_open() -> void:
	if closed:
		set_closed(false)


## Dipanggil musuh saat menggedor pintu tertutup.
func bang() -> void:
	if _bang:
		_bang.pitch_scale = randf_range(0.65, 0.92)
		_bang.play()
	Game.add_trauma(0.22)
	if _visual == null:
		return
	if _bang_tween:
		_bang_tween.kill()
	_visual.position.z = 0.0
	_bang_tween = create_tween()
	_bang_tween.tween_property(_visual, "position:z", 0.055, 0.035)
	_bang_tween.tween_property(_visual, "position:z", -0.055, 0.035)
	_bang_tween.tween_property(_visual, "position:z", 0.0, 0.04)
