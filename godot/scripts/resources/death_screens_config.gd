extends Resource
class_name DeathScreensConfig
## Koleksi data layar kematian & jumpscare per musuh (res://data/death_screens.tres).

@export var entries: Array[DeathScreenEntry] = []


func get_entry(killer_id: StringName) -> DeathScreenEntry:
	for e in entries:
		if e != null and e.killer_id == killer_id:
			return e
	for e in entries:
		if e != null and e.killer_id == &"wowok":
			return e
	return null
