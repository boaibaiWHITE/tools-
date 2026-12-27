# 柏林噪声地形白模（Godot 4.8）

一个可直接用 Godot 4.8 打开并运行的 3D 白模演示：运行时用 FastNoiseLite 的 Perlin 噪声叠加 FBm 分形生成 **128×128 顶点**的地形高度场，再叠加可读的主/次网格线、切面侧壁与底座，配合自动取景相机、暖色主光 + 冷色补光 + SSAO，在 1600×900、Forward+ 下呈现哑光白模。地形网格、网格线、切面侧壁、底座及其材质由 `Terrain` 脚本在运行时创建；WorldEnvironment、Sun、FillLight、Camera3D、UI 节点以及环境、天空与提示面板等场景资源定义在 `scenes/main.tscn` 中。工程不依赖外部模型、贴图、插件或 C#，主场景与脚本均为纯文本。

| 关键事实 | 默认值 |
| --- | --- |
| 引擎版本 | Godot 4.8（本机实测 `4.8.stable.official.6b1d9928d`） |
| 主场景 | `res://scenes/main.tscn`（入口由 `project.godot` 指定） |
| 默认窗口 / 渲染器 | 1600×900 / Forward+（`forward_plus`） |
| 网格规模 | 128×128 顶点（16,384 个）→ 127×127 单元格（16,129 个）→ 32,258 个三角形 |
| 噪声 | FastNoiseLite `TYPE_PERLIN` + `FRACTAL_FBM`（5 层、种子 20261227、频率 0.035 /米） |
| 地形尺寸 / 高差 | 64 m × 64 m / 11 m（极差/边长 17.19%） |
| 画面 | 程序化天空、暖色主光 + 冷色补光、SSAO、4× MSAA、Filmic 色调映射、哑光黏土材质 |

## 效果截图

三张图都是 Godot 4.8 真实窗口渲染结果（非无头、非离线合成）。文件与尺寸：

**默认视角**（1920×1080，隐藏操作提示）：

![默认视角：1920×1080 哑光白模地形，带网格线、切面和底座](screenshots/terrain_white_model.png)

**默认窗口 + 操作提示**（1600×900，`--show-ui`，与实际运行时的默认窗口一致；提示条含“R/右键：重置视角”，UI 图已按修订后文案重新生成）：

![默认窗口 1600×900，左下角显示含“R/右键：重置视角”的中文操作提示](screenshots/terrain_white_model_ui.png)

**低角度视角**（1920×1080，`--yaw=58 --pitch=22`，用于观察切面与地形边界的高度变化）：

![低角度视图（yaw=58、pitch=22）：可见切面高度随边界地形变化](screenshots/terrain_white_model_low_angle.png)

> 复现命令见[截图复现](#截图复现)。首轮验收时三张图已按命令重渲染并与仓库图逐字节一致；验收反馈修订后（2026-12-27）又把三张图重新渲染到临时目录（仅把 `--output` 指向临时目录，未覆盖仓库文件），三张图与仓库内当前截图 **SHA-256 逐一相同**（环境：Godot 4.8.stable、Windows 11）。其中 UI 图因提示文案更新为“R/右键：重置视角”而重新生成，主图与低角度图未改。

## 环境与版本

- **引擎**：Godot 4.8.stable（实测版本串 `4.8.stable.official.6b1d9928d`）。本机使用的 console 可执行文件为 `D:\!!!something\godot\Godot_v4.8-stable_win64_console.exe`；下文命令中的 `$godot` 指该路径，若 `godot` 已加入 PATH 也可直接替换为 `godot`。仅 Godot 4.8.stable 实测，更早或更晚版本未验证。
- **项目配置**：`config/features` 为 `"4.8"` 与 `"Forward Plus"`，`rendering/rendering_method="forward_plus"`，默认窗口 1600×900，4× MSAA，方向光阴影图 4096。需要可用的图形驱动才能真实渲染；无头模式只用于数值与场景加载校验。
- **依赖**：无 C#/.NET 工程（没有 `.csproj` 或 C# 脚本）、无第三方插件、无外部模型或贴图、无导入素材（`screenshots/.gdignore` 让编辑器不把示例图当资源导入）。
- **实测环境**：Windows 11 家庭中文版（NT 10.0.26120.0），Windows PowerShell 5.1（5.1.26100.2200）；本机未安装 `pwsh`。`.godot/` 是 Godot 自动生成的缓存，已被 `.gitignore` 忽略，不会入库。

## 打开与运行

### 用 Godot 编辑器打开并运行

1. 启动 Godot 4.8，在项目管理器中选择“导入”，定位到本工程目录下的 `project.godot`（`maybe tools` 目录），导入后进入编辑器；也可以在编辑器里用“文件 → 打开项目”。
2. 首次打开时 Godot 会自动扫描并重建 `.godot/` 缓存；工程没有需要导入的外部资源。
3. 按 **F5**（或右上角 ▶ 运行项目）。主场景是 `res://scenes/main.tscn`，运行后立即生成地形并进入默认视角。关闭窗口或按 Esc 退出。

> 编辑器的 3D 视图里 `Terrain` 节点是空的：地表网格、网格线、切面与底座都在运行时由 `Terrain._ready()` 创建，只有运行后（F5）才能看到完整白模。

### 用命令行直接运行

```powershell
$godot   = 'D:\!!!something\godot\Godot_v4.8-stable_win64_console.exe'
$project = 'D:\!!!something\maybe tools'
& $godot --path $project
```

## 操作键位

| 操作 | 行为 |
| --- | --- |
| 按住鼠标左键拖动 | 环绕视角：水平拖动改变 yaw，垂直拖动改变 pitch（灵敏度 `drag_sensitivity_deg_per_pixel = 0.22` 度/像素；pitch 限制在 8°–80°；yaw 环绕 ±180°） |
| 鼠标滚轮 | 缩放：向上滚一格推近（×0.9），向下滚一格拉远（÷0.9）；缩放倍率限制在 0.45–2.1 倍自动取景距离。滚轮是唯一直接调整缩放倍率的操作；`R`/右键重置会把倍率恢复为 1.0，拖动与转台不改变倍率 |
| `R` 键 | 重置视角：恢复 `default_yaw_deg = 40.0`、`default_pitch_deg = 34.0`、缩放 1.0，并停止自动旋转与拖动 |
| 鼠标右键 | 重置视角，行为与 `R` 键完全一致；左下角提示栏已写明“R/右键：重置视角” |
| 空格键 | 开关自动旋转（转台）：开启后每秒绕 Y 轴转 8°，约 45 秒一圈；拖动期间暂停推进，再按一次空格关闭 |
| `Esc` 键 | 退出程序 |
| 窗口失去焦点 | 自动结束拖动状态并恢复箭头光标，避免切回窗口后视角仍“粘”在鼠标上 |

运行窗口左下角的提示文字原文为：

> 左键拖动：环绕视角    滚轮：缩放    R/右键：重置视角    空格：自动旋转    Esc：退出

缩放与旋转的边界（与 `scripts/main.gd` 的注释一致）：滚轮是唯一直接调整缩放倍率的操作；`R`/右键重置会把缩放倍率恢复为 1.0；旋转（左键拖动或空格转台）不改变倍率。倍率 ≥ 1 时，旋转会按新朝向重新取景，主体仍完整入画；用滚轮推近到倍率 < 1 后，旋转保持裁切状态（不会自动恢复全貌），需要按 `R`/右键重置或滚轮拉远恢复。

## 实现原理

### 场景骨架

```
Main (Node3D, scripts/main.gd)
├─ Terrain (Node3D, scripts/terrain_generator.gd)
│    └─ 运行时创建：Surface（地表 MeshInstance3D）/ Wireframe（网格线 MeshInstance3D）/ Plinth（切面与底座 Node3D）
├─ WorldEnvironment (Environment + ProceduralSkyMaterial)
├─ Sun (DirectionalLight3D，暖色主光，四分割阴影)
├─ FillLight (DirectionalLight3D，冷色补光，无阴影)
├─ Camera3D (current = true，FOV 34°，near 0.5，far 800)
└─ UI (CanvasLayer, layer = 10) → HintArea (MarginContainer) → HintPanel (PanelContainer) → HintLabel (Label)
```

### 地形生成（`scripts/terrain_generator.gd`）

1. **网格与采样坐标**：`n = grid_vertices_per_side = 128`，单元格边长 `cell_m = terrain_size_m / (n − 1) = 64 / 127 ≈ 0.503937 m`，半边长 `half_m = 32 m`。按行主序（`索引 = iz × n + ix`）遍历 128×128 个顶点，采样坐标直接用米：`x = −32 + ix × cell_m`、`z = −32 + iz × cell_m`，范围都是 [−32, 32] m。因此改频率直接对应物理比例；但改变网格密度（每边顶点数）会改变采样点集与本次样本极差，归一化后的形态和高度仍可能变化，不能认为“改网格密度不会改变山体形状”。
2. **柏林噪声 + FBm**：`FastNoiseLite.noise_type = TYPE_PERLIN`、`seed = 20261227`、`frequency = 0.035`（主波长约 `1 / 0.035 ≈ 28.57 m`，沿 64 m 边长约铺 2.2 个主周期）、`fractal_type = FRACTAL_FBM`、`fractal_octaves = 5`、`fractal_gain = 0.5`、`fractal_lacunarity = 2.0`、`fractal_weighted_strength = 0.0`。每个顶点调用 `get_noise_2d(x, z)` 取原始样本。
3. **归一化到高度范围**：先收集全部 16,384 个原始样本的真实最小值/最大值（不假设 Perlin 恰好落在 [−1, 1]），再做一次仿射映射：

   `高度 = (原始值 − raw_min) × height_range_m / (raw_max − raw_min)`

   默认参数下实测原始值范围 `−0.5511 ~ 0.4861`（跨度 1.0372），最低顶点正好 0 m、最高顶点正好 11.0 m；均值 5.4767 m、标准差 2.0381 m。归一化使用的是本次采样点集的极值，所以改种子、频率或网格密度都会改变样本极差与最终形态；若极端参数下样本极差为 0，生成器会给出警告并退化为平面。
4. **地表网格**：16,384 个顶点 → 127×127 = 16,129 个四边形单元格；每个单元格按 `a→b→c` 与 `a→c→d` 拆成两个三角形，共 **32,258 个三角形**。顶点顺序为行主序，显式写入法线（高度场斜率 `(−∂h/∂x, 1, −∂h/∂z)` 归一化，内部用中心差分、边界用单侧差分）与 0–1 的 UV。Godot 以顺时针为正面，从上方看 a→b→c→d 为顺时针，三角面朝上。全部合并为一个 `ArrayMesh` 的单个三角面 surface。
5. **网格线**：独立的 `Wireframe` 线图元网格含两个 surface：
   - 次网格线：每一行、每一列的相邻顶点连线，共 65,024 个线端点；颜色 `minor_line_color = (0.16, 0.2, 0.26, 0.42)`，启用 Alpha 混合、无光照着色。
   - 主网格线：索引能被 `major_grid_step = 8` 整除的行/列，加上最外圈，共 17 + 17 = 34 条线、8,636 个线端点；颜色 `major_line_color = (0.07, 0.09, 0.13, 1.0)`，不透明、无光照着色。
   - 防闪烁抬升：次线比地表高 `wire_lift_m = 0.06 m`，主线再高 0.02 m（即 0.08 m）。`Surface` 投影，`Wireframe` 不投影，避免细线在阴影贴图里产生噪点。
6. **切面侧壁与底座**：`Plinth/Skirt` 沿四条边逐段从边界顶点高度拉到 `y = 0`，每条边 127 段、每段 2 个三角形，共 1,016 个三角形、3,048 个顶点（顶点未复用），颜色 `skirt_color = (0.86, 0.845, 0.81, 1.0)`；`Plinth/BaseSlab` 是 `BoxMesh`，尺寸 `64.9 × 1.0 × 64.9 m`（地形 64 m 两侧各外扩 `plinth_rim_m = 0.45 m`），中心在 `y = −0.5 m`，颜色 `plinth_color = (0.8, 0.785, 0.75, 1.0)`。`show_plinth = false` 时整体隐藏。
7. **材质**：地表是逐像素受光的 `StandardMaterial3D`：`albedo_color = surface_color = (0.92, 0.905, 0.875)`、`roughness = 0.9`、`metallic = 0.0`、`metallic_specular = 0.25`、背面剔除；切面与底座粗糙度分别为 0.93 与 0.95。高粗糙度 + 低金属度使表面没有塑料高光，起伏主要靠受光差异与投影表达。

### 相机、交互与提示（`scripts/main.gd`）

- **取景点**：`Terrain.fit_points_m` 由 16,384 个地表顶点（抬升到主线高度 0.08 m）加底座外扩方盒的 8 个角点组成，共 16,392 个。
- **自动取景**：默认 yaw = 40°、pitch = 34°；按当前朝向迭代 5 轮移动注视点，使投影包围盒居中，再求让所有取景点落入 `view_fill_ratio = 0.86` 取景框所需的最小距离，并乘 1.02 作为安全余量。相机 FOV 34°，默认位置约 `(60.19, 54.85, 74.08)`。视口尺寸变化时会自动重新取景。
- **实测取景结果**（1600×900）：16,392 个取景点全部位于 ±0.95 NDC 门槛内，NDC 范围 `X[−0.780, 0.781]`、`Y[−0.835, 0.847]`，最近景深 68.70 m（near = 0.5 m）；中心偏移 `(0.0005, 0.0058)`，四周留白约 左 11.0% / 右 11.0% / 上 7.7% / 下 8.2%。
- **缩放与旋转边界**：`_zoom_factor` 由滚轮直接调整（每格 ×0.9，向下滚取倒数，限制在 0.45–2.1）；`R`/右键重置会把它恢复为 1.0；拖动与转台不改变倍率，只改 yaw/pitch，并按新朝向重算取景距离。因此倍率 ≥ 1 时旋转仍完整取景；推近到倍率 < 1 后旋转保持裁切状态，需 `R`/右键重置或滚轮拉远恢复。
- **交互**：见[操作键位](#操作键位)。`_process` 仅在转台开启且未拖动时推进 yaw 并重新取景；`terrain_regenerated` 信号触发时刷新取景点并重新取景。
- **UI**：整屏 `MarginContainer` 的左下角放置 `PanelContainer` 提示条（四周边距 28/24/28/24 px，深色半透明圆角底板，15 px 系统字体）；`set_hint_visible()` 供截图脚本隐藏/显示提示。

### 光照与环境（`scenes/main.tscn`）

- **天空背景**：`ProceduralSkyMaterial` 顶部 `(0.3, 0.38, 0.5)`、地平线 `(0.58, 0.65, 0.73)`；`Environment.background_mode = 2`（`BG_SKY`）。
- **环境光**：颜色 `(0.62, 0.69, 0.82)`、能量 0.42（`ambient_light_source = 2`，即 COLOR）；反射光来源关闭（`reflected_light_source = 1`，即 DISABLED）；色调映射为 Filmic（`tonemap_mode = 2`），曝光 0.9。
- **SSAO**：开启，半径 1.2、强度 1.6、幂 1.4、细节 0.5、地平线 0.06、锐度 0.98。
- **主光 `Sun`**：方向光，旋转 `(−40, −48, 0)`°、暖白色 `(1, 0.96, 0.9)`、能量 1.5；开启阴影，四分割 PSSM（`directional_shadow_mode = 2`），分割 0.1 / 0.25 / 0.55、混合分割、`fade_start = 0.85`、最远 240 m、`shadow_bias = 0.05`、`shadow_normal_bias = 1.5`、`shadow_blur = 1.3`；实测照射方向约 `(0.57, −0.64, −0.51)`，自上而下。
- **补光 `FillLight`**：方向光，旋转 `(−24, 140, 0)`°、冷色 `(0.7, 0.8, 1)`、能量 0.28、`light_specular = 0.0`、不投影；用于托起背光面的冷暖层次。

## 参数表

以下默认值取自当前代码与场景文件。生成器与相机脚本的导出参数都可以在运行时的检查器里修改；修改后如需地形重建，见[已知限制](#已知限制)。

### `scripts/terrain_generator.gd` 导出参数

| 字段 | 默认值 | 范围 / 说明 |
| --- | --- | --- |
| `grid_vertices_per_side` | `128` | `@export_range(2, 512, 1)`；每边顶点数，单元格数为 `(n−1)²` |
| `terrain_size_m` | `64.0` | `@export_range(4.0, 400.0, 0.5)`；XZ 平面边长（米） |
| `height_range_m` | `11.0` | `@export_range(1.0, 60.0, 0.5)`；归一化后的地表总高差（米），最低 0 m、最高等于该值 |
| `noise_seed` | `20261227` | 随机种子，同参数同种子逐顶点可复现 |
| `noise_frequency` | `0.035` | `@export_range(0.001, 0.5, 0.001)`；基础频率（1/米），约对应 28.57 m 主波长 |
| `fractal_octaves` | `5` | `@export_range(1, 10, 1)`；FBm 倍频层数 |
| `fractal_gain` | `0.5` | `@export_range(0.1, 0.95, 0.01)`；每层振幅衰减系数 |
| `fractal_lacunarity` | `2.0` | `@export_range(1.1, 4.0, 0.05)`；每层频率倍率 |
| `surface_color` | `Color(0.92, 0.905, 0.875, 1.0)` | 地表颜色（略偏暖的浅白） |
| `minor_line_color` | `Color(0.16, 0.2, 0.26, 0.42)` | 次网格线颜色（半透明深石板灰，Alpha 混合） |
| `major_line_color` | `Color(0.07, 0.09, 0.13, 1.0)` | 主网格线颜色（不透明深墨色） |
| `wire_lift_m` | `0.06` | `@export_range(0.0, 0.3, 0.005)`；网格线相对地表的抬升量（米）；主线在此基础上再高 0.02 m |
| `major_grid_step` | `8` | `@export_range(2, 32, 1)`；每多少格出现一条主线（最外圈强制为主线） |
| `show_plinth` | `true` | 是否显示切面侧壁与底座 |
| `plinth_rim_m` | `0.45` | `@export_range(0.0, 2.0, 0.05)`；底座伸出地形的宽度（米） |
| `plinth_thickness_m` | `1.0` | `@export_range(0.1, 3.0, 0.05)`；底座厚度（米），从 y = 0 向下延伸 |
| `skirt_color` | `Color(0.86, 0.845, 0.81, 1.0)` | 切面侧壁颜色 |
| `plinth_color` | `Color(0.8, 0.785, 0.75, 1.0)` | 底座颜色 |

### `scripts/main.gd` 导出参数

| 字段 | 默认值 | 范围 / 说明 |
| --- | --- | --- |
| `default_yaw_deg` | `40.0` | `@export_range(-180.0, 180.0, 0.5)`；默认水平环绕角（度） |
| `default_pitch_deg` | `34.0` | `@export_range(8.0, 85.0, 0.5)`；默认俯视角（度）；实际应用时还会被钳制在 8–80° |
| `view_fill_ratio` | `0.86` | `@export_range(0.5, 0.95, 0.01)`；主体在画面中的最大填充率；内部应用时钳制在 0.3–0.98 |
| `drag_sensitivity_deg_per_pixel` | `0.22` | `@export_range(0.05, 1.0, 0.01)`；拖动灵敏度（度/像素） |
| `turntable_speed_deg_per_second` | `8.0` | `@export_range(0.0, 60.0, 0.5)`；空格转台速度（度/秒） |
| `zoom_step_factor` | `0.9` | `@export_range(0.4, 1.0, 0.01)`；每滚一格的缩放系数，向下滚使用其倒数 |
| `zoom_limits` | `Vector2(0.45, 2.1)` | 缩放倍率的上下限（相对自动取景距离）；滚轮是唯一直接调整倍率的操作，`R`/右键重置会恢复为 1.0，旋转不改变倍率：倍率 ≥ 1 时旋转仍完整取景，推近到 < 1 后旋转保持裁切，需 `R`/右键重置或滚轮拉远恢复 |

其他固定常量：pitch 安全范围 `_MIN_PITCH_DEG = 8.0`、`_MAX_PITCH_DEG = 80.0`；取景安全距离乘数 `1.02`；取景迭代 5 轮。

### 场景、环境与 UI（`scenes/main.tscn`、`project.godot`）

| 位置 | 参数 | 当前值 |
| --- | --- | --- |
| `project.godot` | `application/config/name` | `柏林噪声地形白模` |
| `project.godot` | `application/run/main_scene` | `res://scenes/main.tscn` |
| `project.godot` | `application/config/features` | `"4.8"`、`"Forward Plus"` |
| `project.godot` | `display/window/size/viewport_width` × `..._height` | 1600 × 900 |
| `project.godot` | `rendering/renderer/rendering_method` | `forward_plus` |
| `project.godot` | `rendering/anti_aliasing/quality/msaa_3d` | `2`（4× MSAA，枚举含义经引擎常量核实） |
| `project.godot` | `rendering/lights_and_shadows/directional_shadow/size` | 4096 |
| `project.godot` | `rendering/environment/defaults/default_clear_color` | `(0.11, 0.14, 0.19)` |
| `project.godot` | `application/boot_splash/show_image` / `bg_color` | `false` / `(0.11, 0.14, 0.19)` |
| `ProceduralSkyMaterial` | 天空 / 地面 | 顶部 `(0.3, 0.38, 0.5)`、地平线 `(0.58, 0.65, 0.73)`，`sky_curve = 0.15`，`sky_energy_multiplier = 1.0`；底部 `(0.11, 0.145, 0.2)`、地平线 `(0.47, 0.54, 0.63)`，`ground_curve = 0.12`，`ground_energy_multiplier = 1.0`；`sun_angle_max = 30.0`、`sun_curve = 0.15` |
| `Environment` | 背景 | `background_mode = 2`（`BG_SKY`），天空为上面的 `ProceduralSkyMaterial` |
| `Environment` | 环境光 | `ambient_light_source = 2`（COLOR）、颜色 `(0.62, 0.69, 0.82)`、能量 0.42、`ambient_light_sky_contribution = 0.0`；`reflected_light_source = 1`（DISABLED） |
| `Environment` | 色调映射 | `tonemap_mode = 2`（FILMIC）、`tonemap_exposure = 0.9`、`tonemap_white = 1.0` |
| `Environment` | SSAO | `ssao_enabled = true`、`ssao_radius = 1.2`、`ssao_intensity = 1.6`、`ssao_power = 1.4`、`ssao_detail = 0.5`、`ssao_horizon = 0.06`、`ssao_sharpness = 0.98` |
| `Sun` | 方向与颜色 | `rotation_degrees = (−40, −48, 0)`、`light_color = (1, 0.96, 0.9)`、`light_energy = 1.5` |
| `Sun` | 阴影 | `shadow_enabled = true`、`shadow_bias = 0.05`、`shadow_normal_bias = 1.5`、`shadow_blur = 1.3` |
| `Sun` | 分割阴影 | `directional_shadow_mode = 2`（PSSM 4 分割）、`directional_shadow_split_1/2/3 = 0.1 / 0.25 / 0.55`、`directional_shadow_blend_splits = true`、`directional_shadow_fade_start = 0.85`、`directional_shadow_max_distance = 240.0` |
| `FillLight` | 方向与颜色 | `rotation_degrees = (−24, 140, 0)`、`light_color = (0.7, 0.8, 1)`、`light_energy = 0.28`、`light_specular = 0.0`（未开启阴影） |
| `Camera3D` | 镜头 | `current = true`、`fov = 34.0`、`near = 0.5`、`far = 800.0` |
| `UI/HintArea` | 布局 | 铺满视口（`anchors_preset = 15`），边距 左 28 / 上 24 / 右 28 / 下 24 px |
| `UI/HintPanel` | 样式 | `StyleBoxFlat` 背景 `(0.055, 0.075, 0.105, 0.72)`、圆角 8 px、内边距 左/上/右/下 = 16/9/16/9 px，位于左下角 |
| `UI/HintLabel` | 字体 | 字号 15、字色 `(0.93, 0.95, 0.98)`；`SystemFont` 回退列表：`Microsoft YaHei UI`、`Microsoft YaHei`、`Noto Sans CJK SC`、`PingFang SC`、`sans-serif` |
| `UI/HintLabel` | `text` | `左键拖动：环绕视角    滚轮：缩放    R/右键：重置视角    空格：自动旋转    Esc：退出` |

## 校验方法

### 1. 实现方自检（`scripts/verify_terrain.gd`，27 项）

脚本自带的无头自检，覆盖场景节点、网格规模、逐顶点噪声复算、高度统计、法线、绕序、网格线、材质、环境灯光（含暖色主光 R>G>B 与冷色补光 B>G>R 的断言）、底座、默认取景、拖动/滚轮/重置/转台交互，以及 `scripts/` 目录下 4 个 `.gd` 的中文注释（当前 173 条）。注释审计范围只限 `scripts/`；`validation/` 下的 2 个脚本由独立验收第 19 项审计。自检末尾会显式打印 `[自检范围]` 说明这一点。

```powershell
& $godot --headless --path $project --script res://scripts/verify_terrain.gd
```

预期末尾两行（实测）：

```text
[自检汇总] 通过 27 项，失败 0 项。
[自检范围] 中文注释审计仅覆盖 scripts/ 目录下的 4 个 .gd（173 条注释）；全工程共 6 个脚本，其余 2 个（validation/）由独立验收负责。
```

退出码 0。

### 2. 独立验收（`validation/acceptance_check.gd`，20 项，推荐）

由质量成员独立编写，**不调用也不复述** `scripts/verify_terrain.gd` 的结论：验收所需的设计期望值（128、64 m、11 m、种子 20261227、频率 0.035、5 层、增益 0.5、倍率 2.0 等）写死在验收脚本顶部，网格/极差从实际顶点测量，并用一份新建的独立 `FastNoiseLite` 重采样全部 16,384 个顶点复算高度。验收脚本对工程只读，可用时以非零退出码表示失败。

**一键运行**（Windows PowerShell 5.1 实测；本机没有 `pwsh`）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File 'D:\!!!something\maybe tools\validation\run_acceptance.ps1'
```

包装脚本也可以用 `-GodotExe '<console 可执行文件>'` 显式指定引擎；未指定时按 `环境变量 GODOT_BIN` → 工程上级目录的 `godot\Godot_v4.8-stable_win64_console.exe` → `PATH` 中的 `godot` 顺序查找，并要求版本号以 `4.8.` 开头。本机无参数运行时会自动命中 `D:\!!!something\godot\Godot_v4.8-stable_win64_console.exe`。

**直接运行验收脚本**（等价，便于 CI 或排查）：

```powershell
& $godot --headless --path $project --script res://validation/acceptance_check.gd
```

**预期输出结尾**（本次实测，20 项全部通过）：

```text
[验收汇总] 通过 20 项，失败 0 项，共 20 项（应检查 20 项）。
[验收结论] 通过：20 项独立检查全部通过。
```

**退出码**：Godot 直接运行时 0 = 全部通过、1 = 存在失败项（依赖主场景的检查项若无法执行，会逐项记为 `[失败] … 未执行`）；包装脚本另外用 2 表示“未找到可用的 Godot 4.8 或工程路径异常”。无头运行本机约 0.5–0.7 秒（Godot 部分；本轮多次复跑 546–689 ms）。

**20 项检查内容**：

| 编号 | 检查项 | 判定要点与默认设计期望 |
| --- | --- | --- |
| 01 | 引擎版本 | 运行时 `Engine.get_version_info()` 主版本 4、次版本 8 |
| 02 | 工程配置与主场景入口 | `application/run/main_scene = res://scenes/main.tscn`、1600×900、`forward_plus`、特性含 `4.8` 与 `Forward Plus` |
| 03 | 主场景加载与关键节点 | 真实加载主场景；Main/Terrain 脚本挂载正确，WorldEnvironment、Sun、FillLight、Camera3D、UI 提示链，以及运行时子节点 Surface/Wireframe/Plinth 齐全 |
| 04 | 默认展示与中文操作提示 | 主相机 `current = true`、提示可见；提示文字与场景约定文案逐字一致（含“R/右键：重置视角”），且含左键拖动、滚轮、R/右键、空格、Esc 等关键词 |
| 05 | 设计参数默认值 | 仅比对生成器 **13 个核心设计与底座参数**（128、64.0、11.0、20261227、0.035、5、0.50、2.0、0.06、8、true、0.45、1.0）；5 个外观色参数不在本项硬编码逐项比对，第 15 项只核验白模材质明度、透明度、粗糙度、金属度、投影等属性，并不逐一等值核验全部外观色 |
| 06 | 噪声类型与分形参数 | `noise_type_used == FastNoiseLite.TYPE_PERLIN`；FBm 层数/增益/倍率正确；高度来源由第 11 项行为验证 |
| 07 | 地表网格规模 | Surface 为单个三角面 `ArrayMesh`，顶点 16,384 个、索引 96,774 个 |
| 08 | 单元格与三角形数量 | 由 128 顶点推导 127×127 = 16,129 个单元格；实测索引 ÷3 = 32,258 个三角形 |
| 09 | 四边形拆分与绕序 | 逐格核对 6 个索引为 a→b→c、a→c→d；32,258 个三角形无绕序违规、无零面积、无越界索引 |
| 10 | 顶点排布与地形尺寸 | 行主序顶点落在 64 m 边长、127 格等距方格上（间距 0.503937 m，X/Z ∈ [−32, 32]），错位 0 个 |
| 11 | 逐顶点柏林噪声高度复算 | 独立 `FastNoiseLite`（`TYPE_PERLIN` + `FRACTAL_FBM`，同参数）重采样 16,384 点并归一化到 0–11 m，与顶点 Y 最大偏差 ≤ 0.001 m（实测 0.000000 m） |
| 12 | 高度极差与非平面判定 | 顶点 Y 实测最低 0.0000 m、最高 11.0000 m、极差 11.0000 m（±0.002 m），极差/边长 17.19%、标准差 2.0381 m、7,050 个毫米高度层级 → 显著非平面 |
| 13 | 统计字段一致性 | `heights_m`、`height_min_m`、`height_max_m`、`height_mean_m`、`vertex_count`、`quad_count`、`triangle_count` 与实际网格一致 |
| 14 | 网格线层次与抬升 | 次线 65,024 个端点、主线 34 条共 8,636 个端点；逐端点反算抬升：次线 0.06 m、主线 0.08 m |
| 15 | 白模材质与投影分工 | 地表为浅色（明度 0.906）、高粗糙度 0.90、非金属、逐像素受光并投影；网格线无光照、次线 Alpha 混合、主线不透明且不投影；切面/底座粗糙度 0.93/0.95 且投影 |
| 16 | 切面侧壁与底座 | 切面 3,048 个顶点，按写入顺序的顶点位置区分顶/底：顶部、底部各 1,524 个（均纳入断言）；顶点位于地形边界、顶部高度与边界地表一致、底部 Y=0；底座 64.90×1.00×64.90 m、中心 Y = −0.50 m |
| 17 | 环境、灯光与相机 | 背景 `BG_SKY`、环境光能量 0.42、SSAO 开启、Filmic；Sun 能量 1.50、方向向下、四分割阴影且为暖色（R>G>B）；FillLight 能量 0.28（低于主光）、不投影且为冷色（B>G>R）；Camera3D 为当前相机、FOV 34° |
| 18 | 默认取景完整（独立透视核算） | 取景点 16,392 个（16,384 顶点抬升 0.08 m + 8 底座角点）覆盖无缺漏；NDC 范围 X[−0.780, 0.781]、Y[−0.835, 0.847]，越界 0、过近 0，中心偏移 (0.0005, 0.0058) |
| 19 | 全工程脚本中文注释审计 | 递归扫描全工程 `.gd` 与 `.ps1`（含 `validation/`，跳过 `.godot`、`.git` 等点目录）；每条注释须含汉字、每个脚本至少 2 条中文注释、注释转大写后按子串匹配待办占位词、`.gd` 均能加载；本次共 6 个脚本（5 个 `.gd` + 1 个 `.ps1`）、297 条注释 |
| 20 | 工程结构、截图与说明一致性 | 必备文件齐全、3 张截图为真实 PNG 且尺寸符合（1920×1080、1600×900、1920×1080）、README 含 27 个关键事实并列出全部 25 个导出参数；视觉审查“画面质量结论：”行含“可交付”，QA 报告“结论摘要”与“最终结论：”行给出明确正向结果，结论处拒绝“不可交付/未通过/不通过”等否定词；`.gitignore` 忽略 `.godot/` |

> 说明：`validation/` 目录有意不放置 `.gdignore`，因为验收脚本需要通过 `res://validation/acceptance_check.gd` 被 Godot 加载；本次实测未在 `validation/` 生成额外文件。验收脚本运行时可能刷新已被忽略的 `.godot/` 缓存。

更完整的验收记录（环境、真实输出摘要、读过的实现文件、画面结论与遗留风险）见 [docs/qa-report.md](docs/qa-report.md)；画面质量审查（含问题分级）见 [docs/visual-review.md](docs/visual-review.md)。

## 截图复现

截图工具 `scripts/capture_screenshot.gd` 用**真实窗口**渲染主场景，连续等待 8 帧并在 `RenderingServer.frame_post_draw` 信号后读取视口图像保存 PNG；默认 1920×1080、隐藏提示。在工程目录执行（不要加 `--headless`）：

```powershell
$godot   = 'D:\!!!something\godot\Godot_v4.8-stable_win64_console.exe'
$project = 'D:\!!!something\maybe tools'

# 1) 默认视角：1920×1080，隐藏操作提示
& $godot --path $project --script res://scripts/capture_screenshot.gd -- --output=screenshots/terrain_white_model.png

# 2) 默认窗口 + 操作提示：1600×900，显示左下角提示
& $godot --path $project --script res://scripts/capture_screenshot.gd -- --output=screenshots/terrain_white_model_ui.png --width=1600 --height=900 --show-ui

# 3) 低角度：1920×1080，隐藏提示；yaw=58、pitch=22
& $godot --path $project --script res://scripts/capture_screenshot.gd -- --output=screenshots/terrain_white_model_low_angle.png --yaw=58 --pitch=22
```

说明：

- `--output` 相对**工程根目录**（解析为 `res://` 下路径）；也可以传 `res://…` 或系统绝对路径。`--width`、`--height` 最小为 320×180；`--show-ui` 保留提示，否则隐藏。
- `--yaw`、`--pitch` 只是截图脚本在把主场景加入场景树之前覆盖本次运行的内存视角（`default_yaw_deg` / `default_pitch_deg`），**不会改动** `project.godot`、`scripts/main.gd` 或 `scenes/main.tscn` 的任何默认值；三张图之间也没有其他参数差异。
- 无头模式不能出图：`capture_screenshot.gd` 在检测到 `headless` 显示驱动时会打印错误并以退出码 1 结束，不会保存图片。
- 首轮验收已把上述三条命令的 `--output` 指向临时目录、其余参数保持不变重新运行（没有覆盖仓库里的三张图），结果与当时的截图逐字节一致（SHA-256 相同）。验收反馈修订后，提示文案更新为“R/右键：重置视角”并重新生成 UI 图；本轮又把三张图用相同方式重渲染到临时目录，与仓库内当前三张截图 SHA-256 逐一相同（2026-12-27 实测）。不同 GPU/驱动/系统字体环境下的像素级一致性未验证，但画面应一致。

## 工程结构

```
maybe tools/
├─ project.godot                        工程配置：主场景、1600×900、Forward+、4× MSAA、阴影图 4096
├─ README.md                            本说明
├─ .gitignore                           忽略 .godot/、*.tmp、构建产物与编辑器临时文件
├─ scenes/
│  └─ main.tscn                         主场景：天空/环境、Sun、FillLight、Camera3D、UI 提示
├─ scripts/
│  ├─ terrain_generator.gd（+ .uid）    地形高度场、地表网格、网格线、切面与底座、材质
│  ├─ main.gd（+ .uid）                 自动取景、鼠标/键盘交互、提示显示开关
│  ├─ verify_terrain.gd（+ .uid）       实现方 27 项无头自检（注释审计仅覆盖 scripts/ 下 4 个 .gd）
│  └─ capture_screenshot.gd（+ .uid）   真实窗口截图工具
├─ validation/
│  ├─ acceptance_check.gd               独立验收：20 项，Godot 无头运行
│  └─ run_acceptance.ps1                一键包装：定位 Godot 4.8 并透传退出码
├─ screenshots/
│  ├─ .gdignore                         让编辑器不导入示例截图
│  ├─ terrain_white_model.png           默认视角 1920×1080，隐藏提示
│  ├─ terrain_white_model_ui.png        1600×900，显示操作提示
│  └─ terrain_white_model_low_angle.png 低角度 1920×1080，yaw=58、pitch=22
├─ docs/
│  ├─ visual-review.md                  画面质量审查：观察、分级建议与“可交付”结论
│  ├─ qa-report.md                      质量验收报告：环境、实测输出、已读文件、风险与修订记录
│  └─ acceptance-feedback.md            独立验收首轮反馈与修订记录（由 lead 整理维护）
└─ .godot/                              Godot 自动生成的缓存（已忽略，不入库）
```

`*.uid` 是 Godot 4.4+ 为脚本生成的 UID 附带文件，随脚本一起保留即可。

## 已知限制

1. **无头模式不能真实出图**：验收脚本里的 `--headless` 只用于加载场景与数值校验，无法证明画面质量；`capture_screenshot.gd` 在无头显示驱动下会直接报错退出（退出码 1）。真实画面必须用非无头窗口渲染（三张示例图即如此生成）。
2. **参数改动不会自动保存或自动重建**：生成器参数在 `generate_terrain()` 被调用时读取。修改 `scripts/terrain_generator.gd` 或场景中保存的参数默认值后需要重新运行（F5）；如果在运行时改值，需要再调用一次 `generate_terrain()`（主场景会通过 `terrain_regenerated` 信号自动重新取景）。已生成的截图不会自动更新，需按[截图复现](#截图复现)重新渲染。改变种子、频率或网格密度都会改变采样点集与本次样本极差，因此归一化后的具体形态与统计值都会变化（总高差仍为 0–11 m）；按米采样只保证频率对应物理比例。
3. **编辑器里看不到地形**：`Terrain` 节点在编辑器中为空，地表、网格线与底座只在运行时（`_ready()`）创建，这是“地形由脚本运行时生成”的设计取舍。
4. **极端参数会退化**：若某组参数下全部原始样本相同（极差 ≤ 1e-9），归一化无法给出有效高差，生成器会输出警告并退化为平面；默认参数不会触发。把 `grid_vertices_per_side` 调得过高或频繁重建会明显增加 GDScript 逐点生成时间（顶点与网格线端点数量随每边顶点数平方增长）。
5. **网格线抬升**：为避免线与面、线与线同深度闪烁，次线抬高 0.06 m、主线抬高 0.08 m；在极近距离特写下可能能察觉到线条略浮离地表，默认视角与三张示例图中不可见。切面顶部跟随边界地形高度，边界低处会形成自然的缺口/台阶，不是破面。
6. **低角度下的背景**：背景是程序化天空而非纯色摄影棚底板，低角度（如 pitch=22°）画面远处会出现天空地平线的柔和亮带；默认视角下不明显。
7. **推近后的旋转裁切**：滚轮是唯一直接调整缩放倍率的操作；`R`/右键重置会把倍率恢复为 1.0；旋转（拖动/转台）不改变倍率。倍率 ≥ 1 时任何朝向都会按自动取景完整展示；用滚轮推近到倍率 < 1 后，旋转保持裁切状态，需要按 `R`/右键重置或滚轮拉远恢复（自动取景只保证倍率 1.0 时的完整取景）。
8. **系统字体依赖**：UI 使用 `SystemFont` 及回退列表，若运行系统缺少这些中文字体，字形由系统回退决定；本机 UI 截图中文显示正常，其他系统未逐一验证。
9. **平台与兼容性**：仅在 Godot 4.8.stable + Windows 11 上实测（Forward+ 真实窗口渲染与无头验收均通过）；未在其他 GPU/驱动组合、其他 Godot 版本或移动/网页平台上测试。Forward+ 需要可用的图形驱动。
10. **仅覆盖本工程范围**：没有存档、设置菜单、导出预设或性能基准；验收中的“画面质量”为人工审图结论（见 [docs/visual-review.md](docs/visual-review.md)），不是自动化图像质量评分。
