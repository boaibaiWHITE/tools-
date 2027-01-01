extends Node3D
## 柏林噪声地形生成器 v2：挂在主场景的 Terrain 节点上，在运行时生成整块地形白模、切面底座和洼地水体。
## 高度只来自 FastNoiseLite 的 TYPE_PERLIN 分形叠加，经线性归一化后再量化到“锚定 1 的等差格点”：
## 格点 = 1 + k × 间隔（k 为整数），间隔 1 覆盖全部整数，间隔 2 得到 …, -3, -1, 1, 3, …，正负共用同一锚点。
## 默认 128×128 个顶点、127×127 个四边形单元格（32,258 个三角形），边长 64 米。
## 水体口径：以 128×128 顶点高度为图，高度 < 0 的顶点低于 0 米水位，上下左右 4 邻域连通的负高度顶点构成一个洼地，
## 每个洼地生成一个顶面在 y = 0 的透明青色长方体，底面低于该洼地最低顶点；水体不模拟波浪或折射。
## 全部网格、材质、切面、底座与水体都在运行时创建，不依赖编辑器手工步骤、外部模型或导入贴图。

@export_group("网格与尺寸")
## 每边的顶点数：默认 128，即 128×128 = 16,384 个顶点；单元格数 = (顶点数 - 1)² = 16,129。
@export_range(2, 512, 1) var grid_vertices_per_side: int = 128
## 地形在 XZ 平面上的边长（米）。默认 64 米，顶点间距 = 64 / 127 ≈ 0.5039 米，足以清晰呈现 3 层倍频形成的台阶与平台。
@export_range(4.0, 400.0, 0.5) var terrain_size_m: float = 64.0

@export_group("高度格点")
## 允许范围上限（米）：最终顶点高度不会超过它；若上限不在格点上，向内取最近合法格点。默认 11 米。
@export_range(-50.0, 50.0, 0.1) var max_height_m: float = 11.0
## 允许范围下限（米）：最终顶点高度不会低于它；若下限不在格点上，向内取最近合法格点。默认 -4 米，负高度地区会形成洼地与湖泊。
@export_range(-50.0, 50.0, 0.1) var min_height_m: float = -4.0
## 变化值间隔（米，整数 1~20）：格点 = 1 + k × 间隔，锚定在 1；1 得到连续整数，2 得到奇数序列，负数同理（…, -3, -1, 1, 3, …）。
@export_range(1, 20, 1) var height_interval: int = 1

@export_group("柏林噪声")
## FastNoiseLite 的随机种子：同种子 + 同参数 + 同网格密度逐顶点可复现；默认种子 20261227 在默认高度格点下会产生负高度洼地与湖泊。
@export var noise_seed: int = 20261227
## 基础频率（单位：1/米）：采样坐标直接用米，0.026 对应约 38.5 米的主波长，沿 64 米边长约铺 1.7 个主周期，形成尺度更大的山体与更整洁的台阶。
@export_range(0.001, 0.5, 0.001) var noise_frequency: float = 0.026
## FBm 分形的倍频层数：1 米高度量化会把过细的倍频变成碎台阶，默认 3 层兼顾大尺度起伏、规整平台与 0.5039 米的顶点间距。
@export_range(1, 10, 1) var fractal_octaves: int = 3
## 每层振幅的衰减系数：0.5 表示每升一层振幅减半，是标准 FBm 地形的常用取值。
@export_range(0.1, 0.95, 0.01) var fractal_gain: float = 0.5
## 每层频率的放大系数：2.0 表示每升一层波长减半、细节尺度更小。
@export_range(1.1, 4.0, 0.05) var fractal_lacunarity: float = 2.0

@export_group("白模外观")
## 地表颜色：略偏暖的浅白，给受光面与背光面都留出层次；改成纯白容易在直射光下丢失体积感。
@export var surface_color: Color = Color(0.92, 0.905, 0.875, 1.0)
## 次网格线颜色：半透明的深石板灰，保证在亮面和暗面都看得见，又不会盖过地形的明暗关系。
@export var minor_line_color: Color = Color(0.16, 0.2, 0.26, 0.42)
## 主网格线颜色：完全不透明的深墨色，每 8 格出现一次，形成比次线更利落的结构节奏。
@export var major_line_color: Color = Color(0.07, 0.09, 0.13, 1.0)
## 网格线相对地表的垂直抬升量（米）：只用于避免线与三角面深度相同而闪烁，默认 6 厘米在 64 米尺度下肉眼几乎不可见。
@export_range(0.0, 0.3, 0.005) var wire_lift_m: float = 0.06
## 主网格线的间隔（单元格数）：默认每 8 格一条并在最外圈补齐，方便目测 127 格的细分密度。
@export_range(2, 32, 1) var major_grid_step: int = 8

@export_group("切面与底座")
## 是否显示切面侧壁与底座：打开时地形像一块完整的实体白模；底座顶面取 min(0, 实际最低高度)，不会盖住负高度洼地。
@export var show_plinth: bool = true
## 底座在水平方向伸出地形的宽度（米）：窄边用来托住切面，并容纳向边界外沿延伸半个单元格的水体。
@export_range(0.0, 2.0, 0.05) var plinth_rim_m: float = 0.45
## 底座厚度（米）：从底座顶面继续向下延伸，与切面侧壁拼成连续的竖直外表面。
@export_range(0.1, 3.0, 0.05) var plinth_thickness_m: float = 1.0
## 切面侧壁颜色：比地表深一档的暖灰白，用材色差把顶面与切断面分开。
@export var skirt_color: Color = Color(0.86, 0.845, 0.81, 1.0)
## 底座颜色：再深一档的暖灰白，让画面底部有稳定的重量感。
@export var plinth_color: Color = Color(0.8, 0.785, 0.75, 1.0)

@export_group("洼地水体")
## 水体颜色：青色（G、B 通道明显高于 R），alpha 默认 0.42 处于 0.3~0.5 的可读区间，叠加在白模洼地上清晰可见。
@export var water_color: Color = Color(0.04, 0.68, 0.82, 0.42)
## 水体底面相对所属洼地最低顶点再向下延伸的余量（米）：默认 0.05 米，使底面 = 最低顶点高度 − 该余量（低于最低顶点），避免共面闪烁，不改变 0 米水面。
@export_range(0.0, 0.3, 0.005) var water_bottom_margin_m: float = 0.05

## 地形重建完成时发出：主场景据此刷新取景采样点、UI 的有效高度范围、湖泊数量与种子状态。
signal terrain_regenerated

## 固定水位（米）：按验收口径恒为 0.0，不提供修改入口；高度 < 0 的顶点才被视为低于水位并参与洼地连通。
var water_level_m: float = 0.0

## 每次完整生成后自增的计数；UI、自检和性能探针用它确认种子/高度变化确实触发了重建，而拖动、转台和光照滑杆不会。
var generation_count: int = 0
## 生成后的顶点高度（米），行主序排列：索引 = iz × 顶点数 + ix；校验脚本用它独立遍历湖泊并复算格点。
var heights_m: PackedFloat32Array = PackedFloat32Array()
## 地表三角面所在的 MeshInstance3D，由本脚本在运行时创建。
var surface_instance: MeshInstance3D = null
## 网格线叠加层所在的 MeshInstance3D，次网格线与主网格线是它的两个线图元 surface。
var wire_instance: MeshInstance3D = null
## 切面与底座的父节点；关闭 show_plinth 时整体隐藏。
var plinth_root: Node3D = null
## 水体的父节点（名称固定为 Water）；每次重建都会清空其子节点，没有负高度顶点时它是一个空节点。
var water_root: Node3D = null
## 当前水体共用材质；透明青色，供 UI、自检和独立验收检查颜色、透明度与渲染属性。
var water_material: StandardMaterial3D = null
## 最近一次生成得到的连通洼地（湖泊）数量：等于高度 < 0 的 4 邻域连通分量个数，等于水体盒子节点数。
var water_basin_count: int = 0
## 每个湖泊的记录（顺序与水体节点 Lake_01、Lake_02… 一致），字段包括顶点数、最低/最高顶点高度、方盒尺寸/中心/包围范围与所属顶点索引。
var water_records: Array[Dictionary] = []
## 高度 < water_level_m 的顶点总数。
var negative_vertex_count: int = 0
## 相机取景采样点（局部坐标与世界坐标一致）：包含全部地表顶点、底座包围盒角点与每个水体的 8 个角点，保证默认视角不裁切又不过度留白。
var fit_points_m: PackedVector3Array = PackedVector3Array()
## 最近一次生成实际设置的噪声类型，校验脚本会核对它等于 FastNoiseLite.TYPE_PERLIN。
var noise_type_used: int = FastNoiseLite.TYPE_PERLIN
## 原始柏林采样值的最小值与最大值（未归一化），用于核对归一化前后的线性关系。
var raw_noise_min: float = 0.0
var raw_noise_max: float = 0.0
## 最终顶点高度的实测统计（米）：最小值、最大值与全部顶点的算术平均值。
var height_min_m: float = 0.0
var height_max_m: float = 0.0
var height_mean_m: float = 0.0
## 本次请求的允许范围（米）：先把 min/max 按大小排好序，实际生效范围与它比较就能看出端点向内取整了多少。
var requested_min_height_m: float = -4.0
var requested_max_height_m: float = 11.0
## 本次实际生效的最低/最高格点（米），以及从低到高排好的全部可用格点序列；降级为常数平面时两者都等于该常数。
var effective_min_height_m: float = -4.0
var effective_max_height_m: float = 11.0
var available_levels_m: PackedFloat32Array = PackedFloat32Array()
## 本次实际使用的间隔（米，整数 ≥1）。
var height_interval_used: int = 1
## 允许范围内没有任何合法格点时为 true：此时降级为高度等于范围中点的常数平面，并在 height_settings_note 中给出中文提示。
var height_fallback_used: bool = false
## 中文状态说明：实际生效范围、格点数量、端点取整、最低高于最高的交换处理或常数平面降级都会写在这里，供 UI 原样显示。
var height_settings_note: String = ""
## 底座顶面高度（米）= min(0, 实测最低高度)；切面侧壁一直向下延伸到它，底座方盒的顶面也与它齐平。
var base_top_y_m: float = 0.0
## 生成规模统计：与数组长度保持一致，供日志、说明文档和校验脚本直接读取，避免重复推导。
var vertex_count: int = 0
var quad_count: int = 0
var triangle_count: int = 0


func _ready() -> void:
	# 进入场景树即生成，双击工程或按 F5 后立刻能看到地形与湖泊，不需要额外运行编辑器工具或手动摆场景。
	generate_terrain()


## 按当前导出参数重新生成整块地形（地表、线框、切面、底座与水体）；重复调用会替换旧网格与旧水体并清理旧水体子节点。
func generate_terrain() -> void:
	var n: int = maxi(grid_vertices_per_side, 2)
	var cell_m: float = terrain_size_m / float(n - 1)
	var half_m: float = terrain_size_m * 0.5

	# 先确定高度格点序列与降级策略：端点不在格点上时向内取整，范围内没有格点时降级为常数平面并留下中文说明。
	_prepare_height_levels()

	# 采样坐标用米而不是 0..127 的整数索引，频率因此直接对应物理波长；但改顶点密度会改变采样点集与样本极差，归一化后的形态和高度仍可能变化。
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.seed = noise_seed
	noise.frequency = noise_frequency
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = fractal_octaves
	noise.fractal_gain = fractal_gain
	noise.fractal_lacunarity = fractal_lacunarity
	# 不使用加权强度，保持各倍频按 gain 逐层线性叠加，振幅才与注释中的“每层减半”一致。
	noise.fractal_weighted_strength = 0.0
	noise_type_used = noise.noise_type

	# 先收集全部原始采样值：归一化需要本次样本的真实最小/最大值，而不是假设 Perlin 输出恰好落在 [-1, 1]。
	var raw_values := PackedFloat32Array()
	raw_values.resize(n * n)
	var raw_min: float = INF
	var raw_max: float = -INF
	for iz in n:
		var z_m: float = -half_m + float(iz) * cell_m
		for ix in n:
			var x_m: float = -half_m + float(ix) * cell_m
			var raw: float = noise.get_noise_2d(x_m, z_m)
			raw_values[iz * n + ix] = raw
			raw_min = minf(raw_min, raw)
			raw_max = maxf(raw_max, raw)
	raw_noise_min = raw_min
	raw_noise_max = raw_max

	# 把原始采样线性归一化到 [0, 1]，再按“四舍五入到最近序号”量化到可用格点序列：
	# 样本极差大于 0 时最高样本落在最高格点、最低样本落在最低格点，因此实测最低/最高高度恰好等于 effective_min/max_height_m（极差为 0 的退化情况全部落在最低格点并打印警告）。
	# 这一步不引入新的噪声；归一化与量化都不会改变顶点之间的高低次序（并列样本按同一序号合并为同一高度）。
	var raw_span: float = raw_max - raw_min
	var level_count: int = available_levels_m.size()
	heights_m = PackedFloat32Array()
	heights_m.resize(n * n)
	var heights_sum: float = 0.0
	for i in n * n:
		var normalized_t: float = 0.0 if raw_span <= 1e-9 else (raw_values[i] - raw_min) / raw_span
		var level_index: int = 0
		if level_count > 1:
			level_index = clampi(roundi(normalized_t * float(level_count - 1)), 0, level_count - 1)
		var quantized_height: float = available_levels_m[level_index]
		heights_m[i] = quantized_height
		heights_sum += quantized_height
	if raw_span <= 1e-9:
		push_warning("本次柏林噪声采样为常数（极差为 0），所有顶点都落在最低格点；请检查 noise_seed、noise_frequency 与网格规模。")
	height_min_m = INF
	height_max_m = -INF
	for sample_height in heights_m:
		height_min_m = minf(height_min_m, sample_height)
		height_max_m = maxf(height_max_m, sample_height)
	height_mean_m = heights_sum / float(n * n)
	# 底座顶面必须“不超过 0 且不高于实际最低高度”：负地形时与最低高度齐平，全正地形时保持在 0 米，绝不盖住洼地。
	base_top_y_m = minf(0.0, height_min_m)

	# 逐顶点写入位置、UV 与法线；顶点顺序为行主序（iz 为行），与 heights_m 的索引约定一致。
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	vertices.resize(n * n)
	normals.resize(n * n)
	uvs.resize(n * n)
	var inv_side: float = 1.0 / float(n - 1)
	for iz in n:
		var z_pos: float = -half_m + float(iz) * cell_m
		for ix in n:
			var vertex_index: int = iz * n + ix
			var x_pos: float = -half_m + float(ix) * cell_m
			vertices[vertex_index] = Vector3(x_pos, heights_m[vertex_index], z_pos)
			uvs[vertex_index] = Vector2(float(ix) * inv_side, float(iz) * inv_side)
			# 用中心差分求高度场斜率；边界只有单侧邻点，所以分母改为 1 个单元格，避免边缘法线被错误减半。
			var x_prev: float = heights_m[maxi(ix - 1, 0) + iz * n]
			var x_next: float = heights_m[mini(ix + 1, n - 1) + iz * n]
			var z_prev: float = heights_m[ix + maxi(iz - 1, 0) * n]
			var z_next: float = heights_m[ix + mini(iz + 1, n - 1) * n]
			var span_x: float = cell_m * (2.0 if ix > 0 and ix < n - 1 else 1.0)
			var span_z: float = cell_m * (2.0 if iz > 0 and iz < n - 1 else 1.0)
			var slope_x: float = (x_next - x_prev) / span_x
			var slope_z: float = (z_next - z_prev) / span_z
			# 高度场 y = h(x, z) 的上表面法线为 (-∂h/∂x, 1, -∂h/∂z)，单位化后交给光照计算。
			normals[vertex_index] = Vector3(-slope_x, 1.0, -slope_z).normalized()

	# 每个单元格拆成两个三角形：a 为左上（-x, -z）、b 为右上（+x, -z）、c 为右下（+x, +z）、d 为左下（-x, +z）。
	# Godot 以顺时针绕序为正面：从 +Y 俯视时 a→b→c→d 为顺时针，因此三角面朝上、可被正常背面剔除并投射阴影。
	var quad_total: int = (n - 1) * (n - 1)
	var indices := PackedInt32Array()
	indices.resize(quad_total * 6)
	var cursor: int = 0
	for iz in n - 1:
		for ix in n - 1:
			var a: int = iz * n + ix
			var b: int = a + 1
			var c: int = a + n + 1
			var d: int = a + n
			indices[cursor] = a
			indices[cursor + 1] = b
			indices[cursor + 2] = c
			indices[cursor + 3] = a
			indices[cursor + 4] = c
			indices[cursor + 5] = d
			cursor += 6

	# 组装地表网格：显式提供顶点、法线、UV 与索引，渲染器无需再做耗时的法线重算。
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var surface_mesh := ArrayMesh.new()
	surface_mesh.resource_name = "柏林噪声地表网格"
	surface_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	surface_mesh.surface_set_name(0, "地表三角面")
	surface_mesh.surface_set_material(0, _make_clay_material(surface_color, "白模地表材质", 0.9))

	# 网格线分两层：次线覆盖每一条行列边，主线只走每 major_grid_step 格和最外圈，用更深的颜色盖在次线上。
	var minor_lift: float = wire_lift_m
	var major_lift: float = wire_lift_m + 0.02
	var minor_points := PackedVector3Array()
	var major_points := PackedVector3Array()
	for iz in n:
		for ix in n - 1:
			var row_index: int = iz * n + ix
			minor_points.append(vertices[row_index] + Vector3.UP * minor_lift)
			minor_points.append(vertices[row_index + 1] + Vector3.UP * minor_lift)
	for ix in n:
		for iz in n - 1:
			var column_index: int = iz * n + ix
			minor_points.append(vertices[column_index] + Vector3.UP * minor_lift)
			minor_points.append(vertices[column_index + n] + Vector3.UP * minor_lift)
	for iz in n:
		# 最外圈（iz = 0 与 iz = n - 1）强制算作主线，让地形轮廓有一圈清晰的深色边框。
		if iz != 0 and iz != n - 1 and iz % major_grid_step != 0:
			continue
		for ix in n - 1:
			var major_row_index: int = iz * n + ix
			major_points.append(vertices[major_row_index] + Vector3.UP * major_lift)
			major_points.append(vertices[major_row_index + 1] + Vector3.UP * major_lift)
	for ix in n:
		if ix != 0 and ix != n - 1 and ix % major_grid_step != 0:
			continue
		for iz in n - 1:
			var major_column_index: int = iz * n + ix
			major_points.append(vertices[major_column_index] + Vector3.UP * major_lift)
			major_points.append(vertices[major_column_index + n] + Vector3.UP * major_lift)

	var wire_mesh := ArrayMesh.new()
	wire_mesh.resource_name = "网格线叠加层"
	_add_line_surface(wire_mesh, minor_points, minor_line_color, "次网格线")
	_add_line_surface(wire_mesh, major_points, major_line_color, "主网格线")

	# 首次生成时创建 Surface 与 Wireframe 子节点，之后重复生成只替换它们的网格资源；底座的子节点由 _build_plinth() 按需重建。
	if surface_instance == null:
		surface_instance = MeshInstance3D.new()
		surface_instance.name = "Surface"
		add_child(surface_instance)
	surface_instance.mesh = surface_mesh
	# 地表是投射阴影的主力：山脊在背光面投下的阴影与受光面的亮度差共同塑造起伏。
	surface_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	if wire_instance == null:
		wire_instance = MeshInstance3D.new()
		wire_instance.name = "Wireframe"
		add_child(wire_instance)
	wire_instance.mesh = wire_mesh
	# 单像素细线投进阴影贴图只会产生闪烁噪点，因此关闭线框的投影；遮挡关系仍由深度测试正确处理。
	wire_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_build_plinth(n, cell_m, half_m, heights_m)
	_build_water(n, cell_m, half_m, heights_m)

	# 取景采样点 = 全部地表顶点（抬到主网格线高度）+ 底座外扩方盒的 8 个真实角点（y = 底座顶面与底面）+ 每个水体方盒的 8 个角点。
	# 透视投影保持凸性：地形、切面、底座与水体都位于这些采样点的凸包内，因此这组点足以保证主相机不裁切。
	var fit_lift: float = wire_lift_m + 0.02
	fit_points_m = PackedVector3Array()
	fit_points_m.resize(n * n)
	for i in n * n:
		fit_points_m[i] = vertices[i] + Vector3.UP * fit_lift
	if show_plinth:
		var outer_half: float = half_m + plinth_rim_m
		for sign_x in [-1.0, 1.0]:
			for sign_z in [-1.0, 1.0]:
				fit_points_m.append(Vector3(sign_x * outer_half, base_top_y_m - plinth_thickness_m, sign_z * outer_half))
				fit_points_m.append(Vector3(sign_x * outer_half, base_top_y_m, sign_z * outer_half))
	for record in water_records:
		var box_center: Vector3 = record["box_center_m"]
		var box_size: Vector3 = record["box_size_m"]
		for corner_index in 8:
			# 按下标的三位二进制取 8 个角的 ± 号，避免手写 8 行重复坐标。
			var sx: float = 1.0 if (corner_index & 1) != 0 else -1.0
			var sy: float = 1.0 if (corner_index & 2) != 0 else -1.0
			var sz: float = 1.0 if (corner_index & 4) != 0 else -1.0
			fit_points_m.append(box_center + Vector3(sx * box_size.x, sy * box_size.y, sz * box_size.z) * 0.5)

	# 统计值与重建计数统一在最后写入，确保网格、线框、底座与水体全部构建成功后才对外暴露完整数据。
	vertex_count = n * n
	quad_count = quad_total
	triangle_count = quad_total * 2
	generation_count += 1
	# 所有几何与统计值都就绪后再通知外部，监听者拿到的取景点、状态与包围盒不会出现新旧数据混用的中间状态。
	terrain_regenerated.emit()


## 计算本次的高度格点序列与降级说明：格点锚定 1，步长为正整数间隔；端点向内取整，范围内无格点时降级为范围中点的常数平面。
func _prepare_height_levels() -> void:
	var low: float = minf(min_height_m, max_height_m)
	var high: float = maxf(min_height_m, max_height_m)
	requested_min_height_m = low
	requested_max_height_m = high
	height_interval_used = maxi(height_interval, 1)
	var step: float = float(height_interval_used)
	# 端点除法加减 1e-9 容差，避免二进制浮点误差把恰好落在格点上的端点误排除；例如 (3.0000000001-1)/2 仍应算到 1。
	var k_low: int = ceili((low - 1.0) / step - 1e-9)
	var k_high: int = floori((high - 1.0) / step + 1e-9)
	available_levels_m = PackedFloat32Array()
	height_fallback_used = false
	var notes := PackedStringArray()
	if min_height_m > max_height_m:
		notes.append("最低高度高于最高高度，已按交换后的范围 %.2f ~ %.2f 米计算" % [low, high])
	for k in range(k_low, k_high + 1):
		available_levels_m.append(1.0 + float(k) * step)
	if available_levels_m.is_empty():
		# 范围内没有任何合法格点：降级为常数平面，高度取有效范围中点；它仍落在 [low, high] 内、可确定复现，不会越界或崩溃。
		height_fallback_used = true
		available_levels_m.append((low + high) * 0.5)
		notes.append("范围 %.2f ~ %.2f 米内没有合法格点（锚点 1、间隔 %d 米），已降级为常数平面 %.2f 米" % [low, high, height_interval_used, available_levels_m[0]])
	else:
		notes.append("实际生效：%.2f ~ %.2f 米（锚点 1、间隔 %d 米，共 %d 个格点）" % [available_levels_m[0], available_levels_m[available_levels_m.size() - 1], height_interval_used, available_levels_m.size()])
		if absf(available_levels_m[0] - low) > 1e-6 or absf(available_levels_m[available_levels_m.size() - 1] - high) > 1e-6:
			notes.append("输入范围 %.2f ~ %.2f 米已向内取整到格点" % [low, high])
	effective_min_height_m = available_levels_m[0]
	effective_max_height_m = available_levels_m[available_levels_m.size() - 1]
	height_settings_note = "；".join(notes)


## 返回包含地表、网格线抬升量、底座（若显示）与水体（若有）的局部空间包围盒，供外部脚本快速了解模型尺寸与高度范围。
func get_bounds_m() -> AABB:
	if fit_points_m.is_empty():
		return AABB(Vector3.ZERO, Vector3.ZERO)
	var bounds := AABB(fit_points_m[0], Vector3.ZERO)
	for point in fit_points_m:
		bounds = bounds.expand(point)
	return bounds


## 生成切面侧壁与底座：先清掉旧的展示节点，再按当前是否显示底座决定是否重建；底座顶面与切面底面都落在 base_top_y_m。
func _build_plinth(n: int, cell_m: float, half_m: float, heights: PackedFloat32Array) -> void:
	if plinth_root == null:
		plinth_root = Node3D.new()
		plinth_root.name = "Plinth"
		add_child(plinth_root)
	for old_child in plinth_root.get_children():
		plinth_root.remove_child(old_child)
		old_child.queue_free()
	plinth_root.visible = show_plinth
	if not show_plinth:
		return

	var skirt_instance := MeshInstance3D.new()
	skirt_instance.name = "Skirt"
	skirt_instance.mesh = _build_skirt_mesh(n, cell_m, half_m, heights)
	skirt_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	plinth_root.add_child(skirt_instance)

	# 底座方盒的顶面放在 base_top_y_m（= min(0, 实测最低高度)），而不是固定 y = 0：
	# 这样负高度洼地不会被底座盖住，切面侧壁也从边界地表一直延伸到同一个底面，形成完整的实体块。
	var slab_mesh := BoxMesh.new()
	slab_mesh.resource_name = "底座方盒"
	slab_mesh.size = Vector3(terrain_size_m + 2.0 * plinth_rim_m, plinth_thickness_m, terrain_size_m + 2.0 * plinth_rim_m)
	slab_mesh.material = _make_clay_material(plinth_color, "底座材质", 0.95)
	var slab_instance := MeshInstance3D.new()
	slab_instance.name = "BaseSlab"
	slab_instance.mesh = slab_mesh
	slab_instance.position = Vector3(0.0, base_top_y_m - plinth_thickness_m * 0.5, 0.0)
	slab_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	plinth_root.add_child(slab_instance)


## 生成四条边的竖直切面：每条边沿地表边界逐段从顶点高度拉到 base_top_y_m，把薄片补成有厚度的实体外观。
func _build_skirt_mesh(n: int, cell_m: float, half_m: float, heights: PackedFloat32Array) -> ArrayMesh:
	var wall_vertices := PackedVector3Array()
	var wall_normals := PackedVector3Array()
	var floor_y: float = base_top_y_m

	# 北边（z = -half，朝 -Z）：三角面按顺时针正面约定排列，顶点的右手法线指向内部，外侧看到的是正面。
	for ix in n - 1:
		var x0: float = -half_m + float(ix) * cell_m
		var x1: float = x0 + cell_m
		var t0 := Vector3(x0, heights[ix], -half_m)
		var t1 := Vector3(x1, heights[ix + 1], -half_m)
		var b0 := Vector3(x0, floor_y, -half_m)
		var b1 := Vector3(x1, floor_y, -half_m)
		_append_triangle(wall_vertices, wall_normals, t0, b0, t1, Vector3.FORWARD)
		_append_triangle(wall_vertices, wall_normals, t1, b0, b1, Vector3.FORWARD)

	# 南边（z = +half，朝 +Z）。
	var south_row: int = (n - 1) * n
	for ix in n - 1:
		var x0_s: float = -half_m + float(ix) * cell_m
		var x1_s: float = x0_s + cell_m
		var t0_s := Vector3(x0_s, heights[south_row + ix], half_m)
		var t1_s := Vector3(x1_s, heights[south_row + ix + 1], half_m)
		var b0_s := Vector3(x0_s, floor_y, half_m)
		var b1_s := Vector3(x1_s, floor_y, half_m)
		_append_triangle(wall_vertices, wall_normals, t0_s, t1_s, b0_s, Vector3.BACK)
		_append_triangle(wall_vertices, wall_normals, t1_s, b1_s, b0_s, Vector3.BACK)

	# 西边（x = -half，朝 -X）。
	for iz in n - 1:
		var z0: float = -half_m + float(iz) * cell_m
		var z1: float = z0 + cell_m
		var t0_w := Vector3(-half_m, heights[iz * n], z0)
		var t1_w := Vector3(-half_m, heights[(iz + 1) * n], z1)
		var b0_w := Vector3(-half_m, floor_y, z0)
		var b1_w := Vector3(-half_m, floor_y, z1)
		_append_triangle(wall_vertices, wall_normals, t0_w, t1_w, b0_w, Vector3.LEFT)
		_append_triangle(wall_vertices, wall_normals, t1_w, b1_w, b0_w, Vector3.LEFT)

	# 东边（x = +half，朝 +X）。
	var east_column: int = n - 1
	for iz in n - 1:
		var z0_e: float = -half_m + float(iz) * cell_m
		var z1_e: float = z0_e + cell_m
		var t0_e := Vector3(half_m, heights[iz * n + east_column], z0_e)
		var t1_e := Vector3(half_m, heights[(iz + 1) * n + east_column], z1_e)
		var b0_e := Vector3(half_m, floor_y, z0_e)
		var b1_e := Vector3(half_m, floor_y, z1_e)
		_append_triangle(wall_vertices, wall_normals, t0_e, b0_e, t1_e, Vector3.RIGHT)
		_append_triangle(wall_vertices, wall_normals, t1_e, b0_e, b1_e, Vector3.RIGHT)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = wall_vertices
	arrays[Mesh.ARRAY_NORMAL] = wall_normals
	var skirt_mesh := ArrayMesh.new()
	skirt_mesh.resource_name = "地形切面网格"
	skirt_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	skirt_mesh.surface_set_name(0, "切面侧壁")
	skirt_mesh.surface_set_material(0, _make_clay_material(skirt_color, "切面侧壁材质", 0.93))
	return skirt_mesh


## 识别洼地并生成水体：以 128×128 顶点高度为图，高度 < 0 的顶点是负高度点；从最低的未访问负顶点出发做 4 邻域 BFS，
## 邻点高度 < 0 则并入并继续，>= 0 则停止该方向（这正是验收口径：低于水位继续、高于或等于水位停止，原描述中的“低于自己”按统一水位 0 解释）。
## 每个连通分量生成一个长方体：XZ 范围 = 分量负顶点的 [min(x)-cell/2, max(x)+cell/2] 与 [min(z)-cell/2, max(z)+cell/2]，顶面 y = 0，
## 底面 y = 该分量最低顶点高度 − water_bottom_margin_m（默认 0.05 米），因此严格低于最低顶点、绝不悬空露底。
func _build_water(n: int, cell_m: float, half_m: float, heights: PackedFloat32Array) -> void:
	if water_root == null:
		water_root = Node3D.new()
		water_root.name = "Water"
		add_child(water_root)
	for old_child in water_root.get_children():
		water_root.remove_child(old_child)
		old_child.queue_free()
	water_basin_count = 0
	water_records = []
	negative_vertex_count = 0
	water_material = _make_water_material()

	# 收集负高度顶点，按（高度升序，索引升序）排序：BFS 永远从最低的未访问负顶点开始，湖泊编号和记录顺序完全确定、可复现。
	var negative_indices: Array[int] = []
	for vertex_index in n * n:
		if heights[vertex_index] < water_level_m:
			negative_indices.append(vertex_index)
	negative_vertex_count = negative_indices.size()
	negative_indices.sort_custom(func(a: int, b: int) -> bool:
		if heights[a] == heights[b]:
			return a < b
		return heights[a] < heights[b]
	)

	var visited := PackedByteArray()
	visited.resize(n * n)
	var neighbor_offsets: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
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
			var current_ix: int = current % n
			var current_iz: int = current / n
			for neighbor_offset in neighbor_offsets:
				var next_ix: int = current_ix + neighbor_offset.x
				var next_iz: int = current_iz + neighbor_offset.y
				if next_ix < 0 or next_ix >= n or next_iz < 0 or next_iz >= n:
					continue
				var next_index: int = next_iz * n + next_ix
				if visited[next_index] != 0:
					continue
				# 低于水位 0 的邻点并入同一洼地并继续扩展；高度 >= 0 的更高地形让该方向停止，绝不跨过非负顶点。
				if heights[next_index] < water_level_m:
					visited[next_index] = 1
					queue.append(next_index)
		var min_vertex_height: float = INF
		var max_vertex_height: float = -INF
		var min_ix: int = n
		var max_ix: int = -1
		var min_iz: int = n
		var max_iz: int = -1
		for member_index in members:
			min_vertex_height = minf(min_vertex_height, heights[member_index])
			max_vertex_height = maxf(max_vertex_height, heights[member_index])
			min_ix = mini(min_ix, member_index % n)
			max_ix = maxi(max_ix, member_index % n)
			min_iz = mini(min_iz, member_index / n)
			max_iz = maxi(max_iz, member_index / n)
		members.sort()
		var member_array := PackedInt32Array(members)

		# 方盒水平范围按“以每个负顶点为中心的虚拟单元格”向外各扩半格计算，用来表示这些负顶点对应的网格外沿；
		# 这只是水体方盒的虚拟单元格口径，并不表示地形网格顶点位于单元格中心——地形顶点本身位于格点上（见文件开头的网格定义）。
		# 不做地形边界裁剪：紧贴地形边界的洼地会因此向地形外伸出半格（约 0.252 米），仍在底座外扩 0.45 米的范围内。
		var box_min_x: float = -half_m + float(min_ix) * cell_m - cell_m * 0.5
		var box_max_x: float = -half_m + float(max_ix) * cell_m + cell_m * 0.5
		var box_min_z: float = -half_m + float(min_iz) * cell_m - cell_m * 0.5
		var box_max_z: float = -half_m + float(max_iz) * cell_m + cell_m * 0.5
		# 底面向下多留 water_bottom_margin_m（默认 0.05 米），即底面 = 最低顶点高度 − 0.05 米、严格低于最低顶点（不高于它），避免与最低地形点共面闪烁；顶面严格在 0 米水位。
		var box_bottom_y: float = min_vertex_height - water_bottom_margin_m
		var box_size := Vector3(box_max_x - box_min_x, water_level_m - box_bottom_y, box_max_z - box_min_z)
		var box_center := Vector3((box_min_x + box_max_x) * 0.5, (water_level_m + box_bottom_y) * 0.5, (box_min_z + box_max_z) * 0.5)

		var lake_number: int = water_records.size() + 1
		var lake_mesh := BoxMesh.new()
		lake_mesh.resource_name = "湖泊水体方盒_%02d" % lake_number
		lake_mesh.size = box_size
		lake_mesh.material = water_material
		var lake_instance := MeshInstance3D.new()
		lake_instance.name = "Lake_%02d" % lake_number
		lake_instance.mesh = lake_mesh
		lake_instance.position = box_center
		# 水体不投射阴影：透明水体若进入阴影贴图，会把洼地压暗成不透明实心块，失去通透感；接收遮挡仍由深度测试完成。
		lake_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		water_root.add_child(lake_instance)

		var record: Dictionary = {
			"lake_number": lake_number,
			"vertex_count": members.size(),
			"vertex_indices": member_array,
			"min_height_m": min_vertex_height,
			"max_height_m": max_vertex_height,
			"box_size_m": box_size,
			"box_center_m": box_center,
			"box_bounds_min_m": Vector3(box_min_x, box_bottom_y, box_min_z),
			"box_bounds_max_m": Vector3(box_max_x, water_level_m, box_max_z)
		}
		water_records.append(record)
	water_basin_count = water_records.size()


## 把一个三角形追加到切面数组：显式写入朝外的法线，切面之间不做平滑，棱角因此保持利落。
func _append_triangle(vertices: PackedVector3Array, normals: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, outward_normal: Vector3) -> void:
	vertices.append(a)
	vertices.append(b)
	vertices.append(c)
	normals.append(outward_normal)
	normals.append(outward_normal)
	normals.append(outward_normal)


## 创建白模用的哑光黏土材质：高粗糙度、低镜面反射，让起伏主要靠受光差异和投影表达，而不是塑料高光。
func _make_clay_material(color: Color, material_name: String, roughness: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.resource_name = material_name
	material.albedo_color = color
	material.roughness = roughness
	material.metallic = 0.0
	material.metallic_specular = 0.25
	material.cull_mode = BaseMaterial3D.CULL_BACK
	return material


## 创建湖泊水体材质：使用 water_color 的青色与 alpha，显式开启 Alpha 透明度混合；低粗糙度带来一点柔和天光，不做波浪、折射或物理模拟。
func _make_water_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.resource_name = "湖泊青色透明材质"
	material.albedo_color = water_color
	# 只有显式开启透明度，alpha 才参与混合；否则 alpha 通道会被忽略，水体将变成不透明色块。
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.roughness = 0.22
	material.metallic = 0.0
	material.metallic_specular = 0.35
	material.cull_mode = BaseMaterial3D.CULL_BACK
	return material


## 向网格追加一个线图元 surface，并配上合适颜色：线条必须恒定可读，因此统一使用不受光照影响的着色方式。
func _add_line_surface(target_mesh: ArrayMesh, points: PackedVector3Array, color: Color, surface_name: String) -> void:
	if points.is_empty():
		return
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	var surface_index: int = target_mesh.get_surface_count()
	target_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	target_mesh.surface_set_name(surface_index, surface_name)
	target_mesh.surface_set_material(surface_index, _make_line_material(color, surface_name + "材质"))


## 创建线材质：无光照保证线条不会被亮面“洗掉”；带透明度的次线启用 Alpha 混合，alpha 为 1.0 的主线保持不透明，
## 既免去透明排序的麻烦，也让主线压住地表高光、显得更利落。
func _make_line_material(color: Color, material_name: String) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.resource_name = material_name
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if color.a < 0.999:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# 线图元没有体积，关闭背面剔除可以避免绕序或视角变化导致整行网格线意外消失。
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material
