class_name PlayChart
extends Control
## Bars for the last 14 days. Hover a bar for its day and time.

const INK := Color("101e2b")

var days: Array = []:
	set(value):
		days = value
		queue_redraw()
var color := Color.GRAY
var font: Font


func _init() -> void:
	custom_minimum_size = Vector2(0, 110)
	size_flags_horizontal = SIZE_EXPAND_FILL


func _draw() -> void:
	if days.is_empty():
		return
	var base := size.y - 22.0
	var top: float = maxf(days.max(), 60.0)
	var step := size.x / days.size()
	for i in days.size():
		var x := i * step
		var height: float = days[i] / top * (base - 4.0)
		draw_rect(Rect2(x + 3, base - 2, step - 6, 2), Color(INK, 0.18))
		if height > 0.0:
			draw_rect(Rect2(x + 3, base - maxf(height, 4.0), step - 6, maxf(height, 4.0)), color)
		var label: String = "Today" if i == days.size() - 1 else _date(i).weekday
		draw_string(font, Vector2(x, size.y - 4), label, HORIZONTAL_ALIGNMENT_CENTER, step, 13, Color(INK, 0.7))


func _get_tooltip(at: Vector2) -> String:
	if days.is_empty():
		return ""
	var i := clampi(int(at.x / (size.x / days.size())), 0, days.size() - 1)
	return "%s: %s" % [_date(i).full, Format.duration(days[i])]


func _date(index: int) -> Dictionary:
	var unix: float = Time.get_unix_time_from_system() + Time.get_time_zone_from_system().bias * 60
	var d := Time.get_datetime_dict_from_unix_time(int(unix) - (days.size() - 1 - index) * 86400)
	return {"weekday": ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][d.weekday],
			"full": "%s %d" % [Format.MONTHS[d.month - 1], d.day]}
