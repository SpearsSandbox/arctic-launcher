class_name Format
## Turns numbers into text people read.

const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


static func duration(seconds: float) -> String:
	var s := int(seconds)
	if s <= 0:
		return "None"
	if s < 60:
		return "%d s" % s
	if s < 3600:
		return "%d min" % (s / 60)
	return "%d h %d min" % [s / 3600, s % 3600 / 60]


static func clock(seconds: float) -> String:
	var s := int(seconds)
	return "%d:%02d:%02d" % [s / 3600, s % 3600 / 60, s % 60] if s >= 3600 else "%d:%02d" % [s / 60, s % 60]


static func date(unix: float) -> String:
	if unix <= 0:
		return "Never"
	var bias: int = Time.get_time_zone_from_system().bias * 60
	var now := int(Time.get_unix_time_from_system()) + bias
	var then := int(unix) + bias
	var days := now / 86400 - then / 86400
	if days <= 0:
		return "Today"
	if days == 1:
		return "Yesterday"
	var d := Time.get_datetime_dict_from_unix_time(then)
	var text := "%s %d" % [MONTHS[d.month - 1], d.day]
	return text if days < 300 else "%s, %d" % [text, d.year]


static func size(bytes: float) -> String:
	return "%.0f MB" % maxf(bytes / 1048576.0, 1.0)
