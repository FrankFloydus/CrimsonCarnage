extends SceneTree
const Objects = preload("res://CreationKit/bridge/region_object_generation.gd")
const Draft = preload("res://CreationKit/bridge/region_draft_preview.gd")

func _initialize():
	var extension := Objects.stamp_reach({"objects_enabled":true,"objects":[{"ground":"grass","ground_radius":10,
			"ground_radius_variance":50,"ground_edge_noise":100,"ground_offset_variance":50}]})
	var active := [{"complete":true,"rules":{"id":"a"},"boxes":[Rect2(0,0,10,10).grow(extension)]},
			{"complete":true,"rules":{"id":"b"},"boxes":[Rect2(100,0,10,10)]}]
	if extension != 30.0 or Draft._rows_for(active,Rect2(39,0,5,5)).size() != 2 or not Draft._rows_for(active,Rect2(41,0,5,5)).is_empty():
		push_error("Incorrect partition selection or stamp envelope")
		quit(1)
		return
	print("Partition culling and maximum displaced stamp PASS")
	var baseline := 0
	for mixed in [false,true]:
		var rules := [{"asset":"palm","density":30,"radius":1.55},{"asset":"scrub","parent":0,"density":43.3,"radius":0.37,"parent_radius":6.64,"clustering":78.9}]
		if mixed:
			rules.append({"asset":"rock","density":1,"radius":64})
		var rows := [{"id":"Desert","objects_enabled":true,"objects":rules,"points":[[-64,-64],[64,-64],[64,64],[-64,64]]}]
		var start := Time.get_ticks_usec()
		var result := Objects.generate(rows,Rect2(-64,-64,128,128),{"heights":PackedFloat32Array([0,0,0,0]),"size":Vector2i(2,2)},{"paths":[],"weights":[]},Vector2i(2,2))
		if not result.ok or result.batches.scrub.size() != 8679 or (mixed and baseline != hash(result.batches)):
			push_error("Spacing regression")
			quit(1)
			return
		baseline = hash(result.batches)
		print(mixed," ",Time.get_ticks_usec()-start," us ",result.get("error","ok")," ",result.get("batches",{}).get("scrub",[]).size()," ",hash(result.get("batches",{})), " ",result.get("stats",[]))
	var hashes := []
	for limit in [15,35,15]:
		var rule := {"asset":"shrub","radius":0.6,"density":65,"slope_max":limit}
		var rows := [{"id":"slope","objects_enabled":true,"objects":[rule],"_inspect_object":0,
			"points":[[0,0],[32,0],[32,32],[0,32]]}]
		var result := Objects.generate(rows,Rect2(0,0,32,32),{"heights":PackedFloat32Array([0,16,0,16]),"size":Vector2i(2,2)},{"paths":[],"weights":[]},Vector2i(2,2))
		var d: Dictionary = result.diagnostic
		if not result.ok or result.batches.is_empty() != (limit == 15) or d.selected.get_pixel(10,10).r != float(limit == 35) or d.points.is_empty():
			push_error("Ramp preview mismatch")
			quit(1)
			return
		hashes.append(hash([result.batches,d.selected.get_data(),d.combined.get_data(),d.result.get_data()]))
	if hashes[0] != hashes[2] or hashes[0] == hashes[1]:
		quit(1)
		return
	print("Ramp PASS ",hashes)
	quit(0 if _limits() and _distribution() and _seam() else 1)

func _limits() -> bool:
	for count in [1,2,3]:
		var scatter := Objects.Scatter.new()
		scatter.cost = {"path":"dense","parents":0,"eligible":0,"attempts":0,"spacing":0,"overlaps":0,"geometry":0,"instances":0}
		scatter.candidates = 2
		if scatter._budget(count) != (count <= 2):
			return false
		scatter.error = ""
		scatter.checks = 2
		var items := []
		for i in count:
			var item := Objects.Anchor.new()
			item.point = Vector2(i + 10,0)
			item.radius = 0.1
			items.append(item)
		if scatter._blocked(items,Vector2.ZERO,0.1,null) != (count > 2):
			return false
		scatter.error = ""
		scatter.checks = 1
		items[0].point = Vector2.ZERO
		if not scatter._blocked(items,Vector2.ZERO,0.1,null) or scatter.checks != 0 or scatter.cost.overlaps != 1:
			return false
		scatter.error = ""
		scatter.checks = 2
		var region := Objects.Region.new()
		for i in count:
			scatter._coverage(region,Vector2.ZERO)
		if scatter.error.is_empty() != (count <= 2):
			return false
		scatter.error = ""
		scatter.checks = 100
		scatter.instance_limit = 2
		var rule := {"asset":"a","radius":0.1}
		var rows := [{"id":"test","objects_enabled":true,"objects":[rule],"points":[[0,0],[10,0],[10,10],[0,10]]}]
		var field := {"heights":PackedFloat32Array([0,0,0,0]),"size":Vector2i(2,2)}
		if not scatter.prepare(rows,Rect2(0,0,10,10),field,{"paths":[],"weights":[]},Vector2i(2,2)).is_empty():
			return false
		for i in count:
			scatter._sample(scatter.regions[0],rule,scatter._anchor(rule,Vector2(1+i,1),i),[],true)
		if scatter.error.is_empty() != (count <= 2):
			return false
	print("Counters below, at and above budget and first-neighbour stop PASS")
	return true


func _distribution() -> bool:
	var field := {"heights":PackedFloat32Array([0,0,0,0]),"size":Vector2i(2,2)}
	var patches := 0
	var uniform := 0
	for seed in [11,23,59]:
		var rule := {"asset":"a","rule_id":"plant","radius":0.45,"density":100.0,"distribution":{"mode":"patches","scale":18,"strength":1,"irregularity":0.65}}
		var rows := [{"id":"field","seed":seed,"objects_enabled":true,"objects":[rule],"points":[[0,0],[64,0],[64,64],[0,64]]}]
		var counts := []
		for mode in ["patches","uniform"]:
			rule.distribution.mode = mode
			var result := Objects.generate(rows,Rect2(0,0,64,64),field,{"paths":[],"weights":[]},Vector2i(2,2))
			if not result.ok:
				return false
			var points: Array = result.batches.a
			var bins := {}
			if mode == "uniform":
				# A stable random subset avoids measuring a row-major crop.
				points.sort_custom(func(a: Transform3D,b: Transform3D) -> bool: return hash(a.origin) < hash(b.origin))
				points.resize(counts[0])
			for t: Transform3D in points:
				bins[Vector2i(t.origin.x/4,t.origin.z/4)] = true
			counts.append(points.size())
			if mode == "patches":
				patches += 256 - bins.size()
			else:
				uniform += 256 - bins.size()
		print("Seed ",seed," paired counts ",counts)
	print("Empty 4m squares patches vs uniform: ",patches," vs ",uniform," / 768")
	return patches > uniform


func _seam() -> bool:
	var rules := [{"asset":"root","rule_id":"tree","density":100,"radius":2.0,"ground":"gravel","ground_radius":5.0},
		{"asset":"child","parent":0,"density":100,"radius":0.35,"parent_radius":5.0,
		"conditions":[{"function":"GetDistanceToObject","args":{"radius":6.0,"source":"tree"},"op":"<=","value":5.0}]}]
	var rows := [{"id":"seam","objects_enabled":true,"objects":rules,"points":[[-16,0],[16,0],[16,16],[-16,16]]}]
	var jobs := []
	for x in [-16,0]:
		jobs.append({"rows":rows,"part":{"bounds":Rect2(x,0,16,16)},"resolution":Vector2i(65,65),
				"field":{"heights":PackedFloat32Array([0,0,0,0]),"size":Vector2i(2,2)},"result":{"paths":[],"weights":[]}})
	var response := Objects.generate_joint(jobs)
	if not response.ok:
		printerr(response)
		return false
	var shared := 0
	for z in 65:
		var left: int = jobs[0].result.weights[0].get_pixel(64,z).r8
		if left != jobs[1].result.weights[0].get_pixel(0,z).r8:
			printerr("Seam mismatch ",z," ",left," ",jobs[1].result.weights[0].get_pixel(0,z).r8)
			return false
		if left > 0:
			shared += 1
	var all_children := []
	for job: Dictionary in jobs:
		for pose: Transform3D in job.placed.batches.child:
			all_children.append(Vector2(pose.origin.x,pose.origin.z))
	for i in all_children.size():
		for j in i:
			if all_children[i].distance_to(all_children[j]) < 0.7 * 0.85 - 0.0001:
				printerr("Overlap ",all_children[i]," ",all_children[j])
				return false
	print("Cross-seam coverage ",shared," texels, ",all_children.size()," children")
	return shared > 0
