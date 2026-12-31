extends Node3D
class_name World
## Dunia 3D Gedung Sidang Paripurna (~70m x 60m) — Edisi Shader High-End & AStarGrid2D Presisi:
## Dilengkapi pemindaian fisika otomatis ke AStarGrid2D (0.5m) dengan penghindaran meja/kursi/pilar,
## bobot pintu sekuriti dinamis (agar Wowok memutar lewat pintu terbuka), dan penghalusan jalur string-pulling.

@export_group("Standalone F6 Editor Test")
@export_range(1, 6, 1) var standalone_test_night: int = 1
@export var standalone_infinite_power: bool = false
@export var standalone_god_mode: bool = false
@export var standalone_freeze_enemy: bool = false

@export_group("Night 6 Environment")
@export var n6_fog_color: Color = Color(0.34, 0.045, 0.040, 1.0)
@export var n6_fog_density: float = 0.085
@export var n6_ambient_color: Color = Color(0.32, 0.045, 0.042, 1.0)
@export var n6_ambient_energy: float = 0.42
@export var n6_volumetric_fog_density: float = 0.048

const PropShaderUtil := preload("res://scripts/prop_shader_util.gd")
const JOKOWI_SCENE := preload("res://scenes/jokowi.tscn")
const AFTERMATH_ENTITY_SCENE := preload("res://scenes/aftermath_entity.tscn")
const DESK_PHONE_SCENE := preload("res://scenes/props/desk_phone.tscn")
const BEACON_PA_MODEL := preload("res://assets/models/emergency_beacon_pa.glb")
const GRID_CELL := 0.5
const GRID_MIN := Vector2(-35.5, -30.5)
const GRID_SIZE := Vector2i(142, 122) # mencakup X[-35.5..+35.5], Z[-30.5..+30.5]

var managed_by_main := false
var player: Player
var enemy: Enemy
var siege: OfficeSiege
var jokowi: Node3D
var aftermath_entity: Node3D
var desk_phone: DeskPhone
var room_acoustics: RoomAcoustics
var nav := AStar3D.new()
var nav_grid := AStarGrid2D.new()
var nav_grid_ready := false
var patrol_ids := PackedInt32Array()
var generator_nav_id: int = -1
var cams: Array[Dictionary] = []

var _door_cells: Dictionary = {} # door_id -> Array[Vector2i]
var _lights: Array[Dictionary] = []
var _emergency: Array[Light3D] = []
var _beacons: Array[Dictionary] = []
var _shafts: Array[Node3D] = []
var _we: WorldEnvironment
var _light_time := 0.0
var _emergency_bases: Array[float] = []
var _ballast_sfx: AudioStreamPlayer3D
var _ballast_sfx_cd := 0.0
var _pa_siren_sfx: AudioStreamPlayer3D
var _pa_siren_cd := 0.0
var _was_sabotaged := false
var _shadow_t := 0.0
var _max_shadow_lights := 5
var _is_compat := false
var _built := false
var _standalone_mode := false
var _standalone_hud: HUD
var _standalone_cctv: CCTV
var _standalone_fx: CanvasLayer
var _standalone_fx_mat: ShaderMaterial


func _ready() -> void:
	var method := RenderingServer.get_current_rendering_method()
	_is_compat = method == "gl_compatibility" or method == "mobile" or OS.has_feature("web")
	_collect_scene_nodes()
	_apply_prop_grime_shaders()
	_apply_graphics_preset(Game.graphics_preset)
	Game.graphics_changed.connect(_apply_graphics_preset)
	Game.door_state_changed.connect(_on_door_grid_weight)
	_bake_nav_grid_deferred.call_deferred()

	if not managed_by_main and get_tree().current_scene == self:
		_standalone_mode = true
		Game.debug_infinite_power = standalone_infinite_power
		Game.debug_god_mode = standalone_god_mode
		build(standalone_test_night)
		if enemy and standalone_freeze_enemy:
			enemy.freeze_ai = true
		_spawn_standalone_bodycam_fx()
		var cctv_packed := load("res://scenes/cctv.tscn") as PackedScene
		_standalone_cctv = cctv_packed.instantiate() as CCTV
		_standalone_cctv.bind(self)
		add_child(_standalone_cctv)
		var hud_packed := load("res://scenes/hud.tscn") as PackedScene
		_standalone_hud = hud_packed.instantiate() as HUD
		add_child(_standalone_hud)
		Game.start_night(standalone_test_night)
		_standalone_hud.bind(player)
		Game.camera_toggled.connect(func(o: bool) -> void:
			if _standalone_fx:
				_standalone_fx.visible = not o
			_update_standalone_mouse())
		Game.threat_changed.connect(func(lv: int) -> void:
			if _standalone_fx_mat:
				_standalone_fx_mat.set_shader_parameter("intensity", float(lv) * 0.5))
		Game.cam_lens_updated.connect(func(z: float, fb: float) -> void:
			if _standalone_fx_mat:
				_standalone_fx_mat.set_shader_parameter("zoom_amount", z)
				_standalone_fx_mat.set_shader_parameter("focus_blur", fb))
		_update_standalone_mouse()


func _bake_nav_grid_deferred() -> void:
	if not is_inside_tree():
		return
	await get_tree().physics_frame
	if not is_inside_tree():
		return
	bake_nav_grid()


## Pemindaian fisika 3D -> AStarGrid2D resolusi 0.5m agar meja, kursi, rak, & pilar terhindar otomatis!
func bake_nav_grid() -> void:
	nav_grid.region = Rect2i(Vector2i.ZERO, GRID_SIZE)
	nav_grid.cell_size = Vector2(GRID_CELL, GRID_CELL)
	nav_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	nav_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	nav_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	nav_grid.update()

	var space := get_world_3d().direct_space_state
	var box := BoxShape3D.new()
	# Lebar 0.84m (radius agen 0.40m + margin aman), tinggi y=0.44..1.66m (di atas ramp podium 0.34m, mengenai meja 0.84m!)
	box.size = Vector3(0.84, 1.22, 0.84)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = box
	q.collision_mask = 1
	var excl: Array[RID] = []
	if player:
		excl.append(player.get_rid())
	if enemy:
		excl.append(enemy.get_rid())
	# Abaikan pintu sekuriti saat memanggang peta dasar (pintu diatur dinamis lewat weight_scale!)
	for dn in get_tree().get_nodes_in_group("doors"):
		if dn is CollisionObject3D:
			excl.append((dn as CollisionObject3D).get_rid())
	q.exclude = excl

	for gx in GRID_SIZE.x:
		var wx := GRID_MIN.x + (float(gx) + 0.5) * GRID_CELL
		for gz in GRID_SIZE.y:
			var wz := GRID_MIN.y + (float(gz) + 0.5) * GRID_CELL
			# Tandai luar siluet stepped gedung Paripurna sebagai solid
			var outside := false
			if absf(wx) > 34.6 or absf(wz) > 29.6:
				outside = true
			elif absf(wx) > 13.7 and absf(wz) > 24.6:
				outside = true
			if outside:
				nav_grid.set_point_solid(Vector2i(gx, gz), true)
				continue
			q.transform = Transform3D(Basis.IDENTITY, Vector3(wx, 1.05, wz))
			if not space.intersect_shape(q, 1).is_empty():
				nav_grid.set_point_solid(Vector2i(gx, gz), true)

	# Petakan sel di bawah tiap pintu sekuriti agar menutup 1 pintu membuat Wowok memutar lewat pintu terbuka!
	_door_cells.clear()
	for dn in get_tree().get_nodes_in_group("doors"):
		if dn is Interactable:
			var d := dn as Interactable
			var cells: Array[Vector2i] = []
			var c_center := world_to_grid(d.global_position)
			for ox in range(-3, 4):
				for oz in range(-3, 4):
					var cell := c_center + Vector2i(ox, oz)
					if nav_grid.is_in_boundsv(cell) and not nav_grid.is_point_solid(cell):
						var wp := grid_to_world(cell)
						var local := d.global_transform.affine_inverse() * wp
						if absf(local.x) <= 1.25 and absf(local.z) <= 0.75:
							cells.append(cell)
			_door_cells[d.door_id] = cells
			_on_door_grid_weight(d.door_id, d.closed)

	nav_grid_ready = true


func _on_door_grid_weight(door_id: int, is_closed: bool) -> void:
	if not _door_cells.has(door_id):
		return
	var w_scale := 90.0 if is_closed else 1.0
	for cell: Vector2i in _door_cells[door_id]:
		if nav_grid.is_in_boundsv(cell) and not nav_grid.is_point_solid(cell):
			nav_grid.set_point_weight_scale(cell, w_scale)


func world_to_grid(pos: Vector3) -> Vector2i:
	var gx := clampi(int(floorf((pos.x - GRID_MIN.x) / GRID_CELL)), 0, GRID_SIZE.x - 1)
	var gz := clampi(int(floorf((pos.z - GRID_MIN.y) / GRID_CELL)), 0, GRID_SIZE.y - 1)
	return Vector2i(gx, gz)


func grid_to_world(cell: Vector2i) -> Vector3:
	return Vector3(
		GRID_MIN.x + (float(cell.x) + 0.5) * GRID_CELL,
		0.0,
		GRID_MIN.y + (float(cell.y) + 0.5) * GRID_CELL
	)


func _nearest_walkable_cell(start_cell: Vector2i) -> Vector2i:
	if nav_grid.is_in_boundsv(start_cell) and not nav_grid.is_point_solid(start_cell):
		return start_cell
	for r in range(1, 9):
		var best := start_cell
		var best_d2 := 1e9
		for dx in range(-r, r + 1):
			for dz in range(-r, r + 1):
				if maxi(absi(dx), absi(dz)) != r:
					continue
				var c := start_cell + Vector2i(dx, dz)
				if nav_grid.is_in_boundsv(c) and not nav_grid.is_point_solid(c):
					var d2 := float(dx * dx + dz * dz)
					if d2 < best_d2:
						best_d2 = d2
						best = c
		if best_d2 < 1e8:
			return best
	return start_cell


## Uji apakah koridor selebar bahu agen (y=0.55m, bebas meja/kursi/tembok) bersih untuk jalan lurus.
func has_clear_walk_corridor(from_pos: Vector3, to_pos: Vector3, half_width: float = 0.38) -> bool:
	var diff := Vector3(to_pos.x - from_pos.x, 0.0, to_pos.z - from_pos.z)
	var dist := diff.length()
	if dist < 0.08:
		return true
	var dir := diff / dist
	var side := Vector3(-dir.z, 0.0, dir.x) * half_width
	var space := get_world_3d().direct_space_state
	var excl: Array[RID] = []
	if player:
		excl.append(player.get_rid())
	if enemy:
		excl.append(enemy.get_rid())
	for offs: Vector3 in [Vector3.ZERO, side, -side]:
		var a: Vector3 = Vector3(from_pos.x, 0.56, from_pos.z) + offs
		var b: Vector3 = Vector3(to_pos.x, 0.56, to_pos.z) + offs
		var q := PhysicsRayQueryParameters3D.create(a, b, 1, excl)
		if not space.intersect_ray(q).is_empty():
			return false
	return true


## Menghasilkan jalur halus bebas meja/kursi/tembok dengan string-pulling pada AStarGrid2D!
func find_smooth_path(from_pos: Vector3, to_pos: Vector3) -> PackedVector3Array:
	if not nav_grid_ready:
		if nav.get_point_count() == 0:
			return PackedVector3Array([to_pos])
		var a := nav.get_closest_point(from_pos)
		var b := nav.get_closest_point(to_pos)
		return nav.get_point_path(a, b)

	var c_from := _nearest_walkable_cell(world_to_grid(from_pos))
	var c_to := _nearest_walkable_cell(world_to_grid(to_pos))
	var id_path := nav_grid.get_id_path(c_from, c_to, true)
	if id_path.is_empty():
		return PackedVector3Array([to_pos])

	var raw := PackedVector3Array()
	raw.resize(id_path.size())
	for i in id_path.size():
		raw[i] = grid_to_world(id_path[i])

	# String-pulling: lompati titik grid perantara selama koridor bahu lurus bebas hambatan & tanpa melewati pintu tertutup!
	var smooth := PackedVector3Array()
	var anchor := 0
	smooth.append(raw[0])
	while anchor < raw.size() - 1:
		var furthest := anchor + 1
		var max_look := mini(raw.size() - 1, anchor + 18)
		for probe in range(max_look, anchor + 1, -1):
			# Jangan melompati sel berpintu tertutup (weight > 1.5)
			var crosses_weighted := false
			for mid in range(anchor + 1, probe + 1):
				if nav_grid.get_point_weight_scale(id_path[mid]) > 1.5:
					crosses_weighted = true
					break
			if not crosses_weighted and has_clear_walk_corridor(raw[anchor], raw[probe], 0.40):
				furthest = probe
				break
		smooth.append(raw[furthest])
		anchor = furthest
	return smooth


func _spawn_standalone_bodycam_fx() -> void:
	_standalone_fx = CanvasLayer.new()
	_standalone_fx.layer = 5
	var rect := ColorRect.new()
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_standalone_fx_mat = ShaderMaterial.new()
	_standalone_fx_mat.shader = load("res://shaders/bodycam_post.gdshader") as Shader
	rect.material = _standalone_fx_mat
	_standalone_fx.add_child(rect)
	add_child(_standalone_fx)


func _update_standalone_mouse() -> void:
	if not _standalone_mode:
		return
	var cap := Game.state == Game.S.PLAYING and not Game.camera_open
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if cap else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if not _standalone_mode:
		return
	if event.is_action_pressed(&"pause") and not Game.camera_open:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			Game.toast.emit("Kursor dilepas (tekan Esc lagi untuk mengunci mouse)")
		else:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()


func _collect_scene_nodes() -> void:
	player = get_node_or_null("Player") as Player
	enemy = get_node_or_null("Enemy") as Enemy

	# Pastikan plafon Utara & Selatan selalu penuh (71m x 19m, tanpa offset liar)
	for ceil_name in ["Architecture/Ceilings/Ceil_North/Mesh", "Architecture/Ceilings/Ceil_South/Mesh"]:
		var cm := get_node_or_null(ceil_name) as MeshInstance3D
		if cm:
			cm.position = Vector3.ZERO
			if cm.mesh is BoxMesh:
				(cm.mesh as BoxMesh).size = Vector3(71.0, 0.2, 19.0)

	_we = get_node_or_null("WorldEnvironment") as WorldEnvironment
	if _we and _we.environment:
		_we.environment = _we.environment.duplicate() as Environment
		if _is_compat:
			_we.environment.background_color = Color(0.008, 0.012, 0.02)
			_we.environment.ambient_light_color = Color(0.11, 0.135, 0.18)
			_we.environment.ambient_light_energy = 0.22
			_we.environment.glow_enabled = false
			_we.environment.ssao_enabled = false
			_we.environment.fog_density = 0.010
			_we.environment.volumetric_fog_enabled = false

	_lights.clear()
	var rl := get_node_or_null("Lighting/RoomLights")
	if rl:
		var l_idx := 0
		for ch in rl.get_children():
			if ch is Light3D:
				var l := ch as Light3D
				if _is_compat:
					l.light_energy *= 1.18
				l.shadow_enabled = false
				var fix_mat: StandardMaterial3D = null
				var fix_base_em := 1.0
				var fix_node := rl.get_node_or_null(String(l.name) + "_Fixture") as MeshInstance3D
				if fix_node and fix_node.material_override is StandardMaterial3D:
					fix_mat = (fix_node.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
					fix_node.material_override = fix_mat
					fix_base_em = fix_mat.emission_energy_multiplier
				var is_cool := l.light_color.b > l.light_color.r
				_lights.append({
					"node": l,
					"base": l.light_energy,
					"color": l.light_color,
					"flicker": bool(l.get_meta("flicker", false)),
					"is_cool": is_cool,
					"phase": float(l_idx) * 2.17 + randf() * 3.14,
					"hum_rate": (19.0 + float(l_idx % 5) * 3.7) if is_cool else (2.1 + float(l_idx % 4) * 0.45),
					"dip_timer": randf_range(0.6, 4.5),
					"dip_rem": 0.0,
					"dip_level": 1.0,
					"fixture_mat": fix_mat,
					"fixture_base_em": fix_base_em,
					"shaft_mat": null,
				})
				l_idx += 1

	_shafts.clear()
	var ls := get_node_or_null("Lighting/LightShafts")
	if ls:
		for ch in ls.get_children():
			if ch is Node3D:
				var sn := ch as Node3D
				_shafts.append(sn)
				# Pasangkan tiap LightShaft dengan RoomLight terdekat agar berkedip & redup sinkron!
				if sn is MeshInstance3D:
					var smi := sn as MeshInstance3D
					if smi.material_override is ShaderMaterial:
						var dup_sm := (smi.material_override as ShaderMaterial).duplicate() as ShaderMaterial
						smi.material_override = dup_sm
						var best_d := 2.6
						var best_idx := -1
						for li in _lights.size():
							var ln: Light3D = _lights[li].node
							var dx := sn.position.x - ln.position.x
							var dz := sn.position.z - ln.position.z
							var d := sqrt(dx * dx + dz * dz)
							if d < best_d:
								best_d = d
								best_idx = li
						if best_idx >= 0:
							_lights[best_idx].shaft_mat = dup_sm

	if _ballast_sfx == null:
		_ballast_sfx = AudioStreamPlayer3D.new()
		_ballast_sfx.bus = &"SFX"
		_ballast_sfx.stream = load("res://assets/audio/sfx/electric_spark.mp3") as AudioStream
		_ballast_sfx.volume_db = -14.0
		_ballast_sfx.unit_size = 5.5
		_ballast_sfx.max_distance = 16.0
		add_child(_ballast_sfx)

	_emergency.clear()
	_emergency_bases.clear()
	_beacons.clear()
	var el := get_node_or_null("Lighting/EmergencyLights")
	if el:
		var beacon_root := get_node_or_null("Lighting/EmergencyBeacons")
		if beacon_root == null:
			beacon_root = Node3D.new()
			beacon_root.name = "EmergencyBeacons"
			var lighting_parent := get_node_or_null("Lighting")
			if lighting_parent:
				lighting_parent.add_child(beacon_root)
			else:
				add_child(beacon_root)
		for ch in el.get_children():
			if ch is Light3D:
				var em_l := ch as Light3D
				_emergency.append(em_l)
				_emergency_bases.append(maxf(em_l.light_energy, 1.4))
				# Pasang prop 3D suar darurat + corong PA di plafon tepat di atas lampu darurat koridor
				if em_l.position.y < 5.0 and beacon_root.get_node_or_null("Beacon_" + em_l.name) == null:
					var b_inst := BEACON_PA_MODEL.instantiate() as Node3D
					b_inst.name = "Beacon_" + em_l.name
					b_inst.position = em_l.position + Vector3(0.0, 0.56, 0.0)
					# Arahkan corong PA menghadap ke tengah gedung / koridor
					var to_center := Vector3(-em_l.position.x, 0.0, -em_l.position.z)
					if to_center.length_squared() > 0.5:
						b_inst.rotation.y = atan2(to_center.x, to_center.z)
					beacon_root.add_child(b_inst)
					var dome_m := b_inst.find_child("Beacon_Dome", true, false) as MeshInstance3D
					var ref_n := b_inst.find_child("Beacon_Reflector", true, false) as Node3D
					var dome_mat: StandardMaterial3D = null
					if dome_m:
						dome_mat = StandardMaterial3D.new()
						dome_mat.albedo_color = Color(0.55, 0.05, 0.04, 0.78)
						dome_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
						dome_mat.roughness = 0.16
						dome_mat.emission_enabled = true
						dome_mat.emission = Color(1.0, 0.09, 0.05)
						dome_mat.emission_energy_multiplier = 0.0
						dome_m.material_override = dome_mat
						dome_m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					_beacons.append({
						"node": b_inst,
						"reflector": ref_n,
						"dome_mat": dome_mat,
					})

	if _pa_siren_sfx == null:
		_pa_siren_sfx = AudioStreamPlayer3D.new()
		_pa_siren_sfx.bus = &"SFX"
		_pa_siren_sfx.stream = load("res://assets/audio/sfx/pa_siren.mp3") as AudioStream
		_pa_siren_sfx.volume_db = -5.5
		_pa_siren_sfx.unit_size = 18.0
		_pa_siren_sfx.max_distance = 62.0
		add_child(_pa_siren_sfx)

	# Pasang Telepon Pos Sekuriti 1991 di atas meja kanan Pos Sekuriti Tenggara + Kalender Nov 1991 & Memo Arsip
	var pos_room := get_node_or_null("Rooms/PosSekuritiTenggara")
	var pos_layer := get_node_or_null("Pos1991Props")
	if pos_layer:
		desk_phone = pos_layer.get_node_or_null("DeskPhone") as DeskPhone
	if desk_phone == null:
		if pos_room and pos_room.get_node_or_null("DeskPhone") == null:
			desk_phone = DESK_PHONE_SCENE.instantiate() as DeskPhone
			desk_phone.name = "DeskPhone"
			desk_phone.position = Vector3(26.95, 0.85, 22.55)
			desk_phone.rotation.y = PI # menghadap -Z ke arah pemain di meja pos
			pos_room.add_child(desk_phone)
		elif pos_room:
			desk_phone = pos_room.get_node_or_null("DeskPhone") as DeskPhone
	if pos_room and pos_layer == null:
		_spawn_pos_1991_props(pos_room)

	_disable_glass_shadows(self)

	nav.clear()
	patrol_ids.clear()
	generator_nav_id = -1
	var nw := get_node_or_null("NavWaypoints")
	if nw:
		var pending_edges: Array[Vector2i] = []
		for ch in nw.get_children():
			if ch is Node3D:
				var m := ch as Node3D
				var wid := (m as NavWaypoint).wp_id if m is NavWaypoint and (m as NavWaypoint).wp_id >= 0 else int(m.get_meta("wp_id", -1))
				if wid < 0:
					continue
				nav.add_point(wid, m.position)
				var is_pat := (m as NavWaypoint).is_patrol if m is NavWaypoint else bool(m.get_meta("is_patrol", false))
				var is_gen := (m as NavWaypoint).is_generator if m is NavWaypoint else bool(m.get_meta("is_generator", false))
				if is_pat:
					patrol_ids.append(wid)
				if is_gen:
					generator_nav_id = wid
				var conns: PackedInt32Array = (m as NavWaypoint).connect_to if (m is NavWaypoint and not (m as NavWaypoint).connect_to.is_empty()) else m.get_meta("connect_to", PackedInt32Array())
				for target_id in conns:
					pending_edges.append(Vector2i(wid, target_id))
		for edge in pending_edges:
			if nav.has_point(edge.x) and nav.has_point(edge.y) and not nav.are_points_connected(edge.x, edge.y):
				nav.connect_points(edge.x, edge.y)

	cams.clear()
	var cc := get_node_or_null("CCTVCameras")
	var mounts := get_node_or_null("CCTVWallMounts")
	if cc:
		for ch in cc.get_children():
			if ch is Node3D:
				var cnode := ch as Node3D
				var basis_ortho := cnode.transform.basis.orthonormalized()
				if mounts:
					var mnode := mounts.get_node_or_null("Mount_" + String(cnode.name)) as Node3D
					if mnode:
						mnode.transform = Transform3D(basis_ortho, cnode.position)
				var fwd := -cnode.global_transform.basis.z.normalized()
				var cp := cnode as CCTVCameraPoint
				cams.append({
					"name": cp.cam_title if cp != null else String(cnode.get_meta("cam_title", cnode.name)),
					"short": cp.cam_short if cp != null else String(cnode.get_meta("cam_short", "CAM")),
					"pos": cnode.position,
					"look": cnode.position + fwd * 8.0,
					"room_center": cp.room_center if cp != null else Vector3(cnode.get_meta("room_center", Vector3.ZERO)),
					"half_extents": cp.room_half_extents if cp != null else Vector2(cnode.get_meta("room_half_extents", Vector2(10.0, 10.0))),
					"is_ring": cp.is_ring if cp != null else bool(cnode.get_meta("is_ring", false)),
				})


func _disable_glass_shadows(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var is_glass := mi.name.to_lower().contains("glass")
		if not is_glass and mi.material_override is BaseMaterial3D:
			is_glass = (mi.material_override as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
		if not is_glass and mi.mesh != null and mi.mesh.get_surface_count() > 0:
			var all_trans := true
			for s in mi.mesh.get_surface_count():
				var m := mi.get_active_material(s)
				if not (m is BaseMaterial3D and (m as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED):
					all_trans = false
					break
			is_glass = all_trans
		if is_glass:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for ch in node.get_children():
		_disable_glass_shadows(ch)


func _apply_prop_grime_shaders() -> void:
	var prop_opts := {
		"grime_strength": 0.44,
		"dust_strength": 0.28,
		"grime_scale": 2.1,
		"floor_ao_strength": 0.52,
		"desaturate_amount": 0.16,
	}
	for group_name in ["Rooms", "Doors", "Lockers", "Interactables", "CCTVWallMounts"]:
		var container := get_node_or_null(group_name)
		if container != null:
			PropShaderUtil.apply_to_subtree(container, prop_opts)


func _apply_graphics_preset(preset: int) -> void:
	var is_n6 := Game.is_aftermath_night()
	match preset:
		Game.Gfx.LOW:
			_max_shadow_lights = 0 if _is_compat else 3
			if _we and _we.environment and not _is_compat:
				_we.environment.ssao_enabled = false
				_we.environment.glow_enabled = is_n6
				_we.environment.volumetric_fog_enabled = false
		Game.Gfx.BALANCED:
			_max_shadow_lights = 0 if _is_compat else 6
			if _we and _we.environment and not _is_compat:
				_we.environment.ssao_enabled = false
				_we.environment.glow_enabled = true
				_we.environment.volumetric_fog_enabled = is_n6
		_:
			_max_shadow_lights = 0 if _is_compat else 10
			if _we and _we.environment and not _is_compat:
				_we.environment.ssao_enabled = true
				_we.environment.glow_enabled = true
				_we.environment.volumetric_fog_enabled = is_n6
	if player and player.light:
		player.light.shadow_enabled = (not _is_compat) and (preset >= Game.Gfx.BALANCED)
	_update_nearest_shadows()


func _update_nearest_shadows() -> void:
	if _is_compat or _lights.is_empty():
		return
	var ref_pos := Vector3.ZERO
	var vcam := get_viewport().get_camera_3d() if get_viewport() else null
	if vcam and vcam.is_inside_tree():
		ref_pos = vcam.global_position
	elif player and player.is_inside_tree():
		ref_pos = player.global_position

	var pairs: Array[Vector2] = []
	for i in _lights.size():
		var ln: Light3D = _lights[i].node
		if is_instance_valid(ln):
			var d2 := ref_pos.distance_squared_to(ln.global_position)
			pairs.append(Vector2(d2, float(i)))
	pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)

	for rank in pairs.size():
		var idx := int(pairs[rank].y)
		var ln: Light3D = _lights[idx].node
		var want_shadow := (rank < _max_shadow_lights) and (pairs[rank].x <= 625.0) and not Game.power_is_out
		if ln.shadow_enabled != want_shadow:
			ln.shadow_enabled = want_shadow


func build(night: int) -> void:
	if nav.get_point_count() == 0:
		_collect_scene_nodes()

	var is_n6 := Game.is_aftermath_night(night)
	var nc := Game.get_night_config(night)
	var night_tint := nc.light_tint if nc != null else (Color(0.95, 0.16, 0.14) if is_n6 else Color(1.0, 0.76, 0.62))
	var tint_blend := nc.light_tint_blend if nc != null else (0.78 if is_n6 else (0.28 if night == Game.MAX_MAIN_NIGHT else 0.0))
	var dim := Game.get_night_dim_factor(night)

	_apply_night_environment(is_n6)

	for i in _lights.size():
		var l: Dictionary = _lights[i]
		var n: Light3D = l.node
		var base_col: Color = l.color
		if is_n6:
			# Pasca-penembakan: mayoritas lampu ruangan mati/rusak, sisanya redup merah uncanny
			var survives := (i % 3 == 0)
			n.light_color = base_col.lerp(night_tint, tint_blend)
			n.light_energy = (float(l.base) * 0.24) if survives else 0.0
			l.flicker = survives
		elif tint_blend > 0.0:
			n.light_color = base_col.lerp(night_tint, tint_blend)
			n.light_energy = float(l.base) * dim
		else:
			n.light_color = base_col
			n.light_energy = float(l.base) * dim
	for s in _shafts:
		if is_instance_valid(s):
			s.visible = not is_n6

	# Lampu darurat merah menyala terus di Night 6 untuk aura merah uncanny pasca-insiden
	for i in _emergency.size():
		var em_l := _emergency[i]
		if is_instance_valid(em_l):
			em_l.visible = is_n6
			if is_n6:
				em_l.light_color = Color(1.0, 0.12, 0.10)
				em_l.light_energy = _emergency_bases[i] * 0.95

	_spawn_night5_ammo_pickups(Game.is_fps_night(night))
	_spawn_night6_aftermath_world(is_n6)

	if is_n6:
		# Hilangkan Wowok (Prabowo) dan Jokowi sepenuhnya di Night 6!
		if enemy and is_instance_valid(enemy):
			enemy.freeze_ai = true
			enemy.visible = false
			enemy.set_physics_process(false)
			enemy.set_process(false)
			enemy.collision_layer = 0
			enemy.global_position = Vector3(0.0, -50.0, 0.0)
		if jokowi and is_instance_valid(jokowi):
			jokowi.queue_free()
			jokowi = null
		# Spawn Entitas Tersamar Night 6
		if aftermath_entity == null or not is_instance_valid(aftermath_entity):
			aftermath_entity = AFTERMATH_ENTITY_SCENE.instantiate() as Node3D
			add_child(aftermath_entity)
		aftermath_entity.call("setup", self, player, nav, patrol_ids)
	else:
		if aftermath_entity and is_instance_valid(aftermath_entity):
			aftermath_entity.queue_free()
			aftermath_entity = null
		if enemy and player:
			enemy.setup(nav, patrol_ids, generator_nav_id, player, night, self)
			var n5_layer := get_node_or_null("Night5SiegeLayer") as Node3D
			if Game.is_fps_night(night):
				if n5_layer:
					n5_layer.visible = true
					n5_layer.process_mode = Node.PROCESS_MODE_INHERIT
					siege = n5_layer.get_node_or_null("OfficeSiege") as OfficeSiege
				if siege == null:
					siege = OfficeSiege.new()
					siege.name = "OfficeSiege"
					add_child(siege)
				siege.setup(self)
			elif n5_layer:
				n5_layer.visible = false
				n5_layer.process_mode = Node.PROCESS_MODE_DISABLED
		if jokowi == null or not is_instance_valid(jokowi):
			jokowi = JOKOWI_SCENE.instantiate() as Node3D
			add_child(jokowi)
		jokowi.call("setup", self, player, nav, patrol_ids)

	_update_nearest_shadows()

	if room_acoustics == null or not is_instance_valid(room_acoustics):
		room_acoustics = get_node_or_null("RoomAcoustics") as RoomAcoustics
		if room_acoustics == null:
			room_acoustics = RoomAcoustics.new()
			room_acoustics.name = "RoomAcoustics"
			add_child(room_acoustics)
	room_acoustics.bind(self, player)

	if not _built:
		_built = true
		Game.power_out.connect(_on_power_out)
		Game.power_restored.connect(_on_power_restored)
		Game.generator_changed.connect(_on_generator_changed)
	_was_sabotaged = false
	_pa_siren_cd = 0.0
	_set_beacon_visuals(0.0, 0.55 if is_n6 else 0.0)


func _process(delta: float) -> void:
	_light_time += delta
	_shadow_t -= delta
	if _shadow_t <= 0.0:
		_shadow_t = 0.18
		_update_nearest_shadows()

	if Game.is_aftermath_night():
		# Night 6 Pasca-Penembakan: denyut lambat & tenang lampu darurat merah uncanny
		for i in _emergency.size():
			var em_l := _emergency[i]
			if is_instance_valid(em_l) and em_l.visible:
				if Game.reduce_flashing:
					em_l.light_energy = _emergency_bases[i] * 0.82
				else:
					var slow_wave := 0.5 + 0.5 * sin(_light_time * 1.45 + float(i) * 0.9)
					em_l.light_energy = _emergency_bases[i] * lerpf(0.62, 1.18, slow_wave)
		_set_beacon_visuals(delta, 0.55)
		return

	if Game.power_is_out:
		# Denyut alarm merah organik untuk lampu darurat & suar saat listrik padam (aman fotosensitif)
		for i in _emergency.size():
			var em_l := _emergency[i]
			if is_instance_valid(em_l) and em_l.visible:
				if Game.reduce_flashing:
					em_l.light_energy = _emergency_bases[i] * 0.72
				else:
					var pulse := 0.5 + 0.5 * sin(_light_time * 3.1 + float(i) * 1.35)
					var sharpened := pow(pulse, 1.8)
					em_l.light_energy = _emergency_bases[i] * lerpf(0.28, 1.28, sharpened)
		_set_beacon_visuals(delta, 1.0)
		return

	if Game.generator_sabotaged:
		# Sabotase Generator: lampu darurat merah berdenyut lambat (~1.35 Hz) + suar berputar + sirine PA gedung
		for i in _emergency.size():
			var em_l := _emergency[i]
			if is_instance_valid(em_l):
				em_l.visible = true
				if Game.reduce_flashing:
					em_l.light_energy = _emergency_bases[i] * 0.55
				else:
					var pulse := 0.5 + 0.5 * sin(_light_time * 8.4 + float(i) * 1.1) # ~1.34 Hz (aman WCAG <3Hz)
					em_l.light_energy = _emergency_bases[i] * lerpf(0.18, 0.92, pulse * pulse)
		_set_beacon_visuals(delta, 0.85)
		_pa_siren_cd -= delta
		if _pa_siren_cd <= 0.0:
			_play_nearest_pa_siren()
			_pa_siren_cd = 6.8
	else:
		_set_beacon_visuals(0.0, 0.0)

	var has_enemy := enemy != null and is_instance_valid(enemy) and enemy.is_inside_tree() and enemy.visible
	var enemy_pos := enemy.global_position if has_enemy else Vector3(1e5, 0.0, 1e5)
	var has_player := player != null and is_instance_valid(player) and player.is_inside_tree()
	var player_pos := player.global_position if has_player else Vector3(1e5, 0.0, 1e5)
	_ballast_sfx_cd = maxf(0.0, _ballast_sfx_cd - delta)

	for l in _lights:
		var n: Light3D = l.node
		if not is_instance_valid(n):
			continue
		var base_e := float(l.base)
		var ph := float(l.phase)
		var is_cool := bool(l.is_cool)
		var hum_rate := float(l.hum_rate)

		# 1. Getaran ballast fluoresen halus / napas listrik hangat agar lampu tidak pernah terasa mati/statis
		var organic := 1.0
		if is_cool:
			organic += sin(_light_time * hum_rate + ph) * 0.028 + sin(_light_time * 43.0 + ph * 1.7) * 0.016
		else:
			organic += sin(_light_time * hum_rate + ph) * 0.032 + cos(_light_time * 5.3 + ph) * 0.012

		# 2. Interferensi elektromagnetik saat Wowok mendekati ruangan (< 13m) atau generator disabotase
		var emi := 0.0
		if has_enemy:
			var dist := n.global_position.distance_to(enemy_pos)
			if dist < 13.5:
				emi = clampf((13.5 - dist) / 10.0, 0.0, 1.0)
		var unstable := bool(l.flicker) or Game.generator_sabotaged or emi > 0.12

		# 3. Envelope kedip ballast organik (burst pendek lalu pulih halus)
		var dip_rem := float(l.dip_rem)
		var dip_level := float(l.dip_level)
		if dip_rem > 0.0:
			dip_rem = maxf(0.0, dip_rem - delta)
			l.dip_rem = dip_rem
			if dip_rem <= 0.0:
				l.dip_level = 1.0
		elif unstable:
			var dip_timer := float(l.dip_timer) - delta * (1.0 + emi * 4.5 + float(Game.threat) * 1.1 + (2.2 if Game.generator_sabotaged else 0.0))
			if dip_timer <= 0.0:
				l.dip_rem = randf_range(0.04, 0.16)
				l.dip_level = randf_range(0.06, 0.42 if emi > 0.3 else 0.58)
				l.dip_timer = randf_range(0.08, 0.45) if randf() < 0.42 else randf_range(0.9, 3.6)
				# Game feel: suara cetek/percikan ballast 3D halus jika lampu di dekat pemain berkedip tajam
				if has_player and _ballast_sfx and _ballast_sfx_cd <= 0.0 and n.global_position.distance_to(player_pos) < 14.0:
					_ballast_sfx.global_position = n.global_position
					_ballast_sfx.pitch_scale = randf_range(0.86, 1.18)
					_ballast_sfx.play()
					_ballast_sfx_cd = randf_range(0.45, 0.95)
			else:
				l.dip_timer = dip_timer

		var dip_eff := lerpf(1.0, maxf(dip_level, 0.78) if Game.reduce_flashing else dip_level, 1.0 if dip_rem > 0.0 else 0.0)
		var night_dim := Game.get_night_dim_factor(Game.night)
		var factor := clampf(organic * dip_eff * (1.0 - emi * 0.22) * night_dim, 0.04, 1.12)
		n.light_energy = lerpf(n.light_energy, base_e * factor, 1.0 - exp(-26.0 * delta))

		# Sinkronkan kecerahan emisi fisik kap lampu & berkas LightShaft di plafon
		var fix_mat: StandardMaterial3D = l.fixture_mat
		if fix_mat != null:
			fix_mat.emission_energy_multiplier = float(l.fixture_base_em) * factor
		var s_mat: ShaderMaterial = l.shaft_mat
		if s_mat != null:
			s_mat.set_shader_parameter("energy_scale", factor)


## Picu kedip ballast singkat pada lampu ruangan terdekat (dipakai oleh micro-effect RoomAcoustics).
func trigger_local_light_flicker(world_pos: Vector3, max_radius: float = 16.0) -> bool:
	if Game.power_is_out or Game.reduce_flashing or _lights.is_empty():
		return false
	var best_idx := -1
	var best_d2 := max_radius * max_radius
	for i in _lights.size():
		var ln: Light3D = _lights[i].node
		if is_instance_valid(ln):
			var d2 := ln.global_position.distance_squared_to(world_pos)
			if d2 < best_d2:
				best_d2 = d2
				best_idx = i
	if best_idx < 0:
		return false
	_lights[best_idx].dip_rem = randf_range(0.08, 0.20)
	_lights[best_idx].dip_level = randf_range(0.14, 0.38)
	return true


func _on_power_out() -> void:
	for s in _shafts:
		if is_instance_valid(s):
			s.visible = false
	for l in _lights:
		var n: Light3D = l.node
		if is_instance_valid(n):
			n.shadow_enabled = false
			var t := create_tween()
			t.tween_property(n, "light_energy", 0.0, 1.1)
			var fix_mat: StandardMaterial3D = l.fixture_mat
			if fix_mat != null:
				t.parallel().tween_property(fix_mat, "emission_energy_multiplier", 0.0, 1.1)
	await get_tree().create_timer(1.2).timeout
	if not is_inside_tree() or not Game.power_is_out:
		return
	for e in _emergency:
		if is_instance_valid(e):
			e.visible = true


func _on_generator_changed(_cd: float, sabotaged: bool) -> void:
	if sabotaged and not _was_sabotaged:
		_was_sabotaged = true
		_pa_siren_cd = 0.25 # langsung bunyikan sirine PA saat sabotase terjadi
	elif not sabotaged and _was_sabotaged:
		_was_sabotaged = false
		if _pa_siren_sfx and _pa_siren_sfx.playing:
			_pa_siren_sfx.stop()
		if not Game.power_is_out:
			for e in _emergency:
				if is_instance_valid(e):
					e.visible = false
			_set_beacon_visuals(0.0, 0.0)


func _set_beacon_visuals(delta: float, strength: float) -> void:
	for b in _beacons:
		var ref_n: Node3D = b.reflector
		var dome_mat: StandardMaterial3D = b.dome_mat
		if strength > 0.01:
			if ref_n and is_instance_valid(ref_n) and not Game.reduce_flashing:
				ref_n.rotation.y += delta * 4.2
			if dome_mat:
				var p := 0.72 if Game.reduce_flashing else lerpf(0.35, 1.0, 0.5 + 0.5 * sin(_light_time * 8.4))
				dome_mat.emission_energy_multiplier = 2.8 * strength * p
		else:
			if dome_mat:
				dome_mat.emission_energy_multiplier = 0.0


func _play_nearest_pa_siren() -> void:
	if _pa_siren_sfx == null or not is_inside_tree() or Game.state != Game.S.PLAYING:
		return
	var ref_pos := player.global_position if (player and is_instance_valid(player)) else Vector3.ZERO
	var best_pos := Vector3(0.0, 4.0, 0.0)
	var best_d2 := 1e12
	for b in _beacons:
		var bn: Node3D = b.node
		if is_instance_valid(bn):
			var d2 := bn.global_position.distance_squared_to(ref_pos)
			if d2 < best_d2:
				best_d2 = d2
				best_pos = bn.global_position
	_pa_siren_sfx.global_position = best_pos
	_pa_siren_sfx.pitch_scale = randf_range(0.96, 1.03)
	_pa_siren_sfx.play()


func _on_power_restored() -> void:
	for e in _emergency:
		if is_instance_valid(e):
			e.visible = false
	for s in _shafts:
		if is_instance_valid(s):
			s.visible = true
	for l in _lights:
		var n: Light3D = l.node
		if is_instance_valid(n):
			var t := create_tween()
			t.tween_property(n, "light_energy", float(l.base), 0.7)
			var fix_mat: StandardMaterial3D = l.fixture_mat
			if fix_mat != null:
				t.parallel().tween_property(fix_mat, "emission_energy_multiplier", float(l.fixture_base_em), 0.7)
	_update_nearest_shadows()



## Pasang Memo Arsip 1991 di atas meja Pos Sekuriti (kalender dinding dihilangkan).
func _spawn_pos_1991_props(pos_room: Node) -> void:
	var old_cal := pos_room.get_node_or_null("Calendar1991")
	if old_cal:
		old_cal.queue_free()

	if pos_room.get_node_or_null("ArchiveMemo1991") == null:
		var memo := Node3D.new()
		memo.name = "ArchiveMemo1991"
		memo.position = Vector3(26.28, 0.855, 22.52)
		memo.rotation.y = PI + 0.14
		pos_room.add_child(memo)

		var paper := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.32, 0.006, 0.42)
		paper.mesh = pm
		var p_mat := StandardMaterial3D.new()
		p_mat.albedo_color = Color(0.84, 0.80, 0.68)
		p_mat.roughness = 0.92
		paper.material_override = p_mat
		memo.add_child(paper)

		var memo_lbl := Label3D.new()
		memo_lbl.text = "ARSIP RAHASIA\nNOV 1991\n----------------\nSHIFT: 00-06\nTGL 12: SIAGA 1\nKUNCI PINTU!"
		memo_lbl.font_size = 22
		memo_lbl.pixel_size = 0.0014
		memo_lbl.modulate = Color(0.16, 0.12, 0.10)
		memo_lbl.rotation.x = -PI * 0.5
		memo_lbl.position = Vector3(0.0, 0.006, 0.0)
		memo.add_child(memo_lbl)


## Cadangan 9mm di dalam pos yang dikepung (pakai Night5SiegeLayer .tscn bila ada).
func _spawn_night5_ammo_pickups(active: bool) -> void:
	var n5_layer := get_node_or_null("Night5SiegeLayer") as Node3D
	if n5_layer != null:
		_set_layer_active(n5_layer, active)
		return
	var old := get_node_or_null("Night5AmmoPickups")
	if old:
		old.queue_free()
	if not active:
		return
	var holder := Node3D.new()
	holder.name = "Night5AmmoPickups"
	add_child(holder)

	var spots: Array[Vector3] = [
		Vector3(24.5, 0.12, 21.8), Vector3(28.1, 0.12, 21.8),
		Vector3(22.5, 0.12, 15.3), Vector3(17.5, 0.12, 22.9),
		Vector3(29.4, 0.12, 15.4), Vector3(32.2, 0.12, 20.1),
	]
	var box_mat := StandardMaterial3D.new()
	box_mat.albedo_color = Color(0.24, 0.34, 0.20)
	box_mat.roughness = 0.55
	box_mat.metallic = 0.25
	box_mat.emission_enabled = true
	box_mat.emission = Color(0.85, 0.68, 0.18)
	box_mat.emission_energy_multiplier = 0.45

	for i in spots.size():
		var item := Interactable.new()
		item.name = "AmmoBox_%d" % i
		item.position = spots[i]
		item.setup(Interactable.Kind.AMMO, Vector3(0.36, 0.22, 0.24), box_mat)
		var lbl := Label3D.new()
		lbl.text = "9MM"
		lbl.font_size = 28
		lbl.pixel_size = 0.002
		lbl.modulate = Color(1.0, 0.88, 0.35)
		lbl.position = Vector3(0.0, 0.14, 0.0)
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		item.add_child(lbl)
		holder.add_child(item)


## Konfigurasi WorldEnvironment (godot-3d-essentials): Fogging pekat & aura merah uncanny untuk Night 6.
func _apply_night_environment(is_n6: bool) -> void:
	if _we == null or _we.environment == null:
		return
	var env := _we.environment
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	if is_n6:
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.06, 0.008, 0.008, 1.0)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = n6_ambient_color
		env.ambient_light_energy = n6_ambient_energy
		env.fog_enabled = true
		env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
		env.fog_light_color = n6_fog_color
		env.fog_light_energy = 1.15
		env.fog_density = n6_fog_density # jarak pandang efektif ~10-14m dalam kabut merah asap
		env.fog_aerial_perspective = 0.35
		env.glow_enabled = not _is_compat
		env.glow_intensity = 0.46
		env.glow_bloom = 0.24
		env.glow_hdr_threshold = 0.72
		env.adjustment_enabled = true
		env.adjustment_contrast = 1.14
		env.adjustment_saturation = 0.88
		if not _is_compat and Game.graphics_preset >= Game.Gfx.BALANCED:
			env.volumetric_fog_enabled = true
			env.volumetric_fog_density = n6_volumetric_fog_density
			env.volumetric_fog_albedo = Color(0.58, 0.12, 0.11, 1.0)
			env.volumetric_fog_emission = Color(0.16, 0.015, 0.014, 1.0)
			env.volumetric_fog_emission_energy = 0.55
			env.volumetric_fog_length = 34.0
			env.volumetric_fog_anisotropy = 0.42
		else:
			env.volumetric_fog_enabled = false
	else:
		env.background_color = Color(0.012, 0.018, 0.03, 1.0) if not _is_compat else Color(0.008, 0.012, 0.02, 1.0)
		env.ambient_light_color = Color(0.14, 0.19, 0.28, 1.0) if not _is_compat else Color(0.11, 0.135, 0.18, 1.0)
		env.ambient_light_energy = 0.30 if not _is_compat else 0.22
		env.fog_enabled = true
		env.fog_light_color = Color(0.032, 0.048, 0.075, 1.0)
		env.fog_light_energy = 1.0
		env.fog_density = 0.0082 if not _is_compat else 0.010
		env.volumetric_fog_enabled = false
		env.glow_intensity = 0.28
		env.glow_bloom = 0.12
		env.glow_hdr_threshold = 0.95
		env.adjustment_contrast = 1.06
		env.adjustment_saturation = 0.96


func _set_layer_active(layer: Node3D, active: bool) -> void:
	layer.visible = active
	layer.process_mode = Node.PROCESS_MODE_INHERIT if active else Node.PROCESS_MODE_DISABLED
	_set_collision_active_recursive(layer, active)


func _set_collision_active_recursive(node: Node, active: bool) -> void:
	if node is CollisionObject3D:
		var co := node as CollisionObject3D
		if active:
			if co.has_meta("_saved_col_layer"):
				co.collision_layer = int(co.get_meta("_saved_col_layer"))
		else:
			if not co.has_meta("_saved_col_layer"):
				co.set_meta("_saved_col_layer", co.collision_layer)
			co.collision_layer = 0
	for ch in node.get_children():
		_set_collision_active_recursive(ch, active)


## Prop pasca-penembakan Night 6: pakai Night6AftermathLayer (.tscn) bila ada di world.tscn, plus detail debris prosedural.
func _spawn_night6_aftermath_world(active: bool) -> void:
	var n6_layer := get_node_or_null("Night6AftermathLayer") as Node3D
	if n6_layer != null:
		_set_layer_active(n6_layer, active)
		if not active:
			return
		# Sesuaikan jumlah partikel abu pada mode compat
		var ash_holder := n6_layer.get_node_or_null("AftermathAshParticles")
		if ash_holder and _is_compat:
			for ch in ash_holder.get_children():
				if ch is GPUParticles3D:
					(ch as GPUParticles3D).amount = 28
		return
	var old := get_node_or_null("Night6Aftermath")
	if old:
		old.queue_free()
	if not active:
		return

	var root := Node3D.new()
	root.name = "Night6Aftermath"
	add_child(root)

	# 1. Empat Titik Bukti / Arsip Rahasia (Tahan [E] 2.5 detik untuk membakar/menghancurkan)
	var evidence_spots := [
		{"name": "Evidence_Podium", "title": "Arsip Podium Paripurna", "pos": Vector3(0.0, 0.56, -5.8)},
		{"name": "Evidence_Pimpinan", "title": "Berkas Ruang Pimpinan Utara", "pos": Vector3(-2.2, 0.98, -23.0)},
		{"name": "Evidence_FraksiBarat", "title": "Kaset Fraksi Barat", "pos": Vector3(-29.3, 0.98, -9.0)},
		{"name": "Evidence_FraksiTimur", "title": "Dokumen Fraksi Timur", "pos": Vector3(25.7, 0.98, -9.0)},
	]
	var ev_mat := StandardMaterial3D.new()
	ev_mat.albedo_color = Color(0.76, 0.62, 0.44)
	ev_mat.roughness = 0.82
	ev_mat.emission_enabled = true
	ev_mat.emission = Color(0.92, 0.26, 0.12)
	ev_mat.emission_energy_multiplier = 0.45

	for cfg in evidence_spots:
		var ev := Interactable.new()
		ev.name = String(cfg.name)
		ev.evidence_title = String(cfg.title)
		ev.burn_duration = 2.5
		ev.position = cfg.pos
		ev.setup(Interactable.Kind.EVIDENCE, Vector3(0.54, 0.30, 0.42), ev_mat)
		var lbl := Label3D.new()
		lbl.text = "BUKTI: " + String(cfg.title).to_upper()
		lbl.font_size = 24
		lbl.pixel_size = 0.0022
		lbl.modulate = Color(1.0, 0.42, 0.28)
		lbl.outline_modulate = Color(0.0, 0.0, 0.0, 0.85)
		lbl.outline_size = 6
		lbl.position = Vector3(0.0, 0.42, 0.0)
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		ev.add_child(lbl)
		root.add_child(ev)

	# 2. Gerbang Keluar Evakuasi di Lobi Garuda Selatan
	var gate_mat := StandardMaterial3D.new()
	gate_mat.albedo_color = Color(0.18, 0.16, 0.16)
	gate_mat.metallic = 0.55
	gate_mat.roughness = 0.45
	var exit_gate := Interactable.new()
	exit_gate.name = "ExitGate_LobiGaruda"
	exit_gate.position = Vector3(0.0, 1.45, 28.6)
	exit_gate.setup(Interactable.Kind.EXIT_GATE, Vector3(3.4, 2.8, 0.35), gate_mat)
	var gate_lbl := Label3D.new()
	gate_lbl.text = "GERBANG KELUAR • LOBI GARUDA"
	gate_lbl.font_size = 34
	gate_lbl.pixel_size = 0.0026
	gate_lbl.modulate = Color(1.0, 0.88, 0.82)
	gate_lbl.outline_modulate = Color(0.0, 0.0, 0.0, 0.9)
	gate_lbl.outline_size = 8
	gate_lbl.position = Vector3(0.0, 1.72, -0.25)
	gate_lbl.rotation.y = PI
	exit_gate.add_child(gate_lbl)
	root.add_child(exit_gate)

	# 3. Partikel Abu & Asap Mesiu Melayang (GPUParticles3D di sekitar koridor & Rotunda)
	var ash_centers := [
		Vector3(24.0, 1.8, 21.0), # Pos Sekuriti pasca-penembakan
		Vector3(0.0, 2.2, 0.0),   # Rotunda Paripurna
		Vector3(0.0, 2.0, 20.0),  # Lobi Garuda
		Vector3(-24.0, 1.8, -16.0), # Server Barat Laut
	]
	var ash_mat := StandardMaterial3D.new()
	ash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ash_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	ash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ash_mat.albedo_color = Color(0.85, 0.24, 0.18, 0.42)
	var ash_quad := QuadMesh.new()
	ash_quad.size = Vector2(0.09, 0.09)
	ash_quad.material = ash_mat

	for idx in ash_centers.size():
		var p := GPUParticles3D.new()
		p.name = "AftermathAsh_%d" % idx
		p.position = ash_centers[idx]
		p.amount = 64 if not _is_compat else 28
		p.lifetime = 6.5
		p.preprocess = 3.0
		p.visibility_aabb = AABB(Vector3(-18, -3, -18), Vector3(36, 8, 36))
		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		pm.emission_box_extents = Vector3(14.0, 2.2, 14.0)
		pm.gravity = Vector3(0.08, -0.06, -0.05)
		pm.initial_velocity_min = 0.05
		pm.initial_velocity_max = 0.22
		pm.damping_min = 0.2
		pm.damping_max = 0.5
		pm.scale_min = 0.5
		pm.scale_max = 1.4
		p.process_material = pm
		p.draw_pass_1 = ash_quad
		root.add_child(p)

	# 4. Detail Medan Pasca-Penembakan (selongsong kuningan, kertas arsip berserakan, & bekas gosong di sekitar Pos & Lobi)
	var casing_mat := StandardMaterial3D.new()
	casing_mat.albedo_color = Color(0.72, 0.56, 0.18)
	casing_mat.metallic = 0.85
	casing_mat.roughness = 0.32
	var casing_mesh := CylinderMesh.new()
	casing_mesh.top_radius = 0.008
	casing_mesh.bottom_radius = 0.008
	casing_mesh.height = 0.032

	var paper_mat := StandardMaterial3D.new()
	paper_mat.albedo_color = Color(0.74, 0.68, 0.58)
	paper_mat.roughness = 0.92
	var paper_mesh := BoxMesh.new()
	paper_mesh.size = Vector3(0.24, 0.004, 0.32)

	var scorch_mat := StandardMaterial3D.new()
	scorch_mat.albedo_color = Color(0.14, 0.02, 0.02, 0.78)
	scorch_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	scorch_mat.roughness = 0.95
	var scorch_mesh := CylinderMesh.new()
	scorch_mesh.top_radius = 0.55
	scorch_mesh.bottom_radius = 0.55
	scorch_mesh.height = 0.006

	var rng := RandomNumberGenerator.new()
	rng.seed = 19911113
	var debris_zones := [
		Vector3(24.5, 0.0, 20.5),
		Vector3(20.0, 0.0, 17.5),
		Vector3(0.0, 0.0, 19.5),
		Vector3(0.0, 0.0, -3.5),
		Vector3(-19.5, 0.0, -16.5),
	]
	for z_idx in debris_zones.size():
		var c: Vector3 = debris_zones[z_idx]
		# Selongsong peluru
		for k in 8:
			var cs := MeshInstance3D.new()
			cs.mesh = casing_mesh
			cs.material_override = casing_mat
			cs.position = c + Vector3(rng.randf_range(-2.8, 2.8), 0.012, rng.randf_range(-2.8, 2.8))
			cs.rotation = Vector3(PI * 0.5, rng.randf_range(0.0, TAU), 0.0)
			cs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(cs)
		# Kertas berserakan
		for k in 6:
			var pp := MeshInstance3D.new()
			pp.mesh = paper_mesh
			pp.material_override = paper_mat
			pp.position = c + Vector3(rng.randf_range(-3.6, 3.6), 0.008, rng.randf_range(-3.6, 3.6))
			pp.rotation = Vector3(0.0, rng.randf_range(0.0, TAU), 0.0)
			pp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(pp)
		# Noda gelap/bekas insiden di lantai
		for k in 2:
			var sc := MeshInstance3D.new()
			sc.mesh = scorch_mesh
			sc.material_override = scorch_mat
			sc.position = c + Vector3(rng.randf_range(-2.4, 2.4), 0.005, rng.randf_range(-2.4, 2.4))
			sc.scale = Vector3(rng.randf_range(0.65, 1.35), 1.0, rng.randf_range(0.65, 1.35))
			sc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(sc)

	# 5. Aura lampu merah uncanny tambahan di titik-titik kunci koridor agar kabut berpendar dramatis
	var aura_spots := [
		Vector3(0.0, 3.4, 0.0),
		Vector3(0.0, 3.2, 22.0),
		Vector3(24.0, 2.8, 19.0),
		Vector3(-24.0, 2.8, -19.0),
		Vector3(0.0, 3.0, -21.0),
	]
	for a_idx in aura_spots.size():
		var al := OmniLight3D.new()
		al.name = "AftermathAura_%d" % a_idx
		al.position = aura_spots[a_idx]
		al.light_color = Color(0.95, 0.08, 0.07)
		al.light_energy = 1.65
		al.omni_range = 14.5
		al.omni_attenuation = 1.4
		al.shadow_enabled = false
		root.add_child(al)
