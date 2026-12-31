extends Resource
class_name DeathScreenEntry
## Data layar kematian & jumpscare untuk satu jenis musuh/penyebab kematian.

@export var killer_id: StringName = &"wowok"
@export var killer_name: String = "PRABOWO"
@export_multiline var tip_text: String = "JAGA JARAK."
@export var poster_texture: Texture2D
@export var jumpscare_texture: Texture2D
@export var jumpscare_texture_2: Texture2D
@export var jumpscare_audio: AudioStream
@export var jumpscare_audio_2: AudioStream
