class_name GameSort
## The orders games can be shown in on Home.

const BY := {
	"last_played": {"label": "Last played", "order": "Newest first", "reversed": "Oldest first"},
	"name": {"label": "Name", "order": "A to Z", "reversed": "Z to A"},
	"playtime": {"label": "Playtime", "order": "Most first", "reversed": "Least first"},
	"sessions": {"label": "Times played", "order": "Most first", "reversed": "Least first"},
	"updated": {"label": "Last updated", "order": "Newest first", "reversed": "Oldest first"},
}


## Games without a date go last either way. Games that tie are in alphabetical order.
static func sorted(games: Array[Dictionary], log: SessionLog, by: String, reversed: bool) -> Array[Dictionary]:
	var values := {}
	for game in games:
		var stats := log.stats(game.id)
		values[game.id] = {"last_played": stats.last, "playtime": stats.seconds, "sessions": stats.count,
				"updated": updated(game)}.get(by, 0)
	var out := games.duplicate()
	out.sort_custom(func(a, b):
		var x: float = values[a.id]
		var y: float = values[b.id]
		if x == y:
			var order: int = a.name.naturalnocasecmp_to(b.name)
			return order > 0 if reversed and by == "name" else order < 0
		if by in ["last_played", "updated"] and (x == 0.0 or y == 0.0):
			return y == 0.0
		return x < y if reversed else x > y)
	return out


## When the game's newest version came out, or 0 if that isn't known.
static func updated(game: Dictionary) -> int:
	var published := str(game.get("published", "")).left(19)
	return Time.get_unix_time_from_datetime_string(published) if published.length() == 19 else 0
