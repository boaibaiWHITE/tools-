extends Node3D
## 主场景控制器：负责白模的默认取景、鼠标环绕/缩放/自动旋转，以及为截图脚本提供隐藏提示的接口。
## 地形的几何与高度统计全部来自子节点 Terrain；本脚本只读取它的取景采样点，
## 因此修改网格规模、边长或高差后，默认相机仍会自动把整块地形连同底座完整收进画面。

@export_group("默认视角")
## 默认水平环绕角（度）：0 表示相机位于 +Z 正对地形，正值让相机绕到 +X 一侧，形成 3/4 视角。
@export_range(-180.0, 180.0, 0.5) var default_yaw_deg: float = 40.0
## 默认俯视角（度）：34 度介于正俯视与低平视之间，既能看清方格网，又能读出山脊与沟谷的起伏。
@export_range(8.0, 85.0, 0.5) var default_pitch_deg: float = 34.0
## 取景填充率：完成视觉居中后，主体在画面中最多占该比例（0.86 表示四周至少各留 7% 边距），保证不贴边、不裁切。
@export_range(0.5, 0.95, 0.01) var view_fill_ratio: float = 0.86

@export_group("交互")
## 鼠标拖动灵敏度（度/像素）：按住左键每移动 1 像素转过的角度，0.22 度手感平稳且不会一拖就转过头。
@export_range(0.05, 1.0, 0.01) var drag_sensitivity_deg_per_pixel: float = 0.22
## 自动旋转速度（度/秒）：空格键开启转台后每秒绕 Y 轴转过的角度，8 度约 45 秒转一圈。
@export_range(0.0, 60.0, 0.5) var turntable_speed_deg_per_second: float = 8.0
## 滚轮缩放倍率：每滚一格相机距离乘上的系数，0.9 表示推近 10%；滚轮向下时自动取倒数拉远。
@export_range(0.4, 1.0, 0.01) var zoom_step_factor: float = 0.9
## 缩放上下限（相对自动取景距离的倍率）：0.45 可贴近看细节，2.1 可拉远看整体；滚轮是唯一直接调整缩放倍率的操作，R/右键重置会恢复 1.0，旋转不改变倍率——倍率 ≥1 时旋转仍完整取景，推近到 <1 后旋转不会自动恢复全貌，需重置或滚轮拉远。
@export var zoom_limits: Vector2 = Vector2(0.45, 2.1)

## 俯视角的安全范围（度）：下限避免相机贴到地平线以下，上限避免俯视到看不出起伏。
const _MIN_PITCH_DEG: float = 8.0
const _MAX_PITCH_DEG: float = 80.0

## 地形节点（terrain_generator.gd）；用动态访问读取取景点，避免依赖尚未生成的全局类缓存。
@onready var _terrain: Node3D = $Terrain
## 场景中的主相机，初始化与交互都会实时改写它的位置与朝向。
@onready var _camera: Camera3D = $Camera3D
## 左下角的操作提示容器，截图脚本可通过 set_hint_visible() 将它隐藏。
@onready var _hint_area: Control = $UI/HintArea

## 取景采样点（世界坐标），来自地形脚本；默认取景、拖动与转台都基于同一组点计算距离。
var _fit_points: PackedVector3Array = PackedVector3Array()
## 取景迭代的初始注视点：取全部取景采样点包围盒的中心；最终注视点会按当前朝向自动微调以保持画面居中。
var _pivot: Vector3 = Vector3.ZERO
## 当前水平环绕角（度），由默认值、鼠标拖动和自动旋转共同更新。
var _yaw_deg: float = 40.0
## 当前俯视角（度），始终被限制在安全范围内。
var _pitch_deg: float = 34.0
## 当前缩放倍率：相对自动取景距离的乘数，重置视角时回到 1.0。
var _zoom_factor: float = 1.0
## 是否正在按住左键拖动；拖动期间暂停自动旋转，避免两种输入互相打架。
var _dragging: bool = false
## 是否开启空格键控制的自动旋转（转台模式），默认关闭以保证打开时画面稳定、截图可复现。
var _turntable_enabled: bool = false


func _ready() -> void:
	# 子节点 Terrain 的 _ready() 会先于本节点执行，此时取景采样点已经生成完毕。
	_fit_points = _terrain.get("fit_points_m")
	if _fit_points.is_empty():
		# 极端情况下（地形生成器未产出采样点）退回一个单位立方体，至少保证相机不会看向空无一物的方向。
		_fit_points = PackedVector3Array([Vector3(-1.0, 0.0, -1.0), Vector3(1.0, 1.0, 1.0)])
	_pivot = _compute_pivot(_fit_points)
	_reset_view()
	# 窗口被拉成其他宽高比时自动重新取景；用户已用滚轮设置的缩放倍率会被保留。
	get_viewport().size_changed.connect(_apply_camera)
	# 运行时如果有人改参数并重新生成地形，就刷新取景采样点，避免相机仍按旧地形框选。
	_terrain.connect("terrain_regenerated", _on_terrain_regenerated)


## 截图脚本在加入场景树后调用：隐藏或显示左下角操作提示。相机、灯光和地形完全不受影响。
func set_hint_visible(is_visible: bool) -> void:
	_hint_area.visible = is_visible


## 地形重新生成后刷新取景数据：重新读取采样点与中心并立刻重新取景，缩放倍率与当前角度保持不变。
func _on_terrain_regenerated() -> void:
	var refreshed_points: PackedVector3Array = _terrain.get("fit_points_m")
	if refreshed_points.is_empty():
		return
	_fit_points = refreshed_points
	_pivot = _compute_pivot(_fit_points)
	_apply_camera()


func _process(delta: float) -> void:
	# 只有开启转台且没有拖动时才推进角度；每帧按新朝向重算自动取景距离，倍率未推近（≥1）时转到任何方位都完整取景，推近后的裁切由缩放倍率决定。
	if _turntable_enabled and not _dragging:
		_yaw_deg = wrapf(_yaw_deg + turntable_speed_deg_per_second * delta, -180.0, 180.0)
		_apply_camera()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_button := event as InputEventMouseButton
		if mouse_button.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mouse_button.pressed
			# 拖动期间显示“抓取”光标，让用户知道视角正被直接操控；松开后恢复箭头。
			Input.set_default_cursor_shape(Input.CURSOR_DRAG if _dragging else Input.CURSOR_ARROW)
			get_viewport().set_input_as_handled()
		elif mouse_button.pressed and mouse_button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_by(zoom_step_factor)
			get_viewport().set_input_as_handled()
		elif mouse_button.pressed and mouse_button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_by(1.0 / zoom_step_factor)
			get_viewport().set_input_as_handled()
		elif mouse_button.pressed and mouse_button.button_index == MOUSE_BUTTON_RIGHT:
			_reset_view()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _dragging:
		var motion := event as InputEventMouseMotion
		# 向右拖时相机绕到物体左侧，让地形看起来跟随鼠标向右转；向下拖则抬高机位，露出更多顶面。
		_yaw_deg = wrapf(_yaw_deg - motion.relative.x * drag_sensitivity_deg_per_pixel, -180.0, 180.0)
		_pitch_deg = clampf(_pitch_deg + motion.relative.y * drag_sensitivity_deg_per_pixel, _MIN_PITCH_DEG, _MAX_PITCH_DEG)
		_apply_camera()
	elif event is InputEventKey and event.pressed and not event.echo:
		var key_event := event as InputEventKey
		match key_event.keycode:
			KEY_R:
				_reset_view()
				get_viewport().set_input_as_handled()
			KEY_SPACE:
				_turntable_enabled = not _turntable_enabled
				get_viewport().set_input_as_handled()
			KEY_ESCAPE:
				get_tree().quit()
			_:
				pass


func _notification(what: int) -> void:
	# 窗口失去焦点时收不到鼠标松开事件，主动结束拖动，避免切回窗口后视角还黏着鼠标。
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT and _dragging:
		_dragging = false
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)


## 回到默认视角：恢复导出参数中的角度与 1.0 缩放倍率，停止拖动与自动旋转，并立即重新取景。
func _reset_view() -> void:
	_yaw_deg = default_yaw_deg
	_pitch_deg = clampf(default_pitch_deg, _MIN_PITCH_DEG, _MAX_PITCH_DEG)
	_zoom_factor = 1.0
	_dragging = false
	_turntable_enabled = false
	_apply_camera()


## 把当前角度与缩放倍率应用到相机：先按朝向求出视觉居中的注视点与不裁切的最小距离，再乘以用户缩放倍率。
func _apply_camera() -> void:
	if _fit_points.is_empty():
		return
	var yaw_rad: float = deg_to_rad(_yaw_deg)
	var pitch_rad: float = deg_to_rad(clampf(_pitch_deg, _MIN_PITCH_DEG, _MAX_PITCH_DEG))
	# offset_dir 从注视点指向相机：yaw 控制水平环绕，pitch 控制机位高度，归一化后长度恒为 1。
	var offset_dir := Vector3(
		sin(yaw_rad) * cos(pitch_rad),
		sin(pitch_rad),
		cos(yaw_rad) * cos(pitch_rad)
	).normalized()
	# 相机本地 -Z 指向注视点，本地 +X 为右、+Y 为上；这里手动构造与 look_at 一致的三个轴向。
	var forward: Vector3 = -offset_dir
	var right: Vector3 = forward.cross(Vector3.UP).normalized()
	var up: Vector3 = right.cross(forward).normalized()
	var aspect: float = _get_aspect()
	var half_height_tan: float = tan(deg_to_rad(_camera.fov) * 0.5)
	var half_width_tan: float = half_height_tan * aspect
	var ratio: float = clampf(view_fill_ratio, 0.3, 0.98)
	var framing: Dictionary = _compute_framing(offset_dir, right, up, half_width_tan, half_height_tan, ratio)
	var framing_target: Vector3 = framing["target"]
	# 乘 1.02 吸收迭代收敛误差与浮点误差，让实际占比略小于填充率，边界处不会因舍入而裁掉一两个像素。
	var framing_distance: float = float(framing["distance"]) * 1.02
	_camera.position = framing_target + offset_dir * framing_distance * _zoom_factor
	# 相机始终看向视觉居中的注视点；上方向取世界 +Y，避免滚转造成画面倾斜。
	_camera.look_at(framing_target, Vector3.UP)


## 求当前朝向下的最佳取景：迭代移动注视点让主体在画面里上下左右居中，并给出不裁切的最小距离。
func _compute_framing(offset_dir: Vector3, right: Vector3, up: Vector3, half_width_tan: float, half_height_tan: float, ratio: float) -> Dictionary:
	# 以包围盒中心为迭代起点，每轮先按当前注视点求最小距离，再根据投影范围的中心偏差把注视点朝同方向平移。
	var target: Vector3 = _pivot
	var framing_distance: float = _camera.near * 4.0
	for _iteration in 5:
		framing_distance = _required_distance(target, offset_dir, right, up, half_width_tan, half_height_tan, ratio)
		var bounds_min := Vector2(INF, INF)
		var bounds_max := Vector2(-INF, -INF)
		for point in _fit_points:
			var relative: Vector3 = point - target
			var depth: float = framing_distance - relative.dot(offset_dir)
			# 透视投影到归一化设备坐标：x/y 除以景深与半视场角正切，得到 [-1, 1] 之间的画面位置。
			var ndc := Vector2(
				relative.dot(right) / (depth * half_width_tan),
				relative.dot(up) / (depth * half_height_tan)
			)
			bounds_min = bounds_min.min(ndc)
			bounds_max = bounds_max.max(ndc)
		var center: Vector2 = (bounds_min + bounds_max) * 0.5
		# 内容整体偏右（center.x > 0）就把注视点朝相机右方平移，偏上就朝上方平移，使四周留白趋于均衡。
		target += right * (center.x * half_width_tan * framing_distance) + up * (center.y * half_height_tan * framing_distance)
	# 五轮平移后投影中心已基本归零，最后按最终注视点重新求一次精确的不裁切距离。
	framing_distance = _required_distance(target, offset_dir, right, up, half_width_tan, half_height_tan, ratio)
	return {"target": target, "distance": framing_distance}


## 在固定注视点下计算最小距离：让每个采样点都落在 ratio 取景框内所需的相机距离，取其中的最大值。
func _required_distance(center: Vector3, offset_dir: Vector3, right: Vector3, up: Vector3, half_width_tan: float, half_height_tan: float, ratio: float) -> float:
	var required_distance: float = _camera.near * 4.0
	for point in _fit_points:
		var relative: Vector3 = point - center
		# along 是采样点在相机方向上的前后偏移；相机越远，点的景深越大，允许的横向/纵向偏移也越大。
		var along: float = relative.dot(offset_dir)
		var lateral: float = absf(relative.dot(right))
		var vertical: float = absf(relative.dot(up))
		# 由 |横向| ≤ ratio × 半宽 × 景深 与 |纵向| ≤ ratio × 半高 × 景深 解出所需的最小景深。
		var depth_needed: float = maxf(lateral / (ratio * half_width_tan), vertical / (ratio * half_height_tan))
		required_distance = maxf(required_distance, along + depth_needed)
	return required_distance


## 读取当前视口宽高比；窗口最小化时会得到 0 尺寸，因此退回 16:9，避免除零或相机突然跳远。
func _get_aspect() -> float:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	if viewport_size.x < 1.0 or viewport_size.y < 1.0:
		return 16.0 / 9.0
	return viewport_size.x / viewport_size.y


## 按倍率缩放并限制在上下限内：向上滚一格传入 zoom_step_factor 推近，向下滚传入倒数拉远。
func _zoom_by(factor: float) -> void:
	var min_zoom: float = minf(zoom_limits.x, zoom_limits.y)
	var max_zoom: float = maxf(zoom_limits.x, zoom_limits.y)
	_zoom_factor = clampf(_zoom_factor * factor, min_zoom, max_zoom)
	_apply_camera()


## 计算一组采样点的轴对齐包围盒中心，作为取景迭代的初始注视点。
func _compute_pivot(points: PackedVector3Array) -> Vector3:
	var bounds := AABB(points[0], Vector3.ZERO)
	for point in points:
		bounds = bounds.expand(point)
	return bounds.get_center()
