extends Control
## Night 5 Free-Roaming Hide & Seek HUD.

@export_group("Warna & Styling")
@export var ink_color: Color = Color("091013e6")
@export var pale_color: Color = Color("d3e2d8")
@export var ready_color: Color = Color("84e6bd")
@export var alert_color: Color = Color("ffb348")
@export var danger_color: Color = Color("ff6042")

var siege: OfficeSiege
var _refresh := 0.0


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_refresh -= delta
	if _refresh <= 0.0:
		_refresh = 0.05
		queue_redraw()


func _draw() -> void:
	if not is_instance_valid(siege) or Game.state != Game.S.PLAYING:
		return
	var font := get_theme_default_font()

	if not siege.boss_active:
		var center := Vector2(size.x * 0.5 - 260, 34)
		var line := "HIDE & SEEK MALAM 5   /   SISA %d/%d TENTARA" % [siege.troops_left, siege.total_troops]
		draw_rect(Rect2(center, Vector2(520, 62)), ink_color)
		draw_rect(Rect2(center, Vector2(4, 62)), alert_color)
		draw_string(font, center + Vector2(0, 26), line, HORIZONTAL_ALIGNMENT_CENTER, 520, 20, alert_color)
		draw_string(font, center + Vector2(0, 50), "IKUTI SUARA MEREKA DI GEDUNG   /   [%s] CCTV" % Game.hint(&"camera_toggle"), HORIZONTAL_ALIGNMENT_CENTER, 520, 15, pale_color)

	var pos := Vector2(36, size.y - 114)
	draw_rect(Rect2(pos, Vector2(332, 68)), ink_color)
	var minutes := int(Game.elapsed * 360.0 / maxf(Game.get_night_length(), 1.0))
	var clock := "%02d:%02d" % [12 if minutes < 60 else minutes / 60, minutes % 60]
	draw_string(font, pos + Vector2(16, 25), "MALAM 5  %s   DAYA %3d%%" % [clock, ceili(Game.power)], HORIZONTAL_ALIGNMENT_LEFT, -1, 19, pale_color)
	var hp := ceili(Game.player_hp)
	var hp_col := danger_color if hp <= 35 else ready_color
	draw_string(font, pos + Vector2(16, 52), "HP %3d" % hp, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, hp_col)
	draw_rect(Rect2(pos + Vector2(112, 40), Vector2(200, 9)), Color("343b3b"))
	draw_rect(Rect2(pos + Vector2(112, 40), Vector2(hp * 2, 9)), hp_col)

	var hint := ""
	if Game.elapsed < 10.0 and not siege.boss_active:
		hint = "Jelajahi gedung dan cari semua tentara dari suara mereka."
	elif siege.boss_active and Game.elapsed - siege.boss_started_at < 5.0:
		hint = "SEMUA TENTARA HABIS  /  PRABOWO MEMBURUMU!"
	if not hint.is_empty():
		draw_string_outline(font, Vector2(0, size.y - 80), hint, HORIZONTAL_ALIGNMENT_CENTER, size.x, 23, 7, Color.BLACK)
		draw_string(font, Vector2(0, size.y - 80), hint, HORIZONTAL_ALIGNMENT_CENTER, size.x, 23, alert_color)
