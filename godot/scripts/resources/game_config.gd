extends Resource
class_name GameConfig
## Konfigurasi global balancing game (edit di Inspector: res://data/game_config.tres).

@export_group("Durasi & Generator")
@export var night_length: float = 330.0 ## Detik nyata per malam (12 AM -> 6 AM)
@export var gen_cooldown: float = 40.0
@export var gen_restore_amount: float = 35.0
@export var aftermath_evidence_total: int = 4

@export_group("FPS Malam 5 (HP & Senjata)")
@export var player_max_hp: float = 100.0
@export var player_hp_regen_delay: float = 4.2
@export var player_hp_regen_rate: float = 24.0
@export var pistol_mag_size: int = 12
@export var pistol_starting_reserve: int = 36
@export var pistol_max_reserve: int = 96
@export var boss_night5_max_hp: float = 240.0

@export_group("Konsumsi Daya (Power Drain)")
@export var base_drain: float = 0.042
@export var per_night_drain: float = 0.012
@export var per_door_drain: float = 0.095
@export var camera_drain: float = 0.10
@export var cctv_flash_drain: float = 0.14
@export var sabotage_drain: float = 0.22
@export var secret_night_drain_mult: float = 1.25

@export_group("Napas di Loker")
@export var breath_base_drain: float = 7.2
@export var breath_per_night_drain: float = 0.8
@export var breath_high_threat_drain: float = 3.2
@export var breath_recovery_rate: float = 18.0

@export_group("Objektif Malam")
@export var briefing_start_delay: float = 4.0
@export var objective_first_delay_base: float = 26.0
@export var objective_first_delay_per_night: float = 2.0
@export var objective_first_delay_min: float = 14.0
@export var objective_timer_base: float = 44.0
@export var objective_timer_per_night: float = 2.5
@export var objective_timer_min: float = 28.0
@export var objective_next_cd_base: float = 42.0
@export var objective_next_cd_per_night: float = 3.0
@export var objective_next_cd_min: float = 24.0
@export var objective_kinds: Array[StringName] = [&"cctv", &"phone", &"door", &"generator"]
@export var objective_titles: Array[String] = [
	"Cek Monitor CCTV CRT [C]",
	"Angkat Telepon Pos [E]",
	"Uji Tutup Pintu Sekuriti [E]",
	"Periksa Generator Barat Laut [E]",
]

@export_group("Daftar Malam (Night 1 - Night 6)")
@export var nights: Array[NightConfig] = []


func get_night(night_num: int) -> NightConfig:
	for nc in nights:
		if nc != null and nc.night_number == night_num:
			return nc
	var idx := night_num - 1
	if idx >= 0 and idx < nights.size() and nights[idx] != null:
		return nights[idx]
	return null
