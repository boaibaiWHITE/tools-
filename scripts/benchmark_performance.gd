extends SceneTree
## v2 性能基准脚本（只读测量，不修改工程）：在无头或真实窗口下加载主场景，量化四件事——
## 1) 拖动热路径：连续投递 N 次鼠标位移事件的耗时，以及拖动期间取景采样点、取景距离与取景重建计数是否保持锁定；
## 2) 松手平滑过渡：记录松手帧相机位移、过渡帧数/耗时、每帧相机位移与取景重建计数，证明无单帧瞬跳且过渡逐帧不重算取景；
## 3) 静止状态帧时间与 FPS（真实窗口下反映 GPU 与垂直同步表现，无头模式下反映纯 CPU 每帧开销）；
## 4) 转台状态帧时间：验证转台逐帧只改角度后与静止帧时间基本一致、取景重建计数不随帧增加。
## 用法（在工程目录下执行）：
##   无头 CPU 基准：godot --headless --path . --script res://scripts/benchmark_performance.gd
##   真实窗口默认垂直同步：godot --path . --script res://scripts/benchmark_performance.gd
##   真实窗口原始帧耗时：godot --path . --script res://scripts/benchmark_performance.gd -- --uncapped
## 可选参数：--events=<拖动事件数，默认 400>、--frames=<每种状态测量帧数，默认窗口 180 / 无头 120>、--warmup=<预热帧数，默认 12>；
## --uncapped 关闭垂直同步以测原始帧耗时（仅真实窗口有效）。脚本只打印中文结果并以退出码 0 结束，不写文件、不重建地形。

## 测量使用的窗口分辨率：与工程默认窗口一致，保证与用户实际观感可比。
const DESIGN_WINDOW_SIZE := Vector2i(1600, 900)
## 默认投递的拖动位移事件数量：足够覆盖一次大幅拖动，又不会让基准脚本本身耗时过长。
const DEFAULT_DRAG_EVENTS: int = 400
## 真实窗口下每种状态（静止/转台）默认测量的帧数：180 帧约 3 秒，足以暴露掉帧。
const DEFAULT_WINDOW_FRAMES: int = 180
## 无头模式下每种状态默认测量的帧数：无头不渲染，120 帧足以观察 CPU 帧开销。
const DEFAULT_HEADLESS_FRAMES: int = 120
## 加载主场景后的预热帧数：等待自动取景、界面布局与渲染管线稳定后再开始计时。
const DEFAULT_WARMUP_FRAMES: int = 12
## 每次 motion 事件投递的相对位移（像素）：与自检脚本的拖动方向一致，累积后产生可观察的 yaw/pitch 变化。
const DRAG_STEP := Vector2(2.0, -1.0)
## 单帧超过该毫秒数记为一次“明显慢帧”（约等于 60 FPS 预算 16.7 ms 的 1.2 倍）。
const SLOW_FRAME_MS: float = 20.0
## 单帧超过该毫秒数记为一次“严重慢帧”（接近掉两帧）。
const SEVERE_FRAME_MS: float = 25.0


func _initialize() -> void:
	# 场景树主循环初始化阶段不能安全等待帧信号，因此把测量流程推迟到下一帧执行。
	_run.call_deferred()


func _run() -> void:
	var headless: bool = DisplayServer.get_name() == "headless"
	var options: Dictionary = _parse_options(OS.get_cmdline_user_args())
	var drag_events: int = clampi(int(options.get("events", DEFAULT_DRAG_EVENTS)), 1, 20000)
	var default_frames: int = DEFAULT_HEADLESS_FRAMES if headless else DEFAULT_WINDOW_FRAMES
	var frames: int = clampi(int(options.get("frames", default_frames)), 10, 20000)
	var warmup_frames: int = clampi(int(options.get("warmup", DEFAULT_WARMUP_FRAMES)), 0, 600)
	var uncapped: bool = options.has("uncapped") and not headless
	if uncapped:
		# 关闭垂直同步与帧率上限，测出当前硬件与渲染设置下的原始帧耗时；仅用于测量，不改变工程配置。
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
	root.size = DESIGN_WINDOW_SIZE
	await process_frame
	var packed_scene := load("res://scenes/main.tscn") as PackedScene
	if packed_scene == null:
		printerr("[基准] 无法加载主场景 res://scenes/main.tscn。")
		quit(1)
		return
	var main_node: Node = packed_scene.instantiate()
	root.add_child(main_node)
	## 主相机引用：松手过渡与拖动阶段用它逐帧读取相机世界位置，计算单帧位移。
	var camera: Camera3D = main_node.get_node("Camera3D") as Camera3D
	for _warmup_index in warmup_frames:
		await process_frame
	var display_label: String = "无头（纯 CPU）" if headless else "真实窗口/" + DisplayServer.get_name() + ("/无垂直同步" if uncapped else "/默认垂直同步")
	print("=== 性能基准：%s，视口 %d×%d，预热 %d 帧 ===" % [display_label, root.size.x, root.size.y, warmup_frames])
	print("初始状态：framing_rebuild_count=%d，terrain.generation_count=%d" % [int(main_node.get("framing_rebuild_count")), int(main_node.get_node("Terrain").get("generation_count"))])

	# 一、拖动热路径：按下左键后连续投递 drag_events 次 motion，计时只包含事件派发与 _unhandled_input 的累积工作，不含后面的应用帧。
	var state_before: Dictionary = main_node.get_view_state()
	_send_mouse_button(MOUSE_BUTTON_LEFT, true, Vector2(700.0, 450.0))
	var start_usec: int = Time.get_ticks_usec()
	for drag_event_index in drag_events:
		_send_mouse_motion(Vector2(700.0 + float(drag_event_index % 60), 450.0 + float(drag_event_index % 20)), DRAG_STEP)
	var posted_usec: int = Time.get_ticks_usec()
	await process_frame
	var state_during: Dictionary = main_node.get_view_state()
	var camera_before_release: Vector3 = camera.global_position
	_send_mouse_button(MOUSE_BUTTON_LEFT, false, Vector2(760.0, 470.0))
	await process_frame
	var state_after: Dictionary = main_node.get_view_state()
	var release_frame_move_m: float = camera_before_release.distance_to(camera.global_position)
	var posted_ms: float = float(posted_usec - start_usec) / 1000.0
	var locked_ok: bool = int(state_during["framing_rebuild_count"]) == int(state_before["framing_rebuild_count"]) and (state_during["target"] as Vector3).is_equal_approx(state_before["target"] as Vector3) and is_equal_approx(float(state_during["fit_distance"]), float(state_before["fit_distance"]))
	print("拖动热路径：投递 %d 次 motion 事件耗时 %.3f ms（单事件 %.2f µs）；取景重建计数 %d → 拖动中 %d → 松手开始过渡 %d（仅 +1）；枢轴与取景距离锁定=%s；yaw %.2f° → %.2f°、pitch=%.2f°" % [drag_events, posted_ms, posted_ms * 1000.0 / float(drag_events), int(state_before["framing_rebuild_count"]), int(state_during["framing_rebuild_count"]), int(state_after["framing_rebuild_count"]), str(locked_ok), float(state_before["yaw_deg"]), float(state_during["yaw_deg"]), float(state_during["pitch_deg"])])

	# 二、松手平滑过渡：松手帧只开始过渡；随后逐帧等待直到 settling=false，记录每帧相机位移、过渡耗时与取景重建计数是否增加。
	var settle_frames: int = 0
	var settle_max_step_m: float = 0.0
	var settle_path_length_m: float = 0.0
	var settle_count_violations: int = 0
	var settle_last_camera: Vector3 = camera.global_position
	var settle_start_usec: int = Time.get_ticks_usec()
	while bool(main_node.get_view_state()["settling"]) and settle_frames < 600:
		await process_frame
		settle_frames += 1
		var settle_frame_state: Dictionary = main_node.get_view_state()
		var settle_camera: Vector3 = camera.global_position
		var settle_step: float = settle_last_camera.distance_to(settle_camera)
		settle_last_camera = settle_camera
		settle_max_step_m = maxf(settle_max_step_m, settle_step)
		settle_path_length_m += settle_step
		if int(settle_frame_state["framing_rebuild_count"]) != int(state_after["framing_rebuild_count"]):
			settle_count_violations += 1
	var settle_wall_ms: float = float(Time.get_ticks_usec() - settle_start_usec) / 1000.0
	var state_settled: Dictionary = main_node.get_view_state()
	var settle_total_move_m: float = camera_before_release.distance_to(camera.global_position)
	var settle_target_move_m: float = (state_after["target"] as Vector3).distance_to(state_settled["target"] as Vector3)
	print("松手平滑过渡：松手帧相机位移 %.5f m（settling=%s）；过渡 %d 帧 / %.1f ms；注视点移动 %.3f m、自动取景距离 %.3f → %.3f；相机总位移 %.3f m、路径累计 %.3f m、单帧最大位移 %.3f m（占总位移 %.1f%%）；过渡期间取景重建计数保持 %d（逐帧违规 %d）；结束后 settling=%s" % [release_frame_move_m, str(bool(state_after["settling"])), settle_frames, settle_wall_ms, settle_target_move_m, float(state_after["fit_distance"]), float(state_settled["fit_distance"]), settle_total_move_m, settle_path_length_m, settle_max_step_m, settle_max_step_m / maxf(settle_total_move_m, 0.0001) * 100.0, int(state_after["framing_rebuild_count"]), settle_count_violations, str(bool(state_settled["settling"]))])

	# 三、静止帧时间：先按 R 回到默认视角（重置会取消任何残留过渡），再连续等待 frames 帧，逐帧记录间隔；计时包含主场景 _process 与渲染耗时。
	_send_key(KEY_R)
	await process_frame
	await process_frame
	var idle_metrics: Dictionary = await _measure_frames(frames)
	print(_format_metrics("静止状态（%d 帧）" % frames, idle_metrics))

	# 四、转台帧时间：按空格开启转台（此时做一次整圈安全取景），再测 frames 帧；逐帧 _process 只改 yaw 并重放锁定相机。
	var turntable_count_before: int = int(main_node.get("framing_rebuild_count"))
	_send_key(KEY_SPACE)
	await process_frame
	var turntable_state: Dictionary = main_node.get_view_state()
	var turntable_metrics: Dictionary = await _measure_frames(frames)
	var turntable_count_after: int = int(main_node.get("framing_rebuild_count"))
	var turntable_state_end: Dictionary = main_node.call("get_view_state")
	print(_format_metrics("转台状态（%d 帧）" % frames, turntable_metrics))
	print("转台状态：取景重建计数 %d → 开启后 %d → 测量结束 %d（逐帧增量为 %d）；yaw=%.2f°、pitch=%.2f°" % [turntable_count_before, int(turntable_state["framing_rebuild_count"]), turntable_count_after, turntable_count_after - int(turntable_state["framing_rebuild_count"]), float(turntable_state_end["yaw_deg"]), float(turntable_state_end["pitch_deg"])])
	_send_key(KEY_SPACE)
	await process_frame
	quit(0)


## 连续等待指定帧数并逐帧统计帧间隔（毫秒）：返回平均帧时间、折合 FPS、最大帧时间以及超过 20ms/25ms 阈值的帧数。
func _measure_frames(frames: int) -> Dictionary:
	var total_ms: float = 0.0
	var max_ms: float = 0.0
	var slow_frames: int = 0
	var severe_frames: int = 0
	var last_usec: int = Time.get_ticks_usec()
	for _frame_index in frames:
		await process_frame
		var now_usec: int = Time.get_ticks_usec()
		var interval_ms: float = float(now_usec - last_usec) / 1000.0
		last_usec = now_usec
		total_ms += interval_ms
		max_ms = maxf(max_ms, interval_ms)
		if interval_ms > SLOW_FRAME_MS:
			slow_frames += 1
		if interval_ms > SEVERE_FRAME_MS:
			severe_frames += 1
	var average_ms: float = total_ms / float(frames)
	return {"avg_ms": average_ms, "fps": 1000.0 / maxf(average_ms, 0.0001), "max_ms": max_ms, "slow_frames": slow_frames, "severe_frames": severe_frames}


## 把帧统计格式化成一行中文结果：包含平均帧时间、FPS、最大帧时间与两类慢帧数量，方便与基线或优化后直接对比。
func _format_metrics(label: String, metrics: Dictionary) -> String:
	return "%s：平均 %.3f ms（%.1f FPS），最大 %.3f ms，>20ms 帧 %d，>25ms 帧 %d" % [label, float(metrics["avg_ms"]), float(metrics["fps"]), float(metrics["max_ms"]), int(metrics["slow_frames"]), int(metrics["severe_frames"])]


## 解析 --键=值 与 --键 两种命令行参数；未知参数直接忽略，便于与 Godot 自身参数并存而不互相干扰。
func _parse_options(arguments: PackedStringArray) -> Dictionary:
	var parsed: Dictionary = {}
	for argument in arguments:
		if not argument.begins_with("--"):
			continue
		var body: String = argument.substr(2)
		var separator: int = body.find("=")
		if separator >= 0:
			parsed[body.substr(0, separator)] = body.substr(separator + 1)
		else:
			parsed[body] = true
	return parsed


## 向根窗口投递一次鼠标按键事件：与真实输入走同一条 _unhandled_input 路径，用于基准中模拟按下/松开左键。
func _send_mouse_button(button_index: int, pressed: bool, position: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button_index
	event.pressed = pressed
	event.position = position
	if button_index == MOUSE_BUTTON_LEFT:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	root.push_input(event)


## 投递一次按住左键的鼠标移动事件：只改变相对位移累积量，不在事件回调内重算取景，是拖动热路径测时的核心负载。
func _send_mouse_motion(position: Vector2, relative: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = position
	event.relative = relative
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event)


## 投递一次非重复的键盘按下事件：用于 R 键重置视角与空格键开关转台。
func _send_key(keycode: int) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	root.push_input(event)
