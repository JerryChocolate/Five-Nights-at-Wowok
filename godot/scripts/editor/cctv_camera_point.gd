@tool
extends Camera3D
class_name CCTVCameraPoint
## Titik Kamera CCTV di `world.tscn` -> `CCTVCameras` (klik "Preview" di 3D Viewport untuk cek sudut kamera!).

@export var cam_title: String = "CAM / RUANGAN"
@export var cam_short: String = "CAM"
@export var room_center: Vector3 = Vector3.ZERO
@export var room_half_extents: Vector2 = Vector2(10.0, 10.0)
@export var is_ring: bool = false


func _ready() -> void:
	# Fallback migrasi otomatis dari metadata lama jika properti masih default
	if cam_title == "CAM / RUANGAN" and has_meta("cam_title"):
		cam_title = String(get_meta("cam_title", name))
	if cam_short == "CAM" and has_meta("cam_short"):
		cam_short = String(get_meta("cam_short", "CAM"))
	if room_center == Vector3.ZERO and has_meta("room_center"):
		room_center = Vector3(get_meta("room_center", Vector3.ZERO))
	if room_half_extents == Vector2(10.0, 10.0) and has_meta("room_half_extents"):
		room_half_extents = Vector2(get_meta("room_half_extents", Vector2(10.0, 10.0)))
	if not is_ring and has_meta("is_ring"):
		is_ring = bool(get_meta("is_ring", false))
