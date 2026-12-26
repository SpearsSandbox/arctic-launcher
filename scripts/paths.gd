class_name Paths
## Where launcher data lives, plus small file helpers.
## Pass `-- --data-dir=C:/somewhere` to use a separate data folder (the tests do).

static var root := _initial_root()


static func _initial_root() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--data-dir="):
			return arg.trim_prefix("--data-dir=").replace("\\", "/").trim_suffix("/") + "/"
	return "user://"


static func of(relative: String) -> String:
	return root + relative


static func read_json(path: String, fallback: Variant) -> Variant:
	if not FileAccess.file_exists(path):
		return fallback
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or typeof(json.data) != typeof(fallback):
		push_warning("Ignoring unreadable file: " + path)
		return fallback
	return json.data


## Writes to a temporary file first, so a crash can't leave a half-written one.
static func write_json(path: String, data: Variant) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		push_error("Can't write " + path)
		return
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	DirAccess.rename_absolute(path + ".tmp", path)


## Deletes a folder, but only one inside the launcher's own data folder.
static func delete_tree(path: String) -> void:
	if not path.begins_with(root) or path.contains("..") or path.trim_suffix("/") == root.trim_suffix("/"):
		push_error("Refusing to delete " + path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for sub in dir.get_directories():
		delete_tree(path.path_join(sub))
	for file in dir.get_files():
		dir.remove(file)
	DirAccess.remove_absolute(path)


static func slug(text: String) -> String:
	var out := ""
	for c in text.to_lower():
		out += c if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") else "-"
	while out.contains("--"):
		out = out.replace("--", "-")
	return out.trim_prefix("-").trim_suffix("-")


## True for a plain relative path that stays inside the folder it's joined to.
static func is_safe_relative(path: String) -> bool:
	if path.is_empty() or path.begins_with("/") or path.contains("\\") or path.contains(":"):
		return false
	return not path.split("/").has("..")
