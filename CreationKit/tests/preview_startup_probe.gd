extends "../bridge/region_preview.gd"


func _run() -> void:
	print("STARTUP init ", Time.get_ticks_msec())
	super()
	if not is_instance_valid(_cell_world):
		quit(2)
		return
	print("STARTUP ready ", Time.get_ticks_msec())
	for frame in 120:
		await RenderingServer.frame_post_draw
		var diagnostics := _cell_world.get_diagnostics()
		print("STARTUP frame ", frame, " ms ", Time.get_ticks_msec(), " loaded ", diagnostics.active_cells,
				" desired ", diagnostics.desired_cells, " draw ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW))
		if diagnostics.active_cells > 0 and diagnostics.active_cells == diagnostics.desired_cells:
			quit()
			return
	push_error("Preview cells did not finish loading")
	quit(1)
