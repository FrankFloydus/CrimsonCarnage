extends RefCounted

# A read-only view of the same guide payload consumed by RegionMap.
const START := Color("3af5f7")
const END := Color.WHITE
const DARK := Color("0c121ee8")
const ORANGE := Color("ffac51")
var _revision := {}
var _parts := []
var _cursor := Vector2.INF
var _target := Vector2.INF
var _next := 0
var _world_heights := {}
var _shift := Vector2.ZERO
var _camera: Camera3D
var _ground: Callable
var _canvas: Node2D
var _strokes := {}
var _corners := {}
var _terrain_boxes: Array[Rect2] = []


func pick_corner(screen: Vector2) -> Vector2:
	var picked := Vector2.INF
	var best := 12.0 * 12.0
	for pos: Vector2 in _corners:
		var distance := pos.distance_squared_to(screen)
		if distance < best:
			best = distance
			picked = _corners[pos]
	return picked


func _on_terrain(point: Vector2) -> bool:
	for box in _terrain_boxes:
		if box.has_point(point):
			return true
	return false


func tick(draft: RefCounted, camera: Camera3D, props: RefCounted, shift: Vector2, screen: Vector2, navigating: bool) -> bool:
	var changed := not is_same(_revision,draft._diagnostics) or (_revision.is_empty() and not _parts.is_empty())
	if changed:
		_revision = draft._diagnostics
		_parts.clear()
		_corners.clear()
		_terrain_boxes.clear()
		for terrain: Dictionary in draft._parts:
			_terrain_boxes.append(terrain.bounds.grow(0.001))
		_world_heights.clear()
		_cursor = Vector2.INF
		for report: Dictionary in _revision.values():
			if not report.has("guide"):
				continue
			var item: Dictionary = report.guide.duplicate()
			for key: String in ["samples","refs","outline","start_lines","end_lines"]:
				item[key] = Marshalls.base64_to_raw(item[key]).to_float32_array() if item.has(key) and not item[key].is_empty() else PackedFloat32Array()
			item.box = Rect2(report.bounds[0],report.bounds[1],report.bounds[2],report.bounds[3])
			item.points = report.points
			item.pixels = Marshalls.base64_to_raw(report.values)
			item.size = Vector2i(report.w,report.h)
			item.child = report.child
			_parts.append(item)
	if _parts.is_empty() or draft.comparing or draft._inspect.get("view","") == "result":
		return changed
	if not draft._inspect.get("pin",[]).is_empty():
		_cursor = Vector2.INF
		return changed
	if navigating:
		_cursor = Vector2.INF
		_target = Vector2.INF
		return changed
	if screen == _cursor or Time.get_ticks_msec() < _next:
		return changed
	_next = Time.get_ticks_msec()+33
	_cursor = screen
	var hit: Vector3 = props._terrain_hit(camera.project_ray_origin(screen),camera.project_ray_normal(screen),camera.far)
	_target = Vector2(hit.x,hit.z)+shift if hit.is_finite() else Vector2.INF
	return true


func _project(p: Vector2) -> Vector2:
	var pos := Vector3(p.x-_shift.x,0,p.y-_shift.y)
	if not _world_heights.has(p):
		if _world_heights.size() > 8192:
			_world_heights.clear()
		# Extend only the elevation of the nearest terrain edge. X/Z remain authored.
		var nearest := p
		var distance := INF
		for box in _terrain_boxes:
			var q := p.clamp(box.position+Vector2.ONE*0.002,box.end-Vector2.ONE*0.002)
			var d := q.distance_squared_to(p)
			if d < distance:
				distance = d
				nearest = q
				if d == 0:
					break
		_world_heights[p] = _ground.call(Vector3(nearest.x-_shift.x,0,nearest.y-_shift.y),0.0)
	pos.y = _world_heights[p] + 0.04
	return Vector2.INF if _camera.is_position_behind(pos) else _camera.unproject_position(pos)


func _stroke(a: Vector2,b: Vector2,color: Color) -> void:
	if a.is_finite() and b.is_finite():
		if not _strokes.has(color):
			_strokes[color] = PackedVector2Array()
		_strokes[color].append(a)
		_strokes[color].append(b)


func _segment(a: Vector2,b: Vector2,color: Color,steps := 1) -> void:
	var start := _project(a)
	for i in steps:
		var end := _project(a.lerp(b,float(i+1)/steps))
		if color == ORANGE and start.is_finite() and end.is_finite() and not _on_terrain(a.lerp(b,(i+0.5)/steps)):
			var count := clampi(ceili(start.distance_to(end)/10.0),1,32)
			for j in count:
				_stroke(start.lerp(end,(j+0.12)/count),start.lerp(end,(j+0.82)/count),color)
		else:
			_stroke(start,end,color)
		start = end


func _ring(center: Vector2,radius: float,color: Color) -> void:
	if radius <= 0.0:
		return
	var last := _project(center+Vector2.RIGHT*radius)
	for i in range(1,65):
		var next := _project(center+Vector2.from_angle(i*TAU/64.0)*radius)
		_stroke(last,next,color)
		last = next


func _marker(at: Vector2,active: bool,corner := false) -> void:
	var p := _project(at)
	if p.is_finite():
		if corner:
			_corners[p] = at
		_canvas.draw_circle(p,8 if active else 4,DARK)
		_canvas.draw_arc(p,7 if active else 4,0,TAU,24,START if active else (ORANGE if corner and not _on_terrain(at) else END),2,true)
		if active:
			_canvas.draw_circle(p,2,END)


func draw(canvas: Node2D,camera: Camera3D,ground: Callable,shift: Vector2,pivot: Vector2,inspect: Dictionary) -> void:
	_corners.clear()
	if _parts.is_empty() or inspect.is_empty() or inspect.view == "result":
		return
	_canvas = canvas
	_camera = camera
	_ground = ground
	_shift = shift
	var target := _target if _target.is_finite() else pivot+shift
	var pin: Array = inspect.get("pin",[])
	if not pin.is_empty():
		target = Vector2(pin[0],pin[1])
	var guide: Dictionary = _parts[0]
	var budget := 1500
	for part: Dictionary in _parts:
		if part.box.has_point(target):
			guide = part
		for key: String in ["start_lines","end_lines"]:
			var segments: PackedFloat32Array = part[key]
			for i in range(0,segments.size(),4):
				if budget <= 0:
					break
				_segment(Vector2(segments[i],segments[i+1]),Vector2(segments[i+2],segments[i+3]),START if key == "start_lines" else END)
				budget -= 1
	var fn: String = guide.function
	var refs: PackedFloat32Array = guide.refs
	var corner := fn == "GetDistanceToRegionCorner"
	if corner:
		var outline: PackedFloat32Array = guide.outline
		for i in range(0,outline.size(),4):
			var a := Vector2(outline[i],outline[i+1])
			var b := Vector2(outline[i+2],outline[i+3])
			_segment(a,b,ORANGE,clampi(ceili(a.distance_to(b)/2.0),1,96))
	var nearby := fn == "GetDistanceToObject"
	var parent := fn == "GetDistanceToParent"
	var inside := fn == "IsInsideRegion"
	var sample := target
	var source := Vector2.INF
	var best := INF
	var crossings := 0
	for i in range(0,refs.size(),4):
		var a := Vector2(refs[i],refs[i+1])
		var b := Vector2(refs[i+2],refs[i+3])
		var q := a
		if corner or nearby:
			if nearby and i < 512:
				_marker(a,false)
		else:
			if i < 2048:
				_segment(a,b,ORANGE,clampi(ceili(a.distance_to(b)/4.0),1,16))
			q = Geometry2D.get_closest_point_to_segment(target,a,b)
			if (a.y > target.y) != (b.y > target.y) and target.x < a.x+(target.y-a.y)*(b.x-a.x)/(b.y-a.y):
				crossings += 1
		var distance := q.distance_to(target)
		if distance < best:
			best = distance
			source = q
	if guide.has("origin"):
		source = Vector2(guide.origin[0],guide.origin[1])
	elif guide.get("truncated",false):
		source = Vector2.INF
	if parent:
		for part: Dictionary in _parts:
			for mark: Array in part.points:
				if mark[5] == null:
					continue
				var child := Vector2(mark[0],mark[1])
				var distance := child.distance_to(target)
				if distance < best:
					best = distance
					sample = child
					source = Vector2(mark[5],mark[6])
	if nearby:
		_ring(target,guide.arg,ORANGE)
		if best > guide.arg:
			source = Vector2.INF
	var reading := "No matching reference"
	if source.is_finite():
		if corner or parent or nearby:
			_ring(source,guide.low,START)
			if guide.low != guide.high:
				_ring(source,guide.high,END)
		_segment(source,sample,END,16)
		reading = "%.2f m   ·   X %.2f   Z %.2f" % [source.distance_to(sample),source.x,source.y]
		if inside:
			reading = "Inside" if crossings%2 else "Outside"
	elif guide.get("truncated",false):
		reading = "Sampled references · pin on map for exact value"
	elif not guide.samples.is_empty():
		reading = "Outside sampled area"
		if guide.box.has_point(target):
			var uv: Vector2 = (target-guide.box.position)/guide.box.size
			var xy := Vector2i((uv*(guide.side-1)).round())
			var raw: float = guide.samples[xy.x+xy.y*guide.side]
			reading = "≈ %.2f%s" % [raw*(100 if guide.unit == "%" else 1),guide.unit]
			if fn == "GetNoiseValue":
				_segment(target,target+Vector2.RIGHT*guide.arg,START,12)
	for color: Color in _strokes:
		canvas.draw_multiline(_strokes[color],DARK,3.8,true)
		canvas.draw_multiline(_strokes[color],color,1.7,true)
	_strokes.clear()
	if corner:
		for i in range(0,refs.size(),4):
			_marker(Vector2(refs[i],refs[i+1]),false,true)
	if source.is_finite():
		_marker(source,true,corner)
		if corner and not _on_terrain(source):
			reading = "Off terrain · " + reading
	if guide.box.has_point(target) and not guide.child:
		var uv: Vector2 = (target-guide.box.position)/guide.box.size
		var cell := Vector2i(uv*Vector2(guide.size)).min(guide.size-Vector2i.ONE)
		var weight: float = guide.pixels[cell.x+cell.y*guide.size.x]/255.0
		var binary: bool = inspect.view == "selected" and guide.op != "influence" and guide.get("falloff", 0.0) == 0.0
		reading += "   ·   "+(("Pass" if weight >= 0.5 else "Fail") if binary else ("%d%%" % roundi(100.0*weight)))
	var pointer := _project(sample)
	if pointer.is_finite() and not corner:
		canvas.draw_circle(pointer,4,DARK)
		canvas.draw_arc(pointer,3,0,TAU,16,END,1.5,true)
	var font := ThemeDB.fallback_font
	var width := minf(398,camera.get_viewport().get_visible_rect().size.x-32)
	var legend := "Combined weight" if inspect.view == "combined" else ("Influence" if guide.op == "influence" else "Condition")
	var title: String = ("Region outline corner" if corner else fn)+"  "+guide.reference
	canvas.draw_rect(Rect2(14,14,width,132 if corner else 108),DARK)
	if corner:
		canvas.draw_line(Vector2(25,126),Vector2(50,126),ORANGE,3)
		canvas.draw_string(font,Vector2(59,131),"Dashed outside terrain  ·  Shift-click a corner",HORIZONTAL_ALIGNMENT_LEFT,width-50,13,END)
	canvas.draw_string(font,Vector2(25,35),title,HORIZONTAL_ALIGNMENT_LEFT,width-22,14,END)
	var caption: String = guide.caption
	if caption.contains("End "):
		var first := caption.get_slice("End ",0)
		var split := font.get_string_size(first,HORIZONTAL_ALIGNMENT_LEFT,-1,14).x
		canvas.draw_string(font,Vector2(25,57),first,HORIZONTAL_ALIGNMENT_LEFT,width-22,14,START)
		canvas.draw_string(font,Vector2(25+split,57),"End "+caption.get_slice("End ",1),HORIZONTAL_ALIGNMENT_LEFT,width-22-split,14,END)
	else:
		canvas.draw_string(font,Vector2(25,57),caption,HORIZONTAL_ALIGNMENT_LEFT,width-22,14,START)
	canvas.draw_string(font,Vector2(25,79),reading,HORIZONTAL_ALIGNMENT_LEFT,width-22,14,END)
	var binary := legend == "Condition"
	canvas.draw_string(font,Vector2(25,104),legend,HORIZONTAL_ALIGNMENT_LEFT,134,13,END)
	for i in 36:
		canvas.draw_rect(Rect2(204+i*3,94,3,10),Color("451f91").lerp(Color("ffd41f"),i/35.0))
	canvas.draw_string(font,Vector2(166,105),"Fail" if binary else "0%",HORIZONTAL_ALIGNMENT_LEFT,36,13,END)
	canvas.draw_string(font,Vector2(320,105),"Pass" if binary else "100%",HORIZONTAL_ALIGNMENT_LEFT,55,13,END)
