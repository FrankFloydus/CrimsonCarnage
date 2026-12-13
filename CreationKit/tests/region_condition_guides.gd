extends SceneTree

const BOX := Rect2(-8,-8,16,16)
var heights := PackedFloat32Array([0,8,0,8])
const POINT := Vector2(0,0)
const GRADE := 26.565051177078
const NOISE_AT_ZERO := 0.7353157997131348 # fmix32(0x4b5a959e) high 24 bits / 2^24
var errors := 0


func _initialize() -> void:
	var checks := {
		"GetSlope":[GRADE,60.0,{}],
		"GetTerrainHeight":[4.0,16.0,{}],
		"GetDistanceToRegionCorner":[5.0,10.0,{"corner":[-3,-4]}],
		"GetDistanceToRegionBoundary":[3.0,10.0,{}],
		"GetDistanceToObject":[2.0,10.0,{"source":"source","radius":5.0}],
		"GetDistanceToParent":[3.5,10.0,{}],
		"GetLandscapeTextureWeight":[0.5,1.0,{"texture":"sand"}],
		"GetNoiseValue":[NOISE_AT_ZERO,1.0,{"scale":4.0}],
	}
	var catalog := StreamingWorld.region_condition_catalog()
	_check(catalog.size() == checks.size()+1,"Unexpected function count")
	for descriptor: Dictionary in catalog:
		var fn: String = descriptor.id
		if fn == "IsInsideRegion":
			var item := {"function":fn,"op":"==","value":true}
			var plan: Variant = _prepare(item,false).plan
			_check(plan.sample(POINT,0,0,0)==1.0 and plan.sample(Vector2(-4,0),0,0,0)==-1.0,"Membership")
			_check(not _prepare({"function":fn,"low":0,"high":1},true).ok,"Boolean influence must fail")
			item.value = false
			_check(_prepare(item,false).plan.sample(POINT,0,0,0)==-1.0,"Outside condition")
			print(fn," inside/outside, boolean influence rejected")
			continue
		var expected: float = checks[fn][0]
		var maximum: float = checks[fn][1]
		var args: Dictionary = checks[fn][2]
		for mode: String in ["inside", "centered", "outside"]:
			var width := 0.2
			var threshold := expected + (0.1 if mode == "inside" else (-0.1 if mode == "outside" else 0.0))
			var soft := {"function":fn,"args":args,"op":"<=","value":threshold,"falloff":width,"falloff_mode":mode}
			var compiled := _prepare(soft, false)
			_check(compiled.ok, fn+" "+mode+" compile")
			if not compiled.ok:
				continue
			var plan: Variant = compiled.plan
			var guide: Dictionary = plan.visual_guide(0, heights, Vector2i(2,2))
			var preview: PackedVector2Array = plan.preview_batch([POINT],[4.0],[GRADE],[3.5],0)
			_check(absf(plan.sample(POINT,4.0,GRADE,3.5)-0.5)<0.0001, fn+" "+mode+" sample")
			_check(preview[0].distance_to(Vector2(0.5,0.5))<0.0001, fn+" "+mode+" preview")
			_check(guide.get("falloff") == width and guide.get("falloff_mode") == mode, fn+" "+mode+" guide")
		for op: String in ["<=",">=","between","<",">","==","!="]:
			for offset in [-0.1,0.0,0.1]:
				# Use the same slope precision as the packed preview input for exact comparisons.
				var slope := PackedFloat32Array([GRADE])[0]
				var threshold: float = (slope if fn == "GetSlope" else expected) + offset
				var condition := {"function":fn,"op":op,"args":args,"value":threshold,"high":threshold}
				var passes: bool = op in ["<=",">=","between","=="]
				if offset < 0:
					passes = op in [">",">=","!="]
				elif offset > 0:
					passes = op in ["<","<=","!="]
				for inverted in [false,true]:
					condition["not"] = inverted
					var plan: Variant = _prepare(condition,false).plan
					var accepted: bool = passes != inverted
					var label := "%s %s threshold %s NOT %s" % [fn,op,threshold,inverted]
					_check(plan.sample(POINT,4.0,slope,3.5)==(1.0 if accepted else -1.0),label)
					var preview: PackedVector2Array = plan.preview_batch([POINT],[4.0],[GRADE],[3.5],0)
					_check(preview[0]==(Vector2.ONE if accepted else Vector2(-1,0)),label+" preview")
		for descending in [false,true]:
			for curve: String in ["linear","smooth"]:
				var influence := {"function":fn,"args":args,"low":0.0,"high":maximum,"descending":descending,"strength":0.7,"curve":curve}
				var plan: Variant = _prepare(influence,true).plan
				var t := expected/maximum
				if curve == "smooth":
					t = 3*t*t - 2*t*t*t
				var wanted := 0.3 + 0.7 * (1.0-t if descending else t)
				var inspected: Dictionary = plan.inspect(POINT,4.0,GRADE,3.5)
				var preview: PackedVector2Array = plan.preview_batch([POINT],[4.0],[GRADE],[3.5],0)
				var guide: Dictionary = plan.visual_guide(0,heights,Vector2i(2,2))
				_check(guide.function == fn and is_equal_approx(inspected.terms[0].raw,expected),fn+" raw")
				_check(absf(preview[0].x-wanted)<0.00001 and absf(preview[0].y-wanted)<0.00001,fn+" preview")
				_check(absf(plan.sample(POINT,4.0,GRADE,3.5)-wanted)<0.00001,fn+" generated factor")
				if guide.has("samples"):
					_check(absf(guide.samples[32*65+32]-expected)<0.00001,fn+" guide")
		print(fn," expected ",expected," · conditions and influences")
	_seams()
	print("Guide checks failures ",errors)
	quit(0 if errors == 0 else 1)


func _check(ok: bool, label: String) -> void:
	if not ok:
		printerr("FAIL ",label)
		errors += 1


func _prepare(term: Dictionary, influence: bool) -> Dictionary:
	var child := {"parent":0,"rule_id":"fixture"}
	child["influences" if influence else "conditions"] = [term]
	var row := {"id":"fixture","points":[[-3,-4],[7,-4],[7,7],[-3,7]],"objects":[{"rule_id":"source"},child]}
	var image := Image.create_from_data(2,2,false,Image.FORMAT_R8,PackedByteArray([0,255,0,255]))
	return StreamingWorld.region_condition_plan([row],0,1,true,BOX,{"sand":image},{"source":PackedVector2Array([Vector2(2,0),Vector2(-6,0)])})


func _seams() -> void:
	var curve := {"function":"GetDistanceToRegionCorner","args":{"corner":[-8,-8]},"low":1.0,"high":15.0,"descending":true}
	var rule := {"material":"sand","parent":-1,"density":100.0,"clustering":0.0,"slope_min":0,"slope_max":90,"height_min":-10,"height_max":10,"influences":[curve]}
	var row := {"id":"fixture","enabled":true,"terrain_enabled":true,"priority":1,"falloff":0,"seed":0,"points":[[-8,-8],[8,-8],[8,8],[-8,8]],"textures":[rule],"_inspect_texture":0,"_inspect_term":0}
	for interval: Array in [[1,15],[3,12],[5,11]]:
		curve.low = interval[0]
		curve.high = interval[1]
		var previous := 255
		for side in 2:
			var box := Rect2(-8+side*8,-8,8,16)
			var result := StreamingWorld.generate_region_textures([row],box,heights,Vector2i(2,2),Vector2i(65,129))
			if not result.ok:
				_check(false,str(result))
				return
			var selected: Image = result.diagnostic.selected
			for i in 65:
				var value := roundi(selected.get_pixel(i,0).r*255)
				var dist := float(side*8)+float(i)/8
				var expected := roundi(255*(1.0-clampf((dist-curve.low)/(curve.high-curve.low),0,1)))
				_check(value <= previous and absi(value-expected)<=1,"Fixed origin monotonic across seam")
				if side == 1 and i == 0:
					_check(value==previous,"Shared sample equality")
				previous = value
	print("Fixed corner · 3 intervals × 130 samples")
