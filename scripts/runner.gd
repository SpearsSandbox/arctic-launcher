class_name Runner
extends Node
## Starts one game at a time and times it until it exits.

signal started(id: String)
signal ended(id: String)

var log: SessionLog
var pid := -1
var running_id := ""
var _stopping := false
var _last_tick := 0


func _ready() -> void:
	var timer := Timer.new()
	timer.wait_time = 1.0
	timer.autostart = true
	timer.timeout.connect(_poll)
	add_child(timer)


func is_running() -> bool:
	return pid > 0


func launch(id: String, version: String, exe: String, args: PackedStringArray) -> bool:
	if is_running():
		return false
	pid = OS.create_process(exe, args)
	if pid <= 0:
		pid = -1
		return false
	running_id = id
	_stopping = false
	_last_tick = Time.get_ticks_msec()
	log.begin(id, version)
	started.emit(id)
	return true


func stop() -> void:
	if is_running():
		_stopping = true
		OS.kill(pid)


func _poll() -> void:
	if not is_running():
		return
	var now := Time.get_ticks_msec()
	log.tick((now - _last_tick) / 1000.0)
	_last_tick = now
	if OS.is_process_running(pid):
		return
	var code := OS.get_process_exit_code(pid)
	log.finish(code, "stopped" if _stopping else ("ok" if code == 0 else "crashed"))
	var id := running_id
	pid = -1
	running_id = ""
	ended.emit(id)
