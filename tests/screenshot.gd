extends SceneTree
## Saves pictures of the launcher: godot --path . -s res://tests/screenshot.gd -- --data-dir=<folder> --out=<folder>

func _initialize() -> void:
	# The launcher only draws when something changes, which would leave this waiting.
	OS.low_processor_usage_mode = false
	create_timer(25.0).timeout.connect(quit.bind(1))
	_run.call_deferred()


func _run() -> void:
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	var main: Control = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await create_timer(1.5).timeout
	for by in GameSort.BY:
		main.library.settings.sort = by
		main._select("")
		await _save("%s/home-%s.png" % [out, by])
	main._head.get_child(2).show_popup()
	await _save(out + "/home-menu.png")
	main._head.get_child(2).get_popup().hide()
	for game in main.library.all():
		main._select(game.id)
		await _save("%s/game-%s.png" % [out, game.id.replace(":", "-")])
	main._select(main.log.sessions.back().id if main.log.sessions.size() > 0 else main.selected)
	main._show_stats(true)
	await create_timer(0.5).timeout
	await _save(out + "/stats.png")
	main._show_add()
	await _save(out + "/add.png")
	main._show_settings()
	await _save(out + "/settings.png")
	quit()


func _save(path: String) -> void:
	for i in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)
