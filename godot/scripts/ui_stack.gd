extends CanvasLayer
class_name UIStack
## Tumpukan layar menu (game-ui-ux + godot-ui-control): hanya layar teratas menerima input/fokus, lengkap nuansa CRT.

const MENU_FNAF_BG_SHADER := preload("res://shaders/menu_fnaf_bg.gdshader")

const CRT_SHADER := """
shader_type canvas_item;
float h(vec2 p){ return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void fragment(){
	float scan = step(0.5, fract(UV.y * 270.0)) * 0.11;
	float noise = h(UV * vec2(640.0, 360.0) + vec2(TIME * 41.0, TIME * 19.0)) * 0.085;
	float glitch = step(0.994, h(vec2(floor(UV.y * 32.0), floor(TIME * 6.0)))) * 0.10;
	float vig = smoothstep(0.38, 0.98, distance(UV, vec2(0.5))) * 0.42;
	COLOR = vec4(vec3(noise + glitch), clamp(scan + noise + glitch + vig, 0.0, 0.62));
}
"""

signal changed

var stack: Array[Control] = []
var ui_theme: Theme
var _focus_memory := {}
var _blip_sfx: AudioStreamPlayer


func _ready() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	ui_theme = load("res://ui/theme.tres") as Theme
	if ui_theme == null:
		ui_theme = Theme.new()
	_blip_sfx = AudioStreamPlayer.new()
	_blip_sfx.bus = &"SFX"
	_blip_sfx.max_polyphony = 3
	_blip_sfx.stream = load("res://assets/audio/clicksoundeffect.mp3") as AudioStream
	_blip_sfx.volume_db = -12.0
	add_child(_blip_sfx)


# ---------- Stack ----------
func push(screen: Control) -> void:
	if not stack.is_empty():
		var below: Control = stack.back()
		_focus_memory[below] = get_viewport().gui_get_focus_owner()
		_set_active(below, false)
		below.visible = false
	screen.theme = ui_theme
	stack.append(screen)
	add_child(screen)
	_set_active(screen, true)
	_focus_first.call_deferred(screen)
	changed.emit()

func pop() -> void:
	if stack.is_empty():
		return
	var top: Control = stack.pop_back()
	_focus_memory.erase(top)
	top.queue_free()
	if not stack.is_empty():
		var t: Control = stack.back()
		t.visible = true
		_set_active(t, true)
		var f: Control = _focus_memory.get(t)
		if is_instance_valid(f):
			f.grab_focus.call_deferred()
		else:
			_focus_first.call_deferred(t)
	changed.emit()

func clear() -> void:
	while not stack.is_empty():
		var top: Control = stack.pop_back()
		top.queue_free()
	_focus_memory.clear()
	changed.emit()

func is_empty() -> bool:
	return stack.is_empty()

func _set_active(s: Control, on: bool) -> void:
	s.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED if on else Control.FOCUS_BEHAVIOR_DISABLED
	s.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED if on else Control.MOUSE_BEHAVIOR_DISABLED

func _find_focusable(n: Node) -> Control:
	if n is Control:
		var c: Control = n
		if c.focus_mode != Control.FOCUS_NONE and c.is_visible_in_tree():
			if not (c is BaseButton and (c as BaseButton).disabled):
				return c
	for ch in n.get_children():
		var r := _find_focusable(ch)
		if r:
			return r
	return null

func _focus_first(screen: Control) -> void:
	if not is_instance_valid(screen):
		return
	var f := _find_focusable(screen)
	if f:
		f.grab_focus()

func _unhandled_input(event: InputEvent) -> void:
	if stack.is_empty():
		return
	var top: Control = stack.back()
	if event.is_action_pressed(&"ui_cancel") and top.has_meta("on_cancel"):
		(top.get_meta("on_cancel") as Callable).call()
		get_viewport().set_input_as_handled()
		return
	# Jangan pernah biarkan layar tanpa fokus (mouse bisa melepasnya).
	if get_viewport().gui_get_focus_owner() == null:
		for a in [&"ui_up", &"ui_down", &"ui_left", &"ui_right", &"ui_accept"]:
			if event.is_action_pressed(a):
				_focus_first(top)
				get_viewport().set_input_as_handled()
				return


func _wire_fnaf_btn(b: Button, base_text: String, danger: bool = false) -> void:
	b.text = "   " + base_text
	if danger and not b.disabled:
		b.add_theme_color_override("font_color", Color(1.0, 0.34, 0.34))
		b.add_theme_color_override("font_hover_color", Color(1.0, 0.6, 0.6))
		b.add_theme_color_override("font_focus_color", Color(1.0, 0.45, 0.45))
	var hi := func() -> void:
		if not b.disabled:
			b.text = ">> " + base_text
	var lo := func() -> void:
		if not b.has_focus():
			b.text = "   " + base_text
	b.focus_entered.connect(func() -> void:
		hi.call()
		if _blip_sfx and is_inside_tree():
			_blip_sfx.pitch_scale = 1.0
			_blip_sfx.play())
	b.focus_exited.connect(func() -> void: b.text = "   " + base_text)
	b.mouse_entered.connect(hi)
	b.mouse_exited.connect(lo)
	b.pressed.connect(func() -> void:
		if _blip_sfx and is_inside_tree():
			_blip_sfx.pitch_scale = 1.25
			_blip_sfx.play())


func _add_crt_overlay(root: Control) -> void:
	var crt := ColorRect.new()
	crt.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	crt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = CRT_SHADER
	var sm := ShaderMaterial.new()
	sm.shader = sh
	crt.material = sm
	root.add_child(crt)


# ---------- Builder layar ----------
## Menu Utama Bergaya Midnight Shift + FNAF Flickering Background (Wowok <-> Jokowi) + Noise.
## Mematuhi /game-ui-ux: murni anchor & container, safe-area inset, fokus gamepad/keyboard penuh.
func make_title_menu(title_top: String, title_bottom: String, subtitle: String, items: Array, bg_main: Texture2D, bg_flicker: Texture2D) -> Control:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# 1. Background FNAF Flicker (Wowok <-> Jokowi + Static Noise Shader)
	var bg_mat := ShaderMaterial.new()
	bg_mat.shader = MENU_FNAF_BG_SHADER
	if bg_flicker != null:
		bg_mat.set_shader_parameter("alt_tex", bg_flicker)
	bg_mat.set_shader_parameter("flicker_mix", 0.0)
	bg_mat.set_shader_parameter("glitch_burst", 0.0)
	bg_mat.set_shader_parameter("noise_strength", 0.15)
	bg_mat.set_shader_parameter("scanline_strength", 0.16)
	bg_mat.set_shader_parameter("vignette_strength", 0.80)

	var bg_rect := TextureRect.new()
	bg_rect.texture = bg_main
	bg_rect.material = bg_mat
	bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bg_rect)

	# Timer FNAF Flicker acak (sesekali glitch & berganti singkat ke foto close-up Jokowi)
	if bg_flicker != null:
		_attach_fnaf_flicker_loop(root, bg_mat)

	# 2. Safe-Area Margin Container (responsif 16:9, ultrawide, dan layar kecil)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_safe_margin(margin, 88, 52)
	root.add_child(margin)

	var stage := Control.new()
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(stage)

	# 3. Navigasi Kiri Frameless ala Midnight Shift (tanpa kotak tombol kaku!)
	var nav_col := VBoxContainer.new()
	nav_col.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	nav_col.grow_vertical = Control.GROW_DIRECTION_BOTH
	nav_col.alignment = BoxContainer.ALIGNMENT_CENTER
	nav_col.add_theme_constant_override("separation", 10)
	stage.add_child(nav_col)

	var empty_sb := StyleBoxEmpty.new()
	for it in items:
		var b := Button.new()
		b.flat = true
		b.custom_minimum_size = Vector2(460, 58)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.disabled = bool(it.get("disabled", false))
		for st_name in ["normal", "hover", "pressed", "focus", "disabled"]:
			b.add_theme_stylebox_override(st_name, empty_sb)
		b.add_theme_font_size_override("font_size", 42)
		b.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.92))
		b.add_theme_constant_override("outline_size", 7)
		b.add_theme_constant_override("shadow_outline_size", 6)
		_wire_midnight_btn(b, String(it.text), bool(it.get("danger", false)))
		b.pressed.connect(it.cb)
		nav_col.add_child(b)

	# 4. Blok Judul Kanan Atas ala MIDNIGHT SHIFT (2 baris bold + aksen garis merah darah)
	var title_box := VBoxContainer.new()
	title_box.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	title_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	title_box.offset_top = 26
	title_box.offset_right = -12
	title_box.add_theme_constant_override("separation", 2)
	title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(title_box)

	var l_top := Label.new()
	l_top.text = title_top
	l_top.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l_top.add_theme_font_size_override("font_size", 84)
	l_top.add_theme_color_override("font_color", Color(0.95, 0.93, 0.90))
	l_top.add_theme_color_override("font_outline_color", Color(0.05, 0.01, 0.01, 0.95))
	l_top.add_theme_color_override("font_shadow_color", Color(0.68, 0.05, 0.05, 0.85))
	l_top.add_theme_constant_override("outline_size", 10)
	l_top.add_theme_constant_override("shadow_offset_x", 0)
	l_top.add_theme_constant_override("shadow_offset_y", 5)
	l_top.add_theme_constant_override("shadow_outline_size", 14)
	title_box.add_child(l_top)

	var slash := ColorRect.new()
	slash.custom_minimum_size = Vector2(420, 3)
	slash.size_flags_horizontal = Control.SIZE_SHRINK_END
	slash.color = Color(0.82, 0.08, 0.08, 0.92)
	slash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_box.add_child(slash)

	var l_bot := Label.new()
	l_bot.text = title_bottom
	l_bot.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l_bot.add_theme_font_size_override("font_size", 92)
	l_bot.add_theme_color_override("font_color", Color(0.98, 0.96, 0.94))
	l_bot.add_theme_color_override("font_outline_color", Color(0.05, 0.01, 0.01, 0.95))
	l_bot.add_theme_color_override("font_shadow_color", Color(0.75, 0.04, 0.04, 0.9))
	l_bot.add_theme_constant_override("outline_size", 10)
	l_bot.add_theme_constant_override("shadow_offset_x", 0)
	l_bot.add_theme_constant_override("shadow_offset_y", 5)
	l_bot.add_theme_constant_override("shadow_outline_size", 16)
	title_box.add_child(l_bot)

	if false and subtitle != "":
		var l_sub := Label.new()
		l_sub.text = subtitle.to_upper()
		l_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		l_sub.add_theme_font_size_override("font_size", 19)
		l_sub.add_theme_color_override("font_color", Color(0.72, 0.66, 0.66, 0.88))
		l_sub.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
		l_sub.add_theme_constant_override("outline_size", 5)
		title_box.add_child(l_sub)

	# 5. Footer Minimalis di Tengah Bawah (seperti referensi Midnight Shift)
	var footer := Label.new()
	footer.text = "v2.1.0 REMAKE  |  FIVE NIGHTS AT WOWOK  |  GODOT 4.7"
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	footer.grow_vertical = Control.GROW_DIRECTION_BEGIN
	footer.add_theme_font_size_override("font_size", 18)
	footer.add_theme_color_override("font_color", Color(0.58, 0.60, 0.62, 0.82))
	footer.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	footer.add_theme_constant_override("outline_size", 4)
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(footer)

	# 6. Overlay Noise & Scanline tipis di atas seluruh UI agar teks menyatu dengan monitor CRT
	_add_crt_overlay(root)
	return root


func _wire_midnight_btn(b: Button, base_text: String, danger: bool = false) -> void:
	var col_idle := Color(0.84, 0.22, 0.22) if danger else Color(0.56, 0.58, 0.62)
	var col_focus := Color(1.0, 0.42, 0.38) if danger else Color(0.98, 0.97, 0.94)
	var col_disabled := Color(0.28, 0.29, 0.32)

	b.add_theme_color_override("font_color", col_idle)
	b.add_theme_color_override("font_hover_color", col_focus)
	b.add_theme_color_override("font_focus_color", col_focus)
	b.add_theme_color_override("font_pressed_color", Color(1.0, 1.0, 1.0))
	b.add_theme_color_override("font_disabled_color", col_disabled)
	b.text = "  " + base_text

	var set_hi := func() -> void:
		if not b.disabled:
			b.text = "› " + base_text
			b.add_theme_color_override("font_color", col_focus)
	var set_lo := func() -> void:
		if not b.has_focus():
			b.text = "  " + base_text
			b.add_theme_color_override("font_color", col_idle)

	b.focus_entered.connect(func() -> void:
		set_hi.call()
		if _blip_sfx and is_inside_tree():
			_blip_sfx.pitch_scale = 0.95
			_blip_sfx.play())
	b.focus_exited.connect(func() -> void:
		b.text = "  " + base_text
		b.add_theme_color_override("font_color", col_idle))
	b.mouse_entered.connect(func() -> void:
		if not b.disabled:
			b.grab_focus()
			set_hi.call())
	b.mouse_exited.connect(set_lo)
	b.pressed.connect(func() -> void:
		if _blip_sfx and is_inside_tree():
			_blip_sfx.pitch_scale = 1.2
			_blip_sfx.play())


func _attach_fnaf_flicker_loop(root: Control, bg_mat: ShaderMaterial) -> void:
	var timer := Timer.new()
	timer.one_shot = true
	root.add_child(timer)
	var schedule_next := func() -> void:
		if is_instance_valid(timer):
			timer.start(randf_range(2.4, 5.8))
	timer.timeout.connect(func() -> void:
		if not is_instance_valid(root) or not root.is_inside_tree():
			return
		# Pola kedipan FNAF: 1 atau 2 kedipan singkat glitch + foto Jokowi lalu kembali ke Wowok
		var pulses := 2 if randf() < 0.45 else 1
		var tw := root.create_tween()
		for p in pulses:
			var hold := randf_range(0.07, 0.19)
			tw.tween_callback(func() -> void:
				bg_mat.set_shader_parameter("glitch_burst", randf_range(0.75, 1.0))
				bg_mat.set_shader_parameter("flicker_mix", 1.0))
			tw.tween_interval(hold)
			tw.tween_callback(func() -> void:
				bg_mat.set_shader_parameter("glitch_burst", 0.35 if p < pulses - 1 else 0.0)
				bg_mat.set_shader_parameter("flicker_mix", 0.0))
			if p < pulses - 1:
				tw.tween_interval(randf_range(0.05, 0.11))
		tw.tween_callback(schedule_next))
	timer.call_deferred("start", randf_range(1.6, 3.2))


## items: [{text: String, cb: Callable, disabled: bool, danger: bool}]
## Menggunakan template seragam bergaya Midnight Shift (frameless kiri, judul kanan atas, footer bawah, CRT noise).
func make_menu(title: String, subtitle: String, items: Array, bg: Texture2D = null, on_cancel: Callable = Callable()) -> Control:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if bg:
		var tr := TextureRect.new()
		tr.texture = bg
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(tr)
	var dim := ColorRect.new()
	dim.color = Color(0.01, 0.01, 0.015, 0.68 if bg else 0.86)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_safe_margin(margin, 88, 52)
	root.add_child(margin)

	var stage := Control.new()
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(stage)

	# Navigasi Kiri Frameless ala Midnight Shift
	var nav_col := VBoxContainer.new()
	nav_col.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	nav_col.grow_vertical = Control.GROW_DIRECTION_BOTH
	nav_col.alignment = BoxContainer.ALIGNMENT_CENTER
	nav_col.add_theme_constant_override("separation", 10)
	stage.add_child(nav_col)

	var empty_sb := StyleBoxEmpty.new()
	for it in items:
		var b := Button.new()
		b.flat = true
		b.custom_minimum_size = Vector2(460, 58)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.disabled = bool(it.get("disabled", false))
		for st_name in ["normal", "hover", "pressed", "focus", "disabled"]:
			b.add_theme_stylebox_override(st_name, empty_sb)
		b.add_theme_font_size_override("font_size", 42)
		b.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.92))
		b.add_theme_constant_override("outline_size", 7)
		b.add_theme_constant_override("shadow_outline_size", 6)
		_wire_midnight_btn(b, String(it.text), bool(it.get("danger", false)))
		b.pressed.connect(it.cb)
		nav_col.add_child(b)

	# Blok Judul Kanan Atas ala Midnight Shift (pecah 2 baris jika ada spasi / newline)
	var title_box := VBoxContainer.new()
	title_box.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	title_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	title_box.offset_top = 26
	title_box.offset_right = -12
	title_box.add_theme_constant_override("separation", 4)
	title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(title_box)

	var title_lines := title.split("\n", false)
	if title_lines.size() == 1 and title.contains(" ") and title.length() > 10:
		var parts := title.split(" ", false)
		var mid := int(ceili(float(parts.size()) * 0.5))
		title_lines = PackedStringArray([
			" ".join(parts.slice(0, mid)),
			" ".join(parts.slice(mid)),
		])

	for i in title_lines.size():
		var lt := Label.new()
		lt.text = title_lines[i]
		lt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		lt.add_theme_font_size_override("font_size", 82 if i == 0 else 88)
		lt.add_theme_color_override("font_color", Color(0.96, 0.94, 0.91))
		lt.add_theme_color_override("font_outline_color", Color(0.05, 0.01, 0.01, 0.95))
		lt.add_theme_color_override("font_shadow_color", Color(0.72, 0.05, 0.05, 0.88))
		lt.add_theme_constant_override("outline_size", 10)
		lt.add_theme_constant_override("shadow_offset_x", 0)
		lt.add_theme_constant_override("shadow_offset_y", 5)
		lt.add_theme_constant_override("shadow_outline_size", 14)
		title_box.add_child(lt)
		if i == 0:
			var slash := ColorRect.new()
			slash.custom_minimum_size = Vector2(360, 3)
			slash.size_flags_horizontal = Control.SIZE_SHRINK_END
			slash.color = Color(0.82, 0.08, 0.08, 0.92)
			slash.mouse_filter = Control.MOUSE_FILTER_IGNORE
			title_box.add_child(slash)

	if false and subtitle != "":
		var s := Label.new()
		s.text = subtitle.to_upper()
		s.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		s.add_theme_font_size_override("font_size", 20)
		s.add_theme_color_override("font_color", Color(0.74, 0.68, 0.68, 0.9))
		s.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
		s.add_theme_constant_override("outline_size", 5)
		title_box.add_child(s)

	# Footer Minimalis di Tengah Bawah
	var footer := Label.new()
	footer.text = "v2.1.0 REMAKE  |  FIVE NIGHTS AT WOWOK  |  GODOT 4.7"
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	footer.grow_vertical = Control.GROW_DIRECTION_BEGIN
	footer.add_theme_font_size_override("font_size", 18)
	footer.add_theme_color_override("font_color", Color(0.58, 0.60, 0.62, 0.82))
	footer.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	footer.add_theme_constant_override("outline_size", 4)
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(footer)

	_add_crt_overlay(root)

	if on_cancel.is_valid():
		root.set_meta("on_cancel", on_cancel)
	return root


## Layar Game Over bergaya analog-horror: poster entitas full-bleed (crop) + static CRT + Slam & Typewriter.
func make_death_screen(entity_name: String, directive: String, subtitle: String, items: Array, poster: Texture2D = null) -> Control:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.theme = ui_theme

	var poster_mat: ShaderMaterial = null
	if poster != null:
		poster_mat = ShaderMaterial.new()
		poster_mat.shader = MENU_FNAF_BG_SHADER
		poster_mat.set_shader_parameter("alt_tex", poster)
		poster_mat.set_shader_parameter("flicker_mix", 0.0)
		poster_mat.set_shader_parameter("glitch_burst", 0.85)
		poster_mat.set_shader_parameter("noise_strength", 0.26)
		poster_mat.set_shader_parameter("scanline_strength", 0.20)
		poster_mat.set_shader_parameter("vignette_strength", 0.82)

		var bg_rect := TextureRect.new()
		bg_rect.texture = poster
		bg_rect.material = poster_mat
		bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		bg_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(bg_rect)

	var dim := ColorRect.new()
	dim.color = Color(0.01, 0.01, 0.015, 0.34 if poster != null else 0.86)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)

	# 1 kilatan tint merah halus (1x settle, aman fotosensitivitas WCAG)
	var hit_tint := ColorRect.new()
	hit_tint.color = Color(0.75, 0.04, 0.04, 0.18)
	hit_tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hit_tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(hit_tint)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_safe_margin(margin, 88, 52)
	root.add_child(margin)

	var stage := Control.new()
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(stage)

	# Navigasi kiri frameless (fade-in setelah 0.28s + guard anti salah klik 0.35s)
	var nav_col := VBoxContainer.new()
	nav_col.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	nav_col.grow_vertical = Control.GROW_DIRECTION_BOTH
	nav_col.alignment = BoxContainer.ALIGNMENT_CENTER
	nav_col.add_theme_constant_override("separation", 10)
	nav_col.modulate.a = 0.0
	stage.add_child(nav_col)

	var ready_at_ms := Time.get_ticks_msec() + 350
	var empty_sb := StyleBoxEmpty.new()
	for it in items:
		var b := Button.new()
		b.flat = true
		b.custom_minimum_size = Vector2(460, 58)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.disabled = bool(it.get("disabled", false))
		for st_name in ["normal", "hover", "pressed", "focus", "disabled"]:
			b.add_theme_stylebox_override(st_name, empty_sb)
		b.add_theme_font_size_override("font_size", 42)
		b.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.92))
		b.add_theme_constant_override("outline_size", 7)
		b.add_theme_constant_override("shadow_outline_size", 6)
		_wire_midnight_btn(b, String(it.text), bool(it.get("danger", false)))
		var cb: Callable = it.cb
		b.pressed.connect(func() -> void:
			if Time.get_ticks_msec() < ready_at_ms:
				return
			cb.call())
		nav_col.add_child(b)

	# Blok judul kanan-atas dengan lebar terkunci & autowrap agar tidak pernah terpotong di tepi kanan
	var title_box := VBoxContainer.new()
	title_box.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	title_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	title_box.offset_left = -760
	title_box.offset_top = 26
	title_box.offset_right = -12
	title_box.custom_minimum_size = Vector2(748, 0)
	title_box.add_theme_constant_override("separation", 6)
	title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(title_box)

	var l_name := Label.new()
	l_name.text = entity_name.to_upper()
	l_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l_name.add_theme_font_size_override("font_size", 90)
	l_name.add_theme_color_override("font_color", Color(0.98, 0.95, 0.93))
	l_name.add_theme_color_override("font_outline_color", Color(0.05, 0.01, 0.01, 0.95))
	l_name.add_theme_color_override("font_shadow_color", Color(0.76, 0.04, 0.04, 0.92))
	l_name.add_theme_constant_override("outline_size", 10)
	l_name.add_theme_constant_override("shadow_offset_x", 0)
	l_name.add_theme_constant_override("shadow_offset_y", 5)
	l_name.add_theme_constant_override("shadow_outline_size", 16)
	l_name.modulate.a = 0.0
	title_box.add_child(l_name)

	var slash := ColorRect.new()
	slash.custom_minimum_size = Vector2(420, 4)
	slash.size_flags_horizontal = Control.SIZE_SHRINK_END
	slash.color = Color(0.86, 0.08, 0.08, 0.95)
	slash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_box.add_child(slash)

	var l_tip := Label.new()
	var tip_upper := directive.to_upper()
	l_tip.text = tip_upper
	l_tip.visible_characters = 0
	l_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l_tip.custom_minimum_size = Vector2(740, 0)
	l_tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l_tip.add_theme_font_size_override("font_size", 34)
	l_tip.add_theme_color_override("font_color", Color(1.0, 0.84, 0.80))
	l_tip.add_theme_color_override("font_outline_color", Color(0.05, 0.01, 0.01, 0.95))
	l_tip.add_theme_color_override("font_shadow_color", Color(0.62, 0.04, 0.04, 0.82))
	l_tip.add_theme_constant_override("outline_size", 8)
	l_tip.add_theme_constant_override("shadow_offset_x", 0)
	l_tip.add_theme_constant_override("shadow_offset_y", 3)
	l_tip.add_theme_constant_override("shadow_outline_size", 10)
	title_box.add_child(l_tip)

	var l_sub: Label = null
	if false and subtitle != "":
		l_sub = Label.new()
		l_sub.text = subtitle.to_upper()
		l_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		l_sub.add_theme_font_size_override("font_size", 19)
		l_sub.add_theme_color_override("font_color", Color(0.70, 0.65, 0.65, 0.88))
		l_sub.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
		l_sub.add_theme_constant_override("outline_size", 5)
		l_sub.modulate.a = 0.0
		title_box.add_child(l_sub)

	# Footer Minimalis di Tengah Bawah
	var footer := Label.new()
	footer.text = "v2.1.0 REMAKE  |  FIVE NIGHTS AT WOWOK  |  GODOT 4.7"
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	footer.grow_vertical = Control.GROW_DIRECTION_BEGIN
	footer.add_theme_font_size_override("font_size", 18)
	footer.add_theme_color_override("font_color", Color(0.58, 0.60, 0.62, 0.82))
	footer.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	footer.add_theme_constant_override("outline_size", 4)
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(footer)

	_add_crt_overlay(root)

	# Audio slam bass & ketikan terminal (real-time, menempel pada root sehingga ikut dibersihkan)
	var slam_sfx := AudioStreamPlayer.new()
	slam_sfx.bus = &"SFX"
	slam_sfx.stream = load("res://assets/audio/sfx/ui_slam.mp3") as AudioStream
	slam_sfx.volume_db = -3.0
	root.add_child(slam_sfx)

	var tick_sfx := AudioStreamPlayer.new()
	tick_sfx.bus = &"SFX"
	tick_sfx.max_polyphony = 4
	tick_sfx.stream = load("res://assets/audio/clicksoundeffect.mp3") as AudioStream
	tick_sfx.volume_db = -11.5
	root.add_child(tick_sfx)

	# Jalankan urutan /game-feel Slam + Micro-Shake + Slash Sweep + Typewriter (real-time tween)
	root.ready.connect(func() -> void:
		await root.get_tree().process_frame
		if not is_instance_valid(root):
			return

		# Set pivot kanan untuk slam & slash sweep setelah ukuran layout terhitung
		l_name.pivot_offset = Vector2(l_name.size.x, l_name.size.y * 0.5)
		l_name.scale = Vector2(1.24, 0.88)
		slash.pivot_offset = Vector2(slash.size.x, slash.size.y * 0.5)
		slash.scale = Vector2(0.0, 1.0)

		var base_title_pos := title_box.position
		var shake_amp := 8.0 * clampf(Game.shake_strength, 0.0, 1.0)

		# 1. Bass slam + nama entitas menghantam masuk dengan overshoot + settle tint merah & static burst
		slam_sfx.play()
		var tw := root.create_tween().set_ignore_time_scale(true)
		tw.set_parallel(true)
		tw.tween_property(l_name, "modulate:a", 1.0, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(l_name, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(hit_tint, "color:a", 0.0, 0.34).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(slash, "scale:x", 1.0, 0.22).set_delay(0.06).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
		if poster_mat != null:
			tw.tween_method(func(g: float) -> void: poster_mat.set_shader_parameter("glitch_burst", g), 0.85, 0.0, 0.45).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)

		# 2. Micro-shake sinus meluruh pada blok judul (menghormati shake_strength, selalu kembali ke base_title_pos)
		if shake_amp > 0.05:
			tw.tween_method(func(p: float) -> void:
				var d := (1.0 - p) * (1.0 - p) * shake_amp
				var ang := p * 26.0
				title_box.position = base_title_pos + Vector2(sin(ang * 1.7) * d, cos(ang * 2.3) * d * 0.65),
				0.0, 1.0, 0.24)

		# 3. Typewriter cepat untuk kalimat peringatan + bunyi ketikan terminal
		var total_chars := tip_upper.length()
		var last_char := [0]
		tw.tween_method(func(v: float) -> void:
			var c := int(round(v))
			if c != last_char[0]:
				l_tip.visible_characters = c
				if c > last_char[0] and (c % 2 == 1 or c == total_chars) and tip_upper.substr(maxi(0, c - 1), 1) != " ":
					tick_sfx.pitch_scale = randf_range(0.92, 1.08)
					tick_sfx.play()
				last_char[0] = c,
			0.0, float(total_chars), clampf(float(total_chars) * 0.026, 0.24, 0.48)).set_delay(0.16)

		# 4. Subtitle & tombol navigasi fade-in bersih
		if l_sub != null:
			tw.tween_property(l_sub, "modulate:a", 1.0, 0.24).set_delay(0.32).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(nav_col, "modulate:a", 1.0, 0.26).set_delay(0.28).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

		# Pastikan semua transform kembali persis ke posisi rest setelah animasi selesai
		tw.chain().tween_callback(func() -> void:
			if is_instance_valid(l_name):
				l_name.scale = Vector2.ONE
			if is_instance_valid(slash):
				slash.scale = Vector2.ONE
			if is_instance_valid(title_box):
				title_box.position = base_title_pos
			if is_instance_valid(l_tip):
				l_tip.visible_characters = -1))

	return root

func make_settings(on_back: Callable) -> Control:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.88)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	_add_crt_overlay(root)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_safe_margin(margin, 96, 36)
	root.add_child(margin)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 11)
	margin.add_child(col)

	var t := Label.new()
	t.text = "PENGATURAN"
	t.add_theme_font_size_override("font_size", 58)
	t.add_theme_color_override("font_color", Color(0.9, 0.12, 0.12))
	col.add_child(t)

	_preset_row(col)
	_slider_row(col, "Volume Utama", 0.0, 1.0, Game.master_volume, func(v: float) -> void:
		Game.master_volume = v
		Game.apply_audio())
	_slider_row(col, "Volume Musik", 0.0, 1.0, Game.music_volume, func(v: float) -> void:
		Game.music_volume = v
		Game.apply_audio())
	_slider_row(col, "Efek Suara & Suara", 0.0, 1.0, Game.sfx_volume, func(v: float) -> void:
		Game.sfx_volume = v
		Game.apply_audio())
	_slider_row(col, "Sensitivitas Mouse", 0.0005, 0.006, Game.mouse_sens, func(v: float) -> void:
		Game.mouse_sens = v)
	_slider_row(col, "Goyangan Kamera (VHS)", 0.0, 1.5, Game.shake_strength, func(v: float) -> void:
		Game.shake_strength = v)

	var flash_row := HBoxContainer.new()
	flash_row.add_theme_constant_override("separation", 18)
	col.add_child(flash_row)
	var fl_lbl := Label.new()
	fl_lbl.text = "Kurangi Kedipan (Fotosensitif)"
	fl_lbl.custom_minimum_size = Vector2(320, 0)
	fl_lbl.add_theme_font_size_override("font_size", 22)
	flash_row.add_child(fl_lbl)
	var fl_btn := CheckButton.new()
	fl_btn.button_pressed = Game.reduce_flashing
	fl_btn.text = "AKTIF" if Game.reduce_flashing else "MATI"
	fl_btn.toggled.connect(func(on: bool) -> void:
		fl_btn.text = "AKTIF" if on else "MATI"
		Game.set_reduce_flashing(on))
	flash_row.add_child(fl_btn)

	var back := Button.new()
	back.custom_minimum_size = Vector2(560, 58)
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	back.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_wire_fnaf_btn(back, "KEMBALI")
	back.pressed.connect(on_back)
	col.add_child(back)
	root.set_meta("on_cancel", on_back)
	return root

func _preset_row(parent: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	var l := Label.new()
	l.text = "Kualitas Grafis"
	l.custom_minimum_size = Vector2(360, 0)
	l.add_theme_font_size_override("font_size", 26)
	row.add_child(l)
	var names := ["RENDAH (75%)", "SEIMBANG (90%)", "TINGGI (100%)"]
	var btns: Array[Button] = []
	var refresh := func() -> void:
		for i in btns.size():
			var active := (Game.graphics_preset == i)
			btns[i].text = ("[ " + names[i] + " ]") if active else names[i]
			btns[i].modulate = Color(1.0, 0.92, 0.38) if active else Color(0.75, 0.78, 0.8)
	for i in 3:
		var b := Button.new()
		b.custom_minimum_size = Vector2(180, 44)
		b.add_theme_font_size_override("font_size", 18)
		b.pressed.connect(func() -> void:
			if _blip_sfx and is_inside_tree():
				_blip_sfx.pitch_scale = 1.15
				_blip_sfx.play()
			Game.set_graphics_preset(i)
			refresh.call())
		btns.append(b)
		row.add_child(b)
	refresh.call()
	parent.add_child(row)

func _slider_row(parent: Control, label: String, lo: float, hi: float, val: float, cb: Callable) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	var l := Label.new()
	l.text = label
	l.custom_minimum_size = Vector2(360, 0)
	l.add_theme_font_size_override("font_size", 26)
	row.add_child(l)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = (hi - lo) / 40.0
	s.value = val
	s.custom_minimum_size = Vector2(440, 38)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.value_changed.connect(func(v: float) -> void:
		cb.call(v)
		Game.save_settings())
	row.add_child(s)
	parent.add_child(row)

## Inset area aman (hanya perangkat mobile yang melaporkan nilai nyata) + margin dasar.
func _safe_margin(m: MarginContainer, base_x: int, base_y: int) -> void:
	var apply := func() -> void:
		var safe := Rect2(DisplayServer.get_display_safe_area())
		var win := Rect2(Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size()))
		var inner := safe.intersection(win)
		var l := 0
		var t := 0
		var r := 0
		var b := 0
		if win.size.x > 0.0 and win.size.y > 0.0 and inner.size.x > 0.0:
			var k := get_viewport().get_visible_rect().size / win.size
			l = int(maxf(0.0, inner.position.x - win.position.x) * k.x)
			t = int(maxf(0.0, inner.position.y - win.position.y) * k.y)
			r = int(maxf(0.0, win.end.x - inner.end.x) * k.x)
			b = int(maxf(0.0, win.end.y - inner.end.y) * k.y)
		m.add_theme_constant_override("margin_left", base_x + l)
		m.add_theme_constant_override("margin_top", base_y + t)
		m.add_theme_constant_override("margin_right", base_x + r)
		m.add_theme_constant_override("margin_bottom", base_y + b)
	apply.call()
	get_viewport().size_changed.connect(apply)
