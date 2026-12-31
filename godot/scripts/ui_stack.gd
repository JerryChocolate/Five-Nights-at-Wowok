extends CanvasLayer
class_name UIStack
## Tumpukan layar menu (game-ui-ux + godot-ui-control): hanya layar teratas menerima input/fokus.
## Semua layar menu kini berupa scene .tscn nyata di res://scenes/ui/ yang bisa diedit manual di 2D Editor!

const DEFAULT_TITLE_MENU_SCENE := preload("res://scenes/ui/title_menu.tscn")
const DEFAULT_GENERIC_MENU_SCENE := preload("res://scenes/ui/generic_menu.tscn")
const DEFAULT_DEATH_SCREEN_SCENE := preload("res://scenes/ui/death_screen.tscn")
const DEFAULT_SETTINGS_MENU_SCENE := preload("res://scenes/ui/settings_menu.tscn")

@export_group("Scene Layar Menu (.tscn)")
@export var title_menu_scene: PackedScene = DEFAULT_TITLE_MENU_SCENE
@export var generic_menu_scene: PackedScene = DEFAULT_GENERIC_MENU_SCENE
@export var death_screen_scene: PackedScene = DEFAULT_DEATH_SCREEN_SCENE
@export var settings_menu_scene: PackedScene = DEFAULT_SETTINGS_MENU_SCENE

@export_group("Tema & Styling")
@export var ui_theme_override: Theme
@export var custom_blip_sfx: AudioStream
@export var footer_text_override: String = "" ## Kosongkan untuk memakai teks FooterLabel di masing-masing .tscn

signal changed

var stack: Array[Control] = []
var ui_theme: Theme
var _focus_memory := {}
var _blip_sfx: AudioStreamPlayer


func _ready() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	ui_theme = ui_theme_override if ui_theme_override != null else (load("res://ui/theme.tres") as Theme)
	if ui_theme == null:
		ui_theme = Theme.new()
	_blip_sfx = AudioStreamPlayer.new()
	_blip_sfx.bus = &"SFX"
	_blip_sfx.max_polyphony = 3
	var cues: AudioCuesConfig = Game.audio_cues if is_instance_valid(Game) else null
	var click_stream := custom_blip_sfx
	if click_stream == null and cues != null:
		click_stream = cues.ui_click
	if click_stream == null:
		click_stream = load("res://assets/audio/clicksoundeffect.mp3") as AudioStream
	_blip_sfx.stream = click_stream
	_blip_sfx.volume_db = -12.0
	add_child(_blip_sfx)


# ---------- Stack ----------
func push(screen: Control) -> void:
	if not stack.is_empty():
		var below: Control = stack.back()
		_focus_memory[below] = get_viewport().gui_get_focus_owner()
		_set_active(below, false)
		below.visible = false
	if screen.theme == null:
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


func _populate_nav_buttons(nav_col: VBoxContainer, tmpl: Button, items: Array, ready_at_ms: int = 0) -> void:
	if nav_col == null:
		return
	var empty_sb := StyleBoxEmpty.new()
	for it in items:
		var b: Button
		if tmpl != null:
			b = tmpl.duplicate() as Button
			b.visible = true
		else:
			b = Button.new()
			b.flat = true
			b.custom_minimum_size = Vector2(460, 58)
			b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			for st_name in ["normal", "hover", "pressed", "focus", "disabled"]:
				b.add_theme_stylebox_override(st_name, empty_sb)
			b.add_theme_font_size_override("font_size", 42)
			b.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.92))
			b.add_theme_constant_override("outline_size", 7)
		b.disabled = bool(it.get("disabled", false))
		_wire_midnight_btn(b, String(it.text), bool(it.get("danger", false)))
		var cb: Callable = it.cb
		if ready_at_ms > 0:
			b.pressed.connect(func() -> void:
				if Time.get_ticks_msec() < ready_at_ms:
					return
				cb.call())
		else:
			b.pressed.connect(cb)
		nav_col.add_child(b)
	if tmpl != null:
		tmpl.queue_free()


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


# ---------- Builder layar berbasis .tscn ----------
func make_title_menu(title_top: String, title_bottom: String, _subtitle: String, items: Array, bg_main: Texture2D, bg_flicker: Texture2D) -> Control:
	var packed := title_menu_scene if title_menu_scene != null else DEFAULT_TITLE_MENU_SCENE
	var root := packed.instantiate() as Control

	var bg_rect := root.get_node_or_null("%BgRect") as TextureRect
	if bg_rect:
		if bg_main != null:
			bg_rect.texture = bg_main
		var bg_mat := bg_rect.material as ShaderMaterial
		if bg_mat != null:
			bg_mat = bg_mat.duplicate() as ShaderMaterial
			bg_rect.material = bg_mat
			if bg_flicker != null:
				bg_mat.set_shader_parameter("alt_tex", bg_flicker)
				_attach_fnaf_flicker_loop(root, bg_mat)

	var margin := root.get_node_or_null("%SafeMargin") as MarginContainer
	if margin:
		_safe_margin(margin, 88, 52)

	var nav_col := root.get_node_or_null("%NavCol") as VBoxContainer
	var tmpl := root.get_node_or_null("%NavButtonTemplate") as Button
	_populate_nav_buttons(nav_col, tmpl, items)

	var l_top := root.get_node_or_null("%TitleTop") as Label
	if l_top and not title_top.is_empty():
		l_top.text = title_top
	var l_bot := root.get_node_or_null("%TitleBottom") as Label
	if l_bot and not title_bottom.is_empty():
		l_bot.text = title_bottom
	var footer := root.get_node_or_null("%FooterLabel") as Label
	if footer and not footer_text_override.is_empty():
		footer.text = footer_text_override

	return root


func make_menu(title: String, _subtitle: String, items: Array, bg: Texture2D = null, on_cancel: Callable = Callable()) -> Control:
	var packed := generic_menu_scene if generic_menu_scene != null else DEFAULT_GENERIC_MENU_SCENE
	var root := packed.instantiate() as Control

	var bg_rect := root.get_node_or_null("%BgRect") as TextureRect
	var dim := root.get_node_or_null("%DimRect") as ColorRect
	if bg_rect:
		bg_rect.visible = (bg != null)
		if bg != null:
			bg_rect.texture = bg
	if dim:
		dim.color = Color(0.01, 0.01, 0.015, 0.68 if bg != null else 0.86)

	var margin := root.get_node_or_null("%SafeMargin") as MarginContainer
	if margin:
		_safe_margin(margin, 88, 52)

	var nav_col := root.get_node_or_null("%NavCol") as VBoxContainer
	var tmpl := root.get_node_or_null("%NavButtonTemplate") as Button
	_populate_nav_buttons(nav_col, tmpl, items)

	var title_lines := title.split("\n", false)
	if title_lines.size() == 1 and title.contains(" ") and title.length() > 10:
		var parts := title.split(" ", false)
		var mid := int(ceili(float(parts.size()) * 0.5))
		title_lines = PackedStringArray([
			" ".join(parts.slice(0, mid)),
			" ".join(parts.slice(mid)),
		])

	var l_top := root.get_node_or_null("%TitleTop") as Label
	var l_bot := root.get_node_or_null("%TitleBottom") as Label
	if l_top:
		l_top.text = title_lines[0] if title_lines.size() > 0 else title
	if l_bot:
		if title_lines.size() > 1:
			l_bot.text = "\n".join(title_lines.slice(1))
			l_bot.visible = true
		else:
			l_bot.visible = false

	var footer := root.get_node_or_null("%FooterLabel") as Label
	if footer and not footer_text_override.is_empty():
		footer.text = footer_text_override

	if on_cancel.is_valid():
		root.set_meta("on_cancel", on_cancel)
	return root


func make_death_screen(entity_name: String, directive: String, _subtitle: String, items: Array, poster: Texture2D = null) -> Control:
	var packed := death_screen_scene if death_screen_scene != null else DEFAULT_DEATH_SCREEN_SCENE
	var root := packed.instantiate() as Control

	var bg_rect := root.get_node_or_null("%BgRect") as TextureRect
	var dim := root.get_node_or_null("%DimRect") as ColorRect
	var hit_tint := root.get_node_or_null("%HitTint") as ColorRect
	var poster_mat: ShaderMaterial = null
	if bg_rect:
		bg_rect.visible = (poster != null)
		if poster != null:
			bg_rect.texture = poster
			if bg_rect.material is ShaderMaterial:
				poster_mat = (bg_rect.material as ShaderMaterial).duplicate() as ShaderMaterial
				bg_rect.material = poster_mat
				poster_mat.set_shader_parameter("alt_tex", poster)
				poster_mat.set_shader_parameter("glitch_burst", 0.85)
	if dim:
		dim.color = Color(0.01, 0.01, 0.015, 0.34 if poster != null else 0.86)

	var margin := root.get_node_or_null("%SafeMargin") as MarginContainer
	if margin:
		_safe_margin(margin, 88, 52)

	var nav_col := root.get_node_or_null("%NavCol") as VBoxContainer
	var tmpl := root.get_node_or_null("%NavButtonTemplate") as Button
	if nav_col:
		nav_col.modulate.a = 0.0
	var ready_at_ms := Time.get_ticks_msec() + 350
	_populate_nav_buttons(nav_col, tmpl, items, ready_at_ms)

	var title_box := root.get_node_or_null("%TitleBox") as VBoxContainer
	var l_name := root.get_node_or_null("%EntityNameLabel") as Label
	var slash := root.get_node_or_null("%TitleSlash") as ColorRect
	var l_tip := root.get_node_or_null("%DirectiveLabel") as Label
	var slam_sfx := root.get_node_or_null("%SlamSFX") as AudioStreamPlayer
	var tick_sfx := root.get_node_or_null("%TickSFX") as AudioStreamPlayer
	var footer := root.get_node_or_null("%FooterLabel") as Label
	if footer and not footer_text_override.is_empty():
		footer.text = footer_text_override

	if l_name:
		l_name.text = entity_name.to_upper()
		l_name.modulate.a = 0.0
	var tip_upper := directive.to_upper()
	if l_tip:
		l_tip.text = tip_upper
		l_tip.visible_characters = 0

	root.ready.connect(func() -> void:
		await root.get_tree().process_frame
		if not is_instance_valid(root):
			return
		if l_name:
			l_name.pivot_offset = Vector2(l_name.size.x, l_name.size.y * 0.5)
			l_name.scale = Vector2(1.24, 0.88)
		if slash:
			slash.pivot_offset = Vector2(slash.size.x, slash.size.y * 0.5)
			slash.scale = Vector2(0.0, 1.0)

		var base_title_pos := title_box.position if title_box else Vector2.ZERO
		var shake_amp := 8.0 * clampf(Game.shake_strength, 0.0, 1.0)

		if slam_sfx:
			slam_sfx.play()
		var tw := root.create_tween().set_ignore_time_scale(true)
		tw.set_parallel(true)
		if l_name:
			tw.tween_property(l_name, "modulate:a", 1.0, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			tw.tween_property(l_name, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		if hit_tint:
			tw.tween_property(hit_tint, "color:a", 0.0, 0.34).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		if slash:
			tw.tween_property(slash, "scale:x", 1.0, 0.22).set_delay(0.06).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
		if poster_mat != null:
			tw.tween_method(func(g: float) -> void: poster_mat.set_shader_parameter("glitch_burst", g), 0.85, 0.0, 0.45).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)

		if title_box and shake_amp > 0.05:
			tw.tween_method(func(p: float) -> void:
				var d := (1.0 - p) * (1.0 - p) * shake_amp
				var ang := p * 26.0
				title_box.position = base_title_pos + Vector2(sin(ang * 1.7) * d, cos(ang * 2.3) * d * 0.65),
				0.0, 1.0, 0.24)

		if l_tip:
			var total_chars := tip_upper.length()
			var last_char := [0]
			tw.tween_method(func(v: float) -> void:
				var c := int(round(v))
				if c != last_char[0]:
					l_tip.visible_characters = c
					if tick_sfx and c > last_char[0] and (c % 2 == 1 or c == total_chars) and tip_upper.substr(maxi(0, c - 1), 1) != " ":
						tick_sfx.pitch_scale = randf_range(0.92, 1.08)
						tick_sfx.play()
					last_char[0] = c,
				0.0, float(total_chars), clampf(float(total_chars) * 0.026, 0.24, 0.48)).set_delay(0.16)

		if nav_col:
			tw.tween_property(nav_col, "modulate:a", 1.0, 0.26).set_delay(0.28).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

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
	var packed := settings_menu_scene if settings_menu_scene != null else DEFAULT_SETTINGS_MENU_SCENE
	var root := packed.instantiate() as Control

	var margin := root.get_node_or_null("%SafeMargin") as MarginContainer
	if margin:
		_safe_margin(margin, 96, 36)

	var gfx_btns: Array[Button] = [
		root.get_node_or_null("%BtnGfxLow") as Button,
		root.get_node_or_null("%BtnGfxBalanced") as Button,
		root.get_node_or_null("%BtnGfxHigh") as Button,
	]
	var gfx_names: Array[String] = []
	for b in gfx_btns:
		gfx_names.append(b.text if b else "")
	var refresh_gfx := func() -> void:
		for i in gfx_btns.size():
			var b := gfx_btns[i]
			if b == null:
				continue
			var active := (Game.graphics_preset == i)
			b.text = ("[ " + gfx_names[i] + " ]") if active else gfx_names[i]
			b.modulate = Color(1.0, 0.92, 0.38) if active else Color(0.75, 0.78, 0.8)
	for i in gfx_btns.size():
		var b := gfx_btns[i]
		if b == null:
			continue
		var idx := i
		b.pressed.connect(func() -> void:
			if _blip_sfx and is_inside_tree():
				_blip_sfx.pitch_scale = 1.15
				_blip_sfx.play()
			Game.set_graphics_preset(idx)
			refresh_gfx.call())
	refresh_gfx.call()

	_bind_slider(root.get_node_or_null("%SliderMaster") as HSlider, Game.master_volume, func(v: float) -> void:
		Game.master_volume = v
		Game.apply_audio())
	_bind_slider(root.get_node_or_null("%SliderMusic") as HSlider, Game.music_volume, func(v: float) -> void:
		Game.music_volume = v
		Game.apply_audio())
	_bind_slider(root.get_node_or_null("%SliderSFX") as HSlider, Game.sfx_volume, func(v: float) -> void:
		Game.sfx_volume = v
		Game.apply_audio())
	_bind_slider(root.get_node_or_null("%SliderMouseSens") as HSlider, Game.mouse_sens, func(v: float) -> void:
		Game.mouse_sens = v)
	_bind_slider(root.get_node_or_null("%SliderShake") as HSlider, Game.shake_strength, func(v: float) -> void:
		Game.shake_strength = v)

	var fl_btn := root.get_node_or_null("%CheckReduceFlashing") as CheckButton
	if fl_btn:
		fl_btn.button_pressed = Game.reduce_flashing
		fl_btn.text = "AKTIF" if Game.reduce_flashing else "MATI"
		fl_btn.toggled.connect(func(on: bool) -> void:
			fl_btn.text = "AKTIF" if on else "MATI"
			Game.set_reduce_flashing(on))

	var back := root.get_node_or_null("%BtnBack") as Button
	if back:
		_wire_fnaf_btn(back, "KEMBALI")
		back.pressed.connect(on_back)

	root.set_meta("on_cancel", on_back)
	return root


func _bind_slider(s: HSlider, val: float, cb: Callable) -> void:
	if s == null:
		return
	s.value = val
	s.value_changed.connect(func(v: float) -> void:
		cb.call(v)
		Game.save_settings())


## Inset area aman (hanya perangkat mobile yang melaporkan nilai nyata) + margin dasar.
func _safe_margin(m: MarginContainer, base_x: int, base_y: int) -> void:
	var apply := func() -> void:
		if not is_instance_valid(m):
			return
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
