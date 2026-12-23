extends SceneTree
## Separate-process runner for stale generated-script scenarios.
## Usage: godot --headless --path <project> -s <this file> -- <scene> <node_path> [frames]

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		print("FLOWBLOCKS_SEP_ERROR:" + JSON.stringify({"error": "missing_args"}))
		quit(2)
		return
	var scene_path := args[0]
	var node_path := args[1]
	var frames := 3
	if args.size() > 2:
		frames = int(args[2])
	var resource = ResourceLoader.load(scene_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if not (resource is PackedScene):
		print("FLOWBLOCKS_SEP_ERROR:" + JSON.stringify({"error": "scene_load_failed", "path": scene_path}))
		quit(3)
		return
	var scene: Node = resource.instantiate()
	root.add_child(scene)
	for _i in range(max(frames, 1)):
		await process_frame
	var target: Node = scene.get_node_or_null(node_path)
	if target == null:
		print("FLOWBLOCKS_SEP_ERROR:" + JSON.stringify({"error": "target_missing", "path": node_path}))
		quit(4)
		return
	var log_value = target.get("log")
	print("FLOWBLOCKS_SEP_RESULT:" + JSON.stringify({"log": log_value}))
	scene.queue_free()
	await process_frame
	quit(0)
