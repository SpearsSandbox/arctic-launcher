class_name Banner
extends Control
## The picture at the top of a game's page. The page rises into it as an icy ridge.
## Games without a picture get mountains in their own colour.

const RIDGE_HEIGHT := 78.0
const FRONT := [Vector2(0, 0.66), Vector2(0.06, 0.42), Vector2(0.12, 0.74), Vector2(0.21, 0.56), Vector2(0.29, 0.88),
		Vector2(0.41, 0.76), Vector2(0.54, 0.92), Vector2(0.66, 0.7), Vector2(0.73, 0.84), Vector2(0.845, 0.28),
		Vector2(0.9, 0.58), Vector2(0.94, 0.46), Vector2(1, 0.76)]
const BACK := [Vector2(0, 0.28), Vector2(0.09, 0.6), Vector2(0.18, 0.22), Vector2(0.27, 0.62), Vector2(0.4, 0.5),
		Vector2(0.58, 0.78), Vector2(0.77, 0.12), Vector2(0.86, 0.5), Vector2(1, 0.0)]

var texture: Texture2D
var accent := Color.GRAY
var page := Color.WHITE


func _init() -> void:
	clip_contents = true
	mouse_filter = MOUSE_FILTER_IGNORE
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS


func show_game(new_texture: Texture2D, new_accent: Color) -> void:
	texture = new_texture
	accent = new_accent
	queue_redraw()


func _draw() -> void:
	if texture:
		# Fill the space and trim whatever doesn't fit, evenly on both sides.
		var source := texture.get_size()
		var visible_part := size / maxf(size.x / source.x, size.y / source.y)
		draw_texture_rect_region(texture, Rect2(Vector2.ZERO, size), Rect2((source - visible_part) / 2.0, visible_part))
	else:
		var top := accent.darkened(0.45)
		var low := accent.lightened(0.2)
		draw_polygon([Vector2.ZERO, Vector2(size.x, 0), size, Vector2(0, size.y)], [top, top, low, low])
		_ridge(BACK, size.y * 0.3, size.y * 0.55, accent.lightened(0.12))
		_ridge(FRONT, size.y * 0.45, size.y * 0.5, accent.lightened(0.38))
	var y := size.y - RIDGE_HEIGHT
	_ridge(BACK, y, RIDGE_HEIGHT, Color(page.lerp(accent, 0.3), 0.82))
	_ridge(FRONT, y, RIDGE_HEIGHT, page)
	_facets(y)


func _ridge(points: Array, y: float, height: float, color: Color) -> void:
	var edge := PackedVector2Array()
	for p in points:
		edge.append(Vector2(p.x * size.x, y + p.y * height))
	var shape := edge.duplicate()
	shape.append(size + Vector2(0, 2))
	shape.append(Vector2(0, size.y + 2))
	draw_colored_polygon(shape, color)
	if color.a == 1.0:
		draw_polyline(edge, color, 2.0, true)


## The shaded side of each peak.
func _facets(y: float) -> void:
	for i in range(1, FRONT.size() - 1):
		if FRONT[i].y < FRONT[i - 1].y and FRONT[i].y < FRONT[i + 1].y:
			var peak := Vector2(FRONT[i].x * size.x, y + FRONT[i].y * RIDGE_HEIGHT)
			var foot := Vector2(FRONT[i + 1].x * size.x, y + FRONT[i + 1].y * RIDGE_HEIGHT)
			var middle := Vector2(lerpf(peak.x, foot.x, 0.25), minf(foot.y + 6.0, size.y))
			draw_colored_polygon([peak, foot, middle], page.lerp(accent, 0.22))
