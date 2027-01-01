extends Node3D
## 主场景控制器 v2：自动取景相机、稳定拖动/转台、种子与高度应用、日照控制以及中文控制面板的协同逻辑。
## 取景策略（性能与稳定性的核心）：只在初始化、重置视角、地形重建、视口尺寸变化、面板折叠/界面显隐、拖动释放、
## 转台开关这些低频时刻做一次 O(顶点数) 的完整取景；鼠标拖动与转台旋转期间锁定注视点和取景距离，只改 yaw/pitch，
## 并把拖动位移累积到 _process 中每帧最多应用一次，因此拖动不会晃动、不会卡顿，转台也不会逐帧重算取景。
## 松手不瞬跳：拖动释放时只在那一帧做一次完整取景计算，再用 release_settle_duration_sec（默认 0.22 秒）以 smoothstep 平滑过渡到新取景，
## 过渡逐帧只做 O(1) 的注视点/取景距离插值；过渡中开始新拖动会把当前插值取景作为新锁定，重置/重建/布局变化则取消过渡并立即应用新取景。
## 所有地形/水体几何来自 Terrain（terrain_generator.gd），界面控件与视图来自 ControlPanel（control_panel.gd），
## 本脚本只负责把界面信号翻译成对 Terrain、Sun 与相机的操作并维护它们之间的一致性。

@export_group("默认视角")
## 默认水平环绕角（度）：0 表示相机位于 +Z 正对地形，正值让相机绕到 +X 一侧，形成 3/4 视角。
@export_range(-180.0, 180.0, 0.5) var default_yaw_deg: float = 40.0
## 默认俯视角（度）：34 度介于正俯视与低平视之间，既能看清方格网，又能读出山脊与沟谷的起伏。
@export_range(8.0, 85.0, 0.5) var default_pitch_deg: float = 34.0
## 默认缩放倍率（相对自动取景距离）：1.0 表示恰好铺满可用内容区；截图工具可用 --zoom 参数覆盖它得到湖泊近景。
@export_range(0.45, 2.1, 0.01) var default_zoom_factor: float = 1.0
## 界面隐藏（纯地形主图）时的取景填充率：主体在画面水平、竖直方向最多各占该比例，0.86 表示四周至少各留 7% 边距。
@export_range(0.5, 0.95, 0.01) var view_fill_ratio: float = 0.86
## 界面可见时，主体在“扣除右侧控制面板与底部提示区后的内容矩形”内的填充率：0.92 让地形尽量铺满可用区域又留出呼吸边。
@export_range(0.5, 0.98, 0.01) var ui_content_fill_ratio: float = 0.92

@export_group("交互")
## 鼠标拖动灵敏度（度/像素）：按住左键每移动 1 像素转过的角度，0.22 度手感平稳且不会一拖就转过头。
@export_range(0.05, 1.0, 0.01) var drag_sensitivity_deg_per_pixel: float = 0.22
## 自动旋转速度（度/秒）：空格键开启转台后每秒绕 Y 轴转过的角度，8 度约 45 秒转一圈。
@export_range(0.0, 60.0, 0.5) var turntable_speed_deg_per_second: float = 8.0
## 滚轮缩放倍率：每滚一格相机距离乘上的系数，0.9 表示推近 10%；滚轮向下时自动取倒数拉远。
@export_range(0.4, 1.0, 0.01) var zoom_step_factor: float = 0.9
## 缩放上下限（相对自动取景距离的倍率）：0.45 可贴近看细节，2.1 可拉远看整体。滚轮是唯一直接调整缩放倍率的操作，R/右键重置会恢复默认倍率（通常 1.0），旋转不改变倍率：非拖动状态下（静止或松手过渡完成后的转台旋转）倍率 ≥1 时始终完整取景；但拖动锁定期间只改角度、不重算取景，快速大幅拖动可能让主体暂时越出原取景框，松手后经短时过渡重新取景恢复完整画面。推近到 <1 后旋转不会自动恢复全貌，需重置或滚轮拉远。
@export var zoom_limits: Vector2 = Vector2(0.45, 2.1)
## 松手后从锁定取景平滑过渡到重新取景的时长（秒）：默认 0.22 秒（60 FPS 下约 13 帧），采用 smoothstep 缓入缓出；过渡由松手时唯一一次完整取景驱动，逐帧只做 O(1) 插值。过短会接近瞬移，过长会让重新居中显得拖沓。
@export_range(0.12, 0.40, 0.01) var release_settle_duration_sec: float = 0.22

## 俯视角的安全范围（度）：下限避免相机贴到地平线以下，上限避免俯视到看不出起伏。
const _MIN_PITCH_DEG: float = 8.0
const _MAX_PITCH_DEG: float = 80.0
## 界面可见时内容矩形距窗口左缘的留白（像素）：与右侧面板边距、底部提示区共同围出不遮挡 UI 的可视区域。
const _CONTENT_LEFT_MARGIN_PX: float = 24.0
## 界面可见时内容矩形距窗口顶缘的留白（像素）：给右上方控制面板留出视觉呼吸空间。
const _CONTENT_TOP_MARGIN_PX: float = 18.0
## 界面可见时为左下角操作提示预留的底部高度（像素）：提示条约 34px 高、下边距 24px，再加约 14px 间隙，确保 1280×720 下也不遮地形。
const _CONTENT_BOTTOM_RESERVE_PX: float = 72.0
## 内容矩形在极端小窗口下的最小宽高（像素）：低于它就退回整视口取景，避免取景数学因负尺寸失效。
const _MIN_CONTENT_SIZE_PX: float = 120.0
## 种子输入框允许的最小值（0 是合法的非负整数种子）。
const SEED_MIN: int = 0
## 种子输入框允许的最大值：取 32 位有符号整数上限，保证传给 FastNoiseLite.seed 时不会溢出。
const SEED_MAX: int = 2147483647

## 地形节点（terrain_generator.gd）；用动态访问读取取景点与统计值，避免依赖尚未生成的全局类缓存。
@onready var _terrain: Node3D = $Terrain
## 场景中的主相机，初始化与交互都会实时改写它的位置与朝向。
@onready var _camera: Camera3D = $Camera3D
## 主光节点：日照强度、高度、方向三组滑杆直接改写它的 light_energy 与 rotation。
@onready var _sun: DirectionalLight3D = $Sun
## 整个界面（右侧控制面板 + 左下角操作提示）所在的 CanvasLayer；截图隐藏界面时整体设为不可见。
@onready var _ui_layer: CanvasLayer = $UI

## 右侧控制面板节点（control_panel.gd）；不写死脚本类型，用 call()/callv() 动态调用其公开接口。
var _control_panel: Node = null
## 取景采样点（世界坐标），来自地形脚本；取景、锁定拖动与转台安全距离都基于同一组点计算。
var _fit_points: PackedVector3Array = PackedVector3Array()
## 取景迭代的初始注视点：取全部取景采样点包围盒的中心；最终注视点会按当前朝向与可用内容区自动微调以保持视觉居中。
var _pivot: Vector3 = Vector3.ZERO
## 当前水平环绕角（度），由默认值、累积的拖动位移和自动旋转共同更新。
var _yaw_deg: float = 40.0
## 当前俯视角（度），始终被限制在安全范围内。
var _pitch_deg: float = 34.0
## 当前缩放倍率：相对自动取景距离的乘数，重置视角时恢复到 default_zoom_factor（通常为 1.0）。
var _zoom_factor: float = 1.0
## 是否正在按住左键拖动；拖动期间暂停转台、忽略滚轮，并锁定注视点与自动取景距离。
var _dragging: bool = false
## 自上一帧以来累积的鼠标相对位移（像素）；同一帧内的多次 motion 事件在这里相加，_process 中只应用一次。
var _pending_drag_delta: Vector2 = Vector2.ZERO
## 是否需要在下一帧 _process 中开始“拖动释放后的低频重新取景 + 短时平滑过渡”。
var _pending_release_refit: bool = false
## 拖动期间锁定的注视点（按下左键时的 _framing_target 快照），拖动过程中不变，保证视角稳定不晃动。
var _drag_target: Vector3 = Vector3.ZERO
## 拖动期间锁定的自动取景距离（按下左键时的 _framing_fit_distance 快照，不含缩放倍率），拖动过程中不变。
var _drag_fit_distance: float = 0.0
## 当前生效的注视点（视觉居中于 view_center_ndc，而不是简单的包围盒中心）：松手过渡期间保存逐帧插值后的当前值，过渡结束后保存完整取景结果。
var _framing_target: Vector3 = Vector3.ZERO
## 当前生效的自动取景距离（不含缩放倍率，已含 1.02 安全余量）：松手过渡期间保存逐帧插值后的当前值；转台逐帧只读它、拖动逐帧只读按下时的快照，均不重算。
var _framing_fit_distance: float = 0.0
## 是否开启空格键控制的自动旋转（转台模式）；开启时会一次性计算整圈安全距离，之后逐帧只改角度。
var _turntable_enabled: bool = false
## 当前内容矩形四条边的 NDC 限值（正值方向与负值方向分开）：面板占据右侧后可用区域不再左右对称，必须用非对称边界取景。
var _limit_x_pos: float = 0.86
var _limit_x_neg: float = 0.86
var _limit_y_pos: float = 0.86
var _limit_y_neg: float = 0.86
## 随机种子按钮使用的随机数发生器，在 _ready() 中用系统熵随机化，避免每次启动得到相同序列。
var _rng := RandomNumberGenerator.new()

## 是否正在执行“拖动松手后的短时取景过渡”：为真时 _process 逐帧只做 O(1) 插值并暂停转台推进，不重算取景；公开供自检、基准与调试读取。
var settling: bool = false
## 松手过渡已用时间（秒）：仅在 settling 为真时累加，达到 release_settle_duration_sec 后结束过渡。
var _settle_elapsed_sec: float = 0.0
## 松手过渡的起点注视点/自动取景距离：松手时相机正在使用的锁定取景（_drag_target/_drag_fit_distance）。
var _settle_from_target: Vector3 = Vector3.ZERO
var _settle_from_fit_distance: float = 0.0
## 松手过渡的终点注视点/自动取景距离：松手那一帧由唯一一次完整取景算出的目标值。
var _settle_to_target: Vector3 = Vector3.ZERO
var _settle_to_fit_distance: float = 0.0

## 完整取景重算（O(顶点数)）累计次数：拖动、转台逐帧与松手过渡逐帧均不得增加；重置、地形重建、视口变化、面板折叠/界面显隐、拖动释放（开始过渡时一次）与转台开关时各 +1。
var framing_rebuild_count: int = 0
## 当前内容区在 NDC 中的中心（[-1,1] 为整个视口）：界面可见时偏向左上内容矩形中心，界面隐藏时为 (0,0)。
var view_center_ndc: Vector2 = Vector2.ZERO
## 当前内容区在 NDC 中的半宽与半高：界面可见时由内容矩形尺寸与 ui_content_fill_ratio 得出，界面隐藏时两轴都等于 view_fill_ratio。
var view_half_ndc: Vector2 = Vector2(0.86, 0.86)


func _ready() -> void:
	_rng.randomize()
	_fit_points = _terrain.get("fit_points_m")
	if _fit_points.is_empty():
		# 极端情况下（地形生成器未产出采样点）退回一个单位立方体，至少保证相机不会看向空无一物的方向。
		_fit_points = PackedVector3Array([Vector3(-1.0, 0.0, -1.0), Vector3(1.0, 1.0, 1.0)])
	_pivot = _compute_pivot(_fit_points)
	_control_panel = get_node_or_null("UI/PanelArea/ControlPanel")
	_connect_panel_signals()
	_initialize_ui_from_scene()
	# 初始视角按当前界面（默认展开）取景；此时子节点 Terrain._ready() 已生成网格、底座与水体。
	_reset_view()
	# 窗口被拉成其他宽高比时自动重新取景（低频操作）；用户已用滚轮设置的缩放倍率会被保留。
	get_viewport().size_changed.connect(_on_viewport_resized)
	# 运行时种子/高度变化、或外部直接调用 generate_terrain() 后，刷新取景采样点、状态文字并重新取景一次。
	_terrain.connect("terrain_regenerated", _on_terrain_regenerated)
	_sync_terrain_status()
	_panel_set("set_seed_status", ["当前种子 %d 已生效" % clampi(int(_terrain.get("noise_seed")), SEED_MIN, SEED_MAX)])


## 返回当前视角与取景状态的快照（供自检、性能探针与调试读取）：包含当前注视点/距离、缩放、角度、拖动/转台/松手过渡标志、过渡进度、重建计数与内容区 NDC 范围。
func get_view_state() -> Dictionary:
	return {
		"target": _framing_target,
		"fit_distance": _framing_fit_distance,
		"zoom_factor": _zoom_factor,
		"zoom_distance": _framing_fit_distance * _zoom_factor,
		"yaw_deg": _yaw_deg,
		"pitch_deg": _pitch_deg,
		"dragging": _dragging,
		"turntable_enabled": _turntable_enabled,
		"settling": settling,
		"settle_progress": clampf(_settle_elapsed_sec / maxf(release_settle_duration_sec, 0.0001), 0.0, 1.0) if settling else 0.0,
		"framing_rebuild_count": framing_rebuild_count,
		"view_center_ndc": view_center_ndc,
		"view_half_ndc": view_half_ndc
	}


## 截图脚本在加入场景树后调用：隐藏或显示整个界面（右侧控制面板 + 左下角操作提示），并立即按新内容区重新取景一次（低频操作）。
func set_hint_visible(is_visible: bool) -> void:
	if _ui_layer.visible == is_visible:
		return
	_ui_layer.visible = is_visible
	if not _dragging:
		_refit_current_context()


func _process(delta: float) -> void:
	# 一帧最多应用一次累积的拖动位移：先改 yaw/pitch，再用拖动按下时锁定的注视点与距离重放相机，绝不在热路径上重算取景。
	if _pending_drag_delta != Vector2.ZERO:
		var drag_delta: Vector2 = _pending_drag_delta
		_pending_drag_delta = Vector2.ZERO
		_apply_drag_delta(drag_delta)
		# 拖动期间注视点与取景距离保持按下左键时的快照，因此视角不会因为逐帧重新居中而晃动。
		_apply_camera_transform(_drag_target, _drag_fit_distance)
	# 拖动刚释放：只在这一帧做一次低频完整取景计算并开始平滑过渡；本帧先停在松手时的锁定画面上，避免一帧内瞬移。
	if _pending_release_refit:
		_pending_release_refit = false
		_begin_settle_after_drag()
		return
	# 松手过渡：逐帧只做 O(1) 插值并重放相机，不重算取景、不推进转台；过渡完成后的下一帧才恢复静止或继续转台。
	if settling:
		_advance_settle(delta)
		return
	if _turntable_enabled and not _dragging:
		_yaw_deg = wrapf(_yaw_deg + turntable_speed_deg_per_second * delta, -180.0, 180.0)
		# 转台同样只改角度：开启转台时已一次性算好整圈安全距离，逐帧不再做 O(顶点数) 的取景，避免转台掉帧。
		_apply_camera_transform(_framing_target, _framing_fit_distance)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_button := event as InputEventMouseButton
		if mouse_button.button_index == MOUSE_BUTTON_LEFT:
			if mouse_button.pressed:
				_begin_drag()
			else:
				_end_drag()
			get_viewport().set_input_as_handled()
		elif mouse_button.pressed and mouse_button.button_index == MOUSE_BUTTON_WHEEL_UP:
			if not _dragging:
				_zoom_by(zoom_step_factor)
			get_viewport().set_input_as_handled()
		elif mouse_button.pressed and mouse_button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if not _dragging:
				_zoom_by(1.0 / zoom_step_factor)
			get_viewport().set_input_as_handled()
		elif mouse_button.pressed and mouse_button.button_index == MOUSE_BUTTON_RIGHT:
			_reset_view()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _dragging:
		var motion := event as InputEventMouseMotion
		# 拖动期间只累积相对位移，不在这里触碰相机或重算取景；_process 每帧合并应用一次，避免同一帧多次改动引发抖动。
		_pending_drag_delta += motion.relative
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		var key_event := event as InputEventKey
		match key_event.keycode:
			KEY_R:
				_reset_view()
				get_viewport().set_input_as_handled()
			KEY_SPACE:
				# 拖动期间不切换转台：转台开关会改变取景距离，若在按住鼠标时切换会让锁定视角突然跳动。
				if not _dragging:
					_turntable_enabled = not _turntable_enabled
					_refit_current_context()
				get_viewport().set_input_as_handled()
			KEY_ESCAPE:
				get_tree().quit()
			_:
				pass


func _notification(what: int) -> void:
	# 窗口失去焦点时收不到鼠标松开事件：按松手处理——结束拖动并在下一帧开始一次“低频取景 + 平滑过渡”，避免视角黏着鼠标或松手瞬跳。
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT and _dragging:
		_dragging = false
		_pending_drag_delta = Vector2.ZERO
		_pending_release_refit = true
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)


## 建立与右侧控制面板的信号连接：种子、随机种子、应用高度、日照滑杆与折叠状态；面板缺失时静默跳过，3D 场景仍可独立运行。
func _connect_panel_signals() -> void:
	if _control_panel == null:
		push_warning("未找到 UI/PanelArea/ControlPanel：控制面板不可用，仅保留相机交互。")
		return
	for signal_name in ["seed_changed", "random_seed_requested", "height_apply_requested", "sun_changed", "collapsed_changed"]:
		if _control_panel.has_signal(signal_name):
			_control_panel.connect(signal_name, _panel_signal_handlers()[signal_name])


## 信号名到主场景处理函数的映射表；集中在一处便于核对每个面板信号都有对应实现，避免漏接或重名。
func _panel_signal_handlers() -> Dictionary:
	return {
		"seed_changed": _on_seed_changed,
		"random_seed_requested": _on_random_seed_requested,
		"height_apply_requested": _on_height_apply_requested,
		"sun_changed": _on_sun_changed,
		"collapsed_changed": _on_panel_collapsed_changed
	}


## 用场景里的真实值初始化面板：种子与高度取自 Terrain 的导出参数，三组日照滑杆由 Sun 节点当前能量与旋转反推，保证初始 UI 与实际灯光一致。
func _initialize_ui_from_scene() -> void:
	var initial_seed: int = clampi(int(_terrain.get("noise_seed")), SEED_MIN, SEED_MAX)
	_panel_set("set_seed_value", [initial_seed])
	_panel_set("set_height_inputs", [float(_terrain.get("max_height_m")), float(_terrain.get("min_height_m")), int(_terrain.get("height_interval"))])
	var initial_intensity: float = clampf(_sun.light_energy, 0.0, 4.0)
	var initial_elevation: float = clampf(-rad_to_deg(_sun.rotation.x), 0.0, 85.0)
	# 场景里方向角写的是 -48°，等价于 0..360° 口径下的 312°；这里把 Sun 的旋转归一到滑杆范围后再交给面板显示。
	var initial_azimuth: float = wrapf(rad_to_deg(_sun.rotation.y), 0.0, 360.0)
	if initial_azimuth >= 360.0 - 1e-6:
		initial_azimuth = 0.0
	_panel_set("set_sun_values", [initial_intensity, initial_elevation, initial_azimuth])


## 以“控件接口名 + 参数数组”的形式调用面板方法：面板或方法不存在时安全跳过，避免 UI 改名导致主逻辑报错中断。
func _panel_set(method_name: String, arguments: Array) -> void:
	if _control_panel != null and _control_panel.has_method(method_name):
		_control_panel.callv(method_name, arguments)


## 把地形当前状态同步到面板：高度说明（实际生效范围/取整/降级提示）与湖泊数量、负高度顶点数；任何地形重建后都会调用。
func _sync_terrain_status() -> void:
	if _control_panel == null:
		return
	_panel_set("set_height_status", [String(_terrain.get("height_settings_note"))])
	_panel_set("set_water_status", ["湖泊：%d 处 · 负高度顶点 %d 个（水位 0 米）" % [int(_terrain.get("water_basin_count")), int(_terrain.get("negative_vertex_count"))]])


## 种子输入合法变化：与当前种子相同则只提示不重建；不同则更新 Terrain.noise_seed 并重建一次，地形重建信号会刷新取景与状态文字。
func _on_seed_changed(seed_value: int) -> void:
	var clamped_seed: int = clampi(seed_value, SEED_MIN, SEED_MAX)
	var current_seed: int = int(_terrain.get("noise_seed"))
	if clamped_seed == current_seed:
		_panel_set("set_seed_value", [current_seed])
		_panel_set("set_seed_status", ["种子未变化，当前仍为 %d" % current_seed])
		return
	_terrain.set("noise_seed", clamped_seed)
	_cancel_drag()
	_terrain.call("generate_terrain")
	_panel_set("set_seed_value", [clamped_seed])
	_panel_set("set_seed_status", ["种子已更新为 %d，地形与湖泊已重建" % clamped_seed])


## 点击“随机种子”：用系统熵随机化的 RNG 生成一个新的合法 32 位非负整数（保证与当前种子不同），回填面板并重建地形。
func _on_random_seed_requested() -> void:
	var previous_seed: int = int(_terrain.get("noise_seed"))
	var new_seed: int = previous_seed
	var attempts: int = 0
	while new_seed == previous_seed and attempts < 8:
		new_seed = _rng.randi() & 0x7FFFFFFF
		attempts += 1
	if new_seed == previous_seed:
		new_seed = (previous_seed + 1) & 0x7FFFFFFF
	_terrain.set("noise_seed", new_seed)
	_cancel_drag()
	_terrain.call("generate_terrain")
	_panel_set("set_seed_value", [new_seed])
	_panel_set("set_seed_status", ["已生成随机种子 %d，地形与湖泊已重建" % new_seed])


## 点击“应用高度”：把三个输入值钳制到导出参数允许的范围后写入 Terrain 并重建一次；端点向内取整、无格点降级等由地形脚本处理并写入状态说明。
func _on_height_apply_requested(max_height: float, min_height: float, interval: int) -> void:
	var clamped_max: float = clampf(max_height, -50.0, 50.0)
	var clamped_min: float = clampf(min_height, -50.0, 50.0)
	var clamped_interval: int = clampi(interval, 1, 20)
	_terrain.set("max_height_m", clamped_max)
	_terrain.set("min_height_m", clamped_min)
	_terrain.set("height_interval", clamped_interval)
	_cancel_drag()
	_terrain.call("generate_terrain")
	_panel_set("set_height_inputs", [clamped_max, clamped_min, clamped_interval])


## 日照滑杆变化：只改写 Sun 的 light_energy 与 rotation（rotation.x = -仰角，rotation.y = 方向角），不重建地形、不触发取景重算。
func _on_sun_changed(intensity: float, elevation_deg: float, azimuth_deg: float) -> void:
	_sun.light_energy = clampf(intensity, 0.0, 4.0)
	_sun.rotation = Vector3(deg_to_rad(-clampf(elevation_deg, 0.0, 85.0)), deg_to_rad(azimuth_deg), 0.0)


## 面板折叠/展开：右侧预留宽度变化，重新计算内容区并立即完整取景；拖动期间跳过（松手时按新内容区取景），若正处于松手过渡则取消过渡并直接应用新取景。
func _on_panel_collapsed_changed(_collapsed: bool) -> void:
	if _dragging:
		return
	_refit_current_context()


## 视口尺寸变化：重新计算内容区并立即完整取景（低频）；拖动期间跳过（释放时会按新视口取景），若正处于松手过渡则取消过渡并直接应用新取景。
func _on_viewport_resized() -> void:
	if _dragging:
		return
	_refit_current_context()


## 地形重建后：刷新取景采样点与包围盒中心，结束可能残留的拖动或松手过渡，同步种子/高度/湖泊状态，并按当前模式立即做一次完整取景。
func _on_terrain_regenerated() -> void:
	var refreshed_points: PackedVector3Array = _terrain.get("fit_points_m")
	if refreshed_points.is_empty():
		return
	_fit_points = refreshed_points
	_pivot = _compute_pivot(_fit_points)
	_cancel_drag()
	_sync_terrain_status()
	_refit_current_context()


## 开始拖动：锁定当前注视点与自动取景距离（不含缩放倍率），清空上一轮累积位移，等待 _process 每帧合并应用。
## 若在松手过渡中开始新的拖动：立即取消过渡，并把当前已插值到的注视点/取景距离作为新的锁定值；相机保持原地不跳变。
func _begin_drag() -> void:
	if _dragging:
		return
	_cancel_settle()
	_dragging = true
	_pending_drag_delta = Vector2.ZERO
	_pending_release_refit = false
	_drag_target = _framing_target
	_drag_fit_distance = _framing_fit_distance
	# 拖动期间显示“抓取”光标，让用户知道视角正被直接操控。
	Input.set_default_cursor_shape(Input.CURSOR_DRAG)


## 结束拖动：松开左键后不立即改变相机，只在 _process 中标记一次低频重新取景；下一帧先用唯一一次完整取景算出目标，再以 release_settle_duration_sec 平滑过渡过去，避免松手瞬跳。
func _end_drag() -> void:
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)
	if not _dragging:
		return
	_dragging = false
	_pending_release_refit = true


## 取消拖动状态但不触发取景（同时作废尚未开始的松手取景标记）：供重置视角、种子/高度重建等会自行安排完整取景的路径复用，避免重复 O(顶点数) 计算。
func _cancel_drag() -> void:
	_dragging = false
	_pending_drag_delta = Vector2.ZERO
	_pending_release_refit = false
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


## 取消正在进行的松手过渡（不触发取景、不移动相机）：重置、地形重建、转台开关、面板折叠、界面显隐与视口变化等会立即应用新取景的路径在应用前调用，避免过渡之后继续覆盖新取景。
func _cancel_settle() -> void:
	settling = false
	_settle_elapsed_sec = 0.0


## 把一帧内累积的拖动位移换算成 yaw/pitch 变化：向右拖相机绕到左侧让地形跟随鼠标右转，向下拖抬高机位露出更多顶面。
func _apply_drag_delta(drag_delta: Vector2) -> void:
	_yaw_deg = wrapf(_yaw_deg - drag_delta.x * drag_sensitivity_deg_per_pixel, -180.0, 180.0)
	_pitch_deg = clampf(_pitch_deg + drag_delta.y * drag_sensitivity_deg_per_pixel, _MIN_PITCH_DEG, _MAX_PITCH_DEG)


## 回到默认视角：停止拖动、取消松手过渡与转台，恢复默认角度与默认缩放倍率，并立即做一次完整取景（R 键与鼠标右键都会调用；显式重置不做过渡）。
func _reset_view() -> void:
	_cancel_drag()
	_yaw_deg = default_yaw_deg
	_pitch_deg = clampf(default_pitch_deg, _MIN_PITCH_DEG, _MAX_PITCH_DEG)
	var min_zoom: float = minf(zoom_limits.x, zoom_limits.y)
	var max_zoom: float = maxf(zoom_limits.x, zoom_limits.y)
	_zoom_factor = clampf(default_zoom_factor, min_zoom, max_zoom)
	_turntable_enabled = false
	_refit_current_context()


## 低频完整取景入口：刷新内容区（界面显隐、面板折叠、视口大小决定），取消进行中的松手过渡，按当前是否转台选择紧致取景或整圈安全取景，计数 +1 并立即应用相机。
## 用于重置、重建、转台开关与布局变化等显式操作；松手后的自动重新居中则走 _begin_settle_after_drag 的平滑过渡，不会调用本函数直接跳变。
func _refit_current_context() -> void:
	if _fit_points.is_empty():
		return
	_cancel_settle()
	_refresh_view_limits()
	if _turntable_enabled:
		_compute_turntable_framing()
	else:
		_compute_tight_framing()
	framing_rebuild_count += 1
	_apply_camera_transform(_framing_target, _framing_fit_distance)


## 松手后的低频取景 + 平滑过渡入口：只在这里做一次完整取景计算（O(顶点数)），随后把相机从松手时的锁定取景在 release_settle_duration_sec 内平滑过渡到新取景。
## 起点取 _drag_target/_drag_fit_distance（松手时相机正在使用的锁定值），终点是本次完整取景算出的 _framing_target/_framing_fit_distance；若起终点几乎一致或时长为 0 则直接应用目标、不进入过渡。
func _begin_settle_after_drag() -> void:
	var from_target: Vector3 = _drag_target
	var from_fit_distance: float = _drag_fit_distance
	_refresh_view_limits()
	if _turntable_enabled:
		_compute_turntable_framing()
	else:
		_compute_tight_framing()
	framing_rebuild_count += 1
	var to_target: Vector3 = _framing_target
	var to_fit_distance: float = _framing_fit_distance
	var needs_transition: bool = release_settle_duration_sec > 0.0001 and (from_target.distance_to(to_target) > 1e-5 or absf(from_fit_distance - to_fit_distance) > 1e-5)
	if not needs_transition:
		# 起点终点几乎相同，或过渡时长被设为 0：直接停在完整取景结果上，不进入 settling。
		settling = false
		_settle_elapsed_sec = 0.0
		_framing_target = to_target
		_framing_fit_distance = to_fit_distance
		_apply_camera_transform(_framing_target, _framing_fit_distance)
		return
	_settle_from_target = from_target
	_settle_from_fit_distance = from_fit_distance
	_settle_to_target = to_target
	_settle_to_fit_distance = to_fit_distance
	_settle_elapsed_sec = 0.0
	settling = true
	# 松手这一帧相机仍停在锁定取景的起点上（_framing_target/_framing_fit_distance 保存当前插值值，即起点），不产生单帧瞬移。
	_framing_target = from_target
	_framing_fit_distance = from_fit_distance
	_apply_camera_transform(_framing_target, _framing_fit_distance)


## 推进松手过渡：按已用时间比例 t 与 smoothstep（3t²−2t³，起止速度都为 0）在起点/终点之间插值注视点与取景距离，再用 O(1) 重放相机。
## 到达终点时把当前取景固定为终点并结束 settling；整个过渡只读缓存值，不遍历取景点、不增加 framing_rebuild_count。
func _advance_settle(delta: float) -> void:
	_settle_elapsed_sec += delta
	var t: float = clampf(_settle_elapsed_sec / maxf(release_settle_duration_sec, 0.0001), 0.0, 1.0)
	var eased: float = t * t * (3.0 - 2.0 * t)
	_framing_target = _settle_from_target.lerp(_settle_to_target, eased)
	_framing_fit_distance = lerpf(_settle_from_fit_distance, _settle_to_fit_distance, eased)
	if t >= 1.0:
		settling = false
		_settle_elapsed_sec = 0.0
		_framing_target = _settle_to_target
		_framing_fit_distance = _settle_to_fit_distance
	_apply_camera_transform(_framing_target, _framing_fit_distance)


## 计算当前可用内容区（单位：NDC 中心 + 半宽高）与四条边限值：界面隐藏时用整视口与 view_fill_ratio；界面可见时扣除右侧面板与底部提示区，用 ui_content_fill_ratio 填充。
func _refresh_view_limits() -> void:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	if viewport_size.x < 1.0 or viewport_size.y < 1.0:
		viewport_size = Vector2(1600.0, 900.0)
	var ui_visible: bool = _ui_layer != null and _ui_layer.visible
	var tight_fill: float = clampf(view_fill_ratio, 0.3, 0.98)
	if not ui_visible:
		view_center_ndc = Vector2.ZERO
		view_half_ndc = Vector2(tight_fill, tight_fill)
	else:
		var reserved_right_px: float = 0.0
		if _control_panel != null and _control_panel.has_method("get_reserved_right_px"):
			reserved_right_px = float(_control_panel.call("get_reserved_right_px"))
		var left_px: float = _CONTENT_LEFT_MARGIN_PX
		var right_px: float = viewport_size.x - reserved_right_px
		var top_px: float = _CONTENT_TOP_MARGIN_PX
		var bottom_px: float = viewport_size.y - _CONTENT_BOTTOM_RESERVE_PX
		# 窗口极小时内容矩形会退化：退回整视口与 view_fill_ratio，保证后面除法和取景数学始终有效。
		if right_px - left_px < _MIN_CONTENT_SIZE_PX or bottom_px - top_px < _MIN_CONTENT_SIZE_PX:
			view_center_ndc = Vector2.ZERO
			view_half_ndc = Vector2(tight_fill, tight_fill)
		else:
			var center_x_px: float = (left_px + right_px) * 0.5
			var center_y_px: float = (top_px + bottom_px) * 0.5
			view_center_ndc = Vector2(center_x_px / viewport_size.x * 2.0 - 1.0, 1.0 - center_y_px / viewport_size.y * 2.0)
			var content_fill: float = clampf(ui_content_fill_ratio, 0.3, 0.98)
			view_half_ndc = Vector2((right_px - left_px) / viewport_size.x * content_fill, (bottom_px - top_px) / viewport_size.y * content_fill)
	# 允许的 NDC 区域 = 中心 ± 半宽高；正值方向与负值方向的边界不同，正值方向限值 = 中心 + 半宽，负值方向限值 = 半宽 - 中心。
	_limit_x_pos = clampf(view_center_ndc.x + view_half_ndc.x, 0.05, 0.99)
	_limit_x_neg = clampf(view_half_ndc.x - view_center_ndc.x, 0.05, 0.99)
	_limit_y_pos = clampf(view_center_ndc.y + view_half_ndc.y, 0.05, 0.99)
	_limit_y_neg = clampf(view_half_ndc.y - view_center_ndc.y, 0.05, 0.99)


## 由 yaw/pitch（度）得到从注视点指向相机的单位方向向量：yaw 控制水平环绕，pitch 控制机位高度。
func _offset_direction(yaw_deg: float, pitch_deg: float) -> Vector3:
	var yaw_rad: float = deg_to_rad(yaw_deg)
	var pitch_rad: float = deg_to_rad(clampf(pitch_deg, _MIN_PITCH_DEG, _MAX_PITCH_DEG))
	return Vector3(sin(yaw_rad) * cos(pitch_rad), sin(pitch_rad), cos(yaw_rad) * cos(pitch_rad)).normalized()


## 构造与 look_at 一致的相机右/上轴向：相机本地 -Z 指向注视点，本地 +X 为右、+Y 为上；返回 [right, up]。
func _camera_axes(offset_dir: Vector3) -> Array[Vector3]:
	var forward: Vector3 = -offset_dir
	var right: Vector3 = forward.cross(Vector3.UP).normalized()
	var up: Vector3 = right.cross(forward).normalized()
	var axes: Array[Vector3] = [right, up]
	return axes


## 把给定注视点与自动取景距离按当前 yaw/pitch 和缩放倍率应用到相机：O(1) 操作，不含任何顶点遍历，供拖动、转台与滚轮热路径复用。
func _apply_camera_transform(target: Vector3, fit_distance: float) -> void:
	var offset_dir: Vector3 = _offset_direction(_yaw_deg, _pitch_deg)
	_camera.position = target + offset_dir * fit_distance * _zoom_factor
	# 相机始终看向取景注视点；上方向取世界 +Y，避免滚转造成画面倾斜。
	_camera.look_at(target, Vector3.UP)


## 紧致取景：迭代移动注视点使投影范围中心落在 view_center_ndc，再求不裁切的最小距离（O(顶点数)×7，只在低频入口调用）。
func _compute_tight_framing() -> void:
	var offset_dir: Vector3 = _offset_direction(_yaw_deg, _pitch_deg)
	var axes: Array[Vector3] = _camera_axes(offset_dir)
	var right: Vector3 = axes[0]
	var up: Vector3 = axes[1]
	var aspect: float = _get_aspect()
	var half_height_tan: float = tan(deg_to_rad(_camera.fov) * 0.5)
	var half_width_tan: float = half_height_tan * aspect
	var target: Vector3 = _pivot
	var distance: float = _camera.near * 4.0
	for _iteration in 6:
		distance = _required_distance(target, offset_dir, right, up, half_width_tan, half_height_tan)
		var bounds_min := Vector2(INF, INF)
		var bounds_max := Vector2(-INF, -INF)
		for point in _fit_points:
			var relative: Vector3 = point - target
			var depth: float = distance - relative.dot(offset_dir)
			# 透视投影到 NDC：x/y 除以景深与对应方向的半视场角正切，得到相对视口中心的 [-1, 1] 位置。
			var ndc := Vector2(relative.dot(right) / (depth * half_width_tan), relative.dot(up) / (depth * half_height_tan))
			bounds_min = bounds_min.min(ndc)
			bounds_max = bounds_max.max(ndc)
		var center: Vector2 = (bounds_min + bounds_max) * 0.5
		# 投影中心比目标中心偏右/偏上时，把注视点朝对应的相机右方/上方平移，使主体视觉中心落到可用内容区中心。
		target += right * ((center.x - view_center_ndc.x) * half_width_tan * distance) + up * ((center.y - view_center_ndc.y) * half_height_tan * distance)
	distance = _required_distance(target, offset_dir, right, up, half_width_tan, half_height_tan)
	# 乘 1.02 吸收迭代收敛误差与浮点误差，让实际占比略小于填充率，边界处不会因舍入而裁掉一两个像素。
	_framing_target = target
	_framing_fit_distance = distance * 1.02


## 转台整圈安全取景：以包围盒中心为注视点，在当前 pitch 下每隔 15° 采样一圈共 24 个 yaw，取所需距离的最大值；一次低频计算支撑整圈旋转不裁切。
func _compute_turntable_framing() -> void:
	var target: Vector3 = _pivot
	var aspect: float = _get_aspect()
	var half_height_tan: float = tan(deg_to_rad(_camera.fov) * 0.5)
	var half_width_tan: float = half_height_tan * aspect
	var required_max: float = _camera.near * 4.0
	for sample_index in 24:
		var sample_yaw: float = float(sample_index) * 15.0
		var offset_dir: Vector3 = _offset_direction(sample_yaw, _pitch_deg)
		var axes: Array[Vector3] = _camera_axes(offset_dir)
		required_max = maxf(required_max, _required_distance(target, offset_dir, axes[0], axes[1], half_width_tan, half_height_tan))
	# 转台取景以包围盒中心为轴，并取 24 个方向中最大的所需距离：它通常比某一方位的紧致取景更大（主体略小），换来整圈旋转时相机距离恒定、任何方位都不裁切。
	_framing_target = target
	_framing_fit_distance = required_max * 1.02


## 在固定注视点下计算不裁切的最小距离：正值/负值方向分别使用 _limit_x_pos/_limit_x_neg/_limit_y_pos/_limit_y_neg 四个 NDC 边界（非对称内容区）。
func _required_distance(center: Vector3, offset_dir: Vector3, right: Vector3, up: Vector3, half_width_tan: float, half_height_tan: float) -> float:
	var required_distance: float = _camera.near * 4.0
	for point in _fit_points:
		var relative: Vector3 = point - center
		# along 是采样点在相机方向上的前后偏移；相机越远，点的景深越大，允许的横向/纵向偏移也越大。
		var along: float = relative.dot(offset_dir)
		var lateral: float = relative.dot(right)
		var vertical: float = relative.dot(up)
		# 由 |NDC| 边界反解所需景深：正值方向除以对应正限值，负值方向除以对应负限值，再换算成相机距离。
		var depth_x: float = lateral / (_limit_x_pos * half_width_tan) if lateral >= 0.0 else (-lateral) / (_limit_x_neg * half_width_tan)
		var depth_y: float = vertical / (_limit_y_pos * half_height_tan) if vertical >= 0.0 else (-vertical) / (_limit_y_neg * half_height_tan)
		required_distance = maxf(required_distance, along + maxf(depth_x, depth_y))
	return required_distance


## 读取当前视口宽高比；窗口最小化时会得到 0 尺寸，因此退回 16:9，避免除零或相机突然跳远。
func _get_aspect() -> float:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	if viewport_size.x < 1.0 or viewport_size.y < 1.0:
		return 16.0 / 9.0
	return viewport_size.x / viewport_size.y


## 按倍率缩放并限制在上下限内：向上滚一格传入 zoom_step_factor 推近，向下滚传入倒数拉远；只更新缩放倍率与相机距离，不重算取景。
## 松手过渡期间滚轮基于当前插值到的注视点/取景距离立即应用缩放（视线不跳），过渡继续推进并在终点结束。
func _zoom_by(factor: float) -> void:
	var min_zoom: float = minf(zoom_limits.x, zoom_limits.y)
	var max_zoom: float = maxf(zoom_limits.x, zoom_limits.y)
	_zoom_factor = clampf(_zoom_factor * factor, min_zoom, max_zoom)
	_apply_camera_transform(_framing_target, _framing_fit_distance)


## 计算一组采样点的轴对齐包围盒中心，作为取景迭代的初始注视点与转台整圈取景的旋转中心。
func _compute_pivot(points: PackedVector3Array) -> Vector3:
	var bounds := AABB(points[0], Vector3.ZERO)
	for point in points:
		bounds = bounds.expand(point)
	return bounds.get_center()
