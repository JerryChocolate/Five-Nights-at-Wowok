extends CharacterBody3D
class_name JokowiEnemy
## Entitas "Jokowi" — Unstoppable Rush AI (/game-ai + /godot-animation):
## - Aktif saat objektif malam gagal dipenuhi (`Game.objective_failed`).
## - Mengikuti layout map lewat `world.find_smooth_path()` (AStarGrid2D) dengan kecepatan 2x sprint player (~10.6 m/s).
## - Mendobrak paksa pintu sekuriti yang tertutup (`force_open()` + benturan + trauma kamera).
## - Animasi lari 5-frame via AnimationPlayer + AnimationTree StateMachine + Call Method track
##   untuk memutar `footstep-1/2/3.mp3` secara acak tepat pada langkah kaki.

enum St { DORMANT, RUSH, CAUGHT, BUILDUP }

const FOOTSTEP_STREAMS := [
	preload("res://assets/audio/footstep-1.mp3"),
	preload("res://assets/audio/footstep-2.mp3"),
	preload("res://assets/audio/footstep-3.mp3"),
]
const SPEECH_1 := preload("res://assets/audio/jokowi-speech-1.mp3")
const SPEECH_2 := preload("res://assets/audio/jokowi-speech-2.mp3")
const SPEECH_3 := preload("res://assets/audio/jokowi-speech-3.mp3")
const SPAWN_SFX := preload("res://assets/audio/jokowi-spawn.mp3")

@export_group("Jokowi Rush Tuning")
@export var speed_multiplier_over_player_sprint: float = 2.0
@export var door_smash_radius: float = 1.75
@export var catch_radius: float = 1.45
@export var repath_interval: float = 0.28

@export_group("Custom Audio Overrides")
@export var custom_door_smash_sfx: AudioStream
@export var custom_spawn_sfx: AudioStream

@onready var visual: Node3D = %Visual
@onready var sprite: Sprite3D = %Sprite
@onready var anim_player: AnimationPlayer = %AnimationPlayer
@onready var anim_tree: AnimationTree = %AnimationTree
@onready var footstep_sfx: AudioStreamPlayer3D = %FootstepSFX
@onready var door_smash_sfx: AudioStreamPlayer3D = %DoorSmashSFX

var playback: AnimationNodeStateMachinePlayback
var world: World
var player: Player
var patrol_ids := PackedInt32Array()
var nav: AStar3D

var st: int = St.DORMANT
var _pending_state: int = -1
var _in_transition := false

var path := PackedVector3Array()
var path_i := 0
var _repath_t := 0.0
var _last_target_pos := Vector3.INF
var _stuck_t := 0.0
var _stuck_pos := Vector3.ZERO
var _stuck_strikes := 0
var _bob_t := 0.0
var _smashed_doors: Dictionary = {}
var _summoned_once := false
var _speech_sfx: AudioStreamPlayer
var _spawn_sfx: AudioStreamPlayer


func setup(p_world: World, p_player: Player, p_nav: AStar3D, p_patrol: PackedInt32Array) -> void:
	world = p_world
	player = p_player
	nav = p_nav
	patrol_ids = p_patrol


func _ready() -> void:
	_setup_audio()
	_setup_animation_rig()
	_apply_state_immediate(St.DORMANT)
	Game.objective_failed.connect(_on_objective_failed)


func _setup_audio() -> void:
	if footstep_sfx:
		var rnd := AudioStreamRandomizer.new()
		for strm in FOOTSTEP_STREAMS:
			if strm != null:
				rnd.add_stream(-1, strm)
		rnd.random_pitch_semitones = 1.15
		rnd.random_volume_offset_db = 1.2
		footstep_sfx.stream = rnd
		footstep_sfx.bus = &"SFX"
		footstep_sfx.max_polyphony = 4
		footstep_sfx.unit_size = 15.0
		footstep_sfx.max_distance = 68.0

	if door_smash_sfx:
		door_smash_sfx.bus = &"SFX"
		door_smash_sfx.stream = custom_door_smash_sfx if custom_door_smash_sfx != null else (load("res://assets/audio/sfx/door_metal_slam.mp3") as AudioStream)
		door_smash_sfx.unit_size = 20.0
		door_smash_sfx.max_distance = 80.0

	_speech_sfx = AudioStreamPlayer.new()
	_speech_sfx.bus = &"Voice"
	_speech_sfx.volume_db = 1.5
	add_child(_speech_sfx)

	_spawn_sfx = AudioStreamPlayer.new()
	_spawn_sfx.bus = &"SFX"
	_spawn_sfx.stream = SPAWN_SFX
	_spawn_sfx.volume_db = 0.0
	add_child(_spawn_sfx)


func _setup_animation_rig() -> void:
	if anim_player == null or anim_tree == null:
		return

	var lib := AnimationLibrary.new()

	# Clip "idle": berdiri diam di frame 0
	var idle_anim := Animation.new()
	idle_anim.length = 0.4
	idle_anim.loop_mode = Animation.LOOP_LINEAR
	var t_idle := idle_anim.add_track(Animation.TYPE_VALUE)
	idle_anim.track_set_path(t_idle, NodePath("Visual/Sprite:frame"))
	idle_anim.value_track_set_update_mode(t_idle, Animation.UPDATE_DISCRETE)
	idle_anim.track_insert_key(t_idle, 0.0, 0)
	lib.add_animation(&"idle", idle_anim)

	# Clip "run": 5 frame lari cepat (0.35s per siklus) + Call Method track langkah kaki presisi
	var run_anim := Animation.new()
	run_anim.length = 0.35
	run_anim.loop_mode = Animation.LOOP_LINEAR
	var t_frame := run_anim.add_track(Animation.TYPE_VALUE)
	run_anim.track_set_path(t_frame, NodePath("Visual/Sprite:frame"))
	run_anim.value_track_set_update_mode(t_frame, Animation.UPDATE_DISCRETE)
	for i in 5:
		run_anim.track_insert_key(t_frame, float(i) * 0.07, i)

	var t_sfx := run_anim.add_track(Animation.TYPE_METHOD)
	run_anim.track_set_path(t_sfx, NodePath("."))
	run_anim.track_insert_key(t_sfx, 0.07, {"method": &"_play_run_footstep", "args": []})
	run_anim.track_insert_key(t_sfx, 0.245, {"method": &"_play_run_footstep", "args": []})
	lib.add_animation(&"run", run_anim)

	if anim_player.has_animation_library(&""):
		anim_player.remove_animation_library(&"")
	anim_player.add_animation_library(&"", lib)

	# AnimationTree StateMachine (/godot-animation Pattern 2)
	var sm := AnimationNodeStateMachine.new()
	var n_idle := AnimationNodeAnimation.new()
	n_idle.animation = &"idle"
	var n_run := AnimationNodeAnimation.new()
	n_run.animation = &"run"
	sm.add_node(&"idle", n_idle, Vector2(200, 100))
	sm.add_node(&"run", n_run, Vector2(420, 100))

	var tr_start := AnimationNodeStateMachineTransition.new()
	tr_start.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
	sm.add_transition(&"Start", &"idle", tr_start)

	var tr_to_run := AnimationNodeStateMachineTransition.new()
	tr_to_run.xfade_time = 0.05
	sm.add_transition(&"idle", &"run", tr_to_run)

	var tr_to_idle := AnimationNodeStateMachineTransition.new()
	tr_to_idle.xfade_time = 0.08
	sm.add_transition(&"run", &"idle", tr_to_idle)

	anim_tree.tree_root = sm
	anim_tree.anim_player = anim_tree.get_path_to(anim_player)
	anim_tree.active = true
	playback = anim_tree.get("parameters/playback") as AnimationNodeStateMachinePlayback
	if playback:
		playback.start(&"idle")


func _play_run_footstep() -> void:
	if st != St.RUSH:
		return
	if footstep_sfx and footstep_sfx.stream != null:
		footstep_sfx.play()


func get_rush_speed() -> float:
	var base_sprint := player.sprint_speed if player != null else 5.3
	return base_sprint * speed_multiplier_over_player_sprint


func _on_objective_failed(_reason: String) -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	if st == St.DORMANT and not _summoned_once and Game.state == Game.S.PLAYING:
		start_summon_sequence()


## Restan / buildup saat Jokowi tersummon (cara apa pun): speech-1 -> speech-2 -> spawn & rush + speech-3.
func start_summon_sequence() -> void:
	if _summoned_once or st != St.DORMANT:
		return
	_summoned_once = true
	change_state(St.BUILDUP)
	_run_buildup_coroutine()


func _run_buildup_coroutine() -> void:
	if _speech_sfx and SPEECH_1 != null:
		_speech_sfx.stream = SPEECH_1
		_speech_sfx.play()
		await _speech_sfx.finished
	if not is_inside_tree() or Game.state != Game.S.PLAYING or st != St.BUILDUP:
		return
	await get_tree().create_timer(0.22).timeout
	if not is_inside_tree() or Game.state != Game.S.PLAYING or st != St.BUILDUP:
		return
	if _speech_sfx and SPEECH_2 != null:
		_speech_sfx.stream = SPEECH_2
		_speech_sfx.play()
		await _speech_sfx.finished
	if not is_inside_tree() or Game.state != Game.S.PLAYING or st != St.BUILDUP:
		return
	await get_tree().create_timer(0.15).timeout
	if not is_inside_tree() or Game.state != Game.S.PLAYING or st != St.BUILDUP:
		return
	_begin_rush_now()


## Langsung memunculkan & menjalankan rush (dipakai setelah buildup selesai atau pengujian langsung).
func trigger_rush() -> void:
	if _summoned_once and st == St.RUSH:
		return
	_summoned_once = true
	_begin_rush_now()


func _begin_rush_now() -> void:
	_spawn_at_distant_waypoint()
	change_state(St.RUSH)
	if _speech_sfx and SPEECH_3 != null:
		_speech_sfx.stream = SPEECH_3
		_speech_sfx.play()
	Game.add_trauma(0.45)
	Game.toast.emit("JOKOWI MUNCUL! IA SEDANG BERLARI KE ARAHMU!")


func _spawn_at_distant_waypoint() -> void:
	var best_pos := Vector3(0.0, 0.0, -23.0)
	if player != null and nav != null and not patrol_ids.is_empty():
		var best_d := -1.0
		for pid in patrol_ids:
			var p := nav.get_point_position(pid)
			var d := p.distance_to(player.global_position)
			if d > best_d:
				best_d = d
				best_pos = p
	global_position = Vector3(best_pos.x, 0.0, best_pos.z)
	_stuck_pos = global_position
	_stuck_t = 0.0
	_stuck_strikes = 0
	_smashed_doors.clear()


# ---------- FSM bersih (/game-ai) ----------
func change_state(next_state: int) -> void:
	if next_state == st:
		return
	if _in_transition:
		_pending_state = next_state
		return
	_apply_state_immediate(next_state)
	while _pending_state != -1:
		var queued := _pending_state
		_pending_state = -1
		if queued != st:
			_apply_state_immediate(queued)


func _apply_state_immediate(next_state: int) -> void:
	_in_transition = true
	# Exit state lama
	if st == St.RUSH:
		velocity = Vector3.ZERO
	st = next_state
	# Enter state baru
	match st:
		St.DORMANT:
			visible = false
			set_physics_process(false)
			collision_layer = 0
			velocity = Vector3.ZERO
			if playback:
				playback.travel(&"idle")
		St.BUILDUP:
			visible = false
			set_physics_process(false)
			collision_layer = 0
			velocity = Vector3.ZERO
			if playback:
				playback.travel(&"idle")
		St.RUSH:
			visible = true
			set_physics_process(true)
			collision_layer = 4
			_repath_t = 0.0
			_last_target_pos = Vector3.INF
			_stuck_pos = global_position
			_stuck_t = 0.0
			_stuck_strikes = 0
			if playback:
				playback.travel(&"run")
			if _spawn_sfx and _spawn_sfx.stream != null:
				_spawn_sfx.play()
			Game.set_threat(2, true)
		St.CAUGHT:
			velocity = Vector3.ZERO
			set_physics_process(false)
			if _speech_sfx and _speech_sfx.playing:
				_speech_sfx.stop()
			if _spawn_sfx and _spawn_sfx.playing:
				_spawn_sfx.stop()
			if footstep_sfx and footstep_sfx.playing:
				footstep_sfx.stop()
			if door_smash_sfx and door_smash_sfx.playing:
				door_smash_sfx.stop()
			if playback:
				playback.travel(&"idle")
	_in_transition = false


func _physics_process(delta: float) -> void:
	if st != St.RUSH or Game.state != Game.S.PLAYING or player == null:
		return

	var target_pos := player.global_position
	var flat_dist := Vector2(target_pos.x - global_position.x, target_pos.z - global_position.z).length()

	# 1. Tangkap player (memaksa keluar dari loker juga karena Unstoppable Rush!)
	if flat_dist <= catch_radius and not Game.debug_god_mode:
		if Game.is_hidden:
			Game.force_unhide.emit()
		Game.caught_killer_id = &"jokowi"
		change_state(St.CAUGHT)
		Game.die(global_position)
		return

	# 2. Cek & dobrak pintu sekuriti tertutup di jalur lari
	_smash_blocking_doors()

	# 3. Pathfinding AStarGrid2D berkala (tidak repath setiap frame)
	_repath_t -= delta
	var target_moved := _last_target_pos.distance_to(target_pos) > 1.5
	if _repath_t <= 0.0 or path.is_empty() or path_i >= path.size() or target_moved:
		_repath_t = repath_interval
		_last_target_pos = target_pos
		_compute_path(target_pos)

	# 4. Steering mengikuti waypoint + kecepatan 2x sprint player
	var speed := get_rush_speed()
	var next_wp := target_pos
	var advance_r := maxf(0.55, speed * delta * 1.15)
	while path_i < path.size():
		var wp := path[path_i]
		var d_wp := Vector2(wp.x - global_position.x, wp.z - global_position.z).length()
		if d_wp <= advance_r:
			path_i += 1
		else:
			next_wp = wp
			break

	var move_dir := Vector3(next_wp.x - global_position.x, 0.0, next_wp.z - global_position.z)
	if move_dir.length_squared() > 0.0001:
		move_dir = move_dir.normalized()

	velocity = Vector3(move_dir.x * speed, 0.0, move_dir.z * speed)
	move_and_slide()
	global_position.y = 0.0

	# 5. Stuck guard (/game-ai): jika tertahan > 1.2s, repath atau loncat melewati hambatan sempit
	_stuck_t += delta
	if _stuck_t >= 1.2:
		var moved := global_position.distance_to(_stuck_pos)
		_stuck_pos = global_position
		_stuck_t = 0.0
		if moved < 0.5:
			_stuck_strikes += 1
			_compute_path(target_pos)
			if _stuck_strikes >= 2 and path_i < path.size():
				# Nudge sedikit menuju waypoint berikutnya agar tidak macet di sudut furnitur
				var nudge := (path[path_i] - global_position)
				nudge.y = 0.0
				if nudge.length() > 0.1:
					global_position += nudge.normalized() * minf(1.2, nudge.length())
				_stuck_strikes = 0
		else:
			_stuck_strikes = 0

	# 6. Animasi + gerak pantulan lari energik pada sprite
	if playback:
		playback.travel(&"run" if velocity.length() > 0.5 else &"idle")
	_bob_t += delta * 18.0
	if visual:
		visual.position.y = absf(sin(_bob_t)) * 0.09


func _compute_path(target_pos: Vector3) -> void:
	if world != null:
		path = world.find_smooth_path(global_position, target_pos)
	else:
		path = PackedVector3Array([target_pos])
	path_i = 0
	if path.size() > 1 and Vector2(path[0].x - global_position.x, path[0].z - global_position.z).length() < 0.65:
		path_i = 1


func _smash_blocking_doors() -> void:
	for d in get_tree().get_nodes_in_group("doors"):
		var door := d as Interactable
		if door == null or not door.closed:
			continue
		var dist := Vector2(door.global_position.x - global_position.x, door.global_position.z - global_position.z).length()
		if dist <= door_smash_radius:
			door.force_open()
			if door_smash_sfx:
				door_smash_sfx.play()
			Game.add_trauma(0.58)
			Game.add_noise(door.global_position, 28.0)
			var did := door.get_instance_id()
			if not _smashed_doors.has(did):
				_smashed_doors[did] = true
				Game.toast.emit("BRAK! Pintu sekuriti didobrak Jokowi!")
