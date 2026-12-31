extends Resource
class_name AudioCuesConfig
## Pusat daftar musik & efek suara utama (edit langsung di Inspector: res://data/audio_cues.tres).

@export_group("Musik")
@export var menu_music: AudioStream
@export var ambience_music: AudioStream
@export var chase_loop: AudioStream

@export_group("Stinger & Peringatan")
@export var chase_stinger: AudioStream
@export var alert_cue: AudioStream
@export var jumpscare_scream: AudioStream
@export var power_down: AudioStream
@export var power_up: AudioStream

@export_group("UI & Telepon")
@export var ui_click: AudioStream
@export var phone_ringtone: AudioStream
@export var phone_handset: AudioStream
