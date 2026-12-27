extends Control
## The launcher window: game list on the left, Home or the selected game on the right.

const INK := Color("101e2b")
const PAPER := Color("eef5f8")
const SNOW := Color.WHITE
const NEUTRAL := Color("6fb4d3")
const GLACIER := Color("0d6a96")
const AURORA := Color("7be0c3")
const RESULTS := {"ok": "Exited normally", "crashed": "Crashed", "stopped": "Stopped from launcher",
		"interrupted": "Launcher closed early"}

const SIDE_WIDTH := 256
const PAGE_MARGIN := 44
const CARD_GAP := 24
const MIN_CARD_WIDTH := 300

var PROGRAM_FILTER := "*.exe" if OS.get_name() == "Windows" else ""

var library := Library.new()
var log := SessionLog.new()
var runner := Runner.new()
var updater := Updater.new()

## The open game, or "" for Home.
var selected := ""
var showing_stats := false
var quit_after_game := false
var _icons := {}
var _accents := {}
var _banners := {}
var _body: FontVariation
var _bold: FontVariation
var _display: FontVariation

var _list: VBoxContainer
var _banner: Banner
var _margin: MarginContainer
var _head: HBoxContainer
var _page: VBoxContainer
var _scroll: ScrollContainer
var _scroll_edges: MarginContainer
var _status: Label
var _play_button: Button
var _progress: ProgressBar
var _overlay: Control
var _cards: HFlowContainer
var _card_banners := {}
var _installing_button: Button


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--apply-update="):
			Updater.finish_launcher_update(arg.trim_prefix("--apply-update="))
			get_tree().quit()
			return
	get_window().min_size = Vector2i(1040, 660)
	get_tree().auto_accept_quit = false
	_make_theme()
	_build_layout()

	runner.log = log
	updater.library = library
	add_child(runner)
	add_child(updater)
	runner.started.connect(_on_game_started)
	runner.ended.connect(_on_game_ended)
	updater.catalog_changed.connect(_on_catalog_changed)
	updater.banner_ready.connect(_on_banner_ready)
	resized.connect(_on_resized)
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
	_say("%s closed with an error (code %d). It's marked as a crash in Stats." % [_game(id).get("name", id), last.exit_code]
			if last.result == "crashed" else "")
	_refresh()


func _install(game: Dictionary) -> void:
	_say("")
	updater.install(game)
	_refresh()


func _on_progress(id: String, ratio: float) -> void:
	if id == selected and is_instance_valid(_progress):
		_progress.value = ratio
	elif is_instance_valid(_installing_button):
		_installing_button.text = "%d%%" % int(ratio * 100.0)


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
		selected = ""
	_fill_list(games)
	_fill_right()


func _fill_right() -> void:
	_clear(_head)
	_clear(_page)
	_play_button = null
	_progress = null
	_installing_button = null
	_card_banners.clear()
	var home := selected == ""
	_banner.visible = not home
	_margin.add_theme_constant_override("margin_top", 36 if home else 4)
	# On Home the scroll area reaches past the page's edges, so card shadows and the scroll bar fit beside the cards.
	_scroll_edges.add_theme_constant_override("margin_left", -8 if home else 0)
	_scroll_edges.add_theme_constant_override("margin_right", -24 if home else 0)
	if home:
		_fill_home()
	else:
		_fill_game(_game(selected))


func _build_layout() -> void:
	var row := HBoxContainer.new()
	row.set_anchors_preset(PRESET_FULL_RECT)
	row.add_theme_constant_override("separation", 0)
	add_child(row)

	var side := _panel(INK, 18)
	side.custom_minimum_size.x = SIDE_WIDTH
	row.add_child(side)
	var side_box := _vbox(22)
	side.add_child(side_box)
	var brand := _row([_picture(load("res://icon.png"), 44), _label("Arctic", 36, PAPER, _display)])
	side_box.add_child(brand)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side_box.add_child(scroll)
	_list = _vbox(6)
	_list.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(_list)
	var links := _vbox(2)
	side_box.add_child(links)
	for link in [["Add games", _show_add], ["Settings", _show_settings]]:
		var button := _button(link[0], INK, Color(PAPER, 0.8), link[1])
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		links.add_child(button)

	var right := _panel(PAPER, 0)
	right.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(right)
	var right_box := _vbox(0)
	right.add_child(right_box)
	_banner = Banner.new()
	_banner.page = PAPER
	right_box.add_child(_banner)
	_margin = MarginContainer.new()
	_margin.size_flags_vertical = SIZE_EXPAND_FILL
	for edge in [["margin_left", PAGE_MARGIN], ["margin_right", PAGE_MARGIN], ["margin_bottom", 20]]:
		_margin.add_theme_constant_override(edge[0], edge[1])
	right_box.add_child(_margin)
	var column := _vbox(20)
	_margin.add_child(column)
	_head = HBoxContainer.new()
	_head.add_theme_constant_override("separation", 10)
	column.add_child(_head)
	_status = _label("", 16, GLACIER, _bold)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	column.add_child(_status)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll_edges = MarginContainer.new()
	_scroll_edges.size_flags_vertical = SIZE_EXPAND_FILL
	column.add_child(_scroll_edges)
	_scroll_edges.add_child(_scroll)
	_page = _vbox(24)
	_page.size_flags_horizontal = SIZE_EXPAND_FILL
	_scroll.add_child(_page)
	_size_banner(false)


func _on_resized() -> void:
	_size_banner(false)
	_fill_right()


## The banner makes room for the numbers when stats are open.
func _size_banner(animate: bool) -> void:
	var height := clampf(size.y * (0.22 if showing_stats else 0.44), 140.0, 560.0)
	if animate:
		create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT) \
				.tween_property(_banner, "custom_minimum_size:y", height, 0.3)
	else:
		_banner.custom_minimum_size.y = height


func _fill_list(games: Array[Dictionary]) -> void:
	_clear(_list)
	var update := updater.launcher_update()
	if not update.is_empty():
		var button := _button("Update Arctic", AURORA, INK, _install.bind(update))
		button.disabled = updater.busy_id != "" or runner.is_running()
		_list.add_child(button)
	var home := _button("Home", PAPER if selected == "" else INK, INK if selected == "" else PAPER, _select.bind(""))
	home.alignment = HORIZONTAL_ALIGNMENT_LEFT
	home.custom_minimum_size.y = 44
	_list.add_child(home)
	for game in games:
		var is_selected: bool = game.id == selected
		var ink := INK if is_selected else PAPER
		var button := _button("", PAPER if is_selected else INK, ink, _select.bind(game.id))
		button.custom_minimum_size.y = 54
		_list.add_child(button)
		var row := _row([_icon_rect(game, 34)])
		row.set_anchors_preset(PRESET_FULL_RECT)
		row.offset_left = 10
		row.offset_right = -12
		row.mouse_filter = MOUSE_FILTER_IGNORE
		button.add_child(row)
		var words := _vbox(-2)
		words.size_flags_horizontal = SIZE_EXPAND_FILL
		words.size_flags_vertical = SIZE_SHRINK_CENTER
		words.mouse_filter = MOUSE_FILTER_IGNORE
		row.add_child(words)
		var title := _label(game.name, 16, ink, _bold)
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title.clip_text = true
		words.add_child(title)
		var note := _list_note(game)
		if note != "":
			var is_news := note in ["Playing", "Update ready"]
			words.add_child(_label(note, 13, (GLACIER if is_selected else AURORA) if is_news else Color(ink, 0.7)))


func _list_note(game: Dictionary) -> String:
	if runner.running_id == game.id:
		return "Playing"
	if updater.busy_id == game.id:
		return "Installing"
	if game.kind == "project":
		return "From source"
	if game.kind == "catalog":
		var version := library.installed_version(game.id)
		if version == "":
			return "Not installed"
		if game.version != version:
			return "Update ready"
	return ""


func _select(id: String) -> void:
	selected = id
	_say("")
	_show_stats(false)


func _show_stats(on: bool) -> void:
	var changed := showing_stats != on
	showing_stats = on
	_scroll.scroll_vertical = 0
	_refresh()
	if changed:
		_size_banner(true)


func _fill_home() -> void:
	var title := _label("Home", 56 if size.x >= 1200 else 42, INK, _display)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	_head.add_child(title)
	if library.all().is_empty():
		_page.add_child(_paragraph("No games yet. Published games appear here on their own when you're online.", 18))
		return

	if not GameSort.BY.has(library.settings.sort):
		library.settings.sort = GameSort.BY.keys()[0]
	var quiet := INK.lerp(PAPER, 0.88)
	var order := _button("", quiet, INK, Callable())
	order.custom_minimum_size.x = 132
	var pick := OptionButton.new()
	for by in GameSort.BY:
		pick.add_item(GameSort.BY[by].label)
	pick.select(GameSort.BY.keys().find(library.settings.sort))
	_style_button(pick, pick.text, quiet, INK, 16)
	pick.add_theme_constant_override("modulate_arrow", 1)
	pick.add_theme_constant_override("arrow_margin", 12)
	_style_menu(pick.get_popup())
	var show_order := func():
		order.text = GameSort.BY[library.settings.sort]["reversed" if library.settings.sort_reversed else "order"]
	pick.item_selected.connect(func(index):
		library.settings.sort = GameSort.BY.keys()[index]
		library.settings.sort_reversed = false
		library.save()
		show_order.call()
		_fill_cards())
	order.pressed.connect(func():
		library.settings.sort_reversed = not library.settings.sort_reversed
		library.save()
		show_order.call()
		_fill_cards())
	show_order.call()
	for item in [_label("Sort by", 16, Color(INK, 0.7)), pick, order]:
		item.size_flags_vertical = SIZE_SHRINK_CENTER
		_head.add_child(item)

	var room := MarginContainer.new()
	for edge in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		room.add_theme_constant_override(edge, 8)
	_page.add_child(room)
	_cards = HFlowContainer.new()
	_cards.add_theme_constant_override("h_separation", CARD_GAP)
	_cards.add_theme_constant_override("v_separation", CARD_GAP)
	room.add_child(_cards)
	_fill_cards()


func _fill_cards() -> void:
	_clear(_cards)
	_card_banners.clear()
	_installing_button = null
	var space := size.x - SIDE_WIDTH - PAGE_MARGIN * 2
	var columns := maxi(1, int((space + CARD_GAP) / (MIN_CARD_WIDTH + CARD_GAP)))
	var width := floorf((space - CARD_GAP * (columns - 1)) / columns)
	for game in GameSort.sorted(library.all(), log, library.settings.sort, library.settings.sort_reversed):
		_cards.add_child(_card(game, width))


func _card(game: Dictionary, width: float) -> Button:
	var picture_height := roundf(width * 0.42)
	var card := Button.new()
	card.custom_minimum_size = Vector2(width, picture_height + 92)
	card.tooltip_text = game.name
	card.set_meta("id", game.id)
	card.pressed.connect(_select.bind(game.id))
	for state in ["normal", "hover", "pressed", "focus"]:
		var box := _flat(SNOW, 0, 12)
		if state in ["hover", "pressed"]:
			box.shadow_color = Color(INK, 0.22)
			box.shadow_size = 8
		elif state == "focus":
			box.draw_center = false
			box.border_color = Color("5cc8ea")
			box.set_border_width_all(3)
			box.set_expand_margin_all(3)
			box.set_corner_radius_all(15)
		card.add_theme_stylebox_override(state, box)

	var frame := Panel.new()
	var shape := _flat(SNOW, 0)
	shape.corner_radius_top_left = 12
	shape.corner_radius_top_right = 12
	frame.add_theme_stylebox_override("panel", shape)
	frame.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	frame.mouse_filter = MOUSE_FILTER_IGNORE
	frame.size = Vector2(width, picture_height)
	card.add_child(frame)
	var banner := Banner.new()
	banner.page = SNOW
	banner.ridge_height = 26.0
	banner.size = frame.size
	banner.show_game(_banner_texture(game), _accent(game))
	frame.add_child(banner)
	_card_banners[game.id] = banner

	var row := _row([])
	row.position = Vector2(18, picture_height)
	row.size = Vector2(width - 34, 84)
	row.mouse_filter = MOUSE_FILTER_IGNORE
	card.add_child(row)
	var words := _vbox(-1)
	words.size_flags_horizontal = SIZE_EXPAND_FILL
	words.size_flags_vertical = SIZE_SHRINK_CENTER
	words.mouse_filter = MOUSE_FILTER_IGNORE
	row.add_child(words)
	var title := _label(game.name, 20, INK, _bold)
	words.add_child(title)
	for line in _card_lines(game):
		words.add_child(_label(line, 14, Color(INK, 0.7)))
	for label in words.get_children():
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.clip_text = true
	var action := _card_button(game)
	action.size_flags_vertical = SIZE_SHRINK_CENTER
	action.custom_minimum_size = Vector2(84, 42)
	row.add_child(action)
	return card


## Two facts about a game. The second follows what the cards are sorted by.
func _card_lines(game: Dictionary) -> Array[String]:
	var stats := log.stats(game.id)
	var out: Array[String] = []
	out.append("Last played %s" % _day_in_sentence(stats.last) if stats.count > 0 else "Not played yet")
	var by: String = library.settings.sort
	if by == "updated":
		var when := GameSort.updated(game)
		out.append("Updated %s" % _day_in_sentence(when) if when > 0 else "No update date")
	elif by == "sessions" and stats.count > 0:
		out.append("Played once" if stats.count == 1 else "Played %d times" % stats.count)
	elif stats.count > 0:
		out.append("%s of playtime" % Format.duration(maxf(stats.seconds, 1.0)))
	return out


func _day_in_sentence(unix: float) -> String:
	var day := Format.date(unix)
	return day.to_lower() if day in ["Today", "Yesterday"] else day


## The one thing you most likely want to do with a game. Everything else is on its page.
func _card_button(game: Dictionary) -> Button:
	var quiet := INK.lerp(PAPER, 0.88)
	if runner.running_id == game.id:
		return _button("Playing", quiet, INK, _select.bind(game.id))
	if updater.busy_id == game.id:
		_installing_button = _button("0%", quiet, INK, _select.bind(game.id))
		return _installing_button
	var version := library.installed_version(game.id)
	var button: Button
	if game.kind == "catalog" and game.has("url") and game.version != version:
		button = _button("Install" if version == "" else "Update", GLACIER, PAPER, _install.bind(game))
		button.disabled = updater.busy_id != "" or runner.is_running()
	else:
		button = _button("Play", GLACIER, PAPER, _play.bind(game))
		button.disabled = runner.is_running()
	return button


func _fill_game(game: Dictionary) -> void:
	_banner.show_game(_banner_texture(game), _accent(game))
	var words := _vbox(2)
	words.size_flags_horizontal = SIZE_EXPAND_FILL
	_head.add_child(words)
	var title := _label(game.name, 56 if size.x >= 1200 else 42, INK, _display)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.add_child(title)
	var version := _label(_version_line(game), 15, Color(INK, 0.7))
	version.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.add_child(version)
	for item in _game_buttons(game):
		item.size_flags_vertical = SIZE_SHRINK_CENTER
		item.custom_minimum_size.y = 52
		_head.add_child(item)
	if showing_stats:
		_fill_stats(game)
	else:
		_fill_about(game)


func _game_buttons(game: Dictionary) -> Array:
	var quiet := INK.lerp(PAPER, 0.88)
	var out := []
	out.append(_button("Back" if showing_stats else "Stats", quiet, INK, _show_stats.bind(not showing_stats)))
	if updater.busy_id == game.id:
		_progress = ProgressBar.new()
		_progress.max_value = 1.0
		_progress.step = 0.001
		_progress.custom_minimum_size.x = 190
		_progress.add_theme_stylebox_override("background", _flat(quiet, 0, 8))
		_progress.add_theme_stylebox_override("fill", _flat(AURORA, 0, 8))
		_progress.add_theme_color_override("font_color", INK)
		return out + [_button("Cancel", quiet, INK, updater.cancel), _progress]
	if runner.running_id == game.id:
		_play_button = _button("", INK, PAPER, runner.stop, 22)
		_play_button.tooltip_text = "Force the game to close. Unsaved progress is lost."
		_update_play_clock()
		return out + [_play_button]

	var version := library.installed_version(game.id)
	var playable: bool = game.kind != "catalog" or version != ""
	var can_get: bool = game.kind == "catalog" and game.has("url") and game.version != version
	if playable:
		out.append(_more_button(game, quiet))
		var play := _button("Play", quiet if can_get else GLACIER, INK if can_get else PAPER, _play.bind(game), 22)
		play.disabled = runner.is_running()
		out.append(play)
	if can_get:
		var get_it := _button("Update" if playable else "Install", GLACIER, PAPER, _install.bind(game), 22)
		get_it.disabled = updater.busy_id != "" or runner.is_running()
		out.append(get_it)
	return out


func _more_button(game: Dictionary, background: Color) -> MenuButton:
	var button := MenuButton.new()
	button.flat = false
	_style_button(button, "More", background, INK, 16)
	var actions := [["Open folder", _open_folder.bind(game)],
			["Uninstall", _uninstall.bind(game)] if game.kind == "catalog" else ["Remove from list", _remove.bind(game)]]
	var menu := button.get_popup()
	for action in actions:
		menu.add_item(action[0])
	menu.index_pressed.connect(func(index): actions[index][1].call())
	_style_menu(menu)
	return button


func _style_menu(menu: PopupMenu) -> void:
	menu.add_theme_stylebox_override("panel", _flat(INK, 8, 8))
	menu.add_theme_stylebox_override("hover", _flat(INK.lightened(0.15), 4, 6))
	menu.add_theme_color_override("font_color", PAPER)
	menu.add_theme_color_override("font_hover_color", PAPER)
	menu.add_theme_constant_override("v_separation", 12)


func _version_line(game: Dictionary) -> String:
	if game.kind == "project":
		return "Runs from your project folder"
	if game.kind == "exe":
		return game.path
	var version := library.installed_version(game.id)
	var download := ", %s download" % Format.size(game.size) if game.get("size", 0) > 0 else ""
	if version == "":
		return "Version %s%s" % [game.version, download]
	return "Version %s" % version + (". Version %s is ready%s." % [game.version, download] if game.version != version else "")


func _fill_about(game: Dictionary) -> void:
	var about: String = game.get("about", "")
	if about == "":
		about = game.get("description", "")
	if about != "":
		_page.add_child(_paragraph(about, 19))
	var updates: Array = game.get("updates", [])
	if updates.is_empty() and game.get("notes", "") != "":
		updates = [{"version": game.version, "notes": game.notes, "published": game.get("published", "")}]
	if updates.is_empty():
		return
	var section := _vbox(16)
	_page.add_child(section)
	section.add_child(_label("What's new", 28, INK, _display))
	for update in updates:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 24)
		section.add_child(row)
		var side := _vbox(0)
		side.custom_minimum_size.x = 110
		row.add_child(side)
		side.add_child(_label(str(update.get("version", "")), 18, GLACIER, _bold))
		var unix := Time.get_unix_time_from_datetime_string(str(update.get("published", "")).left(19))
		if unix > 0:
			side.add_child(_label(Format.date(unix), 14, Color(INK, 0.7)))
		row.add_child(_paragraph(str(update.get("notes", "")), 17))


func _fill_stats(game: Dictionary) -> void:
	var stats := log.stats(game.id)
	if stats.count == 0:
		_page.add_child(_paragraph("Nothing yet. Your playtime shows up here after you play.", 18))
		return
	var facts := HBoxContainer.new()
	facts.add_theme_constant_override("separation", 48)
	_page.add_child(facts)
	for fact in [["Played", Format.duration(stats.seconds)], ["Sessions", str(stats.count)],
			["Longest", Format.duration(stats.longest)], ["Last played", Format.date(stats.last)],
			["Crashes", str(stats.crashes)], ["All games", Format.duration(log.total_seconds())]]:
		var box := _vbox(-2)
		box.add_child(_label(fact[1], 32, INK, _display))
		box.add_child(_label(fact[0], 14, Color(INK, 0.7)))
		facts.add_child(box)
	var chart := PlayChart.new()
	chart.font = _body
	chart.color = GLACIER
	chart.days = stats.days
	chart.tooltip_text = " "
	_page.add_child(chart)

	_page.add_child(_label("Recent sessions", 28, INK, _display))
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 48)
	grid.add_theme_constant_override("v_separation", 10)
	_page.add_child(grid)
	for s in log.recent(game.id, 8):
		var crashed: bool = s.get("result") == "crashed"
		for text in [Format.date(s.start), Format.duration(s.seconds), s.version if s.version != "" else "No version",
				RESULTS.get(s.get("result", ""), "")]:
			grid.add_child(_label(text, 16, Color("a8321a") if crashed else INK))


## Text that wraps at a comfortable width, however wide the window is.
func _paragraph(text: String, font_size: int) -> Control:
	var box := HBoxContainer.new()
	box.size_flags_horizontal = SIZE_EXPAND_FILL
	box.size_flags_vertical = SIZE_SHRINK_BEGIN
	var label := _label(text, font_size, INK)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_constant_override("line_spacing", 5)
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	label.size_flags_stretch_ratio = 4.0
	box.add_child(label)
	var space := Control.new()
	space.size_flags_horizontal = SIZE_EXPAND_FILL
	box.add_child(space)
	return box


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
	var panel := _panel(PAPER, 30, 12)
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


# --- Pictures and colour ---------------------------------------------------

func _banner_texture(game: Dictionary) -> Texture2D:
	if _banners.has(game.id):
		return _banners[game.id]
	var path := updater.banner_path(game)
	if path == "" or not FileAccess.file_exists(path):
		return null
	var image := Image.load_from_file(path)
	if image == null or image.is_empty():
		return null
	image.generate_mipmaps()
	_banners[game.id] = ImageTexture.create_from_image(image)
	return _banners[game.id]


## The new list can bring new pictures, so forget the ones made from the old one.
func _on_catalog_changed() -> void:
	_icons.clear()
	_accents.clear()
	_banners.clear()
	_refresh()


func _on_banner_ready(id: String) -> void:
	_banners.erase(id)
	if id == selected:
		_banner.show_game(_banner_texture(_game(id)), _accent(_game(id)))
	elif _card_banners.has(id):
		_card_banners[id].show_game(_banner_texture(_game(id)), _accent(_game(id)))


func _picture(texture: Texture2D, side: int) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = texture
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	rect.custom_minimum_size = Vector2(side, side)
	rect.size_flags_vertical = SIZE_SHRINK_CENTER
	rect.mouse_filter = MOUSE_FILTER_IGNORE
	return rect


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
		var box := _panel(NEUTRAL, 0, 8)
		box.custom_minimum_size = Vector2(side, side)
		box.size_flags_vertical = SIZE_SHRINK_CENTER
		box.mouse_filter = MOUSE_FILTER_IGNORE
		var letter := _label(game.name.left(1).to_upper(), int(side * 0.6), INK, _display)
		letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		letter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		box.add_child(letter)
		return box
	return _picture(texture, side)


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


func _flat(color: Color, margin: int, radius := 0) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_content_margin_all(margin)
	box.set_corner_radius_all(radius)
	return box


func _panel(color: Color, margin: int, radius := 0) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _flat(color, margin, radius))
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
	_style_button(button, text, background, foreground, font_size)
	if action.is_valid():
		button.pressed.connect(action)
	return button


func _style_button(button: Button, text: String, background: Color, foreground: Color, font_size: int) -> void:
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
		box.set_corner_radius_all(8)
		button.add_theme_stylebox_override(state, box)
	var focus := _flat(Color.TRANSPARENT, 0)
	focus.draw_center = false
	focus.set_border_width_all(2)
	focus.border_color = Color("5cc8ea")
	focus.set_corner_radius_all(8)
	button.add_theme_stylebox_override("focus", focus)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		button.add_theme_color_override(state, foreground)
	button.add_theme_color_override("font_disabled_color", Color(foreground, 0.7))


func _clear(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()
