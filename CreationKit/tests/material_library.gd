extends SceneTree

const Models := preload("../bridge/published_models.gd")
const Slots := preload("../bridge/model_material_slots.gd")
const Store := preload("../bridge/material_store.gd")
const Catalog := preload("../bridge/art_catalog.gd")


func _initialize() -> void:
	var reader := Slots.new(Callable())
	var editor := Store.new(Callable(), Callable())
	var library := {}
	for entry in Catalog.collect_entries():
		if entry.kind == "material":
			library[entry.path] = true
	var seen := {}
	var surfaces := 0
	var models := Models.collect()
	for entry in models:
		var result := reader.read(entry.path)
		if not result.ok:
			push_error("%s: %s" % [entry.path, result.error])
			quit(1)
			return
		for slot in result.slots:
			surfaces += 1
			var path: String = slot.material_path
			if seen.has(path):
				continue
			if not library.has(path) or not editor.read(path).ok:
				push_error("%s / %s has no editable external material: %s" % [entry.path, slot.node, path])
				quit(1)
				return
			seen[path] = true
	print("Material library PASS: %d models, %d surfaces, %d external materials" % [models.size(), surfaces, seen.size()])
	quit()
