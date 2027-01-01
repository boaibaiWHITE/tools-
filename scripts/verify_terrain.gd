extends SceneTree
## 无头自检脚本 v2：不依赖真实显卡，在 --headless 下加载主场景，逐项核对 128×128 柏林噪声网格、高度格点与范围、
## 连通的透明青色湖泊水体、负高度底座/切面、种子系统、日照滑杆、稳定拖动与性能热路径、控制面板布局与交互，
## 并审计 scripts/ 目录下全部 .gd 的中文注释；所有检查都做真实断言并用退出码给出结论。
## 运行方式（在工程目录下执行）：godot --headless --path . --script res://scripts/verify_terrain.gd
## 退出码 0 表示全部检查通过，1 表示至少一项失败；注释审计只覆盖 scripts/ 目录（本工程 6 个 .gd），其余脚本由 validation/ 独立验收负责。

## 被测主场景的工程内路径。
const MAIN_SCENE_PATH: String = "res://scenes/main.tscn"
## 中文注释审计只扫描 scripts/ 目录；validation/ 等目录的脚本由独立验收负责，不在本自检声明范围内。
const SCRIPTS_DIRECTORY: String = "res://scripts"
## scripts/ 目录下应有的 .gd 数量（benchmark_performance、capture_screenshot、control_panel、main、terrain_generator、verify_terrain 共 6 个）。
const EXPECTED_SCRIPTS_IN_SCOPE: int = 6
## 无头模式下先把窗口设成工程默认分辨率，让界面布局与相机取景检查与真实 1600×900 窗口一致。
const DESIGN_WINDOW_SIZE := Vector2i(1600, 900)
## 额外验证的 16:9 小窗口尺寸：控制面板与提示条必须不溢出、不遮挡，地形仍完整取景。
const SMALL_WINDOW_SIZE := Vector2i(1280, 720)
## 逐顶点复算噪声并重新量化时允许的最大高度误差（米），只留给浮点运算误差。
const HEIGHT_TOLERANCE_M: float = 0.0002
## 法线长度与单位长度的允许误差。
const NORMAL_TOLERANCE: float = 0.0005
## 取景检查允许的 NDC 越界容差：全部取景采样点必须落在内容区中心 ± 半宽高之内。
const FIT_EPSILON_NDC: float = 0.0015
## 拖动热路径的防退化门槛（毫秒）：旧版逐帧重算的基线为秒级（本机约 7–12 秒，随环境负载波动），400 次 motion 事件在锁定取景的新实现中只累积向量、远低于 250 ms；该门槛只用于防止量级退化，不作为性能评分，正式性能证据见 benchmark_performance.gd 与 QA 报告。
const DRAG_EVENT_COUNT: int = 400
const DRAG_BUDGET_MS: float = 250.0

## 通过的检查项数量。
var _passed: int = 0
## 失败的检查项数量。
var _failed: int = 0


func _initialize() -> void:
	# 场景树主循环初始化阶段不能直接等待帧信号，因此把自检流程推迟到下一帧执行。
	_run.call_deferred()


func _run() -> void:
	# 固定视口尺寸：无头驱动也支持修改窗口尺寸，这样界面布局与相机取景的宽高比与正常运行时一致。
	root.size = DESIGN_WINDOW_SIZE
	await process_frame
	var packed_scene := load(MAIN_SCENE_PATH) as PackedScene
	if packed_scene == null:
		printerr("[自检] 无法加载主场景：%s" % MAIN_SCENE_PATH)
		quit(1)
		return
	var main_node := packed_scene.instantiate()
	root.add_child(main_node)
	# 等几帧，保证 Terrain 已生成网格/底座/水体、ControlPanel 已建好控件并完成布局、Main 已连接信号并应用默认视角。
	for _settle_frame in 4:
		await process_frame

	# ==================== 一、节点与界面结构 ====================
	var terrain: Node = main_node.get_node_or_null("Terrain")
	var camera: Camera3D = main_node.get_node_or_null("Camera3D") as Camera3D
	var sun: DirectionalLight3D = main_node.get_node_or_null("Sun") as DirectionalLight3D
	var fill_light: DirectionalLight3D = main_node.get_node_or_null("FillLight") as DirectionalLight3D
	var world_env: WorldEnvironment = main_node.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var ui_layer: CanvasLayer = main_node.get_node_or_null("UI") as CanvasLayer
	var hint_area: Control = main_node.get_node_or_null("UI/HintArea") as Control
	var hint_panel: PanelContainer = main_node.get_node_or_null("UI/HintArea/HintPanel") as PanelContainer
	var hint_label: Label = main_node.get_node_or_null("UI/HintArea/HintPanel/HintLabel") as Label
	var panel: Node = main_node.get_node_or_null("UI/PanelArea/ControlPanel")
	var base_nodes_ready: bool = terrain != null and camera != null and sun != null and fill_light != null and world_env != null and ui_layer != null and panel != null and hint_area != null and hint_panel != null and hint_label != null
	_check(base_nodes_ready, "场景与界面节点", "Terrain / Camera3D / Sun / FillLight / WorldEnvironment / UI / PanelArea/ControlPanel / HintArea/HintLabel 均存在")
	if not base_nodes_ready:
		await _finish(main_node)
		return

	var seed_spin: SpinBox = panel.find_child("SeedSpin", true, false) as SpinBox
	var random_button: Button = panel.find_child("RandomSeedButton", true, false) as Button
	var max_height_spin: SpinBox = panel.find_child("MaxHeightSpin", true, false) as SpinBox
	var min_height_spin: SpinBox = panel.find_child("MinHeightSpin", true, false) as SpinBox
	var interval_spin: SpinBox = panel.find_child("IntervalSpin", true, false) as SpinBox
	var apply_height_button: Button = panel.find_child("ApplyHeightButton", true, false) as Button
	var sun_strength_slider: HSlider = panel.find_child("SunStrengthSlider", true, false) as HSlider
	var sun_elevation_slider: HSlider = panel.find_child("SunElevationSlider", true, false) as HSlider
	var sun_azimuth_slider: HSlider = panel.find_child("SunAzimuthSlider", true, false) as HSlider
	var sun_strength_value: Label = panel.find_child("SunStrengthValue", true, false) as Label
	var sun_elevation_value: Label = panel.find_child("SunElevationValue", true, false) as Label
	var sun_azimuth_value: Label = panel.find_child("SunAzimuthValue", true, false) as Label
	var seed_status_label: Label = panel.find_child("SeedStatusLabel", true, false) as Label
	var height_status_label: Label = panel.find_child("HeightStatusLabel", true, false) as Label
	var water_status_label: Label = panel.find_child("WaterStatusLabel", true, false) as Label
	var collapse_button: Button = panel.find_child("CollapseButton", true, false) as Button
	var title_label: Label = panel.find_child("TitleLabel", true, false) as Label
	var controls_ready: bool = seed_spin != null and random_button != null and max_height_spin != null and min_height_spin != null and interval_spin != null and apply_height_button != null and sun_strength_slider != null and sun_elevation_slider != null and sun_azimuth_slider != null and sun_strength_value != null and sun_elevation_value != null and sun_azimuth_value != null and seed_status_label != null and height_status_label != null and water_status_label != null and collapse_button != null and title_label != null
	_check(controls_ready, "中文控制面板控件", "种子输入/随机种子按钮/三个高度输入/应用高度按钮/三组日照滑杆与数值标签/状态标签/折叠按钮/标题均已就位")
	if not controls_ready:
		await _finish(main_node)
		return
	_check(_contains_chinese(hint_label.text) and hint_label.text.contains("R/右键：重置视角") and hint_label.text.contains("空格：自动旋转") and hint_label.text.contains("Esc：退出") and _contains_chinese(title_label.text), "中文操作提示与面板标题", "提示条：“%s”；面板标题：“%s”" % [hint_label.text, title_label.text])

	# 初始 UI 必须与场景实际状态一致：种子取自 Terrain.noise_seed，高度输入取自 Terrain 导出参数，日照滑杆由 Sun 的能量与旋转反推。
	var terrain_default_seed: int = int(terrain.get("noise_seed"))
	var sun_initial_elevation: float = -rad_to_deg(sun.rotation.x)
	var sun_initial_azimuth: float = wrapf(rad_to_deg(sun.rotation.y), 0.0, 360.0)
	var seed_init_ok: bool = int(round(seed_spin.value)) == terrain_default_seed and seed_spin.get_line_edit().text.strip_edges() == str(terrain_default_seed)
	var height_inputs_init_ok: bool = is_equal_approx(max_height_spin.value, 11.0) and is_equal_approx(min_height_spin.value, -4.0) and is_equal_approx(interval_spin.value, 1.0) and is_equal_approx(float(terrain.get("max_height_m")), 11.0) and is_equal_approx(float(terrain.get("min_height_m")), -4.0) and int(terrain.get("height_interval")) == 1
	var sun_sliders_init_ok: bool = is_equal_approx(sun_strength_slider.value, 1.5) and is_equal_approx(sun_elevation_slider.value, 40.0) and is_equal_approx(sun_azimuth_slider.value, 312.0)
	var sun_scene_init_ok: bool = is_equal_approx(sun.light_energy, 1.5) and is_equal_approx(sun_initial_elevation, 40.0) and absf(wrapf(sun_initial_azimuth - 312.0, -180.0, 180.0)) <= 0.01
	var sun_labels_init_ok: bool = sun_strength_value.text == "1.50" and sun_elevation_value.text == "40°" and sun_azimuth_value.text == "312°"
	_check(seed_init_ok and height_inputs_init_ok and sun_sliders_init_ok and sun_scene_init_ok and sun_labels_init_ok, "初始 UI 数值与场景一致", "种子 %d；高度输入 %.1f / %.1f / 间隔 %d；日照滑杆 %.2f / %.0f° / %.0f°，标签 %s/%s/%s；Sun 实际能量 %.2f、仰角 %.0f°、方向角 %.0f°（场景 -48° 等价 312°）" % [terrain_default_seed, max_height_spin.value, min_height_spin.value, int(round(interval_spin.value)), sun_strength_slider.value, sun_elevation_slider.value, sun_azimuth_slider.value, sun_strength_value.text, sun_elevation_value.text, sun_azimuth_value.text, sun.light_energy, sun_initial_elevation, wrapf(sun_initial_azimuth, 0.0, 360.0)])
	_check(not bool(panel.call("is_collapsed")) and _contains_chinese(seed_status_label.text) and _contains_chinese(height_status_label.text) and _contains_chinese(water_status_label.text), "面板默认展开与中文状态", "默认展开；状态标签：种子“%s”｜高度“%s”｜水体“%s”" % [seed_status_label.text, height_status_label.text, water_status_label.text])

	# ==================== 二、网格、噪声与高度格点 ====================
	var side_vertices: int = int(terrain.get("grid_vertices_per_side"))
	var terrain_size_m: float = float(terrain.get("terrain_size_m"))
	var half_m: float = terrain_size_m * 0.5
	var cell_m: float = terrain_size_m / float(side_vertices - 1)
	var wire_lift_m: float = float(terrain.get("wire_lift_m"))
	var major_step: int = int(terrain.get("major_grid_step"))
	var plinth_rim_m: float = float(terrain.get("plinth_rim_m"))
	var plinth_thickness_m: float = float(terrain.get("plinth_thickness_m"))
	var water_margin_m: float = float(terrain.get("water_bottom_margin_m"))
	var surface_node: MeshInstance3D = terrain.get("surface_instance") as MeshInstance3D
	var wire_node: MeshInstance3D = terrain.get("wire_instance") as MeshInstance3D
	var plinth_node: Node3D = terrain.get("plinth_root") as Node3D
	var water_root: Node3D = terrain.get("water_root") as Node3D
	var fit_points: PackedVector3Array = terrain.get("fit_points_m")
	var surface_mesh: ArrayMesh = surface_node.mesh as ArrayMesh
	var surface_arrays: Array = surface_mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = surface_arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = surface_arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = surface_arrays[Mesh.ARRAY_INDEX]
	var terrain_heights: PackedFloat32Array = (terrain.get("heights_m") as PackedFloat32Array).duplicate()
	var measured_triangles: int = indices.size() / 3
	var expected_quads: int = (side_vertices - 1) * (side_vertices - 1)

	_check(side_vertices == 128 and vertices.size() == 16384 and surface_mesh.get_surface_count() == 1 and surface_mesh.surface_get_primitive_type(0) == Mesh.PRIMITIVE_TRIANGLES, "128×128 三角网格", "每边顶点数 %d，实测顶点 %d 个（期望 16,384），地表为唯一的三角面 surface" % [side_vertices, vertices.size()])
	_check(measured_triangles == expected_quads * 2 and measured_triangles == 32258 and indices.size() == 96774, "127×127 单元格与三角形数量", "索引 %d 个 → 三角形 %d 个（= 16,129 个单元格 × 2）" % [indices.size(), measured_triangles])
	var grid_mismatches: int = 0
	var index_mismatches: int = 0
	var index_cursor: int = 0
	for iz in side_vertices:
		for ix in side_vertices:
			var grid_index: int = iz * side_vertices + ix
			if absf(vertices[grid_index].x - (-half_m + float(ix) * cell_m)) > 1e-4 or absf(vertices[grid_index].z - (-half_m + float(iz) * cell_m)) > 1e-4:
				grid_mismatches += 1
	for iz in side_vertices - 1:
		for ix in side_vertices - 1:
			var corner: int = iz * side_vertices + ix
			# 期望索引：a→b→c 与 a→c→d；a 为左上、b 为右上、c 为右下、d 为左下，俯视时均为顺时针正面。
			var expected_indices := PackedInt32Array([corner, corner + 1, corner + side_vertices + 1, corner, corner + side_vertices + 1, corner + side_vertices])
			for offset in 6:
				if indices[index_cursor + offset] != expected_indices[offset]:
					index_mismatches += 1
			index_cursor += 6
	_check(grid_mismatches == 0 and index_mismatches == 0, "顶点排布与四边形拆分", "16,384 个顶点全部落在 %.2f 米等距方格上（间距 %.4f 米），16,129 个单元格拆分偏差 %d 处，顶点错位 %d 个" % [terrain_size_m, cell_m, index_mismatches, grid_mismatches])

	var reference_noise := _build_reference_noise(terrain)
	_check(int(terrain.get("noise_type_used")) == FastNoiseLite.TYPE_PERLIN and reference_noise.noise_type == FastNoiseLite.TYPE_PERLIN, "柏林噪声类型", "FastNoiseLite.noise_type = TYPE_PERLIN（枚举值 %d），FRACTAL_FBM × %d 层，种子 %d，频率 %.3f /米" % [int(terrain.get("noise_type_used")), reference_noise.fractal_octaves, reference_noise.seed, reference_noise.frequency])

	var default_interval: int = int(terrain.get("height_interval"))
	var default_requested_min: float = minf(float(terrain.get("min_height_m")), float(terrain.get("max_height_m")))
	var default_requested_max: float = maxf(float(terrain.get("min_height_m")), float(terrain.get("max_height_m")))
	var default_levels: PackedFloat32Array = (terrain.get("available_levels_m") as PackedFloat32Array).duplicate()
	var independent_levels: PackedFloat32Array = _independent_levels(default_requested_min, default_requested_max, default_interval)
	var levels_match: bool = independent_levels.size() == default_levels.size()
	if levels_match:
		for level_index in default_levels.size():
			if absf(default_levels[level_index] - independent_levels[level_index]) > 1e-4:
				levels_match = false
	var relabeled_expected: Dictionary = _quantized_heights_from_noise(vertices, reference_noise, independent_levels)
	var noise_match_ok: bool = levels_match and int(relabeled_expected["mismatches"]) == 0 and absf(float(relabeled_expected["raw_min"]) - float(terrain.get("raw_noise_min"))) <= 1e-5 and absf(float(relabeled_expected["raw_max"]) - float(terrain.get("raw_noise_max"))) <= 1e-5
	_check(noise_match_ok, "柏林采样 → 格点量化逐顶点复算", "独立重采样 16,384 个点（原始范围 %.4f ~ %.4f），按 %d 个格点四舍五入量化后与网格顶点 Y 最大偏差 %.7f 米，超差顶点 %d 个" % [float(relabeled_expected["raw_min"]), float(relabeled_expected["raw_max"]), independent_levels.size(), float(relabeled_expected["max_dev"]), int(relabeled_expected["mismatches"])])

	var height_grid_stats: Dictionary = _measure_heights(vertices, terrain_heights, water_level_m_of(terrain))
	var default_lattice_violations: int = 0
	var default_out_of_range: int = 0
	for grid_index in vertices.size():
		var vertex_height: float = vertices[grid_index].y
		if not _is_on_lattice(vertex_height, default_interval):
			default_lattice_violations += 1
		if vertex_height < default_requested_min - 1e-4 or vertex_height > default_requested_max + 1e-4:
			default_out_of_range += 1
	var default_min_negative: bool = float(terrain.get("effective_min_height_m")) < 0.0 and float(terrain.get("effective_max_height_m")) > 0.0
	var default_range_ok: bool = is_equal_approx(float(terrain.get("effective_min_height_m")), -4.0) and is_equal_approx(float(terrain.get("effective_max_height_m")), 11.0) and default_levels.size() == 16
	_check(default_range_ok and default_min_negative and default_lattice_violations == 0 and default_out_of_range == 0 and int(height_grid_stats["height_array_mismatches"]) == 0, "默认高度格点、范围与数组一致性", "格点 %s；实测高度 %.3f ~ %.3f 米（均值 %.3f、标准差 %.3f），全部在 [-4, 11] 内且符合 1+k×1（违规 %d、越界 %d）；heights_m 与网格逐项最大差 %.7f 米、不一致 %d 项；负高度顶点 %d 个" % [str(default_levels), float(height_grid_stats["measured_min"]), float(height_grid_stats["measured_max"]), float(height_grid_stats["measured_mean"]), float(height_grid_stats["measured_std"]), default_lattice_violations, default_out_of_range, float(height_grid_stats["max_array_delta"]), int(height_grid_stats["height_array_mismatches"]), int(height_grid_stats["negative_count"])])
	_check(_contains_chinese(String(terrain.get("height_settings_note"))) and _contains_chinese(height_status_label.text) and height_status_label.text.contains("-4") and height_status_label.text.contains("11"), "高度状态说明与实际生效范围", "地形说明：“%s”；UI 高度状态：“%s”" % [String(terrain.get("height_settings_note")), height_status_label.text])

	# 顶点法线与三角形正面绕序。
	var bad_length_normals: int = 0
	var non_upward_normals: int = 0
	var min_normal_y: float = INF
	for grid_index in normals.size():
		if absf(normals[grid_index].length() - 1.0) > NORMAL_TOLERANCE:
			bad_length_normals += 1
		min_normal_y = minf(min_normal_y, normals[grid_index].y)
		if normals[grid_index].y <= 0.0:
			non_upward_normals += 1
	_check(normals.size() == vertices.size() and bad_length_normals == 0 and non_upward_normals == 0, "顶点法线", "%d 个法线全部为单位向量且朝上（最小 Y 分量 %.4f），长度异常 %d 个、非朝上 %d 个" % [normals.size(), min_normal_y, bad_length_normals, non_upward_normals])
	var winding_violations: int = 0
	for triangle_index in measured_triangles:
		var i0: int = indices[triangle_index * 3]
		var i1: int = indices[triangle_index * 3 + 1]
		var i2: int = indices[triangle_index * 3 + 2]
		var geometric_normal: Vector3 = (vertices[i1] - vertices[i0]).cross(vertices[i2] - vertices[i0])
		# Godot 以顺时针绕序为正面：俯视时顺时针三角形的右手叉积法线朝下（Y 分量为负），因此要求全部为负。
		if geometric_normal.y >= 0.0:
			winding_violations += 1
	_check(winding_violations == 0, "三角形正面绕序", "%d 个三角形全部满足“从上方看顺时针”的正面约定，违规 %d 个" % [measured_triangles, winding_violations])

	# 次/主网格线的端点数量与垂直抬升量（重点检查负高度区域同样正确抬升）。
	var wire_mesh: ArrayMesh = wire_node.mesh as ArrayMesh
	var wire_surface_count: int = wire_mesh.get_surface_count()
	var minor_points: PackedVector3Array = _surface_vertices(wire_mesh, 0)
	var major_points: PackedVector3Array = _surface_vertices(wire_mesh, 1)
	var major_line_count: int = 0
	for iz in side_vertices:
		if iz == 0 or iz == side_vertices - 1 or iz % major_step == 0:
			major_line_count += 1
	for ix in side_vertices:
		if ix == 0 or ix == side_vertices - 1 or ix % major_step == 0:
			major_line_count += 1
	var expected_minor_points: int = 2 * side_vertices * (side_vertices - 1) * 2
	var expected_major_points: int = major_line_count * (side_vertices - 1) * 2
	var wire_primitive_ok: bool = wire_surface_count == 2 and wire_mesh.surface_get_primitive_type(0) == Mesh.PRIMITIVE_LINES and wire_mesh.surface_get_primitive_type(1) == Mesh.PRIMITIVE_LINES
	_check(wire_primitive_ok and minor_points.size() == expected_minor_points and major_points.size() == expected_major_points, "网格线层次", "次网格线 %d 个线端点（%d 行 + %d 列）；主网格线 %d 条（每 %d 格加深并补齐最外圈）→ %d 个线端点" % [minor_points.size(), side_vertices, side_vertices, major_line_count, major_step, major_points.size()])
	var minor_lift_errors: int = 0
	var major_lift_errors: int = 0
	for point in minor_points:
		var point_ix: int = roundi((point.x + half_m) / cell_m)
		var point_iz: int = roundi((point.z + half_m) / cell_m)
		if point_ix < 0 or point_ix >= side_vertices or point_iz < 0 or point_iz >= side_vertices:
			minor_lift_errors += 1
			continue
		if absf((point.y - terrain_heights[point_iz * side_vertices + point_ix]) - wire_lift_m) > 1e-3:
			minor_lift_errors += 1
	for point in major_points:
		var point_ix_major: int = roundi((point.x + half_m) / cell_m)
		var point_iz_major: int = roundi((point.z + half_m) / cell_m)
		if point_ix_major < 0 or point_ix_major >= side_vertices or point_iz_major < 0 or point_iz_major >= side_vertices:
			major_lift_errors += 1
			continue
		if absf((point.y - terrain_heights[point_iz_major * side_vertices + point_ix_major]) - (wire_lift_m + 0.02)) > 1e-3:
			major_lift_errors += 1
	_check(minor_lift_errors == 0 and major_lift_errors == 0, "网格线抬升（含负高度区域）", "次网格线高出地表 %.3f 米、主网格线高出 %.3f 米，异常端点数：次线 %d、主线 %d" % [wire_lift_m, wire_lift_m + 0.02, minor_lift_errors, major_lift_errors])

	# ==================== 三、材质、环境、灯光与切面底座 ====================
	var surface_material := surface_mesh.surface_get_material(0) as StandardMaterial3D
	var minor_material: StandardMaterial3D = null
	var major_material: StandardMaterial3D = null
	if wire_surface_count >= 1:
		minor_material = wire_mesh.surface_get_material(0) as StandardMaterial3D
	if wire_surface_count >= 2:
		major_material = wire_mesh.surface_get_material(1) as StandardMaterial3D
	var surface_albedo: Color = surface_material.albedo_color if surface_material != null else Color.BLACK
	var surface_luminance: float = surface_albedo.r * 0.2126 + surface_albedo.g * 0.7152 + surface_albedo.b * 0.0722
	_check(surface_material != null and surface_luminance >= 0.8 and surface_material.roughness >= 0.8 and surface_material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL, "白模地表材质", "地表反照率 (%.3f, %.3f, %.3f)、明度 %.3f，粗糙度 %.2f，逐像素受光照着色，呈哑光浅白" % [surface_albedo.r, surface_albedo.g, surface_albedo.b, surface_luminance, surface_material.roughness if surface_material != null else 0.0])
	var minor_color: Color = minor_material.albedo_color if minor_material != null else Color.BLACK
	var major_color: Color = major_material.albedo_color if major_material != null else Color.BLACK
	var line_ok: bool = minor_material != null and major_material != null and minor_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and major_material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and minor_material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and major_material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED and minor_color.a < 0.7 and major_color.a >= 0.999 and surface_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and wire_node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_check(line_ok, "网格线材质与投影分工", "次线 RGBA(%.2f, %.2f, %.2f, %.2f) 启用 Alpha 混合、主线 RGBA(%.2f, %.2f, %.2f, %.2f) 不透明关闭混合，均为无光照着色；地表投影，细线不投影" % [minor_color.r, minor_color.g, minor_color.b, minor_color.a, major_color.r, major_color.g, major_color.b, major_color.a])

	var environment: Environment = world_env.environment
	var ambient_color: Color = environment.ambient_light_color if environment != null else Color.BLACK
	_check(environment != null and environment.background_mode == Environment.BG_SKY and environment.ambient_light_energy > 0.0 and environment.ssao_enabled, "环境与背景", "背景为程序化天空（BG_SKY），环境光能量 %.2f、颜色 (%.2f, %.2f, %.2f)，SSAO 已开启，色调映射模式 %d" % [environment.ambient_light_energy if environment != null else 0.0, ambient_color.r, ambient_color.g, ambient_color.b, environment.tonemap_mode if environment != null else -1])
	var sun_direction: Vector3 = -sun.global_transform.basis.z
	var fill_direction: Vector3 = -fill_light.global_transform.basis.z
	var shadow_mode_is_pssm4: bool = sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	var sun_color_is_warm: bool = sun.light_color.r > sun.light_color.g and sun.light_color.g > sun.light_color.b
	var fill_color_is_cool: bool = fill_light.light_color.b > fill_light.light_color.g and fill_light.light_color.g > fill_light.light_color.r
	_check(sun.shadow_enabled and shadow_mode_is_pssm4 and sun.light_energy > 0.0 and sun_color_is_warm and sun_direction.y < -0.3 and fill_light.light_energy > 0.0 and fill_color_is_cool, "主光与补光", "主光能量 %.2f、颜色 (%.2f, %.2f, %.2f)（暖色 R>G>B：%s）、照射方向 (%.2f, %.2f, %.2f)；阴影开关=%s，方向阴影模式=%d（四分割要求 %d，%s）；补光能量 %.2f、颜色 (%.2f, %.2f, %.2f)（冷色 B>G>R：%s）" % [sun.light_energy, sun.light_color.r, sun.light_color.g, sun.light_color.b, "符合" if sun_color_is_warm else "不符合", sun_direction.x, sun_direction.y, sun_direction.z, str(sun.shadow_enabled), sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, "符合" if shadow_mode_is_pssm4 else "不符合", fill_light.light_energy, fill_light.light_color.r, fill_light.light_color.g, fill_light.light_color.b, "符合" if fill_color_is_cool else "不符合"])

	# 切面与底座必须随负高度下移：底座顶面 = base_top_y_m = min(0, 实测最低高度)，切面底面与底座顶面齐平，底座方盒顶面也在同一高度。
	var base_top_y: float = float(terrain.get("base_top_y_m"))
	var expected_base_top: float = minf(0.0, float(terrain.get("height_min_m")))
	var skirt_node: MeshInstance3D = null
	var slab_node: MeshInstance3D = null
	if plinth_node != null:
		skirt_node = plinth_node.get_node_or_null("Skirt") as MeshInstance3D
		slab_node = plinth_node.get_node_or_null("BaseSlab") as MeshInstance3D
	var skirt_vertices := PackedVector3Array()
	if skirt_node != null and skirt_node.mesh is ArrayMesh:
		skirt_vertices = _surface_vertices(skirt_node.mesh as ArrayMesh, 0)
	var slab_box: BoxMesh = slab_node.mesh as BoxMesh if slab_node != null and slab_node.mesh is BoxMesh else null
	var skirt_min_y: float = INF
	var skirt_max_y: float = -INF
	for skirt_point in skirt_vertices:
		skirt_min_y = minf(skirt_min_y, skirt_point.y)
		skirt_max_y = maxf(skirt_max_y, skirt_point.y)
	var slab_top_y: float = INF
	var slab_bottom_y: float = -INF
	if slab_box != null and slab_node != null:
		slab_top_y = slab_node.position.y + slab_box.size.y * 0.5
		slab_bottom_y = slab_node.position.y - slab_box.size.y * 0.5
	var expected_skirt_vertices: int = 4 * (side_vertices - 1) * 2 * 3
	var plinth_ok: bool = plinth_node != null and plinth_node.visible and absf(base_top_y - expected_base_top) <= 1e-4 and base_top_y <= 0.0001 and base_top_y <= float(terrain.get("height_min_m")) + 1e-4 and absf(skirt_min_y - base_top_y) <= 1e-3 and skirt_vertices.size() == expected_skirt_vertices and slab_box != null and absf(slab_top_y - base_top_y) <= 1e-4 and absf(slab_bottom_y - (base_top_y - plinth_thickness_m)) <= 1e-3 and absf(slab_box.size.x - (terrain_size_m + 2.0 * plinth_rim_m)) <= 0.001 and absf(slab_box.size.z - (terrain_size_m + 2.0 * plinth_rim_m)) <= 0.001
	_check(plinth_ok, "负高度底座与切面", "base_top_y=%.3f 米（= min(0, 最低高度 %.3f)）；切面 %d 个顶点，Y 范围 %.3f ~ %.3f 米；底座方盒 %.2f×%.2f×%.2f 米，顶面 %.3f、底面 %.3f 米，无 y=0 旧底座盖住洼地" % [base_top_y, float(terrain.get("height_min_m")), skirt_vertices.size(), skirt_min_y, skirt_max_y, slab_box.size.x if slab_box != null else 0.0, slab_box.size.y if slab_box != null else 0.0, slab_box.size.z if slab_box != null else 0.0, slab_top_y, slab_bottom_y])

	# ==================== 四、洼地水体：独立 4 邻域 BFS 与节点/材质/几何核对 ====================
	var default_lakes: Array[Dictionary] = _independent_lakes(terrain_heights, side_vertices, cell_m, half_m, water_margin_m)
	var water_records: Array = terrain.get("water_records") as Array
	var lake_nodes: Array = water_root.get_children() if water_root != null else []
	var indep_negative_count: int = int(height_grid_stats["negative_count"])
	var count_consistent: bool = default_lakes.size() == int(terrain.get("water_basin_count")) and default_lakes.size() == lake_nodes.size() and default_lakes.size() == water_records.size() and indep_negative_count == int(terrain.get("negative_vertex_count"))
	_check(count_consistent and default_lakes.size() >= 1 and is_equal_approx(float(terrain.get("water_level_m")), 0.0) and water_root != null and water_root.get_parent() == terrain and String(water_root.name) == "Water", "洼地数量与独立 4 邻域 BFS 一致", "水位 %.1f 米；负高度顶点 %d 个（独立计数 %d）；连通洼地/湖泊 %d 个（独立 BFS %d、water_basin_count %d、Water 子节点 %d、记录 %d）；各湖顶点数 %s" % [float(terrain.get("water_level_m")), int(terrain.get("negative_vertex_count")), indep_negative_count, int(terrain.get("water_basin_count")), default_lakes.size(), int(terrain.get("water_basin_count")), lake_nodes.size(), water_records.size(), str(_lake_sizes(default_lakes))])

	var water_geometry_errors: int = 0
	var water_top_errors: int = 0
	var water_bottom_errors: int = 0
	var water_coverage_errors: int = 0
	var water_record_errors: int = 0
	var water_max_top_error: float = 0.0
	for lake_index in default_lakes.size():
		var independent_lake: Dictionary = default_lakes[lake_index]
		var terrain_lake: Dictionary = water_records[lake_index]
		var lake_node: MeshInstance3D = lake_nodes[lake_index] as MeshInstance3D
		var lake_box: BoxMesh = lake_node.mesh as BoxMesh if lake_node != null and lake_node.mesh is BoxMesh else null
		var expected_size: Vector3 = independent_lake["box_size_m"]
		var expected_center: Vector3 = independent_lake["box_center_m"]
		if lake_box == null:
			water_geometry_errors += 1
			continue
		var actual_size: Vector3 = lake_box.size
		var actual_center: Vector3 = lake_node.position
		if actual_size.distance_to(expected_size) > 1e-3 or actual_center.distance_to(expected_center) > 1e-3 or String(lake_node.name) != "Lake_%02d" % (lake_index + 1):
			water_geometry_errors += 1
		var top_y: float = actual_center.y + actual_size.y * 0.5
		var bottom_y: float = actual_center.y - actual_size.y * 0.5
		water_max_top_error = maxf(water_max_top_error, absf(top_y))
		if absf(top_y) > 1e-4:
			water_top_errors += 1
		# 底面不得高于该洼地最低顶点；水平范围必须包住所有所属负顶点代表的单元格外沿（min(x)-cell/2 .. max(x)+cell/2）。
		if bottom_y > float(independent_lake["min_height_m"]) + 1e-4:
			water_bottom_errors += 1
		var box_left: float = actual_center.x - actual_size.x * 0.5
		var box_right: float = actual_center.x + actual_size.x * 0.5
		var box_back: float = actual_center.z - actual_size.z * 0.5
		var box_front: float = actual_center.z + actual_size.z * 0.5
		for member_index in independent_lake["vertex_indices"] as PackedInt32Array:
			var member_x: float = -half_m + float(int(member_index) % side_vertices) * cell_m
			var member_z: float = -half_m + float(int(member_index) / side_vertices) * cell_m
			if member_x - cell_m * 0.5 < box_left - 1e-4 or member_x + cell_m * 0.5 > box_right + 1e-4 or member_z - cell_m * 0.5 < box_back - 1e-4 or member_z + cell_m * 0.5 > box_front + 1e-4:
				water_coverage_errors += 1
		if int(terrain_lake.get("vertex_count")) != int(independent_lake["vertex_count"]) or absf(float(terrain_lake.get("min_height_m")) - float(independent_lake["min_height_m"])) > 1e-4 or (terrain_lake.get("box_size_m") as Vector3).distance_to(expected_size) > 1e-3 or (terrain_lake.get("box_center_m") as Vector3).distance_to(expected_center) > 1e-3 or int(terrain_lake.get("lake_number")) != lake_index + 1 or (terrain_lake.get("vertex_indices") as PackedInt32Array) != (independent_lake["vertex_indices"] as PackedInt32Array):
			water_record_errors += 1
	_check(water_geometry_errors == 0 and water_top_errors == 0 and water_bottom_errors == 0 and water_coverage_errors == 0 and water_record_errors == 0, "湖泊方盒顶面/底面/覆盖与记录", "逐湖核对：几何/命名错误 %d，顶面偏离 y=0 的水体 %d 个（最大 %.7f 米），底面高于最低顶点的 %d 个，未覆盖负顶点单元格外沿 %d 处，water_records 不一致 %d 个" % [water_geometry_errors, water_top_errors, water_max_top_error, water_bottom_errors, water_coverage_errors, water_record_errors])

	var water_material: StandardMaterial3D = terrain.get("water_material") as StandardMaterial3D
	var water_albedo: Color = water_material.albedo_color if water_material != null else Color.BLACK
	var water_material_errors: int = 0
	var water_shadow_errors: int = 0
	var water_shared_errors: int = 0
	for lake_entry in lake_nodes:
		var lake_mesh_instance: MeshInstance3D = lake_entry as MeshInstance3D
		var box_resource: BoxMesh = lake_mesh_instance.mesh as BoxMesh
		var lake_material: StandardMaterial3D = box_resource.material as StandardMaterial3D if box_resource != null else null
		if lake_material == null or lake_material != water_material:
			water_shared_errors += 1
		if lake_mesh_instance.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			water_shadow_errors += 1
		if lake_material == null or lake_material.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA:
			water_material_errors += 1
	var water_cyan_ok: bool = water_material != null and water_albedo.g > water_albedo.r + 0.2 and water_albedo.b > water_albedo.r + 0.2 and water_albedo.b >= water_albedo.g - 0.3 and water_albedo.a >= 0.3 and water_albedo.a <= 0.5
	var water_depth_test_ok: bool = water_material != null and not water_material.no_depth_test
	_check(water_material != null and water_cyan_ok and water_depth_test_ok and water_material_errors == 0 and water_shadow_errors == 0 and water_shared_errors == 0, "水体青色透明材质与遮挡设置", "颜色 RGBA(%.2f, %.2f, %.2f, %.2f)（G-R=%.2f、B-R=%.2f、alpha 在 0.3~0.5）；transparency=ALPHA（枚举 %d），深度测试开启=%s，水体不投射阴影（异常 %d 个），共用材质（异常 %d 个），全部 %d 个湖泊使用同一材质" % [water_albedo.r, water_albedo.g, water_albedo.b, water_albedo.a, water_albedo.g - water_albedo.r, water_albedo.b - water_albedo.r, water_material.transparency if water_material != null else -1, str(water_depth_test_ok), water_shadow_errors, water_shared_errors, lake_nodes.size()])
	var expected_fit_points: int = side_vertices * side_vertices + 8 + 8 * default_lakes.size()
	_check(fit_points.size() == expected_fit_points and water_root != null and default_lakes.size() * 8 == fit_points.size() - side_vertices * side_vertices - 8, "取景点包含底座与水体", "取景点 %d 个 = 地表 %d + 底座 8 角 + 水体 %d 个 × 8 角" % [fit_points.size(), side_vertices * side_vertices, default_lakes.size()])

	# ==================== 五、默认界面布局与相机取景 ====================
	var panel_control: Control = panel as Control
	var panel_rect: Rect2 = panel_control.get_global_rect()
	var hint_rect: Rect2 = hint_panel.get_global_rect()
	var viewport_rect := Rect2(Vector2.ZERO, Vector2(DESIGN_WINDOW_SIZE))
	var panel_fits: bool = viewport_rect.encloses(panel_rect) and panel_rect.position.x > DESIGN_WINDOW_SIZE.x * 0.5 and panel_rect.position.y <= 40.0
	var hint_fits: bool = viewport_rect.encloses(hint_rect) and hint_rect.position.y > DESIGN_WINDOW_SIZE.y * 0.5
	var panel_hint_disjoint: bool = not panel_rect.intersects(hint_rect)
	var panel_size_ok: bool = absf(panel_rect.size.x - 336.0) <= 2.0 and panel_rect.size.y <= 620.0
	_check(panel_fits and hint_fits and panel_hint_disjoint and panel_size_ok, "控制面板与提示条布局（1600×900）", "面板矩形 %s（宽 %.0f 高 %.0f，期望展开宽 336、高 ≤620），提示条矩形 %s，均在 1600×900 内且互不相交" % [str(panel_rect), panel_rect.size.x, panel_rect.size.y, str(hint_rect)])

	var default_view_state: Dictionary = main_node.get_view_state()
	var default_center: Vector2 = default_view_state["view_center_ndc"]
	var default_half: Vector2 = default_view_state["view_half_ndc"]
	var default_fit_metrics: Dictionary = _measure_fit(camera, fit_points, default_center, default_half)
	var allowed_right_px: float = (default_center.x + default_half.x + 1.0) * 0.5 * DESIGN_WINDOW_SIZE.x
	var allowed_bottom_px: float = (1.0 - (default_center.y - default_half.y)) * 0.5 * DESIGN_WINDOW_SIZE.y
	var content_clear_of_ui: bool = allowed_right_px <= panel_rect.position.x + 0.5 and allowed_bottom_px <= hint_rect.position.y + 0.5
	_check(camera.current and int(default_fit_metrics["outside"]) == 0 and int(default_fit_metrics["too_close"]) == 0 and default_center.x < 0.0 and content_clear_of_ui and fit_points.size() == expected_fit_points, "界面可见时的内容区取景", "内容区 NDC 中心 (%.3f, %.3f)、半宽高 (%.3f, %.3f)；%d 个取景点越界 %d、过近 %d，最大越界量 %.5f；内容区右缘 %.1fpx ≤ 面板左缘 %.1fpx，下缘 %.1fpx ≤ 提示条上缘 %.1fpx；取景重建计数 %d" % [default_center.x, default_center.y, default_half.x, default_half.y, fit_points.size(), int(default_fit_metrics["outside"]), int(default_fit_metrics["too_close"]), float(default_fit_metrics["max_excess"]), allowed_right_px, panel_rect.position.x, allowed_bottom_px, hint_rect.position.y, int(default_view_state["framing_rebuild_count"])])

	# ==================== 六、日照滑杆：实时更新 Sun，不重建地形、不重算取景 ====================
	var sun_generation_before: int = int(terrain.get("generation_count"))
	var sun_mesh_rid_before: RID = surface_mesh.get_rid()
	var sun_heights_hash_before: int = hash(terrain_heights)
	var sun_framing_before: int = int(main_node.get("framing_rebuild_count"))
	sun_strength_slider.value = 2.5
	sun_elevation_slider.value = 25.0
	sun_azimuth_slider.value = 120.0
	await process_frame
	await process_frame
	var sun_energy_after: float = sun.light_energy
	var sun_elevation_after: float = -rad_to_deg(sun.rotation.x)
	var sun_azimuth_after: float = wrapf(rad_to_deg(sun.rotation.y), 0.0, 360.0)
	var sun_label_after: bool = sun_strength_value.text == "2.50" and sun_elevation_value.text == "25°" and sun_azimuth_value.text == "120°"
	_check(is_equal_approx(sun_energy_after, 2.5) and is_equal_approx(sun_elevation_after, 25.0) and absf(wrapf(sun_azimuth_after - 120.0, -180.0, 180.0)) <= 0.01 and sun_label_after, "日照三滑杆实时映射到 Sun", "强度滑杆 2.5 → Sun.light_energy=%.2f；高度 25° → rotation.x=%.2f°；方向 120° → rotation.y 等价 %.2f°；数值标签 %s/%s/%s" % [sun_energy_after, sun.rotation_degrees.x, sun_azimuth_after, sun_strength_value.text, sun_elevation_value.text, sun_azimuth_value.text])
	var sun_no_rebuild: bool = int(terrain.get("generation_count")) == sun_generation_before and surface_mesh.get_rid() == sun_mesh_rid_before and hash(terrain.get("heights_m")) == sun_heights_hash_before and int(main_node.get("framing_rebuild_count")) == sun_framing_before
	_check(sun_no_rebuild, "日照滑杆不重建地形/不重算取景", "generation_count 保持 %d，地表网格 RID 不变，高度哈希不变，framing_rebuild_count 保持 %d" % [int(terrain.get("generation_count")), int(main_node.get("framing_rebuild_count"))])
	sun_strength_slider.value = 1.5
	sun_elevation_slider.value = 40.0
	sun_azimuth_slider.value = 312.0
	await process_frame
	await process_frame
	var sun_restored_ok: bool = is_equal_approx(sun.light_energy, 1.5) and is_equal_approx(-rad_to_deg(sun.rotation.x), 40.0) and absf(wrapf(wrapf(rad_to_deg(sun.rotation.y), 0.0, 360.0) - 312.0, -180.0, 180.0)) <= 0.01 and sun_strength_value.text == "1.50" and sun_elevation_value.text == "40°" and sun_azimuth_value.text == "312°"
	_check(sun_restored_ok, "日照滑杆恢复初始值", "滑杆恢复 1.5 / 40° / 312° 后 Sun 能量 %.2f、仰角 %.0f°、方向角 %.0f°，标签 %s/%s/%s" % [sun.light_energy, -rad_to_deg(sun.rotation.x), wrapf(rad_to_deg(sun.rotation.y), 0.0, 360.0), sun_strength_value.text, sun_elevation_value.text, sun_azimuth_value.text])

	# ==================== 七、种子系统 ====================
	var default_heights_snapshot: PackedFloat32Array = terrain_heights.duplicate()
	var default_vertex_signature: int = hash(vertices)
	var default_lake_signature: String = _lake_signature(water_records)
	var default_fit_point_count: int = fit_points.size()
	var generation_before_same_seed: int = int(terrain.get("generation_count"))
	terrain.call("generate_terrain")
	await process_frame
	await process_frame
	var same_seed_vertices: PackedVector3Array = (surface_node.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var same_seed_ok: bool = _heights_equal(terrain.get("heights_m") as PackedFloat32Array, default_heights_snapshot) and _lake_signature(terrain.get("water_records") as Array) == default_lake_signature and hash(same_seed_vertices) == default_vertex_signature and int(terrain.get("generation_count")) == generation_before_same_seed + 1
	_check(same_seed_ok, "同种子重复生成完全一致", "再次 generate_terrain() 后，新网格的 16,384 个顶点坐标、顶点高度、%d 个湖泊的顶点集合/方盒/最低高度与首次完全一致；generation_count %d → %d" % [default_lakes.size(), generation_before_same_seed, int(terrain.get("generation_count"))])

	var other_seed: int = 424242 if terrain_default_seed != 424242 else 424243
	var generation_before_other: int = int(terrain.get("generation_count"))
	seed_spin.value = float(other_seed)
	await process_frame
	await process_frame
	var other_heights: PackedFloat32Array = terrain.get("heights_m") as PackedFloat32Array
	var other_lakes: Array[Dictionary] = _independent_lakes(other_heights, side_vertices, cell_m, half_m, water_margin_m)
	var other_lake_nodes: Array = water_root.get_children() if water_root != null else []
	var seed_change_ok: bool = int(terrain.get("noise_seed")) == other_seed and int(terrain.get("generation_count")) == generation_before_other + 1 and _heights_differ_count(other_heights, default_heights_snapshot) > 1000 and other_lakes.size() == int(terrain.get("water_basin_count")) and other_lakes.size() == other_lake_nodes.size() and _lake_signature(terrain.get("water_records") as Array) != default_lake_signature
	_check(seed_change_ok and seed_status_label.text.contains(str(other_seed)), "修改种子触发重建且结果不同", "种子框设为 %d → Terrain.noise_seed=%d，generation_count %d → %d，与默认高度不同的顶点 %d 个；新种子下独立 BFS 湖泊 %d 个、water_basin_count %d、水体节点 %d；种子状态：“%s”" % [other_seed, int(terrain.get("noise_seed")), generation_before_other, int(terrain.get("generation_count")), _heights_differ_count(other_heights, default_heights_snapshot), other_lakes.size(), int(terrain.get("water_basin_count")), other_lake_nodes.size(), seed_status_label.text])

	seed_spin.value = float(terrain_default_seed)
	await process_frame
	await process_frame
	var restore_seed_vertices: PackedVector3Array = (surface_node.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var restore_seed_ok: bool = int(terrain.get("noise_seed")) == terrain_default_seed and _heights_equal(terrain.get("heights_m") as PackedFloat32Array, default_heights_snapshot) and _lake_signature(terrain.get("water_records") as Array) == default_lake_signature and hash(restore_seed_vertices) == default_vertex_signature
	_check(restore_seed_ok, "种子改回默认值后完全复现", "种子恢复 %d 后，16,384 个顶点高度、%d 个湖泊与首次默认结果逐项一致" % [terrain_default_seed, default_lakes.size()])

	var random_seed_before: int = int(terrain.get("noise_seed"))
	var random_generation_before: int = int(terrain.get("generation_count"))
	random_button.pressed.emit()
	await process_frame
	await process_frame
	var random_seed_one: int = int(terrain.get("noise_seed"))
	var random_state_one: bool = random_seed_one >= 0 and random_seed_one <= 2147483647 and random_seed_one != random_seed_before and int(round(seed_spin.value)) == random_seed_one and int(terrain.get("generation_count")) == random_generation_before + 1 and _heights_differ_count(terrain.get("heights_m") as PackedFloat32Array, default_heights_snapshot) > 1000
	random_button.pressed.emit()
	await process_frame
	await process_frame
	var random_seed_two: int = int(terrain.get("noise_seed"))
	var random_state_two: bool = random_seed_two >= 0 and random_seed_two <= 2147483647 and random_seed_two != random_seed_one and int(terrain.get("generation_count")) == random_generation_before + 2
	_check(random_state_one and random_state_two, "随机种子按钮：新合法整数并重建", "初始 %d → 第一次 %d → 第二次 %d；均为 [0, 2147483647] 内的整数且互不相同，种子框同步回填，generation_count %d → %d → %d" % [random_seed_before, random_seed_one, random_seed_two, random_generation_before, random_generation_before + 1, int(terrain.get("generation_count"))])

	seed_spin.value = float(terrain_default_seed)
	await process_frame
	await process_frame
	var invalid_seed_before: int = int(terrain.get("noise_seed"))
	var invalid_generation_before: int = int(terrain.get("generation_count"))
	var invalid_heights_before: int = hash(terrain.get("heights_m"))
	var seed_line_edit: LineEdit = seed_spin.get_line_edit()
	# 非法样例覆盖：非数字、负号、纯符号、小数、正号、空串、超长整数（80 位与 300 位）及 int32 上限 +1；超长数字用于验证面板不会对超长串调用 to_int() 而触发引擎 ERROR。
	var invalid_texts: Array[String] = ["abc", "-5", "999999999999", "2147483648", "+42", "-", "12.5", "", "9".repeat(80), "9".repeat(300)]
	var invalid_labels: Array[String] = ["abc", "-5", "999999999999", "2147483648", "+42", "-", "12.5", "空串", "80 位 9", "300 位 9"]
	var invalid_restore_failures: int = 0
	var invalid_last_message: String = ""
	# 用动态 call("apply") 而不是静态 SpinBox.apply()：前者会进入控制面板自定义种子框的覆写（先记录原文再校验），与真实回车/失焦提交路径一致。
	for invalid_index in invalid_texts.size():
		var invalid_text: String = invalid_texts[invalid_index]
		seed_line_edit.text = invalid_text
		seed_spin.call("apply")
		await process_frame
		await process_frame
		invalid_last_message = seed_status_label.text
		if int(terrain.get("noise_seed")) != invalid_seed_before or int(terrain.get("generation_count")) != invalid_generation_before or hash(terrain.get("heights_m")) != invalid_heights_before or int(round(seed_spin.value)) != invalid_seed_before or seed_line_edit.text.strip_edges() != str(invalid_seed_before) or not seed_status_label.text.contains("整数"):
			invalid_restore_failures += 1
	_check(invalid_restore_failures == 0, "非法种子文本恢复上次有效值（含 300 位超长数字）", "经动态 call(\"apply\") 依次提交 %s：非法恢复失败 %d 次；种子仍为 %d、地形未重建（generation_count=%d），输入框文本恢复为“%s”，提示：“%s”；超长数字不进入 to_int 解析、不产生引擎 ERROR" % [str(invalid_labels), invalid_restore_failures, int(terrain.get("noise_seed")), int(terrain.get("generation_count")), seed_line_edit.text, invalid_last_message])

	var legal_text_generation_before: int = int(terrain.get("generation_count"))
	var legal_text_heights_hash_before: int = hash(terrain.get("heights_m"))
	seed_line_edit.text = "777"
	seed_spin.call("apply")
	await process_frame
	await process_frame
	var legal_text_heights: PackedFloat32Array = terrain.get("heights_m") as PackedFloat32Array
	var legal_text_diff_count: int = _heights_differ_count(legal_text_heights, default_heights_snapshot)
	var legal_text_lakes: Array[Dictionary] = _independent_lakes(legal_text_heights, side_vertices, cell_m, half_m, water_margin_m)
	var legal_text_water_root: Node3D = terrain.get("water_root") as Node3D
	var legal_text_water_nodes: Array = legal_text_water_root.get_children() if legal_text_water_root != null else []
	var text_seed_ok: bool = int(terrain.get("noise_seed")) == 777 and int(round(seed_spin.value)) == 777 and seed_line_edit.text.strip_edges() == "777" and int(terrain.get("generation_count")) == legal_text_generation_before + 1 and hash(terrain.get("heights_m")) != legal_text_heights_hash_before and legal_text_diff_count > 0 and legal_text_lakes.size() == int(terrain.get("water_basin_count")) and legal_text_lakes.size() == legal_text_water_nodes.size()
	_check(text_seed_ok, "种子文本 777 经动态 apply() 校验生效并重建", "把输入框文本设为 777 并调用 seed_spin.call(\"apply\")（动态分派进入面板自定义校验/提交路径，不是物理键盘按键）后：Terrain.noise_seed=%d、种子框=%d、文本='%s'；generation_count %d → %d；与默认高度不同的顶点 %d 个；独立 BFS 湖泊 %d 个 = water_basin_count %d = 水体节点 %d 个" % [int(terrain.get("noise_seed")), int(round(seed_spin.value)), seed_line_edit.text, legal_text_generation_before, int(terrain.get("generation_count")), legal_text_diff_count, legal_text_lakes.size(), int(terrain.get("water_basin_count")), legal_text_water_nodes.size()])

	# 合法边界文本：0 是有效种子而非“未设置”；2147483647 是 int32 上限；042 允许前导零并规范化为 42；三者都应安全解析、触发重建并改变高度。
	var boundary_cases: Array = [["0", 0], ["2147483647", 2147483647], ["042", 42]]
	var boundary_failures: int = 0
	var boundary_details := PackedStringArray()
	for boundary_case in boundary_cases:
		var boundary_text: String = String(boundary_case[0])
		var boundary_expected: int = int(boundary_case[1])
		var boundary_generation_before: int = int(terrain.get("generation_count"))
		seed_line_edit.text = boundary_text
		seed_spin.call("apply")
		await process_frame
		await process_frame
		var boundary_diff_count: int = _heights_differ_count(terrain.get("heights_m") as PackedFloat32Array, default_heights_snapshot)
		var boundary_ok: bool = int(terrain.get("noise_seed")) == boundary_expected and int(round(seed_spin.value)) == boundary_expected and seed_line_edit.text.strip_edges() == str(boundary_expected) and int(terrain.get("generation_count")) == boundary_generation_before + 1 and boundary_diff_count > 0
		if not boundary_ok:
			boundary_failures += 1
		boundary_details.append("'%s' → 种子 %d、文本“%s”、generation +%d、高度变化 %d 个顶点" % [boundary_text, int(terrain.get("noise_seed")), seed_line_edit.text, int(terrain.get("generation_count")) - boundary_generation_before, boundary_diff_count])
	_check(boundary_failures == 0, "种子边界文本 0 / 2147483647 / 042 安全解析并生效", "经动态 call(\"apply\") 依次提交：%s；均无钳制错误并各自触发一次重建" % "；".join(boundary_details))
	seed_spin.value = float(terrain_default_seed)
	await process_frame
	await process_frame
	var seed_final_restore_ok: bool = int(terrain.get("noise_seed")) == terrain_default_seed and _heights_equal(terrain.get("heights_m") as PackedFloat32Array, default_heights_snapshot) and _lake_signature(terrain.get("water_records") as Array) == default_lake_signature
	_check(seed_final_restore_ok, "种子测试后恢复默认地形", "恢复 %d 后顶点高度与湖泊签名均回到初始状态，后续高度/性能测试以默认地形为基线" % terrain_default_seed)

	# ==================== 八、高度输入：格点、端点取整、无格点降级与恢复 ====================
	var height_generation_before: int = int(terrain.get("generation_count"))
	var height_framing_before: int = int(main_node.get("framing_rebuild_count"))
	max_height_spin.value = 10.4
	min_height_spin.value = -3.2
	interval_spin.value = 2
	apply_height_button.pressed.emit()
	await process_frame
	await process_frame
	await process_frame
	var step_two_levels: PackedFloat32Array = terrain.get("available_levels_m") as PackedFloat32Array
	var step_two_heights: PackedFloat32Array = (terrain.get("heights_m") as PackedFloat32Array).duplicate()
	var step_two_vertices_arrays: Array = (surface_node.mesh as ArrayMesh).surface_get_arrays(0)
	var step_two_vertices: PackedVector3Array = step_two_vertices_arrays[Mesh.ARRAY_VERTEX]
	var step_two_lattice_errors: int = 0
	var step_two_range_errors: int = 0
	var step_two_min: float = INF
	var step_two_max: float = -INF
	for step_index in step_two_heights.size():
		var step_height: float = step_two_heights[step_index]
		step_two_min = minf(step_two_min, step_height)
		step_two_max = maxf(step_two_max, step_height)
		if not _is_on_lattice(step_height, 2):
			step_two_lattice_errors += 1
		if step_height < -3.2 - 1e-4 or step_height > 10.4 + 1e-4:
			step_two_range_errors += 1
	var step_two_reference_levels: PackedFloat32Array = _independent_levels(-3.2, 10.4, 2)
	var step_two_quantized: Dictionary = _quantized_heights_from_noise(step_two_vertices, _build_reference_noise(terrain), step_two_reference_levels)
	var step_two_levels_match: bool = step_two_levels.size() == step_two_reference_levels.size()
	if step_two_levels_match:
		for level_index in step_two_levels.size():
			if absf(step_two_levels[level_index] - step_two_reference_levels[level_index]) > 1e-4:
				step_two_levels_match = false
	var step_two_params_ok: bool = is_equal_approx(float(terrain.get("max_height_m")), 10.4) and is_equal_approx(float(terrain.get("min_height_m")), -3.2) and int(terrain.get("height_interval")) == 2 and int(terrain.get("generation_count")) == height_generation_before + 1 and int(main_node.get("framing_rebuild_count")) == height_framing_before + 1
	var step_two_ok: bool = step_two_params_ok and step_two_levels_match and step_two_lattice_errors == 0 and step_two_range_errors == 0 and is_equal_approx(float(terrain.get("effective_min_height_m")), -3.0) and is_equal_approx(float(terrain.get("effective_max_height_m")), 9.0) and is_equal_approx(step_two_min, -3.0) and is_equal_approx(step_two_max, 9.0) and int(step_two_quantized["mismatches"]) == 0
	_check(step_two_ok, "高度输入生效：间隔 2 与端点向内取整", "输入 最高 10.4 / 最低 -3.2 / 间隔 2 → Terrain 导出 (%.1f, %.1f, %d)，格点 %s，实际生效 %.1f ~ %.1f 米；实测高度 %.1f ~ %.1f 米，全部落在 [-3.2, 10.4] 内且符合 1+k×2（非格点 %d、越界 %d）；独立复算偏差 %d 个、最大 %.7f 米；generation +%d，取景重建 +%d" % [float(terrain.get("max_height_m")), float(terrain.get("min_height_m")), int(terrain.get("height_interval")), str(step_two_levels), float(terrain.get("effective_min_height_m")), float(terrain.get("effective_max_height_m")), step_two_min, step_two_max, step_two_lattice_errors, step_two_range_errors, int(step_two_quantized["mismatches"]), float(step_two_quantized["max_dev"]), int(terrain.get("generation_count")) - height_generation_before, int(main_node.get("framing_rebuild_count")) - height_framing_before])
	_check(height_status_label.text.contains("实际生效") and height_status_label.text.contains("-3") and height_status_label.text.contains("9") and height_status_label.text.contains("取整") and is_equal_approx(max_height_spin.value, 10.4) and is_equal_approx(min_height_spin.value, -3.2) and int(round(interval_spin.value)) == 2, "高度状态文字如实显示有效范围", "UI 高度状态：“%s”；输入框保留用户输入 10.4 / -3.2 / 2" % height_status_label.text)

	var step_two_base_top: float = float(terrain.get("base_top_y_m"))
	var step_two_plinth: Node3D = terrain.get("plinth_root") as Node3D
	var step_two_skirt := step_two_plinth.get_node_or_null("Skirt") as MeshInstance3D
	var step_two_slab := step_two_plinth.get_node_or_null("BaseSlab") as MeshInstance3D
	var step_two_skirt_vertices: PackedVector3Array = _surface_vertices(step_two_skirt.mesh as ArrayMesh, 0)
	var step_two_skirt_min: float = INF
	for skirt_point in step_two_skirt_vertices:
		step_two_skirt_min = minf(step_two_skirt_min, skirt_point.y)
	var step_two_slab_box: BoxMesh = step_two_slab.mesh as BoxMesh
	var step_two_slab_top: float = step_two_slab.position.y + step_two_slab_box.size.y * 0.5
	var step_two_water: Dictionary = _verify_water_against_heights(terrain, step_two_heights, side_vertices, cell_m, half_m, water_margin_m)
	var step_two_fit_points: PackedVector3Array = terrain.get("fit_points_m") as PackedVector3Array
	var step_two_expected_fit: int = side_vertices * side_vertices + 8 + 8 * int(terrain.get("water_basin_count"))
	var step_two_camera_state: Dictionary = main_node.get_view_state()
	var step_two_fit_metrics: Dictionary = _measure_fit(camera, step_two_fit_points, step_two_camera_state["view_center_ndc"], step_two_camera_state["view_half_ndc"])
	var step_two_plinth_ok: bool = is_equal_approx(step_two_base_top, -3.0) and absf(step_two_skirt_min - step_two_base_top) <= 1e-3 and absf(step_two_slab_top - step_two_base_top) <= 1e-4 and step_two_fit_points.size() == step_two_expected_fit and int(step_two_fit_metrics["outside"]) == 0
	_check(step_two_plinth_ok and bool(step_two_water["ok"]), "高度变更后底座/取景/湖泊同步更新", "间隔 2 下：base_top_y=%.2f 米、切面最低 Y=%.2f 米、底座顶面=%.2f 米；取景点 %d 个（期望 %d，含水体 %d 个），取景越界 %d；%s" % [step_two_base_top, step_two_skirt_min, step_two_slab_top, step_two_fit_points.size(), step_two_expected_fit, int(terrain.get("water_basin_count")), int(step_two_fit_metrics["outside"]), String(step_two_water["summary"])])

	# 无格点降级：范围 [1.2, 1.8] 内没有 1+k×2 的格点，应降级为范围中点的常数平面 1.5 米，同时清空湖泊且不报错。
	max_height_spin.value = 1.8
	min_height_spin.value = 1.2
	interval_spin.value = 2
	apply_height_button.pressed.emit()
	await process_frame
	await process_frame
	await process_frame
	var fallback_heights: PackedFloat32Array = (terrain.get("heights_m") as PackedFloat32Array).duplicate()
	var fallback_all_constant: bool = fallback_heights.size() == side_vertices * side_vertices
	for fallback_index in fallback_heights.size():
		if not is_equal_approx(fallback_heights[fallback_index], 1.5):
			fallback_all_constant = false
			break
	var fallback_water_root: Node3D = terrain.get("water_root") as Node3D
	var fallback_water_ok: bool = int(terrain.get("water_basin_count")) == 0 and int(terrain.get("negative_vertex_count")) == 0 and fallback_water_root != null and fallback_water_root.get_child_count() == 0 and (terrain.get("water_records") as Array).is_empty()
	var fallback_plinth_top: float = float(terrain.get("base_top_y_m"))
	var fallback_ok: bool = bool(terrain.get("height_fallback_used")) and fallback_all_constant and is_equal_approx(float(terrain.get("effective_min_height_m")), 1.5) and is_equal_approx(float(terrain.get("effective_max_height_m")), 1.5) and (terrain.get("available_levels_m") as PackedFloat32Array).size() == 1 and fallback_water_ok and is_equal_approx(fallback_plinth_top, 0.0) and height_status_label.text.contains("降级") and height_status_label.text.contains("常数平面") and height_status_label.text.contains("1.50")
	_check(fallback_ok, "无合法格点时降级为常数平面并清空水体", "范围 1.2~1.8 米、间隔 2：fallback_used=%s，格点=%s，16,384 个顶点全部=%.2f 米（在范围内），负顶点=%d、湖泊=%d、Water 子节点=%d；base_top_y=%.2f 米；UI 高度状态：“%s”" % [str(bool(terrain.get("height_fallback_used"))), str(terrain.get("available_levels_m")), fallback_heights[0], int(terrain.get("negative_vertex_count")), int(terrain.get("water_basin_count")), fallback_water_root.get_child_count() if fallback_water_root != null else -1, fallback_plinth_top, height_status_label.text])

	# 最低高于最高：确定性地按交换后的范围计算，并在状态说明中提示，不崩溃、不越界。
	max_height_spin.value = -1.0
	min_height_spin.value = 5.0
	interval_spin.value = 1
	apply_height_button.pressed.emit()
	await process_frame
	await process_frame
	await process_frame
	var reversed_heights: PackedFloat32Array = terrain.get("heights_m") as PackedFloat32Array
	var reversed_min: float = INF
	var reversed_max: float = -INF
	var reversed_lattice_errors: int = 0
	for reversed_index in reversed_heights.size():
		var reversed_height: float = reversed_heights[reversed_index]
		reversed_min = minf(reversed_min, reversed_height)
		reversed_max = maxf(reversed_max, reversed_height)
		if not _is_on_lattice(reversed_height, 1):
			reversed_lattice_errors += 1
	var reversed_ok: bool = is_equal_approx(float(terrain.get("requested_min_height_m")), -1.0) and is_equal_approx(float(terrain.get("requested_max_height_m")), 5.0) and reversed_min >= -1.0 - 1e-4 and reversed_max <= 5.0 + 1e-4 and reversed_lattice_errors == 0 and _contains_chinese(String(terrain.get("height_settings_note"))) and (String(terrain.get("height_settings_note")) + height_status_label.text).contains("交换")
	_check(reversed_ok, "最低高于最高时的交换处理与提示", "输入 最高 -1 / 最低 5 → 交换后范围 %.1f ~ %.1f 米，实测高度 %.1f ~ %.1f 米，均落在范围内且为整数格点（违规 %d）；说明：“%s”" % [float(terrain.get("requested_min_height_m")), float(terrain.get("requested_max_height_m")), reversed_min, reversed_max, reversed_lattice_errors, String(terrain.get("height_settings_note"))])

	max_height_spin.value = 11.0
	min_height_spin.value = -4.0
	interval_spin.value = 1
	apply_height_button.pressed.emit()
	await process_frame
	await process_frame
	await process_frame
	var restored_heights: PackedFloat32Array = terrain.get("heights_m") as PackedFloat32Array
	var restored_lakes: Array[Dictionary] = _independent_lakes(restored_heights, side_vertices, cell_m, half_m, water_margin_m)
	var restored_fit_points: PackedVector3Array = terrain.get("fit_points_m") as PackedVector3Array
	var restore_height_ok: bool = is_equal_approx(float(terrain.get("max_height_m")), 11.0) and is_equal_approx(float(terrain.get("min_height_m")), -4.0) and int(terrain.get("height_interval")) == 1 and not bool(terrain.get("height_fallback_used")) and _heights_equal(restored_heights, default_heights_snapshot) and _lake_signature(terrain.get("water_records") as Array) == default_lake_signature and restored_lakes.size() == default_lakes.size() and restored_fit_points.size() == default_fit_point_count and is_equal_approx(float(terrain.get("base_top_y_m")), -4.0) and height_status_label.text.contains("实际生效") and height_status_label.text.contains("-4") and height_status_label.text.contains("11")
	_check(restore_height_ok, "高度恢复默认后地形/湖泊/底座完全复现", "恢复 最高 11 / 最低 -4 / 间隔 1：16,384 个顶点高度与 %d 个湖泊签名逐项一致，取景点 %d 个，base_top_y=%.2f 米；UI 高度状态：“%s”" % [restored_lakes.size(), restored_fit_points.size(), float(terrain.get("base_top_y_m")), height_status_label.text])

	# ==================== 九、缩放、稳定拖动与性能热路径 ====================
	_send_key(KEY_R)
	await process_frame
	await process_frame
	var initial_view_state: Dictionary = main_node.get_view_state()
	var initial_camera_position: Vector3 = camera.global_position
	var drag_framing_before: int = int(initial_view_state["framing_rebuild_count"])
	var drag_start_usec: int = Time.get_ticks_usec()
	_send_mouse_button(MOUSE_BUTTON_LEFT, true, Vector2(700.0, 450.0))
	for drag_event_index in DRAG_EVENT_COUNT:
		_send_mouse_motion(Vector2(700.0 + float(drag_event_index % 60), 450.0 + float(drag_event_index % 20)), Vector2(2.0, -1.0))
	var drag_post_usec: int = Time.get_ticks_usec()
	var drag_post_ms: float = float(drag_post_usec - drag_start_usec) / 1000.0
	await process_frame
	var drag_state: Dictionary = main_node.get_view_state()
	var drag_target_1: Vector3 = drag_state["target"]
	var drag_fit_1: float = float(drag_state["fit_distance"])
	var drag_zoom_distance_1: float = float(drag_state["zoom_distance"])
	var drag_framing_during: int = int(drag_state["framing_rebuild_count"])
	var drag_distance_to_target_1: float = camera.global_position.distance_to(drag_target_1)
	for _extra_drag_frame in 4:
		await process_frame
	var drag_state_idle: Dictionary = main_node.get_view_state()
	# 松手前记录相机位置；松手后第一帧只开始过渡，相机必须仍停在原地，这是“无单帧瞬跳”的第一道断言。
	var pre_release_camera_position: Vector3 = camera.global_position
	_send_mouse_button(MOUSE_BUTTON_LEFT, false, Vector2(760.0, 470.0))
	await process_frame
	var settle_begin_state: Dictionary = main_node.get_view_state()
	var settle_begin_camera_position: Vector3 = camera.global_position
	var settle_release_frame_move_m: float = pre_release_camera_position.distance_to(settle_begin_camera_position)
	var settle_begin_target: Vector3 = settle_begin_state["target"]
	var settle_begin_fit: float = float(settle_begin_state["fit_distance"])
	# 真实逐帧跟踪松手过渡：每帧记录相机位移、取景重建计数；过渡期间不得重算取景、不得出现单帧大位移。
	var settle_frames: int = 0
	var settle_max_step_m: float = 0.0
	var settle_path_length_m: float = 0.0
	var settle_count_violations: int = 0
	var settle_last_camera_position: Vector3 = settle_begin_camera_position
	var settle_wall_start_usec: int = Time.get_ticks_usec()
	while bool(main_node.get_view_state()["settling"]) and settle_frames < 600:
		await process_frame
		var settle_frame_state: Dictionary = main_node.get_view_state()
		var settle_frame_camera_position: Vector3 = camera.global_position
		var settle_frame_step_m: float = settle_last_camera_position.distance_to(settle_frame_camera_position)
		settle_last_camera_position = settle_frame_camera_position
		settle_max_step_m = maxf(settle_max_step_m, settle_frame_step_m)
		settle_path_length_m += settle_frame_step_m
		settle_frames += 1
		if int(settle_frame_state["framing_rebuild_count"]) != drag_framing_before + 1:
			settle_count_violations += 1
	var settle_wall_ms: float = float(Time.get_ticks_usec() - settle_wall_start_usec) / 1000.0
	var drag_release_state: Dictionary = main_node.get_view_state()
	var drag_release_fit_metrics: Dictionary = _measure_fit(camera, restored_fit_points, drag_release_state["view_center_ndc"], drag_release_state["view_half_ndc"])
	var settle_total_camera_move_m: float = settle_begin_camera_position.distance_to(camera.global_position)
	var settle_target_move_m: float = settle_begin_target.distance_to(drag_release_state["target"] as Vector3)
	var drag_yaw_changed: bool = not is_equal_approx(float(drag_state["yaw_deg"]), float(initial_view_state["yaw_deg"]))
	var drag_framing_stable: bool = int(drag_framing_during) == drag_framing_before and (drag_state_idle["target"] as Vector3).distance_to(drag_target_1) <= 1e-5 and absf(float(drag_state_idle["fit_distance"]) - drag_fit_1) <= 1e-5 and absf(float(drag_state_idle["zoom_distance"]) - drag_zoom_distance_1) <= 1e-5
	var drag_perf_ok: bool = drag_post_ms <= DRAG_BUDGET_MS
	_check(drag_yaw_changed and drag_framing_stable and drag_perf_ok and bool(drag_state["dragging"]) and bool(drag_state_idle["dragging"]) and absf(drag_distance_to_target_1 - drag_zoom_distance_1) <= 0.02, "拖动期间锁定枢轴/距离、不重算取景且热路径加速", "投递 %d 次 motion 事件耗时 %.3f ms（单事件 %.2f µs，门槛 ≤ %.0f ms）；拖动中 yaw %.2f° → %.2f°、pitch=%.2f°；注视点 (%.3f, %.3f, %.3f) 与自动取景距离 %.3f 在 5 帧内保持不变，相机到注视点距离 %.3f ≈ 距离×倍率 %.3f；framing_rebuild_count 保持 %d" % [DRAG_EVENT_COUNT, drag_post_ms, drag_post_ms * 1000.0 / float(DRAG_EVENT_COUNT), DRAG_BUDGET_MS, float(initial_view_state["yaw_deg"]), float(drag_state["yaw_deg"]), float(drag_state["pitch_deg"]), drag_target_1.x, drag_target_1.y, drag_target_1.z, drag_fit_1, drag_distance_to_target_1, drag_zoom_distance_1, drag_framing_before])
	var settle_no_jump_ok: bool = bool(settle_begin_state["settling"]) and not bool(settle_begin_state["dragging"]) and int(settle_begin_state["framing_rebuild_count"]) == drag_framing_before + 1 and settle_release_frame_move_m <= 0.02 and settle_frames >= 5 and settle_wall_ms >= 120.0 and settle_max_step_m > 0.0 and settle_max_step_m <= settle_total_camera_move_m * 0.40 and settle_count_violations == 0 and not bool(drag_release_state["settling"]) and settle_target_move_m > 0.1 and int(drag_release_state["framing_rebuild_count"]) == drag_framing_before + 1 and int(drag_release_fit_metrics["outside"]) == 0 and absf(float(drag_release_state["yaw_deg"]) - float(drag_state_idle["yaw_deg"])) <= 1e-5 and absf(float(drag_release_state["zoom_factor"]) - 1.0) <= 1e-6
	_check(settle_no_jump_ok, "松手后短时平滑过渡（无单帧瞬跳）", "松手帧相机位移 %.5f m、settling=%s；过渡 %d 帧 / %.1f ms，注视点移动 %.3f m、自动取景距离 %.3f → %.3f；相机总位移 %.3f m、路径累计 %.3f m、单帧最大位移 %.3f m（占总位移 %.1f%%，≤40%% 门槛）；过渡期间 framing_rebuild_count 保持 %d（逐帧违规 %d）；结束后 settling=false、取景越界 %d，yaw 保持 %.2f°、缩放倍率 %.3f" % [settle_release_frame_move_m, str(bool(settle_begin_state["settling"])), settle_frames, settle_wall_ms, settle_target_move_m, settle_begin_fit, float(drag_release_state["fit_distance"]), settle_total_camera_move_m, settle_path_length_m, settle_max_step_m, settle_max_step_m / maxf(settle_total_camera_move_m, 0.0001) * 100.0, drag_framing_before + 1, settle_count_violations, int(drag_release_fit_metrics["outside"]), float(drag_release_state["yaw_deg"]), float(drag_release_state["zoom_factor"])])

	# R 键重置：过渡结束后按 R 精确回到初始取景（界面可见的内容区取景）。
	_send_key(KEY_R)
	await process_frame
	var reset_after_r_state: Dictionary = main_node.get_view_state()
	var reset_after_r_error: float = initial_camera_position.distance_to(camera.global_position)
	var reset_after_r_ok: bool = reset_after_r_error <= 0.001 and absf(float(reset_after_r_state["zoom_factor"]) - 1.0) <= 1e-6 and is_equal_approx(float(reset_after_r_state["yaw_deg"]), 40.0) and is_equal_approx(float(reset_after_r_state["pitch_deg"]), 34.0) and not bool(reset_after_r_state["settling"]) and int(reset_after_r_state["framing_rebuild_count"]) == drag_framing_before + 2
	_check(reset_after_r_ok, "R 键重置视角", "按 R 后相机位置与初始位置偏差 %.6f 米，yaw/pitch 回到 40.00°/34.00°，缩放倍率 %.3f，settling=false，framing_rebuild_count=%d" % [reset_after_r_error, float(reset_after_r_state["zoom_factor"]), int(reset_after_r_state["framing_rebuild_count"])])

	_send_mouse_button(MOUSE_BUTTON_LEFT, true, Vector2(700.0, 450.0))
	_send_mouse_motion(Vector2(880.0, 510.0), Vector2(180.0, 60.0))
	_send_mouse_button(MOUSE_BUTTON_LEFT, false, Vector2(880.0, 510.0))
	await process_frame
	var before_right_reset_state: Dictionary = main_node.get_view_state()
	_send_mouse_button(MOUSE_BUTTON_RIGHT, true, Vector2(800.0, 450.0))
	await process_frame
	var after_right_reset_state: Dictionary = main_node.get_view_state()
	var right_reset_error: float = initial_camera_position.distance_to(camera.global_position)
	var right_reset_ok: bool = right_reset_error <= 0.001 and absf(float(after_right_reset_state["zoom_factor"]) - 1.0) <= 1e-6 and int(after_right_reset_state["framing_rebuild_count"]) == int(before_right_reset_state["framing_rebuild_count"]) + 1 and is_equal_approx(float(after_right_reset_state["yaw_deg"]), 40.0) and bool(before_right_reset_state["settling"]) and not bool(after_right_reset_state["settling"])
	_check(right_reset_ok, "过渡中右键重置：取消过渡并立即复位", "右键前处于松手过渡 settling=%s；右键后 settling=%s，相机位置与初始位置偏差 %.6f 米，缩放倍率 %.3f，yaw=%.2f°，framing_rebuild_count %d → %d" % [str(bool(before_right_reset_state["settling"])), str(bool(after_right_reset_state["settling"])), right_reset_error, float(after_right_reset_state["zoom_factor"]), float(after_right_reset_state["yaw_deg"]), int(before_right_reset_state["framing_rebuild_count"]), int(after_right_reset_state["framing_rebuild_count"])])

	# 滚轮缩放：只改缩放倍率，不增加取景重建计数。
	var zoom_framing_before: int = int(main_node.get("framing_rebuild_count"))
	_send_mouse_button(MOUSE_BUTTON_WHEEL_UP, true, Vector2(800.0, 450.0))
	_send_mouse_button(MOUSE_BUTTON_WHEEL_UP, true, Vector2(800.0, 450.0))
	await process_frame
	var zoomed_in_state: Dictionary = main_node.get_view_state()
	_send_mouse_button(MOUSE_BUTTON_WHEEL_DOWN, true, Vector2(800.0, 450.0))
	await process_frame
	var zoomed_out_state: Dictionary = main_node.get_view_state()
	var zoom_ok: bool = absf(float(zoomed_in_state["zoom_factor"]) - 0.81) <= 0.001 and absf(float(zoomed_out_state["zoom_factor"]) - 0.9) <= 0.001 and int(zoomed_in_state["framing_rebuild_count"]) == zoom_framing_before and int(zoomed_out_state["framing_rebuild_count"]) == zoom_framing_before
	_check(zoom_ok, "滚轮缩放（O(1)，不重算取景）", "上滚两格 zoom 1.000 → %.3f，下滚一格 → %.3f（每格 ×0.9）；framing_rebuild_count 保持 %d；滚轮是唯一直接调整缩放倍率的操作，R/右键重置恢复 1.0，旋转不改变倍率：非拖动状态下（静止或松手过渡完成后的转台）倍率 ≥1 仍完整取景，拖动锁定期间只改角度、松手后经短时过渡重新取景；推近到 <1 后旋转不会自动恢复全貌" % [float(zoomed_in_state["zoom_factor"]), float(zoomed_out_state["zoom_factor"]), int(zoomed_out_state["framing_rebuild_count"])])
	_send_key(KEY_R)
	await process_frame
	await process_frame

	# 过渡中开始新拖动：取消过渡、把当前已插值到的取景作为新的锁定值，相机原地不跳，续拖仍不重算取景。
	_send_mouse_button(MOUSE_BUTTON_LEFT, true, Vector2(700.0, 450.0))
	for _interrupt_drag_event in 120:
		_send_mouse_motion(Vector2(760.0, 480.0), Vector2(2.0, -0.6))
	await process_frame
	_send_mouse_button(MOUSE_BUTTON_LEFT, false, Vector2(760.0, 480.0))
	await process_frame
	await process_frame
	var interrupt_mid_state: Dictionary = main_node.get_view_state()
	var interrupt_mid_camera: Vector3 = camera.global_position
	_send_mouse_button(MOUSE_BUTTON_LEFT, true, Vector2(700.0, 450.0))
	await process_frame
	var interrupt_new_drag_state: Dictionary = main_node.get_view_state()
	var interrupt_press_move_m: float = interrupt_mid_camera.distance_to(camera.global_position)
	_send_mouse_motion(Vector2(720.0, 460.0), Vector2(20.0, 10.0))
	await process_frame
	var interrupt_dragged_state: Dictionary = main_node.get_view_state()
	_send_mouse_button(MOUSE_BUTTON_LEFT, false, Vector2(720.0, 460.0))
	await process_frame
	var interrupt_ok: bool = bool(interrupt_mid_state["settling"]) and bool(interrupt_new_drag_state["dragging"]) and not bool(interrupt_new_drag_state["settling"]) and interrupt_press_move_m <= 0.005 and (interrupt_new_drag_state["target"] as Vector3).distance_to(interrupt_mid_state["target"] as Vector3) <= 1e-4 and absf(float(interrupt_new_drag_state["fit_distance"]) - float(interrupt_mid_state["fit_distance"])) <= 1e-4 and int(interrupt_new_drag_state["framing_rebuild_count"]) == int(interrupt_mid_state["framing_rebuild_count"]) and bool(interrupt_dragged_state["dragging"]) and int(interrupt_dragged_state["framing_rebuild_count"]) == int(interrupt_new_drag_state["framing_rebuild_count"]) and not is_equal_approx(float(interrupt_dragged_state["yaw_deg"]), float(interrupt_new_drag_state["yaw_deg"]))
	_check(interrupt_ok, "过渡中开始新拖动：以当前插值取景为新锁定且不跳变", "过渡中 settling=%s、按下左键前 target/fit 已插值；(%.3f, %.3f, %.3f) 与 %.3f；按下左键后 settling=%s、dragging=%s、相机位移 %.5f m，新锁定 target/fit 与按下瞬间插值差 ≤ 0.0001；续拖 20px 后 yaw %.2f° → %.2f°，framing_rebuild_count 保持 %d" % [str(bool(interrupt_mid_state["settling"])), (interrupt_mid_state["target"] as Vector3).x, (interrupt_mid_state["target"] as Vector3).y, (interrupt_mid_state["target"] as Vector3).z, float(interrupt_mid_state["fit_distance"]), str(bool(interrupt_new_drag_state["settling"])), str(bool(interrupt_new_drag_state["dragging"])), interrupt_press_move_m, float(interrupt_new_drag_state["yaw_deg"]), float(interrupt_dragged_state["yaw_deg"]), int(interrupt_dragged_state["framing_rebuild_count"])])
	_send_key(KEY_R)
	await process_frame
	await process_frame

	# 过渡中滚轮缩放：缩放立即生效但不打断过渡，过渡逐帧仍不重算取景。
	_send_mouse_button(MOUSE_BUTTON_LEFT, true, Vector2(700.0, 450.0))
	for _wheel_drag_event in 120:
		_send_mouse_motion(Vector2(760.0, 480.0), Vector2(2.0, -0.6))
	await process_frame
	_send_mouse_button(MOUSE_BUTTON_LEFT, false, Vector2(760.0, 480.0))
	await process_frame
	await process_frame
	var wheel_mid_state: Dictionary = main_node.get_view_state()
	var wheel_count_during: int = int(wheel_mid_state["framing_rebuild_count"])
	_send_mouse_button(MOUSE_BUTTON_WHEEL_UP, true, Vector2(800.0, 450.0))
	await process_frame
	var wheel_after_state: Dictionary = main_node.get_view_state()
	var wheel_settle_frames: int = 0
	while bool(main_node.get_view_state()["settling"]) and wheel_settle_frames < 600:
		await process_frame
		wheel_settle_frames += 1
	var wheel_end_state: Dictionary = main_node.get_view_state()
	var wheel_ok: bool = bool(wheel_mid_state["settling"]) and absf(float(wheel_mid_state["zoom_factor"]) - 1.0) <= 1e-6 and absf(float(wheel_after_state["zoom_factor"]) - 0.9) <= 0.001 and bool(wheel_after_state["settling"]) and int(wheel_after_state["framing_rebuild_count"]) == wheel_count_during and int(wheel_end_state["framing_rebuild_count"]) == wheel_count_during and not bool(wheel_end_state["settling"]) and absf(float(wheel_end_state["zoom_factor"]) - 0.9) <= 0.001 and wheel_settle_frames >= 1
	_check(wheel_ok, "过渡中滚轮缩放：立即缩放且过渡继续、不重算取景", "过渡中滚轮上滚一格：zoom 1.000 → %.3f，settling 仍为 %s，framing_rebuild_count 保持 %d；继续等待 %d 帧后过渡结束 settling=false、zoom=%.3f、计数仍为 %d" % [float(wheel_after_state["zoom_factor"]), str(bool(wheel_after_state["settling"])), int(wheel_after_state["framing_rebuild_count"]), wheel_settle_frames, float(wheel_end_state["zoom_factor"]), int(wheel_end_state["framing_rebuild_count"])])
	_send_key(KEY_R)
	await process_frame
	await process_frame

	# 过渡中种子重建：显式重建取消过渡并立即按新地形完整取景，不把旧过渡继续套在新地形上。
	var rebuild_seed: int = 424242 if terrain_default_seed != 424242 else 424243
	var rebuild_heights_hash_before: int = hash(terrain.get("heights_m"))
	var rebuild_generation_before: int = int(terrain.get("generation_count"))
	_send_mouse_button(MOUSE_BUTTON_LEFT, true, Vector2(700.0, 450.0))
	for _rebuild_drag_event in 120:
		_send_mouse_motion(Vector2(760.0, 480.0), Vector2(2.0, -0.6))
	await process_frame
	_send_mouse_button(MOUSE_BUTTON_LEFT, false, Vector2(760.0, 480.0))
	await process_frame
	var rebuild_mid_state: Dictionary = main_node.get_view_state()
	seed_spin.value = float(rebuild_seed)
	await process_frame
	await process_frame
	var rebuild_after_state: Dictionary = main_node.get_view_state()
	var rebuild_heights: PackedFloat32Array = terrain.get("heights_m") as PackedFloat32Array
	var rebuild_independent_lakes: Array[Dictionary] = _independent_lakes(rebuild_heights, side_vertices, cell_m, half_m, water_margin_m)
	var rebuild_water_root: Node3D = terrain.get("water_root") as Node3D
	var rebuild_water_ok: bool = rebuild_independent_lakes.size() == int(terrain.get("water_basin_count")) and rebuild_water_root != null and rebuild_independent_lakes.size() == rebuild_water_root.get_child_count()
	var rebuild_fit: Dictionary = _measure_fit(camera, terrain.get("fit_points_m") as PackedVector3Array, rebuild_after_state["view_center_ndc"], rebuild_after_state["view_half_ndc"])
	var rebuild_ok: bool = bool(rebuild_mid_state["settling"]) and not bool(rebuild_after_state["settling"]) and not bool(rebuild_after_state["dragging"]) and int(terrain.get("noise_seed")) == rebuild_seed and int(terrain.get("generation_count")) == rebuild_generation_before + 1 and hash(terrain.get("heights_m")) != rebuild_heights_hash_before and rebuild_water_ok and int(rebuild_fit["outside"]) == 0 and int(rebuild_after_state["framing_rebuild_count"]) >= int(rebuild_mid_state["framing_rebuild_count"]) + 1
	_check(rebuild_ok, "过渡中种子重建：取消过渡并立即按新地形完整取景", "过渡中 settling=%s；把种子改为 %d 后：settling=%s、dragging=%s、generation %d → %d、高度哈希变化=%s、独立 BFS 湖泊 %d 个与水体节点一致、取景越界 %d、framing_rebuild_count %d → %d" % [str(bool(rebuild_mid_state["settling"])), rebuild_seed, str(bool(rebuild_after_state["settling"])), str(bool(rebuild_after_state["dragging"])), rebuild_generation_before, int(terrain.get("generation_count")), str(hash(terrain.get("heights_m")) != rebuild_heights_hash_before), rebuild_independent_lakes.size(), int(rebuild_fit["outside"]), int(rebuild_mid_state["framing_rebuild_count"]), int(rebuild_after_state["framing_rebuild_count"])])
	seed_spin.value = float(terrain_default_seed)
	await process_frame
	await process_frame
	_send_key(KEY_R)
	await process_frame
	await process_frame

	# 转台：开启时一次性计算整圈安全取景，之后逐帧只改角度；这里真正逐帧读取状态，断言每帧重建计数不增且 yaw 持续推进。
	var turntable_state_before: Dictionary = main_node.get_view_state()
	var turntable_count_before: int = int(turntable_state_before["framing_rebuild_count"])
	_send_key(KEY_SPACE)
	await process_frame
	await process_frame
	var turntable_state_enabled: Dictionary = main_node.get_view_state()
	var turntable_tracking_count: int = int(turntable_state_enabled["framing_rebuild_count"])
	var turntable_frame_count: int = 30
	var turntable_count_violations: int = 0
	var turntable_yaw_progress_failures: int = 0
	var turntable_static_violations: int = 0
	var turntable_min_frame_progress_deg: float = INF
	var turntable_advance_deg: float = 0.0
	var turntable_first_frame_delta_deg: float = 0.0
	var turntable_previous_yaw: float = float(turntable_state_enabled["yaw_deg"])
	for turntable_frame in turntable_frame_count:
		await process_frame
		var turntable_frame_state: Dictionary = main_node.get_view_state()
		var frame_yaw_delta: float = wrapf(float(turntable_frame_state["yaw_deg"]) - turntable_previous_yaw, -180.0, 180.0)
		if turntable_frame == 0:
			turntable_first_frame_delta_deg = frame_yaw_delta
		turntable_advance_deg += frame_yaw_delta
		turntable_min_frame_progress_deg = minf(turntable_min_frame_progress_deg, frame_yaw_delta)
		if frame_yaw_delta <= 0.0:
			turntable_yaw_progress_failures += 1
		turntable_previous_yaw = float(turntable_frame_state["yaw_deg"])
		if int(turntable_frame_state["framing_rebuild_count"]) != turntable_tracking_count:
			turntable_count_violations += 1
		if (turntable_frame_state["target"] as Vector3).distance_to(turntable_state_enabled["target"] as Vector3) > 1e-5 or absf(float(turntable_frame_state["fit_distance"]) - float(turntable_state_enabled["fit_distance"])) > 1e-5:
			turntable_static_violations += 1
	var turntable_state_running: Dictionary = main_node.get_view_state()
	var turntable_safety: Dictionary = _measure_turntable_angles(turntable_state_running["target"] as Vector3, float(turntable_state_running["fit_distance"]), float(turntable_state_running["zoom_factor"]), float(turntable_state_running["pitch_deg"]), camera, restored_fit_points, turntable_state_running["view_center_ndc"] as Vector2, turntable_state_running["view_half_ndc"] as Vector2, 15.0)
	var turntable_running_ok: bool = bool(turntable_state_enabled["turntable_enabled"]) and not bool(turntable_state_enabled["settling"]) and int(turntable_state_enabled["framing_rebuild_count"]) == turntable_count_before + 1 and turntable_count_violations == 0 and turntable_yaw_progress_failures == 0 and turntable_min_frame_progress_deg > 0.0 and turntable_advance_deg > 0.001 and turntable_static_violations == 0 and int(turntable_safety["outside"]) == 0
	_check(turntable_running_ok, "转台真逐帧断言：每帧重建计数不增、yaw 持续推进且整圈不裁切", "按空格开启后 framing_rebuild_count %d → %d（仅开启时 +1，settling=%s）；连续 %d 帧逐帧读取：重建计数违规 %d 帧、yaw 未推进 %d 帧、注视点/取景距离变化 %d 帧；累计 yaw 前进 %.3f°、单帧最小推进 %.4f°（首帧 %.4f°）；对 0°~345° 共 24 个方向独立投影核对：越界 %d 个点、最大越界量 %.5f" % [turntable_count_before, turntable_tracking_count, str(bool(turntable_state_enabled["settling"])), turntable_frame_count, turntable_count_violations, turntable_yaw_progress_failures, turntable_static_violations, turntable_advance_deg, turntable_min_frame_progress_deg, turntable_first_frame_delta_deg, int(turntable_safety["outside"]), float(turntable_safety["max_excess"])])
	_send_key(KEY_SPACE)
	await process_frame
	await process_frame
	var turntable_state_disabled: Dictionary = main_node.get_view_state()
	var turntable_disabled_fit: Dictionary = _measure_fit(camera, restored_fit_points, turntable_state_disabled["view_center_ndc"], turntable_state_disabled["view_half_ndc"])
	var turntable_stop_ok: bool = not bool(turntable_state_disabled["turntable_enabled"]) and not bool(turntable_state_disabled["settling"]) and int(turntable_state_disabled["framing_rebuild_count"]) == turntable_count_before + 2 and int(turntable_disabled_fit["outside"]) == 0
	_check(turntable_stop_ok, "关闭转台后恢复紧致取景", "再按空格关闭转台：framing_rebuild_count %d → %d（+1），当前 yaw=%.2f°，取景越界 %d、最大越界量 %.5f" % [turntable_count_before + 1, int(turntable_state_disabled["framing_rebuild_count"]), float(turntable_state_disabled["yaw_deg"]), int(turntable_disabled_fit["outside"]), float(turntable_disabled_fit["max_excess"])])

	# ==================== 十、面板折叠、界面显隐与 1280×720 适配 ====================
	_send_key(KEY_R)
	await process_frame
	await process_frame
	var expanded_state: Dictionary = main_node.get_view_state()
	var collapse_framing_before: int = int(expanded_state["framing_rebuild_count"])
	var expanded_reserved: float = float(panel.call("get_reserved_right_px"))
	collapse_button.pressed.emit()
	await process_frame
	await process_frame
	var collapsed_panel_state: bool = bool(panel.call("is_collapsed"))
	var collapsed_reserved: float = float(panel.call("get_reserved_right_px"))
	var collapsed_rect: Rect2 = panel_control.get_global_rect()
	var collapsed_view_state: Dictionary = main_node.get_view_state()
	var collapsed_fit: Dictionary = _measure_fit(camera, restored_fit_points, collapsed_view_state["view_center_ndc"], collapsed_view_state["view_half_ndc"])
	var collapse_ok: bool = collapsed_panel_state and absf(collapsed_reserved - 240.0) <= 0.5 and absf(collapsed_rect.size.x - 204.0) <= 2.0 and int(collapsed_view_state["framing_rebuild_count"]) == collapse_framing_before + 1 and int(collapsed_fit["outside"]) == 0 and float(collapsed_view_state["view_half_ndc"].x) > float(expanded_state["view_half_ndc"].x) + 0.01
	_check(collapse_ok, "面板折叠后收窄并重新取景", "折叠前预留 %.0fpx、内容区半宽 %.3f；折叠后面板宽 %.0fpx（期望 204）、预留 %.0fpx、内容区半宽 %.3f，framing_rebuild_count +1，取景越界 %d" % [expanded_reserved, float(expanded_state["view_half_ndc"].x), collapsed_rect.size.x, collapsed_reserved, float(collapsed_view_state["view_half_ndc"].x), int(collapsed_fit["outside"])])
	collapse_button.pressed.emit()
	await process_frame
	await process_frame
	var expanded_again_state: Dictionary = main_node.get_view_state()
	var expanded_again_fit: Dictionary = _measure_fit(camera, restored_fit_points, expanded_again_state["view_center_ndc"], expanded_again_state["view_half_ndc"])
	var expand_ok: bool = not bool(panel.call("is_collapsed")) and absf(float(panel.call("get_reserved_right_px")) - 372.0) <= 0.5 and int(expanded_again_state["framing_rebuild_count"]) == collapse_framing_before + 2 and int(expanded_again_fit["outside"]) == 0
	_check(expand_ok, "面板展开后恢复右侧预留", "再次点击折叠按钮：展开=%s，预留 %.0fpx（期望 372），framing_rebuild_count +2，取景越界 %d" % [str(not bool(panel.call("is_collapsed"))), float(panel.call("get_reserved_right_px")), int(expanded_again_fit["outside"])])

	var hide_framing_before: int = int(main_node.get("framing_rebuild_count"))
	main_node.call("set_hint_visible", false)
	await process_frame
	await process_frame
	var hidden_state: Dictionary = main_node.get_view_state()
	var hidden_center: Vector2 = hidden_state["view_center_ndc"]
	var hidden_half: Vector2 = hidden_state["view_half_ndc"]
	var hidden_fit: Dictionary = _measure_fit(camera, restored_fit_points, hidden_center, hidden_half)
	var hide_ok: bool = not ui_layer.visible and not panel_control.is_visible_in_tree() and not hint_panel.is_visible_in_tree() and hidden_center.length() <= 1e-5 and absf(hidden_half.x - 0.86) <= 0.01 and absf(hidden_half.y - 0.86) <= 0.01 and int(main_node.get("framing_rebuild_count")) == hide_framing_before + 1 and int(hidden_fit["outside"]) == 0
	_check(hide_ok, "隐藏界面：面板与提示一起隐藏并铺满整幅视口", "set_hint_visible(false) 后 UI 可见=%s、面板可见=%s、提示可见=%s；内容区中心 (%.3f, %.3f)、半宽高 (%.3f, %.3f)（期望 0,0 与 0.86），framing_rebuild_count +1，取景越界 %d" % [str(ui_layer.visible), str(panel_control.is_visible_in_tree()), str(hint_panel.is_visible_in_tree()), hidden_center.x, hidden_center.y, hidden_half.x, hidden_half.y, int(hidden_fit["outside"])])
	var show_framing_before: int = int(main_node.get("framing_rebuild_count"))
	main_node.call("set_hint_visible", true)
	await process_frame
	await process_frame
	var shown_state: Dictionary = main_node.get_view_state()
	var shown_fit: Dictionary = _measure_fit(camera, restored_fit_points, shown_state["view_center_ndc"], shown_state["view_half_ndc"])
	var show_ok: bool = ui_layer.visible and panel_control.is_visible_in_tree() and hint_panel.is_visible_in_tree() and int(main_node.get("framing_rebuild_count")) == show_framing_before + 1 and int(shown_fit["outside"]) == 0
	_check(show_ok, "显示界面：恢复面板+提示与内容区取景", "set_hint_visible(true) 后 UI 可见=%s，framing_rebuild_count +1，内容区中心 (%.3f, %.3f)、半宽高 (%.3f, %.3f)，取景越界 %d" % [str(ui_layer.visible), float(shown_state["view_center_ndc"].x), float(shown_state["view_center_ndc"].y), float(shown_state["view_half_ndc"].x), float(shown_state["view_half_ndc"].y), int(shown_fit["outside"])])

	# 1280×720 适配：面板、提示都必须在窗口内且不重叠；地形按新的内容区完整取景。
	root.size = SMALL_WINDOW_SIZE
	await process_frame
	await process_frame
	await process_frame
	var small_view_state: Dictionary = main_node.get_view_state()
	var small_panel_rect: Rect2 = panel_control.get_global_rect()
	var small_hint_rect: Rect2 = hint_panel.get_global_rect()
	var small_viewport_rect := Rect2(Vector2.ZERO, Vector2(SMALL_WINDOW_SIZE))
	var small_fit: Dictionary = _measure_fit(camera, restored_fit_points, small_view_state["view_center_ndc"], small_view_state["view_half_ndc"])
	var small_center: Vector2 = small_view_state["view_center_ndc"]
	var small_half: Vector2 = small_view_state["view_half_ndc"]
	var small_right_limit: float = (small_center.x + small_half.x + 1.0) * 0.5 * SMALL_WINDOW_SIZE.x
	var small_bottom_limit: float = (1.0 - (small_center.y - small_half.y)) * 0.5 * SMALL_WINDOW_SIZE.y
	var small_ok: bool = small_viewport_rect.encloses(small_panel_rect) and small_viewport_rect.encloses(small_hint_rect) and not small_panel_rect.intersects(small_hint_rect) and int(small_fit["outside"]) == 0 and small_right_limit <= small_panel_rect.position.x + 0.5 and small_bottom_limit <= small_hint_rect.position.y + 0.5
	_check(small_ok, "1280×720 适配：界面不溢出且不遮挡地形", "视口 1280×720；面板矩形 %s，提示条矩形 %s，均在窗口内且不相交；内容区 NDC 中心 (%.3f, %.3f)、半宽高 (%.3f, %.3f)，取景越界 %d；内容区右缘 %.1fpx ≤ 面板左缘 %.1fpx，下缘 %.1fpx ≤ 提示条上缘 %.1fpx" % [str(small_panel_rect), str(small_hint_rect), small_center.x, small_center.y, small_half.x, small_half.y, int(small_fit["outside"]), small_right_limit, small_panel_rect.position.x, small_bottom_limit, small_hint_rect.position.y])
	root.size = DESIGN_WINDOW_SIZE
	await process_frame
	await process_frame
	await process_frame
	var back_state: Dictionary = main_node.get_view_state()
	var back_fit: Dictionary = _measure_fit(camera, restored_fit_points, back_state["view_center_ndc"], back_state["view_half_ndc"])
	_check(int(back_fit["outside"]) == 0 and root.size == DESIGN_WINDOW_SIZE and absf(float(back_state["view_half_ndc"].x) - float(shown_state["view_half_ndc"].x)) <= 1e-4, "视口从 1280×720 恢复到 1600×900", "视口恢复 %s，取景内容区半宽 %.3f 与缩放前一致（差 %.6f），取景越界 %d" % [str(root.size), float(back_state["view_half_ndc"].x), absf(float(back_state["view_half_ndc"].x) - float(shown_state["view_half_ndc"].x)), int(back_fit["outside"])])

	# ==================== 十一、scripts/ 目录中文注释审计 ====================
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
	_check(script_files.size() == EXPECTED_SCRIPTS_IN_SCOPE and unreadable_scripts == 0 and scripts_without_comments == 0 and non_chinese_comment_lines == 0, "scripts/ 目录 %d 个 .gd 的中文注释" % EXPECTED_SCRIPTS_IN_SCOPE, "审计范围仅限 scripts/ 目录下的 %d 个 .gd：实测 %d 个文件、%d 条注释，不含汉字的注释 %d 条，无法加载的脚本 %d 个；validation/ 等其余脚本由独立验收负责；明细：%s" % [EXPECTED_SCRIPTS_IN_SCOPE, script_files.size(), total_comment_lines, non_chinese_comment_lines, unreadable_scripts, "；".join(comment_summary_parts)])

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
	print("[自检范围] 中文注释审计仅覆盖 scripts/ 目录下的 %d 个 .gd；validation/ 等其余脚本由独立验收负责。" % EXPECTED_SCRIPTS_IN_SCOPE)
	if main_node != null and is_instance_valid(main_node):
		main_node.queue_free()
	await process_frame
	quit(1 if _failed > 0 else 0)


## 读取当前地形脚本里的水位值；水位按验收口径恒为 0，这里用辅助函数读取以便断言与测量使用同一来源。
func water_level_m_of(terrain: Node) -> float:
	return float(terrain.get("water_level_m"))


## 用与主场景相同参数重建一个参考 FastNoiseLite；只用于逐顶点复算，不参与工程实际生成。
func _build_reference_noise(terrain: Node) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.seed = int(terrain.get("noise_seed"))
	noise.frequency = float(terrain.get("noise_frequency"))
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = int(terrain.get("fractal_octaves"))
	noise.fractal_gain = float(terrain.get("fractal_gain"))
	noise.fractal_lacunarity = float(terrain.get("fractal_lacunarity"))
	noise.fractal_weighted_strength = 0.0
	return noise


## 独立计算高度格点序列：把 min/max 排序成 low/high，按 1 + k×间隔 收集范围内的格点；范围内无格点时返回 [中点] 作为降级常数。
func _independent_levels(min_value: float, max_value: float, interval: int) -> PackedFloat32Array:
	var low: float = minf(min_value, max_value)
	var high: float = maxf(min_value, max_value)
	var step: float = float(maxi(interval, 1))
	var k_low: int = ceili((low - 1.0) / step - 1e-9)
	var k_high: int = floori((high - 1.0) / step + 1e-9)
	var levels := PackedFloat32Array()
	for k in range(k_low, k_high + 1):
		levels.append(1.0 + float(k) * step)
	if levels.is_empty():
		levels.append((low + high) * 0.5)
	return levels


## 判断高度是否落在“锚点 1、步长 interval”的格点上：换算 (h-1)/interval 后检查与最近整数之差，容差用于吸收浮点误差。
func _is_on_lattice(value: float, interval: int) -> bool:
	var step: float = float(maxi(interval, 1))
	var ratio: float = (value - 1.0) / step
	return absf(ratio - round(ratio)) <= 1e-4


## 对网格顶点坐标重新采样参考噪声并按给定格点序列量化，返回期望高度、最大偏差、超差数量与原始采样范围（独立于生成器的复算）。
func _quantized_heights_from_noise(vertices: PackedVector3Array, noise: FastNoiseLite, levels: PackedFloat32Array) -> Dictionary:
	var raw_values := PackedFloat32Array()
	raw_values.resize(vertices.size())
	var raw_min: float = INF
	var raw_max: float = -INF
	for vertex_index in vertices.size():
		var raw: float = noise.get_noise_2d(vertices[vertex_index].x, vertices[vertex_index].z)
		raw_values[vertex_index] = raw
		raw_min = minf(raw_min, raw)
		raw_max = maxf(raw_max, raw)
	var span: float = raw_max - raw_min
	var level_count: int = levels.size()
	var expected := PackedFloat32Array()
	expected.resize(vertices.size())
	var max_dev: float = 0.0
	var mismatches: int = 0
	for vertex_index in vertices.size():
		var normalized_t: float = 0.0 if span <= 1e-9 else (raw_values[vertex_index] - raw_min) / span
		var level_index: int = 0
		if level_count > 1:
			level_index = clampi(roundi(normalized_t * float(level_count - 1)), 0, level_count - 1)
		expected[vertex_index] = levels[level_index]
		var deviation: float = absf(expected[vertex_index] - vertices[vertex_index].y)
		max_dev = maxf(max_dev, deviation)
		if deviation > HEIGHT_TOLERANCE_M:
			mismatches += 1
	return {"expected": expected, "max_dev": max_dev, "mismatches": mismatches, "raw_min": raw_min, "raw_max": raw_max}


## 统计顶点高度：实测最小/最大/均值/标准差、负高度顶点数，并把 heights_m 与网格顶点 Y 逐项比对（长度差也计入不一致项）。
func _measure_heights(vertices: PackedVector3Array, heights: PackedFloat32Array, water_level: float) -> Dictionary:
	var measured_min: float = INF
	var measured_max: float = -INF
	var sum: float = 0.0
	var sum_squares: float = 0.0
	var negative_count: int = 0
	for vertex_index in vertices.size():
		var height: float = vertices[vertex_index].y
		measured_min = minf(measured_min, height)
		measured_max = maxf(measured_max, height)
		sum += height
		sum_squares += height * height
		if height < water_level:
			negative_count += 1
	var mean: float = sum / float(vertices.size())
	var std: float = sqrt(maxf(sum_squares / float(vertices.size()) - mean * mean, 0.0))
	var array_mismatches: int = absi(heights.size() - vertices.size())
	var max_array_delta: float = 0.0
	for vertex_index in mini(heights.size(), vertices.size()):
		var delta: float = absf(heights[vertex_index] - vertices[vertex_index].y)
		max_array_delta = maxf(max_array_delta, delta)
		if delta > HEIGHT_TOLERANCE_M:
			array_mismatches += 1
	return {"measured_min": measured_min, "measured_max": measured_max, "measured_mean": mean, "measured_std": std, "negative_count": negative_count, "height_array_mismatches": array_mismatches, "max_array_delta": max_array_delta}


## 独立遍历湖泊：以 heights 为图，h < 0 为负顶点；负顶点按（高度升序，索引升序）排序，从最低未访问负顶点做 4 邻域 BFS，遇 h >= 0 停止。
## 返回与生成器同顺序、同口径的分量记录：顶点索引（升序）、最低高度、方盒尺寸/中心/范围（XZ 取 min-cell/2..max+cell/2，顶面 0，底面 = 最低高度 - 余量）。
func _independent_lakes(heights: PackedFloat32Array, n: int, cell: float, half: float, margin: float) -> Array[Dictionary]:
	var visited := PackedByteArray()
	visited.resize(n * n)
	var negatives: Array[int] = []
	for vertex_index in n * n:
		if heights[vertex_index] < 0.0:
			negatives.append(vertex_index)
	negatives.sort_custom(func(a: int, b: int) -> bool:
		if heights[a] == heights[b]:
			return a < b
		return heights[a] < heights[b]
	)
	var neighbors: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	var lakes: Array[Dictionary] = []
	for start_index in negatives:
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
			for offset in neighbors:
				var next_ix: int = current_ix + offset.x
				var next_iz: int = current_iz + offset.y
				if next_ix < 0 or next_ix >= n or next_iz < 0 or next_iz >= n:
					continue
				var next_index: int = next_iz * n + next_ix
				if visited[next_index] == 0 and heights[next_index] < 0.0:
					visited[next_index] = 1
					queue.append(next_index)
		var min_height: float = INF
		var max_height: float = -INF
		var min_ix: int = n
		var max_ix: int = -1
		var min_iz: int = n
		var max_iz: int = -1
		for member_index in members:
			min_height = minf(min_height, heights[member_index])
			max_height = maxf(max_height, heights[member_index])
			min_ix = mini(min_ix, member_index % n)
			max_ix = maxi(max_ix, member_index % n)
			min_iz = mini(min_iz, member_index / n)
			max_iz = maxi(max_iz, member_index / n)
		members.sort()
		var box_min_x: float = -half + float(min_ix) * cell - cell * 0.5
		var box_max_x: float = -half + float(max_ix) * cell + cell * 0.5
		var box_min_z: float = -half + float(min_iz) * cell - cell * 0.5
		var box_max_z: float = -half + float(max_iz) * cell + cell * 0.5
		var bottom: float = min_height - margin
		lakes.append({
			"vertex_indices": PackedInt32Array(members),
			"vertex_count": members.size(),
			"min_height_m": min_height,
			"max_height_m": max_height,
			"box_size_m": Vector3(box_max_x - box_min_x, -bottom, box_max_z - box_min_z),
			"box_center_m": Vector3((box_min_x + box_max_x) * 0.5, bottom * 0.5, (box_min_z + box_max_z) * 0.5),
			"box_bounds_min_m": Vector3(box_min_x, bottom, box_min_z),
			"box_bounds_max_m": Vector3(box_max_x, 0.0, box_max_z)
		})
	return lakes


## 把一组独立 BFS 湖泊与 Terrain 的节点/记录逐项核对（数量、顶底高度、每个负顶点虚拟单元格外沿是否被方盒水平范围覆盖、材质、共用性、取景点数），返回 ok 与中文摘要。
func _verify_water_against_heights(terrain: Node, heights: PackedFloat32Array, n: int, cell: float, half: float, margin: float) -> Dictionary:
	var lakes: Array[Dictionary] = _independent_lakes(heights, n, cell, half, margin)
	var water_root: Node3D = terrain.get("water_root") as Node3D
	var records: Array = terrain.get("water_records") as Array
	var nodes: Array = water_root.get_children() if water_root != null else []
	var material: StandardMaterial3D = terrain.get("water_material") as StandardMaterial3D
	var errors: int = 0
	if lakes.size() != int(terrain.get("water_basin_count")) or lakes.size() != nodes.size() or lakes.size() != records.size():
		errors += 1
	for lake_index in lakes.size():
		var lake: Dictionary = lakes[lake_index]
		var node: MeshInstance3D = nodes[lake_index] as MeshInstance3D
		var box: BoxMesh = node.mesh as BoxMesh if node != null and node.mesh is BoxMesh else null
		if box == null or box.material != material or material == null or material.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA:
			errors += 1
			continue
		var size: Vector3 = box.size
		var center: Vector3 = node.position
		var expected_size: Vector3 = lake["box_size_m"]
		var expected_center: Vector3 = lake["box_center_m"]
		if size.distance_to(expected_size) > 1e-3 or center.distance_to(expected_center) > 1e-3:
			errors += 1
		if absf(center.y + size.y * 0.5) > 1e-4 or center.y - size.y * 0.5 > float(lake["min_height_m"]) + 1e-4:
			errors += 1
		if node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			errors += 1
		# 覆盖断言：该洼地每个负顶点按“虚拟单元格外沿”向四周各扩半格（cell/2），必须完全落在方盒的水平范围内。
		var box_left: float = center.x - size.x * 0.5
		var box_right: float = center.x + size.x * 0.5
		var box_back: float = center.z - size.z * 0.5
		var box_front: float = center.z + size.z * 0.5
		for member_index in lake["vertex_indices"] as PackedInt32Array:
			var member_x: float = -half + float(int(member_index) % n) * cell
			var member_z: float = -half + float(int(member_index) / n) * cell
			if member_x - cell * 0.5 < box_left - 1e-4 or member_x + cell * 0.5 > box_right + 1e-4 or member_z - cell * 0.5 < box_back - 1e-4 or member_z + cell * 0.5 > box_front + 1e-4:
				errors += 1
	var fit_count: int = (terrain.get("fit_points_m") as PackedVector3Array).size()
	var expected_fit_count: int = n * n + 8 + 8 * lakes.size()
	if fit_count != expected_fit_count:
		errors += 1
	var summary: String = "独立 BFS 湖泊 %d 个与水体节点/记录逐项核对（含逐顶点虚拟单元格外沿覆盖），异常 %d 项；取景点 %d 个（期望 %d）" % [lakes.size(), errors, fit_count, expected_fit_count]
	return {"ok": errors == 0, "summary": summary}


## 湖泊大小的中文摘要列表，用于打印每个连通洼地的顶点数。
func _lake_sizes(lakes: Array[Dictionary]) -> Array[int]:
	var sizes: Array[int] = []
	for lake in lakes:
		sizes.append(int(lake["vertex_count"]))
	return sizes


## 把所有湖泊记录拼成确定性签名字符串：用于比较同种子/恢复默认后湖泊是否完全一致（含顶点数、最低/最高高度、方盒与顶点索引哈希）。
func _lake_signature(records: Array) -> String:
	var parts := PackedStringArray()
	for record in records:
		parts.append("%d|%d|%.4f|%.4f|%s|%s|%d" % [int(record["lake_number"]), int(record["vertex_count"]), float(record["min_height_m"]), float(record["max_height_m"]), str(record["box_size_m"]), str(record["box_center_m"]), hash(record["vertex_indices"])])
	return ";".join(parts)


## 比较两份高度数组是否逐项完全一致（长度不同也视为不一致）。
func _heights_equal(a: PackedFloat32Array, b: PackedFloat32Array) -> bool:
	if a.size() != b.size():
		return false
	for value_index in a.size():
		if absf(a[value_index] - b[value_index]) > 1e-6:
			return false
	return true


## 统计两份高度数组中差异超过 1e-6 米的顶点数（长度不同时把长度差也计入）。
func _heights_differ_count(a: PackedFloat32Array, b: PackedFloat32Array) -> int:
	var differences: int = absi(a.size() - b.size())
	for value_index in mini(a.size(), b.size()):
		if absf(a[value_index] - b[value_index]) > 1e-6:
			differences += 1
	return differences


## 把取景点变换到相机空间并统计相对于“内容区中心 ± 半宽高”的越界数量、最大越界量与最近景深。
func _measure_fit(camera: Camera3D, fit_points: PackedVector3Array, center_ndc: Vector2, half_ndc: Vector2) -> Dictionary:
	var viewport_size: Vector2 = root.get_visible_rect().size
	var aspect: float = viewport_size.x / maxf(viewport_size.y, 1.0)
	var camera_inverse: Transform3D = camera.global_transform.affine_inverse()
	var half_height_tan: float = tan(deg_to_rad(camera.fov) * 0.5)
	var half_width_tan: float = half_height_tan * aspect
	var outside: int = 0
	var too_close: int = 0
	var max_excess: float = 0.0
	var nearest_depth: float = INF
	for point in fit_points:
		var in_camera: Vector3 = camera_inverse * point
		var depth: float = -in_camera.z
		nearest_depth = minf(nearest_depth, depth)
		if depth <= camera.near:
			too_close += 1
			continue
		var ndc_x: float = in_camera.x / (depth * half_width_tan)
		var ndc_y: float = in_camera.y / (depth * half_height_tan)
		var excess_x: float = maxf(0.0, absf(ndc_x - center_ndc.x) - half_ndc.x)
		var excess_y: float = maxf(0.0, absf(ndc_y - center_ndc.y) - half_ndc.y)
		var excess: float = maxf(excess_x, excess_y)
		max_excess = maxf(max_excess, excess)
		if excess > FIT_EPSILON_NDC:
			outside += 1
	return {"outside": outside, "too_close": too_close, "max_excess": max_excess, "nearest_depth": nearest_depth}


## 独立核对转台整圈安全取景：使用给定的注视点/自动取景距离/缩放/pitch，对 yaw 采样（默认每 15° 一个）按透视公式投影全部取景点。
func _measure_turntable_angles(target: Vector3, fit_distance: float, zoom_factor: float, pitch_deg: float, camera: Camera3D, fit_points: PackedVector3Array, center_ndc: Vector2, half_ndc: Vector2, yaw_step_deg: float) -> Dictionary:
	var aspect: float = float(root.size.x) / maxf(float(root.size.y), 1.0)
	var half_height_tan: float = tan(deg_to_rad(camera.fov) * 0.5)
	var half_width_tan: float = half_height_tan * aspect
	var offset_pitch_rad: float = deg_to_rad(clampf(pitch_deg, 0.0, 89.0))
	var outside: int = 0
	var max_excess: float = 0.0
	var sample_count: int = int(round(360.0 / yaw_step_deg))
	for sample_index in sample_count:
		var yaw_rad: float = deg_to_rad(float(sample_index) * yaw_step_deg)
		var offset_dir := Vector3(sin(yaw_rad) * cos(offset_pitch_rad), sin(offset_pitch_rad), cos(yaw_rad) * cos(offset_pitch_rad)).normalized()
		var forward: Vector3 = -offset_dir
		var right: Vector3 = forward.cross(Vector3.UP).normalized()
		var up: Vector3 = right.cross(forward).normalized()
		var zoom_distance: float = fit_distance * zoom_factor
		for point in fit_points:
			var relative: Vector3 = point - target
			var depth: float = zoom_distance - relative.dot(offset_dir)
			if depth <= 0.001:
				outside += 1
				continue
			var ndc_x: float = relative.dot(right) / (depth * half_width_tan)
			var ndc_y: float = relative.dot(up) / (depth * half_height_tan)
			var excess: float = maxf(maxf(0.0, absf(ndc_x - center_ndc.x) - half_ndc.x), maxf(0.0, absf(ndc_y - center_ndc.y) - half_ndc.y))
			max_excess = maxf(max_excess, excess)
			if excess > FIT_EPSILON_NDC:
				outside += 1
	return {"outside": outside, "max_excess": max_excess}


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


## 投递一次非重复的键盘按下事件，用于验证 R 键重置视角与空格键开关转台（Esc 退出会让测试进程中途结束，本自检不模拟 Esc 按键）。
func _send_key(keycode: int) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	root.push_input(event)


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
