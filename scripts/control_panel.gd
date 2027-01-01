extends PanelContainer
## 地形控制台 v2 控制面板（纯视图层）：只负责程序化搭建中文界面、校验输入、维护展示状态与派发信号，
## 不生成地形、不修改光照和水体，也不保存来自主场景的业务数据；所有业务结果都由主场景收到信号后决定。
## 公开接口（供 main.gd 连接与调用）：
## - 信号 seed_changed(seed_value: int)：种子经合法修改后发出，值为无量纲整数，范围 0..2147483647。
## - 信号 random_seed_requested：点击“随机种子”时发出；面板不生成种子，由主场景生成后回填。
## - 信号 height_apply_requested(max_height: float, min_height: float, interval: int)：仅点击“应用高度”时发出；
##   高度与间隔的单位都是米，只在显式点击时提交，方便主场景一次性重建地形。
## - 信号 sun_changed(intensity: float, elevation_deg: float, azimuth_deg: float)：任一太阳滑杆变化即发出；
##   强度为无量纲倍率，高度为太阳仰角（度），方向为水平方位角（度）。
## - 信号 collapsed_changed(collapsed: bool)：折叠状态真正变化时发出，主场景据此重算相机取景预留宽度。
## - 方法：set_seed_value/get_seed_value/set_seed_status、set_height_inputs/get_height_inputs/set_height_status、
##   set_water_status、set_sun_values/get_sun_values、set_collapsed/is_collapsed、get_reserved_right_px 等公开方法。
##   所有 set_ 开头的同步方法只回填控件与提示文字，不发出对应的数据变化信号，避免主场景回填时形成信号回环。
## 约束与布局：
## - 全部控件、字体（SystemFont）与样式（StyleBoxFlat/StyleBoxLine）都在 _ready() 中程序化创建，不依赖外部资源或全局类缓存。
## - 面板由 main.tscn 放在全屏 MarginContainer（PanelArea）的右上角，展开宽 336 像素、折叠宽 204 像素，
##   高度由内容自然撑开（主场景实测默认约 518 像素），保证在 1280×720 与 1600×900 窗口下不溢出。
## - 根面板鼠标过滤为 STOP，阻止在面板上按下或拖动时穿透到 3D 相机旋转逻辑；装饰容器与只读标签统一设为 IGNORE。
## - 所有子节点名保持稳定，主场景可通过 find_child(节点名, true, false) 找到；节点名、单位与校验规则见各处注释。

# ===== 公开信号：只表达“用户想做什么”，面板自身不保存业务结果 =====

## 种子经过合法修改后发出：来源包括程序直接写 SeedSpin.value、上下箭头步进、回车或失焦提交合法整数；
## 非法文本被拒绝时绝不发出。程序调用 set_seed_value() 回填时同样不发出。
signal seed_changed(seed_value: int)

## 点击“随机种子”按钮时发出；面板不自行生成随机数，保证种子来源由主场景统一管理，便于复现与测试注入。
signal random_seed_requested

## 点击“应用高度”按钮时发出：max_height/min_height/interval 的单位均为米；修改三个输入框本身不会触发该信号。
signal height_apply_requested(max_height: float, min_height: float, interval: int)

## 任一太阳滑杆变化时发出：先刷新数值标签再发信号，保证主场景回调里读到的数值与界面显示一致；
## 强度为无量纲倍率，仰角与方位角的单位为度。程序调用 set_sun_values() 回填时不发出。
signal sun_changed(intensity: float, elevation_deg: float, azimuth_deg: float)

## 折叠状态发生变化时发出：true 表示已收起，false 表示已展开；初始化和重复设置相同状态都不发出。
signal collapsed_changed(collapsed: bool)

# ===== 公开常量：布局与种子范围的唯一事实来源，主场景取景与校验都以这里为准 =====

## 展开状态下的面板宽度（像素）：左右内边距各 16 像素，内容区宽度因此为 304 像素，能放下所有控件而不拥挤。
const EXPANDED_WIDTH_PX: float = 336.0

## 折叠状态下的面板宽度（像素）：只保留标题行，内容区 172 像素刚好容纳 5 字标题与“展开”按钮，给地形让出更多画面。
const COLLAPSED_WIDTH_PX: float = 204.0

## 面板右侧到屏幕边缘的留白（像素）：必须与 main.tscn 中 PanelArea 的右边距 20 保持一致，取景换算才不会偏差。
const PANEL_EDGE_MARGIN_PX: float = 20.0

## 面板左侧与地形主体之间的安全间隙（像素）：在主场景相机取景时额外预留，避免地形紧贴面板或被面板遮住细节。
const PANEL_RIGHT_GAP_PX: float = 16.0

## 合法种子的最小值（含）：主场景生成随机种子时也须落在此区间，0 是有效种子而不是“未设置”。
const SEED_MIN: int = 0

## 合法种子的最大值（含），等于 32 位有符号整数上限；SeedSpin 的范围与文本校验共用这一上限。
const SEED_MAX: int = 2147483647

# ===== 默认值与范围常量：与主场景默认参数保持一致，并收口所有数值边界 =====

## 初始种子：与主场景首次读取的默认种子一致；主场景会在 _ready() 中再次调用 setter 对齐。
const DEFAULT_SEED: int = 20261227
## 种子上限的十进制文本：与 SEED_MAX 保持一致（2147483647），供 _is_valid_seed_text() 做长度与字典序安全预检。
const SEED_MAX_TEXT: String = "2147483647"
## 种子十进制文本允许的最大有效位数：等于 SEED_MAX_TEXT 的长度 10；去掉前导零后超过 10 位必然大于上限。
const SEED_MAX_DIGITS: int = 10
## 最高高度默认值（米）。
const DEFAULT_MAX_HEIGHT_M: float = 11.0
## 最低高度默认值（米）。
const DEFAULT_MIN_HEIGHT_M: float = -4.0
## 变化值间隔默认值（米）。
const DEFAULT_INTERVAL_M: int = 1
## 日照强度默认值（无量纲倍率）。
const DEFAULT_SUN_INTENSITY: float = 1.5
## 日照高度默认值（度）。
const DEFAULT_SUN_ELEVATION_DEG: float = 40.0
## 日照方向默认值（度）。
const DEFAULT_SUN_AZIMUTH_DEG: float = 312.0

## 最高/最低高度输入的对称范围（米）：±50 米足够覆盖山谷与高峰，同时避免无意义的超大数值。
const HEIGHT_LIMIT_M: float = 50.0
## 高度输入的步长（米）：0.1 米对应 SpinBox 显示的 1 位小数。
const HEIGHT_STEP_M: float = 0.1
## 变化值间隔下限（米）。
const INTERVAL_MIN_M: int = 1
## 变化值间隔上限（米）。
const INTERVAL_MAX_M: int = 20
## 变化值间隔步长（米），配合 rounded=true 保证输入框只显示整数。
const INTERVAL_STEP_M: float = 1.0

## 日照强度下限（无量纲倍率）。
const SUN_INTENSITY_MIN: float = 0.0
## 日照强度上限（无量纲倍率）。
const SUN_INTENSITY_MAX: float = 4.0
## 日照强度步长（无量纲倍率），对应标签显示的两位小数。
const SUN_INTENSITY_STEP: float = 0.05
## 日照高度下限（度）。
const SUN_ELEVATION_MIN_DEG: float = 0.0
## 日照高度上限（度）：85 度接近天顶但保留一定倾角，避免阴影与法线退化。
const SUN_ELEVATION_MAX_DEG: float = 85.0
## 日照高度步长（度）。
const SUN_ELEVATION_STEP_DEG: float = 1.0
## 日照方向下限（度）：0 度与 360 度等价，首尾都允许便于表现完整一圈。
const SUN_AZIMUTH_MIN_DEG: float = 0.0
## 日照方向上限（度）。
const SUN_AZIMUTH_MAX_DEG: float = 360.0
## 日照方向步长（度）。
const SUN_AZIMUTH_STEP_DEG: float = 1.0

## 面板根内边距（像素）：左右各 16，与 EXPANDED_WIDTH_PX 的 336 像素定义配套。
const PANEL_PADDING_X_PX: float = 16.0
## 面板根内边距（像素）：上下各 14，紧凑但不贴边。
const PANEL_PADDING_Y_PX: float = 14.0
## 标题字号（像素）。
const FONT_SIZE_TITLE: int = 18
## 分组标题字号（像素）。
const FONT_SIZE_SECTION: int = 13
## 字段标签字号（像素）。
const FONT_SIZE_FIELD: int = 13
## 小字说明字号（像素）。
const FONT_SIZE_HINT: int = 11
## 状态标签字号（像素），符合“约 12 号、柔和可读”的要求。
const FONT_SIZE_STATUS: int = 12
## 滑杆数值标签字号（像素）。
const FONT_SIZE_VALUE: int = 13
## 按钮与输入框字号（像素）。
const FONT_SIZE_CONTROL: int = 14
## 单行输入控件与主按钮的统一高度（像素）：保证按钮、输入框不挤扁，行高一致。
const CONTROL_HEIGHT_PX: float = 32.0
## 高度与间隔输入框的固定宽度（像素）：三行右边缘对齐，且足以显示“-50.0”等较长数值。
const SPIN_WIDTH_PX: float = 108.0
## 滑杆行高度（像素）：26 像素的可点击区域加行距，拖动抓取点不局促。
const SLIDER_ROW_HEIGHT_PX: float = 28.0
## 滑杆数值标签的固定最小宽度（像素）：固定右对齐，数值位数变化时滑杆宽度不抖动。
const SLIDER_VALUE_WIDTH_PX: float = 48.0
## 太阳滑杆字段名的固定宽度（像素）：“日照强度”等 4 个汉字留出余量，三根滑杆左边缘对齐。
const SLIDER_FIELD_WIDTH_PX: float = 56.0
## 折叠按钮宽度（像素）：折叠宽度 204 像素时仍能与标题并排放下。
const COLLAPSE_BUTTON_WIDTH_PX: float = 58.0
## 折叠按钮高度（像素）。
const COLLAPSE_BUTTON_HEIGHT_PX: float = 28.0

# 配色常量：深色半透明底 + 柔和蓝灰文字，在亮色天空与暗色地形上都保持足够对比度。
## 面板背景色（深蓝灰、88% 不透明，能隐约透出地形又不影响文字阅读）。
const COLOR_PANEL_BG := Color(0.065, 0.09, 0.125, 0.88)
## 面板细描边颜色。
const COLOR_PANEL_BORDER := Color(0.25, 0.34, 0.45, 0.55)
## 标题与按钮文字颜色。
const COLOR_TITLE := Color(0.93, 0.96, 0.99, 1.0)
## 分组标题颜色（柔和天蓝，建立层级）。
const COLOR_SECTION := Color(0.60, 0.77, 0.93, 1.0)
## 字段标签颜色。
const COLOR_FIELD := Color(0.82, 0.87, 0.93, 1.0)
## 数值标签颜色。
const COLOR_VALUE := Color(0.95, 0.97, 1.0, 1.0)
## 小字说明颜色。
const COLOR_HINT := Color(0.58, 0.67, 0.77, 1.0)
## 状态文字颜色（柔和灰蓝）。
const COLOR_STATUS := Color(0.66, 0.75, 0.84, 1.0)
## 非法输入提示颜色（柔和琥珀色）：只用于种子校验失败，提醒用户但不过分刺眼。
const COLOR_STATUS_WARNING := Color(0.96, 0.78, 0.52, 1.0)
## 强调色（滑杆填充、焦点描边、输入框焦点边框）。
const COLOR_ACCENT := Color(0.36, 0.63, 0.89, 1.0)
## 分隔线颜色。
const COLOR_SEPARATOR := Color(0.28, 0.36, 0.47, 0.62)
## 输入框背景色。
const COLOR_CONTROL_BG := Color(0.04, 0.06, 0.09, 0.92)
## 输入框描边颜色。
const COLOR_CONTROL_BORDER := Color(0.23, 0.31, 0.42, 0.92)
## 次要按钮背景色。
const COLOR_BUTTON_BG := Color(0.15, 0.21, 0.29, 0.94)
## 次要按钮悬停背景色。
const COLOR_BUTTON_BG_HOVER := Color(0.19, 0.27, 0.37, 0.97)
## 次要按钮按下背景色。
const COLOR_BUTTON_BG_PRESSED := Color(0.11, 0.17, 0.24, 0.98)
## 次要按钮描边颜色。
const COLOR_BUTTON_BORDER := Color(0.30, 0.39, 0.51, 0.90)
## 主按钮（应用高度）背景色。
const COLOR_PRIMARY_BG := Color(0.16, 0.41, 0.62, 0.96)
## 主按钮悬停背景色。
const COLOR_PRIMARY_BG_HOVER := Color(0.20, 0.48, 0.70, 0.98)
## 主按钮按下背景色。
const COLOR_PRIMARY_BG_PRESSED := Color(0.12, 0.34, 0.53, 0.99)
## 主按钮描边颜色。
const COLOR_PRIMARY_BORDER := Color(0.35, 0.62, 0.85, 0.95)
## 焦点高亮描边颜色。
const COLOR_FOCUS_BORDER := Color(0.50, 0.76, 1.0, 0.95)
## 滑杆轨道底色。
const COLOR_TRACK := Color(0.14, 0.20, 0.28, 0.95)
## 滑杆已填充部分颜色。
const COLOR_TRACK_FILL := Color(0.33, 0.61, 0.88, 1.0)
## 滑杆悬停/聚焦时已填充部分颜色。
const COLOR_TRACK_FILL_HIGHLIGHT := Color(0.44, 0.72, 0.97, 1.0)

# ===== 内部控制逻辑：种子输入框子类、控件引用与运行状态 =====

## 种子输入框：把外部 apply() 调用转交给面板统一处理。
## 为什么需要：Godot 4.8 的 SpinBox 原生 apply() 与回车/失焦提交都用 Expression 解析文本，遇到纯文字（如 “abc”）会静默回填旧值，
## 遇到超过 64 位的纯数字串还会调用 to_int() 并打印引擎 ERROR；面板接管文本提交后，才能先做字符集/长度/字典序预检、
## 再安全解析或恢复（非法时统一显示中文提示并恢复上次有效值）。
## 约束：只有从 GDScript 动态调用 apply()（含 seed_spin.call("apply")）时才会进入这里；
## 以 SpinBox 静态类型调用 apply() 会直接走引擎原生实现，面板无法拦截，这是 GDScript 原生方法静态绑定的固有限制。
class SeedSpinBox extends SpinBox:
	## 外部调用 apply() 时发出，携带调用前 LineEdit 里的原始文本；面板据此走与回车/失焦相同的安全提交流程，不再调用引擎原生解析。
	signal apply_requested(raw_text: String)

	@warning_ignore("native_method_override")
	func apply() -> void:
		# 只把提交前的原始文本交给面板：是否合法、能否解析、如何回填与提示全部由面板的安全校验流程决定，避免超长数字进入引擎解析。
		apply_requested.emit(get_line_edit().text)

## 当前展示根容器的引用；非空即表示界面已经搭建完成，用于防止节点移出再放回场景树时重复创建控件与重复连接信号。
var _root_box: VBoxContainer = null
## 标题标签（节点名 TitleLabel）。
var _title_label: Label = null
## 折叠/展开按钮（节点名 CollapseButton）。
var _collapse_button: Button = null
## 可折叠的主体容器（节点名 BodyVBox），折叠时整体隐藏。
var _body_box: VBoxContainer = null

## 种子输入框（节点名 SeedSpin），类型是内部类 SeedSpinBox（继承 SpinBox）。
var _seed_spin: SeedSpinBox = null
## SeedSpin 内部 LineEdit 的引用，用于读取原始文本、连接文字提交与编辑状态信号。
var _seed_line_edit: LineEdit = null
## “随机种子”按钮（节点名 RandomSeedButton）。
var _random_seed_button: Button = null
## 种子状态提示标签（节点名 SeedStatusLabel）。
var _seed_status_label: Label = null

## 最高高度输入框（节点名 MaxHeightSpin），单位米。
var _max_height_spin: SpinBox = null
## 最低高度输入框（节点名 MinHeightSpin），单位米。
var _min_height_spin: SpinBox = null
## 变化值间隔输入框（节点名 IntervalSpin），单位米。
var _interval_spin: SpinBox = null
## “应用高度”按钮（节点名 ApplyHeightButton）。
var _apply_height_button: Button = null
## 高度状态提示标签（节点名 HeightStatusLabel），支持多行与自动换行。
var _height_status_label: Label = null

## 日照强度滑杆（节点名 SunStrengthSlider），0..4 倍，步长 0.05。
var _sun_strength_slider: HSlider = null
## 日照高度滑杆（节点名 SunElevationSlider），0..85 度，步长 1 度。
var _sun_elevation_slider: HSlider = null
## 日照方向滑杆（节点名 SunAzimuthSlider），0..360 度，步长 1 度。
var _sun_azimuth_slider: HSlider = null
## 日照强度数值标签（节点名 SunStrengthValue），显示两位小数。
var _sun_strength_value: Label = null
## 日照高度数值标签（节点名 SunElevationValue），显示“度数 + °”。
var _sun_elevation_value: Label = null
## 日照方向数值标签（节点名 SunAzimuthValue），显示“度数 + °”。
var _sun_azimuth_value: Label = null

## 水面/湖泊状态标签（节点名 WaterStatusLabel），支持多行与自动换行。
var _water_status_label: Label = null

## 粗体中文字体（用于标题、分组标题与主按钮），与主题默认的常规字重字体配套。
var _font_bold: SystemFont = null

## 上一次被接受的合法种子（整数）：每次非法输入都恢复到这个值，并在提示文字里告知用户。
var _last_valid_seed: int = DEFAULT_SEED
## 当前是否处于折叠状态；默认展开，与展开宽度 336 像素配套。
var _collapsed: bool = false
## 是否正在由面板自己回填太阳滑杆：为真时滑杆的 value_changed 回调直接返回，保证 set_sun_values() 不发出 sun_changed。
var _syncing_sun: bool = false
## 是否正在由面板内部修改种子数值（回填、提交或恢复）：为真时种子 value_changed 回调直接返回，
## 保证 set_seed_value()、_commit_seed_text() 与恢复逻辑不会递归、不会重复发出 seed_changed。
var _syncing_seed: bool = false


func _ready() -> void:
	if _root_box != null:
		# 节点被移出场景树再放回时 _ready() 会再次执行：界面与信号已就绪，只需重新对齐一次折叠状态，避免重复创建控件。
		_apply_collapsed_state()
		return
	# 根面板必须吞掉鼠标事件：否则在面板空白处按住左键拖动会穿透到主场景的 _unhandled_input，让 3D 相机跟着旋转。
	mouse_filter = Control.MOUSE_FILTER_STOP
	# 面板由 PanelArea（全屏 MarginContainer）排版：靠右、靠上；宽度由 custom_minimum_size 固定，高度随内容紧凑收缩。
	size_flags_horizontal = Control.SIZE_SHRINK_END
	size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	theme = _build_theme()
	_build_ui()
	_connect_signals()
	# 默认展开：可见性、按钮文字与宽度一次性对齐；初始状态不算“变化”，因此不发出 collapsed_changed。
	_apply_collapsed_state()


# ===== 公开方法：回填、取值与状态更新（全部不触发数据变化信号） =====

## 回填种子（主场景生成随机种子或恢复默认值时调用）：越界值钳制到 [SEED_MIN, SEED_MAX]；
## 用内部屏蔽标志走正常 value 赋值（让 SpinBox 的箭头状态与重绘同步更新）并手动同步 LineEdit 文本与“上次有效种子”，
## 整个过程不发出 seed_changed，避免回填形成信号回环。
func set_seed_value(seed_value: int) -> void:
	var clamped_seed: int = clampi(seed_value, SEED_MIN, SEED_MAX)
	_last_valid_seed = clamped_seed
	_syncing_seed = true
	_seed_spin.value = float(clamped_seed)
	_syncing_seed = false
	_seed_line_edit.text = str(clamped_seed)

## 读取当前种子（整数）；由于 update_on_text_changed=false，用户正在编辑但尚未提交的文本不会改变这里的返回值，仍是上次有效值。
func get_seed_value() -> int:
	return int(round(_seed_spin.value))

## 更新种子状态提示（主场景在应用成功/失败时调用）；同时把文字颜色恢复为柔和状态色，避免上一次非法输入留下的警示色残留。
func set_seed_status(message: String) -> void:
	_seed_status_label.add_theme_color_override("font_color", COLOR_STATUS)
	_seed_status_label.text = message

## 回填三个高度输入框：高度钳制到 [-50, 50] 米并按 0.1 米取整，间隔钳制到 [1, 20] 米并取整；
## 全程使用 set_value_no_signal 并手动同步 LineEdit 文本，不发出任何信号（高度只在点击“应用高度”按钮时提交）。
func set_height_inputs(max_height: float, min_height: float, interval: int) -> void:
	var clamped_max: float = _clamp_height(max_height)
	var clamped_min: float = _clamp_height(min_height)
	var clamped_interval: int = clampi(interval, INTERVAL_MIN_M, INTERVAL_MAX_M)
	_max_height_spin.set_value_no_signal(clamped_max)
	_max_height_spin.get_line_edit().text = "%.1f" % clamped_max
	_min_height_spin.set_value_no_signal(clamped_min)
	_min_height_spin.get_line_edit().text = "%.1f" % clamped_min
	_interval_spin.set_value_no_signal(float(clamped_interval))
	_interval_spin.get_line_edit().text = str(clamped_interval)

## 读取三个高度输入：max_height/min_height 为四舍五入到 0.1 米的浮点数，interval 为整数米。
func get_height_inputs() -> Dictionary:
	return {
		"max_height": _round_to_decimals(_max_height_spin.value, 10.0),
		"min_height": _round_to_decimals(_min_height_spin.value, 10.0),
		"interval": int(round(_interval_spin.value)),
	}

## 更新高度状态提示（支持多行文本，Label 会自动换行）；面板只负责展示，不据此修改输入值。
func set_height_status(message: String) -> void:
	_height_status_label.text = message

## 更新水面/湖泊状态提示（支持多行文本，Label 会自动换行）；内容完全由主场景生成，面板不解析其含义。
func set_water_status(message: String) -> void:
	_water_status_label.text = message

## 回填三个太阳滑杆并刷新数值标签：越界值由滑杆自身钳制到范围内、并按步长取整，标签始终显示滑杆的实际值；
## 期间用 _syncing_sun 屏蔽回调，不发出 sun_changed，避免主场景应用光照后再次触发回调。
func set_sun_values(intensity: float, elevation_deg: float, azimuth_deg: float) -> void:
	_syncing_sun = true
	_sun_strength_slider.value = intensity
	_sun_elevation_slider.value = elevation_deg
	_sun_azimuth_slider.value = azimuth_deg
	_syncing_sun = false
	_refresh_sun_value_labels()

## 读取太阳参数：intensity 为四舍五入到 0.01 的倍率，elevation_deg/azimuth_deg 为取整后的角度（度）。
func get_sun_values() -> Dictionary:
	return {
		"intensity": _round_to_decimals(_sun_strength_slider.value, 100.0),
		"elevation_deg": roundf(_sun_elevation_slider.value),
		"azimuth_deg": roundf(_sun_azimuth_slider.value),
	}

## 切换折叠状态：只有状态真的变化时才刷新按钮文字、面板宽度与 BodyVBox 可见性，并发出 collapsed_changed；
## 重复设置为相同状态不会发信号，主场景可以放心地用当前状态回填。
func set_collapsed(collapsed: bool) -> void:
	if collapsed == _collapsed:
		return
	_collapsed = collapsed
	_apply_collapsed_state()
	collapsed_changed.emit(_collapsed)

## 返回当前是否处于折叠（收起）状态。
func is_collapsed() -> bool:
	return _collapsed

## 返回主场景相机取景需要为面板预留的右侧像素：当前面板宽度（展开 336 / 折叠 204）+ 屏幕右边距 20 + 与地形的安全间隙 16。
## 约束：面板宽度由 custom_minimum_size.x 固定，且所有子控件的最小宽度都小于该宽度，所以实际宽度恒等于宽度常量，无需等待一帧排版。
func get_reserved_right_px() -> float:
	return _current_panel_width() + PANEL_EDGE_MARGIN_PX + PANEL_RIGHT_GAP_PX


# ===== 信号连接与交互回调：按钮、滑杆与种子校验的全部入口 =====

## 统一连接信号：先断开 SpinBox 内置的文本提交/编辑结束连接，把种子的回车、失焦与 apply() 提交都交给面板的安全流程，
## 然后再连接面板自己的种子回调与按钮、滑杆信号。
## 为什么要断开原生连接：SpinBox 原生提交用 Expression 解析文本，超过 64 位的纯数字串会调用 to_int() 并打印引擎 ERROR，
## 且 “abc” 之类解析失败时没有任何信号可供面板补提示；由面板接管后才能真正做到“先安全预检、再解析或恢复”。
func _connect_signals() -> void:
	_detach_native_seed_submission()
	_collapse_button.pressed.connect(_on_collapse_button_pressed)
	_random_seed_button.pressed.connect(_on_random_seed_button_pressed)
	_apply_height_button.pressed.connect(_on_apply_height_button_pressed)
	_sun_strength_slider.value_changed.connect(_on_sun_slider_value_changed)
	_sun_elevation_slider.value_changed.connect(_on_sun_slider_value_changed)
	_sun_azimuth_slider.value_changed.connect(_on_sun_slider_value_changed)
	_seed_spin.value_changed.connect(_on_seed_spin_value_changed)
	_seed_spin.apply_requested.connect(_on_seed_apply_requested)
	_seed_line_edit.text_submitted.connect(_on_seed_text_submitted, CONNECT_DEFERRED)
	_seed_line_edit.editing_toggled.connect(_on_seed_editing_toggled)

## 断开 SpinBox 构造函数为内部 LineEdit 建立的 text_submitted 与 editing_toggled 延迟连接，把文本提交与编辑结束的处理权交给面板。
## 实现细节：遍历信号连接列表，只移除“回调对象等于 _seed_spin”的条目（即原生私有方法 SpinBox::_text_submitted 与
## SpinBox::_line_edit_editing_toggled）；LineEdit 的鼠标输入连接等其他原生连接保持不动。
func _detach_native_seed_submission() -> void:
	for signal_name in ["text_submitted", "editing_toggled"]:
		for connection in _seed_line_edit.get_signal_connection_list(signal_name):
			var bound_callable: Callable = connection["callable"]
			if bound_callable.get_object() == _seed_spin:
				_seed_line_edit.disconnect(signal_name, bound_callable)

## 折叠/展开按钮：把状态取反后交给 set_collapsed，由它负责刷新界面、宽度并发出 collapsed_changed。
func _on_collapse_button_pressed() -> void:
	set_collapsed(not _collapsed)

## “随机种子”按钮：只发出请求，不在面板里生成随机数（种子来源统一由主场景管理，便于复现和测试注入）。
func _on_random_seed_button_pressed() -> void:
	random_seed_requested.emit()

## “应用高度”按钮：读取三个输入框的当前值后发出请求；输入框本身的修改不会触发该信号，避免每敲一个数字就重建地形。
func _on_apply_height_button_pressed() -> void:
	var inputs: Dictionary = get_height_inputs()
	height_apply_requested.emit(float(inputs["max_height"]), float(inputs["min_height"]), int(inputs["interval"]))

## 任一太阳滑杆变化：先刷新三个数值标签，再统一从滑杆读取真实值发出 sun_changed；
## _syncing_sun 为真时说明是程序回填，直接跳过，既不发信号也不重复刷新（调用方会在回填结束后统一刷新）。
func _on_sun_slider_value_changed(_slider_value: float) -> void:
	if _syncing_sun:
		return
	_refresh_sun_value_labels()
	var sun_values: Dictionary = get_sun_values()
	sun_changed.emit(float(sun_values["intensity"]), float(sun_values["elevation_deg"]), float(sun_values["azimuth_deg"]))

## 种子数值变化回调：覆盖程序直接赋值（测试或外部代码写 SeedSpin.value）、上下箭头/滚轮/拖拽步进，
## 以及外部以 SpinBox 静态类型直接调用原生 apply() 后被引擎钳制的结果。
## 面板已经接管了回车、失焦与动态 apply() 的文本提交（见 _commit_seed_text），正常用户输入不再经过这里，因此只需区分两种情况：
## 1. LineEdit 当前文本是合法种子（合法旧值或已同步的新值）→ 接受事件数值：更新“上次有效种子”、立即同步文本并发出 seed_changed；
## 2. 文本非法（例如静态类型原生 apply() 把 “-5” 钳到 0、把越界或超长数字钳到上限后才触发本回调）→ 恢复上次有效值并显示中文提示，绝不发信号。
## 说明：这里只用安全的 _is_valid_seed_text() 判断文本，绝不调用 is_valid_int()/to_int()，避免未校验或超长文本触发引擎 ERROR。
func _on_seed_spin_value_changed(new_value: float) -> void:
	if _syncing_seed:
		return
	if not _is_valid_seed_text(_seed_line_edit.text):
		_restore_last_valid_seed_and_report()
		return
	_accept_seed_value(int(round(new_value)))

## LineEdit 发出 text_submitted（真实回车或手动 emit）时的延迟回调：SpinBox 的原生提交连接已在初始化时断开，
## 这里直接把原始文本交给统一的安全提交流程；用延迟连接是为了等 LineEdit 处理完本次按键（例如结束编辑）后再修改数值与文本。
func _on_seed_text_submitted(raw_text: String) -> void:
	_commit_seed_text(raw_text)

## 编辑状态切换回调：进入编辑时把文本刷新为当前值的规范形式；按 Esc 取消编辑时回填旧文本且不提示、不发信号；
## 其它情况（回车、失焦）在编辑结束时记下原始文本并延迟提交；回车还会同时触发 text_submitted，
## 两次提交是幂等的，第二次看到数值未变化只会规范文本，不会重复发出 seed_changed。
func _on_seed_editing_toggled(editing: bool) -> void:
	if editing:
		# 等价于原生 SpinBox 的“编辑开始刷新文本”：只在文本与当前值不一致时刷新；正常聚焦时文本已规范，不会影响 LineEdit 自身的获得焦点全选。
		var canonical_text: String = str(int(round(_seed_spin.value)))
		if _seed_line_edit.text != canonical_text:
			_seed_line_edit.text = canonical_text
		return
	if InputMap.has_action("ui_cancel") and Input.is_action_pressed("ui_cancel"):
		# 按 Esc 取消编辑：恢复当前有效值的文本，不改值、不发信号、不显示非法提示。
		_seed_line_edit.text = str(int(round(_seed_spin.value)))
		return
	var raw_text: String = _seed_line_edit.text
	_commit_seed_text.call_deferred(raw_text)

## 外部通过 GDScript 动态调用 SeedSpin.apply()（含 seed_spin.call("apply")）时的回调：
## 面板不再调用基类 apply()，而是用同一套安全提交流程校验原始文本，避免超长数字进入引擎 Expression/to_int 解析并打印 ERROR。
func _on_seed_apply_requested(raw_text: String) -> void:
	_commit_seed_text(raw_text)

## 种子文本的统一提交入口（回车、失焦、text_submitted 与动态 apply() 都汇聚到这里）：
## 1. 先由 _is_valid_seed_text() 做字符集/有效位长度/字典序预检；非法文本（空串、"-"、"-5"、"abc"、"12.5"、"+42"、
##    越界 "2147483648" 或任意超长数字）恢复上次有效值与文本并显示中文提示，绝不发出 seed_changed；
## 2. 合法文本由 _parse_valid_seed_text() 安全解析（允许前导零："000"→0、"042"→42），并把文本规范为解析后的十进制形式；
## 3. 数值确有变化时，用 _syncing_seed 屏蔽内部回调后走正常 value 赋值（同步 SpinBox 的箭头状态与重绘），再统一发出一次 seed_changed；
##    数值未变化（例如重复提交相同数值或仅重新格式化前导零）只规范文本，不发信号。
func _commit_seed_text(raw_text: String) -> void:
	var text: String = raw_text.strip_edges()
	if not _is_valid_seed_text(text):
		_restore_last_valid_seed_and_report()
		return
	var parsed_seed: int = _parse_valid_seed_text(text)
	var current_seed: int = int(round(_seed_spin.value))
	if parsed_seed == current_seed:
		_last_valid_seed = parsed_seed
		_seed_line_edit.text = str(parsed_seed)
		return
	_syncing_seed = true
	_seed_spin.value = float(parsed_seed)
	_syncing_seed = false
	_accept_seed_value(parsed_seed)

## 接受一个合法种子：更新“上次有效种子”、立即同步 LineEdit 文本并发出 seed_changed。
## 立即同步文本是因为程序赋值或箭头步进时 SpinBox 要到之后重绘才刷新文本，先刷新可避免紧接着调用 apply() 时又读到旧文本。
func _accept_seed_value(accepted_seed: int) -> void:
	_last_valid_seed = accepted_seed
	_seed_line_edit.text = str(accepted_seed)
	seed_changed.emit(accepted_seed)

## 把种子输入框恢复到“上次有效种子”并给出明确中文提示：用 _syncing_seed 屏蔽内部 value_changed，避免递归或重复发信号；
## 走正常赋值路径是为了让 SpinBox 的箭头可用状态与重绘一并更新；文本直接写回 str(上次有效值)，与数值保持严格一致。此函数绝不发出 seed_changed。
func _restore_last_valid_seed_and_report() -> void:
	_syncing_seed = true
	_seed_spin.value = float(_last_valid_seed)
	_syncing_seed = false
	_seed_line_edit.text = str(_last_valid_seed)
	_report_seed_input_error()

## 在种子状态标签上显示非法输入提示（包含合法范围与恢复后的值），并使用偏暖的警示色；主场景调用 set_seed_status() 时会恢复柔和色。
func _report_seed_input_error() -> void:
	_seed_status_label.add_theme_color_override("font_color", COLOR_STATUS_WARNING)
	_seed_status_label.text = "种子必须是 %d–%d 的整数，已恢复上次有效值 %d" % [SEED_MIN, SEED_MAX, _last_valid_seed]

## 判断种子文本是否合法：先 strip_edges()，必须非空且每个字符都是 ASCII 的 '0'..'9'（只接受半角纯十进制数字：
## 拒绝空串、"-"、"-5"、"abc"、"12.5"、"+42"、内部空白、全角数字等），允许任意前导零；
## 再去掉前导零得到有效位串：为空按 0 合法；有效位长度大于 SEED_MAX_DIGITS（10 位），或长度等于 10 且字典序大于 SEED_MAX_TEXT 时非法。
## 关键约束：Godot 4.8 的 String.is_valid_int() 对超过 64 位的纯数字串仍返回 true，随后调用 to_int() 会打印引擎 ERROR
##（“Cannot represent ... as a 64-bit signed integer”）；因此这里完全不使用 is_valid_int()/to_int()，
## 只做字符集、有效位长度与字典序预检，任何未通过预检的文本都不会进入整数解析。
func _is_valid_seed_text(raw_text: String) -> bool:
	var text: String = raw_text.strip_edges()
	if text.is_empty():
		return false
	for index in text.length():
		var code_point: int = text.unicode_at(index)
		# 48 与 57 分别是 ASCII 字符 '0' 与 '9' 的码点：只放行半角数字，负号、加号、小数点、空白、字母与全角数字一律拒绝。
		if code_point < 48 or code_point > 57:
			return false
	var digits: String = text.lstrip("0")
	if digits.is_empty():
		return true
	if digits.length() > SEED_MAX_DIGITS:
		return false
	if digits.length() == SEED_MAX_DIGITS and digits > SEED_MAX_TEXT:
		return false
	return true

## 安全解析种子文本：仅当 _is_valid_seed_text() 通过后，才对去掉前导零的有效位串调用 to_int()（此时位数不超过 10 位且不超过 2147483647，
## 必然落在 64 位整数内，不会打印引擎 ERROR）；全零文本（"0"、"000"）去掉前导零后为空，直接返回 0；前导零不影响数值（"042" → 42）。
## 兜底：若调用方误传未通过预检的文本，本函数直接返回 0 而不调用 to_int()，保证超长文本永远不会进入整数解析。
func _parse_valid_seed_text(raw_text: String) -> int:
	if not _is_valid_seed_text(raw_text):
		return 0
	var digits: String = raw_text.strip_edges().lstrip("0")
	if digits.is_empty():
		return 0
	return digits.to_int()


# ===== 状态与数值同步辅助：折叠宽度、标签刷新与数值取整 =====

## 当前状态对应的面板宽度（像素）：展开 336、折叠 204；取景预留与实际宽度共用这一函数，保证两者永远同源。
func _current_panel_width() -> float:
	return COLLAPSED_WIDTH_PX if _collapsed else EXPANDED_WIDTH_PX

## 把折叠状态同步到界面：隐藏/显示主体、切换按钮文字、更新最小宽度并立即对齐当前宽度；
## 这里不发出 collapsed_changed（初始化和 setter 自行决定是否发信号）。
func _apply_collapsed_state() -> void:
	var target_width: float = _current_panel_width()
	_body_box.visible = not _collapsed
	_collapse_button.text = "展开" if _collapsed else "收起"
	custom_minimum_size.x = target_width
	# 面板若被直接挂在 Window 下（没有父容器排版），不会自动收缩到目标宽度，这里主动对齐一次；
	# 放在 MarginContainer 中时，父容器随后也会按最小宽度与 SIZE_SHRINK_END 标志排出同样的宽度。
	size.x = target_width
	# 直接挂在 Window 下时（独立运行或自动化测试），没有父容器替面板收缩高度；延迟一帧把尺寸重置为内容最小尺寸，
	# 避免自动换行标签在宽度尚未确定时把高度撑大后无法回缩。主场景的 PanelArea 是 MarginContainer，不会走到这里。
	if get_parent() is Window:
		_fit_size_to_content.call_deferred()

## 仅在面板直接挂在 Window 下时使用：把尺寸重置为当前内容的最小尺寸，使高度紧贴内容、宽度保持 custom_minimum_size 设定值。
func _fit_size_to_content() -> void:
	if is_inside_tree() and get_parent() is Window:
		reset_size()

## 根据滑杆当前值刷新三个数值标签：强度保留两位小数（如 1.50），仰角与方位角取整并加度数符号（如 40°、312°）；
## 每次滑杆变化都先调用它再发信号，保证主场景在回调里读到的标签与数值始终一致。
func _refresh_sun_value_labels() -> void:
	_sun_strength_value.text = "%.2f" % _sun_strength_slider.value
	_sun_elevation_value.text = "%d°" % int(round(_sun_elevation_slider.value))
	_sun_azimuth_value.text = "%d°" % int(round(_sun_azimuth_slider.value))

## 把高度钳制到 [-50, 50] 米并按 0.1 米取整：用于 set_height_inputs() 回填，避免 0.1 的浮点尾差进入显示文本与返回值。
func _clamp_height(height_m: float) -> float:
	return _round_to_decimals(clampf(height_m, -HEIGHT_LIMIT_M, HEIGHT_LIMIT_M), 10.0)

## 把浮点值四舍五入到指定小数位：scale 为 10 表示保留 1 位小数、100 表示 2 位；用于消除 Range 步进累计的浮点尾差。
func _round_to_decimals(value: float, scale: float) -> float:
	return roundf(value * scale) / scale


# ===== 主题与样式构建：中文字体、深色控件样式与面板底板 =====

## 创建中文字体：优先 Windows 自带的微软雅黑，其次 Noto/苹方，最后退回系统无衬线字体；weight 为字重（400 常规、700 粗体）。
func _create_system_font(weight: int) -> SystemFont:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "Noto Sans CJK SC", "PingFang SC", "sans-serif"])
	font.font_weight = weight
	font.allow_system_fallback = true
	return font

## 构建整套深色主题：字体、按钮、输入框、滑杆与 SpinBox 箭头的样式都挂在根面板的 Theme 上，子控件自动继承，避免逐个控件重复覆盖。
## 说明：SpinBox 内部 LineEdit 的 LineEdit 主题样式实测可作用于该内部输入框，因此数字与光标样式会跟随这里的设置。
func _build_theme() -> Theme:
	var panel_theme := Theme.new()
	var font_regular: SystemFont = _create_system_font(400)
	_font_bold = _create_system_font(700)
	panel_theme.default_font = font_regular
	panel_theme.default_font_size = FONT_SIZE_FIELD

	# 按钮：带 1 像素蓝灰描边的圆角深色块，悬停变亮、按下变暗，反馈清晰。
	panel_theme.set_stylebox("normal", "Button", _make_box(COLOR_BUTTON_BG, 7, COLOR_BUTTON_BORDER, 1, 12.0, 6.0))
	panel_theme.set_stylebox("hover", "Button", _make_box(COLOR_BUTTON_BG_HOVER, 7, COLOR_ACCENT, 1, 12.0, 6.0))
	panel_theme.set_stylebox("pressed", "Button", _make_box(COLOR_BUTTON_BG_PRESSED, 7, COLOR_BUTTON_BORDER, 1, 12.0, 6.0))
	panel_theme.set_stylebox("disabled", "Button", _make_box(Color(0.12, 0.15, 0.19, 0.55), 7, COLOR_BUTTON_BORDER, 1, 12.0, 6.0))
	panel_theme.set_stylebox("focus", "Button", _make_focus_box(7))
	panel_theme.set_font_size("font_size", "Button", FONT_SIZE_CONTROL)
	panel_theme.set_color("font_color", "Button", COLOR_TITLE)
	panel_theme.set_color("font_hover_color", "Button", Color(1.0, 1.0, 1.0, 1.0))
	panel_theme.set_color("font_pressed_color", "Button", COLOR_TITLE)
	panel_theme.set_color("font_focus_color", "Button", COLOR_TITLE)
	panel_theme.set_color("font_disabled_color", "Button", Color(0.55, 0.61, 0.68, 0.60))

	# 输入框（同时作用于 SpinBox 内部 LineEdit）：右侧多留 28 像素给上下箭头，避免数字与箭头重叠。
	var line_normal := _make_box(COLOR_CONTROL_BG, 6, COLOR_CONTROL_BORDER, 1, 10.0, 5.0)
	line_normal.content_margin_right = 28.0
	var line_focus := _make_box(Color(0.045, 0.07, 0.10, 0.96), 6, COLOR_ACCENT, 1, 10.0, 5.0)
	line_focus.content_margin_right = 28.0
	var line_read_only := _make_box(Color(0.05, 0.065, 0.085, 0.80), 6, COLOR_CONTROL_BORDER, 1, 10.0, 5.0)
	line_read_only.content_margin_right = 28.0
	panel_theme.set_stylebox("normal", "LineEdit", line_normal)
	panel_theme.set_stylebox("focus", "LineEdit", line_focus)
	panel_theme.set_stylebox("read_only", "LineEdit", line_read_only)
	panel_theme.set_font_size("font_size", "LineEdit", FONT_SIZE_CONTROL)
	panel_theme.set_color("font_color", "LineEdit", COLOR_VALUE)
	panel_theme.set_color("font_selected_color", "LineEdit", Color(1.0, 1.0, 1.0, 1.0))
	panel_theme.set_color("caret_color", "LineEdit", COLOR_ACCENT)
	panel_theme.set_color("selection_color", "LineEdit", Color(0.25, 0.48, 0.72, 0.75))
	panel_theme.set_color("font_uneditable_color", "LineEdit", Color(0.60, 0.65, 0.70, 0.80))
	panel_theme.set_constant("caret_width", "LineEdit", 2)

	# SpinBox 的上下箭头：保持透明底，只调整图标颜色与点击区宽度（18 像素），让箭头在深色底上清晰可见、容易点中。
	panel_theme.set_constant("buttons_width", "SpinBox", 18)
	panel_theme.set_constant("field_and_buttons_separation", "SpinBox", 2)
	panel_theme.set_constant("buttons_vertical_separation", "SpinBox", 2)
	panel_theme.set_color("up_icon_modulate", "SpinBox", Color(0.78, 0.85, 0.93, 0.95))
	panel_theme.set_color("down_icon_modulate", "SpinBox", Color(0.78, 0.85, 0.93, 0.95))
	panel_theme.set_color("up_hover_icon_modulate", "SpinBox", Color(1.0, 1.0, 1.0, 1.0))
	panel_theme.set_color("down_hover_icon_modulate", "SpinBox", Color(1.0, 1.0, 1.0, 1.0))
	panel_theme.set_color("up_pressed_icon_modulate", "SpinBox", COLOR_ACCENT)
	panel_theme.set_color("down_pressed_icon_modulate", "SpinBox", COLOR_ACCENT)
	panel_theme.set_color("up_disabled_icon_modulate", "SpinBox", Color(0.50, 0.56, 0.64, 0.45))
	panel_theme.set_color("down_disabled_icon_modulate", "SpinBox", Color(0.50, 0.56, 0.64, 0.45))

	# 滑杆：4 像素高圆角轨道 + 蓝色已完成区，抓取圆点沿用引擎默认的 16 像素图标（不引入外部贴图）。
	panel_theme.set_stylebox("slider", "HSlider", _make_box(COLOR_TRACK, 2, COLOR_TRACK, 0, 0.0, 2.0))
	panel_theme.set_stylebox("grabber_area", "HSlider", _make_box(COLOR_TRACK_FILL, 2, COLOR_TRACK_FILL, 0, 0.0, 2.0))
	panel_theme.set_stylebox("grabber_area_highlight", "HSlider", _make_box(COLOR_TRACK_FILL_HIGHLIGHT, 2, COLOR_TRACK_FILL_HIGHLIGHT, 0, 0.0, 2.0))
	return panel_theme

## 面板底板样式：深色半透明、12 像素圆角、1 像素细描边并带一层很淡的外阴影，增强与地形画面的层次感；
## 内边距左右 16、上下 14 像素（与 EXPANDED_WIDTH_PX 的定义配套：336 - 2×16 = 304 像素内容区）。
func _make_panel_style() -> StyleBoxFlat:
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = COLOR_PANEL_BG
	panel_style.set_corner_radius_all(12)
	panel_style.set_border_width_all(1)
	panel_style.border_color = COLOR_PANEL_BORDER
	panel_style.content_margin_left = PANEL_PADDING_X_PX
	panel_style.content_margin_right = PANEL_PADDING_X_PX
	panel_style.content_margin_top = PANEL_PADDING_Y_PX
	panel_style.content_margin_bottom = PANEL_PADDING_Y_PX
	panel_style.shadow_color = Color(0.0, 0.0, 0.0, 0.28)
	panel_style.shadow_size = 10
	panel_style.shadow_offset = Vector2(0.0, 3.0)
	return panel_style

## 生成圆角矩形样式：radius 为圆角半径（像素），border_width 为描边宽度（像素），margin_h/margin_v 为四边内容留白（像素）。
func _make_box(bg: Color, radius: int, border_color: Color, border_width: int, margin_h: float, margin_v: float) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_corner_radius_all(radius)
	box.set_border_width_all(border_width)
	box.border_color = border_color
	box.content_margin_left = margin_h
	box.content_margin_right = margin_h
	box.content_margin_top = margin_v
	box.content_margin_bottom = margin_v
	return box

## 创建焦点描边样式：只画 2 像素高亮边框、不填充背景，叠在控件普通态之上提示键盘焦点，不改变控件尺寸与内容留白。
func _make_focus_box(radius: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	box.draw_center = false
	box.set_corner_radius_all(radius)
	box.set_border_width_all(2)
	box.border_color = COLOR_FOCUS_BORDER
	return box


# ===== 界面构建：标题行 → 种子 → 地形高度 → 日照 → 水面 =====

## 程序化搭建全部控件：根 VBox 包含标题行与 BodyVBox，主体按“种子 / 地形高度 / 日照 / 水面状态”分组并用 1 像素细线分隔。
## 所有纯装饰容器与只读标签都设为鼠标穿透（IGNORE），确保空白处点击落到根面板（STOP）从而阻止相机拖动。
func _build_ui() -> void:
	add_theme_stylebox_override("panel", _make_panel_style())

	_root_box = VBoxContainer.new()
	_root_box.name = "RootVBox"
	_root_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root_box.add_theme_constant_override("separation", 10)
	add_child(_root_box)
	_root_box.add_child(_build_title_row())

	_body_box = VBoxContainer.new()
	_body_box.name = "BodyVBox"
	_body_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body_box.add_theme_constant_override("separation", 8)
	_root_box.add_child(_body_box)

	_body_box.add_child(_build_seed_section())
	_body_box.add_child(_make_separator("SeedHeightSeparator"))
	_body_box.add_child(_build_height_section())
	_body_box.add_child(_make_separator("HeightSunSeparator"))
	_body_box.add_child(_build_sun_section())
	_body_box.add_child(_make_separator("SunWaterSeparator"))
	_body_box.add_child(_build_water_section())

## 标题行：左边是加粗标题（可伸展，保证折叠宽度下也不被裁切），右边是折叠/展开按钮，中间由弹簧式留白隔开。
func _build_title_row() -> HBoxContainer:
	var title_row := _make_hbox("TitleRow", 8)

	_title_label = _make_label("TitleLabel", "地形控制台", FONT_SIZE_TITLE, COLOR_TITLE)
	_title_label.add_theme_font_override("font", _font_bold)
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_row.add_child(_title_label)

	_collapse_button = Button.new()
	_collapse_button.name = "CollapseButton"
	_collapse_button.text = "收起"
	_collapse_button.custom_minimum_size = Vector2(COLLAPSE_BUTTON_WIDTH_PX, COLLAPSE_BUTTON_HEIGHT_PX)
	_collapse_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_collapse_button.add_theme_font_size_override("font_size", 12)
	# 折叠按钮比普通按钮更矮更窄（内边距 10/4），这样 204 像素的折叠宽度下标题与按钮仍能并排放进 172 像素内容区。
	_collapse_button.add_theme_stylebox_override("normal", _make_box(Color(0.13, 0.18, 0.25, 0.85), 6, COLOR_BUTTON_BORDER, 1, 10.0, 4.0))
	_collapse_button.add_theme_stylebox_override("hover", _make_box(COLOR_BUTTON_BG_HOVER, 6, COLOR_ACCENT, 1, 10.0, 4.0))
	_collapse_button.add_theme_stylebox_override("pressed", _make_box(COLOR_BUTTON_BG_PRESSED, 6, COLOR_BUTTON_BORDER, 1, 10.0, 4.0))
	_collapse_button.add_theme_stylebox_override("focus", _make_focus_box(6))
	title_row.add_child(_collapse_button)
	return title_row

## 种子分组：一行“种子”字段名 + 可伸展的 SeedSpin + “随机种子”按钮，下方是状态提示标签（支持自动换行）。
func _build_seed_section() -> VBoxContainer:
	var section := _make_vbox("SeedSection", 5)

	var seed_row := _make_hbox("SeedRow", 8)
	section.add_child(seed_row)
	var seed_label := _make_label("SeedLabel", "种子", FONT_SIZE_FIELD, COLOR_FIELD)
	seed_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	seed_row.add_child(seed_label)

	_seed_spin = SeedSpinBox.new()
	_seed_spin.name = "SeedSpin"
	# 种子范围与步长：整数、取整显示、不允许越界；update_on_text_changed=false 保证输入过程中不会每个字符都发一次种子变化。
	_seed_spin.min_value = float(SEED_MIN)
	_seed_spin.max_value = float(SEED_MAX)
	_seed_spin.step = 1.0
	_seed_spin.rounded = true
	_seed_spin.allow_greater = false
	_seed_spin.allow_lesser = false
	_seed_spin.update_on_text_changed = false
	_seed_spin.select_all_on_focus = true
	_seed_spin.custom_minimum_size = Vector2(120.0, CONTROL_HEIGHT_PX)
	_seed_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_spin.size_flags_stretch_ratio = 1.4
	_seed_spin.value = float(DEFAULT_SEED)
	seed_row.add_child(_seed_spin)
	_seed_line_edit = _seed_spin.get_line_edit()
	# 初始化显示文本：此时尚未连接任何信号，不会触发种子回调。
	_seed_line_edit.text = str(DEFAULT_SEED)

	_random_seed_button = Button.new()
	_random_seed_button.name = "RandomSeedButton"
	_random_seed_button.text = "随机种子"
	_random_seed_button.custom_minimum_size = Vector2(0.0, CONTROL_HEIGHT_PX)
	_random_seed_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_random_seed_button.size_flags_stretch_ratio = 1.0
	_random_seed_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	seed_row.add_child(_random_seed_button)

	_seed_status_label = _make_status_label("SeedStatusLabel", "输入整数种子后按回车生效")
	section.add_child(_seed_status_label)
	return section

## 地形高度分组：标题行（分组名 + 常驻小字说明）→ 三行输入 → 主按钮“应用高度”→ 状态提示标签。
## “修改后点击‘应用高度’重建地形”的说明单独放在 HeightHintLabel 里，不会被主场景写入 HeightStatusLabel 的状态消息覆盖。
func _build_height_section() -> VBoxContainer:
	var section := _make_vbox("HeightSection", 6)

	var header_row := _make_hbox("HeightHeaderRow", 8)
	section.add_child(header_row)
	var header_label := _make_label("HeightHeader", "地形高度", FONT_SIZE_SECTION, COLOR_SECTION)
	header_label.add_theme_font_override("font", _font_bold)
	header_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header_row.add_child(header_label)
	var hint_label := _make_label("HeightHintLabel", "修改后点击“应用高度”重建地形", FONT_SIZE_HINT, COLOR_HINT)
	hint_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hint_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header_row.add_child(hint_label)

	_max_height_spin = _make_height_spin("MaxHeightSpin", DEFAULT_MAX_HEIGHT_M)
	section.add_child(_make_spin_row("MaxHeightRow", "MaxHeightLabel", "最高高度（米）", _max_height_spin))
	_min_height_spin = _make_height_spin("MinHeightSpin", DEFAULT_MIN_HEIGHT_M)
	section.add_child(_make_spin_row("MinHeightRow", "MinHeightLabel", "最低高度（米）", _min_height_spin))
	_interval_spin = _make_interval_spin("IntervalSpin", DEFAULT_INTERVAL_M)
	section.add_child(_make_spin_row("IntervalRow", "IntervalLabel", "变化值间隔（米）", _interval_spin))

	_apply_height_button = Button.new()
	_apply_height_button.name = "ApplyHeightButton"
	_apply_height_button.text = "应用高度"
	_apply_height_button.custom_minimum_size = Vector2(0.0, CONTROL_HEIGHT_PX)
	_apply_height_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_height_button.add_theme_font_override("font", _font_bold)
	_apply_height_button.add_theme_font_size_override("font_size", FONT_SIZE_CONTROL)
	_apply_height_button.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 1.0))
	_apply_height_button.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 1.0, 1.0))
	_apply_height_button.add_theme_color_override("font_pressed_color", Color(1.0, 1.0, 1.0, 1.0))
	_apply_height_button.add_theme_color_override("font_focus_color", Color(1.0, 1.0, 1.0, 1.0))
	# 主操作使用蓝色底与更亮的描边，在深色面板里一眼可辨；上下内边距 5 像素使按钮高度稳定在 32 像素。
	_apply_height_button.add_theme_stylebox_override("normal", _make_box(COLOR_PRIMARY_BG, 7, COLOR_PRIMARY_BORDER, 1, 12.0, 5.0))
	_apply_height_button.add_theme_stylebox_override("hover", _make_box(COLOR_PRIMARY_BG_HOVER, 7, COLOR_FOCUS_BORDER, 1, 12.0, 5.0))
	_apply_height_button.add_theme_stylebox_override("pressed", _make_box(COLOR_PRIMARY_BG_PRESSED, 7, COLOR_PRIMARY_BORDER, 1, 12.0, 5.0))
	_apply_height_button.add_theme_stylebox_override("focus", _make_focus_box(7))
	section.add_child(_apply_height_button)

	_height_status_label = _make_status_label("HeightStatusLabel", "修改后点击‘应用高度’生效")
	section.add_child(_height_status_label)
	return section

## 日照分组：标题 + 三行“字段名 + 滑杆 + 数值标签”。初始值在连接信号之前写入，因此不会误发 sun_changed。
func _build_sun_section() -> VBoxContainer:
	var section := _make_vbox("SunSection", 5)
	var header_label := _make_label("SunHeader", "日照", FONT_SIZE_SECTION, COLOR_SECTION)
	header_label.add_theme_font_override("font", _font_bold)
	section.add_child(header_label)

	_sun_strength_slider = _make_sun_slider("SunStrengthSlider", SUN_INTENSITY_MIN, SUN_INTENSITY_MAX, SUN_INTENSITY_STEP, DEFAULT_SUN_INTENSITY)
	_sun_strength_value = _make_value_label("SunStrengthValue")
	section.add_child(_make_slider_row("SunStrengthRow", "SunStrengthLabel", "日照强度", _sun_strength_slider, _sun_strength_value))

	_sun_elevation_slider = _make_sun_slider("SunElevationSlider", SUN_ELEVATION_MIN_DEG, SUN_ELEVATION_MAX_DEG, SUN_ELEVATION_STEP_DEG, DEFAULT_SUN_ELEVATION_DEG)
	_sun_elevation_value = _make_value_label("SunElevationValue")
	section.add_child(_make_slider_row("SunElevationRow", "SunElevationLabel", "日照高度", _sun_elevation_slider, _sun_elevation_value))

	_sun_azimuth_slider = _make_sun_slider("SunAzimuthSlider", SUN_AZIMUTH_MIN_DEG, SUN_AZIMUTH_MAX_DEG, SUN_AZIMUTH_STEP_DEG, DEFAULT_SUN_AZIMUTH_DEG)
	_sun_azimuth_value = _make_value_label("SunAzimuthValue")
	section.add_child(_make_slider_row("SunAzimuthRow", "SunAzimuthLabel", "日照方向", _sun_azimuth_slider, _sun_azimuth_value))

	_refresh_sun_value_labels()
	return section

## 水面状态分组：左侧 2 像素强调色条 + 可自动换行的 WaterStatusLabel；不设分组标题，状态文字本身已以“湖泊：”开头。
func _build_water_section() -> HBoxContainer:
	var row := _make_hbox("WaterSection", 8)
	var accent_bar := ColorRect.new()
	accent_bar.name = "WaterAccentBar"
	accent_bar.color = COLOR_ACCENT
	accent_bar.custom_minimum_size = Vector2(2.0, 14.0)
	accent_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(accent_bar)
	_water_status_label = _make_status_label("WaterStatusLabel", "湖泊：—")
	row.add_child(_water_status_label)
	return row


# ===== 子控件工厂：统一创建标签、输入框、滑杆、容器与分隔线 =====

## 创建只读文字标签：统一设为鼠标穿透，字号与颜色按层级传入，字体沿用主题里的中文字体（粗体由调用方另行覆盖）。
func _make_label(label_name: String, label_text: String, font_size: int, font_color: Color) -> Label:
	var label := Label.new()
	label.name = label_name
	label.text = label_text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", font_color)
	return label

## 创建状态/说明标签：12 号柔和字色、自动换行并保留消息里的换行符，宽度撑满所在列，多行时面板高度自然增长。
func _make_status_label(label_name: String, label_text: String) -> Label:
	var label := _make_label(label_name, label_text, FONT_SIZE_STATUS, COLOR_STATUS)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

## 创建滑杆数值标签：固定最小宽度 48 像素并右对齐，数值位数变化（如 4.00 与 312°）时不会把滑杆挤宽或挤窄。
func _make_value_label(label_name: String) -> Label:
	var label := _make_label(label_name, "", FONT_SIZE_VALUE, COLOR_VALUE)
	label.custom_minimum_size.x = SLIDER_VALUE_WIDTH_PX
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return label

## 创建高度输入框：-50..50 米、步长 0.1 米（显示 1 位小数），关闭超范围输入并固定宽高，保证三行输入框右边缘对齐。
func _make_height_spin(spin_name: String, initial_value: float) -> SpinBox:
	var spin := SpinBox.new()
	spin.name = spin_name
	spin.min_value = -HEIGHT_LIMIT_M
	spin.max_value = HEIGHT_LIMIT_M
	spin.step = HEIGHT_STEP_M
	spin.allow_greater = false
	spin.allow_lesser = false
	spin.update_on_text_changed = false
	spin.select_all_on_focus = true
	spin.custom_minimum_size = Vector2(SPIN_WIDTH_PX, CONTROL_HEIGHT_PX)
	spin.size_flags_horizontal = Control.SIZE_SHRINK_END
	spin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	spin.value = initial_value
	return spin

## 创建变化值间隔输入框：1..20 米、步长 1 米并取整，尺寸与高度输入框保持一致，右边缘自然对齐。
func _make_interval_spin(spin_name: String, initial_value: int) -> SpinBox:
	var spin := SpinBox.new()
	spin.name = spin_name
	spin.min_value = float(INTERVAL_MIN_M)
	spin.max_value = float(INTERVAL_MAX_M)
	spin.step = INTERVAL_STEP_M
	spin.rounded = true
	spin.allow_greater = false
	spin.allow_lesser = false
	spin.update_on_text_changed = false
	spin.select_all_on_focus = true
	spin.custom_minimum_size = Vector2(SPIN_WIDTH_PX, CONTROL_HEIGHT_PX)
	spin.size_flags_horizontal = Control.SIZE_SHRINK_END
	spin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	spin.value = float(initial_value)
	return spin

## 创建一行“字段名 + 输入框”：字段名占满左侧、输入框固定宽度靠右，三行高度输入因而右边缘严格对齐。
func _make_spin_row(row_name: String, label_name: String, label_text: String, spin: SpinBox) -> HBoxContainer:
	var row := _make_hbox(row_name, 8)
	var field_label := _make_label(label_name, label_text, FONT_SIZE_FIELD, COLOR_FIELD)
	field_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(field_label)
	row.add_child(spin)
	return row

## 创建太阳滑杆：给定范围、步长与初始值（强度为倍率、角度为度）；关闭滚轮调值以免光标经过面板时滚动误改参数，水平方向撑满整行。
func _make_sun_slider(slider_name: String, min_value: float, max_value: float, step_value: float, initial_value: float) -> HSlider:
	var slider := HSlider.new()
	slider.name = slider_name
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step_value
	slider.value = initial_value
	slider.allow_greater = false
	slider.allow_lesser = false
	slider.scrollable = false
	slider.custom_minimum_size = Vector2(80.0, 0.0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_FILL
	return slider

## 创建一行“字段名 + 滑杆 + 数值标签”：字段名定宽 56、数值标签定宽 48 并右对齐，滑杆吃掉剩余约 184 像素宽度，三行排版整齐。
func _make_slider_row(row_name: String, label_name: String, label_text: String, slider: HSlider, value_label: Label) -> HBoxContainer:
	var row := _make_hbox(row_name, 8)
	row.custom_minimum_size.y = SLIDER_ROW_HEIGHT_PX
	var field_label := _make_label(label_name, label_text, FONT_SIZE_FIELD, COLOR_FIELD)
	field_label.custom_minimum_size.x = SLIDER_FIELD_WIDTH_PX
	field_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(field_label)
	row.add_child(slider)
	value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(value_label)
	return row

## 创建纯装饰用横向容器：鼠标穿透，空白处点击会落到根面板（STOP），从而阻止在主场景里误拖相机。
func _make_hbox(box_name: String, separation: int) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.name = box_name
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", separation)
	return box

## 创建纯装饰用纵向容器：同样鼠标穿透，只负责子控件排版与间距。
func _make_vbox(box_name: String, separation: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = box_name
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", separation)
	return box

## 创建 1 像素分隔线：用 StyleBoxLine 画出柔和蓝灰细线并关闭自带上下留白（分组间距交给外层 VBox 控制），高度仅 1 像素以保持紧凑。
func _make_separator(separator_name: String) -> HSeparator:
	var separator := HSeparator.new()
	separator.name = separator_name
	separator.mouse_filter = Control.MOUSE_FILTER_IGNORE
	separator.custom_minimum_size = Vector2(0.0, 1.0)
	separator.add_theme_constant_override("separation", 0)
	var line := StyleBoxLine.new()
	line.color = COLOR_SEPARATOR
	line.thickness = 1
	separator.add_theme_stylebox_override("separator", line)
	return separator
