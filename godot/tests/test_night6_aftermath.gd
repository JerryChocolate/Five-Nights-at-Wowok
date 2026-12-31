extends Node
## Headless test Night 6 (Pasca-Penembakan):
## godot --headless --path godot res://tests/test_night6_aftermath.tscn

var _failed := false

func _check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: ", msg)
	else:
		push_error("FAIL: " + msg)
		printerr("FAIL: ", msg)
		_failed = true

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var game := get_tree().root.get_node_or_null("Game")
	_check(game != null, "Autoload Game exists")
	if game == null:
		get_tree().quit(1)
		return

	var main := (load("res://scenes/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame

	main.start_night(6)
	await get_tree().process_frame
	await get_tree().process_frame

	var world = main.world
	_check(world != null, "Main spawned World for Night 6")
	_check(game.is_aftermath_night(), "Game.is_aftermath_night() is true for Night 6")
	_check(world.enemy == null or (not world.enemy.visible and world.enemy.freeze_ai), "Wowok is hidden and disabled in Night 6")
	_check(world.jokowi == null, "Jokowi is removed in Night 6")
	_check(world.aftermath_entity != null and bool(world.aftermath_entity.get("active")), "Disguised AftermathEntity is spawned and active")

	var we := world.get_node_or_null("WorldEnvironment") as WorldEnvironment
	_check(we != null and we.environment != null, "WorldEnvironment exists")
	if we and we.environment:
		var env := we.environment
		_check(env.fog_enabled and env.fog_density >= 0.08, "Dense aftermath fog enabled (density=%.3f)" % env.fog_density)
		_check(env.fog_light_color.r > env.fog_light_color.b * 3.0, "Fog color has strong uncanny red tint")
		_check(env.tonemap_mode == Environment.TONE_MAPPER_AGX, "Tonemap mode is AgX")

	# Verify CCTV blocked
	game.set_camera(true)
	_check(not game.camera_open, "CCTV is disabled in Night 6")

	# Verify 4 evidence nodes + 1 exit gate
	var ev_nodes := get_tree().get_nodes_in_group("evidence_nodes")
	var exit_nodes := get_tree().get_nodes_in_group("exit_gates")
	_check(ev_nodes.size() == 4, "4 evidence nodes spawned (got %d)" % ev_nodes.size())
	_check(exit_nodes.size() == 1, "1 exit gate spawned (got %d)" % exit_nodes.size())

	# Generator must fail before all 4 evidence are destroyed
	_check(not game.use_generator(Vector3.ZERO), "Generator locked before all 4 evidence destroyed")

	# Burn all 4 evidence nodes
	for ev in ev_nodes:
		for _step in 6:
			ev.advance_burn(0.6)
		_check(bool(ev.destroyed), "Evidence destroyed: %s" % str(ev.evidence_title))
	_check(game.aftermath_evidence_destroyed == 4, "All 4 evidence counted")

	# Activate generator -> opens exit gate
	_check(game.use_generator(Vector3.ZERO), "Generator activates after all 4 evidence destroyed")
	_check(game.aftermath_exit_open, "Exit gate unlocks after generator activation")

	# Trigger escape -> win
	var gate = exit_nodes[0]
	gate.interact(world.player)
	_check(game.state == game.S.WON, "Interacting with unlocked Exit Gate wins Night 6")

	main.queue_free()
	await get_tree().process_frame
	get_tree().quit(1 if _failed else 0)
