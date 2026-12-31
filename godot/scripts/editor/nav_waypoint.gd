@tool
extends Marker3D
class_name NavWaypoint
## Titik navigasi & patroli AStar3D (edit langsung di Inspector `world.tscn` -> `NavWaypoints`).

@export var wp_id: int = -1:
	set(v):
		wp_id = v
		_refresh_editor_gizmo()
@export var is_patrol: bool = false:
	set(v):
		is_patrol = v
		_refresh_editor_gizmo()
@export var is_generator: bool = false:
	set(v):
		is_generator = v
		_refresh_editor_gizmo()
@export var connect_to: PackedInt32Array = PackedInt32Array()

var _editor_dot: MeshInstance3D


func _ready() -> void:
	# Fallback migrasi otomatis dari metadata lama jika wp_id belum diset di Inspector
	if wp_id < 0 and has_meta("wp_id"):
		wp_id = int(get_meta("wp_id", -1))
	if not is_patrol and has_meta("is_patrol"):
		is_patrol = bool(get_meta("is_patrol", false))
	if not is_generator and has_meta("is_generator"):
		is_generator = bool(get_meta("is_generator", false))
	if connect_to.is_empty() and has_meta("connect_to"):
		connect_to = get_meta("connect_to", PackedInt32Array())
	if Engine.is_editor_hint():
		_refresh_editor_gizmo()


func _refresh_editor_gizmo() -> void:
	if not Engine.is_editor_hint() or not is_inside_tree():
		return
	if _editor_dot == null or not is_instance_valid(_editor_dot):
		_editor_dot = MeshInstance3D.new()
		_editor_dot.name = "_EditorWaypointDot"
		var sm := SphereMesh.new()
		sm.radius = 0.22
		sm.height = 0.44
		_editor_dot.mesh = sm
		_editor_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_editor_dot)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if is_generator:
		mat.albedo_color = Color(1.0, 0.82, 0.18, 0.9)
	elif is_patrol:
		mat.albedo_color = Color(0.24, 0.86, 0.45, 0.85)
	else:
		mat.albedo_color = Color(0.35, 0.65, 0.95, 0.75)
	_editor_dot.material_override = mat
