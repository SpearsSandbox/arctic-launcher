class_name SessionLog
extends RefCounted
## One line of JSON per play session, in sessions.jsonl.
## The session in progress is saved every few seconds, so a launcher crash loses very little.

const DAYS_SHOWN := 14
const SAVE_EVERY := 10.0
## A longer gap between ticks means the PC slept, and isn't playtime.
const MAX_TICK := 5.0

var sessions: Array[Dictionary] = []
var active := {}
var _since_save := 0.0


func _init() -> void:
	var path := Paths.of("sessions.jsonl")
	if FileAccess.file_exists(path):
		for line in FileAccess.get_file_as_string(path).split("\n", false):
			var row: Variant = JSON.parse_string(line)
			if row is Dictionary and row.has("id") and row.has("start") and row.has("seconds"):
				sessions.append(row)
	var leftover: Dictionary = Paths.read_json(Paths.of("active.json"), {})
	if leftover.has("id"):
		active = leftover
		finish(-1, "interrupted")


func begin(id: String, version: String) -> void:
	active = {"id": id, "version": version, "start": int(Time.get_unix_time_from_system()), "seconds": 0.0}
	_since_save = 0.0
	Paths.write_json(Paths.of("active.json"), active)


func tick(delta: float) -> void:
	if active.is_empty():
		return
	active.seconds += minf(delta, MAX_TICK)
	_since_save += delta
	if _since_save >= SAVE_EVERY:
		_since_save = 0.0
		Paths.write_json(Paths.of("active.json"), active)


## result: "ok", "crashed", "stopped" (from the launcher) or "interrupted" (launcher died first).
func finish(exit_code: int, result: String) -> void:
	if active.is_empty():
		return
	active["exit_code"] = exit_code
	active["result"] = result
	active["seconds"] = snappedf(active.seconds, 0.1)
	sessions.append(active)
	var path := Paths.of("sessions.jsonl")
	var file := FileAccess.open(path, FileAccess.READ_WRITE if FileAccess.file_exists(path) else FileAccess.WRITE)
	if file:
		file.seek_end()
		file.store_line(JSON.stringify(active))
		file.close()
		DirAccess.remove_absolute(Paths.of("active.json"))
	active = {}


func stats(id: String) -> Dictionary:
	var out := {"seconds": 0.0, "count": 0, "last": 0, "longest": 0.0, "crashes": 0, "days": []}
	out.days.resize(DAYS_SHOWN)
	out.days.fill(0.0)
	var today := _day(Time.get_unix_time_from_system())
	for s in sessions:
		if s.id != id:
			continue
		out.seconds += s.seconds
		out.count += 1
		out.last = maxi(out.last, int(s.start))
		out.longest = maxf(out.longest, s.seconds)
		out.crashes += 1 if s.get("result") == "crashed" else 0
		var index := DAYS_SHOWN - 1 - (today - _day(s.start))
		if index >= 0 and index < DAYS_SHOWN:
			out.days[index] += s.seconds
	return out


func recent(id: String, limit: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(sessions.size() - 1, -1, -1):
		if sessions[i].id == id:
			out.append(sessions[i])
			if out.size() == limit:
				break
	return out


func total_seconds() -> float:
	var total := 0.0
	for s in sessions:
		total += s.seconds
	return total


static func _day(unix: float) -> int:
	return floori((unix + Time.get_time_zone_from_system().bias * 60.0) / 86400.0)
