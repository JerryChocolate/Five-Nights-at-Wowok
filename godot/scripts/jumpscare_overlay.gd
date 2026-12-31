extends CanvasLayer
class_name JumpscareOverlay
## Overlay Jumpscare 2D yang bisa diedit manual di 2D Editor (res://scenes/ui/jumpscare_overlay.tscn).

@export_group("Durasi & Goyangan")
@export var wowok_duration: float = 1.35
@export var jokowi_duration: float = 1.45
@export var night6_duration: float = 1.48
@export var shake_amplitude: float = 36.0
@export var wowok_shake_amplitude: float = 32.0

@export_group("Warna Kilatan")
@export var wowok_flash_color: Color = Color(0.85, 0.0, 0.0, 0.28)
@export var jokowi_flash_color: Color = Color(0.9, 0.0, 0.0, 0.24)
@export var night6_flash_color: Color = Color(0.88, 0.03, 0.03, 0.24)

@onready var dark_bg: ColorRect = %DarkBG
@onready var scare_image: TextureRect = %ScareImage
@onready var red_flash: ColorRect = %RedFlash
@onready var audio_primary: AudioStreamPlayer = %AudioPrimary
@onready var audio_secondary: AudioStreamPlayer = %AudioSecondary


func play_audio(primary_stream: AudioStream, primary_bus: StringName, primary_db: float, secondary_stream: AudioStream = null, secondary_bus: StringName = &"SFX", secondary_db: float = 2.0) -> void:
	if audio_primary and primary_stream != null:
		audio_primary.bus = primary_bus
		audio_primary.stream = primary_stream
		audio_primary.volume_db = primary_db
		audio_primary.pitch_scale = 1.0
		audio_primary.play()
	if audio_secondary and secondary_stream != null:
		audio_secondary.bus = secondary_bus
		audio_secondary.stream = secondary_stream
		audio_secondary.volume_db = secondary_db
		audio_secondary.pitch_scale = 1.0
		audio_secondary.play()


func play_visual_night6(tex1: Texture2D, tex2: Texture2D) -> float:
	if dark_bg:
		dark_bg.visible = true
		dark_bg.color = Color(0.09, 0.0, 0.0, 0.97)
	if scare_image:
		scare_image.visible = true
		scare_image.texture = tex1
		scare_image.modulate = Color(1.0, 0.92, 0.90, 1.0)
		scare_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		scare_image.pivot_offset = get_viewport().get_visible_rect().size * 0.5
		scare_image.scale = Vector2(0.86, 0.86)
	if red_flash:
		red_flash.visible = true
		red_flash.color = night6_flash_color

	var stage_tw := create_tween()
	if scare_image:
		stage_tw.tween_property(scare_image, "scale", Vector2(1.18, 1.18), 0.45).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	stage_tw.tween_callback(func() -> void:
		if is_instance_valid(dark_bg):
			dark_bg.color = Color(0.86, 0.14, 0.12, 0.98) if Game.reduce_flashing else Color(0.98, 0.90, 0.88, 0.99)
		if is_instance_valid(scare_image) and tex2 != null:
			scare_image.texture = tex2
			scare_image.modulate = Color.WHITE
			scare_image.scale = Vector2(1.12, 1.12)
		if is_instance_valid(red_flash):
			red_flash.color = Color(0.92, 0.04, 0.04, 0.22 if Game.reduce_flashing else 0.42))
	if scare_image:
		stage_tw.tween_property(scare_image, "scale", Vector2(1.32, 1.32), 0.24).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if dark_bg:
		stage_tw.parallel().tween_property(dark_bg, "color", Color(0.75, 0.06, 0.06, 0.98), 0.55)

	var amp := shake_amplitude * maxf(0.25, Game.shake_strength)
	var t := create_tween().set_loops(22)
	t.tween_property(self, "offset", Vector2(randf_range(-amp, amp), randf_range(-amp, amp)), 0.035)
	t.tween_property(self, "offset", Vector2(randf_range(-amp, amp), randf_range(-amp, amp)), 0.035)
	return night6_duration


func play_visual_jokowi(tex1: Texture2D, tex2: Texture2D) -> float:
	if dark_bg:
		dark_bg.visible = true
		dark_bg.color = Color(0.05, 0.0, 0.0, 0.92)
	if scare_image:
		scare_image.visible = true
		scare_image.texture = tex1
		scare_image.modulate = Color.WHITE
		scare_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		scare_image.pivot_offset = get_viewport().get_visible_rect().size * 0.5
		scare_image.scale = Vector2(0.80, 0.80)
	if red_flash:
		red_flash.visible = true
		red_flash.color = jokowi_flash_color

	var scale_tw := create_tween()
	if scare_image:
		scale_tw.tween_property(scare_image, "scale", Vector2(1.06, 1.06), 0.22).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	scale_tw.tween_callback(func() -> void:
		if is_instance_valid(scare_image) and tex2 != null:
			scare_image.texture = tex2
			scare_image.scale = Vector2(1.08, 1.08)
		if is_instance_valid(red_flash):
			red_flash.color = Color(1.0, 0.05, 0.0, 0.44))
	if scare_image:
		scale_tw.tween_property(scare_image, "scale", Vector2(1.32, 1.32), 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if red_flash:
		scale_tw.parallel().tween_property(red_flash, "color:a", 0.22, 0.35)

	var amp := shake_amplitude * maxf(0.25, Game.shake_strength)
	var t := create_tween().set_loops(20)
	if scare_image:
		t.tween_property(scare_image, "position", Vector2(randf_range(-amp, amp), randf_range(-amp, amp)), 0.035)
		t.tween_property(scare_image, "position", Vector2(randf_range(-amp, amp), randf_range(-amp, amp)), 0.035)
	return jokowi_duration


func play_visual_wowok(tex: Texture2D) -> float:
	if dark_bg:
		dark_bg.visible = false
	if scare_image:
		scare_image.visible = true
		scare_image.texture = tex
		scare_image.modulate = Color.WHITE
		scare_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		scare_image.scale = Vector2.ONE
	if red_flash:
		red_flash.visible = true
		red_flash.color = wowok_flash_color

	var amp := wowok_shake_amplitude * maxf(0.25, Game.shake_strength)
	var t := create_tween().set_loops(18)
	if scare_image:
		t.tween_property(scare_image, "position", Vector2(randf_range(-amp, amp), randf_range(-amp, amp)), 0.038)
		t.tween_property(scare_image, "position", Vector2(randf_range(-amp, amp), randf_range(-amp, amp)), 0.038)
	return wowok_duration
