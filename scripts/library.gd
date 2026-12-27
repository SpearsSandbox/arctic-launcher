class_name Library
extends RefCounted
## Every game the launcher knows about. Three kinds:
##   project - a Godot project folder, run with the Godot editor binary (for you, while developing)
##   exe     - any program already on this computer
##   catalog - a published build, installed and updated by the launcher

var local_games: Array = []
var installed := {}
var settings := {"godot_path": "", "projects_dir": "", "sort": "last_played", "sort_reversed": false}
var catalog := {}


func _init() -> void:
	var data: Dictionary = Paths.read_json(Paths.of("library.json"), {})
	local_games = data.get("local_games", [])
	for game in local_games:
		if game.kind == "project":
			# Pick up a new title, icon or description from the project itself.
			game.merge(project_info(game.path), true)
	installed = data.get("installed", {})
	settings.merge(data.get("settings", {}), true)
	catalog = Paths.read_json(Paths.of("catalog.json"), {})
	if settings.godot_path == "" and OS.has_feature("editor"):
		settings.godot_path = OS.get_executable_path()
	if settings.projects_dir == "":
		var guess := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("Godot")
		if DirAccess.dir_exists_absolute(guess):
			settings.projects_dir = guess


func save() -> void:
	Paths.write_json(Paths.of("library.json"),
			{"local_games": local_games, "installed": installed, "settings": settings})


func all() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry in catalog.get("games", []):
		var game: Dictionary = entry.duplicate()
		game["kind"] = "catalog"
		out.append(game)
	# A game pulled from the catalog stays playable for anyone who has it.
	for id in installed:
		if not out.any(func(g): return g.id == id):
			var game: Dictionary = installed[id].duplicate()
			game.merge({"id": id, "kind": "catalog", "name": id})
			out.append(game)
	for entry in local_games:
		out.append(entry)
	return out


func has_path(path: String) -> bool:
	return local_games.any(func(g): return g.path == path)


func add_project(dir: String) -> Dictionary:
	var info := project_info(dir)
	return {} if info.is_empty() else _add("project", dir, info)


func add_exe(path: String) -> Dictionary:
	return _add("exe", path, {"name": path.get_file().get_basename(), "description": "", "icon": "", "version": ""})


func _add(kind: String, path: String, info: Dictionary) -> Dictionary:
	if has_path(path):
		return {}
	var base := "%s:%s" % ["dev" if kind == "project" else "exe", Paths.slug(info.name)]
	var id := base
	var n := 2
	while local_games.any(func(g): return g.id == id):
		id = "%s-%d" % [base, n]
		n += 1
	var game := {"id": id, "kind": kind, "path": path, "name": info.name,
			"description": info.description, "icon": info.icon, "version": info.version}
	local_games.append(game)
	save()
	return game


func remove_local(id: String) -> void:
	local_games = local_games.filter(func(g): return g.id != id)
	save()


func installed_version(id: String) -> String:
	return installed.get(id, {}).get("version", "")


func install_dir(id: String, version: String) -> String:
	return Paths.of("games/%s/%s" % [id, version])


## What to run: {exe, args, version} or {error}.
func launch_command(game: Dictionary) -> Dictionary:
	match game.kind:
		"project":
			if not FileAccess.file_exists(game.path.path_join("project.godot")):
				return {"error": "The project folder has moved or been deleted."}
			if not FileAccess.file_exists(settings.godot_path):
				return {"error": "Set where Godot is in Settings first."}
			if not DirAccess.dir_exists_absolute(game.path.path_join(".godot")):
				return {"error": "Open this project in the Godot editor once so it can import its files."}
			return {"exe": settings.godot_path, "args": PackedStringArray(["--path", game.path]),
					"version": project_info(game.path).get("version", "")}
		"exe":
			if not FileAccess.file_exists(game.path):
				return {"error": "The program has moved or been deleted."}
			return {"exe": game.path, "args": PackedStringArray(), "version": ""}
	var version := installed_version(game.id)
	var exe := install_dir(game.id, version).path_join(installed.get(game.id, {}).get("exe", ""))
	if version == "" or not FileAccess.file_exists(exe):
		return {"error": "The game's files are missing. Uninstall it, then install it again."}
	return {"exe": ProjectSettings.globalize_path(exe), "args": PackedStringArray(), "version": version}


## Godot projects directly inside a folder, most recently changed first.
func find_projects(parent: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for sub in DirAccess.get_directories_at(parent):
		var dir := parent.path_join(sub)
		var info := project_info(dir)
		if not info.is_empty() and dir != ProjectSettings.globalize_path("res://").trim_suffix("/"):
			info["path"] = dir
			info["modified"] = FileAccess.get_modified_time(dir.path_join("project.godot"))
			out.append(info)
	out.sort_custom(func(a, b): return a.modified > b.modified)
	return out


static func project_info(dir: String) -> Dictionary:
	var file := dir.path_join("project.godot")
	var config := ConfigFile.new()
	if not FileAccess.file_exists(file) or config.load(file) != OK:
		return {}
	var icon: String = config.get_value("application", "config/icon", "")
	var store := dir.path_join("store")
	var about := store.path_join("description.txt")
	var features: PackedStringArray = config.get_value("application", "config/features", PackedStringArray())
	return {
		"name": config.get_value("application", "config/name", dir.get_file()),
		"description": config.get_value("application", "config/description", ""),
		"version": config.get_value("application", "config/version", ""),
		"icon": dir.path_join(icon.trim_prefix("res://")) if icon.begins_with("res://") else "",
		"about": FileAccess.get_file_as_string(about).strip_edges() if FileAccess.file_exists(about) else "",
		"banner_file": store.path_join("banner.jpg"),
		"engine": features[0] if features.size() > 0 else "?",
	}
