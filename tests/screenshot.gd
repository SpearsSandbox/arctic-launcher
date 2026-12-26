extends SceneTree
## Saves pictures of the launcher: godot --path . -s res://tests/screenshot.gd -- --data-dir=<folder> --out=<folder>

func _initialize() -> void:
	# The launcher only draws when something changes, which would leave this waiting.
	OS.low_processor_usage_mode = false
	create_timer(20.0).timeout.connect(quit.bind(1))
	_run.call_deferred()


func _run() -> void:
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	var main: Control = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _save(out + "/1-game.png")
	main.library.settings.godot_path = ""
	main._select(main.library.all().back().id)
	await _save(out + "/2-other.png")
	main._select(main.log.sessions.back().id)
	await _save(out + "/5-stats.png")
	main._show_add()
	await _save(out + "/3-add.png")
	main._show_settings()
	await _save(out + "/4-settings.png")
	quit()


func _save(path: String) -> void:
	for i in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)
