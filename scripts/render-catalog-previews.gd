extends SceneTree

const CATALOG := preload("res://scripts/game/cosmetic_catalog.gd")
const OUTFITS := preload("res://scripts/game/builtin_outfits.gd")
const SETS := preload("res://scripts/game/wardrobe_sets.gd")
const WEAPONS := preload("res://scripts/game/weapon_cosmetics.gd")
const PROFILE_SOURCE := "res://data/profile_cosmetics.json"


class Studio extends "res://scripts/ui/wardrobe_previews.gd":
	const ITEMS := preload("res://scripts/game/item_catalog.gd")
	const FACTORY := preload("res://scripts/game/model_factory.gd")

	var frame: Image

	func request() -> void:
		pass

	func render(id: String, row: Dictionary) -> Image:
		frame = null
		_rows[id] = {"slot": row.slot, "visual_id": row.visual_id, "static_preview": true}
		_prepare_capture(id)
		var deadline := Time.get_ticks_msec() + 5000
		while not _pending_id.is_empty() and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
			RenderingServer.force_draw(false)
		if not _pending_id.is_empty():
			_release_stage()
		_rows.clear()
		_keys.clear()
		_failed.clear()
		return frame

	func _create_stage(animate := false) -> void:
		super._create_stage(animate)
		_stage.size = Vector2i(240, 180)
		_stage.transparent_bg = true
		var world := _stage.get_child(0) as WorldEnvironment
		world.environment.background_mode = Environment.BG_CLEAR_COLOR

	func _prepare_weapon_capture(id: String, row: Dictionary, visual_id: String) -> void:
		if not WEAPON_COSMETICS.is_retired_finish(visual_id):
			super._prepare_weapon_capture(id, row, visual_id)
			return
		if not is_instance_valid(_stage):
			_create_stage()
		if is_instance_valid(_robot):
			_robot.hide()
		if is_instance_valid(_weapon):
			_stage.remove_child(_weapon)
			_weapon.queue_free()
		var definition: Dictionary = ITEMS.get_item("m4a1").duplicate(true)
		definition.weapon_cosmetics = {"finish": visual_id}
		_weapon = FACTORY.build_model(definition)
		_stage.add_child(_weapon)
		var meshes := _visible_meshes(_weapon)
		if not meshes.is_empty():
			_frame_camera(meshes, "weapon")
			_begin_capture(id, row)

	func _begin_capture(id: String, row: Dictionary, animate := false) -> void:
		var visual_id: String = row.visual_id
		if row.slot == "outfits" and SETS.is_retired(visual_id):
			# The wardrobe hides retired IDs from player selection. The admin can
			# still inspect their original geometry while reviewing old records.
			OUTFITS._apply_set(_robot, visual_id)
			_robot.advance_animation(0)
			var meshes := _visible_meshes(_robot)
			if meshes.is_empty():
				return
			_frame_camera(meshes, "")
		if row.slot == "weapon_finish" and is_instance_valid(_weapon):
			WEAPON_COSMETICS.update_preview_time(_weapon)
		super._begin_capture(id, row, animate)

	func _finish_capture() -> void:
		_pending_id = ""
		if is_instance_valid(_stage):
			_stage.render_target_update_mode = SubViewport.UPDATE_DISABLED
			frame = _stage.get_texture().get_image()

	func _visible_meshes(model: Node3D) -> Array[MeshInstance3D]:
		var meshes: Array[MeshInstance3D] = []
		for node in model.find_children("*", "MeshInstance3D", true, false):
			var mesh := node as MeshInstance3D
			if mesh.is_visible_in_tree() and mesh.layers != 0 and mesh.mesh != null:
				meshes.append(mesh)
		return meshes


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MINIMIZED)
	Engine.max_fps = 120
	var arguments := OS.get_cmdline_user_args()
	if arguments.size() != 3:
		push_error("Expected catalogue snapshot path (or '-'), output directory and report path")
		quit(2)
		return
	var output := arguments[1]
	var rows := _rows(arguments[0])
	if rows.is_empty() or DirAccess.make_dir_recursive_absolute(output) != OK:
		push_error("No catalogue items could be read, or the output directory is unavailable")
		quit(2)
		return
	var studio := Studio.new()
	root.add_child(studio)
	var results: Array[Dictionary] = []
	var missing: Array[Dictionary] = []
	var id_pattern := RegEx.create_from_string("^[a-z0-9][a-z0-9_-]{0,95}$")
	for raw in rows:
		var id := str(raw.get("id", ""))
		var slot := str(raw.get("slot", ""))
		var visual_id := str(raw.get("nativeId", raw.get("native_id", id)))
		if visual_id.is_empty():
			visual_id = id
		if not id_pattern.search(id):
			missing.append({"id": id, "slot": slot, "reason": "invalid_id"})
			continue
		var image: Image = null
		if slot in ["profile_icon", "profile_banner"]:
			image = _profile_image(id, visual_id, slot)
		elif slot in CATALOG.WEAPON_SLOTS or slot == "outfits" or not CATALOG.CLOTHING.definition(visual_id).is_empty():
			image = await studio.render(id, {"slot": slot, "visual_id": visual_id})
		if image == null or image.is_empty() or not image.get_used_rect().has_area():
			missing.append({"id": id, "slot": slot, "reason": "missing_visual"})
			continue
		var path := output.path_join(id + ".webp")
		var error := image.save_webp(path, true, 0.85)
		if error != OK:
			missing.append({"id": id, "slot": slot, "reason": error_string(error)})
			continue
		results.append({"id": id, "slot": slot, "width": image.get_width(), "height": image.get_height()})
		if results.size() % 50 == 0:
			print("Catalogue previews: ", results.size(), " / ", rows.size())
	var report := FileAccess.open(arguments[2], FileAccess.WRITE)
	if report == null:
		push_error("Could not write catalogue report")
		quit(2)
		return
	report.store_string(JSON.stringify({"generated": results, "missing": missing}, "\t"))
	report.close()
	print("Catalogue previews: ", results.size(), " generated, ", missing.size(), " missing")
	studio.queue_free()
	await process_frame
	quit(0 if missing.is_empty() else 1)


var _profiles: Dictionary = {}


func _rows(snapshot: String) -> Array:
	var profiles: Variant = JSON.parse_string(FileAccess.get_file_as_string(PROFILE_SOURCE))
	if profiles is Array:
		for profile: Dictionary in profiles:
			_profiles[profile.id] = profile
	if snapshot != "-":
		var rows: Variant = JSON.parse_string(FileAccess.get_file_as_string(snapshot))
		return rows if rows is Array else []
	var rows: Array = CATALOG.wardrobe_seed()
	for outfit in OUTFITS.catalog() + SETS.catalog():
		rows.append({"id": outfit.id, "slot": "outfits"})
	for id: String in SETS.RETIRED:
		rows.append({"id": id, "slot": "outfits"})
	for id: String in WEAPONS.COLLECTION_FINISHES.merged(WEAPONS.COLORWAY_FINISHES):
		rows.append({"id": id, "slot": "weapon_finish"})
	rows.append_array(CATALOG.weapon_rows("knife_shape"))
	rows.append_array(_profiles.values())
	return rows


func _profile_image(id: String, visual_id: String, slot: String) -> Image:
	var row: Dictionary = _profiles.get(visual_id, _profiles.get(id, {}))
	var source := str(row.get("visual", ""))
	if source.is_empty():
		# Some hidden catalogue records retain their original standalone art.
		source = "res://assets/ui/player_cosmetics/" + id + ".svg"
		if not FileAccess.file_exists(source):
			return null
	var image := Image.new()
	var error: Error
	match source.get_extension():
		"svg": error = image.load_svg_from_buffer(FileAccess.get_file_as_bytes(source))
		"webp": error = image.load_webp_from_buffer(FileAccess.get_file_as_bytes(source))
		"png": error = image.load_png_from_buffer(FileAccess.get_file_as_bytes(source))
		_: return null
	if error != OK or image.is_empty():
		return null
	var limit := Vector2(384, 192) if slot == "profile_banner" else Vector2(192, 192)
	var ratio := minf(1.0, minf(limit.x / image.get_width(), limit.y / image.get_height()))
	if ratio < 1.0:
		var size := Vector2i(Vector2(image.get_size()) * ratio)
		image.resize(maxi(1, size.x), maxi(1, size.y), Image.INTERPOLATE_LANCZOS)
	return image
