extends Control
## The launcher window: game list on the left, the selected game on the right.

const INK := Color("101e2b")
const PAPER := Color("eef5f8")
const NEUTRAL := Color("8fb3c4")
const RESULTS := {"ok": "Exited normally", "crashed": "Crashed", "stopped": "Stopped from launcher",
		"interrupted": "Launcher closed early"}

var PROGRAM_FILTER := "*.exe" if OS.get_name() == "Windows" else ""

var library := Library.new()
var log := SessionLog.new()
var runner := Runner.new()
var updater := Updater.new()

var selected := ""
var quit_after_game := false
var _icons := {}
var _accents := {}
var _body: FontVariation
var _bold: FontVariation
var _display: FontVariation

var _list: VBoxContainer
var _total: Label
var _stage: PanelContainer
var _stage_box: VBoxContainer
var _paper_box: VBoxContainer
var _status: Label
var _play_button: Button
var _progress: ProgressBar
var _overlay: Control


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--apply-update="):
			Updater.finish_launcher_update(arg.trim_prefix("--apply-update="))
			get_tree().quit()
			return
	get_window().min_size = Vector2i(940, 620)
	get_tree().auto_accept_quit = false
	_make_theme()
	_build_layout()

	runner.log = log
	updater.library = library
	add_child(runner)
	add_child(updater)
	runner.started.connect(_on_game_started)
	runner.ended.connect(_on_game_ended)
	updater.catalog_changed.connect(_refresh)
	updater.progress.connect(_on_progress)
	updater.installed.connect(_on_installed)
	updater.failed.connect(_on_failed)
	var timer := Timer.new()
	timer.timeout.connect(_update_play_clock)
	add_child(timer)
	timer.start(1.0)

	# Clear out the copy left behind by a launcher update that has finished.
	Paths.delete_tree(Paths.of("launcher-update"))
	_refresh()
	_say(await updater.refresh())
	if OS.get_cmdline_user_args().has("--update-now") and not updater.launcher_update().is_empty():
		_install(updater.launcher_update())


func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_CLOSE_REQUEST:
		return
	if runner.is_running() and not quit_after_game:
		quit_after_game = true
		_say("Still timing your game. The launcher will close when the game does.")
		get_window().mode = Window.MODE_MINIMIZED
	elif not runner.is_running():
		get_tree().quit()


# --- Actions ---------------------------------------------------------------

func _play(game: Dictionary) -> void:
	var command := library.launch_command(game)
	if command.has("error"):
		_say(command.error)
	elif not runner.launch(game.id, command.version, command.exe, command.args):
		_say("Couldn't start %s." % game.name)


func _on_game_started(_id: String) -> void:
	# Leave the CPU and GPU to the game.
	Engine.max_fps = 10
	_say("")
	_refresh()


func _on_game_ended(id: String) -> void:
	if quit_after_game:
		get_tree().quit()
		return
	Engine.max_fps = 0
	var last: Dictionary = log.sessions.back()
	_say("%s closed with an error (code %d). It's marked as a crash below." % [_game(id).get("name", id), last.exit_code]
			if last.result == "crashed" else "")
	_refresh()


func _install(game: Dictionary) -> void:
	_say("")
	updater.install(game)
	_refresh()


func _on_progress(id: String, ratio: float) -> void:
	if id == selected and is_instance_valid(_progress):
		_progress.value = ratio


func _on_installed(id: String) -> void:
	if id == Updater.LAUNCHER_ID:
		if updater.apply_launcher_update():
			get_tree().quit()
		else:
			_say("Couldn't start the new launcher version.")
		return
	_say("%s is ready to play." % _game(id).get("name", id))
	_refresh()


func _on_failed(_id: String, message: String) -> void:
	_say(message)
	_refresh()


func _say(message: String) -> void:
	_status.text = message
	_status.visible = message != ""


func _game(id: String) -> Dictionary:
	for game in library.all():
		if game.id == id:
			return game
	return {}


# --- Layout ----------------------------------------------------------------

func _refresh() -> void:
	var games := library.all()
	if _game(selected).is_empty():
		selected = games[0].id if games.size() > 0 else ""
	_fill_list(games)
	_fill_game(_game(selected))
	var seconds := log.total_seconds()
	_total.text = "%s played in total" % Format.duration(seconds) if seconds > 0 else "Nothing played yet"


func _build_layout() -> void:
	var row := HBoxContainer.new()
	row.set_anchors_preset(PRESET_FULL_RECT)
	row.add_theme_constant_override("separation", 0)
	add_child(row)

	var side := _panel(INK, 20)
	side.custom_minimum_size.x = 270
	row.add_child(side)
	var side_box := _vbox(12)
	side.add_child(side_box)
	side_box.add_child(_label("Arctic", 38, PAPER, _display))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side_box.add_child(scroll)
	_list = _vbox(4)
	_list.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(_list)
	_total = _label("", 14, Color(PAPER, 0.7))
	side_box.add_child(_total)
	var buttons := HBoxContainer.new()
	side_box.add_child(buttons)
	var add := _button("Add games", PAPER, INK, _show_add)
	add.size_flags_horizontal = SIZE_EXPAND_FILL
	buttons.add_child(add)
	buttons.add_child(_button("Settings", INK.lightened(0.12), PAPER, _show_settings))

	var right := _vbox(0)
	right.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(right)
	_stage = _panel(NEUTRAL, 32)
	right.add_child(_stage)
	_stage_box = _vbox(16)
	_stage.add_child(_stage_box)
	var paper := _panel(PAPER, 32)
	paper.size_flags_vertical = SIZE_EXPAND_FILL
	right.add_child(paper)
	var paper_outer := _vbox(16)
	paper.add_child(paper_outer)
	_status = _label("", 16, INK, _bold)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	paper_outer.add_child(_status)
	var paper_scroll := ScrollContainer.new()
	paper_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	paper_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	paper_outer.add_child(paper_scroll)
	_paper_box = _vbox(20)
	_paper_box.size_flags_horizontal = SIZE_EXPAND_FILL
	paper_scroll.add_child(_paper_box)


func _fill_list(games: Array[Dictionary]) -> void:
	_clear(_list)
	var update := updater.launcher_update()
	if not update.is_empty():
		var button := _button("Update launcher", Color("5cc8ea"), INK, _install.bind(update))
		button.disabled = updater.busy_id != "" or runner.is_running()
		_list.add_child(button)
	for game in games:
		var is_selected: bool = game.id == selected
		var button := _button("", PAPER if is_selected else INK, INK if is_selected else PAPER, _select.bind(game.id))
		button.custom_minimum_size.y = 52
		_list.add_child(button)
		var row := HBoxContainer.new()
		row.set_anchors_preset(PRESET_FULL_RECT)
		row.offset_left = 10
		row.offset_right = -10
		row.add_theme_constant_override("separation", 10)
		row.mouse_filter = MOUSE_FILTER_IGNORE
		button.add_child(row)
		row.add_child(_icon_rect(game, 32))
		var title := _label(game.name, 16, INK if is_selected else PAPER, _bold)
		title.size_flags_horizontal = SIZE_EXPAND_FILL
		title.size_flags_vertical = SIZE_SHRINK_CENTER
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title.clip_text = true
		row.add_child(title)
		var note := _list_note(game)
		if note != "":
			var tag := _label(note, 13, Color(INK if is_selected else PAPER, 0.75))
			tag.size_flags_vertical = SIZE_SHRINK_CENTER
			row.add_child(tag)


func _list_note(game: Dictionary) -> String:
	if runner.running_id == game.id:
		return "Playing"
	if updater.busy_id == game.id:
		return "Installing"
	if game.kind == "project":
		return "Dev"
	if game.kind == "catalog":
		var version := library.installed_version(game.id)
		if version == "":
			return "Not installed"
		if game.version != version:
			return "Update"
	return ""


func _select(id: String) -> void:
	selected = id
	_say("")
	_refresh()


func _fill_game(game: Dictionary) -> void:
	_clear(_stage_box)
	_clear(_paper_box)
	_play_button = null
	_progress = null
	if game.is_empty():
		_set_stage_color(NEUTRAL)
		_stage_box.add_child(_label("No games yet", 48, INK, _display))
		_stage_box.add_child(_label("Published games appear here on their own when you're online.", 17, INK))
		_stage_box.add_child(_row([_button("Add games", INK, PAPER, _show_add)]))
		return

	var accent := _accent(game)
	var ink := INK if accent.srgb_to_linear().get_luminance() > 0.25 else PAPER
	var inverse := PAPER if ink == INK else INK
	_set_stage_color(accent)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 24)
	_stage_box.add_child(head)
	head.add_child(_icon_rect(game, 112))
	var words := _vbox(4)
	words.size_flags_horizontal = SIZE_EXPAND_FILL
	words.size_flags_vertical = SIZE_SHRINK_CENTER
	head.add_child(words)
	var title := _label(game.name, 52, ink, _display)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.add_child(title)
	if game.get("description", "") != "":
		var about := _label(game.description, 17, ink)
		about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		words.add_child(about)
	words.add_child(_label(_version_line(game), 14, Color(ink, 0.8)))

	if updater.busy_id == game.id:
		_progress = ProgressBar.new()
		_progress.max_value = 1.0
		_progress.step = 0.001
		_progress.custom_minimum_size = Vector2(300, 48)
		_progress.add_theme_stylebox_override("background", _flat(Color(ink, 0.25), 0))
		_progress.add_theme_stylebox_override("fill", _flat(ink, 0))
		_progress.add_theme_color_override("font_color", inverse)
		_stage_box.add_child(_row([_progress, _button("Cancel", _quiet(ink), ink, updater.cancel)]))
	else:
		_stage_box.add_child(_row(_game_buttons(game, ink, inverse)))
	_fill_stats(game, accent)


func _game_buttons(game: Dictionary, ink: Color, inverse: Color) -> Array:
	var quiet := _quiet(ink)
	var out := []
	if runner.running_id == game.id:
		_play_button = _button("", ink, inverse, runner.stop, 20)
		_play_button.tooltip_text = "Force the game to close. Unsaved progress is lost."
		out.append(_play_button)
		_update_play_clock()
		return out
	var version := library.installed_version(game.id)
	var playable: bool = game.kind != "catalog" or version != ""
	if game.kind == "catalog" and game.has("url") and game.version != version:
		var size := " (%s)" % Format.size(game.size) if game.get("size", 0) > 0 else ""
		var get_it := _button(("Update" if playable else "Install") + size, ink, inverse, _install.bind(game), 20)
		get_it.disabled = updater.busy_id != "" or runner.is_running()
		out.append(get_it)
	if playable:
		var is_main := out.is_empty()
		var play := _button("Play", ink if is_main else quiet, inverse if is_main else ink, _play.bind(game), 20)
		play.disabled = runner.is_running()
		out.append(play)
		out.append(_button("Open folder", quiet, ink, _open_folder.bind(game)))
		if game.kind == "catalog":
			out.append(_button("Uninstall", quiet, ink, _uninstall.bind(game)))
		else:
			var remove := _button("Remove from list", quiet, ink, _remove.bind(game))
			remove.tooltip_text = "Your files stay where they are, and so do your stats."
			out.append(remove)
	return out


## Background for the less important buttons, dark enough to read `ink` on.
func _quiet(ink: Color) -> Color:
	return Color(INK, 0.15 if ink == INK else 0.4)


func _version_line(game: Dictionary) -> String:
	if game.kind == "project":
		return "Runs from your project folder"
	if game.kind == "exe":
		return game.path
	var version := library.installed_version(game.id)
	if version == "":
		return "Version %s" % game.version
	return "Version %s installed" % version + (", %s available" % game.version if game.version != version else "")


func _fill_stats(game: Dictionary, accent: Color) -> void:
	if game.kind == "catalog" and game.get("notes", "") != "":
		_paper_box.add_child(_label("What's new in %s" % game.version, 20, INK, _bold))
		var notes := _label(game.notes, 16, INK)
		notes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_paper_box.add_child(notes)
	var stats := log.stats(game.id)
	if stats.count == 0:
		_paper_box.add_child(_label("Playtime shows up here after the first session.", 16, INK))
		return
	var facts := HBoxContainer.new()
	facts.add_theme_constant_override("separation", 40)
	_paper_box.add_child(facts)
	for fact in [["Played", Format.duration(stats.seconds)], ["Sessions", str(stats.count)],
			["Longest", Format.duration(stats.longest)], ["Last played", Format.date(stats.last)],
			["Crashes", str(stats.crashes)]]:
		var box := _vbox(0)
		box.add_child(_label(fact[1], 26, INK, _display))
		box.add_child(_label(fact[0], 14, Color(INK, 0.7)))
		facts.add_child(box)
	var chart := PlayChart.new()
	chart.font = _body
	chart.color = accent.darkened(0.15) if accent.get_luminance() > 0.5 else accent
	chart.days = stats.days
	chart.tooltip_text = " "
	_paper_box.add_child(chart)

	_paper_box.add_child(_label("Recent sessions", 20, INK, _bold))
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 40)
	grid.add_theme_constant_override("v_separation", 8)
	_paper_box.add_child(grid)
	for s in log.recent(game.id, 8):
		var crashed: bool = s.get("result") == "crashed"
		for text in [Format.date(s.start), Format.duration(s.seconds), s.version if s.version != "" else "No version",
				RESULTS.get(s.get("result", ""), "")]:
			grid.add_child(_label(text, 15, Color("a8321a") if crashed else INK))


func _update_play_clock() -> void:
	if is_instance_valid(_play_button) and runner.is_running():
		_play_button.text = "Stop   %s" % Format.clock(log.active.get("seconds", 0.0))


func _open_folder(game: Dictionary) -> void:
	var path: String = game.get("path", "")
	if game.kind == "catalog":
		path = ProjectSettings.globalize_path(library.install_dir(game.id, library.installed_version(game.id)))
	elif game.kind == "exe":
		path = path.get_base_dir()
	OS.shell_open(path)


func _uninstall(game: Dictionary) -> void:
	if runner.running_id == game.id:
		return
	updater.uninstall(game.id)
	_say("%s was uninstalled. Your saves and stats are kept." % game.name)
	_refresh()


func _remove(game: Dictionary) -> void:
	library.remove_local(game.id)
	_refresh()


# --- Dialogs ---------------------------------------------------------------

func _show_add() -> void:
	var box := _open_dialog("Add games")
	# Running from source needs Godot, which players don't have. Setting it in Settings turns this on.
	var projects := library.find_projects(library.settings.projects_dir) if library.settings.godot_path != "" and library.settings.projects_dir != "" else []
	if projects.is_empty():
		box.add_child(_label("Published games are already in your list. Use this to add\nany other game on this computer.", 16, INK))
	else:
		box.add_child(_label("Godot projects in %s" % library.settings.projects_dir, 15, Color(INK, 0.75)))
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(560, 340)
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		box.add_child(scroll)
		var rows := _vbox(4)
		rows.size_flags_horizontal = SIZE_EXPAND_FILL
		scroll.add_child(rows)
		for project in projects:
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 12)
			rows.add_child(row)
			row.add_child(_icon_rect(project.merged({"id": "path:" + project.path}), 32))
			var title := _label(project.name, 16, INK, _bold)
			title.size_flags_horizontal = SIZE_EXPAND_FILL
			title.clip_text = true
			row.add_child(title)
			row.add_child(_label("Godot %s" % project.engine, 14, Color(INK, 0.7)))
			var add := _button("Added" if library.has_path(project.path) else "Add", INK, PAPER, Callable())
			add.custom_minimum_size.x = 84
			add.disabled = library.has_path(project.path)
			add.pressed.connect(func():
				selected = library.add_project(project.path).get("id", selected)
				add.text = "Added"
				add.disabled = true
				_refresh())
			row.add_child(add)
	box.add_child(_row([
		_button("Choose a program", INK, PAPER, func(): _pick(FileDialog.FILE_MODE_OPEN_FILE, PROGRAM_FILTER, func(path):
			selected = library.add_exe(path).get("id", selected)
			_close_dialog()
			_refresh())),
		_button("Done", Color(INK, 0.12), INK, _close_dialog)]))


func _show_settings() -> void:
	var box := _open_dialog("Settings")
	for setting in [
			["godot_path", "Godot program (only for running games from source)", FileDialog.FILE_MODE_OPEN_FILE, PROGRAM_FILTER],
			["projects_dir", "Folder of Godot projects (only for running games from source)", FileDialog.FILE_MODE_OPEN_DIR, ""]]:
		box.add_child(_label(setting[1], 16, INK, _bold))
		var value: String = library.settings[setting[0]]
		var path := _label(value if value != "" else "Not set", 15, INK)
		path.custom_minimum_size.x = 560
		path.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		box.add_child(path)
		box.add_child(_row([_button("Change", INK, PAPER, func(): _pick(setting[2], setting[3], func(chosen):
			library.settings[setting[0]] = chosen
			library.save()
			_show_settings()))]))
	box.add_child(_label("Launcher version %s" % Updater.current_version(), 15, Color(INK, 0.75)))
	box.add_child(_row([
		_button("Open stats folder", Color(INK, 0.12), INK, func(): OS.shell_open(ProjectSettings.globalize_path(Paths.root))),
		_button("Done", Color(INK, 0.12), INK, _close_dialog)]))


func _pick(mode: FileDialog.FileMode, filter: String, done: Callable) -> void:
	var dialog := FileDialog.new()
	dialog.use_native_dialog = true
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = mode
	if filter != "":
		dialog.filters = PackedStringArray([filter])
	dialog.file_selected.connect(func(path): done.call(path); dialog.queue_free())
	dialog.dir_selected.connect(func(path): done.call(path); dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered(Vector2i(800, 560))


func _open_dialog(title: String) -> VBoxContainer:
	_close_dialog()
	_overlay = ColorRect.new()
	_overlay.color = Color(INK, 0.7)
	_overlay.set_anchors_preset(PRESET_FULL_RECT)
	add_child(_overlay)
	var center := CenterContainer.new()
	center.set_anchors_preset(PRESET_FULL_RECT)
	_overlay.add_child(center)
	var panel := _panel(PAPER, 28)
	center.add_child(panel)
	var box := _vbox(14)
	panel.add_child(box)
	box.add_child(_label(title, 32, INK, _display))
	return box


func _close_dialog() -> void:
	if is_instance_valid(_overlay):
		_overlay.queue_free()
	_overlay = null


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_close_dialog()


# --- Icons and colour ------------------------------------------------------

func _icon(game: Dictionary) -> Texture2D:
	if _icons.has(game.id):
		return _icons[game.id]
	var image := Image.new()
	var loaded := false
	var path: String = game.get("icon", "")
	if game.get("icon_svg", "") is String and game.get("icon_svg", "") != "":
		loaded = image.load_svg_from_string(game.icon_svg, 2.0) == OK
	elif game.get("icon_png", "") is String and game.get("icon_png", "") != "":
		loaded = image.load_png_from_buffer(Marshalls.base64_to_raw(game.icon_png)) == OK
	elif path != "" and FileAccess.file_exists(path):
		loaded = image.load(path) == OK
	_icons[game.id] = ImageTexture.create_from_image(image) if loaded and not image.is_empty() else null
	return _icons[game.id]


func _icon_rect(game: Dictionary, side: int) -> Control:
	var texture := _icon(game)
	if texture == null:
		var box := _panel(NEUTRAL if side < 64 else NEUTRAL.lightened(0.35), 0)
		box.custom_minimum_size = Vector2(side, side)
		box.size_flags_vertical = SIZE_SHRINK_CENTER
		box.mouse_filter = MOUSE_FILTER_IGNORE
		var letter := _label(game.name.left(1).to_upper(), int(side * 0.6), INK, _display)
		letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		letter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		box.add_child(letter)
		return box
	var rect := TextureRect.new()
	rect.texture = texture
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	rect.custom_minimum_size = Vector2(side, side)
	rect.size_flags_vertical = SIZE_SHRINK_CENTER
	rect.mouse_filter = MOUSE_FILTER_IGNORE
	return rect


## The strongest colour in the game's icon becomes its page colour.
func _accent(game: Dictionary) -> Color:
	if _accents.has(game.id):
		return _accents[game.id]
	var accent := NEUTRAL
	var texture := _icon(game)
	if texture:
		var image := texture.get_image()
		image.convert(Image.FORMAT_RGBA8)
		image.resize(32, 32, Image.INTERPOLATE_BILINEAR)
		var weights := {}
		var sums := {}
		for y in 32:
			for x in 32:
				var c := image.get_pixel(x, y)
				var weight := c.a * c.s * c.v
				if c.a < 0.5 or c.s < 0.2 or c.v < 0.2:
					continue
				var hue := int(c.h * 12.0) % 12
				weights[hue] = weights.get(hue, 0.0) + weight
				sums[hue] = sums.get(hue, Color(0, 0, 0, 0)) + c * weight
		var best := -1
		for hue in weights:
			if best < 0 or weights[hue] > weights[best]:
				best = hue
		if best >= 0:
			accent = sums[best] / weights[best]
			accent.a = 1.0
	_accents[game.id] = accent
	return accent


# --- Small widgets ---------------------------------------------------------

func _make_theme() -> void:
	var base := SystemFont.new()
	base.font_names = PackedStringArray(["Bahnschrift", "DIN Alternate", "Arial"])
	_body = _font(base, 400, 100)
	_bold = _font(base, 650, 100)
	_display = _font(base, 700, 80)
	theme = Theme.new()
	theme.default_font = _body
	theme.default_font_size = 16


func _font(base: Font, weight: int, width: int) -> FontVariation:
	var font := FontVariation.new()
	font.base_font = base
	var server := TextServerManager.get_primary_interface()
	font.variation_opentype = {server.name_to_tag("wght"): weight, server.name_to_tag("wdth"): width}
	return font


func _set_stage_color(color: Color) -> void:
	_stage.add_theme_stylebox_override("panel", _flat(color, 32))


func _flat(color: Color, margin: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_content_margin_all(margin)
	return box


func _panel(color: Color, margin: int) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _flat(color, margin))
	return panel


func _vbox(gap: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", gap)
	return box


func _row(items: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	for item in items:
		row.add_child(item)
	return row


func _label(text: String, font_size: int, color: Color, font: Font = null) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if font:
		label.add_theme_font_override("font", font)
	return label


func _button(text: String, background: Color, foreground: Color, action: Callable, font_size := 16) -> Button:
	var button := Button.new()
	button.text = text
	button.add_theme_font_override("font", _bold)
	button.add_theme_font_size_override("font_size", font_size)
	var dark := background.get_luminance() < 0.2
	for state in ["normal", "hover", "pressed", "disabled"]:
		var color := background
		if state == "hover":
			color = background.lightened(0.12) if dark else background.darkened(0.08)
		elif state == "pressed":
			color = background.lightened(0.2) if dark else background.darkened(0.16)
		elif state == "disabled":
			color.a *= 0.4
		var box := _flat(color, 10)
		box.content_margin_left = 28 if font_size > 16 else 16
		box.content_margin_right = box.content_margin_left
		box.set_corner_radius_all(4)
		button.add_theme_stylebox_override(state, box)
	var focus := _flat(Color.TRANSPARENT, 0)
	focus.draw_center = false
	focus.set_border_width_all(2)
	focus.border_color = Color("5cc8ea")
	focus.set_corner_radius_all(4)
	button.add_theme_stylebox_override("focus", focus)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		button.add_theme_color_override(state, foreground)
	button.add_theme_color_override("font_disabled_color", Color(foreground, 0.7))
	if action.is_valid():
		button.pressed.connect(action)
	return button


func _clear(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()
