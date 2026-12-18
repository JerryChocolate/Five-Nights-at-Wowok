extends Control
class_name ParipurnaMinimap
## Menggambar Blueprint Vektor CRT Gedung Sidang Paripurna (rotunda bundar + amphitheater +
## 4 planter segitiga + sayap gedung + tangga Garuda + status real-time 8 pintu listrik)
## serta tracker real-time posisi & arah pandang Player di atas denah.

const CX := 250.0
const CY := 180.0
const SX := 5.8
const SZ := 4.8

# (door_id, world_x, world_z, horizontal_bar)
const DOOR_MARKERS := [
	[0, 16.5, 20.8, false],   # Pintu Barat Sekuriti
	[1, 19.8, 14.5, true],    # Pintu Utara Sekuriti
	[2, 0.0, 11.5, true],     # Pintu Selatan Paripurna
	[3, 0.0, -11.5, true],    # Pintu Utara Paripurna
	[4, 0.0, -16.5, true],    # Pintu Ruang Pimpinan
	[5, -19.8, -14.5, true],  # Pintu Ruang Server & Gen
	[6, -19.8, 14.5, true],   # Pintu Gudang Barat Daya
	[7, 19.8, -14.5, true],   # Pintu Lounge Timur Laut
]

const PLAYER_FOV_RAD := deg_to_rad(72.0)
const PLAYER_CONE_LEN := 34.0

var door_closed: Dictionary[int, bool] = {}

var _has_player := false
var _player_world_pos := Vector3.ZERO
var _player_forward := Vector3.FORWARD
var _has_objective := false
var _obj_world_pos := Vector3.ZERO
var _obj_urgent := false
var _pulse_t := 0.0
var _tracker_overlay: Control


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ensure_tracker_overlay()


func _ensure_tracker_overlay() -> void:
	if _tracker_overlay != null and is_instance_valid(_tracker_overlay):
		return
	_tracker_overlay = Control.new()
	_tracker_overlay.name = "PlayerTrackerOverlay"
	_tracker_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tracker_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_tracker_overlay.draw.connect(_draw_player_tracker)
	add_child(_tracker_overlay)


func _process(delta: float) -> void:
	if not is_visible_in_tree() or (not _has_player and not _has_objective):
		return
	_pulse_t = fmod(_pulse_t + delta, 1.4)
	if _tracker_overlay:
		_tracker_overlay.queue_redraw()


func set_door_state(door_id: int, closed_val: bool) -> void:
	door_closed[door_id] = closed_val
	queue_redraw()


func set_player_pose(world_pos: Vector3, forward_dir: Vector3, active: bool = true) -> void:
	_has_player = active
	_player_world_pos = world_pos
	_player_forward = forward_dir
	if _tracker_overlay:
		_tracker_overlay.queue_redraw()


func set_objective_marker(active: bool, world_pos: Vector3 = Vector3.ZERO, urgent: bool = false) -> void:
	var changed := (_has_objective != active) or (_obj_urgent != urgent) or (_obj_world_pos.distance_squared_to(world_pos) > 0.01)
	_has_objective = active
	_obj_world_pos = world_pos
	_obj_urgent = urgent
	if changed and _tracker_overlay:
		_tracker_overlay.queue_redraw()


func get_nearest_open_door_pos(from_world_pos: Vector3) -> Vector3:
	var from_2d := Vector2(from_world_pos.x, from_world_pos.z)
	var best_open := Vector3.ZERO
	var best_open_d2 := INF
	var best_any := Vector3(16.5, 0.0, 20.8)
	var best_any_d2 := INF
	for dm in DOOR_MARKERS:
		var did: int = dm[0]
		var wx: float = float(dm[1])
		var wz: float = float(dm[2])
		var d2 := from_2d.distance_squared_to(Vector2(wx, wz))
		if d2 < best_any_d2:
			best_any_d2 = d2
			best_any = Vector3(wx, 0.0, wz)
		if not door_closed.get(did, false) and d2 < best_open_d2:
			best_open_d2 = d2
			best_open = Vector3(wx, 0.0, wz)
	return best_open if best_open_d2 < INF else best_any


static func get_zone_name(world_pos: Vector3) -> String:
	var x := world_pos.x
	var z := world_pos.z
	if Vector2(x, z).length() <= 11.7:
		return "SIDANG PARIPURNA"
	if maxf(absf(x), absf(z)) <= 16.5:
		return "KORIDOR CINCIN"
	if absf(x) <= 16.5:
		return "RUANG PIMPINAN" if z < 0.0 else "LOBI SELATAN"
	if x < -16.5:
		if z < -14.5:
			return "RUANG SERVER & GEN"
		if z > 14.5:
			return "GUDANG BARAT DAYA"
		return "SAYAP BARAT"
	if z < -14.5:
		return "LOUNGE TIMUR LAUT"
	if z > 14.5:
		return "POS SEKURITI"
	return "SAYAP TIMUR"


func _pt(wx: float, wz: float) -> Vector2:
	return Vector2(CX + wx * SX, CY + wz * SZ)


func _rect_w(x0: float, z0: float, x1: float, z1: float) -> Rect2:
	var p0 := _pt(x0, z0)
	var p1 := _pt(x1, z1)
	return Rect2(p0, p1 - p0)


func _draw() -> void:
	var c_bg_room := Color(0.04, 0.19, 0.08, 0.52)
	var c_rotunda_fill := Color(0.06, 0.25, 0.11, 0.62)
	var c_sec_fill := Color(0.08, 0.28, 0.34, 0.58)
	var c_srv_fill := Color(0.24, 0.20, 0.05, 0.52)
	var c_line := Color(0.36, 0.96, 0.56, 0.88)
	var c_dim := Color(0.22, 0.62, 0.36, 0.52)
	var c_gold := Color(0.95, 0.82, 0.32, 0.85)

	# 1. Siluet Luar Parkiran Barat & Tangga Garuda Selatan (tipis bergaya blueprint)
	draw_rect(_rect_w(-43.0, -14.0, -36.5, 14.0), Color(0.02, 0.10, 0.04, 0.4), true)
	draw_rect(_rect_w(-43.0, -14.0, -36.5, 14.0), c_dim, false, 1.2)
	for bi in 5:
		var bz := -11.0 + float(bi) * 5.5
		draw_line(_pt(-42.5, bz), _pt(-39.0, bz), c_dim, 1.0)

	# Tangga Garuda Selatan
	for si in 3:
		var sz := 30.2 + float(si) * 1.4
		draw_line(_pt(-8.0 - si, sz), _pt(8.0 + si, sz), c_gold, 1.4)

	# 2. Isi Blok Gedung Paripurna (Stepped Cross Silhouette)
	draw_rect(_rect_w(-35.0, -25.0, 35.0, 25.0), c_bg_room, true)
	draw_rect(_rect_w(-14.0, -30.0, 14.0, -25.0), c_bg_room, true)
	draw_rect(_rect_w(-14.0, 25.0, 14.0, 30.0), c_bg_room, true)

	# Highlight Ruang Server NW & Pos Sekuriti SE
	draw_rect(_rect_w(-35.0, -25.0, -16.5, -14.5), c_srv_fill, true)
	draw_rect(_rect_w(16.5, 14.5, 35.0, 25.0), c_sec_fill, true)

	# 3. Garis Dinding Perimeter Stepped Gedung
	var perim := PackedVector2Array([
		_pt(-14.0, -30.0), _pt(14.0, -30.0), _pt(14.0, -25.0), _pt(35.0, -25.0),
		_pt(35.0, 25.0), _pt(14.0, 25.0), _pt(14.0, 30.0), _pt(-14.0, 30.0),
		_pt(-14.0, 25.0), _pt(-35.0, 25.0), _pt(-35.0, -25.0), _pt(-14.0, -25.0),
		_pt(-14.0, -30.0),
	])
	draw_polyline(perim, c_line, 2.2)

	# 4. Sekat Koridor Cincin & Sayap
	draw_rect(_rect_w(-16.5, -16.5, 16.5, 16.5), c_line, false, 1.6)
	draw_line(_pt(-35.0, -14.5), _pt(-16.5, -14.5), c_line, 1.5)
	draw_line(_pt(-35.0, 14.5), _pt(-16.5, 14.5), c_line, 1.5)
	draw_line(_pt(16.5, -14.5), _pt(35.0, -14.5), c_line, 1.5)
	draw_line(_pt(16.5, 14.5), _pt(35.0, 14.5), c_line, 1.5)
	draw_line(_pt(-22.5, -14.5), _pt(-22.5, 14.5), c_dim, 1.2)
	draw_line(_pt(22.5, -14.5), _pt(22.5, 14.5), c_dim, 1.2)
	draw_line(_pt(-35.0, -3.2), _pt(-22.5, -3.2), c_dim, 1.2)
	draw_line(_pt(-35.0, 3.2), _pt(-22.5, 3.2), c_dim, 1.2)
	draw_line(_pt(22.5, -3.2), _pt(35.0, -3.2), c_dim, 1.2)
	draw_line(_pt(22.5, 3.2), _pt(35.0, 3.2), c_dim, 1.2)

	# 5. 4 Planter Segitiga/Berlian di Sudut Koridor Cincin
	for corner in [Vector2(-12.3, -12.3), Vector2(12.3, -12.3), Vector2(-12.3, 12.3), Vector2(12.3, 12.3)]:
		var poly := PackedVector2Array([
			_pt(corner.x, corner.y - 2.1),
			_pt(corner.x + 2.1, corner.y),
			_pt(corner.x, corner.y + 2.1),
			_pt(corner.x - 2.1, corner.y),
			_pt(corner.x, corner.y - 2.1),
		])
		draw_polyline(poly, c_dim, 1.3)

	# 6. Rotunda Ruang Sidang Paripurna Bundar + Kursi Amphitheater Melengkung
	var rot_r := 11.5 * minf(SX, SZ)
	draw_circle(Vector2(CX, CY), rot_r, c_rotunda_fill)
	draw_arc(Vector2(CX, CY), rot_r, 0.0, TAU, 48, c_line, 2.4)
	# Podium Utara
	draw_rect(_rect_w(-4.8, -9.6, 4.8, -6.4), c_gold, false, 1.6)
	# Busur Kursi Amphitheater Kiri & Kanan
	for rr in [20.0, 29.0, 38.0]:
		draw_arc(Vector2(CX, CY - 8.0), rr, deg_to_rad(22.0), deg_to_rad(78.0), 14, c_dim, 1.5)
		draw_arc(Vector2(CX, CY - 8.0), rr, deg_to_rad(102.0), deg_to_rad(158.0), 14, c_dim, 1.5)

	# 7. Penanda Statis POS SEKURITI (Ikon Kotak Biru) & GENERATOR NW (Titik Kuning)
	var p_sec := _pt(26.5, 20.5)
	var sec_rect := Rect2(p_sec - Vector2(5.5, 5.5), Vector2(11.0, 11.0))
	draw_rect(sec_rect, Color(0.18, 0.52, 0.72, 0.78), true)
	draw_rect(sec_rect, Color(0.50, 0.90, 1.0, 0.95), false, 1.6)
	var p_gen := _pt(-31.0, -21.5)
	draw_circle(p_gen, 5.0, c_gold)

	# 8. Indikator Live 8 Pintu Listrik (Hijau = Terbuka, Merah Menyala = Tertutup)
	for dm in DOOR_MARKERS:
		var did: int = dm[0]
		var dp := _pt(float(dm[1]), float(dm[2]))
		var horiz: bool = dm[3]
		var is_closed: bool = door_closed.get(did, false)
		var dcol := Color(1.0, 0.20, 0.18, 1.0) if is_closed else Color(0.22, 0.98, 0.45, 0.95)
		var sz_rect := Vector2(18.0, 5.0) if horiz else Vector2(5.0, 18.0)
		draw_rect(Rect2(dp - sz_rect * 0.5, sz_rect), dcol, true)


func _draw_player_tracker() -> void:
	if _tracker_overlay == null:
		return

	# 0. Penanda Objektif Aktif / Darurat (berkedip kuning atau merah di atas denah)
	if _has_objective:
		var opos := _pt(_obj_world_pos.x, _obj_world_pos.z)
		opos.x = clampf(opos.x, 14.0, size.x - 14.0)
		opos.y = clampf(opos.y, 28.0, size.y - 14.0)
		var base_col := Color(1.0, 0.24, 0.20, 1.0) if _obj_urgent else Color(1.0, 0.84, 0.20, 1.0)
		var o_phase := fmod(_pulse_t * (1.35 if _obj_urgent else 1.0), 1.4) / 1.4
		var o_ring_r := lerpf(8.0, 26.0, o_phase)
		var o_ring_a := (1.0 - o_phase) * 0.92
		_tracker_overlay.draw_arc(opos, o_ring_r, 0.0, TAU, 32, Color(base_col.r, base_col.g, base_col.b, o_ring_a), 2.2, true)
		# Crosshair tipis + diamond target
		var tick := 11.5
		_tracker_overlay.draw_line(opos + Vector2(-tick, 0.0), opos + Vector2(-6.5, 0.0), base_col, 1.8, true)
		_tracker_overlay.draw_line(opos + Vector2(6.5, 0.0), opos + Vector2(tick, 0.0), base_col, 1.8, true)
		_tracker_overlay.draw_line(opos + Vector2(0.0, -tick), opos + Vector2(0.0, -6.5), base_col, 1.8, true)
		_tracker_overlay.draw_line(opos + Vector2(0.0, 6.5), opos + Vector2(0.0, tick), base_col, 1.8, true)
		var diam := PackedVector2Array([
			opos + Vector2(0.0, -7.5),
			opos + Vector2(7.5, 0.0),
			opos + Vector2(0.0, 7.5),
			opos + Vector2(-7.5, 0.0),
		])
		var diam_loop := PackedVector2Array([diam[0], diam[1], diam[2], diam[3], diam[0]])
		_tracker_overlay.draw_polyline(diam_loop, Color(0.05, 0.02, 0.0, 0.95), 3.4, true)
		_tracker_overlay.draw_colored_polygon(diam, base_col)
		_tracker_overlay.draw_circle(opos, 2.2, Color(1.0, 0.98, 0.9, 1.0))

	if not _has_player:
		return

	var pos := _pt(_player_world_pos.x, _player_world_pos.z)
	# Clamp safely inside the blueprint canvas so the beacon never clips outside MapPanel
	pos.x = clampf(pos.x, 12.0, size.x - 12.0)
	pos.y = clampf(pos.y, 26.0, size.y - 12.0)

	var dir_2d := Vector2(_player_forward.x * SX, _player_forward.z * SZ)
	if dir_2d.length_squared() < 1e-6:
		dir_2d = Vector2(0.0, -1.0)
	else:
		dir_2d = dir_2d.normalized()
	var heading := dir_2d.angle()

	# 1. Kerucut arah pandang (FOV cone) cyan transparan
	var half_fov := PLAYER_FOV_RAD * 0.5
	var cone_pts := PackedVector2Array([pos])
	var steps := 10
	for i in range(steps + 1):
		var a := heading - half_fov + (PLAYER_FOV_RAD * float(i) / float(steps))
		cone_pts.append(pos + Vector2(cos(a), sin(a)) * PLAYER_CONE_LEN)
	_tracker_overlay.draw_colored_polygon(cone_pts, Color(0.18, 0.95, 1.0, 0.22))
	_tracker_overlay.draw_line(pos, cone_pts[1], Color(0.35, 0.98, 1.0, 0.48), 1.2, true)
	_tracker_overlay.draw_line(pos, cone_pts[cone_pts.size() - 1], Color(0.35, 0.98, 1.0, 0.48), 1.2, true)

	# 2. Cincin radar berdenyut (pulsing cyan beacon)
	var phase := _pulse_t / 1.4
	var pulse_r := lerpf(6.5, 22.0, phase)
	var pulse_alpha := (1.0 - phase) * 0.85
	_tracker_overlay.draw_arc(pos, pulse_r, 0.0, TAU, 28, Color(0.20, 0.98, 1.0, pulse_alpha), 1.8, true)

	# 3. Ikon panah arah Player (kontras tinggi agar tetap jelas meski di atas tombol kamera)
	var perp := Vector2(-dir_2d.y, dir_2d.x)
	var arrow := PackedVector2Array([
		pos + dir_2d * 8.5,
		pos - dir_2d * 5.5 + perp * 6.0,
		pos - dir_2d * 2.5,
		pos - dir_2d * 5.5 - perp * 6.0,
	])
	# Outline gelap untuk keterbacaan di atas warna apa pun
	var arrow_loop := PackedVector2Array([arrow[0], arrow[1], arrow[2], arrow[3], arrow[0]])
	_tracker_overlay.draw_polyline(arrow_loop, Color(0.0, 0.06, 0.08, 0.95), 3.2, true)
	_tracker_overlay.draw_colored_polygon(arrow, Color(0.30, 0.98, 1.0, 1.0))
	_tracker_overlay.draw_circle(pos, 2.2, Color(0.92, 1.0, 1.0, 1.0))
