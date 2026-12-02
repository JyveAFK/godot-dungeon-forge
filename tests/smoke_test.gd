extends SceneTree
## Smoke test: loads the main scene, forges every theme with animation, toggles
## every overlay/object layer and hotkey, and runs frames through the build reveal.
## Run: godot --headless -s res://tests/smoke_test.gd   (watch for SCRIPT ERROR lines)


func _init() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames(5)
	for key in ["auto", "ancient", "molten", "frost", "grim", "verdant"]:
		main.theme_sel = key
		for rooms in [12, 80]:
			main.panel.rooms.set_value_no_signal(rooms)
			main.forge(true)
			await _frames(30)
			main._on_key(KEY_G)
			main._on_key(KEY_H)
			await _frames(3)
			main._on_key(KEY_SPACE)
			main._on_key(KEY_G)
			main._on_key(KEY_H)
			main._on_key(KEY_P)
			main._on_key(KEY_P)
			for cat in ["props", "torches", "particles", "liquids", "lights"]:
				main.view.obj_vis[cat] = false
			main.view.apply_object_vis()
			for cat in ["props", "torches", "particles", "liquids", "lights"]:
				main.view.obj_vis[cat] = true
			main.view.apply_object_vis()
			await _frames(3)
			print("forged %-8s rooms=%d  %s  lights=%d" % [key, rooms, main.panel.name_label.text, main.view.lights.size()])
	main._on_key(KEY_T)
	main._on_key(KEY_R)
	await _frames(10)
	print("SMOKE DONE")
	quit()
