extends Control
class_name RusdiDeathSplash
## Splashscreen saat pemain mati tertembak Rusdi di Night 5.
## Bisa diedit langsung lewat Godot Editor dengan membuka `res://scenes/rusdi_death_splash.tscn`.

@export_group("Timing & Animasi")
@export_range(0.3, 5.0, 0.05) var duration: float = 1.45
@export_range(0.5, 2.0, 0.02) var zoom_from: float = 1.0
@export_range(0.5, 2.5, 0.02) var zoom_to: float = 1.18
@export_range(0.0, 60.0, 1.0) var shake_intensity: float = 24.0

@export_group("Teks & Audio")
@export var title_text: String = "Tertembak Rusdi loh ya"
@export var splash_sfx: AudioStream = preload("res://assets/audio/buss1.mp3")

@onready var splash_image: TextureRect = %SplashImage
@onready var red_overlay: ColorRect = %RedOverlay
@onready var title_label: Label = %TitleLabel

var _anim_tween: Tween
var _shake_tween: Tween


func _ready() -> void:
	if title_label:
		title_label.text = title_text


func play_splash() -> void:
	if title_label:
		title_label.text = title_text

	if splash_sfx != null:
		var ap := AudioStreamPlayer.new()
		ap.bus = &"SFX"
		ap.stream = splash_sfx
		ap.volume_db = 2.0
		add_child(ap)
		ap.play()

	if splash_image:
		splash_image.pivot_offset = get_viewport_rect().size * 0.5
		splash_image.scale = Vector2(zoom_from, zoom_from)
		_anim_tween = create_tween()
		_anim_tween.tween_property(splash_image, "scale", Vector2(zoom_to, zoom_to), duration).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)

	if red_overlay:
		red_overlay.color.a = 0.16 if Game.reduce_flashing else 0.36
		var rtw := create_tween()
		rtw.tween_property(red_overlay, "color:a", 0.18, minf(0.45, duration))

	var amp := shake_intensity * maxf(0.25, Game.shake_strength)
	if amp > 0.5 and splash_image:
		var loops := maxi(4, int(duration / 0.07))
		_shake_tween = create_tween().set_loops(loops)
		_shake_tween.tween_property(splash_image, "position", Vector2(randf_range(-amp, amp), randf_range(-amp, amp)), 0.035)
		_shake_tween.tween_property(splash_image, "position", Vector2(randf_range(-amp, amp), randf_range(-amp, amp)), 0.035)
