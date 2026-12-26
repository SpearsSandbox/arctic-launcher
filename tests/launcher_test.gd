extends SceneTree
## Run through tests/run_tests.py, which sets up the local server and a throwaway data folder.

var failures := 0
var updater: Updater
var library: Library
var last_error := ""


func _initialize() -> void:
	_run.call_deferred()


func check(name: String, ok: bool, detail: Variant = "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, "" if ok else str(detail)])
	failures += 0 if ok else 1


func _run() -> void:
	check("uses a throwaway data folder", Paths.root != "user://")
	if OS.get_cmdline_user_args().has("--part=updates"):
		await _test_updates()
	else:
		_test_paths()
		_test_sessions()
		await _test_runner()
	print("%d failed" % failures)
	quit(1 if failures else 0)


func _test_paths() -> void:
	check("slug", Paths.slug("Rock & Roll 2!") == "rock-roll-2")
	for bad in ["../x.exe", "a/../../x", "C:/x", "/x", "a\\..\\x", ""]:
		check("rejects path '%s'" % bad, not Paths.is_safe_relative(bad))
	check("accepts data/x.pck", Paths.is_safe_relative("data/x.pck"))
	Paths.delete_tree("C:/Windows/Temp/nope")
	check("won't delete its own root", DirAccess.dir_exists_absolute(Paths.root))


func _test_sessions() -> void:
	var log := SessionLog.new()
	log.begin("a", "1")
	log.tick(4.0)
	log.tick(3600.0)
	check("sleeping PC isn't playtime", log.active.seconds == 9.0, log.active)
	log.finish(0, "ok")
	log.begin("a", "2")
	log.tick(5.0)
	log.finish(3, "crashed")
	log.begin("b", "1")
	for i in 4:
		log.tick(5.0)
	# Launcher dies here; the next start should pick the session up.
	var reopened := SessionLog.new()
	check("recovers after launcher crash", reopened.stats("b").seconds == 20.0, reopened.stats("b"))
	check("recovered session is marked", reopened.recent("b", 1)[0].result == "interrupted")
	check("recovers only once", SessionLog.new().stats("b").count == 1)
	var stats := reopened.stats("a")
	check("totals", stats.seconds == 14.0 and stats.count == 2 and stats.crashes == 1 and stats.longest == 9.0, stats)
	check("today's bar", stats.days.back() == 14.0, stats.days)


func _test_runner() -> void:
	var runner := Runner.new()
	runner.log = SessionLog.new()
	root.add_child(runner)
	var windows := OS.get_name() == "Windows"
	var system := OS.get_environment("WINDIR").replace("\\", "/") + "/System32/" if windows else "/usr/bin/"
	var wait := system + ("ping.exe" if windows else "sleep")
	var wait_3: Array = ["-n", "4", "127.0.0.1"] if windows else ["3"]
	var wait_60: Array = ["-n", "60", "127.0.0.1"] if windows else ["60"]
	check("start", runner.launch("ping", "1", wait, wait_3))
	check("one game at a time", not runner.launch("x", "1", wait, wait_3))
	await runner.ended
	var s: Dictionary = runner.log.sessions.back()
	check("times a 3 s program", s.seconds > 2.0 and s.seconds < 6.0 and s.result == "ok", s)
	runner.launch("bad", "1", system + ("where.exe" if windows else "false"), ["/bogus"])
	await runner.ended
	s = runner.log.sessions.back()
	check("nonzero exit is a crash", s.result == "crashed" and s.exit_code != 0, s)
	runner.launch("long", "1", wait, wait_60)
	runner.stop()
	await runner.ended
	check("stop isn't a crash", runner.log.sessions.back().result == "stopped", runner.log.sessions.back())
	if windows:
		check("missing program", not runner.launch("none", "1", "C:/nope/nope.exe", []))


func _entry(id: String) -> Dictionary:
	for game in library.all():
		if game.id == id:
			return game
	return {}


func _install(id: String) -> void:
	last_error = ""
	await updater.install(_entry(id))


func _test_updates() -> void:
	library = Library.new()
	updater = Updater.new()
	updater.library = library
	updater.failed.connect(func(_id, message): last_error = message)
	root.add_child(updater)
	var error := await updater.refresh()
	check("reads the catalog", error == "" and not _entry("test-game").is_empty(), error)
	var game := _entry("test-game")
	check("has the long description", game.get("about") == "The long description.", game.get("about"))
	for i in 100:
		if FileAccess.file_exists(updater.banner_path(game)):
			break
		await create_timer(0.05).timeout
	check("downloads the banner", FileAccess.file_exists(updater.banner_path(game)))
	await create_timer(0.3).timeout
	check("refuses a changed banner", not FileAccess.file_exists(updater.banner_path(_entry("bad-banner"))))
	check("ignores a banner from an unsafe address", updater.banner_path({"banner": {"url": "http://x.com/a.jpg", "sha256": "ab"}}) == "")
	check("drops an entry with a bad id", library.catalog.games.all(func(g): return not g.id.contains(".")))
	await _install("test-game")
	var v1 := library.install_dir("test-game", "1.0.0")
	check("installs", last_error == "" and FileAccess.file_exists(v1.path_join("data/level.txt")), last_error)
	var command := library.launch_command(_entry("test-game"))
	check("knows what to run", command.get("exe", "").get_file().begins_with("TestGame."), command)
	var runner := Runner.new()
	runner.log = SessionLog.new()
	root.add_child(runner)
	runner.launch("test-game", command.version, command.exe, command.args)
	await runner.ended
	check("an installed game runs", runner.log.sessions.back().result == "ok", runner.log.sessions.back())
	check("skips games without a build for this system", _entry("other-system").is_empty())
	await _install("tampered")
	check("refuses a changed download", last_error.contains("doesn't match") and library.installed_version("tampered") == "", last_error)
	await _install("sneaky")
	check("refuses a zip that escapes its folder", last_error.contains("unsafe"), last_error)
	await _install("gone")
	check("reports a missing download", last_error.contains("download failed"), last_error)

	# The server swaps in the catalog with version 2 when asked.
	var http := HTTPRequest.new()
	root.add_child(http)
	http.request(updater.catalog_url.replace("catalog.json", "publish-v2"))
	await http.request_completed
	await updater.refresh()
	check("sees the update", _entry("test-game").version == "2.0.0" and library.installed_version("test-game") == "1.0.0")
	check("keeps the update history", _entry("test-game").updates.map(func(u): return u.version) == ["2.0.0", "1.0.0"], _entry("test-game").get("updates"))
	await _install("test-game")
	check("updates", last_error == "" and library.installed_version("test-game") == "2.0.0", last_error)
	check("removes the old version", not DirAccess.dir_exists_absolute(v1))
	check("remembers after restart", Library.new().installed_version("test-game") == "2.0.0")
	updater.uninstall("test-game")
	check("uninstalls", not DirAccess.dir_exists_absolute(v1.get_base_dir()))
	updater.catalog_url = "http://127.0.0.1:1/catalog.json"
	updater.catalog_timeout = 2.0
	check("offline keeps the last catalog", await updater.refresh() != "" and not _entry("test-game").is_empty())
	updater.catalog_url = "http://example.com/catalog.json"
	check("refuses plain http", (await updater.refresh()).contains("https"))
