extends RefCounted

# A press opens the chooser, motion previews and releasing V commits one choice.
# The same radii define both hit testing and rendering, even near viewport edges.
const RADII := [59.0, 130.0, 203.0, 277.0]
const TINT := [Color("#bbd9ff"), Color("#70e1d6"), Color("#ffd488")]
const TITLES := ["Material", "Paint", "Sculpt"]
const PAGE := 4

var _center: Vector2
var _scale: float
var _rows: Array[Array] = []
var _materials: Array[Dictionary] = []
var _page := 0
var _ring := -1
var _item := -1
var _active: Array[String] = []


func _init(cursor: Vector2, view: Rect2, materials: Dictionary[String, Material],
		sculpt: Array, paint: Array, target: String, height_tool: String, paint_tool: String) -> void:
	_scale = clampf((minf(view.size.x, view.size.y) - 16.0) / (RADII.back() * 2.0), 0.1, 1.15)
	var edge := Vector2.ONE * (float(RADII.back()) * _scale + 5.0)
	_center = cursor.clamp(view.position + edge, view.end - edge)
	_active = [target, paint_tool, height_tool]
	for key in materials:
		if key == "@restore":
			_materials.append({"key": key, "title": "Restore", "texture": null, "color": Color("#347975")})
			if key == target:
				_page = (_materials.size() - 1) / PAGE
			continue
		var material := materials[key]
		var title := material.resource_name.strip_edges()
		if title.is_empty():
			title = material.resource_path.get_file().get_basename().capitalize()
		if key == "base":
			title = "Base · " + title
		_materials.append({"key": key, "title": title if not title.is_empty() else key.capitalize(),
				"texture": material.albedo_texture if material is BaseMaterial3D else null,
				"color": material.albedo_color if material is BaseMaterial3D else Color.GRAY})
		if key == target:
			_page = (_materials.size() - 1) / PAGE
	_rows = [[], _tool_items(paint), _tool_items(sculpt)]
	_show_page()


static func _tool_items(keys: Array) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	for key: String in keys:
		var title := "Edit Mask" if key == "region_selection" else key.capitalize()
		items.append({"key": key, "title": title})
	return items


func _show_page() -> void:
	_rows[0] = _materials.slice(_page * PAGE, (_page + 1) * PAGE)


func cycle(step: int, cursor: Vector2) -> void:
	if _materials.size() > PAGE:
		_page = posmod(_page + step, ceili(float(_materials.size()) / PAGE))
		_show_page()
		point_at(cursor)


func point_at(cursor: Vector2) -> void:
	var local := (cursor - _center) / _scale
	var distance := local.length()
	_ring = -1
	_item = -1
	for ring in _rows.size():
		var count := _rows[ring].size()
		if count and distance >= RADII[ring] and distance < RADII[ring + 1]:
			_ring = ring
			_item = posmod(roundi((local.angle() + PI * 0.5) * count / TAU), count)
			break


func choice() -> Dictionary:
	if _ring < 0:
		return {}
	return {"kind": TITLES[_ring], "key": _rows[_ring][_item].key}


func draw(canvas: Node2D) -> void:
	var outer := float(RADII.back()) * _scale
	canvas.draw_circle(_center + Vector2(0, 3), outer + 4, Color("#0000006b"), true, -1, true)
	canvas.draw_circle(_center, outer + 2, Color("#11171ef7"), true, -1, true)
	for ring in _rows.size():
		var items := _rows[ring]
		if items.is_empty():
			_label(canvas, _center - Vector2(0, 92) * _scale, "No layers", 13, TINT[ring])
			continue
		var radius := float(RADII[ring] + RADII[ring + 1]) * 0.5 * _scale
		var width := float(RADII[ring + 1] - RADII[ring]) * _scale - 3.0
		var angle := TAU / items.size()
		var tint: Color = TINT[ring]
		for index in items.size():
			var item: Dictionary = items[index]
			var selected: bool = item.key == _active[ring]
			var hover := _ring == ring and _item == index
			var axis := -PI * 0.5 + index * angle
			var from := axis - angle * 0.5 + 0.007
			var to := axis + angle * 0.5 - 0.007
			var fill := Color("#17212e").lerp(tint, 0.22 if selected else 0.07)
			var steps := maxi(12, 144 / items.size())
			canvas.draw_arc(_center, radius, from, to, steps, tint if hover else fill, width, true)
			if selected:
				canvas.draw_arc(_center, radius + width * 0.5 - 2, from, to, steps, tint, 3, true)
			var at := _center + Vector2.from_angle(axis) * radius
			var label: String = item.title.replace(" ", "\n")
			if ring == 0:
				label = String(item.key).capitalize()
				var size := Vector2(36, 27) * _scale
				var bounds := Rect2(at - size * 0.5 - Vector2(0, 10) * _scale, size)
				canvas.draw_rect(bounds.grow(1.0), Color("#11171e"))
				if item.texture:
					canvas.draw_texture_rect(item.texture, bounds, false, item.color)
				else:
					canvas.draw_rect(bounds, item.color)
				at.y += 15 * _scale
			_label(canvas, at, label, 14, Color("#101820") if hover else (tint if selected else Color.WHITE))
	var headline := "Release V"
	var detail := "to choose"
	var ink := Color.WHITE
	if _ring >= 0:
		headline = TITLES[_ring]
		ink = TINT[_ring]
		detail = _rows[_ring][_item].title
	elif _materials.size() > PAGE:
		headline = "Wheel"
		detail = "for layers"
	_label(canvas, _center - Vector2(0, 17) * _scale, headline, 14, ink)
	_label(canvas, _center + Vector2(0, 9) * _scale, _wrap(detail), 12, Color.WHITE)


func _wrap(value: String) -> String:
	if value.length() <= 13:
		return value
	var split := value.rfind(" ", 13)
	if split < 3:
		split = 13
	var tail := value.substr(split).strip_edges()
	if tail.length() > 13:
		tail = tail.left(10) + "..."
	return value.left(split) + "\n" + tail


func _label(canvas: Node2D, at: Vector2, text: String, pixels: int, color: Color) -> void:
	var font := ThemeDB.fallback_font
	var size := maxi(9, roundi(pixels * _scale))
	var lines := text.split("\n")
	var y := (font.get_ascent(size) - font.get_descent(size) - (lines.size() - 1) * (size + 2)) * 0.5
	for line in lines:
		var width := font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		canvas.draw_string(font, (at + Vector2(-width * 0.5, y)).round(), line, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
		y += size + 2
