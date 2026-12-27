extends SceneTree
## 独立验收脚本：不调用、也不复述 scripts/verify_terrain.gd 的结论，而是用本脚本内置的设计常量重新测量主场景。
## 覆盖范围：主场景与关键节点、128×128 网格与 32,258 个三角形、逐顶点用独立 FastNoiseLite（TYPE_PERLIN + FBm）复算高度、
## 高度极差与非平面判定、网格线/材质/切面/环境灯光（含暖色主光与冷色补光的颜色断言）、默认取景的独立透视核算、
## 全工程脚本（含 validation）的中文注释审计，以及文档正向结论与工程结构一致性。
## 运行方式（在工程目录执行）：<Godot 4.8 可执行文件> --headless --path . --script res://validation/acceptance_check.gd
## 一键运行：validation/run_acceptance.ps1（会自动定位 Godot 4.8 并原样返回本脚本的退出码）。
## 退出码：0 = 全部 20 项通过；1 = 至少一项失败（输出中带 [失败] 的行即失败原因）。

## 被验收的主场景路径；与 README、project.godot 中的记录保持一致。
const MAIN_SCENE_PATH: String = "res://scenes/main.tscn"
## 设计规格：每边顶点数、地形边长（米）、地表总高差（米）。
const DESIGN_SIDE: int = 128
const DESIGN_SIZE_M: float = 64.0
const DESIGN_HEIGHT_RANGE_M: float = 11.0
## 设计规格：柏林噪声种子、基础频率（1/米）、FBm 层数、振幅衰减系数、频率倍率。
const DESIGN_SEED: int = 20261227
const DESIGN_FREQUENCY: float = 0.035
const DESIGN_OCTAVES: int = 5
const DESIGN_GAIN: float = 0.5
const DESIGN_LACUNARITY: float = 2.0
## 设计规格：网格线抬升（米）、主线间隔（格）、底座外扩（米）与厚度（米）。
const DESIGN_WIRE_LIFT_M: float = 0.06
const DESIGN_MAJOR_STEP: int = 8
const DESIGN_PLINTH_RIM_M: float = 0.45
const DESIGN_PLINTH_THICKNESS_M: float = 1.0
## 主线比次线额外抬升的高度（米）：这是 terrain_generator.gd 中写死的防同深度闪烁约定，验收时逐端点核对。
const MAJOR_LIFT_EXTRA_M: float = 0.02
## 由设计规格推导的数量期望：16,384 个顶点、16,129 个单元格、32,258 个三角形；不从实现方统计字段读取期望值。
const EXPECTED_VERTEX_COUNT: int = DESIGN_SIDE * DESIGN_SIDE
const EXPECTED_CELL_COUNT: int = (DESIGN_SIDE - 1) * (DESIGN_SIDE - 1)
const EXPECTED_TRIANGLE_COUNT: int = EXPECTED_CELL_COUNT * 2
## 逐顶点高度复算容差（米）：1 毫米，只用于吸收 float32 存储与浮点运算误差。
const HEIGHT_TOLERANCE_M: float = 0.001
## 顶点 X/Z 坐标与等距方格比对时的容差（米）。
const PLACEMENT_TOLERANCE_M: float = 0.0005
## 高度与极差对照设计值的容差（米）：2 毫米。
const RELIEF_TOLERANCE_M: float = 0.002
## 无头验收使用的视口尺寸：与 project.godot 的默认窗口一致，确保相机取景与真实 1600×900 运行时相同。
const VIEWPORT_SIZE := Vector2i(1600, 900)
## 取景点归一化设备坐标（NDC）的安全上限；全部取景点必须在 ±0.95 内，即四周至少保留 2.5% 的画幅安全边距。
const NDC_LIMIT: float = 0.95
## 取景中心允许的最大偏移（NDC）：保证主体在画面中居中、留白均衡。
const FRAMING_CENTER_TOLERANCE: float = 0.03
## 场景 UI 提示条的约定文案：第 04 项要求运行时标签文字与它逐字一致；其中“R/右键：重置视角”同时覆盖键盘与鼠标两种重置方式。
const EXPECTED_HINT_TEXT: String = "左键拖动：环绕视角    滚轮：缩放    R/右键：重置视角    空格：自动旋转    Esc：退出"
## 截图文件与期望像素尺寸：用于核对 screenshots/ 中的真实渲染图与 README 说明一致。
const SCREENSHOT_SPECS := [
	["screenshots/terrain_white_model.png", 1920, 1080],
	["screenshots/terrain_white_model_ui.png", 1600, 900],
	["screenshots/terrain_white_model_low_angle.png", 1920, 1080],
]
## 工程结构与说明中承诺存在的文件（相对工程根目录）；验收只读检查，不创建或修改任何工程文件。
const REQUIRED_FILES := [
	"project.godot", "scenes/main.tscn", "scripts/main.gd", "scripts/terrain_generator.gd",
	"scripts/verify_terrain.gd", "scripts/capture_screenshot.gd", "screenshots/.gdignore",
	"screenshots/terrain_white_model.png", "screenshots/terrain_white_model_ui.png",
	"screenshots/terrain_white_model_low_angle.png", "README.md", "docs/visual-review.md",
	"docs/qa-report.md", "validation/acceptance_check.gd", "validation/run_acceptance.ps1", ".gitignore",
]
## README 必须出现的关键事实：覆盖版本、入口、操作（含“R/右键：重置视角”新文案）、网格数字、噪声类型与参数、
## 校验命令与实现方自检的注释审计范围（scripts/ 目录下 4 个 `.gd`、173 条）、截图路径与已知限制。
const README_REQUIRED_TOKENS := [
	"Godot 4.8", "res://scenes/main.tscn", "F5", "128×128", "127×127", "16,384", "16,129", "32,258",
	"TYPE_PERLIN", "FRACTAL_FBM", "20261227", "0.035", "verify_terrain.gd", "acceptance_check.gd",
	"run_acceptance.ps1", "screenshots/terrain_white_model.png", "screenshots/terrain_white_model_ui.png",
	"screenshots/terrain_white_model_low_angle.png", "左键拖动", "右键", "滚轮", "空格", "Esc", "已知限制",
	"R/右键：重置视角", "4 个 `.gd`", "173 条",
]
## 依赖主场景的检查项（编号 04–18）：主场景不可用时逐项记为失败并注明“未执行”，保证汇总恒为 20 项。
const SCENE_ITEMS := [
	["04", "默认展示与中文操作提示"], ["05", "设计参数默认值"], ["06", "噪声类型与分形参数"],
	["07", "地表网格规模"], ["08", "单元格与三角形数量"], ["09", "四边形拆分与绕序"],
	["10", "顶点排布与地形尺寸"], ["11", "逐顶点柏林噪声高度复算"], ["12", "高度极差与非平面判定"],
	["13", "统计字段一致性"], ["14", "网格线层次与抬升"], ["15", "白模材质与投影分工"],
	["16", "切面侧壁与底座"], ["17", "环境、灯光与相机"], ["18", "默认取景完整（独立透视核算）"],
]
## 本脚本设计的检查项总数；实际计数不等于它时也会判为未通过，防止检查流程漏项。
const TOTAL_ITEMS: int = 20

## 通过项数与失败项数，最终由 _finish() 汇总并决定退出码。
var _passed: int = 0
var _failed: int = 0
## 运行时从场景中取得的节点与数组引用；任一缺失时，对应检查会给出失败说明而不是直接报错中断。
var _main: Node = null
var _terrain: Node3D = null
var _surface: MeshInstance3D = null
var _wire: MeshInstance3D = null
var _plinth: Node3D = null
var _camera: Camera3D = null
var _hint_area: Control = null
var _hint_label: Label = null
## 地表网格的顶点、索引以及生成器公开的高度数组；后两项检查（复算、极差、统计）都直接用它们做独立测量。
var _vertices := PackedVector3Array()
var _indices := PackedInt32Array()
var _heights := PackedFloat32Array()


func _initialize() -> void:
	# 场景树主循环初始化阶段不能等待帧信号，因此把验收流程推迟到下一帧再启动。
	_run.call_deferred()


func _run() -> void:
	# 先把无头窗口设成 1600×900，再加载主场景：主脚本 _ready() 会按该宽高比取景，结果才能和真实窗口一致。
	root.size = VIEWPORT_SIZE
	await process_frame
	_check_engine_version()
	_check_project_settings()
	var packed := load(MAIN_SCENE_PATH) as PackedScene
	if packed == null:
		_check(false, "03", "主场景加载与关键节点", "无法加载主场景 %s，场景相关检查均无法执行。" % MAIN_SCENE_PATH)
		_skip_scene_items("主场景无法加载")
	else:
		_main = packed.instantiate()
		if _main == null:
			_check(false, "03", "主场景加载与关键节点", "主场景实例化返回空值，场景相关检查均无法执行。")
			_skip_scene_items("主场景无法实例化")
		else:
			root.add_child(_main)
			# 等待三帧：Terrain._ready() 生成网格，Main._ready() 完成首次取景，运行时子节点此时都已创建。
			for _frame in 3:
				await process_frame
			if _inspect_scene_tree():
				_check_default_presentation()
				_check_terrain_parameters()
				_check_noise_configuration()
				_check_surface_mesh()
				_check_cells_and_triangles()
				_check_cell_split_and_winding()
				_check_vertex_placement()
				_check_height_recomputation()
				_check_relief_and_non_planar()
				_check_statistics_fields()
				_check_wire_grid()
				_check_materials_and_shadows()
				_check_plinth_and_skirt()
				_check_environment_lights_camera()
				_check_default_framing()
			else:
				_skip_scene_items("主场景关键节点缺失")
	# 注释审计与结构/文档检查不依赖场景，即使主场景失败也会执行，方便一次看到全部问题。
	_audit_all_scripts()
	_check_structure_and_docs()
	await _finish()


func _check_engine_version() -> void:
	# 直接读取引擎真实版本信息；00 号检查要求主版本 4、次版本 8，不满足时后续结果不再代表目标版本的行为。
	var version: Dictionary = Engine.get_version_info()
	var major: int = int(version.get("major", 0))
	var minor: int = int(version.get("minor", 0))
	var patch: int = int(version.get("patch", 0))
	var version_string: String = str(version.get("string", "未知"))
	_check(major == 4 and minor == 8, "01", "引擎版本", "实际运行的引擎版本为 %s（主版本 %d、次版本 %d、补丁 %d）；验收门槛为 Godot 4.8。" % [version_string, major, minor, patch])


func _check_project_settings() -> void:
	# 读取 project.godot 的入口与显示/渲染配置，确认主场景入口、默认窗口与 README 描述一致。
	var main_setting: String = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	var viewport_width: int = int(ProjectSettings.get_setting("display/window/size/viewport_width", 0))
	var viewport_height: int = int(ProjectSettings.get_setting("display/window/size/viewport_height", 0))
	var render_method: String = str(ProjectSettings.get_setting("rendering/renderer/rendering_method", ""))
	var features_value: Variant = ProjectSettings.get_setting("application/config/features", PackedStringArray())
	var features: PackedStringArray = PackedStringArray(features_value) if features_value is PackedStringArray else PackedStringArray()
	var ok: bool = main_setting == MAIN_SCENE_PATH and viewport_width == 1600 and viewport_height == 900 and render_method == "forward_plus" and features.has("4.8") and features.has("Forward Plus") and FileAccess.file_exists(MAIN_SCENE_PATH)
	_check(ok, "02", "工程配置与主场景入口", "主场景入口 %s（文件存在=%s），默认窗口 %d×%d，渲染方法 %s，引擎特性 %s。" % [main_setting, str(FileAccess.file_exists(MAIN_SCENE_PATH)), viewport_width, viewport_height, render_method, str(features)])


func _inspect_scene_tree() -> bool:
	# 核对根节点与脚本、世界环境、两盏方向光、相机、UI 提示链，以及 Terrain 在运行时创建的三个几何子节点。
	var main_script: Script = _main.get_script() as Script
	var terrain_node: Node = _main.get_node_or_null("Terrain")
	_terrain = terrain_node as Node3D
	var terrain_script: Script = (terrain_node.get_script() as Script) if terrain_node != null else null
	_camera = _main.get_node_or_null("Camera3D") as Camera3D
	_hint_area = _main.get_node_or_null("UI/HintArea") as Control
	_hint_label = _main.get_node_or_null("UI/HintArea/HintPanel/HintLabel") as Label
	var world_env := _main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var sun := _main.get_node_or_null("Sun") as DirectionalLight3D
	var fill := _main.get_node_or_null("FillLight") as DirectionalLight3D
	var ui := _main.get_node_or_null("UI") as CanvasLayer
	var hint_panel := _main.get_node_or_null("UI/HintArea/HintPanel") as PanelContainer
	_surface = (terrain_node.get("surface_instance") as MeshInstance3D) if terrain_node != null else null
	_wire = (terrain_node.get("wire_instance") as MeshInstance3D) if terrain_node != null else null
	_plinth = (terrain_node.get("plinth_root") as Node3D) if terrain_node != null else null
	var problems := PackedStringArray()
	if not (_main is Node3D) or _main.name != "Main":
		problems.append("根节点不是名为 Main 的 Node3D")
	if main_script == null or main_script.resource_path != "res://scripts/main.gd":
		problems.append("Main 未挂载 scripts/main.gd")
	if _terrain == null or terrain_script == null or terrain_script.resource_path != "res://scripts/terrain_generator.gd":
		problems.append("Terrain 缺失或未挂载 scripts/terrain_generator.gd")
	if world_env == null or world_env.environment == null:
		problems.append("WorldEnvironment 缺失或没有 Environment")
	if sun == null:
		problems.append("Sun 不是 DirectionalLight3D")
	if fill == null:
		problems.append("FillLight 不是 DirectionalLight3D")
	if _camera == null:
		problems.append("Camera3D 缺失")
	if ui == null or _hint_area == null or hint_panel == null or _hint_label == null:
		problems.append("UI/HintArea/HintPanel/HintLabel 节点链不完整")
	if _surface == null or _wire == null or _plinth == null:
		problems.append("Terrain 运行时子节点 Surface/Wireframe/Plinth 未全部创建")
	# 读取地表网格数组，供后续几何检查复用；数组缺失时保持空值，由对应检查给出失败说明。
	if _surface != null and _surface.mesh is ArrayMesh:
		var surface_mesh := _surface.mesh as ArrayMesh
		if surface_mesh.get_surface_count() > 0:
			var arrays: Array = surface_mesh.surface_get_arrays(0)
			if arrays.size() > Mesh.ARRAY_VERTEX and arrays[Mesh.ARRAY_VERTEX] != null:
				_vertices = arrays[Mesh.ARRAY_VERTEX]
			if arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] != null:
				_indices = arrays[Mesh.ARRAY_INDEX]
	if _terrain != null:
		var stored_heights: Variant = _terrain.get("heights_m")
		if stored_heights is PackedFloat32Array:
			_heights = stored_heights
	var ok: bool = problems.is_empty()
	var detail: String = "Main(Node3D + main.gd)、Terrain(Node3D + terrain_generator.gd)、WorldEnvironment、Sun、FillLight、Camera3D、UI 提示节点链，以及 Terrain 运行时子节点 Surface/Wireframe/Plinth 全部存在且挂载正确。"
	if not ok:
		detail = "缺失或异常：" + "；".join(problems)
	_check(ok, "03", "主场景加载与关键节点", detail)
	return ok


func _check_default_presentation() -> void:
	# 核对默认展示：主相机为当前相机、左下角提示区域可见；提示文字必须与场景约定文案逐字一致（含“R/右键：重置视角”），
	# 并逐组确认左键拖动、滚轮、R/右键、空格、Esc 的关键词都在文字里，避免旧版只写“R：”的文案继续通过。
	var text: String = _hint_label.text if _hint_label != null else ""
	var required_words: Array[String] = ["左键拖动", "环绕视角", "滚轮", "缩放", "R/右键", "重置视角", "空格", "自动旋转", "Esc", "退出"]
	var missing_words := PackedStringArray()
	for word in required_words:
		if not text.contains(word):
			missing_words.append(word)
	var hint_visible: bool = _hint_area != null and _hint_area.visible
	var camera_current: bool = _camera != null and _camera.current
	var text_matches: bool = text == EXPECTED_HINT_TEXT
	var ok: bool = hint_visible and camera_current and text_matches and missing_words.is_empty()
	var missing_text: String = "无" if missing_words.is_empty() else "、".join(missing_words)
	_check(ok, "04", "默认展示与中文操作提示", "Camera3D.current=%s；左下角 UI/HintArea 初始可见=%s；提示文字与约定文案逐字一致=%s；实际文字为“%s”；约定文案为“%s”；缺失关键词：%s。" % [str(camera_current), str(hint_visible), str(text_matches), text, EXPECTED_HINT_TEXT, missing_text])


func _check_terrain_parameters() -> void:
	# 只比对生成器 13 个核心设计与底座参数的默认值；5 个外观色参数不在本项做硬编码逐项比对；
	# 第 15 项只按材质属性阈值核验地表明度、线条透明度、粗糙度、金属度、投影等，并不逐一等值核验全部外观色，因此本项和打印都只声称“13 个核心设计/底座参数”。
	var side: int = int(_terrain.get("grid_vertices_per_side"))
	var size_m: float = float(_terrain.get("terrain_size_m"))
	var height_range_m: float = float(_terrain.get("height_range_m"))
	var seed_value: int = int(_terrain.get("noise_seed"))
	var frequency: float = float(_terrain.get("noise_frequency"))
	var octaves: int = int(_terrain.get("fractal_octaves"))
	var gain: float = float(_terrain.get("fractal_gain"))
	var lacunarity: float = float(_terrain.get("fractal_lacunarity"))
	var wire_lift: float = float(_terrain.get("wire_lift_m"))
	var major_step: int = int(_terrain.get("major_grid_step"))
	var show_plinth: bool = bool(_terrain.get("show_plinth"))
	var rim: float = float(_terrain.get("plinth_rim_m"))
	var thickness: float = float(_terrain.get("plinth_thickness_m"))
	var ok: bool = side == DESIGN_SIDE and is_equal_approx(size_m, DESIGN_SIZE_M) and is_equal_approx(height_range_m, DESIGN_HEIGHT_RANGE_M) and seed_value == DESIGN_SEED and absf(frequency - DESIGN_FREQUENCY) <= 1e-9 and octaves == DESIGN_OCTAVES and absf(gain - DESIGN_GAIN) <= 1e-9 and absf(lacunarity - DESIGN_LACUNARITY) <= 1e-9 and absf(wire_lift - DESIGN_WIRE_LIFT_M) <= 1e-9 and major_step == DESIGN_MAJOR_STEP and show_plinth and absf(rim - DESIGN_PLINTH_RIM_M) <= 1e-9 and absf(thickness - DESIGN_PLINTH_THICKNESS_M) <= 1e-9
	_check(ok, "05", "设计参数默认值", "仅比对 13 个核心设计与底座参数（5 个外观色参数不在此硬编码逐项比对，第 15 项只核验白模材质明度、透明度、粗糙度、金属度、投影等属性，并不逐一等值核验全部外观色）：grid_vertices_per_side=%d，terrain_size_m=%.1f，height_range_m=%.1f，noise_seed=%d，noise_frequency=%.3f，fractal_octaves=%d，fractal_gain=%.2f，fractal_lacunarity=%.1f，wire_lift_m=%.2f，major_grid_step=%d，show_plinth=%s，plinth_rim_m=%.2f，plinth_thickness_m=%.1f（设计期望依次为 128、64.0、11.0、20261227、0.035、5、0.50、2.0、0.06、8、true、0.45、1.0）。" % [side, size_m, height_range_m, seed_value, frequency, octaves, gain, lacunarity, wire_lift, major_step, str(show_plinth), rim, thickness])


func _check_noise_configuration() -> void:
	# 读取生成器记录的实际噪声类型并与引擎枚举比较；分形参数同时核对，高度来源是否真为 Perlin+FBm 由第 11 项复算验证。
	var used_type: int = int(_terrain.get("noise_type_used"))
	var perlin_enum: int = FastNoiseLite.TYPE_PERLIN
	var octaves: int = int(_terrain.get("fractal_octaves"))
	var gain: float = float(_terrain.get("fractal_gain"))
	var lacunarity: float = float(_terrain.get("fractal_lacunarity"))
	var ok: bool = used_type == perlin_enum and octaves == DESIGN_OCTAVES and absf(gain - DESIGN_GAIN) <= 1e-9 and absf(lacunarity - DESIGN_LACUNARITY) <= 1e-9
	_check(ok, "06", "噪声类型与分形参数", "terrain.noise_type_used=%d，与 FastNoiseLite.TYPE_PERLIN（枚举值 %d）一致；FBm 参数：octaves=%d、gain=%.2f、lacunarity=%.2f。第 11 项会用独立 FastNoiseLite（TYPE_PERLIN + FRACTAL_FBM 同参数）重采样全部顶点；若实际使用其他噪声或分形，高度偏差将超过容差。" % [used_type, perlin_enum, octaves, gain, lacunarity])


func _check_surface_mesh() -> void:
	# 读取 Surface 的 ArrayMesh 结构，核对单三角面图元、顶点数组长度与索引数组长度。
	var surface_mesh: ArrayMesh = _surface.mesh as ArrayMesh
	var surface_count: int = surface_mesh.get_surface_count() if surface_mesh != null else 0
	var primitive_name: String = "不可用"
	if surface_mesh != null and surface_count > 0:
		primitive_name = "PRIMITIVE_TRIANGLES" if surface_mesh.surface_get_primitive_type(0) == Mesh.PRIMITIVE_TRIANGLES else "其他图元"
	var ok: bool = surface_mesh != null and surface_count == 1 and primitive_name == "PRIMITIVE_TRIANGLES" and _vertices.size() == EXPECTED_VERTEX_COUNT and _indices.size() == EXPECTED_TRIANGLE_COUNT * 3
	_check(ok, "07", "地表网格规模", "Surface 的 ArrayMesh 含 %d 个 surface（图元：%s）；顶点数组 %d 个（期望 128×128 = 16,384），索引数组 %d 个（期望 32,258×3 = 96,774）。" % [surface_count, primitive_name, _vertices.size(), _indices.size()])


func _check_cells_and_triangles() -> void:
	# 单元格数由设计规格（每边 128 个顶点）推导；三角形数只从实际索引数组测量，再与设计常量对比。
	if _vertices.is_empty() or _indices.is_empty() or _indices.size() % 3 != 0:
		_check(false, "08", "单元格与三角形数量", "地表网格缺少有效顶点/索引数组（顶点 %d、索引 %d），无法核对单元格与三角形数量。" % [_vertices.size(), _indices.size()])
		return
	var cells_per_side: int = DESIGN_SIDE - 1
	var cell_count_by_side: int = cells_per_side * cells_per_side
	var measured_triangles: int = int(_indices.size() / 3.0)
	var ok: bool = cell_count_by_side == EXPECTED_CELL_COUNT and measured_triangles == EXPECTED_TRIANGLE_COUNT and measured_triangles == cell_count_by_side * 2
	_check(ok, "08", "单元格与三角形数量", "每边 %d 个顶点 → %d×%d = %d 个四边形单元格；实际索引 %d 个 ÷ 3 = %d 个三角形（= 16,129 × 2）；与设计常量 16,129 / 32,258 一致。" % [DESIGN_SIDE, cells_per_side, cells_per_side, cell_count_by_side, _indices.size(), measured_triangles])


func _check_cell_split_and_winding() -> void:
	# 独立按设计规格枚举 127×127 个单元格：逐格核对 6 个索引的拆分方式，并核对 32,258 个三角形的绕序与非退化面积。
	if _vertices.size() != EXPECTED_VERTEX_COUNT or _indices.size() != EXPECTED_TRIANGLE_COUNT * 3:
		_check(false, "09", "四边形拆分与绕序", "顶点 %d 个、索引 %d 个与设计规模不符，无法逐格核对拆分；期望顶点 16,384、索引 96,774。" % [_vertices.size(), _indices.size()])
		return
	var split_mismatch_cells: int = 0
	var winding_violations: int = 0
	var degenerate_triangles: int = 0
	var out_of_range: int = 0
	var cells_per_side: int = DESIGN_SIDE - 1
	for iz in cells_per_side:
		for ix in cells_per_side:
			var a: int = iz * DESIGN_SIDE + ix
			var b: int = a + 1
			var c: int = a + DESIGN_SIDE + 1
			var d: int = a + DESIGN_SIDE
			var base: int = (iz * cells_per_side + ix) * 6
			# 期望拆分固定为 a→b→c 与 a→c→d：左上、右上、右下、左下，俯视时为顺时针正面。
			if _indices[base] != a or _indices[base + 1] != b or _indices[base + 2] != c or _indices[base + 3] != a or _indices[base + 4] != c or _indices[base + 5] != d:
				split_mismatch_cells += 1
			for triangle_offset in 2:
				var i0: int = _indices[base + triangle_offset * 3]
				var i1: int = _indices[base + triangle_offset * 3 + 1]
				var i2: int = _indices[base + triangle_offset * 3 + 2]
				if i0 < 0 or i0 >= EXPECTED_VERTEX_COUNT or i1 < 0 or i1 >= EXPECTED_VERTEX_COUNT or i2 < 0 or i2 >= EXPECTED_VERTEX_COUNT:
					out_of_range += 1
					continue
				var edge1: Vector3 = _vertices[i1] - _vertices[i0]
				var edge2: Vector3 = _vertices[i2] - _vertices[i0]
				var geometric_normal: Vector3 = edge1.cross(edge2)
				# Godot 以顺时针绕序为正面：从上方可见的地表三角形，其右手叉积法线必须朝下（Y 分量为负）。
				if geometric_normal.y >= 0.0:
					winding_violations += 1
				if geometric_normal.length() <= 1e-9:
					degenerate_triangles += 1
	var ok: bool = split_mismatch_cells == 0 and winding_violations == 0 and degenerate_triangles == 0 and out_of_range == 0
	_check(ok, "09", "四边形拆分与绕序", "独立枚举 16,129 个单元格：按 a→b→c、a→c→d 拆分的错配 %d 格；32,258 个三角形中正面绕序违规 %d 个、退化（零面积）%d 个、越界索引 %d 个。" % [split_mismatch_cells, winding_violations, degenerate_triangles, out_of_range])


func _check_vertex_placement() -> void:
	# 用设计常量复算每个行主序顶点的 X/Z 期望位置，核对 64 m 边长、127 格等距排布以及坐标有限性。
	if _vertices.size() != EXPECTED_VERTEX_COUNT:
		_check(false, "10", "顶点排布与地形尺寸", "顶点数组 %d 个，不等于设计值 16,384，无法核对排布。" % _vertices.size())
		return
	var cell_m: float = DESIGN_SIZE_M / float(DESIGN_SIDE - 1)
	var half_m: float = DESIGN_SIZE_M * 0.5
	var placement_errors: int = 0
	for iz in DESIGN_SIDE:
		for ix in DESIGN_SIDE:
			var vertex: Vector3 = _vertices[iz * DESIGN_SIDE + ix]
			var expected_x: float = -half_m + float(ix) * cell_m
			var expected_z: float = -half_m + float(iz) * cell_m
			var finite_ok: bool = is_finite(vertex.x) and is_finite(vertex.z) and is_finite(vertex.y)
			if not finite_ok or absf(vertex.x - expected_x) > PLACEMENT_TOLERANCE_M or absf(vertex.z - expected_z) > PLACEMENT_TOLERANCE_M:
				placement_errors += 1
	_check(placement_errors == 0, "10", "顶点排布与地形尺寸", "按设计常量复算：边长 %.1f m、每边 %d 个顶点 → 方格 %d×%d、顶点间距 %.6f m，X/Z 均覆盖 [-32, 32]；行主序 16,384 个顶点中错位或坐标非有限 %d 个（容差 %.4f m）。" % [DESIGN_SIZE_M, DESIGN_SIDE, DESIGN_SIDE, DESIGN_SIDE, cell_m, placement_errors, PLACEMENT_TOLERANCE_M])


func _check_height_recomputation() -> void:
	# 核心独立复核：用本脚本自己创建的 FastNoiseLite（TYPE_PERLIN、FRACTAL_FBM 与设计参数）重新采样每个顶点，
	# 把 16,384 个原始样本按本次样本的最小/最大值线性映射到 0..11 m，再与网格顶点的实际 Y 逐一比较。
	if _vertices.size() != EXPECTED_VERTEX_COUNT:
		_check(false, "11", "逐顶点柏林噪声高度复算", "顶点数组 %d 个，不等于设计值 16,384，无法复算。" % _vertices.size())
		return
	var reference_noise := FastNoiseLite.new()
	reference_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	reference_noise.seed = DESIGN_SEED
	reference_noise.frequency = DESIGN_FREQUENCY
	reference_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	reference_noise.fractal_octaves = DESIGN_OCTAVES
	reference_noise.fractal_gain = DESIGN_GAIN
	reference_noise.fractal_lacunarity = DESIGN_LACUNARITY
	reference_noise.fractal_weighted_strength = 0.0
	var raw_values := PackedFloat32Array()
	raw_values.resize(_vertices.size())
	var raw_min: float = INF
	var raw_max: float = -INF
	for vertex_index in _vertices.size():
		var raw_value: float = reference_noise.get_noise_2d(_vertices[vertex_index].x, _vertices[vertex_index].z)
		raw_values[vertex_index] = raw_value
		raw_min = minf(raw_min, raw_value)
		raw_max = maxf(raw_max, raw_value)
	var raw_span: float = raw_max - raw_min
	var max_deviation: float = 0.0
	var deviations_over_tolerance: int = 0
	var non_finite_heights: int = 0
	if raw_span > 1e-9:
		for vertex_index in _vertices.size():
			var expected_height: float = (raw_values[vertex_index] - raw_min) * (DESIGN_HEIGHT_RANGE_M / raw_span)
			var actual_height: float = _vertices[vertex_index].y
			if not is_finite(actual_height):
				non_finite_heights += 1
				continue
			var deviation: float = absf(expected_height - actual_height)
			max_deviation = maxf(max_deviation, deviation)
			if deviation > HEIGHT_TOLERANCE_M:
				deviations_over_tolerance += 1
	else:
		deviations_over_tolerance = _vertices.size()
	var ok: bool = raw_span > 0.01 and deviations_over_tolerance == 0 and non_finite_heights == 0
	_check(ok, "11", "逐顶点柏林噪声高度复算", "独立 FastNoiseLite（TYPE_PERLIN、FRACTAL_FBM、seed=%d、frequency=%.3f、octaves=%d、gain=%.2f、lacunarity=%.2f、weighted_strength=0.0）按顶点 X/Z 重采样 16,384 点：原始值范围 %.4f ~ %.4f（跨度 %.4f）；线性归一化到 0 ~ %.1f m 后，与网格顶点 Y 的最大偏差 %.6f m（容差 %.3f m），超差顶点 %d 个、非有限高度 %d 个。" % [DESIGN_SEED, DESIGN_FREQUENCY, DESIGN_OCTAVES, DESIGN_GAIN, DESIGN_LACUNARITY, raw_min, raw_max, raw_span, DESIGN_HEIGHT_RANGE_M, max_deviation, HEIGHT_TOLERANCE_M, deviations_over_tolerance, non_finite_heights])


func _check_relief_and_non_planar() -> void:
	# 只从网格顶点 Y 测量最低/最高/极差/均值/标准差与高度层级数，验证地形非平面且高差与设计一致。
	if _vertices.size() != EXPECTED_VERTEX_COUNT:
		_check(false, "12", "高度极差与非平面判定", "顶点数组 %d 个，不等于设计值 16,384，无法测量高度。" % _vertices.size())
		return
	var min_height: float = INF
	var max_height: float = -INF
	var height_sum: float = 0.0
	var square_sum: float = 0.0
	var non_finite: int = 0
	var height_levels: Dictionary = {}
	for vertex_index in _vertices.size():
		var height: float = _vertices[vertex_index].y
		if not is_finite(height):
			non_finite += 1
			continue
		min_height = minf(min_height, height)
		max_height = maxf(max_height, height)
		height_sum += height
		square_sum += height * height
		# 毫米取整后的不同高度个数：避免只有少数台阶的“假起伏”，要求至少 1000 个不同高度层级。
		height_levels[roundi(height * 1000.0)] = true
	var finite_count: int = _vertices.size() - non_finite
	var mean_height: float = height_sum / float(maxi(finite_count, 1))
	var variance: float = maxf(square_sum / float(maxi(finite_count, 1)) - mean_height * mean_height, 0.0)
	var standard_deviation: float = sqrt(variance)
	var relief: float = max_height - min_height
	var relief_ratio: float = relief / DESIGN_SIZE_M
	var relief_close: bool = absf(min_height) <= RELIEF_TOLERANCE_M and absf(max_height - DESIGN_HEIGHT_RANGE_M) <= RELIEF_TOLERANCE_M and absf(relief - DESIGN_HEIGHT_RANGE_M) <= RELIEF_TOLERANCE_M
	var ok: bool = non_finite == 0 and relief_close and relief >= 3.0 and standard_deviation >= 1.0 and height_levels.size() >= 1000
	_check(ok, "12", "高度极差与非平面判定", "由网格顶点 Y 实测：最低 %.4f m、最高 %.4f m、极差 %.4f m（设计 %.1f m ± %.3f m；极差/边长 = %.2f%%）；均值 %.4f m、标准差 %.4f m（非平面门槛 ≥ 1.0 m）；毫米取整后不同高度 %d 级（门槛 ≥ 1000 级）；非有限高度 %d 个 → 地形显著起伏，不是平面。" % [min_height, max_height, relief, DESIGN_HEIGHT_RANGE_M, RELIEF_TOLERANCE_M, relief_ratio * 100.0, mean_height, standard_deviation, height_levels.size(), non_finite])


func _check_statistics_fields() -> void:
	# 交叉核对生成器公开的 heights_m、height_min_m/height_max_m/height_mean_m 与 vertex/quad/triangle 计数是否与真实网格一致。
	if _vertices.is_empty() or _heights.size() != _vertices.size():
		_check(false, "13", "统计字段一致性", "heights_m 数组 %d 项与网格顶点 %d 个不一致或为空，无法核对统计字段。" % [_heights.size(), _vertices.size()])
		return
	var max_array_difference: float = 0.0
	var array_min: float = INF
	var array_max: float = -INF
	var array_sum: float = 0.0
	for vertex_index in _vertices.size():
		var array_height: float = _heights[vertex_index]
		max_array_difference = maxf(max_array_difference, absf(array_height - _vertices[vertex_index].y))
		array_min = minf(array_min, array_height)
		array_max = maxf(array_max, array_height)
		array_sum += array_height
	var array_mean: float = array_sum / float(_vertices.size())
	var field_min: float = float(_terrain.get("height_min_m"))
	var field_max: float = float(_terrain.get("height_max_m"))
	var field_mean: float = float(_terrain.get("height_mean_m"))
	var field_vertex_count: int = int(_terrain.get("vertex_count"))
	var field_quad_count: int = int(_terrain.get("quad_count"))
	var field_triangle_count: int = int(_terrain.get("triangle_count"))
	var ok: bool = max_array_difference <= 1e-5 and absf(field_min - array_min) <= 1e-4 and absf(field_max - array_max) <= 1e-4 and absf(field_mean - array_mean) <= 1e-4 and field_vertex_count == EXPECTED_VERTEX_COUNT and field_quad_count == EXPECTED_CELL_COUNT and field_triangle_count == EXPECTED_TRIANGLE_COUNT
	_check(ok, "13", "统计字段一致性", "heights_m 共 %d 项，与顶点 Y 最大差异 %.8f m；height_min_m=%.4f、height_max_m=%.4f、height_mean_m=%.4f 与数组实测（%.4f / %.4f / %.4f）一致；vertex_count=%d、quad_count=%d、triangle_count=%d 与设计常量（16,384 / 16,129 / 32,258）一致。" % [_heights.size(), max_array_difference, field_min, field_max, field_mean, array_min, array_max, array_mean, field_vertex_count, field_quad_count, field_triangle_count])


func _check_wire_grid() -> void:
	# 核对网格线：两个线图元 surface 的端点数量按 128×128 网格独立推导，并逐端点反算抬升量（次线 0.06 m、主线 0.08 m）。
	if _vertices.size() != EXPECTED_VERTEX_COUNT:
		_check(false, "14", "网格线层次与抬升", "地表顶点数组不完整，无法核对网格线抬升。")
		return
	var wire_mesh: ArrayMesh = _wire.mesh as ArrayMesh
	if wire_mesh == null or wire_mesh.get_surface_count() < 2:
		_check(false, "14", "网格线层次与抬升", "Wireframe 的 ArrayMesh 缺失或 surface 少于 2 个，无法核对网格线。")
		return
	var minor_vertices: PackedVector3Array = _surface_vertices(wire_mesh, 0)
	var major_vertices: PackedVector3Array = _surface_vertices(wire_mesh, 1)
	var primitives_ok: bool = wire_mesh.surface_get_primitive_type(0) == Mesh.PRIMITIVE_LINES and wire_mesh.surface_get_primitive_type(1) == Mesh.PRIMITIVE_LINES
	# 次线：128 行 + 128 列，每行/列 127 段，每段 2 个端点，期望 65,024 个端点。
	var expected_minor_points: int = 2 * DESIGN_SIDE * (DESIGN_SIDE - 1) * 2
	# 主线：行、列中位于最外圈或索引能被 8 整除的线，共 17 + 17 = 34 条；每条 127 段、每段 2 个端点。
	var major_line_count: int = 0
	for line_index in DESIGN_SIDE:
		if line_index == 0 or line_index == DESIGN_SIDE - 1 or line_index % DESIGN_MAJOR_STEP == 0:
			major_line_count += 1
	for line_index in DESIGN_SIDE:
		if line_index == 0 or line_index == DESIGN_SIDE - 1 or line_index % DESIGN_MAJOR_STEP == 0:
			major_line_count += 1
	var expected_major_points: int = major_line_count * (DESIGN_SIDE - 1) * 2
	var cell_m: float = DESIGN_SIZE_M / float(DESIGN_SIDE - 1)
	var half_m: float = DESIGN_SIZE_M * 0.5
	var minor_lift_errors: int = 0
	var major_lift_errors: int = 0
	var grid_mapping_errors: int = 0
	# 次线抬升量核对：把线端点 X/Z 四舍五入回网格索引，与对应地表顶点 Y 求差。
	for point in minor_vertices:
		var grid_ix: int = roundi((point.x + half_m) / cell_m)
		var grid_iz: int = roundi((point.z + half_m) / cell_m)
		if grid_ix < 0 or grid_ix >= DESIGN_SIDE or grid_iz < 0 or grid_iz >= DESIGN_SIDE:
			grid_mapping_errors += 1
			continue
		var base_height: float = _vertices[grid_iz * DESIGN_SIDE + grid_ix].y
		if absf((point.y - base_height) - DESIGN_WIRE_LIFT_M) > 0.002:
			minor_lift_errors += 1
	# 主线抬升量核对：主线比次线再高 0.02 m，避免两条线同深度闪烁。
	for point in major_vertices:
		var grid_ix: int = roundi((point.x + half_m) / cell_m)
		var grid_iz: int = roundi((point.z + half_m) / cell_m)
		if grid_ix < 0 or grid_ix >= DESIGN_SIDE or grid_iz < 0 or grid_iz >= DESIGN_SIDE:
			grid_mapping_errors += 1
			continue
		var base_height: float = _vertices[grid_iz * DESIGN_SIDE + grid_ix].y
		if absf((point.y - base_height) - (DESIGN_WIRE_LIFT_M + MAJOR_LIFT_EXTRA_M)) > 0.002:
			major_lift_errors += 1
	var ok: bool = primitives_ok and minor_vertices.size() == expected_minor_points and major_vertices.size() == expected_major_points and grid_mapping_errors == 0 and minor_lift_errors == 0 and major_lift_errors == 0
	_check(ok, "14", "网格线层次与抬升", "两个线图元 surface 的图元类型正确=%s；次网格线 %d 个端点（期望 %d），主网格线 %d 条 → %d 个端点（期望 %d）；抬升量核对：次线 %.3f m、主线 %.3f m（高出对应地表顶点，容差 0.002 m）；反算越界 %d 点、次线异常 %d 点、主线异常 %d 点。" % [str(primitives_ok), minor_vertices.size(), expected_minor_points, major_line_count, major_vertices.size(), expected_major_points, DESIGN_WIRE_LIFT_M, DESIGN_WIRE_LIFT_M + MAJOR_LIFT_EXTRA_M, grid_mapping_errors, minor_lift_errors, major_lift_errors])


func _check_materials_and_shadows() -> void:
	# 白模质感验收：地表与切面/底座为高粗糙度、低金属度的浅色受光材质；网格线为无光照材质并保持主次透明层次；
	# 同时核对投影分工：地表与切面投影，细线不投影以免阴影贴图出现噪点。
	var surface_mesh: ArrayMesh = _surface.mesh as ArrayMesh
	var surface_material: StandardMaterial3D = null
	if surface_mesh != null and surface_mesh.get_surface_count() > 0:
		surface_material = surface_mesh.surface_get_material(0) as StandardMaterial3D
	var wire_mesh: ArrayMesh = _wire.mesh as ArrayMesh
	var minor_material: StandardMaterial3D = null
	var major_material: StandardMaterial3D = null
	if wire_mesh != null and wire_mesh.get_surface_count() >= 2:
		minor_material = wire_mesh.surface_get_material(0) as StandardMaterial3D
		major_material = wire_mesh.surface_get_material(1) as StandardMaterial3D
	var skirt_node := _plinth.get_node_or_null("Skirt") as MeshInstance3D
	var slab_node := _plinth.get_node_or_null("BaseSlab") as MeshInstance3D
	var skirt_material: StandardMaterial3D = null
	var slab_material: StandardMaterial3D = null
	if skirt_node != null and skirt_node.mesh is ArrayMesh:
		var skirt_mesh := skirt_node.mesh as ArrayMesh
		if skirt_mesh.get_surface_count() > 0:
			skirt_material = skirt_mesh.surface_get_material(0) as StandardMaterial3D
	if slab_node != null and slab_node.mesh is BoxMesh:
		slab_material = (slab_node.mesh as BoxMesh).material as StandardMaterial3D
	var surface_ok: bool = false
	var surface_detail: String = "地表材质缺失"
	if surface_material != null:
		var albedo: Color = surface_material.albedo_color
		# 用 Rec.709 亮度权重把反照率折算成明度，判断是否为浅白；阈值 0.8 远高于中灰，避免把深色材质当成白模。
		var luminance: float = albedo.r * 0.2126 + albedo.g * 0.7152 + albedo.b * 0.0722
		surface_ok = luminance >= 0.8 and surface_material.roughness >= 0.8 and surface_material.metallic <= 0.01 and surface_material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL and _surface.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		surface_detail = "地表 RGBA(%.3f, %.3f, %.3f, %.3f)、明度 %.3f、粗糙度 %.2f、金属度 %.2f、逐像素受光=%s、投影=%s" % [albedo.r, albedo.g, albedo.b, albedo.a, luminance, surface_material.roughness, surface_material.metallic, str(surface_material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL), str(_surface.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON)]
	var line_ok: bool = false
	var line_detail: String = "网格线材质缺失"
	if minor_material != null and major_material != null:
		var minor_color: Color = minor_material.albedo_color
		var major_color: Color = major_material.albedo_color
		line_ok = minor_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and major_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and minor_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and major_material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED and minor_color.a < 0.7 and major_color.a >= 0.999 and _wire.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		line_detail = "次线 RGBA(%.2f, %.2f, %.2f, %.2f)、主线 RGBA(%.2f, %.2f, %.2f, %.2f)，均为无光照=%s，次线启用 Alpha 混合、主线不透明=%s，线框投影=%s" % [minor_color.r, minor_color.g, minor_color.b, minor_color.a, major_color.r, major_color.g, major_color.b, major_color.a, str(minor_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and major_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED), str(minor_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and major_material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED), str(_wire.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON)]
	var clay_ok: bool = false
	var clay_detail: String = "切面或底座材质缺失"
	if skirt_material != null and slab_material != null and skirt_node != null and slab_node != null:
		clay_ok = skirt_material.roughness >= 0.8 and slab_material.roughness >= 0.8 and skirt_material.metallic <= 0.01 and slab_material.metallic <= 0.01 and skirt_material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL and slab_material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL and skirt_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and slab_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		clay_detail = "切面粗糙度 %.2f、底座粗糙度 %.2f，金属度 %.2f / %.2f，切面与底座投影均开启=%s" % [skirt_material.roughness, slab_material.roughness, skirt_material.metallic, slab_material.metallic, str(skirt_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and slab_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON)]
	var ok: bool = surface_ok and line_ok and clay_ok
	_check(ok, "15", "白模材质与投影分工", "%s；%s；%s。" % [surface_detail, line_detail, clay_detail])


func _check_plinth_and_skirt() -> void:
	# 核对切面与底座：四边切面各 127 段、每段 2 个三角形、每个三角形 3 个顶点，共 3,048 个顶点，顶部与底部各 1,524 个；
	# 顶/底按 terrain_generator.gd 写入切面时的固定顶点顺序区分：每 6 个顶点为一段，北/东边为 顶-底-顶-顶-底-底，南/西边为 顶-顶-底-顶-底-底，
	# 这样边界地表高度恰好为 0 时也不会把顶部顶点误算为底部；顶部高度须等于边界地表高度，底部高度须为 0，X/Z 须落在地形边界上；底座尺寸含两侧外扩与厚度。
	var skirt_node := _plinth.get_node_or_null("Skirt") as MeshInstance3D
	var slab_node := _plinth.get_node_or_null("BaseSlab") as MeshInstance3D
	var skirt_vertices := PackedVector3Array()
	if skirt_node != null and skirt_node.mesh is ArrayMesh:
		skirt_vertices = _surface_vertices(skirt_node.mesh as ArrayMesh, 0)
	var expected_skirt_vertices: int = 4 * (DESIGN_SIDE - 1) * 2 * 3
	var expected_top_bottom_count: int = int(expected_skirt_vertices / 2.0)
	var half_m: float = DESIGN_SIZE_M * 0.5
	var cell_m: float = DESIGN_SIZE_M / float(DESIGN_SIDE - 1)
	var boundary_errors: int = 0
	var top_height_errors: int = 0
	var bottom_height_errors: int = 0
	var top_vertex_count: int = 0
	var bottom_vertex_count: int = 0
	if _vertices.size() == EXPECTED_VERTEX_COUNT and skirt_vertices.size() == expected_skirt_vertices:
		for vertex_index in skirt_vertices.size():
			var point: Vector3 = skirt_vertices[vertex_index]
			var on_x_boundary: bool = absf(absf(point.x) - half_m) <= 0.001
			var on_z_boundary: bool = absf(absf(point.z) - half_m) <= 0.001
			if not (on_x_boundary or on_z_boundary) or point.y < -0.002 or point.y > DESIGN_HEIGHT_RANGE_M + 0.002:
				boundary_errors += 1
				continue
			# 每 6 个顶点构成一个切面段，每边 127 段，四边写入顺序为北、南、西、东。
			var segment_index: int = floori(float(vertex_index) / 6.0)
			var side_index: int = floori(float(segment_index) / float(DESIGN_SIDE - 1))
			var local_index: int = vertex_index % 6
			var is_top_vertex: bool = false
			if side_index == 0 or side_index == 3:
				# 北边与东边的写入顺序：顶-底-顶-顶-底-底，顶部位于段内第 0、2、3 个顶点。
				is_top_vertex = local_index == 0 or local_index == 2 or local_index == 3
			else:
				# 南边与西边的写入顺序：顶-顶-底-顶-底-底，顶部位于段内第 0、1、3 个顶点。
				is_top_vertex = local_index == 0 or local_index == 1 or local_index == 3
			var grid_ix: int = roundi((point.x + half_m) / cell_m)
			var grid_iz: int = roundi((point.z + half_m) / cell_m)
			if grid_ix < 0 or grid_ix >= DESIGN_SIDE or grid_iz < 0 or grid_iz >= DESIGN_SIDE:
				boundary_errors += 1
				continue
			if is_top_vertex:
				top_vertex_count += 1
				if absf(point.y - _vertices[grid_iz * DESIGN_SIDE + grid_ix].y) > 0.002:
					top_height_errors += 1
			else:
				# 底部顶点同样按段内位置判定，不依据 y 是否为 0 来区分顶/底（避免边界高度为 0 时把顶部误算成底部）。
				bottom_vertex_count += 1
				if absf(point.y) > 0.002:
					bottom_height_errors += 1
	else:
		boundary_errors = -1
	var slab_size := Vector3.ZERO
	var slab_position := Vector3.ZERO
	if slab_node != null and slab_node.mesh is BoxMesh:
		slab_size = (slab_node.mesh as BoxMesh).size
		slab_position = slab_node.position
	var expected_slab_width: float = DESIGN_SIZE_M + 2.0 * DESIGN_PLINTH_RIM_M
	var slab_ok: bool = absf(slab_size.x - expected_slab_width) <= 0.001 and absf(slab_size.z - expected_slab_width) <= 0.001 and absf(slab_size.y - DESIGN_PLINTH_THICKNESS_M) <= 0.001 and absf(slab_position.y + DESIGN_PLINTH_THICKNESS_M * 0.5) <= 0.001
	var ok: bool = _plinth.visible and skirt_node != null and slab_node != null and skirt_vertices.size() == expected_skirt_vertices and top_vertex_count == expected_top_bottom_count and bottom_vertex_count == expected_top_bottom_count and boundary_errors == 0 and top_height_errors == 0 and bottom_height_errors == 0 and slab_ok
	_check(ok, "16", "切面侧壁与底座", "Plinth.visible=%s；四边切面共 %d 个顶点（期望 4×(128-1)×2×3 = %d），按写入顺序每 6 个顶点一段、四边依次为北/南/西/东区分顶底：顶部顶点 %d 个、底部顶点 %d 个（各期望 %d 个 = 切面顶点的一半，已纳入断言）；顶点 X/Z 落在地形边界且 Y 在 0..11 m 内；顶部高度与边界地表不一致 %d 处、底部 Y 非 0 的顶点 %d 个、顶点越界或网格反算异常 %d 处；底座 %.2f×%.2f×%.2f m（期望 %.2f×%.2f×%.2f m），中心 Y=%.2f m（期望 -%.2f m）。" % [str(_plinth.visible), skirt_vertices.size(), expected_skirt_vertices, top_vertex_count, bottom_vertex_count, expected_top_bottom_count, top_height_errors, bottom_height_errors, boundary_errors, slab_size.x, slab_size.y, slab_size.z, expected_slab_width, DESIGN_PLINTH_THICKNESS_M, expected_slab_width, slab_position.y, DESIGN_PLINTH_THICKNESS_M * 0.5])


func _check_environment_lights_camera() -> void:
	# 核对画面基础：程序化天空背景、环境光与 SSAO、暖色主光（R>G>B）带四分割阴影、冷色补光（B>G>R）且能量低于主光并关闭阴影，以及主相机的当前状态与视锥参数。
	var world_env := _main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var sun := _main.get_node_or_null("Sun") as DirectionalLight3D
	var fill := _main.get_node_or_null("FillLight") as DirectionalLight3D
	var environment: Environment = world_env.environment if world_env != null else null
	var parts := PackedStringArray()
	var env_ok: bool = false
	if environment != null:
		env_ok = environment.background_mode == Environment.BG_SKY and environment.sky != null and environment.ambient_light_energy > 0.0 and environment.ssao_enabled
		var tonemap_name: String = "FILMIC" if environment.tonemap_mode == Environment.TONE_MAPPER_FILMIC else str(environment.tonemap_mode)
		parts.append("Environment：背景模式 %d（BG_SKY=%d）、sky 非空=%s、环境光能量 %.2f、SSAO 开启=%s、色调映射 %s、曝光 %.2f" % [environment.background_mode, Environment.BG_SKY, str(environment.sky != null), environment.ambient_light_energy, str(environment.ssao_enabled), tonemap_name, environment.tonemap_exposure])
	else:
		parts.append("Environment：缺失")
	var sun_ok: bool = false
	var sun_warm: bool = false
	var sun_direction := Vector3.ZERO
	if sun != null:
		sun_direction = (-sun.global_transform.basis.z).normalized()
		# 暖色主光：红通道 > 绿通道 > 蓝通道（当前 1.00 > 0.96 > 0.90）；同时要求自上而下照射并开启四分割阴影。
		sun_warm = sun.light_color.r > sun.light_color.g and sun.light_color.g > sun.light_color.b
		sun_ok = sun.shadow_enabled and sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS and sun.light_energy > 0.0 and sun_direction.y < -0.3 and sun_warm
		parts.append("Sun：能量 %.2f、颜色 (%.2f, %.2f, %.2f)→暖色(R>G>B)=%s、照射方向 (%.2f, %.2f, %.2f)、阴影开启=%s、四分割=%s" % [sun.light_energy, sun.light_color.r, sun.light_color.g, sun.light_color.b, str(sun_warm), sun_direction.x, sun_direction.y, sun_direction.z, str(sun.shadow_enabled), str(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)])
	else:
		parts.append("Sun：缺失")
	var fill_ok: bool = false
	var fill_cool: bool = false
	if fill != null:
		var fill_direction: Vector3 = (-fill.global_transform.basis.z).normalized()
		# 冷色补光：蓝通道 > 绿通道 > 红通道（当前 1.00 > 0.80 > 0.70）；只负责托起背光面的冷色细节，
		# 因此断言能量大于 0 且低于主光、关闭阴影；主光缺失时补光条件必然为假，避免访问空对象。
		fill_cool = fill.light_color.b > fill.light_color.g and fill.light_color.g > fill.light_color.r
		fill_ok = fill.light_energy > 0.0 and sun != null and fill.light_energy < sun.light_energy and not fill.shadow_enabled and fill_cool
		parts.append("FillLight：能量 %.2f、颜色 (%.2f, %.2f, %.2f)→冷色(B>G>R)=%s、照射方向 (%.2f, %.2f, %.2f)、投影开启=%s" % [fill.light_energy, fill.light_color.r, fill.light_color.g, fill.light_color.b, str(fill_cool), fill_direction.x, fill_direction.y, fill_direction.z, str(fill.shadow_enabled)])
	else:
		parts.append("FillLight：缺失")
	var camera_ok: bool = _camera != null and _camera.current and _camera.fov > 10.0 and _camera.fov < 90.0 and _camera.near > 0.0 and _camera.far > _camera.near
	if _camera != null:
		parts.append("Camera3D：current=%s、FOV %.1f°、near %.2f、far %.0f、位置 (%.2f, %.2f, %.2f)" % [str(_camera.current), _camera.fov, _camera.near, _camera.far, _camera.global_position.x, _camera.global_position.y, _camera.global_position.z])
	else:
		parts.append("Camera3D：缺失")
	var ok: bool = env_ok and sun_ok and fill_ok and camera_ok
	_check(ok, "17", "环境、灯光与相机", "；".join(parts) + "。")


func _check_default_framing() -> void:
	# 独立透视核算：核对取景点覆盖全部地表顶点与 8 个底座外扩角点，再把全部取景点投影到相机 NDC，
	# 要求没有越界、没有过近点，且投影包围盒中心接近画面中心（留白均衡）。
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var expected_fit_lift: float = DESIGN_WIRE_LIFT_M + MAJOR_LIFT_EXTRA_M
	var expected_fit_count: int = EXPECTED_VERTEX_COUNT + 8
	var coverage_errors: int = 0
	if fit_points.size() != expected_fit_count:
		coverage_errors += 1
	if _vertices.size() != EXPECTED_VERTEX_COUNT:
		coverage_errors += 1
	if coverage_errors == 0:
		# 前 16,384 个取景点必须是地表顶点抬升 0.08 m（与主线同高）。
		for vertex_index in _vertices.size():
			var expected_point: Vector3 = _vertices[vertex_index] + Vector3.UP * expected_fit_lift
			if fit_points[vertex_index].distance_to(expected_point) > 0.001:
				coverage_errors += 1
		# 后 8 个取景点必须是底座外扩方盒的 8 个角点：X/Z 为 ±(32 + 0.45)，Y 为 0 与 -1.0。
		var outer_half: float = DESIGN_SIZE_M * 0.5 + DESIGN_PLINTH_RIM_M
		var expected_corners := PackedVector3Array()
		for sign_x in [-1.0, 1.0]:
			for sign_z in [-1.0, 1.0]:
				expected_corners.append(Vector3(sign_x * outer_half, -DESIGN_PLINTH_THICKNESS_M, sign_z * outer_half))
				expected_corners.append(Vector3(sign_x * outer_half, 0.0, sign_z * outer_half))
		for corner in expected_corners:
			var corner_found: bool = false
			for point_index in range(EXPECTED_VERTEX_COUNT, fit_points.size()):
				if fit_points[point_index].distance_to(corner) <= 0.001:
					corner_found = true
					break
			if not corner_found:
				coverage_errors += 1
	if _camera == null or fit_points.is_empty():
		_check(false, "18", "默认取景完整（独立透视核算）", "相机或取景点缺失（取景点 %d 个），无法核算默认取景。" % fit_points.size())
		return
	var viewport_size: Vector2 = root.get_visible_rect().size
	var aspect: float = viewport_size.x / maxf(viewport_size.y, 1.0)
	var camera_inverse: Transform3D = _camera.global_transform.affine_inverse()
	var half_height_tan: float = tan(deg_to_rad(_camera.fov) * 0.5)
	var min_x: float = INF
	var max_x: float = -INF
	var min_y: float = INF
	var max_y: float = -INF
	var outside_points: int = 0
	var too_close_points: int = 0
	var nearest_depth: float = INF
	for point in fit_points:
		var in_camera_space: Vector3 = camera_inverse * point
		var depth: float = -in_camera_space.z
		nearest_depth = minf(nearest_depth, depth)
		if depth <= _camera.near:
			too_close_points += 1
			continue
		# 透视投影到归一化设备坐标：X/Y 除以景深与对应方向的半视场角正切，得到 [-1, 1] 内的画面位置。
		var ndc_x: float = in_camera_space.x / (depth * half_height_tan * aspect)
		var ndc_y: float = in_camera_space.y / (depth * half_height_tan)
		min_x = minf(min_x, ndc_x)
		max_x = maxf(max_x, ndc_x)
		min_y = minf(min_y, ndc_y)
		max_y = maxf(max_y, ndc_y)
		if absf(ndc_x) > NDC_LIMIT or absf(ndc_y) > NDC_LIMIT:
			outside_points += 1
	var center_offset_x: float = absf((min_x + max_x) * 0.5)
	var center_offset_y: float = absf((min_y + max_y) * 0.5)
	var left_margin: float = (min_x + 1.0) * 0.5
	var right_margin: float = (1.0 - max_x) * 0.5
	var top_margin: float = (1.0 - max_y) * 0.5
	var bottom_margin: float = (min_y + 1.0) * 0.5
	var ok: bool = coverage_errors == 0 and outside_points == 0 and too_close_points == 0 and center_offset_x <= FRAMING_CENTER_TOLERANCE and center_offset_y <= FRAMING_CENTER_TOLERANCE
	_check(ok, "18", "默认取景完整（独立透视核算）", "视口 %d×%d（宽高比 %.4f）、FOV %.1f°、相机位置 (%.2f, %.2f, %.2f)；取景点 %d 个（期望 16,384 个抬升 0.08 m 的地表顶点 + 8 个底座外扩角点 = %d），覆盖缺漏 %d 处；独立投影后 NDC 范围 X[%.3f, %.3f]、Y[%.3f, %.3f]，最大 |NDC| = (%.3f, %.3f)（门槛 ±%.2f），越界 %d 点、过近 %d 点，最近景深 %.2f m（near=%.2f m）；中心偏移 (%.4f, %.4f)（门槛 %.2f）；四周留白 左 %.1f%% / 右 %.1f%% / 上 %.1f%% / 下 %.1f%%。" % [int(viewport_size.x), int(viewport_size.y), aspect, _camera.fov, _camera.global_position.x, _camera.global_position.y, _camera.global_position.z, fit_points.size(), expected_fit_count, coverage_errors, min_x, max_x, min_y, max_y, maxf(absf(min_x), absf(max_x)), maxf(absf(min_y), absf(max_y)), NDC_LIMIT, outside_points, too_close_points, nearest_depth, _camera.near, center_offset_x, center_offset_y, FRAMING_CENTER_TOLERANCE, left_margin * 100.0, right_margin * 100.0, top_margin * 100.0, bottom_margin * 100.0])


func _audit_all_scripts() -> void:
	# 递归收集工程内全部 .gd 与 .ps1 脚本（跳过 .godot、.git 等以点开头的目录），逐条提取引号之外的注释：
	# 每条注释都必须至少含一个汉字，每个脚本至少含 2 条中文注释；注释转成大写后按子串匹配四个英文待办/占位缩写，命中即失败；
	# .gd 脚本还必须能被引擎成功加载（脚本语法有效）。审计不依赖实现方的 verify_terrain.gd。
	var script_paths := PackedStringArray()
	_collect_scripts("res://", script_paths)
	script_paths.sort()
	var total_comments: int = 0
	var comments_without_han: int = 0
	var scripts_without_enough_chinese: int = 0
	var placeholder_markers: int = 0
	var unreadable_scripts: int = 0
	var load_failures: int = 0
	var gd_count: int = 0
	var ps1_count: int = 0
	var file_details := PackedStringArray()
	for script_path in script_paths:
		var extension: String = script_path.get_extension().to_lower()
		if extension == "gd":
			gd_count += 1
		elif extension == "ps1":
			ps1_count += 1
		var script_file := FileAccess.open(script_path, FileAccess.READ)
		if script_file == null:
			unreadable_scripts += 1
			file_details.append("%s：无法读取" % script_path)
			continue
		var source_text: String = script_file.get_as_text()
		script_file.close()
		var comments: PackedStringArray = _extract_comments(source_text, extension == "ps1")
		var file_han_comments: int = 0
		var file_plain_comments: int = 0
		var file_placeholders: int = 0
		for comment_text in comments:
			if _contains_han(comment_text):
				file_han_comments += 1
			else:
				file_plain_comments += 1
			# 占位标记统一转成大写后按子串匹配（四个英文待办/占位缩写）；只要命中即视为未清理的遗留标记。
			var upper_comment: String = comment_text.to_upper()
			if upper_comment.contains("TODO") or upper_comment.contains("FIXME") or upper_comment.contains("TBD") or upper_comment.contains("XXX"):
				file_placeholders += 1
		total_comments += comments.size()
		comments_without_han += file_plain_comments
		placeholder_markers += file_placeholders
		if file_han_comments < 2:
			scripts_without_enough_chinese += 1
		var load_state: String = "不适用"
		if extension == "gd":
			# 用真实引擎加载脚本，语法或依赖错误会让这里返回 null。
			var loaded_script: Resource = load(script_path)
			if loaded_script == null:
				load_failures += 1
				load_state = "加载失败"
			else:
				load_state = "可加载"
		file_details.append("%s：注释 %d 条（含汉字 %d 条、无汉字 %d 条、占位标记 %d 条，%s）" % [script_path, comments.size(), file_han_comments, file_plain_comments, file_placeholders, load_state])
	var ok: bool = script_paths.size() >= 6 and gd_count >= 5 and ps1_count >= 1 and unreadable_scripts == 0 and comments_without_han == 0 and scripts_without_enough_chinese == 0 and placeholder_markers == 0 and load_failures == 0
	_check(ok, "19", "全部脚本中文注释审计", "共审计 %d 个脚本（.gd %d 个、.ps1 %d 个）、%d 条注释；无汉字注释 %d 条、中文注释不足 2 条的脚本 %d 个、占位标记 %d 处、无法读取 %d 个、.gd 加载失败 %d 个。" % [script_paths.size(), gd_count, ps1_count, total_comments, comments_without_han, scripts_without_enough_chinese, placeholder_markers, unreadable_scripts, load_failures])
	for file_detail in file_details:
		# 每个脚本一行明细，方便验收成员逐条审阅注释覆盖情况。
		print("      · " + file_detail)


func _check_structure_and_docs() -> void:
	# 工程结构与文档一致性：必备文件齐全；三张截图为真实 PNG 且分辨率与说明一致；README 覆盖关键事实并列出全部导出参数；
	# 视觉审查与 QA 报告必须给出明确的正向结论，且结论处不得出现“不可交付/未通过/不通过”等否定词；.gitignore 忽略 .godot/。所有检查只读，不修改工程。
	var problems := PackedStringArray()
	var checked_files: int = 0
	for relative_path in REQUIRED_FILES:
		if FileAccess.file_exists(relative_path):
			checked_files += 1
		else:
			problems.append("缺少必备文件 %s" % relative_path)
	# 核对截图：读取 PNG 签名与前 24 字节 IHDR 头，宽度、高度均为大端 4 字节整数。
	var screenshot_ok_count: int = 0
	var screenshot_sizes := PackedStringArray()
	for spec in SCREENSHOT_SPECS:
		var png_path: String = str(spec[0])
		var expected_width: int = int(spec[1])
		var expected_height: int = int(spec[2])
		var png_file := FileAccess.open(png_path, FileAccess.READ)
		if png_file == null:
			problems.append("截图 %s 无法读取" % png_path)
			continue
		var file_length: int = png_file.get_length()
		var header: PackedByteArray = png_file.get_buffer(24)
		png_file.close()
		if header.size() < 24:
			problems.append("截图 %s 文件过短（%d 字节），不是有效 PNG" % [png_path, file_length])
			continue
		var signature_ok: bool = header[0] == 0x89 and header[1] == 0x50 and header[2] == 0x4E and header[3] == 0x47 and header[4] == 0x0D and header[5] == 0x0A and header[6] == 0x1A and header[7] == 0x0A
		var width: int = (header[16] << 24) | (header[17] << 16) | (header[18] << 8) | header[19]
		var height: int = (header[20] << 24) | (header[21] << 16) | (header[22] << 8) | header[23]
		if not signature_ok or width != expected_width or height != expected_height or file_length < 100000:
			problems.append("截图 %s 核验失败：PNG 签名=%s、尺寸 %d×%d（期望 %d×%d）、%d 字节" % [png_path, str(signature_ok), width, height, expected_width, expected_height, file_length])
		else:
			screenshot_ok_count += 1
			screenshot_sizes.append("%s %d×%d（%d 字节）" % [png_path, width, height, file_length])
	var readme_text: String = _read_text("README.md")
	var missing_tokens := PackedStringArray()
	for token in README_REQUIRED_TOKENS:
		if not readme_text.contains(token):
			missing_tokens.append(token)
	if readme_text.length() < 1500:
		problems.append("README.md 内容过短（%d 字符），不足以覆盖说明要求" % readme_text.length())
	for token in missing_tokens:
		problems.append("README.md 缺少关键事实“%s”" % token)
	# 导出参数名称从运行中的 Terrain 与主脚本对象读取，逐个要求在 README 中出现；场景不可用时跳过这一子项。
	var export_names := PackedStringArray()
	var export_names_checked: bool = _terrain != null and _main != null
	if _terrain != null:
		_collect_export_names(_terrain, export_names)
	if _main != null:
		_collect_export_names(_main, export_names)
	var undocumented_exports := PackedStringArray()
	if export_names_checked:
		for export_name in export_names:
			if not readme_text.contains(export_name):
				undocumented_exports.append(export_name)
		for export_name in undocumented_exports:
			problems.append("README.md 未列出导出参数 %s" % export_name)
	# 文档结论防否定词：视觉审查要求含“画面质量结论：”的结论行里出现“可交付”，且全文没有“不可交付/未通过/不通过”；
	# QA 报告要求“结论摘要”段与含“最终结论：”的结论行都给出明确正向结果，这两处不得出现否定词，全文不得出现“不可交付”。
	var negative_phrases := PackedStringArray(["不可交付", "未通过", "不通过"])
	var review_text: String = _read_text("docs/visual-review.md")
	var qa_text: String = _read_text("docs/qa-report.md")
	var review_conclusion_line: String = _line_containing(review_text, "画面质量结论：")
	var review_refs_ok: bool = review_text.contains("terrain_white_model.png") and review_text.contains("terrain_white_model_ui.png") and review_text.contains("terrain_white_model_low_angle.png")
	var review_ok: bool = review_conclusion_line.contains("可交付") and not _contains_any(review_text, negative_phrases) and review_refs_ok
	if not review_ok:
		problems.append("docs/visual-review.md 需同时满足：含“画面质量结论：”的结论行里有“可交付”、引用三张截图、全文不含“不可交付/未通过/不通过”等否定词")
	var qa_summary_text: String = _section_text(qa_text, "## 1. 结论摘要", "## 2.")
	var qa_final_line: String = _line_containing(qa_text, "最终结论：")
	var qa_positive_ok: bool = qa_text.contains("Godot 4.8") and qa_text.contains("acceptance_check.gd") and qa_summary_text.contains("通过 20 项，失败 0 项，退出码 0") and qa_summary_text.contains("可交付") and qa_final_line.contains("独立验收通过") and qa_final_line.contains("通过 20 项，失败 0 项，退出码 0") and qa_final_line.contains("画面质量审查可交付") and qa_final_line.contains("无阻断问题")
	var qa_negation_free: bool = not _contains_any(qa_summary_text, negative_phrases) and not _contains_any(qa_final_line, negative_phrases) and not qa_text.contains("不可交付")
	var qa_ok: bool = qa_positive_ok and qa_negation_free
	if not qa_ok:
		problems.append("docs/qa-report.md 需同时满足：含 Godot 4.8 与 acceptance_check.gd；“结论摘要”段含“通过 20 项，失败 0 项，退出码 0”和“可交付”；含“最终结论：”的结论行给出独立验收通过、通过 20 项、失败 0 项、退出码 0、画面质量审查可交付、无阻断问题；摘要与结论行不含否定词且全文不含“不可交付”")
	var gitignore_text: String = _read_text(".gitignore")
	if not gitignore_text.contains(".godot/"):
		problems.append(".gitignore 未忽略 .godot/ 缓存目录")
	var ok: bool = problems.is_empty()
	var detail: String = ""
	if ok:
		var export_summary: String = "导出参数 %d 个名称全部在 README 中列出" % export_names.size() if export_names_checked else "主场景不可用，未核对导出参数名称"
		detail = "必备文件 %d/%d 存在；3 张截图均为真实 PNG 且尺寸正确（%s）；README.md %d 字符，关键事实 %d/%d 命中，%s；docs/visual-review.md 的“画面质量结论：”行含“可交付”且全文无“不可交付/未通过/不通过”并引用三张截图；docs/qa-report.md 的“结论摘要”段与“最终结论：”结论行为明确正向结果（通过 20 项，失败 0 项，退出码 0；可交付；无阻断问题）且无否定词；.gitignore 已忽略 .godot/。" % [checked_files, REQUIRED_FILES.size(), "；".join(screenshot_sizes), readme_text.length(), README_REQUIRED_TOKENS.size() - missing_tokens.size(), README_REQUIRED_TOKENS.size(), export_summary]
	else:
		detail = "发现 %d 个问题：%s" % [problems.size(), "；".join(problems)]
	_check(ok, "20", "工程结构、截图与说明一致性", detail)


func _collect_export_names(source_object: Object, names: PackedStringArray) -> void:
	# 通过运行时属性列表识别 @export 变量：带脚本变量标记与编辑器标记、且不是分组或分类的条目。
	for property in source_object.get_property_list():
		var usage: int = int(property.get("usage", 0))
		if (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0 or (usage & PROPERTY_USAGE_EDITOR) == 0:
			continue
		if (usage & PROPERTY_USAGE_CATEGORY) != 0 or (usage & PROPERTY_USAGE_GROUP) != 0:
			continue
		var property_name: String = str(property.get("name", ""))
		if property_name != "" and not names.has(property_name):
			names.append(property_name)


func _read_text(relative_path: String) -> String:
	# 读取工程内文本文件；文件不存在或无法打开时返回空字符串，由调用方记入问题清单。
	if not FileAccess.file_exists(relative_path):
		return ""
	var text_file := FileAccess.open(relative_path, FileAccess.READ)
	if text_file == null:
		return ""
	var text: String = text_file.get_as_text()
	text_file.close()
	return text


func _line_containing(text: String, marker: String) -> String:
	# 返回第一行包含指定标记的整行文本；没有命中时返回空字符串，方便调用方判定“明确结论行”缺失。
	for line_text in text.split("\n"):
		if line_text.contains(marker):
			return line_text
	return ""


func _section_text(text: String, start_marker: String, end_marker: String) -> String:
	# 截取 start_marker 之后、end_marker 之前的文本（不含结束标记）；任一标记缺失时返回空字符串，宁可判缺失也不放宽结论检查。
	var start_index: int = text.find(start_marker)
	if start_index < 0:
		return ""
	var content_start: int = start_index + start_marker.length()
	var end_index: int = text.find(end_marker, content_start)
	if end_index < 0:
		return ""
	return text.substr(content_start, end_index - content_start)


func _contains_any(text: String, needles: PackedStringArray) -> bool:
	# 只要命中任意一个待查词语就返回 true；用于结论否定词检查，集中列出避免在多个 if 条件里漏项。
	for needle in needles:
		if text.contains(needle):
			return true
	return false


func _collect_scripts(directory_path: String, script_paths: PackedStringArray) -> void:
	# 递归扫描目录：收集 .gd 与 .ps1；以点开头的目录（.godot、.git）直接跳过，避免审查缓存或版本库内容。
	for file_name in DirAccess.get_files_at(directory_path):
		var lower_name: String = file_name.to_lower()
		if lower_name.ends_with(".gd") or lower_name.ends_with(".ps1"):
			script_paths.append(directory_path.path_join(file_name))
	for subdirectory_name in DirAccess.get_directories_at(directory_path):
		if subdirectory_name.begins_with("."):
			continue
		_collect_scripts(directory_path.path_join(subdirectory_name), script_paths)


func _extract_comments(source: String, is_powershell: bool) -> PackedStringArray:
	# 逐字符提取注释：只在字符串之外识别注释起点，因此字符串里的 # 不会被误判；
	# GDScript 处理单/双引号与三引号多行字符串及反斜杠转义；PowerShell 额外处理 <# 块注释、here-string 与反引号转义。
	var comments := PackedStringArray()
	var length: int = source.length()
	var index: int = 0
	var quote: String = ""
	var triple_quote: bool = false
	var block_comment: bool = false
	var here_quote: String = ""
	var current_comment: String = ""
	while index < length:
		var character: String = source[index]
		if block_comment:
			# PowerShell 块注释：一直收集到 #> 结束符，整段作为一条注释参与中文检查。
			if character == "#" and index + 1 < length and source[index + 1] == ">":
				comments.append(current_comment)
				current_comment = ""
				block_comment = false
				index += 2
			else:
				current_comment += character
				index += 1
			continue
		if here_quote != "":
			# PowerShell here-string：内容全部是字符串，跳过到行首的 "@ 或 '@ 结束符。
			if character == "\n" and index + 2 < length and source[index + 1] == here_quote and source[index + 2] == "@":
				here_quote = ""
				index += 3
			else:
				index += 1
			continue
		if quote != "":
			# 字符串内部：按语言各自的转义规则跳过，绝不把其中的 # 当作注释。
			if triple_quote:
				if index + 2 < length and source.substr(index, 3) == quote.repeat(3):
					quote = ""
					triple_quote = false
					index += 3
				else:
					index += 1
				continue
			if is_powershell:
				if quote == "\"" and character == "`" and index + 1 < length:
					index += 2
					continue
				if character == quote:
					# PowerShell 单引号字符串用两个连续单引号表示一个转义单引号。
					if quote == "'" and index + 1 < length and source[index + 1] == "'":
						index += 2
						continue
					quote = ""
				index += 1
				continue
			if character == "\\" and index + 1 < length:
				index += 2
				continue
			if character == quote:
				quote = ""
			index += 1
			continue
		if is_powershell and character == "<" and index + 1 < length and source[index + 1] == "#":
			# PowerShell 块注释开头 <#：进入块注释状态，两个字符都不进入注释正文。
			block_comment = true
			current_comment = ""
			index += 2
			continue
		if character == "#":
			# 行注释（两种语言通用）：收集到行尾，去掉行首的 # 后整行作为一条注释；## 文档注释同样按此规则审计。
			current_comment = ""
			index += 1
			while index < length and source[index] != "\n":
				current_comment += source[index]
				index += 1
			comments.append(current_comment)
			continue
		if character == "\"" or character == "'":
			# 进入字符串状态；连续三个相同引号视为三引号多行字符串（GDScript 合法写法）。
			if index + 2 < length and source[index + 1] == character and source[index + 2] == character:
				quote = character
				triple_quote = true
				index += 3
				continue
			quote = character
			triple_quote = false
			index += 1
			continue
		if is_powershell and character == "@" and index + 2 < length and (source[index + 1] == "\"" or source[index + 1] == "'") and source[index + 2] == "\n":
			# PowerShell here-string 开头 @" 或 @' 后必须紧跟换行，满足条件时跳过整个字符串。
			here_quote = source[index + 1]
			index += 3
			continue
		index += 1
	return comments


func _contains_han(text: String) -> bool:
	# 判断一段文字是否含汉字：覆盖扩展 A 区、基本区、兼容汉字区与扩展 B 及以后区段（如“𠀀”）。
	for index in text.length():
		var code_point: int = text.unicode_at(index)
		if (code_point >= 0x3400 and code_point <= 0x4DBF) or (code_point >= 0x4E00 and code_point <= 0x9FFF) or (code_point >= 0xF900 and code_point <= 0xFAFF) or (code_point >= 0x20000 and code_point <= 0x2FA1F):
			return true
	return false


func _surface_vertices(mesh: ArrayMesh, surface_index: int) -> PackedVector3Array:
	# 读取指定 surface 的顶点数组；surface 不存在或没有顶点时返回空数组，方便调用方统一判空。
	if mesh == null or surface_index < 0 or surface_index >= mesh.get_surface_count():
		return PackedVector3Array()
	var arrays: Array = mesh.surface_get_arrays(surface_index)
	if arrays.size() <= Mesh.ARRAY_VERTEX or arrays[Mesh.ARRAY_VERTEX] == null:
		return PackedVector3Array()
	var result: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	return result


func _skip_scene_items(reason: String) -> void:
	# 主场景不可用时，把依赖场景的 15 个检查项逐项记为失败并写明“未执行”，保证汇总仍为 20 项、退出码非零。
	for item in SCENE_ITEMS:
		_skip(str(item[0]), str(item[1]), reason)


func _skip(item_id: String, title: String, reason: String) -> void:
	# 记录一项未执行的检查：与失败同等计数，避免主场景坏掉时因“没有失败行”而误判通过。
	_failed += 1
	print("[失败] %s %s | 未执行：%s" % [item_id, title, reason])


func _check(condition: bool, item_id: String, title: String, detail: String) -> void:
	# 记录一项检查结果：通过或失败都计入对应计数并立即打印一行，最终由 _finish() 按失败数决定退出码。
	if condition:
		_passed += 1
		print("[通过] %s %s | %s" % [item_id, title, detail])
	else:
		_failed += 1
		print("[失败] %s %s | %s" % [item_id, title, detail])


func _finish() -> void:
	# 汇总并释放场景：仅当零失败且恰好执行了 20 项时才以 0 退出，其余情况一律返回 1。
	var total: int = _passed + _failed
	print("[验收汇总] 通过 %d 项，失败 %d 项，共 %d 项（应检查 %d 项）。" % [_passed, _failed, total, TOTAL_ITEMS])
	if _failed == 0 and total == TOTAL_ITEMS:
		print("[验收结论] 通过：%d 项独立检查全部通过。" % total)
	else:
		print("[验收结论] 未通过：请查看上方带 [失败] 的行。")
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	await process_frame
	quit(0 if _failed == 0 and total == TOTAL_ITEMS else 1)
