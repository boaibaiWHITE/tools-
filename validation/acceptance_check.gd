extends SceneTree
## 独立验收脚本 v2：不调用、不复述 scripts/verify_terrain.gd 的结论，而是用本脚本内置的 v2 设计常量重新加载并测量主场景。
## 覆盖范围：128×128 柏林噪声网格与高度格点量化（锚定 1 的等差格点、负值、向内取整、无格点降级、上下限交换）、
## 负高度底座/切面、独立 4 邻域 BFS 湖泊与透明青色水体方盒、种子系统（可复现/修改/随机/非法与边界文本安全预检）、日照三滑杆只改 Sun、
## 高度 UI 联动、拖动热路径稳定与不重算取景、松手后 0.22 秒平滑过渡（settling）、转台整圈 24 方向取景、滚轮缩放/重置、
## 控制面板布局与 1280×720 适配、全工程脚本中文注释审计，以及 README/docs/截图/验收记录一致性。
## 运行方式（在工程目录执行）：<Godot 4.8 可执行文件> --headless --path . --script res://validation/acceptance_check.gd
## 一键运行：validation/run_acceptance.ps1（自动定位 Godot 4.8 并原样返回本脚本退出码）。
## 退出码：0 = 全部 45 项通过；1 = 至少一项失败（输出中带 [失败] 的行即失败原因）。

## 被验收的主场景路径；与 README、project.godot 中的记录保持一致。
const MAIN_SCENE_PATH: String = "res://scenes/main.tscn"

# ===== v2 地形设计规格（独立写死，不从实现字段复制期望值） =====
## 网格规格：每边 128 个顶点、64 米边长 → 16,384 顶点、127×127 单元格、32,258 三角形。
const DESIGN_SIDE: int = 128
const DESIGN_SIZE_M: float = 64.0
## 高度格点规格：锚定 1、默认间隔 1、默认范围 -4..11 → 16 个格点；间隔 2 时默认范围内得到奇数序列。
const DESIGN_ANCHOR_M: float = 1.0
const DESIGN_MAX_HEIGHT_M: float = 11.0
const DESIGN_MIN_HEIGHT_M: float = -4.0
const DESIGN_INTERVAL: int = 1
const EXPECTED_DEFAULT_LEVELS := [-4.0, -3.0, -2.0, -1.0, 0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0]
## 间隔 2 场景（最高 10.4 / 最低 -3.2）：端点向内取整后得到 -3,-1,1,3,5,7,9 共 7 个格点。
const EXPECTED_STEP2_LEVELS := [-3.0, -1.0, 1.0, 3.0, 5.0, 7.0, 9.0]
## 无合法格点场景（最高 1.2 / 最低 1.8 / 间隔 2）：范围内无奇数格点 → 降级为范围中点 1.5 的常数平面。
const EXPECTED_FALLBACK_HEIGHT_M: float = 1.5
## 上下限交换场景（最高 -1 / 最低 5 / 间隔 1）：按 -1..5 处理，得到 -1..5 共 7 个整数格点。
const EXPECTED_SWAP_LEVELS := [-1.0, 0.0, 1.0, 2.0, 3.0, 4.0, 5.0]
## 正高度场景（最高 5 / 最低 1 / 间隔 1）：得到 1..5 共 5 个格点，不应产生任何负高度或湖泊。
const EXPECTED_POSITIVE_ONLY_LEVELS := [1.0, 2.0, 3.0, 4.0, 5.0]
## 默认种子、噪声频率、FBm 层数与增益/倍率：与默认 2 个湖泊、2,446 个负高度顶点一一对应。
const DESIGN_SEED: int = 20261227
const DESIGN_FREQUENCY: float = 0.026
const DESIGN_OCTAVES: int = 3
const DESIGN_GAIN: float = 0.5
const DESIGN_LACUNARITY: float = 2.0
## 默认生成结果的独立期望：2,446 个负高度顶点，2 个 4 邻域连通湖泊，按发现顺序为 2,409 与 37 个顶点。
const EXPECTED_DEFAULT_NEGATIVE_VERTICES: int = 2446
const EXPECTED_DEFAULT_LAKE_SIZES := [2409, 37]
const EXPECTED_DEFAULT_LAKE_COUNT: int = 2
## 网格线、底座与水体设计规格。
const DESIGN_WIRE_LIFT_M: float = 0.06
const MAJOR_LIFT_EXTRA_M: float = 0.02
const DESIGN_MAJOR_STEP: int = 8
const DESIGN_PLINTH_RIM_M: float = 0.45
const DESIGN_PLINTH_THICKNESS_M: float = 1.0
const DESIGN_WATER_LEVEL_M: float = 0.0
const DESIGN_WATER_MARGIN_M: float = 0.05
const DESIGN_WATER_COLOR := Color(0.04, 0.68, 0.82, 0.42)
## 由网格规格推导的数量：16,384 顶点、16,129 单元格、32,258 三角形；不从实现方统计字段读取期望值。
const EXPECTED_VERTEX_COUNT: int = DESIGN_SIDE * DESIGN_SIDE
const EXPECTED_CELL_COUNT: int = (DESIGN_SIDE - 1) * (DESIGN_SIDE - 1)
const EXPECTED_TRIANGLE_COUNT: int = EXPECTED_CELL_COUNT * 2
## 默认取景点数量：16,384 个抬升地表顶点 + 8 个底座角点 + 2 个湖泊 × 8 个水体盒角点 = 16,408。
const EXPECTED_DEFAULT_FIT_POINT_COUNT: int = EXPECTED_VERTEX_COUNT + 8 + EXPECTED_DEFAULT_LAKE_COUNT * 8

# ===== 相机、面板与交互设计规格 =====
## 主相机与内容区取景默认值（这些值也在第 05 项中逐项断言）。
const DEFAULT_YAW_DEG: float = 40.0
const DEFAULT_PITCH_DEG: float = 34.0
const DEFAULT_ZOOM_FACTOR: float = 1.0
const VIEW_FILL_RATIO: float = 0.86
const UI_CONTENT_FILL_RATIO: float = 0.92
const DRAG_SENSITIVITY: float = 0.22
const TURNTABLE_SPEED_DEG: float = 8.0
const ZOOM_STEP_FACTOR: float = 0.9
const ZOOM_LIMITS := Vector2(0.45, 2.1)
## 面板布局常量：展开宽 336、折叠宽 204、屏幕边距 20、与地形安全间隙 16、左留白 24、上留白 18、底部为提示条预留 72。
const PANEL_EXPANDED_WIDTH_PX: float = 336.0
const PANEL_COLLAPSED_WIDTH_PX: float = 204.0
const PANEL_EDGE_MARGIN_PX: float = 20.0
const PANEL_RIGHT_GAP_PX: float = 16.0
const CONTENT_LEFT_MARGIN_PX: float = 24.0
const CONTENT_TOP_MARGIN_PX: float = 18.0
const CONTENT_BOTTOM_RESERVE_PX: float = 72.0
const EXPANDED_RESERVED_PX: float = PANEL_EXPANDED_WIDTH_PX + PANEL_EDGE_MARGIN_PX + PANEL_RIGHT_GAP_PX
const COLLAPSED_RESERVED_PX: float = PANEL_COLLAPSED_WIDTH_PX + PANEL_EDGE_MARGIN_PX + PANEL_RIGHT_GAP_PX
## 种子与 UI 控件范围/默认值：与 control_panel.gd 的公开常量对应，在验收中重新写死以便发现漂移。
const SEED_MIN_VALUE: int = 0
const SEED_MAX_VALUE: int = 2147483647
const HEIGHT_LIMIT_M: float = 50.0
const HEIGHT_INPUT_STEP_M: float = 0.1
const INTERVAL_MIN_VALUE: int = 1
const INTERVAL_MAX_VALUE: int = 20
const SUN_INTENSITY_MIN: float = 0.0
const SUN_INTENSITY_MAX: float = 4.0
const SUN_INTENSITY_STEP: float = 0.05
const SUN_ELEVATION_MIN_DEG: float = 0.0
const SUN_ELEVATION_MAX_DEG: float = 85.0
const SUN_ELEVATION_STEP_DEG: float = 1.0
const SUN_AZIMUTH_MIN_DEG: float = 0.0
const SUN_AZIMUTH_MAX_DEG: float = 360.0
const SUN_AZIMUTH_STEP_DEG: float = 1.0
const DEFAULT_SUN_INTENSITY: float = 1.5
const DEFAULT_SUN_ELEVATION_DEG: float = 40.0
const DEFAULT_SUN_AZIMUTH_DEG: float = 312.0
## 场景 UI 提示条的约定文案：第 04 项要求运行时文字与它逐字一致。
const EXPECTED_HINT_TEXT: String = "左键拖动：环绕视角    滚轮：缩放    R/右键：重置视角    空格：自动旋转    Esc：退出"
## 松手后平滑过渡的默认时长（秒）：与 main.gd 的 release_settle_duration_sec 默认值一致，由第 05 项核对。
const RELEASE_SETTLE_DURATION_SEC: float = 0.22

# ===== 校验参数、窗口与截图/文档期望 =====
## 无头验收视口：先按工程默认 1600×900 测量，再临时切到 1280×720 验证适配后恢复。
const VIEWPORT_SIZE := Vector2i(1600, 900)
const SMALL_VIEWPORT_SIZE := Vector2i(1280, 720)
## 数值容差：高度复算只留浮点误差，几何位置 2 毫米，NDC 越界判定 0.002。
const HEIGHT_TOLERANCE_M: float = 0.0002
const PLACEMENT_TOLERANCE_M: float = 0.0005
const GEOMETRY_TOLERANCE_M: float = 0.002
const NDC_EPSILON: float = 0.002
## 拖动热路径：400 次 motion 事件（分 4 帧、每帧 100 次），仅计时同步事件投递循环。
## 250 ms 只是防止量级退化的宽门槛（v1 基线约 7.5 秒），不是性能评分；主性能证据是 README 中同 harness 的 v1/v2 对比。
const DRAG_EVENT_COUNT: int = 400
const DRAG_EVENTS_PER_FRAME: int = 100
const DRAG_RELATIVE_STEP := Vector2(0.5, -0.25)
const DRAG_BUDGET_MS: float = 250.0
## 期望的自检与统计事实：实现方自检 61 项、审计 scripts/ 下 6 个 .gd 共 606 条注释；全工程 8 个脚本（含本脚本与一键包装）。
const EXPECTED_SELF_CHECK_ITEMS: int = 61
const EXPECTED_TOTAL_ITEMS: int = 45
const EXPECTED_TOTAL_SCRIPTS: int = 8
const EXPECTED_SCRIPTS_DIR_GD: int = 6
const EXPECTED_SCRIPTS_DIR_COMMENTS: int = 606
const EXPECTED_PS1_COMMENTS: int = 13
## 工程必备文件与截图：v2 新增 control_panel.gd / benchmark_performance.gd，以及由 lead 维护的 docs/acceptance-feedback-v2.md。
## 截图只按“PNG 签名 + 预期尺寸 + 可解析”检查；字节数与 SHA-256 只打印作为来源记录，不参与通过判定（渲染像素可能有微小随机差异）。
const REQUIRED_FILES := [
	"project.godot", "scenes/main.tscn", "scripts/main.gd", "scripts/terrain_generator.gd",
	"scripts/control_panel.gd", "scripts/verify_terrain.gd", "scripts/capture_screenshot.gd",
	"scripts/benchmark_performance.gd", "screenshots/.gdignore", "screenshots/terrain_white_model.png",
	"screenshots/terrain_white_model_ui.png", "screenshots/terrain_white_model_low_angle.png",
	"README.md", "docs/visual-review.md", "docs/qa-report.md", "docs/acceptance-feedback-v2.md",
	"validation/acceptance_check.gd", "validation/run_acceptance.ps1", ".gitignore",
]
## 三张截图的预期尺寸（像素）；不记录期望字节数或 SHA-256（真实窗口重渲染可能产生少量像素差异，不保证逐字节复现）。
const SCREENSHOT_SPECS := [
	["screenshots/terrain_white_model.png", 1920, 1080],
	["screenshots/terrain_white_model_ui.png", 1600, 900],
	["screenshots/terrain_white_model_low_angle.png", 1920, 1080],
]
## README 必须出现的关键事实：覆盖版本、入口、操作、网格与噪声参数、格点/湖泊/UI 术语、自检与验收命令、截图与说明链接。
const README_REQUIRED_TOKENS := [
	"Godot 4.8", "res://scenes/main.tscn", "F5", "128×128", "127×127", "16,384", "16,129", "32,258",
	"TYPE_PERLIN", "FRACTAL_FBM", "20261227", "0.026", "3 层", "锚定 1", "最高高度", "最低高度",
	"变化值间隔", "随机种子", "日照强度", "日照高度", "日照方向", "4 邻域", "水位", "青色",
	"2,446", "2,409", "37 个", "1280×720", "control_panel.gd", "benchmark_performance.gd",
	"verify_terrain.gd", "acceptance_check.gd", "run_acceptance.ps1",
	"screenshots/terrain_white_model.png", "screenshots/terrain_white_model_ui.png",
	"screenshots/terrain_white_model_low_angle.png", "左键拖动", "右键", "滚轮", "空格", "Esc",
	"R/右键：重置视角", "已知限制", "6 个 `.gd`", "606 条", "61 项", "docs/acceptance-feedback-v2.md",
	"release_settle_duration_sec", "0.22 秒", "settling", "98765",
]
## 依赖主场景的检查项（编号 04–43）：主场景不可用时逐项记为失败并注明“未执行”，保证汇总恒为 45 项。
const SCENE_ITEMS := [
	["04", "默认展示与中文操作提示"], ["05", "核心设计与相机参数默认值"], ["06", "噪声类型与分形参数"],
	["07", "地表网格规模"], ["08", "单元格与三角形数量"], ["09", "单元格拆分与索引范围"],
	["10", "顶点排布与地形尺寸"], ["11", "格点量化逐顶点复算"], ["12", "默认高度格点与范围"],
	["13", "统计字段一致性"], ["14", "顶点法线与正面绕序"], ["15", "网格线层次与抬升"],
	["16", "白模材质与投影分工"], ["17", "负高度底座适配"], ["18", "切面侧壁与顶/底计数"],
	["19", "取景点组成（地表+底座+水体）"], ["20", "种子可复现（同种子重复生成）"],
	["21", "种子修改：UI 改值、重建并恢复"], ["22", "随机种子按钮"], ["23", "种子文本提交：非法恢复与合法生效"],
	["24", "日照滑杆控件、范围与初始映射"], ["25", "日照滑杆只改 Sun、不重建不重算取景"],
	["26", "高度输入控件与默认值"], ["27", "高度间隔 2 与端点向内取整"], ["28", "无合法格点降级常数平面"],
	["29", "正高度区间清空水体且重建不残留"], ["30", "最低高于最高交换与提示"], ["31", "高度恢复默认后完全复现"],
	["32", "湖泊独立 4 邻域 BFS 与记录"], ["33", "湖泊方盒几何、顶/底面与覆盖"], ["34", "水体青色透明材质与共用"],
	["35", "拖动热路径：锁定、每帧合并、不重算取景与量级检查"], ["36", "拖动释放平滑过渡（settling）与无裁切"],
	["37", "转台：整圈 24 方向一次性取景、逐帧只改角度"], ["38", "滚轮缩放 O(1) 与 R/右键重置"],
	["39", "控制面板布局与控件（1600×900）"], ["40", "界面可见时内容区取景独立核算"],
	["41", "面板折叠/展开联动取景"], ["42", "隐藏/显示界面与铺满取景"], ["43", "1280×720 适配与恢复"],
]

## 通过项数与失败项数，最终由 _finish() 汇总并决定退出码。
var _passed: int = 0
var _failed: int = 0

# ===== 场景与节点引用 =====
var _main: Node = null
var _terrain: Node3D = null
var _surface: MeshInstance3D = null
var _wire: MeshInstance3D = null
var _plinth: Node3D = null
var _water_root: Node3D = null
var _camera: Camera3D = null
var _sun: DirectionalLight3D = null
var _fill: DirectionalLight3D = null
var _world_env: WorldEnvironment = null
var _ui_layer: CanvasLayer = null
var _hint_area: Control = null
var _hint_panel: PanelContainer = null
var _hint_label: Label = null
var _panel: Control = null
var _body_box: VBoxContainer = null
var _title_label: Label = null
var _collapse_button: Button = null
var _seed_spin: SpinBox = null
var _seed_line: LineEdit = null
var _random_button: Button = null
var _seed_status_label: Label = null
var _max_spin: SpinBox = null
var _min_spin: SpinBox = null
var _interval_spin: SpinBox = null
var _apply_height_button: Button = null
var _height_status_label: Label = null
var _water_status_label: Label = null
var _sun_strength_slider: HSlider = null
var _sun_elevation_slider: HSlider = null
var _sun_azimuth_slider: HSlider = null
var _sun_strength_value: Label = null
var _sun_elevation_value: Label = null
var _sun_azimuth_value: Label = null

# ===== 当前网格数组与默认基线快照 =====
var _vertices := PackedVector3Array()
var _indices := PackedInt32Array()
var _heights := PackedFloat32Array()
var _default_heights := PackedFloat32Array()
var _default_vertices_hash: int = 0
var _default_lake_signature: String = ""


func _initialize() -> void:
	# 场景树主循环初始化阶段不能等待帧信号，因此把验收流程推迟到下一帧再启动。
	_run.call_deferred()


func _run() -> void:
	# 先把无头窗口设成 1600×900，再加载主场景，使 UI 布局与相机取景和真实默认窗口一致。
	root.size = VIEWPORT_SIZE
	await process_frame
	_check_engine_version()
	_check_project_settings()
	var scene_ready: bool = false
	var packed := load(MAIN_SCENE_PATH) as PackedScene
	if packed == null:
		_check(false, "03", "主场景加载与关键节点", "无法加载主场景 %s，场景相关检查均无法执行。" % MAIN_SCENE_PATH)
	else:
		_main = packed.instantiate()
		if _main == null:
			_check(false, "03", "主场景加载与关键节点", "主场景实例化返回空值，场景相关检查均无法执行。")
		else:
			root.add_child(_main)
			# 等待三帧：Terrain 生成网格/底座/水体，ControlPanel 搭建控件，Main 完成首次合并取景与状态同步。
			for _frame in 3:
				await process_frame
			scene_ready = _inspect_scene_tree()
			if not scene_ready:
				_skip_scene_items("主场景关键节点或控件缺失")
	if scene_ready:
		_refresh_arrays()
		_capture_default_snapshot()
		_check_default_presentation()
		_check_core_parameters()
		_check_noise_configuration()
		_check_surface_mesh()
		_check_cells_and_triangles()
		_check_cell_split_and_indices()
		_check_vertex_placement()
		_check_lattice_recomputation()
		_check_default_lattice_and_range()
		_check_statistics_consistency()
		_check_normals_and_winding()
		_check_wire_grid()
		_check_materials_and_shadows()
		_check_base_negative()
		_check_skirt_and_plinth_counts()
		_check_fit_points_composition()
		await _check_seed_reproducible()
		await _check_seed_change_ui()
		await _check_random_seed_ui()
		await _check_seed_text_editing()
		_check_sun_controls_initial()
		await _check_sun_changes_only_sun()
		_check_height_controls_defaults()
		await _check_height_interval_two()
		await _check_height_fallback()
		await _check_positive_only_clears_water()
		await _check_height_swap()
		await _check_height_restore_default()
		_check_lakes_bfs_default()
		_check_lake_boxes_default()
		_check_water_material()
		await _check_drag_hot_path_and_release()
		await _check_turntable()
		await _check_zoom_and_reset()
		_check_panel_layout_default()
		_check_visible_content_framing()
		await _check_panel_collapse()
		await _check_ui_visibility()
		await _check_small_window()
	# 注释审计与结构/文档检查不依赖场景，即使主场景失败也会执行，方便一次看到全部问题。
	_audit_all_scripts()
	_check_structure_and_docs()
	await _finish()


func _check_engine_version() -> void:
	# 读取引擎真实版本信息；验收门槛为 Godot 4.8，不满足时后续数值不再代表目标版本的行为。
	var version: Dictionary = Engine.get_version_info()
	var major: int = int(version.get("major", 0))
	var minor: int = int(version.get("minor", 0))
	var patch: int = int(version.get("patch", 0))
	var version_string: String = str(version.get("string", "未知"))
	_check(major == 4 and minor == 8, "01", "引擎版本", "实际运行的引擎版本为 %s（主版本 %d、次版本 %d、补丁 %d）；验收门槛为 Godot 4.8。" % [version_string, major, minor, patch])


func _check_project_settings() -> void:
	# 核对 project.godot 的入口、窗口、渲染器与 v2 降级档位：2× MSAA、关闭屏幕空间 AA、方向光阴影图 2048。
	var main_setting: String = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	var viewport_width: int = int(ProjectSettings.get_setting("display/window/size/viewport_width", 0))
	var viewport_height: int = int(ProjectSettings.get_setting("display/window/size/viewport_height", 0))
	var render_method: String = str(ProjectSettings.get_setting("rendering/renderer/rendering_method", ""))
	var features_value: Variant = ProjectSettings.get_setting("application/config/features", PackedStringArray())
	var features: PackedStringArray = PackedStringArray(features_value) if features_value is PackedStringArray else PackedStringArray()
	var msaa_mode: int = int(ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d", -1))
	var ssaa_mode: int = int(ProjectSettings.get_setting("rendering/anti_aliasing/quality/screen_space_aa", -1))
	var shadow_atlas_size: int = int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 0))
	var main_file_exists: bool = FileAccess.file_exists(MAIN_SCENE_PATH)
	var ok: bool = main_setting == MAIN_SCENE_PATH and main_file_exists and viewport_width == 1600 and viewport_height == 900 and render_method == "forward_plus" and features.has("4.8") and features.has("Forward Plus") and msaa_mode == Viewport.MSAA_2X and ssaa_mode == Viewport.SCREEN_SPACE_AA_DISABLED and shadow_atlas_size == 2048
	_check(ok, "02", "工程配置与主场景入口", "主场景入口 %s（存在=%s），默认窗口 %d×%d，渲染方法 %s，特性 %s；MSAA 档位=%d（期望 %d=2×），屏幕空间 AA=%d（期望 %d=关闭），方向光阴影图=%d（期望 2048）。" % [main_setting, str(main_file_exists), viewport_width, viewport_height, render_method, str(features), msaa_mode, Viewport.MSAA_2X, ssaa_mode, Viewport.SCREEN_SPACE_AA_DISABLED, shadow_atlas_size])


func _find_panel_control(control_name: String) -> Control:
	# 在控制面板子树中按名称查找控件；找不到时返回 null，由调用方记入问题清单。
	if _panel == null:
		return null
	return _panel.find_child(control_name, true, false) as Control


func _inspect_scene_tree() -> bool:
	# 核对静态节点、三个核心脚本挂载、运行时几何/水体节点与全部关键 UI 控件；收集问题后统一给出 03 项结论。
	var main_script: Script = _main.get_script() as Script
	var terrain_node: Node = _main.get_node_or_null("Terrain")
	_terrain = terrain_node as Node3D
	var terrain_script: Script = (terrain_node.get_script() as Script) if terrain_node != null else null
	var panel_node: Node = _main.get_node_or_null("UI/PanelArea/ControlPanel")
	_panel = panel_node as Control
	var panel_script: Script = (panel_node.get_script() as Script) if panel_node != null else null
	_ui_layer = _main.get_node_or_null("UI") as CanvasLayer
	_hint_area = _main.get_node_or_null("UI/HintArea") as Control
	_hint_panel = _main.get_node_or_null("UI/HintArea/HintPanel") as PanelContainer
	_hint_label = _main.get_node_or_null("UI/HintArea/HintPanel/HintLabel") as Label
	_world_env = _main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	_sun = _main.get_node_or_null("Sun") as DirectionalLight3D
	_fill = _main.get_node_or_null("FillLight") as DirectionalLight3D
	_camera = _main.get_node_or_null("Camera3D") as Camera3D
	if terrain_node != null:
		_surface = terrain_node.get("surface_instance") as MeshInstance3D
		_wire = terrain_node.get("wire_instance") as MeshInstance3D
		_plinth = terrain_node.get("plinth_root") as Node3D
		_water_root = terrain_node.get("water_root") as Node3D
	if _panel != null:
		_title_label = _find_panel_control("TitleLabel") as Label
		_collapse_button = _find_panel_control("CollapseButton") as Button
		_body_box = _find_panel_control("BodyVBox") as VBoxContainer
		_seed_spin = _find_panel_control("SeedSpin") as SpinBox
		_random_button = _find_panel_control("RandomSeedButton") as Button
		_seed_status_label = _find_panel_control("SeedStatusLabel") as Label
		_max_spin = _find_panel_control("MaxHeightSpin") as SpinBox
		_min_spin = _find_panel_control("MinHeightSpin") as SpinBox
		_interval_spin = _find_panel_control("IntervalSpin") as SpinBox
		_apply_height_button = _find_panel_control("ApplyHeightButton") as Button
		_height_status_label = _find_panel_control("HeightStatusLabel") as Label
		_water_status_label = _find_panel_control("WaterStatusLabel") as Label
		_sun_strength_slider = _find_panel_control("SunStrengthSlider") as HSlider
		_sun_elevation_slider = _find_panel_control("SunElevationSlider") as HSlider
		_sun_azimuth_slider = _find_panel_control("SunAzimuthSlider") as HSlider
		_sun_strength_value = _find_panel_control("SunStrengthValue") as Label
		_sun_elevation_value = _find_panel_control("SunElevationValue") as Label
		_sun_azimuth_value = _find_panel_control("SunAzimuthValue") as Label
		if _seed_spin != null:
			_seed_line = _seed_spin.get_line_edit()
	var problems := PackedStringArray()
	if not (_main is Node3D) or _main.name != "Main":
		problems.append("根节点不是名为 Main 的 Node3D")
	if main_script == null or main_script.resource_path != "res://scripts/main.gd":
		problems.append("Main 未挂载 scripts/main.gd")
	if _terrain == null or terrain_script == null or terrain_script.resource_path != "res://scripts/terrain_generator.gd":
		problems.append("Terrain 缺失或未挂载 scripts/terrain_generator.gd")
	if _panel == null or panel_script == null or panel_script.resource_path != "res://scripts/control_panel.gd":
		problems.append("UI/PanelArea/ControlPanel 缺失或未挂载 scripts/control_panel.gd")
	if _world_env == null or _world_env.environment == null:
		problems.append("WorldEnvironment 缺失或没有 Environment")
	if _sun == null or _fill == null:
		problems.append("Sun 或 FillLight 不是 DirectionalLight3D")
	if _camera == null:
		problems.append("Camera3D 缺失")
	if _ui_layer == null or _hint_area == null or _hint_panel == null or _hint_label == null:
		problems.append("UI/HintArea/HintPanel/HintLabel 节点链不完整")
	if _surface == null or _wire == null or _plinth == null or _water_root == null:
		problems.append("Terrain 运行时子节点 Surface/Wireframe/Plinth/Water 未全部创建")
	if _title_label == null or _collapse_button == null or _body_box == null:
		problems.append("面板标题、折叠按钮或主体容器缺失")
	if _seed_spin == null or _seed_line == null or _random_button == null or _seed_status_label == null:
		problems.append("种子输入框、随机按钮或种子状态标签缺失")
	if _max_spin == null or _min_spin == null or _interval_spin == null or _apply_height_button == null or _height_status_label == null or _water_status_label == null:
		problems.append("高度输入/应用按钮/高度或水体状态标签缺失")
	if _sun_strength_slider == null or _sun_elevation_slider == null or _sun_azimuth_slider == null or _sun_strength_value == null or _sun_elevation_value == null or _sun_azimuth_value == null:
		problems.append("三组日照滑杆或数值标签缺失")
	var ok: bool = problems.is_empty()
	var detail: String = "Main(Node3D + main.gd)、Terrain(Node3D + terrain_generator.gd)、ControlPanel(PanelContainer + control_panel.gd)、WorldEnvironment、Sun、FillLight、Camera3D、提示条节点链、Terrain 运行时子节点 Surface/Wireframe/Plinth/Water，以及全部种子/高度/日照/状态/折叠控件均存在且挂载正确。"
	if not ok:
		detail = "缺失或异常：" + "；".join(problems)
	_check(ok, "03", "主场景加载与关键节点", detail)
	return ok


func _refresh_arrays() -> void:
	# 重新读取当前地表网格数组与高度数组；每次地形重建后调用，保证后续断言针对最新状态。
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


func _capture_default_snapshot() -> void:
	# 记录默认状态的基线：高度数组、顶点哈希与湖泊签名，供后续“同种子/恢复默认”逐项比较。
	_default_heights = _heights.duplicate()
	_default_vertices_hash = hash(_vertices)
	_default_lake_signature = _lake_signature(_terrain.get("water_records") as Array)


func _lake_signature(records: Array) -> String:
	# 把湖泊记录拼成可比较的字符串：编号、顶点数、索引哈希、最低/最高高度、方盒尺寸/中心与包围范围都计入。
	var parts := PackedStringArray()
	for record in records:
		var lake: Dictionary = record
		var box_size: Vector3 = lake.get("box_size_m", Vector3.ZERO)
		var box_center: Vector3 = lake.get("box_center_m", Vector3.ZERO)
		var bounds_min: Vector3 = lake.get("box_bounds_min_m", Vector3.ZERO)
		var bounds_max: Vector3 = lake.get("box_bounds_max_m", Vector3.ZERO)
		parts.append("#%d|n=%d|idx=%d|h=%.5f~%.5f|size=%.5f,%.5f,%.5f|center=%.5f,%.5f,%.5f|min=%.5f,%.5f,%.5f|max=%.5f,%.5f,%.5f" % [int(lake.get("lake_number", -1)), int(lake.get("vertex_count", -1)), hash(lake.get("vertex_indices", PackedInt32Array())), float(lake.get("min_height_m", 0.0)), float(lake.get("max_height_m", 0.0)), box_size.x, box_size.y, box_size.z, box_center.x, box_center.y, box_center.z, bounds_min.x, bounds_min.y, bounds_min.z, bounds_max.x, bounds_max.y, bounds_max.z])
	return ";".join(parts)


func _heights_equal(first: PackedFloat32Array, second: PackedFloat32Array) -> bool:
	# 逐项比较两组高度：长度一致且最大绝对差不超过 1e-6 米（同一确定性计算应当逐项相同）。
	if first.size() != second.size():
		return false
	for index in first.size():
		if absf(first[index] - second[index]) > 1e-6:
			return false
	return true


func _heights_differ_count(first: PackedFloat32Array, second: PackedFloat32Array) -> int:
	# 统计两组高度中差异超过 1e-6 米的顶点数量：用于确认修改种子/高度后地形确实发生了变化。
	var count: int = 0
	for index in mini(first.size(), second.size()):
		if absf(first[index] - second[index]) > 1e-6:
			count += 1
	return count


func _expected_levels(low_height: float, high_height: float, interval: int) -> PackedFloat32Array:
	# 按 v2 规格独立推导格点：格点 = 1 + k×间隔；范围先按大小排序，端点向内取整；无格点时降级为范围中点。
	var low: float = minf(low_height, high_height)
	var high: float = maxf(low_height, high_height)
	var step: float = float(maxi(interval, 1))
	var first_k: int = ceili((low - DESIGN_ANCHOR_M) / step - 1e-9)
	var last_k: int = floori((high - DESIGN_ANCHOR_M) / step + 1e-9)
	var levels := PackedFloat32Array()
	if first_k > last_k:
		levels.append((low + high) * 0.5)
		return levels
	for k in range(first_k, last_k + 1):
		levels.append(DESIGN_ANCHOR_M + float(k) * step)
	return levels


func _levels_equal(levels: PackedFloat32Array, expected: Array) -> bool:
	# 比较实际格点序列与期望的浮点数组：数量一致且逐项误差不超过 1e-4 米。
	if levels.size() != expected.size():
		return false
	for index in levels.size():
		if absf(levels[index] - float(expected[index])) > 1e-4:
			return false
	return true


func _lattice_errors(heights: PackedFloat32Array, levels: PackedFloat32Array, low_limit: float, high_limit: float) -> Dictionary:
	# 统计高度数组里不在格点集合（容差 1e-4）和越出允许范围（容差 1e-5）的顶点数量。
	var low: float = minf(low_limit, high_limit)
	var high: float = maxf(low_limit, high_limit)
	var lattice_errors: int = 0
	var range_errors: int = 0
	for height in heights:
		if height < low - 1e-5 or height > high + 1e-5:
			range_errors += 1
		var matched: bool = false
		for level in levels:
			if absf(height - level) <= 1e-4:
				matched = true
				break
		if not matched:
			lattice_errors += 1
	return {"lattice_errors": lattice_errors, "range_errors": range_errors}


func _height_array_summary(heights: PackedFloat32Array) -> Dictionary:
	# 计算高度数组（或顶点 Y）的最低、最高、均值与标准差，供范围/非平面与统计断言复用。
	var min_height: float = INF
	var max_height: float = -INF
	var total: float = 0.0
	var square_total: float = 0.0
	for height in heights:
		min_height = minf(min_height, height)
		max_height = maxf(max_height, height)
		total += height
		square_total += height * height
	var count: int = maxi(heights.size(), 1)
	var mean: float = total / float(count)
	var variance: float = maxf(square_total / float(count) - mean * mean, 0.0)
	return {"min": min_height, "max": max_height, "mean": mean, "std": sqrt(variance)}


func _surface_vertices(mesh: ArrayMesh, surface_index: int) -> PackedVector3Array:
	# 读取指定 surface 的顶点数组；surface 不存在或没有顶点时返回空数组，方便调用方统一判空。
	if mesh == null or surface_index < 0 or surface_index >= mesh.get_surface_count():
		return PackedVector3Array()
	var arrays: Array = mesh.surface_get_arrays(surface_index)
	if arrays.size() <= Mesh.ARRAY_VERTEX or arrays[Mesh.ARRAY_VERTEX] == null:
		return PackedVector3Array()
	var result: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	return result


func _camera_formula_error(state: Dictionary) -> Dictionary:
	# 独立核对相机是否按“注视点 + 朝向方向 × 取景距离 × 缩放倍率”摆放并始终看向注视点；返回位置误差与视向点积。
	var target: Vector3 = state["target"]
	var fit_distance: float = float(state["fit_distance"])
	var zoom_factor: float = float(state["zoom_factor"])
	var yaw_rad: float = deg_to_rad(float(state["yaw_deg"]))
	var pitch_rad: float = deg_to_rad(clampf(float(state["pitch_deg"]), 8.0, 80.0))
	var offset_dir := Vector3(sin(yaw_rad) * cos(pitch_rad), sin(pitch_rad), cos(yaw_rad) * cos(pitch_rad)).normalized()
	var expected_position: Vector3 = target + offset_dir * fit_distance * zoom_factor
	var position_error: float = _camera.global_position.distance_to(expected_position)
	var forward: Vector3 = -_camera.global_transform.basis.z
	var to_target: Vector3 = (target - _camera.global_position).normalized()
	return {"position_error": position_error, "look_dot": forward.dot(to_target)}


func _measure_fit(fit_points: PackedVector3Array, center: Vector2, half: Vector2) -> Dictionary:
	# 独立透视投影：把全部取景点变换到相机空间并换算 NDC，统计越出“内容区中心 ± 半宽高”的点数与最大越界量，
	# 同时换算出屏幕像素占用的最大 X 与最小/最大 Y，供“不遮挡面板/提示条”判断使用。
	var viewport_size: Vector2 = root.get_visible_rect().size
	var aspect: float = viewport_size.x / maxf(viewport_size.y, 1.0)
	var camera_inverse: Transform3D = _camera.global_transform.affine_inverse()
	var half_height_tan: float = tan(deg_to_rad(_camera.fov) * 0.5)
	var half_width_tan: float = half_height_tan * aspect
	var x_negative_limit: float = -half.x + center.x
	var x_positive_limit: float = half.x + center.x
	var y_negative_limit: float = -half.y + center.y
	var y_positive_limit: float = half.y + center.y
	var outside_count: int = 0
	var too_close_count: int = 0
	var max_excess: float = 0.0
	var max_x_px: float = 0.0
	var max_y_px: float = 0.0
	var min_y_px: float = INF
	var nearest_depth: float = INF
	var ndc_min_x: float = INF
	var ndc_max_x: float = -INF
	var ndc_min_y: float = INF
	var ndc_max_y: float = -INF
	for point in fit_points:
		var in_camera_space: Vector3 = camera_inverse * point
		var depth: float = -in_camera_space.z
		nearest_depth = minf(nearest_depth, depth)
		if depth <= _camera.near:
			too_close_count += 1
			continue
		var ndc_x: float = in_camera_space.x / (depth * half_width_tan)
		var ndc_y: float = in_camera_space.y / (depth * half_height_tan)
		ndc_min_x = minf(ndc_min_x, ndc_x)
		ndc_max_x = maxf(ndc_max_x, ndc_x)
		ndc_min_y = minf(ndc_min_y, ndc_y)
		ndc_max_y = maxf(ndc_max_y, ndc_y)
		var excess: float = maxf(maxf(ndc_x - x_positive_limit, x_negative_limit - ndc_x), maxf(ndc_y - y_positive_limit, y_negative_limit - ndc_y))
		max_excess = maxf(max_excess, excess)
		if excess > NDC_EPSILON:
			outside_count += 1
		var pixel_x: float = (ndc_x + 1.0) * 0.5 * viewport_size.x
		var pixel_y: float = (1.0 - ndc_y) * 0.5 * viewport_size.y
		max_x_px = maxf(max_x_px, pixel_x)
		max_y_px = maxf(max_y_px, pixel_y)
		min_y_px = minf(min_y_px, pixel_y)
	return {"outside": outside_count, "too_close": too_close_count, "max_excess": max_excess, "max_x_px": max_x_px, "max_y_px": max_y_px, "min_y_px": min_y_px, "nearest_depth": nearest_depth, "ndc_min_x": ndc_min_x, "ndc_max_x": ndc_max_x, "ndc_min_y": ndc_min_y, "ndc_max_y": ndc_max_y, "viewport_size": viewport_size}


func _expected_view_limits(viewport: Vector2, ui_visible: bool, reserved_right_px: float) -> Dictionary:
	# 按 v2 规格独立推导当前内容区：隐藏界面时整视口 ±0.86；显示界面时扣除右面板预留与底部提示区，用 0.92 填充率。
	if not ui_visible:
		return {"center": Vector2.ZERO, "half": Vector2(VIEW_FILL_RATIO, VIEW_FILL_RATIO)}
	var left_px: float = CONTENT_LEFT_MARGIN_PX
	var right_px: float = viewport.x - reserved_right_px
	var top_px: float = CONTENT_TOP_MARGIN_PX
	var bottom_px: float = viewport.y - CONTENT_BOTTOM_RESERVE_PX
	if right_px - left_px < 120.0 or bottom_px - top_px < 120.0:
		return {"center": Vector2.ZERO, "half": Vector2(VIEW_FILL_RATIO, VIEW_FILL_RATIO)}
	var center_px := Vector2((left_px + right_px) * 0.5, (top_px + bottom_px) * 0.5)
	var center := Vector2(center_px.x / viewport.x * 2.0 - 1.0, 1.0 - center_px.y / viewport.y * 2.0)
	var half := Vector2((right_px - left_px) / viewport.x * UI_CONTENT_FILL_RATIO, (bottom_px - top_px) / viewport.y * UI_CONTENT_FILL_RATIO)
	return {"center": center, "half": half}


func _view_state_matches(actual: Dictionary, expected: Dictionary, tolerance: float = 0.001) -> bool:
	# 比较主场景返回的内容区 NDC 中心/半宽高与独立推导值；任一超差即返回 false。
	var actual_center: Vector2 = actual["view_center_ndc"]
	var actual_half: Vector2 = actual["view_half_ndc"]
	var expected_center: Vector2 = expected["center"]
	var expected_half: Vector2 = expected["half"]
	return actual_center.distance_to(expected_center) <= tolerance and actual_half.distance_to(expected_half) <= tolerance


func _check_default_presentation() -> void:
	# 核对默认展示：主相机为当前相机、整个 UI（面板 + 提示条）可见，提示文字与约定文案逐字一致，面板初始展开。
	var hint_text: String = _hint_label.text if _hint_label != null else ""
	var hint_visible: bool = _ui_layer != null and _ui_layer.visible and _hint_area.is_visible_in_tree() and _hint_panel.is_visible_in_tree()
	var panel_visible: bool = _panel != null and _panel.is_visible_in_tree()
	var camera_current: bool = _camera != null and _camera.current
	var collapsed: bool = bool(_panel.call("is_collapsed")) if _panel != null else true
	var text_matches: bool = hint_text == EXPECTED_HINT_TEXT
	var ok: bool = hint_visible and panel_visible and camera_current and text_matches and not collapsed
	_check(ok, "04", "默认展示与中文操作提示", "Camera3D.current=%s；UI/面板/提示条可见=%s/%s/%s；面板初始折叠=%s（期望 false）；提示文字与约定文案逐字一致=%s；实际文字为“%s”。" % [str(camera_current), str(_ui_layer != null and _ui_layer.visible), str(panel_visible), str(hint_visible), str(collapsed), str(text_matches), hint_text])


func _check_core_parameters() -> void:
	# 逐项比对 16 个地形核心设计/底座/水体参数与 10 个主相机/UI/交互参数（共 26 个）；terrain 的 22 个导出中其余 6 个为颜色参数，
	# 不在本项做等值比对：water_color 由第 34 项按水体材质语义核验，第 16 项只按材质属性阈值核验地表明度、线条透明度、
	# 粗糙度、金属度、投影等，不逐一等值核验其余 5 个外观色。另核对场景静态默认值：环境（BG_SKY、环境光能量 0.42、
	# SSAO、Filmic、曝光 0.9）、Sun（暖色 R>G>B、能量 1.5、阴影开启且四分割）、FillLight（能量 0.28、冷色 B>G>R、不投影）
	# 与相机（current、FOV 34、near 0.5、far 800），以及松手平滑过渡默认时长 release_settle_duration_sec = 0.22 秒。
	var grid: int = int(_terrain.get("grid_vertices_per_side"))
	var size_m: float = float(_terrain.get("terrain_size_m"))
	var max_h: float = float(_terrain.get("max_height_m"))
	var min_h: float = float(_terrain.get("min_height_m"))
	var interval: int = int(_terrain.get("height_interval"))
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
	var water_margin: float = float(_terrain.get("water_bottom_margin_m"))
	var yaw: float = float(_main.get("default_yaw_deg"))
	var pitch: float = float(_main.get("default_pitch_deg"))
	var default_zoom: float = float(_main.get("default_zoom_factor"))
	var view_fill: float = float(_main.get("view_fill_ratio"))
	var ui_fill: float = float(_main.get("ui_content_fill_ratio"))
	var drag_sensitivity: float = float(_main.get("drag_sensitivity_deg_per_pixel"))
	var turntable_speed: float = float(_main.get("turntable_speed_deg_per_second"))
	var zoom_step: float = float(_main.get("zoom_step_factor"))
	var zoom_limit_values: Vector2 = _main.get("zoom_limits")
	var settle_duration: float = float(_main.get("release_settle_duration_sec"))
	var environment: Environment = _world_env.environment
	var env_ok: bool = environment != null and environment.background_mode == Environment.BG_SKY and environment.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR and absf(environment.ambient_light_energy - 0.42) <= 1e-6 and environment.ssao_enabled and environment.tonemap_mode == Environment.TONE_MAPPER_FILMIC and absf(environment.tonemap_exposure - 0.9) <= 1e-6
	var sun_color: Color = _sun.light_color
	var sun_static_ok: bool = sun_color.r > sun_color.g and sun_color.g > sun_color.b and absf(_sun.light_energy - 1.5) <= 1e-6 and _sun.shadow_enabled and _sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	var fill_color: Color = _fill.light_color
	var fill_static_ok: bool = fill_color.b > fill_color.g and fill_color.g > fill_color.r and absf(_fill.light_energy - 0.28) <= 1e-6 and not _fill.shadow_enabled and _sun.light_energy > _fill.light_energy
	var camera_static_ok: bool = _camera.current and absf(_camera.fov - 34.0) <= 1e-6 and absf(_camera.near - 0.5) <= 1e-6 and absf(_camera.far - 800.0) <= 1e-6
	var ok: bool = grid == DESIGN_SIDE and is_equal_approx(size_m, DESIGN_SIZE_M) and is_equal_approx(max_h, DESIGN_MAX_HEIGHT_M) and is_equal_approx(min_h, DESIGN_MIN_HEIGHT_M) and interval == DESIGN_INTERVAL and seed_value == DESIGN_SEED and absf(frequency - DESIGN_FREQUENCY) <= 1e-9 and octaves == DESIGN_OCTAVES and absf(gain - DESIGN_GAIN) <= 1e-9 and absf(lacunarity - DESIGN_LACUNARITY) <= 1e-9 and absf(wire_lift - DESIGN_WIRE_LIFT_M) <= 1e-9 and major_step == DESIGN_MAJOR_STEP and show_plinth and absf(rim - DESIGN_PLINTH_RIM_M) <= 1e-9 and absf(thickness - DESIGN_PLINTH_THICKNESS_M) <= 1e-9 and absf(water_margin - DESIGN_WATER_MARGIN_M) <= 1e-9 and is_equal_approx(yaw, DEFAULT_YAW_DEG) and is_equal_approx(pitch, DEFAULT_PITCH_DEG) and is_equal_approx(default_zoom, DEFAULT_ZOOM_FACTOR) and is_equal_approx(view_fill, VIEW_FILL_RATIO) and is_equal_approx(ui_fill, UI_CONTENT_FILL_RATIO) and is_equal_approx(drag_sensitivity, DRAG_SENSITIVITY) and is_equal_approx(turntable_speed, TURNTABLE_SPEED_DEG) and is_equal_approx(zoom_step, ZOOM_STEP_FACTOR) and zoom_limit_values.distance_to(ZOOM_LIMITS) <= 1e-9 and absf(settle_duration - RELEASE_SETTLE_DURATION_SEC) <= 1e-9 and env_ok and sun_static_ok and fill_static_ok and camera_static_ok
	_check(ok, "05", "核心设计与相机参数默认值", "地形 16 项：grid=%d、size=%.1f、max=%.1f、min=%.1f、interval=%d、seed=%d、freq=%.3f、octaves=%d、gain=%.2f、lacunarity=%.1f、wire_lift=%.2f、major_step=%d、show_plinth=%s、rim=%.2f、thickness=%.1f、water_margin=%.2f；主相机/UI/交互 10 项：yaw=%.1f、pitch=%.1f、default_zoom=%.2f、view_fill=%.2f、ui_fill=%.2f、drag=%.2f、turntable=%.1f、zoom_step=%.2f、zoom_limits=%s、release_settle=%.2f 秒。terrain 的 22 个导出中其余 6 个为颜色参数，不在本项等值比对：water_color 由第 34 项按水体材质语义核验，第 16 项只按材质阈值核验地表明度、线条透明度、粗糙度、金属度、投影等，不逐一等值核验其余 5 个外观色。场景静态值：Environment 背景模式=%d（BG_SKY=%d）、环境光能量=%.2f、环境光来源=%d（COLOR=%d）、SSAO=%s、Filmic=%s、曝光=%.2f；Sun 颜色=(%.2f, %.2f, %.2f)（暖色 R>G>B=%s）、能量=%.2f、阴影=%s、四分割（模式=%d，期望 %d）=%s；FillLight 能量=%.2f（低于主光=%s）、颜色=(%.2f, %.2f, %.2f)（冷色 B>G>R=%s）、投影=%s；Camera3D current=%s、FOV=%.1f、near=%.2f、far=%.0f（以上静态默认值核对通过=%s）。" % [grid, size_m, max_h, min_h, interval, seed_value, frequency, octaves, gain, lacunarity, wire_lift, major_step, str(show_plinth), rim, thickness, water_margin, yaw, pitch, default_zoom, view_fill, ui_fill, drag_sensitivity, turntable_speed, zoom_step, str(zoom_limit_values), settle_duration, environment.background_mode, Environment.BG_SKY, environment.ambient_light_energy, environment.ambient_light_source, Environment.AMBIENT_SOURCE_COLOR, str(environment.ssao_enabled), str(environment.tonemap_mode == Environment.TONE_MAPPER_FILMIC), environment.tonemap_exposure, sun_color.r, sun_color.g, sun_color.b, str(sun_color.r > sun_color.g and sun_color.g > sun_color.b), _sun.light_energy, str(_sun.shadow_enabled), _sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, str(_sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS), _fill.light_energy, str(_sun.light_energy > _fill.light_energy), fill_color.r, fill_color.g, fill_color.b, str(fill_color.b > fill_color.g and fill_color.g > fill_color.r), str(_fill.shadow_enabled), str(_camera.current), _camera.fov, _camera.near, _camera.far, str(env_ok and sun_static_ok and fill_static_ok and camera_static_ok)])


func _check_noise_configuration() -> void:
	# 读取实现记录的实际噪声类型并与引擎枚举比较；分形参数同时核对，高度来源是否真为 Perlin+FBm 由第 11 项复算验证。
	var used_type: int = int(_terrain.get("noise_type_used"))
	var perlin_enum: int = FastNoiseLite.TYPE_PERLIN
	var octaves: int = int(_terrain.get("fractal_octaves"))
	var gain: float = float(_terrain.get("fractal_gain"))
	var lacunarity: float = float(_terrain.get("fractal_lacunarity"))
	var frequency: float = float(_terrain.get("noise_frequency"))
	var ok: bool = used_type == perlin_enum and octaves == DESIGN_OCTAVES and absf(gain - DESIGN_GAIN) <= 1e-9 and absf(lacunarity - DESIGN_LACUNARITY) <= 1e-9 and absf(frequency - DESIGN_FREQUENCY) <= 1e-9
	_check(ok, "06", "噪声类型与分形参数", "terrain.noise_type_used=%d，与 FastNoiseLite.TYPE_PERLIN（枚举值 %d）一致；FBm 参数：octaves=%d、gain=%.2f、lacunarity=%.2f、frequency=%.3f。第 11 项会用独立 FastNoiseLite（TYPE_PERLIN + FRACTAL_FBM 同参数）重采样并按格点量化复算全部 16,384 个顶点。" % [used_type, perlin_enum, octaves, gain, lacunarity, frequency])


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


func _check_cell_split_and_indices() -> void:
	# 独立按设计规格枚举 127×127 个单元格：逐格核对 6 个索引的拆分方式与取值范围，并统计越界、错配的单元格数量。
	if _vertices.size() != EXPECTED_VERTEX_COUNT or _indices.size() != EXPECTED_TRIANGLE_COUNT * 3:
		_check(false, "09", "单元格拆分与索引范围", "顶点 %d 个、索引 %d 个与设计规模不符，无法逐格核对拆分；期望顶点 16,384、索引 96,774。" % [_vertices.size(), _indices.size()])
		return
	var split_mismatch_cells: int = 0
	var out_of_range_indices: int = 0
	var cells_per_side: int = DESIGN_SIDE - 1
	for iz in cells_per_side:
		for ix in cells_per_side:
			var a: int = iz * DESIGN_SIDE + ix
			var b: int = a + 1
			var c: int = a + DESIGN_SIDE + 1
			var d: int = a + DESIGN_SIDE
			var base: int = (iz * cells_per_side + ix) * 6
			# 期望拆分固定为 a→b→c 与 a→c→d：左上、右上、右下、左下。
			if _indices[base] != a or _indices[base + 1] != b or _indices[base + 2] != c or _indices[base + 3] != a or _indices[base + 4] != c or _indices[base + 5] != d:
				split_mismatch_cells += 1
			for offset in 6:
				var vertex_index: int = _indices[base + offset]
				if vertex_index < 0 or vertex_index >= EXPECTED_VERTEX_COUNT:
					out_of_range_indices += 1
	_check(split_mismatch_cells == 0 and out_of_range_indices == 0, "09", "单元格拆分与索引范围", "独立枚举 16,129 个单元格：按 a→b→c、a→c→d 拆分的错配 %d 格；96,774 个索引中越界 %d 个（有效范围 0..16,383）。" % [split_mismatch_cells, out_of_range_indices])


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
			var finite_ok: bool = is_finite(vertex.x) and is_finite(vertex.y) and is_finite(vertex.z)
			if not finite_ok or absf(vertex.x - expected_x) > PLACEMENT_TOLERANCE_M or absf(vertex.z - expected_z) > PLACEMENT_TOLERANCE_M:
				placement_errors += 1
	_check(placement_errors == 0, "10", "顶点排布与地形尺寸", "按设计常量复算：边长 %.1f m、每边 %d 个顶点 → 方格 128×128、顶点间距 %.6f m，X/Z 均覆盖 [-32, 32]；行主序 16,384 个顶点中错位或坐标非有限 %d 个（容差 %.4f m）。" % [DESIGN_SIZE_M, DESIGN_SIDE, cell_m, placement_errors, PLACEMENT_TOLERANCE_M])


func _check_lattice_recomputation() -> void:
	# 核心独立复核：用本脚本自己创建的 FastNoiseLite（TYPE_PERLIN、FRACTAL_FBM 与 v2 设计参数）重新采样每个顶点，
	# 把原始样本按本次样本极差归一化到 [0,1] 后四舍五入到最近格点序号，再与网格顶点实际 Y 逐一比较。
	if _vertices.size() != EXPECTED_VERTEX_COUNT:
		_check(false, "11", "格点量化逐顶点复算", "顶点数组 %d 个，不等于设计值 16,384，无法复算。" % _vertices.size())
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
	var levels: PackedFloat32Array = _expected_levels(DESIGN_MIN_HEIGHT_M, DESIGN_MAX_HEIGHT_M, DESIGN_INTERVAL)
	var level_count: int = levels.size()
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
	if raw_span > 1e-9 and level_count > 0:
		for vertex_index in _vertices.size():
			var normalized_t: float = (raw_values[vertex_index] - raw_min) / raw_span
			var level_index: int = 0
			if level_count > 1:
				level_index = clampi(roundi(normalized_t * float(level_count - 1)), 0, level_count - 1)
			var expected_height: float = levels[level_index]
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
	var stored_noise_type: int = int(_terrain.get("noise_type_used"))
	var raw_stats_match: bool = absf(float(_terrain.get("raw_noise_min")) - raw_min) <= 1e-4 and absf(float(_terrain.get("raw_noise_max")) - raw_max) <= 1e-4
	var ok: bool = raw_span > 0.01 and level_count == EXPECTED_DEFAULT_LEVELS.size() and deviations_over_tolerance == 0 and non_finite_heights == 0 and stored_noise_type == FastNoiseLite.TYPE_PERLIN and raw_stats_match
	_check(ok, "11", "格点量化逐顶点复算", "独立 FastNoiseLite（TYPE_PERLIN、FRACTAL_FBM、seed=%d、frequency=%.3f、octaves=%d、gain=%.2f、lacunarity=%.2f、weighted_strength=0.0）按顶点 X/Z 重采样 16,384 点：原始值范围 %.4f ~ %.4f（跨度 %.4f，与实现记录一致=%s）；归一化后按 16 个格点四舍五入量化，与网格顶点 Y 的最大偏差 %.7f m（容差 %.4f m），超差顶点 %d 个、非有限高度 %d 个。" % [DESIGN_SEED, DESIGN_FREQUENCY, DESIGN_OCTAVES, DESIGN_GAIN, DESIGN_LACUNARITY, raw_min, raw_max, raw_span, str(raw_stats_match), max_deviation, HEIGHT_TOLERANCE_M, deviations_over_tolerance, non_finite_heights])


func _check_default_lattice_and_range() -> void:
	# 默认状态：格点必须恰为 -4..11 的 16 个整数、全部顶点落在格点与 [−4,11] 内，并出现预期的 2,446 个负高度顶点。
	if _vertices.size() != EXPECTED_VERTEX_COUNT:
		_check(false, "12", "默认高度格点与范围", "顶点数组不完整，无法核对默认格点与范围。")
		return
	var levels_value: Variant = _terrain.get("available_levels_m")
	var levels: PackedFloat32Array = levels_value if levels_value is PackedFloat32Array else PackedFloat32Array()
	var vertex_heights := PackedFloat32Array()
	vertex_heights.resize(_vertices.size())
	for vertex_index in _vertices.size():
		vertex_heights[vertex_index] = _vertices[vertex_index].y
	var errors: Dictionary = _lattice_errors(vertex_heights, levels, DESIGN_MIN_HEIGHT_M, DESIGN_MAX_HEIGHT_M)
	var summary: Dictionary = _height_array_summary(vertex_heights)
	var negative_count: int = 0
	for height in vertex_heights:
		if height < DESIGN_WATER_LEVEL_M:
			negative_count += 1
	var levels_match: bool = _levels_equal(levels, EXPECTED_DEFAULT_LEVELS)
	var effective_ok: bool = is_equal_approx(float(_terrain.get("effective_min_height_m")), DESIGN_MIN_HEIGHT_M) and is_equal_approx(float(_terrain.get("effective_max_height_m")), DESIGN_MAX_HEIGHT_M) and not bool(_terrain.get("height_fallback_used")) and int(_terrain.get("height_interval_used")) == DESIGN_INTERVAL
	var ok: bool = levels_match and int(errors["lattice_errors"]) == 0 and int(errors["range_errors"]) == 0 and absf(float(summary["min"]) - DESIGN_MIN_HEIGHT_M) <= 0.001 and absf(float(summary["max"]) - DESIGN_MAX_HEIGHT_M) <= 0.001 and negative_count == EXPECTED_DEFAULT_NEGATIVE_VERTICES and int(_terrain.get("negative_vertex_count")) == negative_count and effective_ok
	_check(ok, "12", "默认高度格点与范围", "格点 %s（共 %d 个，与 −4..11 的 16 个整数一致=%s）；实测高度 %.3f ~ %.3f m（均值 %.3f、标准差 %.3f）；非格点 %d 个、越界 %d 个；负高度顶点 %d 个（期望 2,446，negative_vertex_count=%d）；实际生效 %.1f ~ %.1f m、回退=%s。" % [str(Array(levels)), levels.size(), str(levels_match), float(summary["min"]), float(summary["max"]), float(summary["mean"]), float(summary["std"]), int(errors["lattice_errors"]), int(errors["range_errors"]), negative_count, int(_terrain.get("negative_vertex_count")), float(_terrain.get("effective_min_height_m")), float(_terrain.get("effective_max_height_m")), str(_terrain.get("height_fallback_used"))])


func _check_statistics_consistency() -> void:
	# 交叉核对 terrain.heights_m、高度统计字段、规模计数、格点/请求范围字段、湖泊计数与真实网格/节点是否一致。
	if _heights.size() != _vertices.size() or _vertices.is_empty():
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
	var records: Array = _terrain.get("water_records") as Array
	var lake_nodes: int = _water_root.get_child_count() if _water_root != null else -1
	var counts_ok: bool = int(_terrain.get("vertex_count")) == EXPECTED_VERTEX_COUNT and int(_terrain.get("quad_count")) == EXPECTED_CELL_COUNT and int(_terrain.get("triangle_count")) == EXPECTED_TRIANGLE_COUNT
	var lakes_consistent: bool = int(_terrain.get("water_basin_count")) == records.size() and records.size() == lake_nodes
	var range_fields_ok: bool = is_equal_approx(float(_terrain.get("requested_min_height_m")), DESIGN_MIN_HEIGHT_M) and is_equal_approx(float(_terrain.get("requested_max_height_m")), DESIGN_MAX_HEIGHT_M) and is_equal_approx(float(_terrain.get("height_min_m")), DESIGN_MIN_HEIGHT_M) and is_equal_approx(float(_terrain.get("height_max_m")), DESIGN_MAX_HEIGHT_M)
	var note: String = str(_terrain.get("height_settings_note"))
	var note_ok: bool = _contains_han(note) and note.contains("实际生效") and note.contains("16 个格点")
	var ok: bool = max_array_difference <= 1e-5 and absf(field_min - array_min) <= 1e-4 and absf(field_max - array_max) <= 1e-4 and absf(field_mean - array_mean) <= 1e-4 and counts_ok and lakes_consistent and range_fields_ok and note_ok and int(_terrain.get("generation_count")) >= 1
	_check(ok, "13", "统计字段一致性", "heights_m 共 %d 项，与顶点 Y 最大差异 %.8f m；height_min_m/height_max_m/height_mean_m=%.4f/%.4f/%.4f（数组实测 %.4f/%.4f/%.4f）；vertex/quad/triangle_count=%d/%d/%d；requested 范围 %.1f~%.1f、effective 范围 %.1f~%.1f；water_basin_count=%d、records=%d、Water 子节点=%d；height_settings_note=“%s”；generation_count=%d。" % [_heights.size(), max_array_difference, field_min, field_max, field_mean, array_min, array_max, array_mean, int(_terrain.get("vertex_count")), int(_terrain.get("quad_count")), int(_terrain.get("triangle_count")), float(_terrain.get("requested_min_height_m")), float(_terrain.get("requested_max_height_m")), float(_terrain.get("effective_min_height_m")), float(_terrain.get("effective_max_height_m")), int(_terrain.get("water_basin_count")), records.size(), lake_nodes, note, int(_terrain.get("generation_count"))])


func _check_normals_and_winding() -> void:
	# 核对 v2 网格（含负高度与台阶平台）的法线仍为单位向量且朝上，全部 32,258 个三角形仍为顺时针正面、无零面积三角形。
	if _vertices.size() != EXPECTED_VERTEX_COUNT or _indices.size() != EXPECTED_TRIANGLE_COUNT * 3:
		_check(false, "14", "顶点法线与正面绕序", "顶点/索引数组不完整，无法核对法线与绕序。")
		return
	var normals := PackedVector3Array()
	if _surface.mesh is ArrayMesh:
		var arrays: Array = (_surface.mesh as ArrayMesh).surface_get_arrays(0)
		if arrays.size() > Mesh.ARRAY_NORMAL and arrays[Mesh.ARRAY_NORMAL] != null:
			normals = arrays[Mesh.ARRAY_NORMAL]
	var bad_length: int = 0
	var non_upward: int = 0
	for normal in normals:
		if absf(normal.length() - 1.0) > 0.001:
			bad_length += 1
		if normal.y <= 0.0:
			non_upward += 1
	var triangle_count: int = int(_indices.size() / 3.0)
	var winding_violations: int = 0
	var degenerate: int = 0
	for triangle_index in triangle_count:
		var i0: int = _indices[triangle_index * 3]
		var i1: int = _indices[triangle_index * 3 + 1]
		var i2: int = _indices[triangle_index * 3 + 2]
		var geometric_normal: Vector3 = (_vertices[i1] - _vertices[i0]).cross(_vertices[i2] - _vertices[i0])
		if geometric_normal.y >= 0.0:
			winding_violations += 1
		if geometric_normal.length() <= 1e-9:
			degenerate += 1
	var ok: bool = normals.size() == EXPECTED_VERTEX_COUNT and bad_length == 0 and non_upward == 0 and winding_violations == 0 and degenerate == 0
	_check(ok, "14", "顶点法线与正面绕序", "%d 个法线中长度异常 %d 个、非朝上 %d 个；%d 个三角形中正面绕序违规（右手叉积 Y 分量为正）%d 个、零面积 %d 个 → 负高度台阶地形下法线与绕序仍正确。" % [normals.size(), bad_length, non_upward, triangle_count, winding_violations, degenerate])


func _check_wire_grid() -> void:
	# 核对网格线：两个线图元 surface 的端点数量按 128×128 网格独立推导，并逐端点反算抬升量（相对当前顶点 Y，含负高度）。
	if _vertices.size() != EXPECTED_VERTEX_COUNT:
		_check(false, "15", "网格线层次与抬升", "地表顶点数组不完整，无法核对网格线抬升。")
		return
	var wire_mesh: ArrayMesh = _wire.mesh as ArrayMesh
	if wire_mesh == null or wire_mesh.get_surface_count() < 2:
		_check(false, "15", "网格线层次与抬升", "Wireframe 的 ArrayMesh 缺失或 surface 少于 2 个，无法核对网格线。")
		return
	var minor_vertices: PackedVector3Array = _surface_vertices(wire_mesh, 0)
	var major_vertices: PackedVector3Array = _surface_vertices(wire_mesh, 1)
	var primitives_ok: bool = wire_mesh.surface_get_primitive_type(0) == Mesh.PRIMITIVE_LINES and wire_mesh.surface_get_primitive_type(1) == Mesh.PRIMITIVE_LINES
	var expected_minor_points: int = 2 * DESIGN_SIDE * (DESIGN_SIDE - 1) * 2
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
	for point in minor_vertices:
		var grid_ix: int = roundi((point.x + half_m) / cell_m)
		var grid_iz: int = roundi((point.z + half_m) / cell_m)
		if grid_ix < 0 or grid_ix >= DESIGN_SIDE or grid_iz < 0 or grid_iz >= DESIGN_SIDE:
			grid_mapping_errors += 1
			continue
		var base_height: float = _vertices[grid_iz * DESIGN_SIDE + grid_ix].y
		if absf((point.y - base_height) - DESIGN_WIRE_LIFT_M) > GEOMETRY_TOLERANCE_M:
			minor_lift_errors += 1
	for point in major_vertices:
		var grid_ix: int = roundi((point.x + half_m) / cell_m)
		var grid_iz: int = roundi((point.z + half_m) / cell_m)
		if grid_ix < 0 or grid_ix >= DESIGN_SIDE or grid_iz < 0 or grid_iz >= DESIGN_SIDE:
			grid_mapping_errors += 1
			continue
		var base_height: float = _vertices[grid_iz * DESIGN_SIDE + grid_ix].y
		if absf((point.y - base_height) - (DESIGN_WIRE_LIFT_M + MAJOR_LIFT_EXTRA_M)) > GEOMETRY_TOLERANCE_M:
			major_lift_errors += 1
	var ok: bool = primitives_ok and minor_vertices.size() == expected_minor_points and major_vertices.size() == expected_major_points and grid_mapping_errors == 0 and minor_lift_errors == 0 and major_lift_errors == 0
	_check(ok, "15", "网格线层次与抬升", "两个线图元 surface 的图元类型正确=%s；次网格线 %d 个端点（期望 %d），主网格线 %d 条 → %d 个端点（期望 %d）；相对当前顶点 Y（含负高度）逐端点核对：次线抬升 %.3f m、主线 %.3f m（容差 %.3f m）；反算越界 %d 点、次线异常 %d 点、主线异常 %d 点。" % [str(primitives_ok), minor_vertices.size(), expected_minor_points, major_line_count, major_vertices.size(), expected_major_points, DESIGN_WIRE_LIFT_M, DESIGN_WIRE_LIFT_M + MAJOR_LIFT_EXTRA_M, GEOMETRY_TOLERANCE_M, grid_mapping_errors, minor_lift_errors, major_lift_errors])


func _check_materials_and_shadows() -> void:
	# 白模质感核验：地表、切面与底座为高粗糙度、低金属度的浅色受光材质（只按材质属性阈值判断，不逐一等值核验 5 个外观色）；
	# 网格线为无光照材质并保持主次透明层次；地表/切面/底座投影，细线不投影。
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
		surface_detail = "地表 RGBA(%.3f, %.3f, %.3f, %.3f)、明度 %.3f（阈值 ≥0.8）、粗糙度 %.2f（阈值 ≥0.8）、金属度 %.2f（阈值 ≤0.01）、逐像素受光=%s、投影=%s" % [albedo.r, albedo.g, albedo.b, albedo.a, luminance, surface_material.roughness, surface_material.metallic, str(surface_material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL), str(_surface.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON)]
	var line_ok: bool = false
	var line_detail: String = "网格线材质缺失"
	if minor_material != null and major_material != null:
		var minor_color: Color = minor_material.albedo_color
		var major_color: Color = major_material.albedo_color
		line_ok = minor_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and major_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and minor_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and major_material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED and minor_color.a < 0.7 and major_color.a >= 0.999 and _wire.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		line_detail = "次线 RGBA(%.2f, %.2f, %.2f, %.2f)、主线 RGBA(%.2f, %.2f, %.2f, %.2f)，均为无光照=%s，次线启用 Alpha 混合且 alpha<0.7、主线不透明且 alpha≥0.999=%s，线框投影关闭（与断言一致使用 cast_shadow=OFF）=%s" % [minor_color.r, minor_color.g, minor_color.b, minor_color.a, major_color.r, major_color.g, major_color.b, major_color.a, str(minor_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and major_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED), str(minor_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and major_material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED and minor_color.a < 0.7 and major_color.a >= 0.999), str(_wire.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)]
	var clay_ok: bool = false
	var clay_detail: String = "切面或底座材质缺失"
	if skirt_material != null and slab_material != null and skirt_node != null and slab_node != null:
		clay_ok = skirt_material.roughness >= 0.8 and slab_material.roughness >= 0.8 and skirt_material.metallic <= 0.01 and slab_material.metallic <= 0.01 and skirt_material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL and slab_material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL and skirt_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and slab_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		clay_detail = "切面粗糙度 %.2f、底座粗糙度 %.2f（阈值 ≥0.8），金属度 %.2f / %.2f（阈值 ≤0.01），切面与底座投影均开启=%s" % [skirt_material.roughness, slab_material.roughness, skirt_material.metallic, slab_material.metallic, str(skirt_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and slab_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON)]
	var ok: bool = surface_ok and line_ok and clay_ok
	_check(ok, "16", "白模材质与投影分工", "只按材质属性阈值核验（不逐一等值核验 5 个外观色）：%s；%s；%s。" % [surface_detail, line_detail, clay_detail])


func _check_base_negative() -> void:
	# 负高度底座核验：底座顶面必须等于 min(0, 实测最低高度)（默认 -4.0），不得高于 0 或盖住负地形；
	# 底座方盒顶面 = 中心 Y + 高度/2 必须与 base_top_y_m 一致，尺寸含两侧外扩与厚度。
	var summary: Dictionary = _height_array_summary(_heights)
	var measured_min: float = float(summary["min"])
	var base_top_y: float = float(_terrain.get("base_top_y_m"))
	var expected_base_top: float = minf(0.0, measured_min)
	var slab_node := _plinth.get_node_or_null("BaseSlab") as MeshInstance3D
	var slab_box: BoxMesh = null
	if slab_node != null and slab_node.mesh is BoxMesh:
		slab_box = slab_node.mesh as BoxMesh
	var slab_size := Vector3.ZERO
	var slab_center_y: float = 0.0
	var slab_top: float = INF
	var slab_bottom: float = INF
	if slab_box != null:
		slab_size = slab_box.size
		slab_center_y = slab_node.position.y
		slab_top = slab_center_y + slab_size.y * 0.5
		slab_bottom = slab_center_y - slab_size.y * 0.5
	var expected_width: float = DESIGN_SIZE_M + 2.0 * DESIGN_PLINTH_RIM_M
	var size_ok: bool = absf(slab_size.x - expected_width) <= 0.001 and absf(slab_size.z - expected_width) <= 0.001 and absf(slab_size.y - DESIGN_PLINTH_THICKNESS_M) <= 0.001
	var top_ok: bool = absf(slab_top - expected_base_top) <= 0.001 and absf(base_top_y - expected_base_top) <= 0.001 and slab_top <= 1e-6 and slab_top <= measured_min + 0.001
	var position_ok: bool = absf(slab_center_y - (expected_base_top - DESIGN_PLINTH_THICKNESS_M * 0.5)) <= 0.001
	var default_ok: bool = absf(measured_min - DESIGN_MIN_HEIGHT_M) <= 0.001 and absf(base_top_y - DESIGN_MIN_HEIGHT_M) <= 0.001 and absf(slab_top - DESIGN_MIN_HEIGHT_M) <= 0.001 and absf(slab_bottom - (DESIGN_MIN_HEIGHT_M - DESIGN_PLINTH_THICKNESS_M)) <= 0.001
	var ok: bool = _plinth.visible and slab_node != null and slab_box != null and size_ok and top_ok and position_ok and default_ok
	_check(ok, "17", "负高度底座适配", "Plinth.visible=%s；实测地表最低 %.3f m → 期望底座顶面 min(0, 最低)=%.3f m，base_top_y_m=%.3f m；底座方盒 %.2f×%.2f×%.2f m（期望 %.2f×%.2f×%.2f）、中心 Y=%.3f m、顶面=%.3f m、底面=%.3f m；顶面不高于 0 且不高于地表最低点（不盖住负地形）=%s。" % [str(_plinth.visible), measured_min, expected_base_top, base_top_y, slab_size.x, slab_size.y, slab_size.z, expected_width, DESIGN_PLINTH_THICKNESS_M, expected_width, slab_center_y, slab_top, slab_bottom, str(top_ok)])


func _check_skirt_and_plinth_counts() -> void:
	# 切面核验：每边 127 段、每段 6 个顶点（顶/底各 3 个）；按写入顺序模式区分顶/底（北/东为 顶-底-顶-顶-底-底，南/西为 顶-顶-底-顶-底-底），
	# 顶部高度等于边界地表高度（可为负），底部高度等于 base_top_y_m（默认 -4.0）；顶部、底部数量各 1,524 并纳入断言。
	var skirt_node := _plinth.get_node_or_null("Skirt") as MeshInstance3D
	var skirt_vertices := PackedVector3Array()
	if skirt_node != null and skirt_node.mesh is ArrayMesh:
		skirt_vertices = _surface_vertices(skirt_node.mesh as ArrayMesh, 0)
	var expected_skirt_vertices: int = 4 * (DESIGN_SIDE - 1) * 2 * 3
	var expected_top_bottom_count: int = int(expected_skirt_vertices / 2.0)
	var half_m: float = DESIGN_SIZE_M * 0.5
	var cell_m: float = DESIGN_SIZE_M / float(DESIGN_SIDE - 1)
	var base_top_y: float = float(_terrain.get("base_top_y_m"))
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
			if not (on_x_boundary or on_z_boundary) or point.y < base_top_y - 0.002 or point.y > DESIGN_MAX_HEIGHT_M + 0.002:
				boundary_errors += 1
				continue
			# 每 6 个顶点构成一个切面段，每边 127 段，四边写入顺序为北、南、西、东。
			var segment_index: int = floori(float(vertex_index) / 6.0)
			var side_index: int = floori(float(segment_index) / float(DESIGN_SIDE - 1))
			var local_index: int = vertex_index % 6
			var is_top_vertex: bool = false
			if side_index == 0 or side_index == 3:
				is_top_vertex = local_index == 0 or local_index == 2 or local_index == 3
			else:
				is_top_vertex = local_index == 0 or local_index == 1 or local_index == 3
			var grid_ix: int = roundi((point.x + half_m) / cell_m)
			var grid_iz: int = roundi((point.z + half_m) / cell_m)
			if grid_ix < 0 or grid_ix >= DESIGN_SIDE or grid_iz < 0 or grid_iz >= DESIGN_SIDE:
				boundary_errors += 1
				continue
			if is_top_vertex:
				top_vertex_count += 1
				if absf(point.y - _vertices[grid_iz * DESIGN_SIDE + grid_ix].y) > GEOMETRY_TOLERANCE_M:
					top_height_errors += 1
			else:
				bottom_vertex_count += 1
				if absf(point.y - base_top_y) > GEOMETRY_TOLERANCE_M:
					bottom_height_errors += 1
	else:
		boundary_errors = -1
	var ok: bool = _plinth.visible and skirt_node != null and skirt_vertices.size() == expected_skirt_vertices and top_vertex_count == expected_top_bottom_count and bottom_vertex_count == expected_top_bottom_count and boundary_errors == 0 and top_height_errors == 0 and bottom_height_errors == 0
	_check(ok, "18", "切面侧壁与顶/底计数", "四边切面共 %d 个顶点（期望 4×127×2×3 = %d）；按写入顺序每 6 个顶点一段、四边依次为北/南/西/东区分顶底：顶部 %d 个、底部 %d 个（各期望 %d 个 = 切面顶点的一半，已纳入断言）；顶部高度与边界地表不一致 %d 处、底部高度与 base_top_y=%.3f m 不一致 %d 处、边界/反算异常 %d 处。" % [skirt_vertices.size(), expected_skirt_vertices, top_vertex_count, bottom_vertex_count, expected_top_bottom_count, top_height_errors, base_top_y, bottom_height_errors, boundary_errors])


func _check_fit_points_composition() -> void:
	# 取景点组成：16,384 个抬升 0.08 m 的地表顶点 + 8 个底座外扩盒角点（y = base_top_y−厚度 与 base_top_y）+ 每个湖泊 8 个水体盒角点。
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var records: Array = _terrain.get("water_records") as Array
	var expected_fit_count: int = EXPECTED_VERTEX_COUNT + 8 + records.size() * 8
	var base_top_y: float = float(_terrain.get("base_top_y_m"))
	var expected_fit_lift: float = DESIGN_WIRE_LIFT_M + MAJOR_LIFT_EXTRA_M
	var coverage_errors: int = 0
	if fit_points.size() != expected_fit_count or _vertices.size() != EXPECTED_VERTEX_COUNT:
		coverage_errors += 1
	else:
		for vertex_index in _vertices.size():
			var expected_point: Vector3 = _vertices[vertex_index] + Vector3.UP * expected_fit_lift
			if fit_points[vertex_index].distance_to(expected_point) > 0.001:
				coverage_errors += 1
		var outer_half: float = DESIGN_SIZE_M * 0.5 + DESIGN_PLINTH_RIM_M
		var expected_corners := PackedVector3Array()
		for sign_x in [-1.0, 1.0]:
			for sign_z in [-1.0, 1.0]:
				expected_corners.append(Vector3(sign_x * outer_half, base_top_y - DESIGN_PLINTH_THICKNESS_M, sign_z * outer_half))
				expected_corners.append(Vector3(sign_x * outer_half, base_top_y, sign_z * outer_half))
		for record in records:
			var lake: Dictionary = record
			var box_center: Vector3 = lake["box_center_m"]
			var box_size: Vector3 = lake["box_size_m"]
			for corner_index in 8:
				var sx: float = 1.0 if (corner_index & 1) != 0 else -1.0
				var sy: float = 1.0 if (corner_index & 2) != 0 else -1.0
				var sz: float = 1.0 if (corner_index & 4) != 0 else -1.0
				expected_corners.append(box_center + Vector3(sx * box_size.x, sy * box_size.y, sz * box_size.z) * 0.5)
		for corner in expected_corners:
			var corner_found: bool = false
			for point_index in range(EXPECTED_VERTEX_COUNT, fit_points.size()):
				if fit_points[point_index].distance_to(corner) <= 0.001:
					corner_found = true
					break
			if not corner_found:
				coverage_errors += 1
	var ok: bool = coverage_errors == 0 and fit_points.size() == EXPECTED_DEFAULT_FIT_POINT_COUNT and records.size() == EXPECTED_DEFAULT_LAKE_COUNT
	_check(ok, "19", "取景点组成（地表+底座+水体）", "取景点 %d 个（期望 16,384 + 8 + %d 个湖泊×8 = %d）；地表顶点抬升 %.2f m、底座角点 y=%.3f/%.3f m 与全部水体盒 8 角点逐点核对，缺漏/错位 %d 处。" % [fit_points.size(), records.size(), expected_fit_count, expected_fit_lift, base_top_y - DESIGN_PLINTH_THICKNESS_M, base_top_y, coverage_errors])


func _control_text(control_name: String) -> String:
	# 读取面板控件的当前文字（Label 或 Button）；控件不存在或类型不符时返回空字符串，由调用方记入失败原因。
	var control: Control = _find_panel_control(control_name)
	if control is Label:
		return (control as Label).text
	if control is Button:
		return (control as Button).text
	return ""


func _vertex_heights() -> PackedFloat32Array:
	# 从当前地表网格顶点直接取出 Y 值数组：后续格点/湖泊断言都以网格真实顶点为输入，而不是只信 terrain.heights_m。
	var vertex_heights := PackedFloat32Array()
	vertex_heights.resize(_vertices.size())
	for vertex_index in _vertices.size():
		vertex_heights[vertex_index] = _vertices[vertex_index].y
	return vertex_heights


func _apply_height_values(max_height: float, min_height: float, interval: int) -> void:
	# 用真实 UI 路径应用高度：先填入三个 SpinBox，再触发“应用高度”按钮的 pressed 信号，等待两帧后重新读取网格数组。
	_max_spin.value = max_height
	_min_spin.value = min_height
	_interval_spin.value = float(interval)
	_apply_height_button.pressed.emit()
	await process_frame
	await process_frame
	_refresh_arrays()


func _check_seed_reproducible() -> void:
	# 第 20 项：参数与种子不变时再次 generate_terrain()，网格顶点、高度数组与湖泊记录必须逐项一致，generation_count 恰好 +1。
	var generation_before: int = int(_terrain.get("generation_count"))
	_terrain.call("generate_terrain")
	await process_frame
	await process_frame
	_refresh_arrays()
	var records: Array = _terrain.get("water_records") as Array
	var same_heights: bool = _heights_equal(_heights, _default_heights)
	var same_vertices: bool = hash(_vertices) == _default_vertices_hash
	var same_lakes: bool = _lake_signature(records) == _default_lake_signature
	var generation_ok: bool = int(_terrain.get("generation_count")) == generation_before + 1
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var ok: bool = same_heights and same_vertices and same_lakes and generation_ok and fit_points.size() == EXPECTED_DEFAULT_FIT_POINT_COUNT and _water_root.get_child_count() == EXPECTED_DEFAULT_LAKE_COUNT
	_check(ok, "20", "种子可复现（同种子重复生成）", "再次调用 generate_terrain()（种子/参数未变）：16,384 个顶点坐标哈希一致=%s、高度逐项一致=%s、%d 个湖泊的记录签名一致=%s；generation_count %d → %d；取景点 %d 个、Water 子节点 %d 个 → 同种子完全复现。" % [str(same_vertices), str(same_heights), records.size(), str(same_lakes), generation_before, int(_terrain.get("generation_count")), fit_points.size(), _water_root.get_child_count()])


func _check_seed_change_ui() -> void:
	# 第 21 项：通过种子输入框（UI 数值回调）把种子改为 424242 → 必须重建、地形与湖泊改变、状态文字同步；
	# 再改回默认种子 20261227 → 高度/湖泊/顶点哈希逐项复现，确认种子是地形与湖泊形态的确定输入。
	var generation_before: int = int(_terrain.get("generation_count"))
	_seed_spin.value = 424242.0
	await process_frame
	await process_frame
	_refresh_arrays()
	var other_seed: int = 424242
	var seed_after: int = int(_terrain.get("noise_seed"))
	var generation_after_change: int = int(_terrain.get("generation_count"))
	var changed_vertices: int = _heights_differ_count(_heights, _default_heights)
	var lake_info: Dictionary = _current_lake_info()
	var component_count: int = int(lake_info["component_count"])
	var lakes_oracle_ok: bool = bool(lake_info["ok"])
	var lake_signature_changed: bool = _lake_signature(_terrain.get("water_records") as Array) != _default_lake_signature
	var status_text: String = _seed_status_label.text
	var ui_synced: bool = int(round(_seed_spin.value)) == other_seed and _seed_line.text.strip_edges() == str(other_seed)
	var change_ok: bool = seed_after == other_seed and generation_after_change == generation_before + 1 and changed_vertices > 1000 and lakes_oracle_ok and lake_signature_changed and ui_synced and status_text.contains(str(other_seed)) and _contains_han(status_text)
	_seed_spin.value = float(DESIGN_SEED)
	await process_frame
	await process_frame
	_refresh_arrays()
	var restored_ok: bool = int(_terrain.get("noise_seed")) == DESIGN_SEED and _heights_equal(_heights, _default_heights) and _lake_signature(_terrain.get("water_records") as Array) == _default_lake_signature and hash(_vertices) == _default_vertices_hash and int(round(_seed_spin.value)) == DESIGN_SEED and _seed_line.text.strip_edges() == str(DESIGN_SEED)
	_check(change_ok and restored_ok, "21", "种子修改：UI 改值、重建并恢复", "种子框设为 %d → Terrain.noise_seed=%d，generation_count %d → %d，与默认高度不同的顶点 %d 个；独立 BFS 湖泊 %d 个，记录/方盒/节点与 BFS 一致=%s，湖泊签名与默认不同=%s；UI 数值/文本同步=%s，状态：“%s”。改回 %d 后顶点哈希/高度/湖泊签名逐项复现=%s。" % [other_seed, seed_after, generation_before, generation_after_change, changed_vertices, component_count, str(lakes_oracle_ok), str(lake_signature_changed), str(ui_synced), status_text, DESIGN_SEED, str(restored_ok)])


func _check_random_seed_ui() -> void:
	# 第 22 项：连续两次触发“随机种子”按钮，核对新种子是 [0, 2147483647] 内整数、与当前不同、两次互异、UI 同步回填、
	# 地形与湖泊经独立 BFS 复核一致；最后恢复默认种子并复现默认地形。
	var seed_before: int = int(_terrain.get("noise_seed"))
	var generation_before: int = int(_terrain.get("generation_count"))
	_random_button.pressed.emit()
	await process_frame
	await process_frame
	_refresh_arrays()
	var seed_one: int = int(_terrain.get("noise_seed"))
	var generation_one: int = int(_terrain.get("generation_count"))
	var lake_one: Dictionary = _current_lake_info()
	var state_one: bool = seed_one >= SEED_MIN_VALUE and seed_one <= SEED_MAX_VALUE and seed_one != seed_before and int(round(_seed_spin.value)) == seed_one and _seed_line.text.strip_edges() == str(seed_one) and generation_one == generation_before + 1 and _heights_differ_count(_heights, _default_heights) > 1000 and bool(lake_one["ok"]) and _contains_han(_seed_status_label.text)
	_random_button.pressed.emit()
	await process_frame
	await process_frame
	_refresh_arrays()
	var seed_two: int = int(_terrain.get("noise_seed"))
	var generation_two: int = int(_terrain.get("generation_count"))
	var lake_two: Dictionary = _current_lake_info()
	var random_status_text: String = _seed_status_label.text
	var ui_synced_two: bool = int(round(_seed_spin.value)) == seed_two and _seed_line.text.strip_edges() == str(seed_two)
	var state_two: bool = seed_two >= SEED_MIN_VALUE and seed_two <= SEED_MAX_VALUE and seed_two != seed_one and generation_two == generation_before + 2 and bool(lake_two["ok"]) and ui_synced_two and _contains_han(random_status_text)
	_seed_spin.value = float(DESIGN_SEED)
	await process_frame
	await process_frame
	_refresh_arrays()
	var restored_ok: bool = int(_terrain.get("noise_seed")) == DESIGN_SEED and _heights_equal(_heights, _default_heights) and _lake_signature(_terrain.get("water_records") as Array) == _default_lake_signature and int(round(_seed_spin.value)) == DESIGN_SEED and _seed_line.text.strip_edges() == str(DESIGN_SEED)
	_check(state_one and state_two and restored_ok, "22", "随机种子按钮", "初始 %d → 第一次 %d（generation %d，独立 BFS 湖泊记录一致=%s）→ 第二次 %d（generation %d，一致=%s）；两次均为 [0, 2147483647] 内且互不相同的整数，种子框/文本同步回填，两次高度均与默认不同；第二次状态：“%s”。恢复默认 %d 后高度/湖泊签名逐项复现=%s。" % [seed_before, seed_one, generation_one, str(bool(lake_one["ok"])), seed_two, generation_two, str(bool(lake_two["ok"])), random_status_text, DESIGN_SEED, str(restored_ok)])


func _check_seed_text_editing() -> void:
	# 第 23 项：拦截原生提交后，通过种子输入框的 LineEdit + SeedSpinBox.apply()（面板接管的同一安全提交路径，不是物理键盘）
	# 依次提交非法文本：要求不重建地形、种子/数值/文本恢复到上次有效值并给出中文提示；再提交合法整数 98765 与边界合法文本
	# 0 / 2147483647 / 042 验证生效并各重建一次，最后恢复默认。非法样例覆盖空串、"-"、"-5"、"abc"、"12.5"、"+42"、越界
	# "2147483648" 与超长数字；面板安全预检不会对未校验文本调用 is_valid_int()/to_int()。
	var invalid_texts: Array[String] = ["", "-", "-5", "abc", "12.5", "+42", "2147483648", "999999999999", "9".repeat(80)]
	var invalid_labels: Array[String] = ["空串", "\"-\"", "\"-5\"", "\"abc\"", "\"12.5\"", "\"+42\"", "\"2147483648\"", "\"999999999999\"（12 位）", "80 位 9"]
	var invalid_failures: int = 0
	var last_invalid_message: String = ""
	var seed_before: int = int(_terrain.get("noise_seed"))
	var generation_before: int = int(_terrain.get("generation_count"))
	for invalid_index in invalid_texts.size():
		_seed_line.text = invalid_texts[invalid_index]
		_seed_spin.call("apply")
		await process_frame
		await process_frame
		last_invalid_message = _seed_status_label.text
		if int(_terrain.get("noise_seed")) != seed_before or int(_terrain.get("generation_count")) != generation_before or not _heights_equal(_heights, _default_heights) or int(round(_seed_spin.value)) != seed_before or _seed_line.text.strip_edges() != str(seed_before) or not (last_invalid_message.contains("种子必须") and last_invalid_message.contains("整数") and last_invalid_message.contains("恢复")) or not _contains_han(last_invalid_message):
			invalid_failures += 1
	_seed_line.text = "98765"
	_seed_spin.call("apply")
	await process_frame
	await process_frame
	_refresh_arrays()
	var valid_seed: int = int(_terrain.get("noise_seed"))
	var valid_generation: int = int(_terrain.get("generation_count"))
	var valid_ui_synced: bool = int(round(_seed_spin.value)) == 98765 and _seed_line.text.strip_edges() == "98765"
	var valid_differs: bool = not _heights_equal(_heights, _default_heights)
	var valid_ok: bool = valid_seed == 98765 and valid_generation == generation_before + 1 and valid_ui_synced and valid_differs
	# 边界合法文本：0、2147483647（上限）与前导零 042→42 都应安全解析、规范文本并各自触发一次重建、高度相对默认发生变化。
	var boundary_texts: Array[String] = ["0", "2147483647", "042"]
	var boundary_expected: Array[int] = [0, 2147483647, 42]
	var boundary_failures: int = 0
	var boundary_generation: int = valid_generation
	var boundary_labels: Array[String] = []
	for boundary_index in boundary_texts.size():
		_seed_line.text = boundary_texts[boundary_index]
		_seed_spin.call("apply")
		await process_frame
		await process_frame
		_refresh_arrays()
		var expected_seed: int = boundary_expected[boundary_index]
		var expected_generation: int = boundary_generation + 1
		var boundary_ok: bool = int(_terrain.get("noise_seed")) == expected_seed and int(round(_seed_spin.value)) == expected_seed and _seed_line.text.strip_edges() == str(expected_seed) and int(_terrain.get("generation_count")) == expected_generation and not _heights_equal(_heights, _default_heights)
		if not boundary_ok:
			boundary_failures += 1
		boundary_generation = int(_terrain.get("generation_count"))
		boundary_labels.append("\"%s\"→%d" % [boundary_texts[boundary_index], int(_terrain.get("noise_seed"))])
	_seed_spin.value = float(DESIGN_SEED)
	await process_frame
	await process_frame
	_refresh_arrays()
	var restored_ok: bool = int(_terrain.get("noise_seed")) == DESIGN_SEED and _heights_equal(_heights, _default_heights) and _lake_signature(_terrain.get("water_records") as Array) == _default_lake_signature and int(round(_seed_spin.value)) == DESIGN_SEED and _seed_line.text.strip_edges() == str(DESIGN_SEED)
	var ok: bool = invalid_failures == 0 and valid_ok and boundary_failures == 0 and restored_ok
	_check(ok, "23", "种子文本提交：非法恢复与合法生效", "按面板接管的提交路径（LineEdit 文本 + SeedSpinBox.apply()，非物理键盘）依次提交 %d 个非法样例（%s）：每次均未重建地形、未改种子、输入框数值/文本恢复为 %d，共异常 %d 次；最后提示：“%s”（中文且含“种子必须…整数…恢复”）。提交合法整数文本 98765 后 Terrain.noise_seed=%d、generation_count %d → %d、种子框/文本=98765=%s、高度与默认不同=%s；边界合法文本 %s 安全解析并各重建一次（异常 %d 次）；恢复默认 %d 后高度/湖泊逐项复现=%s。" % [invalid_texts.size(), "、".join(invalid_labels), seed_before, invalid_failures, last_invalid_message, valid_seed, generation_before, valid_generation, str(valid_ui_synced), str(valid_differs), "、".join(boundary_labels), boundary_failures, DESIGN_SEED, str(restored_ok)])


func _check_sun_controls_initial() -> void:
	# 第 24 项：核对三组日照滑杆的范围/步长/初始值、数值标签，以及场景 Sun 的初始能量与旋转和默认 1.5 / 40° / 312° 的映射关系。
	var sun_values: Dictionary = _panel.call("get_sun_values")
	var slider_ok: bool = absf(_sun_strength_slider.min_value - SUN_INTENSITY_MIN) <= 1e-6 and absf(_sun_strength_slider.max_value - SUN_INTENSITY_MAX) <= 1e-6 and absf(_sun_strength_slider.step - SUN_INTENSITY_STEP) <= 1e-6 and absf(_sun_elevation_slider.min_value - SUN_ELEVATION_MIN_DEG) <= 1e-6 and absf(_sun_elevation_slider.max_value - SUN_ELEVATION_MAX_DEG) <= 1e-6 and absf(_sun_elevation_slider.step - SUN_ELEVATION_STEP_DEG) <= 1e-6 and absf(_sun_azimuth_slider.min_value - SUN_AZIMUTH_MIN_DEG) <= 1e-6 and absf(_sun_azimuth_slider.max_value - SUN_AZIMUTH_MAX_DEG) <= 1e-6 and absf(_sun_azimuth_slider.step - SUN_AZIMUTH_STEP_DEG) <= 1e-6
	var value_ok: bool = absf(float(sun_values["intensity"]) - DEFAULT_SUN_INTENSITY) <= 1e-6 and absf(float(sun_values["elevation_deg"]) - DEFAULT_SUN_ELEVATION_DEG) <= 1e-6 and absf(float(sun_values["azimuth_deg"]) - DEFAULT_SUN_AZIMUTH_DEG) <= 1e-6
	var labels_ok: bool = _sun_strength_value.text == "1.50" and _sun_elevation_value.text == "40°" and _sun_azimuth_value.text == "312°"
	var initial_sun_energy: float = _sun.light_energy
	var initial_elevation: float = -rad_to_deg(_sun.rotation.x)
	var initial_azimuth: float = wrapf(rad_to_deg(_sun.rotation.y), 0.0, 360.0)
	if initial_azimuth >= 360.0 - 1e-6:
		initial_azimuth = 0.0
	var sun_ok: bool = is_equal_approx(initial_sun_energy, DEFAULT_SUN_INTENSITY) and absf(initial_elevation - DEFAULT_SUN_ELEVATION_DEG) <= 0.01 and absf(wrapf(initial_azimuth - DEFAULT_SUN_AZIMUTH_DEG, -180.0, 180.0)) <= 0.01
	var ok: bool = slider_ok and value_ok and labels_ok and sun_ok
	_check(ok, "24", "日照滑杆控件、范围与初始映射", "三组滑杆范围/步长：强度 %.2f~%.2f 步长 %.2f、高度 %.0f~%.0f° 步长 %.0f°、方向 %.0f~%.0f° 步长 %.0f°（范围校验=%s）；初始值 %.2f / %.1f° / %.1f°，标签 %s / %s / %s；Sun 初始能量 %.2f、由旋转反推仰角 %.2f°、方向角 %.1f°（与滑杆默认值映射一致=%s：能量=强度、rotation.x=−仰角、rotation.y=方向角）。" % [SUN_INTENSITY_MIN, SUN_INTENSITY_MAX, SUN_INTENSITY_STEP, SUN_ELEVATION_MIN_DEG, SUN_ELEVATION_MAX_DEG, SUN_ELEVATION_STEP_DEG, SUN_AZIMUTH_MIN_DEG, SUN_AZIMUTH_MAX_DEG, SUN_AZIMUTH_STEP_DEG, str(slider_ok), float(sun_values["intensity"]), float(sun_values["elevation_deg"]), float(sun_values["azimuth_deg"]), _sun_strength_value.text, _sun_elevation_value.text, _sun_azimuth_value.text, initial_sun_energy, initial_elevation, initial_azimuth, str(sun_ok)])


func _check_sun_changes_only_sun() -> void:
	# 第 25 项：把三滑杆改为 2.5 / 25° / 120°，核对 Sun 能量与旋转、数值标签同步变化，地形计数、网格 RID、高度哈希、
	# 取景重建计数、相机变换与 FillLight 均不变；再恢复 1.5 / 40° / 312°，确认 Sun 还原且全程未重建/未重算取景。
	var generation_before: int = int(_terrain.get("generation_count"))
	var mesh_rid_before: RID = _surface.mesh.get_rid()
	var heights_hash_before: int = hash(_heights)
	var framing_before: int = int(_main.get("framing_rebuild_count"))
	var camera_origin_before: Vector3 = _camera.global_transform.origin
	var camera_basis_before: Basis = _camera.global_transform.basis
	var fill_energy_before: float = _fill.light_energy
	var fill_rotation_before: Vector3 = _fill.rotation
	_sun_strength_slider.value = 2.5
	_sun_elevation_slider.value = 25.0
	_sun_azimuth_slider.value = 120.0
	await process_frame
	await process_frame
	var changed_rotation: Vector3 = _sun.rotation
	# 先快照被断言的“临时状态”数值与标签：下面会恢复默认，打印必须使用恢复前的真实实测值，避免把 1.5/40°/312° 混印成 2.5/25°/120°。
	var changed_energy: float = _sun.light_energy
	var changed_x_rad: float = changed_rotation.x
	var changed_y_rad: float = changed_rotation.y
	var changed_z_rad: float = changed_rotation.z
	var changed_elevation_deg: float = -rad_to_deg(changed_x_rad)
	var changed_azimuth_deg: float = wrapf(rad_to_deg(changed_y_rad), 0.0, 360.0)
	if changed_azimuth_deg >= 360.0 - 1e-6:
		changed_azimuth_deg = 0.0
	var changed_strength_label: String = _sun_strength_value.text
	var changed_elevation_label: String = _sun_elevation_value.text
	var changed_azimuth_label: String = _sun_azimuth_value.text
	var changed_ok: bool = is_equal_approx(changed_energy, 2.5) and absf(changed_elevation_deg - 25.0) <= 0.01 and absf(wrapf(changed_azimuth_deg - 120.0, -180.0, 180.0)) <= 0.01 and absf(changed_z_rad) <= 1e-5 and changed_strength_label == "2.50" and changed_elevation_label == "25°" and changed_azimuth_label == "120°"
	var fill_unchanged: bool = is_equal_approx(_fill.light_energy, fill_energy_before) and _fill.rotation.distance_to(fill_rotation_before) <= 1e-6
	var no_side_effects_ok: bool = int(_terrain.get("generation_count")) == generation_before and _surface.mesh.get_rid() == mesh_rid_before and hash(_heights) == heights_hash_before and int(_main.get("framing_rebuild_count")) == framing_before and _camera.global_transform.origin.distance_to(camera_origin_before) <= 1e-5 and _camera.global_transform.basis.is_equal_approx(camera_basis_before) and fill_unchanged
	_sun_strength_slider.value = DEFAULT_SUN_INTENSITY
	_sun_elevation_slider.value = DEFAULT_SUN_ELEVATION_DEG
	_sun_azimuth_slider.value = DEFAULT_SUN_AZIMUTH_DEG
	await process_frame
	await process_frame
	var restored_azimuth: float = wrapf(rad_to_deg(_sun.rotation.y), 0.0, 360.0)
	if restored_azimuth >= 360.0 - 1e-6:
		restored_azimuth = 0.0
	var restored_ok: bool = is_equal_approx(_sun.light_energy, 1.5) and absf(-rad_to_deg(_sun.rotation.x) - 40.0) <= 0.01 and absf(wrapf(restored_azimuth - 312.0, -180.0, 180.0)) <= 0.01 and _sun_strength_value.text == "1.50" and _sun_elevation_value.text == "40°" and _sun_azimuth_value.text == "312°" and int(_terrain.get("generation_count")) == generation_before and int(_main.get("framing_rebuild_count")) == framing_before and _surface.mesh.get_rid() == mesh_rid_before
	var ok: bool = changed_ok and no_side_effects_ok and restored_ok
	_check(ok, "25", "日照滑杆只改 Sun、不重建不重算取景", "滑杆设为 2.5 / 25° / 120° → 恢复前快照实测：Sun.light_energy=%.2f、rotation.x=%.4f rad（换算仰角 %.2f°）、方向角 %.2f°（rotation.y=%.4f rad）、rotation.z=%.4f rad，标签 %s / %s / %s；侧效应：generation_count 保持 %d、地表网格 RID 不变=%s、高度哈希不变=%s、framing_rebuild_count 保持 %d、相机变换不变=%s、FillLight 未改=%s。恢复 1.5 / 40° / 312° 后 Sun 能量 %.2f、仰角 %.1f°、方向角 %.1f° 还原=%s。" % [changed_energy, changed_x_rad, changed_elevation_deg, changed_azimuth_deg, changed_y_rad, changed_z_rad, changed_strength_label, changed_elevation_label, changed_azimuth_label, int(_terrain.get("generation_count")), str(_surface.mesh.get_rid() == mesh_rid_before), str(hash(_heights) == heights_hash_before), int(_main.get("framing_rebuild_count")), str(_camera.global_transform.origin.distance_to(camera_origin_before) <= 1e-5 and _camera.global_transform.basis.is_equal_approx(camera_basis_before)), str(fill_unchanged), _sun.light_energy, -rad_to_deg(_sun.rotation.x), restored_azimuth, str(restored_ok)])


func _check_height_controls_defaults() -> void:
	# 第 26 项：核对三个高度输入框的范围/步长/默认值、字段标签、应用按钮与提示文字，以及默认状态下的高度/水体状态标签。
	var range_ok: bool = absf(_max_spin.min_value + HEIGHT_LIMIT_M) <= 1e-6 and absf(_max_spin.max_value - HEIGHT_LIMIT_M) <= 1e-6 and absf(_max_spin.step - HEIGHT_INPUT_STEP_M) <= 1e-6 and absf(_min_spin.min_value + HEIGHT_LIMIT_M) <= 1e-6 and absf(_min_spin.max_value - HEIGHT_LIMIT_M) <= 1e-6 and absf(_min_spin.step - HEIGHT_INPUT_STEP_M) <= 1e-6 and absf(_interval_spin.min_value - float(INTERVAL_MIN_VALUE)) <= 1e-6 and absf(_interval_spin.max_value - float(INTERVAL_MAX_VALUE)) <= 1e-6 and absf(_interval_spin.step - 1.0) <= 1e-6 and _interval_spin.rounded
	var values_ok: bool = absf(_max_spin.value - DESIGN_MAX_HEIGHT_M) <= 1e-6 and absf(_min_spin.value - DESIGN_MIN_HEIGHT_M) <= 1e-6 and int(round(_interval_spin.value)) == DESIGN_INTERVAL
	var dictionary: Dictionary = _panel.call("get_height_inputs")
	var dictionary_ok: bool = absf(float(dictionary["max_height"]) - DESIGN_MAX_HEIGHT_M) <= 1e-6 and absf(float(dictionary["min_height"]) - DESIGN_MIN_HEIGHT_M) <= 1e-6 and int(dictionary["interval"]) == DESIGN_INTERVAL
	var labels_ok: bool = _control_text("MaxHeightLabel") == "最高高度（米）" and _control_text("MinHeightLabel") == "最低高度（米）" and _control_text("IntervalLabel") == "变化值间隔（米）" and _control_text("ApplyHeightButton") == "应用高度" and _control_text("HeightHintLabel").contains("应用高度") and _control_text("HeightHeader") == "地形高度"
	var height_status_text: String = _height_status_label.text
	var water_status_text: String = _water_status_label.text
	var status_ok: bool = height_status_text.contains("实际生效") and height_status_text.contains("-4.00") and height_status_text.contains("11.00") and height_status_text.contains("16 个格点") and water_status_text.contains("湖泊：2 处") and water_status_text.contains("负高度顶点 2446 个") and water_status_text.contains("水位 0 米")
	var ok: bool = range_ok and values_ok and dictionary_ok and labels_ok and status_ok and _contains_han(_height_status_label.text) and _contains_han(_water_status_label.text)
	_check(ok, "26", "高度输入控件与默认值", "最高/最低输入框范围 [-50, 50] 步长 0.1、间隔范围 [1, 20] 步长 1 且取整（范围校验=%s）；默认值最高 %.1f / 最低 %.1f / 间隔 %d；get_height_inputs()=%s；字段与按钮文字：%s、%s、%s、%s；高度状态：“%s”；水体状态：“%s”。" % [str(range_ok), _max_spin.value, _min_spin.value, int(round(_interval_spin.value)), str(dictionary), _control_text("MaxHeightLabel"), _control_text("MinHeightLabel"), _control_text("IntervalLabel"), _control_text("ApplyHeightButton"), height_status_text, water_status_text])


func _check_height_interval_two() -> void:
	# 第 27 项：通过 UI 应用“最高 10.4 / 最低 -3.2 / 间隔 2”，核对端点向内取整为 -3..9（7 个奇数格点）、
	# 实际高度全部落在格点与输入范围内、负高度仍存在并重新生成一致的湖泊/底座/取景点，UI 保留输入并更新状态文字。
	var generation_before: int = int(_terrain.get("generation_count"))
	var framing_before: int = int(_main.get("framing_rebuild_count"))
	await _apply_height_values(10.4, -3.2, 2)
	var levels: PackedFloat32Array = _terrain.get("available_levels_m")
	var vertex_heights: PackedFloat32Array = _vertex_heights()
	var errors: Dictionary = _lattice_errors(vertex_heights, levels, -3.2, 10.4)
	var summary: Dictionary = _height_array_summary(vertex_heights)
	var lake_info: Dictionary = _current_lake_info()
	var lake_count: int = int(lake_info["component_count"])
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var expected_fit: int = EXPECTED_VERTEX_COUNT + 8 + lake_count * 8
	var ui_inputs: Dictionary = _panel.call("get_height_inputs")
	var status_text: String = _height_status_label.text
	var water_text: String = _water_status_label.text
	var fields_ok: bool = absf(float(_terrain.get("max_height_m")) - 10.4) <= 1e-5 and absf(float(_terrain.get("min_height_m")) + 3.2) <= 1e-5 and int(_terrain.get("height_interval")) == 2 and int(_terrain.get("height_interval_used")) == 2 and not bool(_terrain.get("height_fallback_used"))
	var requested_ok: bool = absf(float(_terrain.get("requested_min_height_m")) + 3.2) <= 1e-5 and absf(float(_terrain.get("requested_max_height_m")) - 10.4) <= 1e-5 and absf(float(_terrain.get("effective_min_height_m")) + 3.0) <= 1e-5 and absf(float(_terrain.get("effective_max_height_m")) - 9.0) <= 1e-5
	var lattice_ok: bool = _levels_equal(levels, EXPECTED_STEP2_LEVELS) and int(errors["lattice_errors"]) == 0 and int(errors["range_errors"]) == 0 and absf(float(summary["min"]) + 3.0) <= 0.001 and absf(float(summary["max"]) - 9.0) <= 0.001
	var rebuild_ok: bool = int(_terrain.get("generation_count")) == generation_before + 1 and int(_main.get("framing_rebuild_count")) >= framing_before + 1 and _vertices.size() == EXPECTED_VERTEX_COUNT and _indices.size() == EXPECTED_TRIANGLE_COUNT * 3
	var base_ok: bool = absf(float(_terrain.get("base_top_y_m")) + 3.0) <= 0.001 and lake_count >= 1 and bool(lake_info["ok"])
	var fit_ok: bool = fit_points.size() == expected_fit
	var ui_ok: bool = absf(float(ui_inputs["max_height"]) - 10.4) <= 0.02 and absf(float(ui_inputs["min_height"]) + 3.2) <= 0.02 and int(ui_inputs["interval"]) == 2 and status_text.contains("实际生效") and status_text.contains("-3.00") and status_text.contains("9.00") and status_text.contains("向内取整") and status_text.contains("间隔 2") and water_text.contains("湖泊：%d 处" % lake_count)
	var ok: bool = fields_ok and requested_ok and lattice_ok and rebuild_ok and base_ok and fit_ok and ui_ok
	_check(ok, "27", "高度间隔 2 与端点向内取整", "输入 最高 10.4 / 最低 -3.2 / 间隔 2 → Terrain 导出 (%.1f, %.1f, %d)，格点 %s（期望 -3,-1,1,3,5,7,9），实际生效 %.1f~%.1f；实测高度 %.1f~%.1f，非格点 %d、越界 %d；generation +%d、取景重建 +%d；底座顶面 %.2f；独立 BFS 湖泊 %d 个（记录/方盒/节点一致=%s），取景点 %d（期望 16,384+8+%d×8=%d）；UI 保留输入 最高 %.1f / 最低 %.1f / 间隔 %d；高度状态：“%s”；水体状态：“%s”。" % [float(_terrain.get("max_height_m")), float(_terrain.get("min_height_m")), int(_terrain.get("height_interval")), str(Array(levels)), float(_terrain.get("effective_min_height_m")), float(_terrain.get("effective_max_height_m")), float(summary["min"]), float(summary["max"]), int(errors["lattice_errors"]), int(errors["range_errors"]), int(_terrain.get("generation_count")) - generation_before, int(_main.get("framing_rebuild_count")) - framing_before, float(_terrain.get("base_top_y_m")), lake_count, str(bool(lake_info["ok"])), fit_points.size(), lake_count, expected_fit, float(ui_inputs["max_height"]), float(ui_inputs["min_height"]), int(ui_inputs["interval"]), status_text, water_text])


func _check_height_fallback() -> void:
	# 第 28 项：通过 UI 应用“最高 1.2 / 最低 1.8 / 间隔 2”（最低高于最高且范围内没有任何奇数格点），
	# 核对降级为常数平面 1.5 米、全部顶点等于 1.5、无负高度/湖泊/水体子节点、底座顶面回到 0，且状态提示如实说明降级。
	var generation_before: int = int(_terrain.get("generation_count"))
	await _apply_height_values(1.2, 1.8, 2)
	var levels: PackedFloat32Array = _terrain.get("available_levels_m")
	var vertex_heights: PackedFloat32Array = _vertex_heights()
	var summary: Dictionary = _height_array_summary(vertex_heights)
	var all_constant: bool = true
	for height in vertex_heights:
		if absf(height - EXPECTED_FALLBACK_HEIGHT_M) > 1e-5:
			all_constant = false
			break
	var records: Array = _terrain.get("water_records") as Array
	var fallback_ok: bool = bool(_terrain.get("height_fallback_used")) and _levels_equal(levels, [EXPECTED_FALLBACK_HEIGHT_M]) and absf(float(_terrain.get("effective_min_height_m")) - EXPECTED_FALLBACK_HEIGHT_M) <= 1e-5 and absf(float(_terrain.get("effective_max_height_m")) - EXPECTED_FALLBACK_HEIGHT_M) <= 1e-5 and absf(float(summary["min"]) - EXPECTED_FALLBACK_HEIGHT_M) <= 1e-4 and absf(float(summary["max"]) - EXPECTED_FALLBACK_HEIGHT_M) <= 1e-4 and all_constant
	var water_ok: bool = int(_terrain.get("negative_vertex_count")) == 0 and int(_terrain.get("water_basin_count")) == 0 and records.is_empty() and _water_root.get_child_count() == 0 and absf(float(_terrain.get("base_top_y_m"))) <= 1e-5
	var status_text: String = _height_status_label.text
	var ui_ok: bool = status_text.contains("没有合法格点") and status_text.contains("降级为常数平面") and status_text.contains("1.50") and status_text.contains("交换") and _water_status_label.text.contains("湖泊：0 处") and _water_status_label.text.contains("负高度顶点 0 个")
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var ok: bool = fallback_ok and water_ok and ui_ok and int(_terrain.get("generation_count")) == generation_before + 1 and fit_points.size() == EXPECTED_VERTEX_COUNT + 8 and _vertices.size() == EXPECTED_VERTEX_COUNT and _indices.size() == EXPECTED_TRIANGLE_COUNT * 3
	_check(ok, "28", "无合法格点降级常数平面", "输入 最高 1.2 / 最低 1.8 / 间隔 2 → 请求范围 1.20~1.80 内无合法格点；height_fallback_used=%s，格点=%s；16,384 个顶点全部为 1.50 m=%s（实测 %.3f~%.3f）；负顶点=%d、湖泊=%d、Water 子节点=%d、water_records=%d；base_top_y=%.3f；取景点 %d（期望 16,392 = 16,384+8+0）；高度状态：“%s”；水体状态：“%s”。" % [str(_terrain.get("height_fallback_used")), str(Array(levels)), str(all_constant), float(summary["min"]), float(summary["max"]), int(_terrain.get("negative_vertex_count")), int(_terrain.get("water_basin_count")), _water_root.get_child_count(), records.size(), float(_terrain.get("base_top_y_m")), fit_points.size(), status_text, _water_status_label.text])


func _check_positive_only_clears_water() -> void:
	# 第 29 项：先用 UI 恢复默认（应重新出现 2 个湖泊），再应用纯正范围“最高 5 / 最低 1 / 间隔 1”：
	# 水体必须清空、负顶点为 0 且无报错；再重复应用与恢复默认、再重建一次，确认 Water 子节点既不残留旧湖也不累积。
	await _apply_height_values(DESIGN_MAX_HEIGHT_M, DESIGN_MIN_HEIGHT_M, DESIGN_INTERVAL)
	var lakes_before: int = int(_terrain.get("water_basin_count"))
	var nodes_before: int = _water_root.get_child_count()
	var setup_lake_info: Dictionary = _current_lake_info()
	var setup_ok: bool = lakes_before == EXPECTED_DEFAULT_LAKE_COUNT and nodes_before == EXPECTED_DEFAULT_LAKE_COUNT and bool(setup_lake_info["ok"]) and _heights_equal(_heights, _default_heights)
	await _apply_height_values(5.0, 1.0, 1)
	var levels: PackedFloat32Array = _terrain.get("available_levels_m")
	var vertex_heights: PackedFloat32Array = _vertex_heights()
	var errors: Dictionary = _lattice_errors(vertex_heights, levels, 1.0, 5.0)
	var summary: Dictionary = _height_array_summary(vertex_heights)
	var cleared_records: Array = _terrain.get("water_records") as Array
	var generation_one: int = int(_terrain.get("generation_count"))
	var cleared_ok: bool = (not bool(_terrain.get("height_fallback_used"))) and _levels_equal(levels, EXPECTED_POSITIVE_ONLY_LEVELS) and int(errors["lattice_errors"]) == 0 and int(errors["range_errors"]) == 0 and int(_terrain.get("negative_vertex_count")) == 0 and int(_terrain.get("water_basin_count")) == 0 and cleared_records.is_empty() and _water_root.get_child_count() == 0 and absf(float(_terrain.get("base_top_y_m"))) <= 1e-5
	var clear_status_text: String = _height_status_label.text
	var clear_water_text: String = _water_status_label.text
	var clear_ui_ok: bool = clear_status_text.contains("实际生效") and clear_status_text.contains("1.00") and clear_status_text.contains("5.00") and clear_water_text.contains("湖泊：0 处") and clear_water_text.contains("负高度顶点 0 个")
	# 在再次应用与恢复默认之前快照“刚应用纯正范围”的清空状态：打印必须使用这些值，不能误用恢复默认后的 2 湖 / 2,446 个负顶点。
	var cleared_negative: int = int(_terrain.get("negative_vertex_count"))
	var cleared_basin_count: int = int(_terrain.get("water_basin_count"))
	var cleared_water_nodes: int = _water_root.get_child_count()
	var cleared_records_count: int = cleared_records.size()
	var cleared_base_top: float = float(_terrain.get("base_top_y_m"))
	await _apply_height_values(5.0, 1.0, 1)
	var second_cleared_records: Array = _terrain.get("water_records") as Array
	var second_clear_ok: bool = int(_terrain.get("generation_count")) == generation_one + 1 and _water_root.get_child_count() == 0 and second_cleared_records.is_empty() and int(_terrain.get("water_basin_count")) == 0
	await _apply_height_values(DESIGN_MAX_HEIGHT_M, DESIGN_MIN_HEIGHT_M, DESIGN_INTERVAL)
	var restored_info: Dictionary = _current_lake_info()
	var restored_ok: bool = _heights_equal(_heights, _default_heights) and _lake_signature(_terrain.get("water_records") as Array) == _default_lake_signature and int(_terrain.get("water_basin_count")) == EXPECTED_DEFAULT_LAKE_COUNT and _water_root.get_child_count() == EXPECTED_DEFAULT_LAKE_COUNT and bool(restored_info["ok"]) and absf(float(_terrain.get("base_top_y_m")) + 4.0) <= 0.001 and _water_status_label.text.contains("湖泊：2 处") and _water_status_label.text.contains("负高度顶点 2446 个")
	_terrain.call("generate_terrain")
	await process_frame
	await process_frame
	_refresh_arrays()
	var final_records: Array = _terrain.get("water_records") as Array
	var no_accumulation_ok: bool = _water_root.get_child_count() == EXPECTED_DEFAULT_LAKE_COUNT and final_records.size() == EXPECTED_DEFAULT_LAKE_COUNT and int(_terrain.get("water_basin_count")) == EXPECTED_DEFAULT_LAKE_COUNT and _heights_equal(_heights, _default_heights)
	var restored_lake_count: int = int(_terrain.get("water_basin_count"))
	var restored_node_count: int = _water_root.get_child_count()
	var final_water_nodes: int = _water_root.get_child_count()
	var ok: bool = setup_ok and cleared_ok and clear_ui_ok and second_clear_ok and restored_ok and no_accumulation_ok
	_check(ok, "29", "正高度区间清空水体且重建不残留", "默认重建后湖泊 %d 个/Water 节点 %d 个（独立 BFS 一致=%s）；应用 最高 5 / 最低 1 / 间隔 1 → 格点 %s，实测高度 %.1f~%.1f，非格点 %d、越界 %d；恢复前快照：负顶点 %d、湖泊 %d、Water 子节点 %d、records %d、base_top_y=%.2f；高度状态：“%s”；水体状态：“%s”。再次应用仍为空=%s；恢复默认 11/-4/1 后高度/湖泊逐项复现=%s（湖泊 %d、节点 %d）；再直接重建一次后 Water 节点仍 %d 个（不残留不累积=%s）。" % [lakes_before, nodes_before, str(bool(setup_lake_info["ok"])), str(Array(levels)), float(summary["min"]), float(summary["max"]), int(errors["lattice_errors"]), int(errors["range_errors"]), cleared_negative, cleared_basin_count, cleared_water_nodes, cleared_records_count, cleared_base_top, clear_status_text, clear_water_text, str(second_clear_ok), str(restored_ok), restored_lake_count, restored_node_count, final_water_nodes, str(no_accumulation_ok)])


func _check_height_swap() -> void:
	# 第 30 项：通过 UI 输入“最高 -1 / 最低 5 / 间隔 1”（最低>最高），核对按交换后的 -1..5 计算、格点 7 个、
	# 状态提示明确写出交换与生效范围、UI 保留用户原始输入，底座/湖泊/取景点同步更新。
	var generation_before: int = int(_terrain.get("generation_count"))
	await _apply_height_values(-1.0, 5.0, 1)
	var levels: PackedFloat32Array = _terrain.get("available_levels_m")
	var vertex_heights: PackedFloat32Array = _vertex_heights()
	var errors: Dictionary = _lattice_errors(vertex_heights, levels, -1.0, 5.0)
	var summary: Dictionary = _height_array_summary(vertex_heights)
	var lake_info: Dictionary = _current_lake_info()
	var lake_count: int = int(lake_info["component_count"])
	var note: String = str(_terrain.get("height_settings_note"))
	var status_text: String = _height_status_label.text
	var ui_inputs: Dictionary = _panel.call("get_height_inputs")
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var fields_ok: bool = absf(float(_terrain.get("max_height_m")) + 1.0) <= 1e-5 and absf(float(_terrain.get("min_height_m")) - 5.0) <= 1e-5 and absf(float(_terrain.get("requested_min_height_m")) + 1.0) <= 1e-5 and absf(float(_terrain.get("requested_max_height_m")) - 5.0) <= 1e-5 and absf(float(_terrain.get("effective_min_height_m")) + 1.0) <= 1e-5 and absf(float(_terrain.get("effective_max_height_m")) - 5.0) <= 1e-5 and int(_terrain.get("height_interval_used")) == 1 and not bool(_terrain.get("height_fallback_used"))
	var lattice_ok: bool = _levels_equal(levels, EXPECTED_SWAP_LEVELS) and int(errors["lattice_errors"]) == 0 and int(errors["range_errors"]) == 0 and absf(float(summary["min"]) + 1.0) <= 0.001 and absf(float(summary["max"]) - 5.0) <= 0.001
	var note_ok: bool = _contains_han(note) and note.contains("最低高度高于最高高度") and note.contains("交换") and note.contains("实际生效") and status_text.contains("交换") and status_text.contains("-1.00") and status_text.contains("5.00")
	var ui_ok: bool = absf(float(ui_inputs["max_height"]) + 1.0) <= 0.02 and absf(float(ui_inputs["min_height"]) - 5.0) <= 0.02 and int(ui_inputs["interval"]) == 1
	var base_and_fit_ok: bool = absf(float(_terrain.get("base_top_y_m")) + 1.0) <= 0.001 and fit_points.size() == EXPECTED_VERTEX_COUNT + 8 + lake_count * 8 and bool(lake_info["ok"])
	var ok: bool = fields_ok and lattice_ok and note_ok and ui_ok and base_and_fit_ok and int(_terrain.get("generation_count")) == generation_before + 1
	_check(ok, "30", "最低高于最高交换与提示", "输入 最高 -1 / 最低 5 / 间隔 1 → 导出字段仍为最高 %.1f、最低 %.1f；requested 排序为 %.1f~%.1f，格点 %s（期望 -1..5 共 7 个），实际生效 %.1f~%.1f，实测高度 %.1f~%.1f，非格点 %d、越界 %d；独立 BFS 湖泊 %d 个、记录/方盒/节点一致=%s；取景点 %d（期望 16,384+8+%d×8）；base_top_y=%.2f；说明：“%s”；UI 保留用户输入 最高 %.1f / 最低 %.1f / 间隔 %d。状态标签：“%s”" % [float(_terrain.get("max_height_m")), float(_terrain.get("min_height_m")), float(_terrain.get("requested_min_height_m")), float(_terrain.get("requested_max_height_m")), str(Array(levels)), float(_terrain.get("effective_min_height_m")), float(_terrain.get("effective_max_height_m")), float(summary["min"]), float(summary["max"]), int(errors["lattice_errors"]), int(errors["range_errors"]), lake_count, str(bool(lake_info["ok"])), fit_points.size(), lake_count, float(_terrain.get("base_top_y_m")), note, float(ui_inputs["max_height"]), float(ui_inputs["min_height"]), int(ui_inputs["interval"]), status_text])


func _check_height_restore_default() -> void:
	# 第 31 项：用 UI 应用回默认“最高 11 / 最低 -4 / 间隔 1”，核对 16 个格点、高度/湖泊/底座/取景点/状态完全回到默认基线。
	var generation_before: int = int(_terrain.get("generation_count"))
	await _apply_height_values(DESIGN_MAX_HEIGHT_M, DESIGN_MIN_HEIGHT_M, DESIGN_INTERVAL)
	var levels: PackedFloat32Array = _terrain.get("available_levels_m")
	var lake_info: Dictionary = _current_lake_info()
	var sizes: Array = lake_info["component_sizes"]
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var ui_inputs: Dictionary = _panel.call("get_height_inputs")
	var status_text: String = _height_status_label.text
	var sizes_ok: bool = sizes.size() == EXPECTED_DEFAULT_LAKE_SIZES.size() and int(sizes[0]) == 2409 and int(sizes[1]) == 37
	var ok: bool = _heights_equal(_heights, _default_heights) and hash(_vertices) == _default_vertices_hash and _lake_signature(_terrain.get("water_records") as Array) == _default_lake_signature and _levels_equal(levels, EXPECTED_DEFAULT_LEVELS) and bool(lake_info["ok"]) and sizes_ok and int(_terrain.get("water_basin_count")) == EXPECTED_DEFAULT_LAKE_COUNT and _water_root.get_child_count() == EXPECTED_DEFAULT_LAKE_COUNT and fit_points.size() == EXPECTED_DEFAULT_FIT_POINT_COUNT and absf(float(_terrain.get("base_top_y_m")) + 4.0) <= 0.001 and absf(float(ui_inputs["max_height"]) - 11.0) <= 0.02 and absf(float(ui_inputs["min_height"]) + 4.0) <= 0.02 and int(ui_inputs["interval"]) == 1 and status_text.contains("实际生效") and status_text.contains("-4.00") and status_text.contains("11.00") and status_text.contains("16 个格点") and int(_terrain.get("generation_count")) == generation_before + 1
	_check(ok, "31", "高度恢复默认后完全复现", "通过界面应用 最高 11 / 最低 -4 / 间隔 1：格点 %s（16 个）；16,384 个顶点高度与默认基线逐项一致=%s，顶点哈希一致=%s；独立 BFS 湖泊 %d 个（顶点数 %s，期望 [2409, 37]）与默认记录签名一致=%s；Water 子节点 %d 个；取景点 %d（期望 16,408）；base_top_y=%.2f；UI 输入 最高 %.1f / 最低 %.1f / 间隔 %d；高度状态：“%s”。" % [str(Array(levels)), str(_heights_equal(_heights, _default_heights)), str(hash(_vertices) == _default_vertices_hash), int(lake_info["component_count"]), str(sizes), str(_lake_signature(_terrain.get("water_records") as Array) == _default_lake_signature), _water_root.get_child_count(), fit_points.size(), float(_terrain.get("base_top_y_m")), float(ui_inputs["max_height"]), float(ui_inputs["min_height"]), int(ui_inputs["interval"]), status_text])


func _int_arrays_equal(first: PackedInt32Array, second: PackedInt32Array) -> bool:
	# 逐项比较两个顶点索引数组（升序）；长度或任一元素不同即返回 false。
	if first.size() != second.size():
		return false
	for index in first.size():
		if first[index] != second[index]:
			return false
	return true


func _independent_components(heights: PackedFloat32Array, side: int) -> Array:
	# 独立 4 邻域 BFS：只把高度 < 0 的顶点当负点；负点按（高度升序、索引升序）依次作为起点，上下左右连通，
	# 返回按发现顺序排列的组件列表（成员索引升序、最低/最高高度与 ix/iz 范围）。
	var negative_indices: Array[int] = []
	for index in heights.size():
		if heights[index] < 0.0:
			negative_indices.append(index)
	negative_indices.sort_custom(func(a: int, b: int) -> bool:
		if heights[a] == heights[b]:
			return a < b
		return heights[a] < heights[b]
	)
	var visited := PackedByteArray()
	visited.resize(side * side)
	var offsets: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	var components: Array = []
	for start_index in negative_indices:
		if visited[start_index] != 0:
			continue
		var queue: Array[int] = [start_index]
		visited[start_index] = 1
		var head: int = 0
		var members: Array[int] = []
		while head < queue.size():
			var current: int = queue[head]
			head += 1
			members.append(current)
			var current_ix: int = current % side
			var current_iz: int = int(current / side)
			for offset in offsets:
				var next_ix: int = current_ix + offset.x
				var next_iz: int = current_iz + offset.y
				if next_ix < 0 or next_ix >= side or next_iz < 0 or next_iz >= side:
					continue
				var next_index: int = next_iz * side + next_ix
				if visited[next_index] == 0 and heights[next_index] < 0.0:
					visited[next_index] = 1
					queue.append(next_index)
		var min_height: float = INF
		var max_height: float = -INF
		var min_ix: int = side
		var max_ix: int = -1
		var min_iz: int = side
		var max_iz: int = -1
		for member_index in members:
			min_height = minf(min_height, heights[member_index])
			max_height = maxf(max_height, heights[member_index])
			min_ix = mini(min_ix, member_index % side)
			max_ix = maxi(max_ix, member_index % side)
			min_iz = mini(min_iz, int(member_index / side))
			max_iz = maxi(max_iz, int(member_index / side))
		members.sort()
		components.append({"members": PackedInt32Array(members), "min_height": min_height, "max_height": max_height, "min_ix": min_ix, "max_ix": max_ix, "min_iz": min_iz, "max_iz": max_iz})
	return components


func _evaluate_lakes(heights: PackedFloat32Array, side: int, cell_m: float, half_m: float, margin: float, records: Array, water_root: Node3D) -> Dictionary:
	# 用独立 BFS 组件逐项核对水体记录与节点：数量/顺序/顶点集合、最低最高高度、方盒尺寸与中心、顶面 y=0、底面低于最低顶点、
	# 全部负顶点被方盒覆盖、节点命名 Lake_XX 与 BoxMesh 尺寸/位置/不投影。返回 ok 与错误计数、组件尺寸等汇总。
	var components: Array = _independent_components(heights, side)
	var children: Array = water_root.get_children() if water_root != null else []
	var component_sizes: Array = []
	var negative_total: int = 0
	var records_ok: bool = true
	var node_errors: int = 0
	var top_errors: int = 0
	var bottom_errors: int = 0
	var coverage_missing: int = 0
	var boxes: Array = []
	for component_index in components.size():
		var component: Dictionary = components[component_index]
		var members: PackedInt32Array = component["members"]
		var member_count: int = members.size()
		negative_total += member_count
		component_sizes.append(member_count)
		var min_height: float = float(component["min_height"])
		var max_height: float = float(component["max_height"])
		var min_ix: int = int(component["min_ix"])
		var max_ix: int = int(component["max_ix"])
		var min_iz: int = int(component["min_iz"])
		var max_iz: int = int(component["max_iz"])
		# 按规格独立推导方盒：负顶点单元格外沿（各半格），顶面 y=0，底面 = 最低顶点 − 余量；不裁剪地形边界。
		var bounds_min := Vector3(-half_m + float(min_ix) * cell_m - cell_m * 0.5, min_height - margin, -half_m + float(min_iz) * cell_m - cell_m * 0.5)
		var bounds_max := Vector3(-half_m + float(max_ix) * cell_m + cell_m * 0.5, 0.0, -half_m + float(max_iz) * cell_m + cell_m * 0.5)
		var box_size: Vector3 = bounds_max - bounds_min
		var box_center: Vector3 = (bounds_min + bounds_max) * 0.5
		boxes.append({"min": bounds_min, "max": bounds_max, "size": box_size, "center": box_center, "members": members})
		if absf(bounds_max.y) > 1e-6:
			top_errors += 1
		if bounds_min.y > min_height + 1e-6 or bounds_min.y >= 0.0:
			bottom_errors += 1
		# 组件内每个负顶点的 X/Z 都必须落在本组件推导出的方盒范围内（覆盖负顶点单元格外沿）。
		for member_index in members:
			var px: float = -half_m + float(member_index % side) * cell_m
			var pz: float = -half_m + float(int(member_index / side)) * cell_m
			if px < bounds_min.x - 1e-5 or px > bounds_max.x + 1e-5 or pz < bounds_min.z - 1e-5 or pz > bounds_max.z + 1e-5:
				coverage_missing += 1
		# 逐项核对记录与本组件的独立结果。
		var record: Dictionary = records[component_index] if component_index < records.size() else {}
		if record.is_empty():
			records_ok = false
		else:
			var record_members: PackedInt32Array = record.get("vertex_indices", PackedInt32Array())
			var record_size: Vector3 = record.get("box_size_m", Vector3.ZERO)
			var record_center: Vector3 = record.get("box_center_m", Vector3.ZERO)
			var record_min: Vector3 = record.get("box_bounds_min_m", Vector3.ZERO)
			var record_max: Vector3 = record.get("box_bounds_max_m", Vector3.ZERO)
			if int(record.get("lake_number", -1)) != component_index + 1 or int(record.get("vertex_count", -1)) != member_count or not _int_arrays_equal(record_members, members):
				records_ok = false
			if absf(float(record.get("min_height_m", 99.0)) - min_height) > 1e-4 or absf(float(record.get("max_height_m", -99.0)) - max_height) > 1e-4:
				records_ok = false
			if record_size.distance_to(box_size) > 1e-4 or record_center.distance_to(box_center) > 1e-4 or record_min.distance_to(bounds_min) > 1e-4 or record_max.distance_to(bounds_max) > 1e-4:
				records_ok = false
		# 逐项核对 Water 子节点：名称、BoxMesh 尺寸/位置、不投影。
		if component_index >= children.size():
			node_errors += 1
			continue
		var child: Node = children[component_index]
		var mesh_instance := child as MeshInstance3D
		var expected_name: String = "Lake_%02d" % (component_index + 1)
		if String(child.name) != expected_name or mesh_instance == null:
			node_errors += 1
			continue
		var box_mesh := mesh_instance.mesh as BoxMesh
		if box_mesh == null or box_mesh.size.distance_to(box_size) > 1e-4 or mesh_instance.position.distance_to(box_center) > 1e-4 or mesh_instance.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			node_errors += 1
	if records.size() != components.size():
		records_ok = false
	# 全部负顶点必须至少被一个方盒的 XZ 覆盖（“每个连通洼地对应一个盒子”的覆盖侧）。
	for component in components:
		for member_index in (component["members"] as PackedInt32Array):
			var px: float = -half_m + float(member_index % side) * cell_m
			var pz: float = -half_m + float(int(member_index / side)) * cell_m
			var covered: bool = false
			for box in boxes:
				var box_min: Vector3 = box["min"]
				var box_max: Vector3 = box["max"]
				if px >= box_min.x - 1e-5 and px <= box_max.x + 1e-5 and pz >= box_min.z - 1e-5 and pz <= box_max.z + 1e-5:
					covered = true
					break
			if not covered:
				coverage_missing += 1
	var ok: bool = components.size() == records.size() and records.size() == children.size() and records_ok and node_errors == 0 and top_errors == 0 and bottom_errors == 0 and coverage_missing == 0
	return {"ok": ok, "components": components, "component_count": components.size(), "component_sizes": component_sizes, "negative_vertices": negative_total, "record_count": records.size(), "node_count": children.size(), "records_ok": records_ok, "node_errors": node_errors, "top_errors": top_errors, "bottom_errors": bottom_errors, "coverage_missing": coverage_missing, "boxes": boxes}


func _current_lake_info() -> Dictionary:
	# 以当前网格顶点高度运行独立湖泊评估（4 邻域 BFS + 方盒/记录/节点核对），供默认检查与各次高度重建复用。
	return _evaluate_lakes(_vertex_heights(), DESIGN_SIDE, DESIGN_SIZE_M / float(DESIGN_SIDE - 1), DESIGN_SIZE_M * 0.5, DESIGN_WATER_MARGIN_M, _terrain.get("water_records") as Array, _water_root)


func _check_lakes_bfs_default() -> void:
	# 第 32 项：默认状态独立 BFS 必须得到 2,446 个负顶点、2 个 4 邻域连通湖泊（发现顺序 2,409 与 37 个顶点），
	# 且 water_records 的 lake_number、vertex_count、顶点索引数组（升序）、最低/最高高度与独立组件逐项一致。
	var info: Dictionary = _current_lake_info()
	var sizes: Array = info["component_sizes"]
	var sizes_ok: bool = sizes.size() == EXPECTED_DEFAULT_LAKE_SIZES.size() and int(sizes[0]) == 2409 and int(sizes[1]) == 37
	var ok: bool = bool(info["ok"]) and int(info["component_count"]) == EXPECTED_DEFAULT_LAKE_COUNT and int(info["negative_vertices"]) == EXPECTED_DEFAULT_NEGATIVE_VERTICES and sizes_ok and int(_terrain.get("water_basin_count")) == EXPECTED_DEFAULT_LAKE_COUNT and int(_terrain.get("negative_vertex_count")) == EXPECTED_DEFAULT_NEGATIVE_VERTICES and absf(float(_terrain.get("water_level_m")) - DESIGN_WATER_LEVEL_M) <= 1e-9 and _water_root.get_child_count() == EXPECTED_DEFAULT_LAKE_COUNT
	_check(ok, "32", "湖泊独立 4 邻域 BFS 与记录", "水位 %.1f m；独立读取当前网格 16,384 个顶点 Y（不依赖 terrain 的湖泊字段），仅把 Y<0 顶点当负点做上下左右 4 邻域 BFS：负顶点 %d 个（期望 2,446），连通洼地 %d 个、按发现顺序顶点数 %s（期望 [2409, 37]）；water_records 的编号/成员集合/最低最高高度/顺序与独立结果一致=%s（records=%d、Water 子节点=%d、water_basin_count=%d、negative_vertex_count=%d）。" % [float(_terrain.get("water_level_m")), int(info["negative_vertices"]), int(info["component_count"]), str(sizes), str(bool(info["records_ok"])), int(info["record_count"]), int(info["node_count"]), int(_terrain.get("water_basin_count")), int(_terrain.get("negative_vertex_count"))])


func _check_lake_boxes_default() -> void:
	# 第 33 项：默认状态核对每个湖泊方盒的几何与覆盖：XZ 范围 = 负顶点单元格外沿、顶面 y=0、底面=最低顶点−0.05、
	# 负顶点全部被覆盖；节点名为 Lake_01/Lake_02 且 BoxMesh 尺寸/位置与独立推导一致，不投影。
	var info: Dictionary = _current_lake_info()
	var boxes: Array = info["boxes"]
	var box_parts := PackedStringArray()
	for box_index in boxes.size():
		var box: Dictionary = boxes[box_index]
		var box_min: Vector3 = box["min"]
		var box_max: Vector3 = box["max"]
		var box_size: Vector3 = box["size"]
		var box_center: Vector3 = box["center"]
		box_parts.append("#%d 中心(%.2f,%.2f,%.2f) 尺寸(%.2f×%.2f×%.2f) 顶=%.3f 底=%.3f" % [box_index + 1, box_center.x, box_center.y, box_center.z, box_size.x, box_size.y, box_size.z, box_max.y, box_min.y])
	var ok: bool = bool(info["ok"]) and int(info["component_count"]) == EXPECTED_DEFAULT_LAKE_COUNT and int(info["record_count"]) == EXPECTED_DEFAULT_LAKE_COUNT and int(info["node_count"]) == EXPECTED_DEFAULT_LAKE_COUNT and int(info["top_errors"]) == 0 and int(info["bottom_errors"]) == 0 and int(info["coverage_missing"]) == 0 and int(info["node_errors"]) == 0
	_check(ok, "33", "湖泊方盒几何、顶/底面与覆盖", "独立 BFS 的 %d 个洼地各对应一个方盒：%s；覆盖核对：2,446 个负顶点均在所属方盒 XZ 内且全部负顶点至少被一个方盒覆盖，覆盖缺漏 %d 处；顶面偏离 y=0 的水体 %d 个；底面高于最低顶点或不为负的水体 %d 个；water_records 不一致=%s、子节点异常 %d 个；记录/组件/节点数量=%d/%d/%d。" % [int(info["component_count"]), "；".join(box_parts), int(info["coverage_missing"]), int(info["top_errors"]), int(info["bottom_errors"]), str(bool(info["records_ok"])), int(info["node_errors"]), int(info["record_count"]), int(info["component_count"]), int(info["node_count"])])


func _send_mouse_button(button_index: int, pressed: bool, position: Vector2) -> void:
	# 向根视口投递一次真实鼠标按键事件（左键/右键/滚轮）：经过 GUI 命中测试后落入主场景 _unhandled_input，与真实输入同一路径。
	var event := InputEventMouseButton.new()
	event.button_index = button_index
	event.pressed = pressed
	event.position = position
	if button_index == MOUSE_BUTTON_LEFT:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	root.push_input(event)


func _send_mouse_motion(position: Vector2, relative: Vector2) -> void:
	# 投递一次按住左键的鼠标移动事件；主场景只把 relative 累加到 _pending_drag_delta，不在事件回调里触碰相机。
	var event := InputEventMouseMotion.new()
	event.position = position
	event.relative = relative
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event)


func _send_key(keycode: int) -> void:
	# 投递一次非重复的键盘按下事件：用于 R 重置与空格转台交互路径。
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	root.push_input(event)


func _aabb_center(points: PackedVector3Array) -> Vector3:
	# 计算一组点的轴对齐包围盒中心：转台取景的注视点应等于当前取景点包围盒中心，用它独立核对。
	if points.is_empty():
		return Vector3.ZERO
	var bounds := AABB(points[0], Vector3.ZERO)
	for point in points:
		bounds = bounds.expand(point)
	return bounds.get_center()


func _turntable_required_distance(fit_points: PackedVector3Array, state: Dictionary) -> float:
	# 独立计算转台整圈所需距离：在当前 pitch 与内容区限值下，对 0°、15°…345° 共 24 个 yaw 逐一求“全部取景点不越界”的
	# 最小相机深度（不含 1.02 安全余量），取 24 个方向的最大值；与开启转台时锁定的 fit_distance 比较即可验证一次性整圈取景。
	var viewport_size: Vector2 = root.get_visible_rect().size
	var aspect: float = viewport_size.x / maxf(viewport_size.y, 1.0)
	var half_height_tan: float = tan(deg_to_rad(_camera.fov) * 0.5)
	var half_width_tan: float = half_height_tan * aspect
	var center_ndc: Vector2 = state["view_center_ndc"]
	var half_ndc: Vector2 = state["view_half_ndc"]
	var x_positive_bound: float = center_ndc.x + half_ndc.x
	var x_negative_magnitude: float = half_ndc.x - center_ndc.x
	var y_positive_bound: float = center_ndc.y + half_ndc.y
	var y_negative_magnitude: float = half_ndc.y - center_ndc.y
	var pitch_rad: float = deg_to_rad(clampf(float(state["pitch_deg"]), 8.0, 80.0))
	var target: Vector3 = state["target"]
	var required_max: float = _camera.near * 4.0
	for sample_index in 24:
		var yaw_rad: float = deg_to_rad(float(sample_index) * 15.0)
		var offset_dir := Vector3(sin(yaw_rad) * cos(pitch_rad), sin(pitch_rad), cos(yaw_rad) * cos(pitch_rad)).normalized()
		var forward: Vector3 = -offset_dir
		var right: Vector3 = forward.cross(Vector3.UP).normalized()
		var up: Vector3 = right.cross(forward).normalized()
		for point in fit_points:
			var relative: Vector3 = point - target
			var along: float = relative.dot(offset_dir)
			var lateral: float = relative.dot(right)
			var vertical: float = relative.dot(up)
			# 由 NDC 边界反解每个采样点所需景深：正方向除以正限值，负方向除以负限值的绝对值。
			var depth_x: float = lateral / (x_positive_bound * half_width_tan) if lateral >= 0.0 else (-lateral) / (x_negative_magnitude * half_width_tan)
			var depth_y: float = vertical / (y_positive_bound * half_height_tan) if vertical >= 0.0 else (-vertical) / (y_negative_magnitude * half_height_tan)
			required_max = maxf(required_max, along + maxf(depth_x, depth_y))
	return required_max


func _key_control_names() -> Array[String]:
	# 面板默认展开时要求可见且完整落在面板矩形内的关键控件清单（标题、按钮、输入、滑杆、数值与状态标签）。
	return ["TitleLabel", "CollapseButton", "SeedSpin", "RandomSeedButton", "SeedStatusLabel", "MaxHeightSpin", "MinHeightSpin", "IntervalSpin", "ApplyHeightButton", "HeightHintLabel", "HeightStatusLabel", "SunStrengthSlider", "SunElevationSlider", "SunAzimuthSlider", "SunStrengthValue", "SunElevationValue", "SunAzimuthValue", "WaterStatusLabel"]


func _all_key_controls_inside_panel(panel_rect: Rect2) -> bool:
	# 关键控件逐个检查：存在、在场景树中可见、全局矩形完全落入面板矩形（1.5 像素容差）；任一不满足即返回 false。
	for control_name in _key_control_names():
		var control: Control = _find_panel_control(control_name)
		if control == null or not control.is_visible_in_tree():
			return false
		var rect: Rect2 = control.get_global_rect()
		if rect.position.x < panel_rect.position.x - 1.5 or rect.position.y < panel_rect.position.y - 1.5 or rect.end.x > panel_rect.end.x + 1.5 or rect.end.y > panel_rect.end.y + 1.5:
			return false
	return true


func _check_drag_hot_path_and_release() -> void:
	# 第 35、36 项：先 R 重置并以真实左键事件进入拖动，连续 4 帧各推送 100 次 motion（合计 400 次，位移 (0.5,-0.25)/次）：
	# 仅计时同步 push_input 循环（250 ms 门槛只作防止量级退化的检查，不是性能评分；主性能证据是 README 中同 harness 的 v1/v2 对比）；
	# 验证按下即锁定注视点/取景距离、每帧最多应用一次角度且同帧内相机不动、注视点/距离/取景重建计数在拖动中保持不变、
	# 相机公式与 yaw/pitch 公式正确、地形与网格不被触碰。松手后：输入回调内不触发取景，下一帧只做一次完整取景计算并把计数 +1、
	# 以锁定画面为起点开始 0.22 秒 smoothstep 平滑过渡（settling）；过渡逐帧只插值不重算取景、逐帧相机位移连续无单帧瞬移，
	# 结束后处于最终取景且不裁切，全程保留鼠标旋转结果与缩放倍率。
	_send_key(KEY_R)
	await process_frame
	await process_frame
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var state_before: Dictionary = _main.call("get_view_state")
	var count_before: int = int(state_before["framing_rebuild_count"])
	var generation_before: int = int(_terrain.get("generation_count"))
	var mesh_rid_before: RID = _surface.mesh.get_rid()
	var heights_hash_before: int = hash(_heights)
	var water_children_before: int = _water_root.get_child_count()
	var starting_yaw: float = float(state_before["yaw_deg"])
	var starting_pitch: float = float(state_before["pitch_deg"])
	_send_mouse_button(MOUSE_BUTTON_LEFT, true, Vector2(600.0, 450.0))
	var press_state: Dictionary = _main.call("get_view_state")
	var locked_target: Vector3 = press_state["target"]
	var locked_fit_distance: float = float(press_state["fit_distance"])
	var locked_zoom: float = float(press_state["zoom_factor"])
	var press_count: int = int(press_state["framing_rebuild_count"])
	var press_ok: bool = bool(press_state["dragging"]) and not bool(press_state["settling"]) and press_count == count_before and locked_target.distance_to(state_before["target"] as Vector3) <= 1e-5 and absf(locked_fit_distance - float(state_before["fit_distance"])) <= 1e-5 and absf(locked_zoom - 1.0) <= 1e-6
	var per_frame_dispatch_ms: Array[float] = []
	var dispatch_total_usec: int = 0
	var camera_immediate_errors: int = 0
	var stability_errors: int = 0
	var formula_errors: int = 0
	var count_during: int = press_count
	for frame_index in 4:
		var camera_before_frame: Transform3D = _camera.global_transform
		var frame_start_usec: int = Time.get_ticks_usec()
		for event_index in DRAG_EVENTS_PER_FRAME:
			var event_number: int = frame_index * DRAG_EVENTS_PER_FRAME + event_index
			_send_mouse_motion(Vector2(600.0 + float(event_number % 60), 450.0 + float(event_number % 20)), DRAG_RELATIVE_STEP)
		var frame_dispatch_usec: int = Time.get_ticks_usec() - frame_start_usec
		per_frame_dispatch_ms.append(float(frame_dispatch_usec) / 1000.0)
		dispatch_total_usec += frame_dispatch_usec
		# 同一帧内仅累积位移：在 _process 应用前相机位置与朝向必须完全不变。
		if _camera.global_transform.origin.distance_to(camera_before_frame.origin) > 1e-5 or not _camera.global_transform.basis.is_equal_approx(camera_before_frame.basis):
			camera_immediate_errors += 1
		await process_frame
		var state_now: Dictionary = _main.call("get_view_state")
		count_during = int(state_now["framing_rebuild_count"])
		var expected_yaw: float = wrapf(starting_yaw - float(frame_index + 1) * float(DRAG_EVENTS_PER_FRAME) * DRAG_RELATIVE_STEP.x * DRAG_SENSITIVITY, -180.0, 180.0)
		var expected_pitch: float = clampf(starting_pitch + float(frame_index + 1) * float(DRAG_EVENTS_PER_FRAME) * DRAG_RELATIVE_STEP.y * DRAG_SENSITIVITY, 8.0, 80.0)
		var target_same: bool = (state_now["target"] as Vector3).distance_to(locked_target) <= 1e-5
		var distance_same: bool = absf(float(state_now["fit_distance"]) - locked_fit_distance) <= 1e-5
		var yaw_ok: bool = absf(wrapf(float(state_now["yaw_deg"]) - expected_yaw, -180.0, 180.0)) <= 0.02
		var pitch_ok: bool = absf(float(state_now["pitch_deg"]) - expected_pitch) <= 0.02
		if not (target_same and distance_same and yaw_ok and pitch_ok and bool(state_now["dragging"]) and not bool(state_now["settling"]) and count_during == press_count):
			stability_errors += 1
		var formula: Dictionary = _camera_formula_error(state_now)
		if float(formula["position_error"]) > 1e-3 or float(formula["look_dot"]) < 0.9999:
			formula_errors += 1
	var state_after_drag: Dictionary = _main.call("get_view_state")
	var drag_end_camera: Transform3D = _camera.global_transform
	var drag_ms: float = float(dispatch_total_usec) / 1000.0
	var drag_ok: bool = press_ok and not bool(state_before["dragging"]) and bool(state_after_drag["dragging"]) and not bool(state_after_drag["settling"]) and stability_errors == 0 and formula_errors == 0 and camera_immediate_errors == 0 and drag_ms <= DRAG_BUDGET_MS and count_during == count_before and int(_terrain.get("generation_count")) == generation_before and _surface.mesh.get_rid() == mesh_rid_before and hash(_heights) == heights_hash_before and _water_root.get_child_count() == water_children_before
	var frame_ms_parts := PackedStringArray()
	for frame_ms in per_frame_dispatch_ms:
		frame_ms_parts.append("%.2f" % frame_ms)
	var per_frame_yaw: float = float(DRAG_EVENTS_PER_FRAME) * DRAG_RELATIVE_STEP.x * DRAG_SENSITIVITY
	var per_frame_pitch: float = absf(float(DRAG_EVENTS_PER_FRAME) * DRAG_RELATIVE_STEP.y * DRAG_SENSITIVITY)
	_check(drag_ok, "35", "拖动热路径：锁定、每帧合并、不重算取景与量级检查", "投递 %d 次 motion 事件（4 帧×%d 次，相对位移 %s/次）同步 push_input 循环耗时 %.3f ms（单事件 %.2f µs；250 ms 只是防止量级退化的宽门槛，不是性能评分，v1/v2 主性能证据见 README 性能实测；逐帧分发耗时 %s ms）；按下左键即锁定注视点 (%.3f, %.3f, %.3f) 与自动取景距离 %.3f；4 帧内每帧应用后注视点/距离/计数仍锁定（异常 %d 次），yaw %.2f° → %.2f°（每帧 −%.2f°）、pitch %.2f° → %.2f°（每帧 +%.2f°），与公式偏差 ≤0.02°；同帧内推送完 %d 个事件后相机位置/朝向未变（逐事件不重算；异常 %d 次），仅每帧 _process 应用一次（相机公式误差 >0.001 或视向错误 %d 次）；framing_rebuild_count 保持 %d，generation_count 保持 %d，网格 RID/高度哈希/Water 子节点数不变。" % [DRAG_EVENT_COUNT, DRAG_EVENTS_PER_FRAME, str(DRAG_RELATIVE_STEP), drag_ms, drag_ms * 1000.0 / float(DRAG_EVENT_COUNT), "/".join(frame_ms_parts), locked_target.x, locked_target.y, locked_target.z, locked_fit_distance, stability_errors, starting_yaw, float(state_after_drag["yaw_deg"]), per_frame_yaw, starting_pitch, float(state_after_drag["pitch_deg"]), per_frame_pitch, DRAG_EVENTS_PER_FRAME, camera_immediate_errors, formula_errors, count_during, int(_terrain.get("generation_count"))])
	# ---- 第 36 项：松手后的平滑过渡（settling）----
	_send_mouse_button(MOUSE_BUTTON_LEFT, false, Vector2(660.0, 470.0))
	var immediate_release_state: Dictionary = _main.call("get_view_state")
	var immediate_camera: Transform3D = _camera.global_transform
	var immediate_ok: bool = not bool(immediate_release_state["dragging"]) and not bool(immediate_release_state["settling"]) and int(immediate_release_state["framing_rebuild_count"]) == press_count and immediate_camera.origin.distance_to(drag_end_camera.origin) <= 1e-5 and immediate_camera.basis.is_equal_approx(drag_end_camera.basis)
	await process_frame
	# 松手后的第一帧：只做一次完整取景计算（计数 +1）并开始过渡；相机仍停在松手时的锁定取景上，不产生单帧瞬移。
	var settle_begin_state: Dictionary = _main.call("get_view_state")
	var begin_count: int = int(settle_begin_state["framing_rebuild_count"])
	var begin_camera_displacement: float = _camera.global_transform.origin.distance_to(drag_end_camera.origin)
	var begin_ok: bool = bool(settle_begin_state["settling"]) and begin_count == press_count + 1 and not bool(settle_begin_state["dragging"]) and (settle_begin_state["target"] as Vector3).distance_to(locked_target) <= 1e-4 and absf(float(settle_begin_state["fit_distance"]) - locked_fit_distance) <= 1e-4 and float(settle_begin_state["settle_progress"]) <= 0.001 and begin_camera_displacement <= 1e-3
	var settle_frames: int = 0
	var settle_count_errors: int = 0
	var settle_state_errors: int = 0
	var settle_formula_errors: int = 0
	var settle_progress_errors: int = 0
	var max_camera_step: float = 0.0
	var camera_path_length: float = 0.0
	var prev_camera_position: Vector3 = _camera.global_transform.origin
	var last_progress: float = float(settle_begin_state["settle_progress"])
	var settle_state: Dictionary = settle_begin_state
	var settle_guard: int = 0
	while bool(settle_state["settling"]) and settle_guard < 240:
		await process_frame
		settle_guard += 1
		settle_state = _main.call("get_view_state")
		settle_frames += 1
		var camera_position_now: Vector3 = _camera.global_transform.origin
		var camera_step: float = prev_camera_position.distance_to(camera_position_now)
		max_camera_step = maxf(max_camera_step, camera_step)
		camera_path_length += camera_step
		prev_camera_position = camera_position_now
		if int(settle_state["framing_rebuild_count"]) != begin_count:
			settle_count_errors += 1
		if bool(settle_state["dragging"]) or bool(settle_state["turntable_enabled"]) or absf(wrapf(float(settle_state["yaw_deg"]) - float(state_after_drag["yaw_deg"]), -180.0, 180.0)) > 1e-4 or absf(float(settle_state["pitch_deg"]) - float(state_after_drag["pitch_deg"])) > 1e-4 or absf(float(settle_state["zoom_factor"]) - 1.0) > 1e-6:
			settle_state_errors += 1
		var progress_now: float = float(settle_state["settle_progress"])
		if bool(settle_state["settling"]):
			if progress_now + 1e-6 < last_progress:
				settle_progress_errors += 1
			last_progress = progress_now
		var settle_formula: Dictionary = _camera_formula_error(settle_state)
		if float(settle_formula["position_error"]) > 1e-3 or float(settle_formula["look_dot"]) < 0.9999:
			settle_formula_errors += 1
	var final_state: Dictionary = settle_state
	var final_camera_position: Vector3 = _camera.global_transform.origin
	var final_count: int = int(final_state["framing_rebuild_count"])
	var final_fit_metrics: Dictionary = _measure_fit(fit_points, final_state["view_center_ndc"], final_state["view_half_ndc"])
	var final_formula: Dictionary = _camera_formula_error(final_state)
	var total_camera_displacement: float = drag_end_camera.origin.distance_to(final_camera_position)
	var max_step_ratio: float = max_camera_step / maxf(total_camera_displacement, 1e-9)
	var path_ratio: float = camera_path_length / maxf(total_camera_displacement, 1e-9)
	var settle_ok: bool = immediate_ok and begin_ok and settle_guard < 240 and not bool(final_state["settling"]) and settle_frames >= 3 and final_count == press_count + 1 and settle_count_errors == 0 and settle_state_errors == 0 and settle_formula_errors == 0 and settle_progress_errors == 0 and last_progress >= 0.5 and total_camera_displacement > 0.01 and max_step_ratio <= 0.40 and path_ratio <= 1.02 and int(final_fit_metrics["outside"]) == 0 and int(final_fit_metrics["too_close"]) == 0 and float(final_fit_metrics["max_excess"]) <= NDC_EPSILON and float(final_formula["position_error"]) <= 1e-3 and float(final_formula["look_dot"]) >= 0.9999 and absf(float(final_state["yaw_deg"]) - float(state_after_drag["yaw_deg"])) <= 1e-4 and absf(float(final_state["pitch_deg"]) - float(state_after_drag["pitch_deg"])) <= 1e-4 and absf(float(final_state["zoom_factor"]) - 1.0) <= 1e-6
	for _extra_frame in 2:
		await process_frame
	var settled_state: Dictionary = _main.call("get_view_state")
	var after_ok: bool = not bool(settled_state["settling"]) and int(settled_state["framing_rebuild_count"]) == final_count and _camera.global_transform.origin.distance_to(final_camera_position) <= 1e-5
	var release_ok: bool = settle_ok and after_ok
	_check(release_ok, "36", "拖动释放平滑过渡（settling）与无裁切", "松手立即：dragging=%s、settling=%s、framing_rebuild_count 保持 %d（输入回调内不重算）、相机未动=%s；松手后第一帧：计数 %d → %d（仅 +1，一次完整取景计算）、settling=%s、progress=%.3f、注视点仍为锁定起点、相机位移 %.6f m（无单帧瞬移）=%s；过渡 %d 帧：逐帧计数不增（异常 %d）、yaw/pitch/zoom 保持且无拖动/转台（异常 %d）、progress 单调（异常 %d）、相机公式偏差（异常 %d）；相机总位移 %.3f m、路径长 %.3f m（路径/直线=%.4f）、单帧最大位移 %.3f m（占总位移 %.1f%%，要求 ≤40%%，无单帧瞬移）→ 平滑=%s；过渡结束 settling=%s、计数 %d、yaw=%.2f°、pitch=%.2f°、zoom=%.3f；最终取景越界 %d 点、过近 %d 点、最大越界量 %.5f、最近景深 %.2f m；再过 2 帧计数保持 %d、相机稳定=%s。" % [str(bool(immediate_release_state["dragging"])), str(bool(immediate_release_state["settling"])), press_count, str(immediate_ok), press_count, begin_count, str(bool(settle_begin_state["settling"])), float(settle_begin_state["settle_progress"]), begin_camera_displacement, str(begin_ok), settle_frames, settle_count_errors, settle_state_errors, settle_progress_errors, settle_formula_errors, total_camera_displacement, camera_path_length, path_ratio, max_camera_step, max_step_ratio * 100.0, str(max_step_ratio <= 0.40 and path_ratio <= 1.02), str(bool(final_state["settling"])), final_count, float(final_state["yaw_deg"]), float(final_state["pitch_deg"]), float(final_state["zoom_factor"]), int(final_fit_metrics["outside"]), int(final_fit_metrics["too_close"]), float(final_fit_metrics["max_excess"]), float(final_fit_metrics["nearest_depth"]), int(settled_state["framing_rebuild_count"]), str(after_ok)])


func _check_turntable() -> void:
	# 第 37 项：R 重置后按空格开启转台 → 计数只 +1（一次性整圈取景）；注视点应等于取景点包围盒中心，锁定距离应 ≥ 独立计算的
	# 0°..345° 共 24 个方向所需最大距离；随后 10 帧逐帧只改角度（计数/注视点/距离不变、相机公式正确）；再按空格关闭 → 计数 +1、
	# 恢复紧致取景且当前朝向不越界。
	_send_key(KEY_R)
	await process_frame
	await process_frame
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var state_before: Dictionary = _main.call("get_view_state")
	var count_before: int = int(state_before["framing_rebuild_count"])
	_send_key(KEY_SPACE)
	await process_frame
	var state_enabled: Dictionary = _main.call("get_view_state")
	var count_enabled: int = int(state_enabled["framing_rebuild_count"])
	var enabled_ok: bool = bool(state_enabled["turntable_enabled"]) and count_enabled == count_before + 1
	var enabled_yaw: float = float(state_enabled["yaw_deg"])
	var pivot_center: Vector3 = _aabb_center(fit_points)
	var target_on_pivot: bool = (state_enabled["target"] as Vector3).distance_to(pivot_center) <= 1e-4
	# 逐帧核对 10 帧：每帧计数不增、转台开启且非拖动/非过渡、注视点/取景距离/pitch/zoom 不变、yaw 有正推进、相机公式正确。
	var turntable_frame_errors: int = 0
	var turntable_formula_errors: int = 0
	var turntable_min_step: float = 1e9
	var last_yaw: float = enabled_yaw
	var state_running: Dictionary = state_enabled
	for _running_frame in 10:
		await process_frame
		state_running = _main.call("get_view_state")
		var frame_yaw: float = float(state_running["yaw_deg"])
		var yaw_step: float = wrapf(frame_yaw - last_yaw, -180.0, 180.0)
		turntable_min_step = minf(turntable_min_step, yaw_step)
		last_yaw = frame_yaw
		var frame_ok: bool = bool(state_running["turntable_enabled"]) and not bool(state_running["dragging"]) and not bool(state_running["settling"]) and int(state_running["framing_rebuild_count"]) == count_enabled and (state_running["target"] as Vector3).distance_to(state_enabled["target"] as Vector3) <= 1e-5 and absf(float(state_running["fit_distance"]) - float(state_enabled["fit_distance"])) <= 1e-5 and absf(float(state_running["pitch_deg"]) - float(state_enabled["pitch_deg"])) <= 1e-5 and absf(float(state_running["zoom_factor"]) - 1.0) <= 1e-6 and yaw_step > 0.0001
		if not frame_ok:
			turntable_frame_errors += 1
		var frame_formula: Dictionary = _camera_formula_error(state_running)
		if float(frame_formula["position_error"]) > 1e-3 or float(frame_formula["look_dot"]) < 0.9999:
			turntable_formula_errors += 1
	var count_running: int = int(state_running["framing_rebuild_count"])
	var yaw_advance: float = absf(wrapf(float(state_running["yaw_deg"]) - enabled_yaw, -180.0, 180.0))
	var running_ok: bool = turntable_frame_errors == 0 and yaw_advance > 0.001
	var running_formula_ok: bool = turntable_formula_errors == 0
	var turntable_required: float = _turntable_required_distance(fit_points, state_running)
	var locked_distance: float = float(state_running["fit_distance"])
	var circle_ok: bool = locked_distance >= turntable_required - 1e-4 and locked_distance <= turntable_required * 1.06
	_send_key(KEY_SPACE)
	await process_frame
	await process_frame
	var state_off: Dictionary = _main.call("get_view_state")
	var off_metrics: Dictionary = _measure_fit(fit_points, state_off["view_center_ndc"], state_off["view_half_ndc"])
	var off_formula: Dictionary = _camera_formula_error(state_off)
	var off_ok: bool = not bool(state_off["turntable_enabled"]) and int(state_off["framing_rebuild_count"]) == count_before + 2 and int(off_metrics["outside"]) == 0 and float(off_formula["position_error"]) <= 1e-3 and float(off_formula["look_dot"]) >= 0.9999
	var ok: bool = enabled_ok and target_on_pivot and running_ok and running_formula_ok and circle_ok and off_ok
	_check(ok, "37", "转台：整圈 24 方向一次性取景、逐帧只改角度", "按空格开启：framing_rebuild_count %d → %d（仅开启时 +1）；注视点 (%.3f, %.3f, %.3f) 与取景点包围盒中心偏差 %.5f m；锁定自动取景距离 %.3f，独立按 0°~345° 共 24 个 yaw 方向（pitch=%.2f°、当前内容区限值）计算整圈所需最大距离 %.3f → 比值 %.4f（要求 ≥1 且 ≤1.06）=整圈安全%s。随后 10 帧逐帧核对：yaw 前进 %.3f°（单帧最小推进 %.4f°）、计数保持 %d、逐帧异常 %d 帧（要求每帧计数不增、非拖动/非过渡、注视点/距离/pitch/zoom 不变且 yaw 持续推进）、相机公式错误 %d 帧；再按空格关闭：计数 %d → %d（+1）、当前 yaw=%.2f° 取景越界 %d 点=%s。" % [count_before, count_enabled, (state_enabled["target"] as Vector3).x, (state_enabled["target"] as Vector3).y, (state_enabled["target"] as Vector3).z, (state_enabled["target"] as Vector3).distance_to(pivot_center), locked_distance, float(state_running["pitch_deg"]), turntable_required, locked_distance / maxf(turntable_required, 1e-9), str(circle_ok), yaw_advance, turntable_min_step, count_running, turntable_frame_errors, turntable_formula_errors, count_enabled, int(state_off["framing_rebuild_count"]), float(state_off["yaw_deg"]), int(off_metrics["outside"]), str(off_ok)])


func _check_zoom_and_reset() -> void:
	# 第 38 项：滚轮上/下只改缩放倍率与相机距离且不增加取景重建计数；R 键与右键重置回到 40°/34°/1.0 并各触发一次低频取景；
	# 连续上滚 30 格验证倍率钳制在 0.45 下限；最后再按 R 恢复默认视角，供后续面板布局检查使用。
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var state_initial: Dictionary = _main.call("get_view_state")
	var count_initial: int = int(state_initial["framing_rebuild_count"])
	_send_mouse_button(MOUSE_BUTTON_WHEEL_UP, true, Vector2(600.0, 450.0))
	_send_mouse_button(MOUSE_BUTTON_WHEEL_UP, true, Vector2(600.0, 450.0))
	await process_frame
	var state_zoom_in: Dictionary = _main.call("get_view_state")
	var zoom_in_formula: Dictionary = _camera_formula_error(state_zoom_in)
	var zoom_in_ok: bool = absf(float(state_zoom_in["zoom_factor"]) - 0.81) <= 0.002 and int(state_zoom_in["framing_rebuild_count"]) == count_initial and float(zoom_in_formula["position_error"]) <= 1e-3
	_send_mouse_button(MOUSE_BUTTON_WHEEL_DOWN, true, Vector2(600.0, 450.0))
	await process_frame
	var state_zoom_out: Dictionary = _main.call("get_view_state")
	var zoom_out_formula: Dictionary = _camera_formula_error(state_zoom_out)
	var zoom_out_ok: bool = absf(float(state_zoom_out["zoom_factor"]) - 0.9) <= 0.002 and int(state_zoom_out["framing_rebuild_count"]) == count_initial and float(zoom_out_formula["position_error"]) <= 1e-3
	_send_key(KEY_R)
	await process_frame
	await process_frame
	var state_r: Dictionary = _main.call("get_view_state")
	var r_fit: Dictionary = _measure_fit(fit_points, state_r["view_center_ndc"], state_r["view_half_ndc"])
	var r_formula: Dictionary = _camera_formula_error(state_r)
	var r_ok: bool = int(state_r["framing_rebuild_count"]) == count_initial + 1 and absf(float(state_r["yaw_deg"]) - DEFAULT_YAW_DEG) <= 1e-6 and absf(float(state_r["pitch_deg"]) - DEFAULT_PITCH_DEG) <= 1e-6 and absf(float(state_r["zoom_factor"]) - DEFAULT_ZOOM_FACTOR) <= 1e-6 and int(r_fit["outside"]) == 0 and float(r_formula["position_error"]) <= 1e-3 and float(r_formula["look_dot"]) >= 0.9999 and not bool(state_r["turntable_enabled"]) and not bool(state_r["dragging"])
	var r_origin: Vector3 = _camera.global_transform.origin
	var r_basis: Basis = _camera.global_transform.basis
	_send_mouse_button(MOUSE_BUTTON_RIGHT, true, Vector2(600.0, 450.0))
	await process_frame
	var state_right: Dictionary = _main.call("get_view_state")
	var right_position_error: float = _camera.global_transform.origin.distance_to(r_origin)
	var right_ok: bool = int(state_right["framing_rebuild_count"]) == count_initial + 2 and absf(float(state_right["yaw_deg"]) - DEFAULT_YAW_DEG) <= 1e-6 and absf(float(state_right["zoom_factor"]) - DEFAULT_ZOOM_FACTOR) <= 1e-6 and right_position_error <= 1e-4 and _camera.global_transform.basis.is_equal_approx(r_basis)
	for _wheel_index in 30:
		_send_mouse_button(MOUSE_BUTTON_WHEEL_UP, true, Vector2(600.0, 450.0))
	await process_frame
	var state_clamped: Dictionary = _main.call("get_view_state")
	var clamp_ok: bool = absf(float(state_clamped["zoom_factor"]) - 0.45) <= 0.002 and int(state_clamped["framing_rebuild_count"]) == count_initial + 2
	_send_key(KEY_R)
	await process_frame
	await process_frame
	var state_final: Dictionary = _main.call("get_view_state")
	var final_ok: bool = absf(float(state_final["zoom_factor"]) - 1.0) <= 1e-6 and int(state_final["framing_rebuild_count"]) == count_initial + 3
	var ok: bool = zoom_in_ok and zoom_out_ok and r_ok and right_ok and clamp_ok and final_ok
	_check(ok, "38", "滚轮缩放 O(1) 与 R/右键重置", "上滚两格 zoom 1.000 → %.3f（期望 0.810，不重算取景=%s）、下滚一格 → %.3f（期望 0.900，不重算=%s）；framing_rebuild_count 保持 %d；按 R 后 yaw/pitch/zoom=%.2f°/%.2f°/%.3f、计数 %d → %d（+1）、取景越界 %d 点；右键重置计数 → %d（再 +1）、相机位置与 R 重置偏差 %.6f m；连续上滚 30 格后 zoom=%.3f（钳制下限 0.45，计数保持=%s）；末尾 R 重置后 zoom=%.3f、计数 %d（累计 +3）。" % [float(state_zoom_in["zoom_factor"]), str(zoom_in_ok), float(state_zoom_out["zoom_factor"]), str(zoom_out_ok), count_initial, float(state_r["yaw_deg"]), float(state_r["pitch_deg"]), float(state_r["zoom_factor"]), count_initial, int(state_r["framing_rebuild_count"]), int(r_fit["outside"]), int(state_right["framing_rebuild_count"]), right_position_error, float(state_clamped["zoom_factor"]), str(clamp_ok), float(state_final["zoom_factor"]), int(state_final["framing_rebuild_count"])])


func _check_panel_layout_default() -> void:
	# 第 39 项：1600×900 默认展开状态核对面板/提示条矩形、面板宽 336 与合理高度、均在窗口内且互不相交；
	# 标题/按钮/输入/滑杆/状态标签文字；关键控件可见且全部落在面板矩形内；面板根 mouse_filter=STOP、主体容器可见。
	var viewport_rect := Rect2(Vector2.ZERO, Vector2(VIEWPORT_SIZE))
	var panel_rect: Rect2 = _panel.get_global_rect()
	var hint_rect: Rect2 = _hint_panel.get_global_rect()
	var expected_panel_x: float = float(VIEWPORT_SIZE.x) - PANEL_EDGE_MARGIN_PX - PANEL_EXPANDED_WIDTH_PX
	var rect_ok: bool = absf(panel_rect.position.x - expected_panel_x) <= 1.5 and absf(panel_rect.position.y - PANEL_EDGE_MARGIN_PX) <= 1.5 and absf(panel_rect.size.x - PANEL_EXPANDED_WIDTH_PX) <= 1.5 and panel_rect.size.y >= 450.0 and panel_rect.size.y <= 640.0 and viewport_rect.encloses(panel_rect) and viewport_rect.encloses(hint_rect) and not panel_rect.intersects(hint_rect)
	var hint_ok: bool = _hint_label.text == EXPECTED_HINT_TEXT and _hint_label.is_visible_in_tree() and absf(hint_rect.position.x - 28.0) <= 1.5 and absf(hint_rect.end.y - (float(VIEWPORT_SIZE.y) - 24.0)) <= 1.5
	var text_ok: bool = _control_text("TitleLabel") == "地形控制台" and _control_text("CollapseButton") == "收起" and _control_text("SeedLabel") == "种子" and _control_text("RandomSeedButton") == "随机种子" and _control_text("MaxHeightLabel") == "最高高度（米）" and _control_text("MinHeightLabel") == "最低高度（米）" and _control_text("IntervalLabel") == "变化值间隔（米）" and _control_text("ApplyHeightButton") == "应用高度" and _control_text("SunStrengthLabel") == "日照强度" and _control_text("SunElevationLabel") == "日照高度" and _control_text("SunAzimuthLabel") == "日照方向" and _control_text("HeightHeader") == "地形高度" and _control_text("SunHeader") == "日照" and _contains_han(_seed_status_label.text) and _contains_han(_height_status_label.text) and _contains_han(_water_status_label.text)
	var all_inside: bool = _all_key_controls_inside_panel(panel_rect)
	var controls_ok: bool = all_inside and _body_box.is_visible_in_tree() and not bool(_panel.call("is_collapsed")) and _panel.mouse_filter == Control.MOUSE_FILTER_STOP and _panel.is_visible_in_tree() and _seed_spin.is_visible_in_tree() and _apply_height_button.is_visible_in_tree()
	var ok: bool = rect_ok and hint_ok and text_ok and controls_ok
	_check(ok, "39", "控制面板布局与控件（1600×900）", "面板矩形 %s（期望 x≈%.0f、y≈20、宽 336、高 450~640），提示条矩形 %s（期望 x≈28、下边缘≈876），均在窗口内且互不相交=%s；提示文字与约定文案逐字一致=%s；标题/按钮/字段/状态标签文字与预期一致=%s（标题“%s”、折叠按钮“%s”、应用按钮“%s”）；%d 个关键控件均在面板矩形内且可见=%s；面板初始展开、主体可见、mouse_filter=STOP。" % [str(panel_rect), expected_panel_x, str(hint_rect), str(rect_ok), str(_hint_label.text == EXPECTED_HINT_TEXT), str(text_ok), _control_text("TitleLabel"), _control_text("CollapseButton"), _control_text("ApplyHeightButton"), _key_control_names().size(), str(all_inside)])


func _check_visible_content_framing() -> void:
	# 第 40 项：独立推导 UI 可见时的内容区（左 24、右=视口宽−预留 372、上 18、下=视口高−72，填充率 0.92）与 get_view_state 比较；
	# 用真实相机投影全部取景点：越界 0、最大越界量 ≤ 0.002，且屏幕占用最右/最下像素不压到面板左缘/提示条上缘。
	var viewport_size := Vector2(VIEWPORT_SIZE)
	var reserved: float = float(_panel.call("get_reserved_right_px"))
	var expected: Dictionary = _expected_view_limits(viewport_size, true, reserved)
	var state: Dictionary = _main.call("get_view_state")
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var metrics: Dictionary = _measure_fit(fit_points, state["view_center_ndc"], state["view_half_ndc"])
	var panel_rect: Rect2 = _panel.get_global_rect()
	var hint_rect: Rect2 = _hint_panel.get_global_rect()
	var state_ok: bool = _view_state_matches(state, expected) and absf(reserved - EXPANDED_RESERVED_PX) <= 0.5
	var fit_ok: bool = int(metrics["outside"]) == 0 and int(metrics["too_close"]) == 0 and float(metrics["max_excess"]) <= NDC_EPSILON and float(metrics["nearest_depth"]) > _camera.near
	var avoid_ok: bool = float(metrics["max_x_px"]) <= panel_rect.position.x + 0.5 and float(metrics["max_y_px"]) <= hint_rect.position.y + 0.5 and float(metrics["min_y_px"]) >= 0.0 and _camera.current
	var formula: Dictionary = _camera_formula_error(state)
	var ok: bool = state_ok and fit_ok and avoid_ok and float(formula["position_error"]) <= 1e-3 and float(formula["look_dot"]) >= 0.9999
	_check(ok, "40", "界面可见时内容区取景独立核算", "预留右宽 %.0f px（期望 372）；独立推导内容区 NDC 中心 (%.4f, %.4f)、半宽高 (%.4f, %.4f)；实际中心 (%.4f, %.4f)、半宽高 (%.4f, %.4f) → 一致=%s；%d 个取景点投影：NDC 范围 X[%.3f, %.3f]、Y[%.3f, %.3f]，越界 %d 点、过近 %d 点、最大越界量 %.5f（容差 %.3f，最近景深 %.2f m）；屏幕占用最大 X=%.1f px ≤ 面板左缘 %.1f px、最大 Y=%.1f px ≤ 提示条上缘 %.1f px（不遮挡 UI）=%s；相机位置误差 %.6f m、视向点积 %.6f。" % [reserved, float(expected["center"].x), float(expected["center"].y), float(expected["half"].x), float(expected["half"].y), float(state["view_center_ndc"].x), float(state["view_center_ndc"].y), float(state["view_half_ndc"].x), float(state["view_half_ndc"].y), str(state_ok), fit_points.size(), float(metrics["ndc_min_x"]), float(metrics["ndc_max_x"]), float(metrics["ndc_min_y"]), float(metrics["ndc_max_y"]), int(metrics["outside"]), int(metrics["too_close"]), float(metrics["max_excess"]), NDC_EPSILON, float(metrics["nearest_depth"]), float(metrics["max_x_px"]), panel_rect.position.x, float(metrics["max_y_px"]), hint_rect.position.y, str(avoid_ok), float(formula["position_error"]), float(formula["look_dot"])])


func _check_panel_collapse() -> void:
	# 第 41 项：在 1600×900 展开状态下点击“收起”→ 面板宽 204、预留 240、按钮变“展开”、主体隐藏、计数 +1，
	# 独立推导折叠内容区（左 24、右=1600−240、上 18、下=900−72、填充 0.92）与实测一致、取景不越界且不压面板/提示条；
	# 再点击“展开”→ 恢复宽 336/预留 372/按钮“收起”/主体可见、计数再 +1、取景与内容区恢复且不遮挡 UI。
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var state_before: Dictionary = _main.call("get_view_state")
	var count_before: int = int(state_before["framing_rebuild_count"])
	var hint_rect: Rect2 = _hint_panel.get_global_rect()
	_collapse_button.pressed.emit()
	await process_frame
	await process_frame
	var collapsed_state: Dictionary = _main.call("get_view_state")
	var collapsed_rect: Rect2 = _panel.get_global_rect()
	var collapsed_reserved: float = float(_panel.call("get_reserved_right_px"))
	var collapsed_expected: Dictionary = _expected_view_limits(Vector2(VIEWPORT_SIZE), true, collapsed_reserved)
	var collapsed_metrics: Dictionary = _measure_fit(fit_points, collapsed_state["view_center_ndc"], collapsed_state["view_half_ndc"])
	var collapsed_formula: Dictionary = _camera_formula_error(collapsed_state)
	var collapsed_rect_ok: bool = absf(collapsed_rect.position.x - (float(VIEWPORT_SIZE.x) - PANEL_EDGE_MARGIN_PX - PANEL_COLLAPSED_WIDTH_PX)) <= 1.5 and absf(collapsed_rect.size.x - PANEL_COLLAPSED_WIDTH_PX) <= 1.5 and absf(collapsed_reserved - COLLAPSED_RESERVED_PX) <= 0.5
	var collapsed_ok: bool = bool(_panel.call("is_collapsed")) and not _body_box.is_visible_in_tree() and _collapse_button.text == "展开" and collapsed_rect_ok and int(collapsed_state["framing_rebuild_count"]) == count_before + 1 and _view_state_matches(collapsed_state, collapsed_expected) and int(collapsed_metrics["outside"]) == 0 and int(collapsed_metrics["too_close"]) == 0 and float(collapsed_metrics["max_excess"]) <= NDC_EPSILON and float(collapsed_metrics["max_x_px"]) <= collapsed_rect.position.x + 0.5 and float(collapsed_metrics["max_y_px"]) <= hint_rect.position.y + 0.5 and float(collapsed_formula["position_error"]) <= 1e-3 and float(collapsed_formula["look_dot"]) >= 0.9999
	# 先把折叠瞬间的界面状态存入快照：下面重新展开后，这些实时属性会变化，打印必须使用折叠当时的真实值。
	var collapsed_flag_snapshot: bool = bool(_panel.call("is_collapsed"))
	var collapsed_body_snapshot: bool = _body_box.is_visible_in_tree()
	var collapsed_button_snapshot: String = _collapse_button.text
	_collapse_button.pressed.emit()
	await process_frame
	await process_frame
	var expanded_state: Dictionary = _main.call("get_view_state")
	var expanded_rect: Rect2 = _panel.get_global_rect()
	var expanded_reserved: float = float(_panel.call("get_reserved_right_px"))
	var expanded_expected: Dictionary = _expected_view_limits(Vector2(VIEWPORT_SIZE), true, expanded_reserved)
	var expanded_metrics: Dictionary = _measure_fit(fit_points, expanded_state["view_center_ndc"], expanded_state["view_half_ndc"])
	var expanded_formula: Dictionary = _camera_formula_error(expanded_state)
	var expanded_ok: bool = not bool(_panel.call("is_collapsed")) and _body_box.is_visible_in_tree() and _collapse_button.text == "收起" and absf(expanded_rect.size.x - PANEL_EXPANDED_WIDTH_PX) <= 1.5 and absf(expanded_reserved - EXPANDED_RESERVED_PX) <= 0.5 and int(expanded_state["framing_rebuild_count"]) == count_before + 2 and _view_state_matches(expanded_state, expanded_expected) and int(expanded_metrics["outside"]) == 0 and int(expanded_metrics["too_close"]) == 0 and float(expanded_metrics["max_excess"]) <= NDC_EPSILON and float(expanded_metrics["max_x_px"]) <= expanded_rect.position.x + 0.5 and float(expanded_metrics["max_y_px"]) <= hint_rect.position.y + 0.5 and float(expanded_formula["position_error"]) <= 1e-3 and float(expanded_formula["look_dot"]) >= 0.9999
	# 展开后的真实界面状态同样先快照，再交给下面统一的打印；避免打印表达式与断言取值时机不一致。
	var expanded_flag_snapshot: bool = bool(_panel.call("is_collapsed"))
	var expanded_body_snapshot: bool = _body_box.is_visible_in_tree()
	var expanded_button_snapshot: String = _collapse_button.text
	var ok: bool = collapsed_ok and expanded_ok
	_check(ok, "41", "面板折叠/展开联动取景", "点击“收起”：is_collapsed=%s、BodyVBox 可见=%s、按钮“%s”、面板矩形 %s（期望 x≈%.0f、宽 204）、预留 %.0f px（期望 240）、framing_rebuild_count %d → %d（+1）；内容区 NDC 中心 (%.4f, %.4f)、半宽高 (%.4f, %.4f)（独立推导 (%.4f, %.4f)/(%.4f, %.4f)）、越界 %d 点、最大越界量 %.5f、屏幕最大 X=%.1f px ≤ 面板左缘 %.1f px、最大 Y=%.1f px ≤ 提示条上缘 %.1f px；点击“展开”：is_collapsed=%s、BodyVBox 可见=%s、按钮“%s”、面板宽 %.0f px、预留 %.0f px、计数 %d → %d（+1）、内容区中心 (%.4f, %.4f)/半宽高 (%.4f, %.4f)（独立推导 (%.4f, %.4f)/(%.4f, %.4f)）、越界 %d 点、最大 X=%.1f px ≤ %.1f px；折叠与展开均通过=%s。" % [str(collapsed_flag_snapshot), str(collapsed_body_snapshot), collapsed_button_snapshot, str(collapsed_rect), float(VIEWPORT_SIZE.x) - PANEL_EDGE_MARGIN_PX - PANEL_COLLAPSED_WIDTH_PX, collapsed_reserved, count_before, int(collapsed_state["framing_rebuild_count"]), float(collapsed_state["view_center_ndc"].x), float(collapsed_state["view_center_ndc"].y), float(collapsed_state["view_half_ndc"].x), float(collapsed_state["view_half_ndc"].y), float(collapsed_expected["center"].x), float(collapsed_expected["center"].y), float(collapsed_expected["half"].x), float(collapsed_expected["half"].y), int(collapsed_metrics["outside"]), float(collapsed_metrics["max_excess"]), float(collapsed_metrics["max_x_px"]), collapsed_rect.position.x, float(collapsed_metrics["max_y_px"]), hint_rect.position.y, str(expanded_flag_snapshot), str(expanded_body_snapshot), expanded_button_snapshot, expanded_rect.size.x, expanded_reserved, int(collapsed_state["framing_rebuild_count"]), int(expanded_state["framing_rebuild_count"]), float(expanded_state["view_center_ndc"].x), float(expanded_state["view_center_ndc"].y), float(expanded_state["view_half_ndc"].x), float(expanded_state["view_half_ndc"].y), float(expanded_expected["center"].x), float(expanded_expected["center"].y), float(expanded_expected["half"].x), float(expanded_expected["half"].y), int(expanded_metrics["outside"]), float(expanded_metrics["max_x_px"]), expanded_rect.position.x, str(ok)])


func _check_ui_visibility() -> void:
	# 第 42 项：调用 set_hint_visible(false) 隐藏整个 UI → 面板与提示都不可见、计数 +1、内容区回到整视口 0.86 填充、
	# 取景不越界；再 set_hint_visible(true) → UI/面板/提示恢复可见、计数再 +1、内容区恢复右侧预留 372 的推导值、取景不压 UI。
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var state_before: Dictionary = _main.call("get_view_state")
	var count_before: int = int(state_before["framing_rebuild_count"])
	_main.call("set_hint_visible", false)
	await process_frame
	await process_frame
	var hidden_state: Dictionary = _main.call("get_view_state")
	var hidden_metrics: Dictionary = _measure_fit(fit_points, hidden_state["view_center_ndc"], hidden_state["view_half_ndc"])
	var hidden_formula: Dictionary = _camera_formula_error(hidden_state)
	var hidden_expected: Dictionary = _expected_view_limits(Vector2(VIEWPORT_SIZE), false, 0.0)
	var hidden_ok: bool = not _ui_layer.visible and not _panel.is_visible_in_tree() and not _hint_panel.is_visible_in_tree() and _view_state_matches(hidden_state, hidden_expected) and int(hidden_state["framing_rebuild_count"]) == count_before + 1 and int(hidden_metrics["outside"]) == 0 and int(hidden_metrics["too_close"]) == 0 and float(hidden_metrics["max_excess"]) <= NDC_EPSILON and float(hidden_formula["position_error"]) <= 1e-3 and float(hidden_formula["look_dot"]) >= 0.9999
	# 记录隐藏瞬间的三项可见性：随后重新显示界面，打印不能误用显示后的实时值。
	var hidden_ui_snapshot: bool = _ui_layer.visible
	var hidden_panel_snapshot: bool = _panel.is_visible_in_tree()
	var hidden_hint_snapshot: bool = _hint_panel.is_visible_in_tree()
	_main.call("set_hint_visible", true)
	await process_frame
	await process_frame
	var shown_state: Dictionary = _main.call("get_view_state")
	var shown_metrics: Dictionary = _measure_fit(fit_points, shown_state["view_center_ndc"], shown_state["view_half_ndc"])
	var shown_formula: Dictionary = _camera_formula_error(shown_state)
	var shown_reserved: float = float(_panel.call("get_reserved_right_px"))
	var shown_expected: Dictionary = _expected_view_limits(Vector2(VIEWPORT_SIZE), true, shown_reserved)
	var panel_rect: Rect2 = _panel.get_global_rect()
	var hint_rect: Rect2 = _hint_panel.get_global_rect()
	var shown_ok: bool = _ui_layer.visible and _panel.is_visible_in_tree() and _hint_panel.is_visible_in_tree() and _view_state_matches(shown_state, shown_expected) and absf(shown_reserved - EXPANDED_RESERVED_PX) <= 0.5 and int(shown_state["framing_rebuild_count"]) == count_before + 2 and int(shown_metrics["outside"]) == 0 and int(shown_metrics["too_close"]) == 0 and float(shown_metrics["max_excess"]) <= NDC_EPSILON and float(shown_metrics["max_x_px"]) <= panel_rect.position.x + 0.5 and float(shown_metrics["max_y_px"]) <= hint_rect.position.y + 0.5 and float(shown_formula["position_error"]) <= 1e-3 and float(shown_formula["look_dot"]) >= 0.9999
	var ok: bool = hidden_ok and shown_ok
	_check(ok, "42", "隐藏/显示界面与铺满取景", "set_hint_visible(false)：UI 可见=%s、面板可见=%s、提示条可见=%s、内容区 NDC 中心 (%.4f, %.4f)、半宽高 (%.4f, %.4f)（期望 (0, 0)/(0.86, 0.86)）、framing_rebuild_count %d → %d（+1）、%d 个取景点越界 %d 点、过近 %d 点、最大越界量 %.5f、相机位置误差 %.6f m；set_hint_visible(true)：UI 可见=%s、面板可见=%s、提示可见=%s、预留右宽 %.0f px（期望 372）、内容区中心 (%.4f, %.4f)/半宽高 (%.4f, %.4f)（独立推导 (%.4f, %.4f)/(%.4f, %.4f)）、计数 %d → %d（+1）、越界 %d 点、最大 X=%.1f px ≤ 面板左缘 %.1f px、最大 Y=%.1f px ≤ 提示条上缘 %.1f px；隐藏与显示均通过=%s。" % [str(hidden_ui_snapshot), str(hidden_panel_snapshot), str(hidden_hint_snapshot), float(hidden_state["view_center_ndc"].x), float(hidden_state["view_center_ndc"].y), float(hidden_state["view_half_ndc"].x), float(hidden_state["view_half_ndc"].y), count_before, int(hidden_state["framing_rebuild_count"]), fit_points.size(), int(hidden_metrics["outside"]), int(hidden_metrics["too_close"]), float(hidden_metrics["max_excess"]), float(hidden_formula["position_error"]), str(_ui_layer.visible), str(_panel.is_visible_in_tree()), str(_hint_panel.is_visible_in_tree()), shown_reserved, float(shown_state["view_center_ndc"].x), float(shown_state["view_center_ndc"].y), float(shown_state["view_half_ndc"].x), float(shown_state["view_half_ndc"].y), float(shown_expected["center"].x), float(shown_expected["center"].y), float(shown_expected["half"].x), float(shown_expected["half"].y), int(hidden_state["framing_rebuild_count"]), int(shown_state["framing_rebuild_count"]), int(shown_metrics["outside"]), float(shown_metrics["max_x_px"]), panel_rect.position.x, float(shown_metrics["max_y_px"]), hint_rect.position.y, str(ok)])


func _check_small_window() -> void:
	# 第 43 项：把根视口切到 1280×720 → 面板 x≈924、提示条下缘≈696、均在窗口内且不相交、关键控件仍在面板内；
	# 独立推导 1280×720 的内容区（左 24、右=1280−372、上 18、下=720−72、填充 0.92）与实测一致、取景不越界且不压 UI、计数增加；
	# 恢复 1600×900 → 面板回到 x≈1244、提示条下缘≈876、内容区与初始展开状态一致、取景不越界、计数再次增加。
	var fit_points: PackedVector3Array = _terrain.get("fit_points_m")
	var state_before: Dictionary = _main.call("get_view_state")
	var count_before: int = int(state_before["framing_rebuild_count"])
	var small_viewport := Vector2(SMALL_VIEWPORT_SIZE)
	var small_viewport_rect := Rect2(Vector2.ZERO, small_viewport)
	root.size = SMALL_VIEWPORT_SIZE
	for _small_frame in 4:
		await process_frame
	var small_state: Dictionary = _main.call("get_view_state")
	var small_count: int = int(small_state["framing_rebuild_count"])
	var small_panel_rect: Rect2 = _panel.get_global_rect()
	var small_hint_rect: Rect2 = _hint_panel.get_global_rect()
	var small_reserved: float = float(_panel.call("get_reserved_right_px"))
	var small_expected: Dictionary = _expected_view_limits(small_viewport, true, small_reserved)
	var small_metrics: Dictionary = _measure_fit(fit_points, small_state["view_center_ndc"], small_state["view_half_ndc"])
	var small_formula: Dictionary = _camera_formula_error(small_state)
	var small_controls_inside: bool = _all_key_controls_inside_panel(small_panel_rect)
	var small_rect_ok: bool = absf(small_panel_rect.position.x - (float(SMALL_VIEWPORT_SIZE.x) - PANEL_EDGE_MARGIN_PX - PANEL_EXPANDED_WIDTH_PX)) <= 1.5 and absf(small_panel_rect.position.y - PANEL_EDGE_MARGIN_PX) <= 1.5 and absf(small_panel_rect.size.x - PANEL_EXPANDED_WIDTH_PX) <= 1.5 and small_panel_rect.size.y >= 450.0 and small_panel_rect.size.y <= 640.0 and small_viewport_rect.encloses(small_panel_rect) and small_viewport_rect.encloses(small_hint_rect) and not small_panel_rect.intersects(small_hint_rect) and absf(small_hint_rect.position.x - 28.0) <= 1.5 and absf(small_hint_rect.end.y - (float(SMALL_VIEWPORT_SIZE.y) - 24.0)) <= 1.5 and absf(small_reserved - EXPANDED_RESERVED_PX) <= 0.5
	var small_ok: bool = small_rect_ok and small_controls_inside and small_count > count_before and _view_state_matches(small_state, small_expected) and int(small_metrics["outside"]) == 0 and int(small_metrics["too_close"]) == 0 and float(small_metrics["max_excess"]) <= NDC_EPSILON and float(small_metrics["max_x_px"]) <= small_panel_rect.position.x + 0.5 and float(small_metrics["max_y_px"]) <= small_hint_rect.position.y + 0.5 and float(small_metrics["min_y_px"]) >= 0.0 and float(small_formula["position_error"]) <= 1e-3 and float(small_formula["look_dot"]) >= 0.9999
	root.size = VIEWPORT_SIZE
	for _back_frame in 4:
		await process_frame
	var back_state: Dictionary = _main.call("get_view_state")
	var back_count: int = int(back_state["framing_rebuild_count"])
	var back_panel_rect: Rect2 = _panel.get_global_rect()
	var back_hint_rect: Rect2 = _hint_panel.get_global_rect()
	var back_reserved: float = float(_panel.call("get_reserved_right_px"))
	var back_expected: Dictionary = _expected_view_limits(Vector2(VIEWPORT_SIZE), true, back_reserved)
	var back_metrics: Dictionary = _measure_fit(fit_points, back_state["view_center_ndc"], back_state["view_half_ndc"])
	var back_formula: Dictionary = _camera_formula_error(back_state)
	var back_controls_inside: bool = _all_key_controls_inside_panel(back_panel_rect)
	var viewport_rect := Rect2(Vector2.ZERO, Vector2(VIEWPORT_SIZE))
	var back_rect_ok: bool = absf(back_panel_rect.position.x - (float(VIEWPORT_SIZE.x) - PANEL_EDGE_MARGIN_PX - PANEL_EXPANDED_WIDTH_PX)) <= 1.5 and absf(back_panel_rect.position.y - PANEL_EDGE_MARGIN_PX) <= 1.5 and absf(back_panel_rect.size.x - PANEL_EXPANDED_WIDTH_PX) <= 1.5 and viewport_rect.encloses(back_panel_rect) and viewport_rect.encloses(back_hint_rect) and not back_panel_rect.intersects(back_hint_rect) and absf(back_hint_rect.position.x - 28.0) <= 1.5 and absf(back_hint_rect.end.y - (float(VIEWPORT_SIZE.y) - 24.0)) <= 1.5 and absf(back_reserved - EXPANDED_RESERVED_PX) <= 0.5
	# 与切换 1280×720 之前的展开状态逐项比对内容区（直接用两个视图状态字典的 NDC 字段，而不是拿界面矩形推导字典作期望）。
	var back_matches_before: bool = (back_state["view_center_ndc"] as Vector2).distance_to(state_before["view_center_ndc"] as Vector2) <= 1e-4 and (back_state["view_half_ndc"] as Vector2).distance_to(state_before["view_half_ndc"] as Vector2) <= 1e-4
	var back_ok: bool = back_rect_ok and back_controls_inside and root.size == VIEWPORT_SIZE and back_count > small_count and _view_state_matches(back_state, back_expected) and back_matches_before and int(back_metrics["outside"]) == 0 and int(back_metrics["too_close"]) == 0 and float(back_metrics["max_excess"]) <= NDC_EPSILON and float(back_metrics["max_x_px"]) <= back_panel_rect.position.x + 0.5 and float(back_metrics["max_y_px"]) <= back_hint_rect.position.y + 0.5 and float(back_formula["position_error"]) <= 1e-3 and float(back_formula["look_dot"]) >= 0.9999
	var ok: bool = small_ok and back_ok
	_check(ok, "43", "1280×720 适配与恢复", "切到 1280×720 并等 4 帧：面板矩形 %s（期望 x≈924、y≈20、宽 336、高 450~640）、提示条矩形 %s（期望 x≈28、下缘≈696）、均在窗口内且互不相交、关键控件均在面板内=%s、预留 %.0f px；内容区 NDC 中心 (%.4f, %.4f)、半宽高 (%.4f, %.4f)（独立推导 (%.4f, %.4f)/(%.4f, %.4f)）、计数 %d → %d（增加）、%d 个取景点越界 %d 点、过近 %d 点、最大越界量 %.5f、屏幕最大 X=%.1f px ≤ 面板左缘 %.1f px、最大 Y=%.1f px ≤ 提示条上缘 %.1f px；恢复 1600×900 并等 4 帧：面板矩形 %s（x≈1244）、提示条矩形 %s（下缘≈876）、内容区中心 (%.4f, %.4f)/半宽高 (%.4f, %.4f)（独立推导 (%.4f, %.4f)/(%.4f, %.4f)，并与此前展开状态一致）、计数 %d → %d（再次增加）、越界 %d 点、最大 X=%.1f px ≤ 面板左缘 %.1f px、关键控件均在面板内=%s；1280×720 与恢复均通过=%s。" % [str(small_panel_rect), str(small_hint_rect), str(small_controls_inside), small_reserved, float(small_state["view_center_ndc"].x), float(small_state["view_center_ndc"].y), float(small_state["view_half_ndc"].x), float(small_state["view_half_ndc"].y), float(small_expected["center"].x), float(small_expected["center"].y), float(small_expected["half"].x), float(small_expected["half"].y), count_before, small_count, fit_points.size(), int(small_metrics["outside"]), int(small_metrics["too_close"]), float(small_metrics["max_excess"]), float(small_metrics["max_x_px"]), small_panel_rect.position.x, float(small_metrics["max_y_px"]), small_hint_rect.position.y, str(back_panel_rect), str(back_hint_rect), float(back_state["view_center_ndc"].x), float(back_state["view_center_ndc"].y), float(back_state["view_half_ndc"].x), float(back_state["view_half_ndc"].y), float(back_expected["center"].x), float(back_expected["center"].y), float(back_expected["half"].x), float(back_expected["half"].y), small_count, back_count, int(back_metrics["outside"]), float(back_metrics["max_x_px"]), back_panel_rect.position.x, str(back_controls_inside), str(ok)])


func _read_text(file_path: String) -> String:
	# 读取工程内文本文件（res:// 路径）；文件不存在时返回空字符串，由调用方记入问题清单。
	if not FileAccess.file_exists(file_path):
		return ""
	return FileAccess.get_file_as_string(file_path)


func _line_containing(text_block: String, marker: String) -> String:
	# 返回文本中第一处包含 marker 的整行；找不到时返回空字符串（供文档结论行检查定位）。
	for line in text_block.split("\n"):
		if line.contains(marker):
			return line
	return ""


func _section_text(text_block: String, start_marker: String, end_marker: String) -> String:
	# 截取从 start_marker 之后到其后的 end_marker 之前的正文；缺少起点时返回空字符串，缺少终点时取到文末。
	var start_index: int = text_block.find(start_marker)
	if start_index < 0:
		return ""
	var content_start: int = start_index + start_marker.length()
	var end_index: int = text_block.find(end_marker, content_start)
	if end_index < 0:
		return text_block.substr(content_start)
	return text_block.substr(content_start, end_index - content_start)


func _contains_any(text_block: String, needles: Array) -> bool:
	# 判断文本是否包含 needles 中任意一个子串；用于文档结论的否定词排查。
	for needle in needles:
		if text_block.contains(str(needle)):
			return true
	return false


func _collect_export_names(object: Object, names: Array[String]) -> void:
	# 从运行时对象属性表收集脚本导出变量名：要求带脚本变量与编辑器用途标记，并排除分类/分组伪属性。
	if object == null:
		return
	for property in object.get_property_list():
		var usage: int = int(property.get("usage", 0))
		var is_script_variable: bool = (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0
		var is_editor_visible: bool = (usage & PROPERTY_USAGE_EDITOR) != 0
		var is_pseudo: bool = (usage & (PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP)) != 0
		if is_script_variable and is_editor_visible and not is_pseudo:
			var property_name: String = str(property.get("name", ""))
			if property_name != "" and not names.has(property_name):
				names.append(property_name)


func _collect_scripts(directory_path: String, result: Array[String]) -> void:
	# 递归收集目录下全部 .gd 与 .ps1 脚本：跳过以点开头的目录（如 .godot、.git），结果去重并按路径排序。
	for file_name in DirAccess.get_files_at(directory_path):
		if file_name.ends_with(".gd") or file_name.ends_with(".ps1"):
			var full_path: String = directory_path.path_join(file_name)
			if not result.has(full_path):
				result.append(full_path)
	for directory_name in DirAccess.get_directories_at(directory_path):
		if directory_name.begins_with("."):
			continue
		_collect_scripts(directory_path.path_join(directory_name), result)


func _extract_comments(source: String, is_powershell: bool) -> PackedStringArray:
	# 提取脚本注释：GDScript 识别字符串外的 # 到行尾；PowerShell 额外识别 <# ... #> 块注释。
	# 每行最多产出一条行尾注释；块注释按整块计一条。字符串内的 # 与转义引号不视为注释。
	var comments := PackedStringArray()
	var in_block: bool = false
	var block_text: String = ""
	for raw_line in source.split("\n"):
		var line: String = raw_line
		var quote: String = ""
		var escaped: bool = false
		var column: int = 0
		var line_length: int = line.length()
		while column < line_length:
			var character: String = line[column]
			if in_block:
				if character == "#" and column + 1 < line_length and line[column + 1] == ">":
					in_block = false
					column += 2
					comments.append(block_text)
					block_text = ""
					continue
				block_text += character
				column += 1
				continue
			if is_powershell and character == "<" and column + 1 < line_length and line[column + 1] == "#":
				in_block = true
				block_text = ""
				column += 2
				continue
			if quote != "":
				if escaped:
					escaped = false
				elif character == "\\" or (is_powershell and character == "`"):
					escaped = true
				elif character == quote:
					quote = ""
				column += 1
				continue
			if character == "\"" or character == "'":
				quote = character
				column += 1
				continue
			if character == "#":
				comments.append(line.substr(column + 1))
				break
			column += 1
		if in_block:
			block_text += "\n"
	if in_block and not block_text.strip_edges().is_empty():
		comments.append(block_text)
	return comments


func _contains_han(text_block: String) -> bool:
	# 判断文字是否包含汉字：覆盖常用汉字区（U+4E00–U+9FFF）与扩展 A 区（U+3400–U+4DBF）。
	for index in text_block.length():
		var code_point: int = text_block.unicode_at(index)
		if (code_point >= 0x4E00 and code_point <= 0x9FFF) or (code_point >= 0x3400 and code_point <= 0x4DBF):
			return true
	return false


func _sha256_file(file_path: String) -> String:
	# 计算文件字节的 SHA-256 十六进制摘要；文件不存在或读取失败时返回空字符串。
	if not FileAccess.file_exists(file_path):
		return ""
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(file_path)
	var hashing := HashingContext.new()
	if hashing.start(HashingContext.HASH_SHA256) != OK:
		return ""
	if hashing.update(bytes) != OK:
		return ""
	return hashing.finish().hex_encode()


func _skip(check_id: String, title: String, reason: String) -> void:
	# 主场景不可用时把依赖场景的检查项逐项记为失败，并写明“未执行”的原因，保证汇总项数恒为 45。
	_failed += 1
	print("[失败] %s %s | 未执行：%s" % [check_id, title, reason])


func _skip_scene_items(reason: String) -> void:
	# 遍历 SCENE_ITEMS（编号 04–43）逐项记为未执行，避免依赖主场景的检查被静默跳过。
	for item in SCENE_ITEMS:
		_skip(str(item[0]), str(item[1]), reason)


func _check(ok: bool, check_id: String, title: String, detail: String) -> void:
	# 记录一项检查结果：通过或失败都计入对应计数并打印，最终由 _finish() 汇总并决定退出码。
	if ok:
		_passed += 1
		print("[通过] %s %s | %s" % [check_id, title, detail])
	else:
		_failed += 1
		print("[失败] %s %s | %s" % [check_id, title, detail])


func _finish() -> void:
	# 汇总通过/失败项数与应检查项数，打印最终结论；释放主场景后按是否全部通过返回退出码 0 或 1。
	var total: int = _passed + _failed
	print("[验收汇总] 通过 %d 项，失败 %d 项，共 %d 项（应检查 %d 项）。" % [_passed, _failed, total, EXPECTED_TOTAL_ITEMS])
	if _failed == 0 and total == EXPECTED_TOTAL_ITEMS:
		print("[验收结论] 通过：%d 项独立检查全部通过。" % total)
	else:
		print("[验收结论] 未通过：请查看上方带 [失败] 的行。")
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	await process_frame
	quit(0 if _failed == 0 and total == EXPECTED_TOTAL_ITEMS else 1)


func _audit_all_scripts() -> void:
	# 第 44 项：递归扫描全工程 .gd/.ps1（跳过点目录），提取字符串外注释并逐条核对汉字；占位标记转大写后按子串匹配；
	# 每个脚本至少 2 条含汉字注释；.gd 必须能被 load() 加载；核对 scripts/ 下 6 个 .gd 合计 606 条、包装脚本 13 条、全工程 8 个脚本。
	var placeholder_tokens: Array[String] = ["TODO", "FIXME", "XXX", "TBD", "WIP", "HACK"]
	var script_paths: Array[String] = []
	_collect_scripts("res://", script_paths)
	script_paths.sort()
	var gd_count: int = 0
	var ps1_count: int = 0
	var unreadable_scripts: int = 0
	var comments_without_han: int = 0
	var scripts_with_few_comments: int = 0
	var placeholder_markers: int = 0
	var gd_load_failures: int = 0
	var scripts_dir_gd: int = 0
	var scripts_dir_comments: int = 0
	var ps1_comments: int = 0
	var total_comments: int = 0
	var self_comments: int = 0
	var detail_lines := PackedStringArray()
	for script_path in script_paths:
		var extension: String = script_path.get_extension().to_lower()
		if not FileAccess.file_exists(script_path):
			unreadable_scripts += 1
			detail_lines.append("      · %s：无法读取" % script_path)
			continue
		var source: String = FileAccess.get_file_as_string(script_path)
		var is_ps1: bool = extension == "ps1"
		var comments: PackedStringArray = _extract_comments(source, is_ps1)
		var han_comments: int = 0
		var plain_comments: int = 0
		var file_placeholders: int = 0
		for comment_text in comments:
			if _contains_han(comment_text):
				han_comments += 1
			else:
				plain_comments += 1
			var upper_comment: String = comment_text.to_upper()
			for token in placeholder_tokens:
				if upper_comment.contains(token):
					file_placeholders += 1
		comments_without_han += plain_comments
		placeholder_markers += file_placeholders
		total_comments += comments.size()
		if han_comments < 2:
			scripts_with_few_comments += 1
		var loadable_text: String = "不适用"
		if extension == "gd":
			gd_count += 1
			if load(script_path) == null:
				gd_load_failures += 1
				loadable_text = "加载失败"
			else:
				loadable_text = "可加载"
		else:
			ps1_count += 1
		if script_path.begins_with("res://scripts/") and extension == "gd":
			scripts_dir_gd += 1
			scripts_dir_comments += comments.size()
		if extension == "ps1":
			ps1_comments += comments.size()
		if script_path == "res://validation/acceptance_check.gd":
			self_comments = comments.size()
		detail_lines.append("      · %s：注释 %d 条（含汉字 %d 条、无汉字 %d 条、占位标记 %d 条，%s）" % [script_path, comments.size(), han_comments, plain_comments, file_placeholders, loadable_text])
	var expected_gd: int = EXPECTED_TOTAL_SCRIPTS - 1
	var ok: bool = script_paths.size() == EXPECTED_TOTAL_SCRIPTS and gd_count == expected_gd and ps1_count == 1 and scripts_dir_gd == EXPECTED_SCRIPTS_DIR_GD and scripts_dir_comments == EXPECTED_SCRIPTS_DIR_COMMENTS and ps1_comments == EXPECTED_PS1_COMMENTS and unreadable_scripts == 0 and comments_without_han == 0 and scripts_with_few_comments == 0 and placeholder_markers == 0 and gd_load_failures == 0
	var detail: String = "递归扫描全工程 %d 个脚本（.gd %d 个、.ps1 %d 个）、%d 条注释：scripts/ 下 %d 个 .gd 共 %d 条（期望 %d）；包装脚本 .ps1 %d 条（期望 %d）；本验收脚本 %d 条；全部脚本均至少 2 条含汉字注释（不足的脚本 %d 个）、无汉字注释 %d 条、占位标记 %d 处（注释转大写后按子串匹配）、无法读取 %d 个、.gd 加载失败 %d 个。" % [script_paths.size(), gd_count, ps1_count, total_comments, scripts_dir_gd, scripts_dir_comments, EXPECTED_SCRIPTS_DIR_COMMENTS, ps1_comments, EXPECTED_PS1_COMMENTS, self_comments, scripts_with_few_comments, comments_without_han, placeholder_markers, unreadable_scripts, gd_load_failures]
	_check(ok, "44", "全工程脚本中文注释审计", detail)
	for detail_line in detail_lines:
		print(detail_line)


func _check_structure_and_docs() -> void:
	# 第 45 项：核对 19 个必备文件（含 docs/acceptance-feedback-v2.md）、三张截图的 PNG 签名/尺寸/可解析性（字节与 SHA-256 只作来源记录，
	# 不作通过条件）、docs/acceptance-feedback-v2.md 的存在与基本内容、README 关键事实与运行时导出参数名称覆盖、视觉审查结论正向且
	# 全篇无否定结论词、QA 报告摘要与第一处最终结论行为明确正向结果、.gitignore 忽略 .godot/。
	# 截图不自动断言像素级可复现性：真实窗口渲染在同机不同次/不同环境可能有少量像素与字节差异，画面质量由人工视觉审阅与像素统计独立佐证。
	var problems := PackedStringArray()
	var missing_files := PackedStringArray()
	for required_path in REQUIRED_FILES:
		if not FileAccess.file_exists(required_path):
			missing_files.append(required_path)
	if not missing_files.is_empty():
		problems.append("缺少必备文件：" + "、".join(missing_files))
	var png_signature := PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
	var screenshot_matched: int = 0
	var screenshot_parts := PackedStringArray()
	for spec in SCREENSHOT_SPECS:
		var shot_path: String = str(spec[0])
		var expected_width: int = int(spec[1])
		var expected_height: int = int(spec[2])
		if not FileAccess.file_exists(shot_path):
			problems.append("缺少截图：" + shot_path)
			screenshot_parts.append("%s 缺失" % shot_path.get_file())
			continue
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(shot_path)
		var actual_hash: String = _sha256_file(shot_path)
		var image: Image = Image.load_from_file(ProjectSettings.globalize_path(shot_path))
		var readable: bool = image != null and not image.is_empty()
		var actual_width: int = image.get_width() if readable else 0
		var actual_height: int = image.get_height() if readable else 0
		var signature_ok: bool = bytes.size() >= 8 and bytes.slice(0, 8) == png_signature
		var spec_ok: bool = signature_ok and readable and actual_width == expected_width and actual_height == expected_height
		if spec_ok:
			screenshot_matched += 1
		else:
			problems.append("%s 未通过 PNG 签名/尺寸/可解析性检查（测得 %d×%d、%d 字节、PNG 签名=%s、可解析=%s；期望 %d×%d）" % [shot_path, actual_width, actual_height, bytes.size(), str(signature_ok), str(readable), expected_width, expected_height])
		screenshot_parts.append("%s：%d×%d、%d 字节、SHA-256 前缀 %s（哈希/字节仅作来源记录，不参与判定）、PNG 签名=%s、可解析=%s" % [shot_path.get_file(), actual_width, actual_height, bytes.size(), actual_hash.substr(0, 12), str(signature_ok), str(readable)])
	var readme_text: String = _read_text("README.md")
	if readme_text.length() < 1500:
		problems.append("README.md 内容过短（%d 字符）" % readme_text.length())
	var missing_tokens := PackedStringArray()
	for token in README_REQUIRED_TOKENS:
		if not readme_text.contains(token):
			missing_tokens.append(token)
	if not missing_tokens.is_empty():
		problems.append("README.md 缺少关键事实：" + "、".join(missing_tokens))
	var export_names: Array[String] = []
	_collect_export_names(_terrain, export_names)
	var terrain_export_count: int = export_names.size()
	_collect_export_names(_main, export_names)
	var main_export_count: int = export_names.size() - terrain_export_count
	var missing_exports := PackedStringArray()
	for export_name in export_names:
		if not readme_text.contains(export_name):
			missing_exports.append(export_name)
	if not missing_exports.is_empty():
		problems.append("README.md 未列出运行时导出参数：" + "、".join(missing_exports))
	if export_names.is_empty() or _main == null or _terrain == null:
		problems.append("主场景未就绪，无法核对运行时导出参数名称")
	var feedback_v2_text: String = _read_text("docs/acceptance-feedback-v2.md")
	var feedback_v2_has_content: bool = feedback_v2_text.length() >= 500 and feedback_v2_text.contains("验收") and feedback_v2_text.contains("首轮") and _contains_any(feedback_v2_text, ["I-1", "I-4"]) and _contains_any(feedback_v2_text, ["S-1", "S-3"])
	if not feedback_v2_has_content:
		problems.append("docs/acceptance-feedback-v2.md 缺失或基本内容不完整（%d 字符；应包含验收/首轮记录与 I、S 反馈编号）" % feedback_v2_text.length())
	var visual_text: String = _read_text("docs/visual-review.md")
	var visual_conclusion: String = _line_containing(visual_text, "画面质量结论：")
	var visual_forbidden: Array = ["不可交付", "未通过", "不通过"]
	var visual_ok: bool = visual_conclusion.contains("可交付") and not _contains_any(visual_text, visual_forbidden) and not visual_conclusion.is_empty() and visual_text.contains("terrain_white_model.png") and visual_text.contains("terrain_white_model_ui.png") and visual_text.contains("terrain_white_model_low_angle.png")
	if not visual_ok:
		problems.append("docs/visual-review.md 结论行/否定词/截图引用检查未通过（结论行：“%s”）" % visual_conclusion.strip_edges())
	var qa_text: String = _read_text("docs/qa-report.md")
	var qa_summary: String = _section_text(qa_text, "## 1. 结论摘要", "## 2.")
	var qa_final_line: String = _line_containing(qa_text, "最终结论：")
	var negative_phrases: Array = ["未通过", "不通过", "不可交付"]
	var qa_positive_required: String = "通过 45 项，失败 0 项，退出码 0"
	var qa_self_check_required: String = "实现方自检通过（%d 项）" % EXPECTED_SELF_CHECK_ITEMS
	var qa_ok: bool = qa_text.contains("Godot 4.8") and qa_text.contains("acceptance_check.gd") and qa_text.contains("docs/acceptance-feedback-v2.md") and qa_summary.contains(qa_positive_required) and qa_summary.contains("可交付") and not _contains_any(qa_summary, negative_phrases) and qa_final_line.contains("独立验收通过") and qa_final_line.contains(qa_positive_required) and qa_final_line.contains(qa_self_check_required) and qa_final_line.contains("画面质量审查可交付") and qa_final_line.contains("无阻断问题") and not _contains_any(qa_final_line, negative_phrases) and not qa_text.contains("不可交付")
	if not qa_ok:
		problems.append("docs/qa-report.md 结论/摘要/关键标识检查未通过（摘要段正向结论命中=%s；第一处“最终结论：”行：“%s”；要求自检结论包含“%s”）" % [str(qa_summary.contains(qa_positive_required) and qa_summary.contains("可交付")), qa_final_line.strip_edges(), qa_self_check_required])
	var gitignore_text: String = _read_text(".gitignore")
	var gitignore_ok: bool = gitignore_text.contains(".godot/")
	if not gitignore_ok:
		problems.append(".gitignore 未忽略 .godot/")
	var ok: bool = problems.is_empty()
	var detail: String = "必备文件 %d/%d 存在（含 docs/acceptance-feedback-v2.md）；截图 PNG 签名/尺寸/可解析性检查一致 %d/%d（%s；未自动断言像素级可复现性，字节数/SHA-256 仅作来源记录）；README.md %d 字符，关键事实 %d/%d 命中（缺失 %d 项），运行时导出参数 %d 个（地形 %d + 主控 %d）名称全部列出（缺失 %d 个）；docs/acceptance-feedback-v2.md 存在且基本内容完整=%s（%d 字符；只核验存在/基本内容，不替代该文件由 lead 维护的最终复核结论）；docs/visual-review.md 的“画面质量结论：”行含“可交付”、全篇无否定结论词并引用三张截图=%s；docs/qa-report.md 含 Godot 4.8、acceptance_check.gd、docs/acceptance-feedback-v2.md，摘要段与第一处“最终结论：”行给出明确正向结果（通过 45 项，失败 0 项，退出码 0；实现方自检通过 %d 项；可交付；无阻断问题）且无否定词=%s；.gitignore 已忽略 .godot/=%s。" % [REQUIRED_FILES.size(), REQUIRED_FILES.size() - missing_files.size(), screenshot_matched, SCREENSHOT_SPECS.size(), "；".join(screenshot_parts), readme_text.length(), README_REQUIRED_TOKENS.size() - missing_tokens.size(), README_REQUIRED_TOKENS.size(), missing_tokens.size(), export_names.size(), terrain_export_count, main_export_count, missing_exports.size(), str(feedback_v2_has_content), feedback_v2_text.length(), str(visual_ok), EXPECTED_SELF_CHECK_ITEMS, str(qa_ok), str(gitignore_ok)]
	if not ok:
		detail += " 问题：" + "；".join(problems)
	_check(ok, "45", "工程结构、截图与说明一致性", detail)


func _check_water_material() -> void:
	# 第 34 项：水体材质的青色与透明度、透明度混合模式、低粗糙度/非金属/深度测试，以及全部湖泊节点共用同一材质且不投影。
	var material: StandardMaterial3D = _terrain.get("water_material") as StandardMaterial3D
	var records: Array = _terrain.get("water_records") as Array
	var children: Array = _water_root.get_children()
	var material_errors: int = 0
	var shadow_errors: int = 0
	for child in children:
		var mesh_instance := child as MeshInstance3D
		if mesh_instance == null or not (mesh_instance.mesh is BoxMesh):
			material_errors += 1
			continue
		var box_mesh := mesh_instance.mesh as BoxMesh
		if box_mesh.material != material:
			material_errors += 1
		if mesh_instance.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			shadow_errors += 1
	var albedo := Color.BLACK
	var transparency_mode: int = -1
	var roughness: float = 0.0
	var metallic: float = 1.0
	var no_depth_test: bool = true
	if material != null:
		albedo = material.albedo_color
		transparency_mode = material.transparency
		roughness = material.roughness
		metallic = material.metallic
		no_depth_test = material.no_depth_test
	var green_gap: float = albedo.g - albedo.r
	var blue_gap: float = albedo.b - albedo.r
	var color_distance: float = maxf(maxf(absf(albedo.r - DESIGN_WATER_COLOR.r), absf(albedo.g - DESIGN_WATER_COLOR.g)), maxf(absf(albedo.b - DESIGN_WATER_COLOR.b), absf(albedo.a - DESIGN_WATER_COLOR.a)))
	var cyan_ok: bool = green_gap >= 0.3 and blue_gap >= 0.3 and albedo.a >= 0.25 and albedo.a <= 0.6 and color_distance <= 0.02
	var ok: bool = material != null and cyan_ok and transparency_mode == BaseMaterial3D.TRANSPARENCY_ALPHA and roughness <= 0.5 and metallic <= 0.01 and not no_depth_test and material_errors == 0 and shadow_errors == 0 and children.size() == records.size() and children.size() == EXPECTED_DEFAULT_LAKE_COUNT
	_check(ok, "34", "水体青色透明材质与共用", "water_material 的 RGBA(%.3f, %.3f, %.3f, %.3f)：G−R=%.2f、B−R=%.2f（青色判据 ≥0.3），alpha=%.2f（0.25~0.6），与 water_color 默认值 (0.04, 0.68, 0.82, 0.42) 的最大通道差 %.3f（≤0.02）→ %s；transparency=%d（期望 ALPHA=%d）；roughness=%.2f（≤0.5）、metallic=%.2f（≤0.01）、深度测试开启=%s；%d 个湖泊节点共用同一材质（异常 %d 个）、全部不投影（异常 %d 个），湖泊占位记录 %d 条。" % [albedo.r, albedo.g, albedo.b, albedo.a, green_gap, blue_gap, albedo.a, color_distance, str(cyan_ok), transparency_mode, BaseMaterial3D.TRANSPARENCY_ALPHA, roughness, metallic, str(not no_depth_test), children.size(), material_errors, shadow_errors, records.size()])
