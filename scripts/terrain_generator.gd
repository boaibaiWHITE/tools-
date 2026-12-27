extends Node3D
## 柏林噪声地形生成器：挂在主场景的 Terrain 节点上，在运行时生成整块地形白模。
## 高度只来自 FastNoiseLite 的 TYPE_PERLIN 分形叠加；顶点排成规则方格，相邻四个顶点组成一个四边形，
## 默认 128×128 个顶点、127×127 个四边形单元格（拆成 32,258 个三角形）。
## 网格、材质、切面和底座全部由本脚本创建，不依赖编辑器手工步骤、外部模型或导入贴图。

@export_group("网格与高差")
## 每边的顶点数：默认 128，即 128×128 = 16,384 个顶点；单元格数 = (顶点数 - 1)² = 16,129。
@export_range(2, 512, 1) var grid_vertices_per_side: int = 128
## 地形在 XZ 平面上的边长（米）。默认 64 米，顶点间距 = 64 / 127 ≈ 0.504 米，足以呈现 5 层倍频的细节。
@export_range(4.0, 400.0, 0.5) var terrain_size_m: float = 64.0
## 归一化后的地表总高差（米）：最低顶点固定在 0 米，最高顶点恰好等于该值；默认 11 米约为边长的 17%。
@export_range(1.0, 60.0, 0.5) var height_range_m: float = 11.0

@export_group("柏林噪声")
## FastNoiseLite 的随机种子：同参数同种子逐顶点可复现，截图、说明文档与自动校验因此能对齐同一座地形。
@export var noise_seed: int = 20261227
## 基础频率（单位：1/米）：采样坐标直接用米，0.035 对应约 28.6 米的主波长，沿 64 米边长约铺 2.2 个主周期。
@export_range(0.001, 0.5, 0.001) var noise_frequency: float = 0.035
## FBm 分形的倍频层数：层数越多越细碎，但细节受 0.504 米顶点间距限制，默认 5 层兼顾细节与清晰度。
@export_range(1, 10, 1) var fractal_octaves: int = 5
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
## 是否显示切面侧壁与底座：打开时地形像一块完整的实体白模，关闭后只剩悬空的地表与网格线。
@export var show_plinth: bool = true
## 底座在水平方向伸出地形的宽度（米）：窄边用来托住切面，默认 0.45 米在 64 米尺度下只占不到 1%。
@export_range(0.0, 2.0, 0.05) var plinth_rim_m: float = 0.45
## 底座厚度（米）：从 y = 0 向下延伸，与切面侧壁拼成连续的竖直外表面。
@export_range(0.1, 3.0, 0.05) var plinth_thickness_m: float = 1.0
## 切面侧壁颜色：比地表深一档的暖灰白，用材色差把顶面与切断面分开。
@export var skirt_color: Color = Color(0.86, 0.845, 0.81, 1.0)
## 底座颜色：再深一档的暖灰白，让画面底部有稳定的重量感。
@export var plinth_color: Color = Color(0.8, 0.785, 0.75, 1.0)

## 地形重建完成时发出：主场景据此刷新取景采样点，运行时修改参数并重新生成后相机也会自动重新框选整块地形。
signal terrain_regenerated

## 生成后的顶点高度（米），行主序排列：索引 = iz × 顶点数 + ix；校验脚本用它核对每个顶点。
var heights_m: PackedFloat32Array = PackedFloat32Array()
## 地表三角面所在的 MeshInstance3D，由本脚本在运行时创建。
var surface_instance: MeshInstance3D = null
## 网格线叠加层所在的 MeshInstance3D，次网格线与主网格线是它的两个线图元 surface。
var wire_instance: MeshInstance3D = null
## 切面与底座的父节点；关闭 show_plinth 时整体隐藏。
var plinth_root: Node3D = null
## 相机取景采样点（局部坐标与世界坐标一致）：包含全部地表顶点和底座包围盒角点，保证默认视角完整收进地形。
var fit_points_m: PackedVector3Array = PackedVector3Array()
## 最近一次生成实际设置的噪声类型，校验脚本会核对它等于 FastNoiseLite.TYPE_PERLIN。
var noise_type_used: int = FastNoiseLite.TYPE_PERLIN
## 原始柏林采样值的最小值与最大值（未归一化），用于核对归一化前后的线性关系。
var raw_noise_min: float = 0.0
var raw_noise_max: float = 0.0
## 归一化后的高度统计（米）：最小值、最大值与全部顶点的算术平均值。
var height_min_m: float = 0.0
var height_max_m: float = 0.0
var height_mean_m: float = 0.0
## 生成规模统计：与数组长度保持一致，供日志、说明文档和校验脚本直接读取，避免重复推导。
var vertex_count: int = 0
var quad_count: int = 0
var triangle_count: int = 0


func _ready() -> void:
	# 进入场景树即生成，双击工程或按 F5 后立刻能看到地形，不需要额外运行编辑器工具或手动摆场景。
	generate_terrain()


## 按当前导出参数重新生成整块地形；重复调用会替换旧网格与统计值，便于运行时调参或做参数扫描。
func generate_terrain() -> void:
	var n: int = maxi(grid_vertices_per_side, 2)
	var cell_m: float = terrain_size_m / float(n - 1)
	var half_m: float = terrain_size_m * 0.5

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

	# 只做一次仿射映射：高度 = (原始值 - 样本最小值) × 总高差 / 样本极差。
	# 这不引入新的噪声，也不改变顶点间的高低次序；它只把本次采样区间准确铺满 [0, height_range_m]，让“总高差”参数可复现。
	var raw_span: float = raw_max - raw_min
	var is_constant: bool = raw_span <= 1e-9
	var height_scale: float = 0.0 if is_constant else height_range_m / raw_span
	heights_m = PackedFloat32Array()
	heights_m.resize(n * n)
	var heights_sum: float = 0.0
	for i in n * n:
		var normalized_height: float = (raw_values[i] - raw_min) * height_scale
		heights_m[i] = normalized_height
		heights_sum += normalized_height
	height_min_m = INF
	height_max_m = -INF
	for sample_height in heights_m:
		height_min_m = minf(height_min_m, sample_height)
		height_max_m = maxf(height_max_m, sample_height)
	height_mean_m = heights_sum / float(n * n)
	if is_constant:
		push_warning("本次柏林噪声采样为常数（极差为 0），地形退化为平面；请检查 noise_seed、noise_frequency 与网格规模。")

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

	# 取景采样点 = 全部地表顶点（抬到主网格线高度）+ 底座外扩方盒的 8 个真实角点（y = 0 与 y = -厚度）。
	# 透视投影保持凸性：地形与切面都位于“地表顶点 + 底座方盒”的凸包内，因此这组点足以保证主相机不裁切又不虚增留白。
	var fit_lift: float = wire_lift_m + 0.02
	fit_points_m = PackedVector3Array()
	fit_points_m.resize(n * n)
	for i in n * n:
		fit_points_m[i] = vertices[i] + Vector3.UP * fit_lift
	if show_plinth:
		var outer_half: float = half_m + plinth_rim_m
		for sign_x in [-1.0, 1.0]:
			for sign_z in [-1.0, 1.0]:
				fit_points_m.append(Vector3(sign_x * outer_half, -plinth_thickness_m, sign_z * outer_half))
				fit_points_m.append(Vector3(sign_x * outer_half, 0.0, sign_z * outer_half))

	# 统计值统一在最后写入，确保网格、线框和底座全部构建成功后才对外暴露完整数据。
	vertex_count = n * n
	quad_count = quad_total
	triangle_count = quad_total * 2
	# 所有几何与统计值都就绪后再通知外部，监听者拿到的取景点和包围盒不会出现新旧数据混用的中间状态。
	terrain_regenerated.emit()


## 返回包含地表、网格线抬升量与底座（若显示）的局部空间包围盒，供外部脚本快速了解模型尺寸与高度范围。
func get_bounds_m() -> AABB:
	if fit_points_m.is_empty():
		return AABB(Vector3.ZERO, Vector3.ZERO)
	var bounds := AABB(fit_points_m[0], Vector3.ZERO)
	for point in fit_points_m:
		bounds = bounds.expand(point)
	return bounds


## 生成切面侧壁与底座：先清掉旧的展示节点，再按当前是否显示底座决定是否重建，避免参数切换后残留旧几何。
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

	# 底座用 BoxMesh 直接放在 y = 0 以下：顶面与地表最低点齐平，外扩的窄边托住四周切面。
	var slab_mesh := BoxMesh.new()
	slab_mesh.resource_name = "底座方盒"
	slab_mesh.size = Vector3(terrain_size_m + 2.0 * plinth_rim_m, plinth_thickness_m, terrain_size_m + 2.0 * plinth_rim_m)
	slab_mesh.material = _make_clay_material(plinth_color, "底座材质", 0.95)
	var slab_instance := MeshInstance3D.new()
	slab_instance.name = "BaseSlab"
	slab_instance.mesh = slab_mesh
	slab_instance.position = Vector3(0.0, -plinth_thickness_m * 0.5, 0.0)
	slab_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	plinth_root.add_child(slab_instance)


## 生成四条边的竖直切面：每条边沿地表边界逐段从顶点高度拉到 y = 0，把薄片补成有厚度的实体外观。
func _build_skirt_mesh(n: int, cell_m: float, half_m: float, heights: PackedFloat32Array) -> ArrayMesh:
	var wall_vertices := PackedVector3Array()
	var wall_normals := PackedVector3Array()

	# 北边（z = -half，朝 -Z）：三角面按顺时针正面约定排列，顶点的右手法线指向内部，外侧看到的是正面。
	for ix in n - 1:
		var x0: float = -half_m + float(ix) * cell_m
		var x1: float = x0 + cell_m
		var t0 := Vector3(x0, heights[ix], -half_m)
		var t1 := Vector3(x1, heights[ix + 1], -half_m)
		var b0 := Vector3(x0, 0.0, -half_m)
		var b1 := Vector3(x1, 0.0, -half_m)
		_append_triangle(wall_vertices, wall_normals, t0, b0, t1, Vector3.FORWARD)
		_append_triangle(wall_vertices, wall_normals, t1, b0, b1, Vector3.FORWARD)

	# 南边（z = +half，朝 +Z）。
	var south_row: int = (n - 1) * n
	for ix in n - 1:
		var x0_s: float = -half_m + float(ix) * cell_m
		var x1_s: float = x0_s + cell_m
		var t0_s := Vector3(x0_s, heights[south_row + ix], half_m)
		var t1_s := Vector3(x1_s, heights[south_row + ix + 1], half_m)
		var b0_s := Vector3(x0_s, 0.0, half_m)
		var b1_s := Vector3(x1_s, 0.0, half_m)
		_append_triangle(wall_vertices, wall_normals, t0_s, t1_s, b0_s, Vector3.BACK)
		_append_triangle(wall_vertices, wall_normals, t1_s, b1_s, b0_s, Vector3.BACK)

	# 西边（x = -half，朝 -X）。
	for iz in n - 1:
		var z0: float = -half_m + float(iz) * cell_m
		var z1: float = z0 + cell_m
		var t0_w := Vector3(-half_m, heights[iz * n], z0)
		var t1_w := Vector3(-half_m, heights[(iz + 1) * n], z1)
		var b0_w := Vector3(-half_m, 0.0, z0)
		var b1_w := Vector3(-half_m, 0.0, z1)
		_append_triangle(wall_vertices, wall_normals, t0_w, t1_w, b0_w, Vector3.LEFT)
		_append_triangle(wall_vertices, wall_normals, t1_w, b1_w, b0_w, Vector3.LEFT)

	# 东边（x = +half，朝 +X）。
	var east_column: int = n - 1
	for iz in n - 1:
		var z0_e: float = -half_m + float(iz) * cell_m
		var z1_e: float = z0_e + cell_m
		var t0_e := Vector3(half_m, heights[iz * n + east_column], z0_e)
		var t1_e := Vector3(half_m, heights[(iz + 1) * n + east_column], z1_e)
		var b0_e := Vector3(half_m, 0.0, z0_e)
		var b1_e := Vector3(half_m, 0.0, z1_e)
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
