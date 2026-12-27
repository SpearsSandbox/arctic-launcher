class_name Updater
extends Node
## Reads the published catalog, and downloads, checks and installs builds.

signal catalog_changed
signal progress(id: String, ratio: float)
signal installed(id: String)
signal banner_ready(id: String)
signal failed(id: String, message: String)

const LAUNCHER_ID := "arctic-launcher"
const REFRESH_SECONDS := 600.0

var library: Library
var busy_id := ""
var catalog_url := ""
var catalog_timeout := 15.0
## Folder holding a new launcher version, once it's downloaded and ready to swap in.
var staged_launcher := ""
var _http: HTTPRequest
var _cancelled := false


func _ready() -> void:
	var config: Dictionary = Paths.read_json("res://launcher_config.json", {})
	catalog_url = config.get("catalog_url", "")
	if catalog_url == "" and config.get("hub_repo", "") != "":
		catalog_url = "https://raw.githubusercontent.com/%s/catalog/catalog.json" % config.hub_repo
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--catalog-url="):
			catalog_url = arg.trim_prefix("--catalog-url=")
	var timer := Timer.new()
	timer.wait_time = REFRESH_SECONDS
	timer.autostart = true
	timer.timeout.connect(refresh)
	add_child(timer)


func _process(_delta: float) -> void:
	if _http and _http.get_body_size() > 0:
		progress.emit(busy_id, float(_http.get_downloaded_bytes()) / _http.get_body_size())


## Returns an error message, or "" when the catalog is up to date.
func refresh() -> String:
	if catalog_url == "":
		return ""
	if not _allowed_url(catalog_url):
		return "The catalog address must start with https://"
	var body := await _fetch(catalog_url, catalog_timeout)
	if body.is_empty():
		return "Couldn't reach the game catalog. Installed games still work."
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not data is Dictionary or not data.get("games") is Array:
		return "The game catalog is damaged."
	data.games = data.games.map(_for_this_system).filter(_valid_entry)
	data["launcher"] = _for_this_system(data.get("launcher"))
	library.catalog = data
	Paths.write_json(Paths.of("catalog.json"), data)
	catalog_changed.emit()
	_fetch_banners()
	return ""


## Downloads something small. GitHub is sometimes too busy for a moment, so those answers get another try.
## Empty when it didn't work.
func _fetch(url: String, timeout: float) -> PackedByteArray:
	for wait: float in [0.5, 1.5, 4.0, 0.0]:
		var http := HTTPRequest.new()
		http.timeout = timeout
		http.body_size_limit = 8 * 1024 * 1024
		add_child(http)
		if http.request(url) != OK:
			http.queue_free()
			break
		var response: Array = await http.request_completed
		http.queue_free()
		if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200:
			return response[3]
		var busy: bool = response[1] == 429 or response[1] >= 500
		if not busy or wait == 0.0:
			break
		await get_tree().create_timer(wait).timeout
	return PackedByteArray()


## Where a game's banner is, or will be once it's downloaded. "" when it has none.
func banner_path(game: Dictionary) -> String:
	if game.get("banner_file", "") != "":
		return game.banner_file
	var banner: Variant = game.get("banner")
	if not banner is Dictionary or not str(banner.get("sha256", "")).is_valid_hex_number() \
			or not _allowed_url(str(banner.get("url", ""))):
		return ""
	return Paths.of("banners/%s.jpg" % banner.sha256)


func _fetch_banners() -> void:
	DirAccess.make_dir_recursive_absolute(Paths.of("banners"))
	for game in library.catalog.games:
		var path := banner_path(game)
		if path == "" or FileAccess.file_exists(path):
			continue
		var body := await _fetch(game.banner.url, 30.0)
		if not body.is_empty():
			_save_banner(path, body, game.banner.sha256)
			banner_ready.emit(game.id)


static func _save_banner(path: String, bytes: PackedByteArray, sha256: String) -> void:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(bytes)
	if hash.finish().hex_encode() != sha256:
		push_warning("A banner doesn't match what was published, so it was skipped.")
		return
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.store_buffer(bytes)
		file.close()


func install(entry: Dictionary) -> void:
	if busy_id != "":
		return
	busy_id = entry.id
	_cancelled = false
	var error := await _install(entry)
	busy_id = ""
	_http = null
	if _cancelled:
		failed.emit(entry.id, "")
	elif error != "":
		failed.emit(entry.id, error)
	else:
		installed.emit(entry.id)


func cancel() -> void:
	if _http and not _cancelled:
		_cancelled = true
		_http.cancel_request()
		_http.request_completed.emit(HTTPRequest.RESULT_REQUEST_FAILED, 0, PackedStringArray(), PackedByteArray())


func launcher_update() -> Dictionary:
	var entry: Variant = library.catalog.get("launcher")
	if not is_packaged() or not entry is Dictionary or not _valid_entry(entry):
		return {}
	return {} if entry.version == current_version() else entry


static func current_version() -> String:
	return ProjectSettings.get_setting("application/config/version", "")


## The file players start. For an AppImage that's the .AppImage itself, not the program inside it.
static func launcher_path() -> String:
	var app_image := OS.get_environment("APPIMAGE") if OS.get_name() == "Linux" else ""
	return app_image if app_image != "" else OS.get_executable_path()


## False when running from the project folder, where there's nothing to replace.
static func is_packaged() -> bool:
	return not FileAccess.file_exists("res://project.godot")


func _install(entry: Dictionary) -> String:
	var download := Paths.of("downloads/%s.download" % entry.id)
	DirAccess.make_dir_recursive_absolute(download.get_base_dir())
	_http = HTTPRequest.new()
	_http.use_threads = true
	_http.download_file = download
	add_child(_http)
	var http := _http
	if http.request(entry.url) != OK:
		http.queue_free()
		return "Couldn't start the download."
	var response: Array = await http.request_completed
	_http = null
	http.queue_free()
	await http.tree_exited
	if _cancelled:
		DirAccess.remove_absolute(download)
		return ""
	if response[0] != HTTPRequest.RESULT_SUCCESS or response[1] != 200:
		DirAccess.remove_absolute(download)
		return "The download failed. Check your connection and try again."

	var is_launcher: bool = entry.id == LAUNCHER_ID
	var target := Paths.of("launcher-update/%s" % entry.version) if is_launcher \
			else library.install_dir(entry.id, entry.version)
	var result := [""]
	var task := WorkerThreadPool.add_task(func(): result[0] = _unpack(download, entry, target))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	DirAccess.remove_absolute(download)
	if result[0] != "":
		return result[0]

	if is_launcher:
		staged_launcher = target
		return ""
	library.installed[entry.id] = {"version": entry.version, "exe": entry.exe, "name": entry.name,
			"description": entry.get("description", "")}
	library.save()
	var parent := target.get_base_dir()
	for old in DirAccess.get_directories_at(parent):
		if old != entry.version:
			Paths.delete_tree(parent.path_join(old))
	return ""


func uninstall(id: String) -> void:
	library.installed.erase(id)
	library.save()
	Paths.delete_tree(Paths.of("games/" + id))


## Runs on a worker thread. The build only lands in `target` once every file is out.
static func _unpack(download: String, entry: Dictionary, target: String) -> String:
	if FileAccess.get_sha256(download) != entry.sha256:
		return "The download doesn't match what was published, so it wasn't installed."
	var staging := target + ".partial"
	Paths.delete_tree(staging)
	var error := _unzip(download, staging) if entry.url.ends_with(".zip") else _copy_single(download, staging, entry.exe)
	if error != "":
		return error
	if not FileAccess.file_exists(staging.path_join(entry.exe)):
		return "The build is missing %s." % entry.exe
	_make_executable(staging.path_join(entry.exe))
	Paths.delete_tree(target)
	if DirAccess.rename_absolute(staging, target) != OK:
		return "Couldn't finish installing. Close the game and try again."
	return ""


static func _copy_single(download: String, staging: String, file_name: String) -> String:
	DirAccess.make_dir_recursive_absolute(staging)
	var error := DirAccess.copy_absolute(download, staging.path_join(file_name))
	return "" if error == OK else "Couldn't write the download. Is the disk full?"


static func _unzip(zip: String, staging: String) -> String:
	var reader := ZIPReader.new()
	if reader.open(zip) != OK:
		return "The download is damaged."
	for path in reader.get_files():
		if path.ends_with("/"):
			continue
		if not Paths.is_safe_relative(path):
			reader.close()
			return "The build contains an unsafe file path, so it wasn't installed."
		var destination := staging.path_join(path)
		DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
		var file := FileAccess.open(destination, FileAccess.WRITE)
		if file == null or not file.store_buffer(reader.read_file(path)):
			reader.close()
			return "Couldn't write the game's files. Is the disk full?"
		file.close()
	reader.close()
	return ""


static func _make_executable(path: String) -> void:
	if OS.get_name() == "Linux":
		FileAccess.set_unix_permissions(path, 0x1ED)  # rwxr-xr-x


## Swaps in the staged launcher: the new copy starts, waits for this one to exit,
## copies itself over the old files and starts from there.
func apply_launcher_update() -> bool:
	var exe: String = library.catalog.launcher.exe
	var args := _engine_args()
	args.append("--apply-update=" + launcher_path())
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--data-dir=") or arg.begins_with("--catalog-url="):
			args.append(arg)
	return OS.create_process(ProjectSettings.globalize_path(staged_launcher.path_join(exe)), args) > 0


## Runs in the new copy. `old_exe` is the launcher being replaced.
static func finish_launcher_update(old_exe: String) -> void:
	var me := launcher_path()
	var from := me.get_base_dir()
	var to := old_exe.get_base_dir()
	var files := DirAccess.get_files_at(from)
	for file in files:
		if DirAccess.copy_absolute(from.path_join(file), to.path_join(file + ".new")) != OK:
			push_error("Launcher update failed: can't write to " + to)
			files = PackedStringArray()
			break
	for file in files:
		var target := to.path_join(old_exe.get_file() if file == me.get_file() else file)
		_make_executable(to.path_join(file + ".new"))
		for attempt in 60:
			if DirAccess.rename_absolute(to.path_join(file + ".new"), target) == OK:
				break
			OS.delay_msec(250)
	var args := _engine_args()
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--apply-update=") and arg != "--update-now":
			args.append(arg)
	OS.create_process(old_exe, args)


static func _engine_args() -> PackedStringArray:
	return PackedStringArray(["--headless", "--"] if DisplayServer.get_name() == "headless" else ["--"])


## The catalog lists a build per system. This keeps the one that runs here.
static func _for_this_system(entry: Variant) -> Dictionary:
	if not entry is Dictionary or not entry.get("builds") is Dictionary:
		return {}
	var build: Variant = entry.builds.get(OS.get_name().to_lower())
	if not build is Dictionary:
		return {}
	var out: Dictionary = entry.merged(build, true)
	out.erase("builds")
	return out


static func _allowed_url(url: String) -> bool:
	return url.begins_with("https://") or url.begins_with("http://127.0.0.1:")


static func _valid_entry(entry: Variant) -> bool:
	if not entry is Dictionary:
		return false
	for key in ["id", "name", "version", "url", "sha256", "exe"]:
		if not entry.get(key) is String or entry[key] == "":
			return false
	return entry.id == Paths.slug(entry.id) and entry.version.is_valid_filename() \
			and not entry.version.begins_with(".") and Paths.is_safe_relative(entry.exe) and _allowed_url(entry.url)
