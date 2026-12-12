extends SceneTree
## Headless verification for Jokowi enemy (/godot-animation + /game-ai):
## godot --headless --path godot --script res://tests/test_jokowi_animation_ai.gd

var _fails := 0
var _ran := false

func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   ", msg)
	else:
		_fails += 1
		push_error("FAIL: " + msg)
		print("  FAIL ", msg)

func _process(_delta: float) -> bool:
	if _ran:
		return false
	_ran = true
	_run_tests()
	return true

func _run_tests() -> void:
	var ps := load("res://scenes/jokowi.tscn") as PackedScene
	_check(ps != null, "jokowi.tscn berhasil dimuat")
	if ps == null:
		quit(1)
		return

	var jok := ps.instantiate() as Node3D
	get_root().add_child(jok)

	# 1. Verifikasi AnimationPlayer & AnimationTree (/godot-animation Step 5)
	var ap := jok.get_node_or_null("AnimationPlayer") as AnimationPlayer
	var at := jok.get_node_or_null("AnimationTree") as AnimationTree
	_check(ap != null and at != null, "AnimationPlayer & AnimationTree ada")
	_check(ap.has_animation(&"idle"), "clip 'idle' terdaftar")
	_check(ap.has_animation(&"run"), "clip 'run' terdaftar")
	_check(at.active, "AnimationTree aktif")
	_check(not at.anim_player.is_empty(), "AnimationTree.anim_player terhubung")

	var pb := at.get("parameters/playback") as AnimationNodeStateMachinePlayback
	_check(pb != null, "StateMachine playback tersedia")
	if pb:
		pb.travel(&"run")
		at.advance(0.1)
		_check(pb.get_current_node() == &"run", "travel('run') berpindah ke state 'run'")
		pb.travel(&"idle")
		at.advance(0.1)
		_check(pb.get_current_node() == &"idle", "travel('idle') kembali ke state 'idle'")

	# 2. Verifikasi 3 audio footstep acak
	var sfx := jok.get_node_or_null("FootstepSFX") as AudioStreamPlayer3D
	var rnd := sfx.stream as AudioStreamRandomizer if sfx else null
	_check(rnd != null and rnd.streams_count == 3, "FootstepSFX memakai AudioStreamRandomizer dengan 3 stream footstep-1/2/3.mp3")

	# 3. Verifikasi Sprite3D 5-frame
	var sp := jok.get_node_or_null("Visual/Sprite") as Sprite3D
	_check(sp != null and sp.hframes == 5 and sp.texture != null, "Sprite3D 5-frame jokowi_run_sheet.png terpasang")

	# 4. Verifikasi FSM DORMANT -> RUSH & kecepatan 2x sprint player
	_check(jok.get("st") == 0 and not jok.visible, "mulai dalam state DORMANT (tersembunyi)")
	jok.call("trigger_rush")
	_check(jok.get("st") == 1 and jok.visible, "trigger_rush() berpindah ke RUSH & terlihat")
	var spd: float = jok.call("get_rush_speed")
	_check(is_equal_approx(spd, 10.6), "kecepatan lari 2x sprint player (10.6 m/s, aktual=%.2f)" % spd)

	jok.queue_free()
	print("HASIL TEST JOKOWI: ", "LULUS" if _fails == 0 else ("GAGAL (%d)" % _fails))
	quit(1 if _fails > 0 else 0)
