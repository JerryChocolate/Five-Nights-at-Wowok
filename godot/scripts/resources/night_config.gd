extends Resource
class_name NightConfig
## Konfigurasi per malam (edit langsung di Inspector pada file res://data/nights/night_*.tres).

enum NightMode {
	NORMAL = 0,
	FPS_SIEGE = 1,
	AFTERMATH = 2,
}

@export_group("Identitas & Lore")
@export_range(1, 6, 1) var night_number: int = 1
@export var date_day: int = 8
@export var date_short: String = "NOV. 08 1991"
@export var date_full: String = "8 NOVEMBER 1991"
@export var archive_code: String = "ARSIP-91/11-08"
@export var lore_tag: String = "ARSIP SHIFT MALAM • SIAGA AWAL"
@export var mode: NightMode = NightMode.NORMAL

@export_group("Visual & Pencahayaan")
@export_range(0.0, 1.0, 0.01) var tape_wear: float = 0.18
@export_range(0.1, 1.5, 0.01) var light_dim_factor: float = 1.0
@export var light_tint: Color = Color(1.0, 1.0, 1.0, 1.0)
@export_range(0.0, 1.0, 0.01) var light_tint_blend: float = 0.0

@export_group("Aturan Malam")
@export var skip_phone_briefing: bool = false
@export var start_power_out: bool = false
@export var night_length_override: float = 0.0 ## 0 = pakai night_length dari GameConfig
@export var drain_multiplier: float = 1.0

@export_group("Telepon Pos 1991")
@export var briefing_audio: AudioStream
@export_multiline var briefing_subtitle: String = "[TELEPON POS 1991] \"We walk the talk, not only talk the talk\""
@export var urgent_audio: AudioStream
@export_multiline var urgent_subtitle: String = "[TELEPON POS 1991] \"saya masih sanggup\""
