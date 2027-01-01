extends SceneTree
## 截图工具脚本：用真实窗口渲染主场景，待画面稳定后把视口保存为 PNG，并自动退出，不留下常驻窗口。
## 默认运行方式（在工程目录下执行）：godot --path . --script res://scripts/capture_screenshot.gd -- --output=screenshots/terrain_white_model.png
## 可用参数：--output=<相对工程路径>、--width=<像素>、--height=<像素>、--yaw=<度>、--pitch=<度>、--zoom=<倍率>、--show-ui。
## 默认输出 1920×1080（16:9）并隐藏整个界面（右侧控制面板 + 左下角操作提示），此时地形铺满整幅画面；
## 加 --show-ui 会显示完整面板与新版操作提示（面板把地形挤到左侧可用内容区）；--zoom=<倍率> 小于 1 可推近拍摄湖泊近景。

## 未指定 --output 时的默认输出位置，相对于工程根目录。
const DEFAULT_OUTPUT: String = "screenshots/terrain_white_model.png"
## 未指定 --width 时的默认输出宽度（像素），1920 与默认高度组成 16:9。
const DEFAULT_WIDTH: int = 1920
## 未指定 --height 时的默认输出高度（像素）。
const DEFAULT_HEIGHT: int = 1080


func _initialize() -> void:
	# 主循环初始化阶段还不能安全等待渲染帧，因此把真正的流程推迟到下一帧再启动。
	_run.call_deferred()


func _run() -> void:
	# 无头驱动不创建渲染设备，取到的视口纹理为空，因此直接给出明确提示并以失败退出。
	if DisplayServer.get_name() == "headless":
		printerr("[截图] 当前是无头显示驱动，无法取得真实渲染画面；请去掉 --headless 后重新运行本脚本。")
		quit(1)
		return
	var options: Dictionary = _parse_arguments(OS.get_cmdline_user_args())
	var output_path: String = String(options.get("output", DEFAULT_OUTPUT))
	var width: int = int(options.get("width", DEFAULT_WIDTH))
	var height: int = int(options.get("height", DEFAULT_HEIGHT))
	var scene: PackedScene = load("res://scenes/main.tscn") as PackedScene
	if scene == null:
		printerr("[截图] 无法加载主场景 res://scenes/main.tscn。")
		quit(1)
		return
	var main: Node = scene.instantiate()
	# 在加入场景树前覆盖默认视角：主脚本 _ready() 会按新的 yaw/pitch 重新计算自动取景。
	if options.has("yaw"):
		main.set("default_yaw_deg", float(options["yaw"]))
	if options.has("pitch"):
		main.set("default_pitch_deg", float(options["pitch"]))
	if options.has("zoom"):
		# 缩放倍率在 _reset_view() 中会被钳制到主脚本的 zoom_limits 范围内，避免传入极端值把相机推入地形内部。
		main.set("default_zoom_factor", float(options["zoom"]))
	root.add_child(main)
	# 把窗口改成截图分辨率；主脚本监听视口尺寸变化并自动重新取景，因此不需要手动摆相机。
	root.size = Vector2i(maxi(width, 320), maxi(height, 180))
	# set_hint_visible(false) 会隐藏整个 UI 并按整幅视口重新取景，set_hint_visible(true) 则保留面板并把地形限制在左侧内容区。
	main.call("set_hint_visible", options.has("show-ui"))
	# 前几帧用于完成着色器编译、阴影贴图生成和自动取景；帧数太少时 Forward+ 可能输出尚未完成的首帧。
	for _frame_index in 8:
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = root.get_texture().get_image()
	if image == null or image.is_empty():
		printerr("[截图] 视口没有返回有效图像，渲染可能尚未就绪。")
		quit(1)
		return
	var absolute_path: String = _resolve_output_path(output_path)
	var directory_error: Error = DirAccess.make_dir_recursive_absolute(absolute_path.get_base_dir())
	if directory_error != OK:
		printerr("[截图] 无法创建输出目录：%s（错误码 %d）" % [absolute_path.get_base_dir(), directory_error])
		quit(1)
		return
	var save_error: Error = image.save_png(absolute_path)
	if save_error != OK:
		printerr("[截图] 保存 PNG 失败：%s（错误码 %d）" % [absolute_path, save_error])
		quit(1)
		return
	print("[截图] 已保存：%s（图像 %d×%d，窗口 %d×%d，UI 可见=%s）" % [absolute_path, image.get_width(), image.get_height(), root.size.x, root.size.y, str(options.has("show-ui"))])
	quit(0)


## 把命令行里的输出路径解析成绝对路径：支持相对于工程根目录的路径、res:// 路径和系统绝对路径。
func _resolve_output_path(output_path: String) -> String:
	if output_path.is_absolute_path():
		return output_path
	if output_path.begins_with("res://"):
		return ProjectSettings.globalize_path(output_path)
	return ProjectSettings.globalize_path("res://" + output_path)


## 解析 --键=值 与 --键 两种参数；未知参数直接忽略，便于在命令行追加 Godot 自身参数而不互相干扰。
func _parse_arguments(arguments: PackedStringArray) -> Dictionary:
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
