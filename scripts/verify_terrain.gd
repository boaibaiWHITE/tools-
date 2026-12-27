extends SceneTree
## 无头自检脚本：不依赖真实显卡，在 --headless 下加载主场景，逐项核对网格规模、柏林噪声来源、
## 高度统计、绕序与法线、线框层次、材质灯光、相机取景与交互，并审计 scripts/ 目录下 4 个 .gd 的中文注释。
## 运行方式（在工程目录下执行）：godot --headless --path . --script res://scripts/verify_terrain.gd
## 退出码 0 表示全部检查通过，1 表示至少一项失败；每项检查打印真实测量值。注释审计只覆盖 scripts/ 目录下 4 个 .gd（当前 173 条）；全工程共 6 个脚本，其余 2 个由 validation/ 独立验收负责。

## 被测主场景的工程内路径。
const MAIN_SCENE_PATH: String = "res://scenes/main.tscn"
## 中文注释审计的目录：本自检只读取 scripts/ 目录下的 4 个 .gd；全工程共 6 个脚本，其余 2 个（validation/ 的 .gd 与 .ps1）由独立验收负责。
const SCRIPTS_DIRECTORY: String = "res://scripts"
## 无头模式下先把窗口设成工程默认分辨率，让相机取景检查与真实 1600×900 窗口保持一致。
const DESIGN_WINDOW_SIZE := Vector2i(1600, 900)
## 逐顶点复算噪声时允许的最大高度误差（米），只留给浮点运算误差。
const HEIGHT_TOLERANCE_M: float = 0.0002
## 法线长度与单位长度的允许误差。
const NORMAL_TOLERANCE: float = 0.0005
## 相机取景检查的归一化设备坐标上限：要求全部采样点落在 ±0.95 以内，四周留出可见安全边距。
const FIT_NDC_LIMIT: float = 0.95

## 通过的检查项数量。
var _passed: int = 0
## 失败的检查项数量。
var _failed: int = 0


func _initialize() -> void:
	# 场景树主循环初始化阶段不能直接等待帧信号，因此把自检流程推迟到下一帧执行。
	_run.call_deferred()


func _run() -> void:
	# 固定视口尺寸：无头驱动也支持修改窗口尺寸，这样相机取景的宽高比与正常运行时一致。
	root.size = DESIGN_WINDOW_SIZE
	await process_frame
	var packed_scene := load(MAIN_SCENE_PATH) as PackedScene
	if packed_scene == null:
		printerr("[自检] 无法加载主场景：%s" % MAIN_SCENE_PATH)
		quit(1)
		return
	var main_node := packed_scene.instantiate()
	root.add_child(main_node)
	# 等三帧，确保 Terrain._ready() 已生成网格与统计值，Main._ready() 已把相机放到默认视角。
	for _settle_frame in 3:
		await process_frame

	var terrain_node: Node = main_node.get_node_or_null("Terrain")
	var camera_node: Camera3D = main_node.get_node_or_null("Camera3D") as Camera3D
	var sun_node: DirectionalLight3D = main_node.get_node_or_null("Sun") as DirectionalLight3D
	var fill_node: DirectionalLight3D = main_node.get_node_or_null("FillLight") as DirectionalLight3D
	var world_env: WorldEnvironment = main_node.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var hint_area: Control = main_node.get_node_or_null("UI/HintArea") as Control
	var hint_label: Label = main_node.get_node_or_null("UI/HintArea/HintPanel/HintLabel") as Label
	var nodes_ready: bool = terrain_node != null and camera_node != null and sun_node != null and fill_node != null and world_env != null and hint_area != null and hint_label != null
	_check(nodes_ready, "场景节点", "Terrain / Camera3D / Sun / FillLight / WorldEnvironment / UI 提示节点均存在")
	if not nodes_ready:
		await _finish(main_node)
		return
	_check(_contains_chinese(hint_label.text) and camera_node.current, "默认展示状态", "主相机 current=true，左下角操作提示为中文：“%s”" % hint_label.text)

	var surface_node: MeshInstance3D = terrain_node.get("surface_instance") as MeshInstance3D
	var wire_node: MeshInstance3D = terrain_node.get("wire_instance") as MeshInstance3D
	var plinth_node: Node3D = terrain_node.get("plinth_root") as Node3D
	var has_geometry: bool = surface_node != null and wire_node != null and plinth_node != null and surface_node.mesh is ArrayMesh and wire_node.mesh is ArrayMesh
	_check(has_geometry, "地形运行时节点", "Terrain 已自动创建 Surface / Wireframe / Plinth 子节点，网格全部由脚本在运行时构建")
	if not has_geometry:
		await _finish(main_node)
		return

	var side_vertices: int = int(terrain_node.get("grid_vertices_per_side"))
	var terrain_size_m: float = float(terrain_node.get("terrain_size_m"))
	var height_range_m: float = float(terrain_node.get("height_range_m"))
	var wire_lift_m: float = float(terrain_node.get("wire_lift_m"))
	var major_step: int = int(terrain_node.get("major_grid_step"))
	var plinth_rim_m: float = float(terrain_node.get("plinth_rim_m"))
	var plinth_thickness_m: float = float(terrain_node.get("plinth_thickness_m"))
	var half_m: float = terrain_size_m * 0.5
	var cell_m: float = terrain_size_m / float(side_vertices - 1)
	var expected_quads: int = (side_vertices - 1) * (side_vertices - 1)

	# 读取真实生成出来的地表网格数组，后续所有统计都从网格本身测量，而不是只相信生成器写入的统计字段。
	var surface_mesh := surface_node.mesh as ArrayMesh
	var surface_arrays: Array = surface_mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = surface_arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = surface_arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = surface_arrays[Mesh.ARRAY_INDEX]
	var terrain_heights: PackedFloat32Array = terrain_node.get("heights_m")

	_check(side_vertices == 128 and vertices.size() == 16384, "128×128 顶点网格", "每边顶点数 %d，实测顶点数 %d（期望 128×128 = 16,384）" % [side_vertices, vertices.size()])
	_check(side_vertices - 1 == 127 and surface_mesh.get_surface_count() == 1 and surface_mesh.surface_get_primitive_type(0) == Mesh.PRIMITIVE_TRIANGLES, "127×127 四边形单元格", "单元格 %d×%d = %d 个，地表为唯一的三角面 surface" % [side_vertices - 1, side_vertices - 1, expected_quads])
	var measured_triangles: int = indices.size() / 3
	_check(measured_triangles == expected_quads * 2 and measured_triangles == 32258, "三角形数量", "索引 %d 个 → 三角形 %d 个（= %d 个单元格 × 2）" % [indices.size(), measured_triangles, expected_quads])

	# 逐点核对顶点是否落在等距方格上，任何 x/z 漂移都会在这里被计入。
	var placement_mismatches: int = 0
	for iz in side_vertices:
		for ix in side_vertices:
			var grid_vertex_index: int = iz * side_vertices + ix
			if absf(vertices[grid_vertex_index].x - (-half_m + float(ix) * cell_m)) > 1e-4 or absf(vertices[grid_vertex_index].z - (-half_m + float(iz) * cell_m)) > 1e-4:
				placement_mismatches += 1
	_check(placement_mismatches == 0, "顶点规则排布", "全部顶点落在 XZ 等距方格上：边长 %.2f 米，顶点间距 %.4f 米，错位 %d 个" % [terrain_size_m, cell_m, placement_mismatches])

	# 逐格核对拆分成两个三角形的 6 个索引，确认 127×127 个单元格无一遗漏或错位。
	var index_mismatches: int = 0
	var index_cursor: int = 0
	for iz in side_vertices - 1:
		for ix in side_vertices - 1:
			var corner: int = iz * side_vertices + ix
			# 期望索引：a→b→c 与 a→c→d；a 为左上、b 为右上、c 为右下、d 为左下，俯视时均为顺时针正面。
			var expected_indices := PackedInt32Array([corner, corner + 1, corner + side_vertices + 1, corner, corner + side_vertices + 1, corner + side_vertices])
			for offset in 6:
				if indices[index_cursor + offset] != expected_indices[offset]:
					index_mismatches += 1
			index_cursor += 6
	_check(index_mismatches == 0, "四边形拆分与绕序", "%d 个单元格均按 a→b→c、a→c→d 拆分，索引偏差 %d 处" % [expected_quads, index_mismatches])

	# 独立重建一个同参数的 FastNoiseLite，对每个顶点的 x/z 坐标重新采样并复算归一化高度，核验高度确实由柏林噪声经线性映射得到。
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.seed = int(terrain_node.get("noise_seed"))
	noise.frequency = float(terrain_node.get("noise_frequency"))
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = int(terrain_node.get("fractal_octaves"))
	noise.fractal_gain = float(terrain_node.get("fractal_gain"))
	noise.fractal_lacunarity = float(terrain_node.get("fractal_lacunarity"))
	noise.fractal_weighted_strength = 0.0
	var raw_samples := PackedFloat32Array()
	raw_samples.resize(vertices.size())
	var resampled_min: float = INF
	var resampled_max: float = -INF
	for vertex_index in vertices.size():
		var raw_value: float = noise.get_noise_2d(vertices[vertex_index].x, vertices[vertex_index].z)
		raw_samples[vertex_index] = raw_value
		resampled_min = minf(resampled_min, raw_value)
		resampled_max = maxf(resampled_max, raw_value)
	var resampled_span: float = resampled_max - resampled_min
	var max_height_deviation: float = 0.0
	var height_mismatch_count: int = 0
	for vertex_index in vertices.size():
		var expected_height: float = (raw_samples[vertex_index] - resampled_min) * height_range_m / resampled_span
		var height_deviation: float = absf(expected_height - vertices[vertex_index].y)
		max_height_deviation = maxf(max_height_deviation, height_deviation)
		if height_deviation > HEIGHT_TOLERANCE_M:
			height_mismatch_count += 1
	var stored_noise_type: int = int(terrain_node.get("noise_type_used"))
	_check(stored_noise_type == FastNoiseLite.TYPE_PERLIN and noise.noise_type == FastNoiseLite.TYPE_PERLIN, "柏林噪声类型", "FastNoiseLite.noise_type = TYPE_PERLIN（枚举值 %d），分形叠加 FRACTAL_FBM × %d 层，种子 %d，频率 %.3f /米" % [stored_noise_type, noise.fractal_octaves, noise.seed, noise.frequency])
	var raw_stats_match: bool = absf(resampled_min - float(terrain_node.get("raw_noise_min"))) <= 1e-5 and absf(resampled_max - float(terrain_node.get("raw_noise_max"))) <= 1e-5
	_check(height_mismatch_count == 0 and raw_stats_match, "逐顶点柏林噪声复算", "独立重采样 %d 个点（原始范围 %.4f ~ %.4f），线性归一化到 0 ~ %.1f 米后与网格顶点 Y 的最大偏差 %.6f 米（容差 %.4f 米），超差顶点 %d 个" % [vertices.size(), resampled_min, resampled_max, height_range_m, max_height_deviation, HEIGHT_TOLERANCE_M, height_mismatch_count])

	# 直接从网格顶点 Y 测量高度统计，并把 terrain.heights_m 逐项与顶点 Y 核对，避免把未校验的统计字段或数组当成证据。
	var measured_min: float = INF
	var measured_max: float = -INF
	var measured_sum: float = 0.0
	var measured_sum_squares: float = 0.0
	for vertex_index in vertices.size():
		var sample_height: float = vertices[vertex_index].y
		measured_min = minf(measured_min, sample_height)
		measured_max = maxf(measured_max, sample_height)
		measured_sum += sample_height
		measured_sum_squares += sample_height * sample_height
	var measured_mean: float = measured_sum / float(vertices.size())
	var measured_variance: float = maxf(measured_sum_squares / float(vertices.size()) - measured_mean * measured_mean, 0.0)
	var measured_std: float = sqrt(measured_variance)
	var measured_relief: float = measured_max - measured_min
	var heights_size_ok: bool = terrain_heights.size() == vertices.size()
	var height_array_mismatches: int = absi(terrain_heights.size() - vertices.size())
	var max_height_array_delta: float = 0.0
	for vertex_index in mini(terrain_heights.size(), vertices.size()):
		var height_array_delta: float = absf(terrain_heights[vertex_index] - vertices[vertex_index].y)
		max_height_array_delta = maxf(max_height_array_delta, height_array_delta)
		if height_array_delta > HEIGHT_TOLERANCE_M:
			height_array_mismatches += 1
	_check(heights_size_ok and height_array_mismatches == 0 and absf(measured_relief - height_range_m) <= 0.001 and measured_relief >= 3.0, "高度统计与非平面判定", "实测最低 %.4f 米、最高 %.4f 米、极差 %.4f 米（目标 %.1f 米，极差/边长 = %.1f%%），均值 %.4f 米，标准差 %.4f 米；heights_m 数组 %d 项 ↔ 网格 %d 顶点逐项比对（容差 %.4f 米）：最大差 %.7f 米，长度或数值不一致 %d 项" % [measured_min, measured_max, measured_relief, height_range_m, measured_relief / terrain_size_m * 100.0, measured_mean, measured_std, terrain_heights.size(), vertices.size(), HEIGHT_TOLERANCE_M, max_height_array_delta, height_array_mismatches])

	# 法线必须是朝上的单位向量，才能让光照正确表现坡面朝向。
	var bad_length_normals: int = 0
	var non_upward_normals: int = 0
	var min_normal_y: float = INF
	for vertex_index in normals.size():
		if absf(normals[vertex_index].length() - 1.0) > NORMAL_TOLERANCE:
			bad_length_normals += 1
		min_normal_y = minf(min_normal_y, normals[vertex_index].y)
		if normals[vertex_index].y <= 0.0:
			non_upward_normals += 1
	_check(normals.size() == vertices.size() and bad_length_normals == 0 and non_upward_normals == 0, "顶点法线", "%d 个法线全部为单位向量且朝上（最小 Y 分量 %.4f），长度异常 %d 个、非朝上 %d 个" % [normals.size(), min_normal_y, bad_length_normals, non_upward_normals])

	# Godot 以顺时针绕序为正面：俯视时顺时针三角形的右手叉积法线朝下，因此要求全部三角形的叉积 Y 分量为负。
	var winding_violations: int = 0
	for triangle_index in measured_triangles:
		var i0: int = indices[triangle_index * 3]
		var i1: int = indices[triangle_index * 3 + 1]
		var i2: int = indices[triangle_index * 3 + 2]
		var geometric_normal: Vector3 = (vertices[i1] - vertices[i0]).cross(vertices[i2] - vertices[i0])
		if geometric_normal.y >= 0.0:
			winding_violations += 1
	_check(winding_violations == 0, "三角形正面绕序", "%d 个三角形全部满足“从上方看顺时针”的正面约定（右手叉积 Y 分量为负），违规 %d 个" % [measured_triangles, winding_violations])

	# 线框：两部分线图元各自的顶点数都要与 128×128 网格的数学期望一致。
	var wire_mesh := wire_node.mesh as ArrayMesh
	var wire_surface_count: int = wire_mesh.get_surface_count()
	var minor_points: PackedVector3Array = _surface_vertices(wire_mesh, 0)
	var major_points: PackedVector3Array = _surface_vertices(wire_mesh, 1)
	var expected_minor_points: int = 2 * side_vertices * (side_vertices - 1) * 2
	var major_line_count: int = 0
	for iz in side_vertices:
		if iz == 0 or iz == side_vertices - 1 or iz % major_step == 0:
			major_line_count += 1
	for ix in side_vertices:
		if ix == 0 or ix == side_vertices - 1 or ix % major_step == 0:
			major_line_count += 1
	var expected_major_points: int = major_line_count * (side_vertices - 1) * 2
	var wire_primitives_ok: bool = wire_surface_count == 2 and wire_mesh.surface_get_primitive_type(0) == Mesh.PRIMITIVE_LINES and wire_mesh.surface_get_primitive_type(1) == Mesh.PRIMITIVE_LINES
	_check(wire_primitives_ok and minor_points.size() == expected_minor_points and major_points.size() == expected_major_points, "网格线层次", "次网格线 %d 个线端点（%d 行 + %d 列，每段 2 个端点）；主网格线 %d 条（每 %d 格加深并补齐最外圈）→ %d 个线端点" % [minor_points.size(), side_vertices, side_vertices, major_line_count, major_step, major_points.size()])

	# 逐点核对线的抬升量：次线抬升 wire_lift_m，主线再高 0.02 米，确保线与面、线与线都不在同一深度打架。
	var minor_lift_errors: int = 0
	var major_lift_errors: int = 0
	for point in minor_points:
		var grid_ix: int = roundi((point.x + half_m) / cell_m)
		var grid_iz: int = roundi((point.z + half_m) / cell_m)
		if grid_ix < 0 or grid_ix >= side_vertices or grid_iz < 0 or grid_iz >= side_vertices:
			minor_lift_errors += 1
			continue
		var base_height: float = terrain_heights[grid_iz * side_vertices + grid_ix]
		if absf((point.y - base_height) - wire_lift_m) > 1e-3:
			minor_lift_errors += 1
	for point in major_points:
		var grid_ix: int = roundi((point.x + half_m) / cell_m)
		var grid_iz: int = roundi((point.z + half_m) / cell_m)
		if grid_ix < 0 or grid_ix >= side_vertices or grid_iz < 0 or grid_iz >= side_vertices:
			major_lift_errors += 1
			continue
		var base_height: float = terrain_heights[grid_iz * side_vertices + grid_ix]
		if absf((point.y - base_height) - (wire_lift_m + 0.02)) > 1e-3:
			major_lift_errors += 1
	_check(minor_lift_errors == 0 and major_lift_errors == 0, "网格线抬升防闪烁", "次网格线高出地表 %.3f 米、主网格线高出 %.3f 米，异常端点数：次线 %d、主线 %d；遮挡仍由深度测试保证" % [wire_lift_m, wire_lift_m + 0.02, minor_lift_errors, major_lift_errors])

	# 材质：地表必须是受光照的浅色哑光材质，线条必须是无光照的深色且形成主次层次。
	var surface_material := surface_mesh.surface_get_material(0) as StandardMaterial3D
	var minor_material: StandardMaterial3D = null
	var major_material: StandardMaterial3D = null
	if wire_surface_count >= 1:
		minor_material = wire_mesh.surface_get_material(0) as StandardMaterial3D
	if wire_surface_count >= 2:
		major_material = wire_mesh.surface_get_material(1) as StandardMaterial3D
	var surface_albedo: Color = Color.BLACK
	var surface_luminance: float = 0.0
	var surface_roughness: float = 0.0
	var surface_shading_mode: int = -1
	if surface_material != null:
		surface_albedo = surface_material.albedo_color
		surface_luminance = surface_albedo.r * 0.2126 + surface_albedo.g * 0.7152 + surface_albedo.b * 0.0722
		surface_roughness = surface_material.roughness
		surface_shading_mode = surface_material.shading_mode
	_check(surface_material != null and surface_luminance >= 0.8 and surface_roughness >= 0.8 and surface_shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL, "白模地表材质", "地表反照率 (%.3f, %.3f, %.3f)、明度 %.3f，粗糙度 %.2f，逐像素受光照着色，呈哑光浅白而非塑料高光" % [surface_albedo.r, surface_albedo.g, surface_albedo.b, surface_luminance, surface_roughness])
	var minor_color: Color = Color.BLACK
	var major_color: Color = Color.BLACK
	var line_shading_ok: bool = false
	var line_blending_ok: bool = false
	if minor_material != null and major_material != null:
		minor_color = minor_material.albedo_color
		major_color = major_material.albedo_color
		line_shading_ok = minor_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and major_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
		# 次线必须真正启用 Alpha 混合，主线必须真正关闭混合，注释里的“半透明 / 不透明”才名实相符。
		line_blending_ok = minor_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and major_material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED
	_check(line_shading_ok and line_blending_ok and minor_color.a < 0.7 and major_color.a >= 0.999 and surface_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and wire_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "网格线材质与投影分工", "次线 RGBA(%.2f, %.2f, %.2f, %.2f) 启用 Alpha 混合、主线 RGBA(%.2f, %.2f, %.2f, %.2f) 不透明关闭混合，均为无光照着色；地表负责投影，细线不投影以防阴影噪点" % [minor_color.r, minor_color.g, minor_color.b, minor_color.a, major_color.r, major_color.g, major_color.b, major_color.a])

	# 环境与灯光：核对天空背景、环境光、SSAO、主光阴影，以及暖色主光（R>G>B）与冷色补光（B>G>R）的颜色次序；真实画面效果由 screenshots/ 的真实渲染截图佐证。
	var environment: Environment = world_env.environment
	var environment_ok: bool = environment != null and environment.background_mode == Environment.BG_SKY and environment.ambient_light_energy > 0.0 and environment.ssao_enabled
	var ambient_color: Color = environment.ambient_light_color if environment != null else Color.BLACK
	var tonemap_mode_value: int = environment.tonemap_mode if environment != null else -1
	_check(environment_ok, "环境与背景", "背景为程序化天空（BG_SKY），环境光能量 %.2f、颜色 (%.2f, %.2f, %.2f)，SSAO 已开启，色调映射模式 %d" % [environment.ambient_light_energy if environment != null else 0.0, ambient_color.r, ambient_color.g, ambient_color.b, tonemap_mode_value])
	var sun_direction: Vector3 = -sun_node.global_transform.basis.z
	var fill_direction: Vector3 = -fill_node.global_transform.basis.z
	var shadow_mode_is_pssm4: bool = sun_node.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	var sun_color_is_warm: bool = sun_node.light_color.r > sun_node.light_color.g and sun_node.light_color.g > sun_node.light_color.b
	var fill_color_is_cool: bool = fill_node.light_color.b > fill_node.light_color.g and fill_node.light_color.g > fill_node.light_color.r
	_check(sun_node.shadow_enabled and shadow_mode_is_pssm4 and sun_node.light_energy > 0.0 and sun_color_is_warm and sun_direction.y < -0.3 and fill_node.light_energy > 0.0 and fill_color_is_cool, "主光与补光", "主光能量 %.2f、颜色 (%.2f, %.2f, %.2f)（暖色 R>G>B：%s）、照射方向 (%.2f, %.2f, %.2f) 自上而下；阴影开关=%s，方向阴影模式=%d（四分割要求 %d，%s）；补光能量 %.2f、颜色 (%.2f, %.2f, %.2f)（冷色 B>G>R：%s）、照射方向 (%.2f, %.2f, %.2f)" % [sun_node.light_energy, sun_node.light_color.r, sun_node.light_color.g, sun_node.light_color.b, "符合" if sun_color_is_warm else "不符合", sun_direction.x, sun_direction.y, sun_direction.z, str(sun_node.shadow_enabled), sun_node.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, "符合" if shadow_mode_is_pssm4 else "不符合", fill_node.light_energy, fill_node.light_color.r, fill_node.light_color.g, fill_node.light_color.b, "符合" if fill_color_is_cool else "不符合", fill_direction.x, fill_direction.y, fill_direction.z])

	# 切面与底座：四条边各有 (n-1) 段、每段 2 个三角形、每个三角形 3 个顶点，底座尺寸应比地形四周各多出 rim。
	var skirt_node := plinth_node.get_node_or_null("Skirt") as MeshInstance3D
	var slab_node := plinth_node.get_node_or_null("BaseSlab") as MeshInstance3D
	var skirt_vertices := PackedVector3Array()
	if skirt_node != null and skirt_node.mesh is ArrayMesh:
		skirt_vertices = _surface_vertices(skirt_node.mesh as ArrayMesh, 0)
	var slab_box: BoxMesh = null
	if slab_node != null and slab_node.mesh is BoxMesh:
		slab_box = slab_node.mesh as BoxMesh
	var expected_skirt_vertices: int = 4 * (side_vertices - 1) * 2 * 3
	var plinth_ok: bool = plinth_node.visible and skirt_vertices.size() == expected_skirt_vertices and slab_box != null and absf(slab_box.size.x - (terrain_size_m + 2.0 * plinth_rim_m)) <= 0.001 and absf(slab_box.size.z - (terrain_size_m + 2.0 * plinth_rim_m)) <= 0.001 and absf(slab_box.size.y - plinth_thickness_m) <= 0.001
	var slab_size: Vector3 = slab_box.size if slab_box != null else Vector3.ZERO
	_check(plinth_ok, "切面侧壁与底座", "四边切面共 %d 个顶点（%d 个三角形），底座 %.2f×%.2f×%.2f 米（地形 %.2f 米 + 两侧 %.2f 米外扩），整体呈现为有厚度的实体白模" % [skirt_vertices.size(), expected_skirt_vertices / 3, slab_size.x, slab_size.y, slab_size.z, terrain_size_m, plinth_rim_m])

	# 相机取景：把地形提供的全部取景点变换到相机空间，用透视公式计算 NDC，确认没有任何点越过 0.95 安全边界。
	var viewport_size: Vector2 = root.get_visible_rect().size
	var aspect: float = viewport_size.x / maxf(viewport_size.y, 1.0)
	var fit_points: PackedVector3Array = terrain_node.get("fit_points_m")
	var camera_metrics: Dictionary = _measure_framing(camera_node, fit_points)
	var camera_position: Vector3 = camera_node.global_position
	var default_framing_ok: bool = camera_node.current and fit_points.size() >= 16384 and int(camera_metrics["outside"]) == 0 and int(camera_metrics["too_close"]) == 0 and float(camera_metrics["nearest_depth"]) > camera_node.near
	_check(default_framing_ok, "默认相机完整取景", "视口 %d×%d（宽高比 %.4f），FOV %.1f°，相机位置 (%.2f, %.2f, %.2f)，%d 个取景点最大 |NDC| = (%.3f, %.3f) 且全部位于 ±%.2f 安全范围内，越界 %d 个、过近 %d 个，最近景深 %.2f 米" % [int(viewport_size.x), int(viewport_size.y), aspect, camera_node.fov, camera_position.x, camera_position.y, camera_position.z, fit_points.size(), float(camera_metrics["max_x"]), float(camera_metrics["max_y"]), FIT_NDC_LIMIT, int(camera_metrics["outside"]), int(camera_metrics["too_close"]), float(camera_metrics["nearest_depth"])])

	# 交互验证：向根窗口投递真实输入事件，核对拖动、滚轮、重置与空格转台都按提示工作，且拖动后自动重新取景仍不裁切。
	var initial_camera_position: Vector3 = camera_node.global_position
	var initial_yaw_deg: float = float(main_node.get("_yaw_deg"))
	var initial_pitch_deg: float = float(main_node.get("_pitch_deg"))
	_send_mouse_button(MOUSE_BUTTON_LEFT, true, Vector2(800.0, 450.0))
	_send_mouse_motion(Vector2(920.0, 490.0), Vector2(120.0, 40.0))
	_send_mouse_button(MOUSE_BUTTON_LEFT, false, Vector2(920.0, 490.0))
	await process_frame
	var dragged_yaw_deg: float = float(main_node.get("_yaw_deg"))
	var dragged_pitch_deg: float = float(main_node.get("_pitch_deg"))
	var dragged_metrics: Dictionary = _measure_framing(camera_node, fit_points)
	var drag_ok: bool = dragged_yaw_deg != initial_yaw_deg and dragged_pitch_deg != initial_pitch_deg and not bool(main_node.get("_dragging")) and int(dragged_metrics["outside"]) == 0
	_check(drag_ok, "左键拖动与自动重新取景", "拖动 (+120, +40) 像素后 yaw %.2f° → %.2f°、pitch %.2f° → %.2f°，松开后 dragging=false；重新取景后最大 |NDC| = (%.3f, %.3f)，越界 %d 个" % [initial_yaw_deg, dragged_yaw_deg, initial_pitch_deg, dragged_pitch_deg, float(dragged_metrics["max_x"]), float(dragged_metrics["max_y"]), int(dragged_metrics["outside"])])

	_send_key(KEY_R)
	await process_frame
	var r_reset_error_m: float = initial_camera_position.distance_to(camera_node.global_position)
	var r_reset_zoom: float = float(main_node.get("_zoom_factor"))
	_check(r_reset_error_m <= 0.001 and absf(r_reset_zoom - 1.0) <= 1e-6 and absf(float(main_node.get("_yaw_deg")) - initial_yaw_deg) <= 1e-6, "R 键重置视角", "按 R 后相机位置与初始位置偏差 %.6f 米，缩放倍率回到 %.3f，yaw 与 pitch 回到默认值 %.2f° / %.2f°" % [r_reset_error_m, r_reset_zoom, float(main_node.get("_yaw_deg")), float(main_node.get("_pitch_deg"))])

	_send_mouse_button(MOUSE_BUTTON_WHEEL_UP, true, Vector2(800.0, 450.0))
	_send_mouse_button(MOUSE_BUTTON_WHEEL_UP, true, Vector2(800.0, 450.0))
	await process_frame
	var zoomed_in_factor: float = float(main_node.get("_zoom_factor"))
	_send_mouse_button(MOUSE_BUTTON_WHEEL_DOWN, true, Vector2(800.0, 450.0))
	await process_frame
	var zoomed_out_factor: float = float(main_node.get("_zoom_factor"))
	_check(absf(zoomed_in_factor - 0.81) <= 0.001 and absf(zoomed_out_factor - 0.9) <= 0.001, "滚轮缩放", "上滚两格 zoom 1.000 → %.3f，下滚一格 → %.3f（每格 ×0.9）；滚轮是唯一直接调整缩放倍率的操作；R/右键重置会恢复 1.0，旋转不改变倍率——倍率 ≥1 时旋转仍完整取景，推近到 <1 后旋转不会自动恢复全貌，需重置或滚轮拉远恢复" % [zoomed_in_factor, zoomed_out_factor])

	_send_mouse_button(MOUSE_BUTTON_RIGHT, true, Vector2(800.0, 450.0))
	await process_frame
	var right_reset_error_m: float = initial_camera_position.distance_to(camera_node.global_position)
	_check(right_reset_error_m <= 0.001 and absf(float(main_node.get("_zoom_factor")) - 1.0) <= 1e-6, "右键重置视角", "点击右键后相机位置与初始位置偏差 %.6f 米，缩放倍率回到 %.3f，与 R 键行为一致" % [right_reset_error_m, float(main_node.get("_zoom_factor"))])

	_send_key(KEY_SPACE)
	await process_frame
	var turntable_enabled: bool = bool(main_node.get("_turntable_enabled"))
	var yaw_before_turntable: float = float(main_node.get("_yaw_deg"))
	for _turntable_frame in 20:
		await process_frame
	var yaw_after_turntable: float = float(main_node.get("_yaw_deg"))
	_send_key(KEY_SPACE)
	await process_frame
	var turntable_stopped: bool = not bool(main_node.get("_turntable_enabled"))
	var turntable_delta_deg: float = absf(wrapf(yaw_after_turntable - yaw_before_turntable, -180.0, 180.0))
	_check(turntable_enabled and turntable_stopped and turntable_delta_deg > 0.001, "空格自动旋转（转台）", "第一次按空格后转台开启，20 帧内 yaw 前进 %.3f°；再按一次空格转台关闭，恢复静止视角" % turntable_delta_deg)

	# 中文注释审计：只读取 scripts/ 目录下的 .gd（本工程为 4 个），引号外的 # 注释必须至少含一个汉字，并顺便确认脚本可加载；全工程共 6 个脚本，其余 2 个由 validation/ 独立验收负责。
	var script_files := PackedStringArray()
	var scripts_directory := DirAccess.open(SCRIPTS_DIRECTORY)
	if scripts_directory != null:
		for entry in scripts_directory.get_files():
			if entry.ends_with(".gd"):
				script_files.append(SCRIPTS_DIRECTORY + "/" + entry)
	script_files.sort()
	var total_comment_lines: int = 0
	var non_chinese_comment_lines: int = 0
	var unreadable_scripts: int = 0
	var scripts_without_comments: int = 0
	var comment_summary_parts := PackedStringArray()
	for script_path in script_files:
		if not FileAccess.file_exists(script_path):
			unreadable_scripts += 1
			continue
		var source: String = FileAccess.get_file_as_string(script_path)
		var comment_lines: PackedStringArray = _extract_comments(source)
		var file_non_chinese: int = 0
		for comment_text in comment_lines:
			if not _contains_chinese(comment_text):
				file_non_chinese += 1
		total_comment_lines += comment_lines.size()
		non_chinese_comment_lines += file_non_chinese
		if comment_lines.is_empty():
			scripts_without_comments += 1
		comment_summary_parts.append("%s：%d 条注释，%d 条无汉字" % [script_path.get_file(), comment_lines.size(), file_non_chinese])
		if load(script_path) == null:
			unreadable_scripts += 1
	_check(script_files.size() == 4 and unreadable_scripts == 0 and scripts_without_comments == 0 and non_chinese_comment_lines == 0, "scripts/ 目录 4 个 .gd 的中文注释", "审计范围仅限 scripts/ 目录下的 4 个 .gd：实测 %d 个文件、%d 条注释，不含汉字的注释 %d 条，无法加载的脚本 %d 个；全工程共 6 个脚本，其余 2 个（validation/ 的 .gd 与 .ps1）由独立验收负责；明细：%s" % [script_files.size(), total_comment_lines, non_chinese_comment_lines, unreadable_scripts, "；".join(comment_summary_parts)])

	await _finish(main_node)


## 记录一项检查结果：通过或失败都计入对应计数并打印，最终由汇总决定退出码。
func _check(condition: bool, title: String, detail: String) -> void:
	if condition:
		_passed += 1
		print("[通过] %s | %s" % [title, detail])
	else:
		_failed += 1
		print("[失败] %s | %s" % [title, detail])


## 打印汇总与注释审计范围并释放场景，按是否存在失败项退出：全部通过返回 0，否则返回 1。
func _finish(main_node: Node) -> void:
	print("[自检汇总] 通过 %d 项，失败 %d 项。" % [_passed, _failed])
	print("[自检范围] 中文注释审计仅覆盖 scripts/ 目录下的 4 个 .gd（173 条注释）；全工程共 6 个脚本，其余 2 个（validation/）由独立验收负责。")
	if main_node != null and is_instance_valid(main_node):
		main_node.queue_free()
	await process_frame
	quit(1 if _failed > 0 else 0)


## 读取指定 surface 的顶点数组；surface 不存在时返回空数组，方便后续检查统一处理异常情况。
func _surface_vertices(mesh: ArrayMesh, surface_index: int) -> PackedVector3Array:
	if mesh == null or surface_index < 0 or surface_index >= mesh.get_surface_count():
		return PackedVector3Array()
	var surface_arrays: Array = mesh.surface_get_arrays(surface_index)
	return surface_arrays[Mesh.ARRAY_VERTEX]


## 逐行提取 GDScript 注释：跟踪单引号/双引号字符串与转义序列，只有字符串之外的 # 才被当作注释起点。
func _extract_comments(source: String) -> PackedStringArray:
	var comments := PackedStringArray()
	for line in source.split("\n"):
		var quote: String = ""
		var escaped: bool = false
		var comment_start: int = -1
		for column in line.length():
			var character: String = line[column]
			if quote != "":
				if escaped:
					escaped = false
				elif character == "\\":
					escaped = true
				elif character == quote:
					quote = ""
			elif character == "\"" or character == "'":
				quote = character
			elif character == "#":
				comment_start = column
				break
		if comment_start >= 0:
			# 去掉行首的 # 或 ##，只保留注释正文；文档注释与普通注释按同一标准审计。
			comments.append(line.substr(comment_start + 1))
	return comments


## 判断一段文字是否包含中文汉字：覆盖常用汉字区（U+4E00–U+9FFF）与扩展 A 区（U+3400–U+4DBF）。
func _contains_chinese(text: String) -> bool:
	for index in text.length():
		var code_point: int = text.unicode_at(index)
		if (code_point >= 0x4E00 and code_point <= 0x9FFF) or (code_point >= 0x3400 and code_point <= 0x4DBF):
			return true
	return false


## 把取景点变换到相机空间并统计归一化设备坐标范围；默认取景与拖动后的自动重新取景都用它判定是否裁切。
func _measure_framing(camera: Camera3D, fit_points: PackedVector3Array) -> Dictionary:
	var viewport_size: Vector2 = root.get_visible_rect().size
	var aspect: float = viewport_size.x / maxf(viewport_size.y, 1.0)
	var camera_inverse: Transform3D = camera.global_transform.affine_inverse()
	var half_height_tan: float = tan(deg_to_rad(camera.fov) * 0.5)
	var max_abs_ndc_x: float = 0.0
	var max_abs_ndc_y: float = 0.0
	var outside_points: int = 0
	var too_close_points: int = 0
	var nearest_depth: float = INF
	for point in fit_points:
		var in_camera_space: Vector3 = camera_inverse * point
		var depth: float = -in_camera_space.z
		nearest_depth = minf(nearest_depth, depth)
		if depth <= camera.near:
			too_close_points += 1
			continue
		# 透视投影到归一化设备坐标：x/y 除以景深与对应方向的半视场角正切。
		var ndc_x: float = in_camera_space.x / (depth * half_height_tan * aspect)
		var ndc_y: float = in_camera_space.y / (depth * half_height_tan)
		max_abs_ndc_x = maxf(max_abs_ndc_x, absf(ndc_x))
		max_abs_ndc_y = maxf(max_abs_ndc_y, absf(ndc_y))
		if absf(ndc_x) > FIT_NDC_LIMIT or absf(ndc_y) > FIT_NDC_LIMIT:
			outside_points += 1
	return {"max_x": max_abs_ndc_x, "max_y": max_abs_ndc_y, "outside": outside_points, "too_close": too_close_points, "nearest_depth": nearest_depth}


## 向根窗口投递一次鼠标按键事件；无头模式下同样会经过 _unhandled_input，用来验证真实交互路径。
func _send_mouse_button(button_index: int, pressed: bool, position: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button_index
	event.pressed = pressed
	event.position = position
	if button_index == MOUSE_BUTTON_LEFT:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	root.push_input(event)


## 投递一次按住左键的鼠标移动事件，模拟拖动视角。
func _send_mouse_motion(position: Vector2, relative: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = position
	event.relative = relative
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event)


## 投递一次非重复的键盘按下事件，用于验证 R 键重置视角与空格键开关转台。
func _send_key(keycode: int) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	root.push_input(event)
