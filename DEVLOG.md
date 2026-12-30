# Switchyard 开发日志与进度交接文档（DEVLOG）

> 本文档用于记录项目每次迭代的技术选型、代码修改、开源资源来源、验证状态与后续待办路线图，方便后续智能体或开发者快速接续工作。

---

## 1. 项目现状与技术栈速览

- **引擎**：Godot 4（`project.godot` 为 `config_version=5`，标注 `4.8` 特性，历史验证版本 `4.5.1`）
- **渲染后端**：`GL Compatibility`，逻辑视口 `384×240`（窗口放大至 `1152×720`），最近邻纹理过滤（`default_texture_filter=0`），`integer` 整数倍缩放
- **语言**：纯 GDScript（运行时）+ Python/Pillow（程序化贴图生成）+ Node.js ESM（PixelFX 精灵表导出）
- **核心渲染方案**：
  - `addons/ply2d/SpriteStack2D.gd`：2.5D 切片堆叠渲染
  - `scripts/tank_stack.gd`：在 `SpriteStack2D` 基础上扩展了受击侧翻投影、地形 3D 俯仰/侧倾/高程投影与水面倒影镜像渲染
  - `scripts/effect_atlas.gd`：解析 PixelFX 导出的 PNG + JSON 精灵表并播放自动回收的 `AnimatedSprite2D`
- **场景入口**：
  - `tank_battle.tscn`（默认主场景，继承 `tank_range.tscn`）
  - `tank_range.tscn`（静态靶场，F2 切换）
  - `main.tscn`（配送街区，靶场按 F2 切换）

---

## 2. 本次迭代完成项：多地形物理晃动与水面涟漪/倒影系统

遵循“优先复用现有代码与开源素材/Shader”的原则，已完成以下优化：

### 2.1 复用与引入的开源资源

| 资源 / 代码 | 来源与许可 | 用途 | 本地落盘位置 |
|---|---|---|---|
| `SpriteStack2D.gd` | 项目内已有 `ply2d` 适配器（MIT，`danielwh2/ply2d`） | 2.5D 切片堆叠渲染基类 | `addons/ply2d/SpriteStack2D.gd` |
| `water/ripples` | [patch-gg/pixelfx](https://github.com/patch-gg/pixelfx)（MIT，已按等距视角 `SY=0.5`、`loop: false` 去泛光适配导出） | 坦克涉水时的水面涟漪环（16 帧，72×42） | `assets/pixelfx/water-ripple.{png,json}` |
| `water/splash` | [patch-gg/pixelfx](https://github.com/patch-gg/pixelfx)（MIT，去落石与泛光，按 `SY=0.5`、`loop: false` 导出） | 坦克入水与高速涉水的水花飞溅（17 帧，96×64） | `assets/pixelfx/water-splash.{png,json}` |
| 像素水面波光/岸线泡沫 Shader | 适配自 [GodotShaders.com 4.x 2D Water](https://godotshaders.com/shader/water-2d-distortion-4-x/) | 像素网格对齐的双层滚动波纹、浅深色阶、岸边白沫与高光点 | `shaders/water_surface.gdshader` |
| 像素水面倒影扭曲 Shader | 适配自 [GodotShaders.com 4.x 2D Water Reflection](https://godotshaders.com/shader/water-2d-distortion-4-x/) | 镜像坦克倒影的水平像素正弦波抖动、水色混合与扫描线微闪 | `shaders/water_reflection.gdshader` |

### 2.2 新增与修改文件清单

| 文件路径 | 状态 | 职责说明 |
|---|---|---|
| `scripts/terrain_field.gd` | 新增 | `TerrainField` 数据驱动地形高度场，定义坑洼泥地、大弹坑与浅水池世界坐标，提供 `height_at` / `roughness_at` / `water_depth_at` / `is_near_water` / `water_polygon_screen` / `sample_tank` 查询接口；**已修正等距坐标轴逆投影 `_unprojected_to_world()`**，保证任意 `hull.yaw` 下 4 角履带采样与视觉朝向一致 |
| `scripts/water_zone.gd` | 新增 | `WaterZone` 水域渲染节点，使用纯色 `Polygon2D` + `CLIP_CHILDREN_ONLY` 裁剪蒙版（规避部分 OpenGL 驱动上 Shader 与 `clip_children` 的兼容问题），分层渲染：`WaterSurface`（波光 Shader）、`WaterReflections`（镜像 `TankStack` 实时倒影副本 + 扭曲 Shader）、`WaterRipples`（裁切在岸线内的涟漪精灵） |
| `shaders/water_surface.gdshader` | 新增 | 动态像素水面表面 Shader（GL Compatibility 兼容） |
| `shaders/water_reflection.gdshader` | 新增 | 像素水面倒影扭曲与着色 Shader（GL Compatibility 兼容） |
| `scripts/tank_stack.gd` | 修改 | 在原有 `roll_angle` 侧击掀车基础上，新增 `terrain_pitch` / `terrain_roll` / `terrain_elevation` / `water_submerge` / `tilt_yaw` / `reflection_pass`；平地干爽且非倒影时仍回落至 `super._draw()` 零开销路径；`project_mount_point()` 同步应用地形俯仰与沉降，使 `visual_muzzle()` 随炮管准确对齐 |
| `scripts/tank_chassis.gd` | 修改 | 新增 `water_rippled` 信号、`apply_terrain(sample, delta)`、`terrain_speed_scale` 速度阻力/坡度系数；实现坑洼高频悬挂颠簸、大坑上下坑唇部冲击与俯仰/侧倾过渡、涉水入水飞溅与行进涟漪节流；`restore()` 重置全部地形与涉水状态 |
| `scripts/tank_range.gd` | 修改 | 挂载 `TerrainField`、`WaterZone`（插入 `Ground` 与 `Yard` 之间）、加载 `water-ripple`/`water-splash` 精灵表；`_physics_process` 更新玩家地形与倒影；`_on_water_rippled` 投放涟漪（裁剪在水内）与飞溅；`_reset_range` 清理涟漪并同步倒影 |
| `scripts/tank_battle.gd` | 修改 | 为每辆敌方坦克注册 `WaterZone` 倒影、`water_rippled` 信号并在 `_advance_match` 中调用 `enemy.apply_terrain(...)` |
| `tools/draw_range_art.py` | 修改 | 新增 `_paint_terrain_features()`（对齐 `tank_range.gd` 的 `ORIGIN=(192, 130)`），程序化绘制与高度场坐标完全一致的坑洼泥地/小坑、分层阴影大弹坑以及水池岸边/泥底 |
| `assets/range.png` | 重生成 | 已更新为包含三大地形区域的靶场/关卡共用地面贴图 |
| `tools/export_tank_effects.mjs` | 修改 | 追加 `water/tank-ripple` 与 `water/tank-splash` 的去泛光等距导出逻辑 |
| `assets/pixelfx/water-ripple.{png,json}` | 新增 | PixelFX 导出的水面涟漪精灵表 |
| `assets/pixelfx/water-splash.{png,json}` | 新增 | PixelFX 导出的水花飞溅精灵表 |
| `tools/verify_tank_terrain.gd` | 新增 | 地形自动化验证脚本（平地基准、坑洼颠簸、大坑下坑/坑底/上坑/侧骑、水池倒影/涟漪/水花、F 键重置） |

### 2.3 地形区域世界坐标与关键参数（`scripts/terrain_field.gd`）

与 `tank_range.gd` 等距投影一致：`ORIGIN = (192, 130)`，`SQUASH = 0.5`。

| 地形区域 | 世界坐标与范围 | 核心表现参数 |
|---|---|---|
| **坑洼泥地（Rough Zone）** | `Rect2(-56, 0, 38, 22)`，过渡边 `3.0`；含 4 个小坑：`(-46, 7, r=4.4, d=1.9)`、`(-33, 13, r=5.0, d=2.3)`、`(-24, 7, r=3.8, d=1.6)`、`(-41, 18, r=4.2, d=2.0)` | 行驶速度系数 `0.86`，叠加连续波纹与周期阻尼弹簧震动（`wobble_pitch`/`wobble_roll`/`_add_rock`） |
| **大弹坑（Large Crater）** | 中心 `(20, 2)`，坑底半径 `10.5`，坡顶半径 `18.5`，外沿土脊半径 `21.0`，深度 `8.0`，土脊高 `1.1` | 俯仰限幅 `±0.38 rad`（下坑负值低头、上坑正值抬头），侧倾限幅 `±0.32 rad`，上坡减速系数最低 `0.68`，下坡加速最高 `1.14`，跨沿时触发垂向冲击 |
| **浅水池（Water Basin）** | 中心 `(40, 38)`，椭圆半径 `(20.0, 11.5)`，水床沉降 `2.0`，倒影检测外扩 `10.0` | 涉水减速系数最低 `0.76`，地面阴影淡出至 `28%`，入水触发 `water-splash` + `water-ripple`，持续行进按速度间隔发射涟漪，镜像倒影实时跟随车体/炮塔/炮管及损伤贴图 |

**安全隔离确认**：出生点 `START = (-17, 42)` 与三辆敌方初始巡逻路径均位于平坦干地，不受地形偏移影响。

---

## 3. 验证状态与复现命令

### 已在本环境完成的检查
1. **PixelFX 资产导出与可视化检查**：已通过 Node.js 从 `patch-gg/pixelfx`（已清理临时克隆 `/tmp/pixelfx`）导出 `water-ripple.{png,json}`（16 帧，16 FPS，`loop: false`）与 `water-splash.{png,json}`（17 帧，18 FPS，`loop: false`），目视检查透明度与像素锐利度良好（已去除中心泛光灰雾）。
2. **`assets/range.png` 重生成与目视检查**：确认坑洼泥地、大弹坑、浅水池三者互不重叠、间隔清晰，视觉层次与 `TerrainField` 一致。
3. **静态引用与数学验算**：
   - 全部新增/修改 GDScript 的 `res://` 资源路径零缺失；
   - JSON Schema 与 `EffectAtlas.load_frames()` 字段完全匹配；
   - Python 复现 `TerrainField.sample_tank()` 数学验算：
     - `START (-17, 42)` → `elevation=0.0, pitch=0.0, roll=0.0, water_depth=0.0`
     - 横穿大坑 `(-6, 2) → (46, 2)` → `min_elev=-7.90, min_pitch=-0.491 (clamped -0.38), max_pitch=+0.491 (clamped +0.38)`
     - 坑沿侧骑 `(20, 14.5)` → `elev=-4.0, roll=+0.519 (clamped +0.32)`
     - 水池中心 `(40, 38)` → `elev=-0.65, water_depth=1.0`

### 待在安装 Godot 4 的环境中执行的实机验证
> 当前开发机未检测到 `godot` 可执行文件，因此以下 Godot 无头与有头渲染检查**尚未运行**，请下一个具备 Godot 4 环境的智能体或开发者优先执行：

```bash
godot --headless --path . --editor --quit
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_terrain.gd
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_contacts.gd
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_battle.gd
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_range.gd
```

**重点实机核对项**：
- `GL Compatibility` 下 `WaterMask` 的 `CLIP_CHILDREN_ONLY` 是否正确裁切 `WaterSurface`、`WaterReflections` 和 `WaterRipples`。
- `water_reflection.gdshader` 中 `VERTEX.x += round(wave)` 在切片堆叠 `draw_texture_rect_region` 下的实际水波摆动幅度是否自然；如过强/过弱，可在 Shader 中调节 `wave_amplitude`（当前 `1.1`）或改用屏幕空间片段扰动。
- `tank_stack.gd` 的 `reflection_pass` 镜像切片排序（当前 `range(slices - 1, -1, -stride)`）在炮塔和车体叠加时是否存在遮挡颠倒，需要实机截图核对。
- `tank_battle.gd` 中 `Enemy3` 巡逻点 `(46, 9)` 位于平地，建议实机检查三辆敌车在战斗与受击回归测试中的轨迹是否一切正常。

---

## 4. 后续开发路线图（供下一个智能体接续）

按优先级排列：

- **P0（必须先做）**：在装有 Godot 4 的环境中跑通上述 5 条 headless 命令与有头画面验证，根据实机截图微调 `tank_stack.gd` 倒影偏移（`reflection_y_offset`）、`water_reflection.gdshader` 波纹幅度以及 `tank_chassis.gd` 俯仰/侧倾手感；如发现问题先修复再推进后续特性。
- **P1（涉水与泥地音效）**：检索 CC0 开源音频（如 Freesound），为以下事件补充拟音并接入 `scripts/combat_feedback.gd`（注意不要触发原有的 `&"tread_land"` / `&"cannon"` 以免破坏已有验证脚本的音效计数断言）：
  - 入水/涉水哗啦声（与 `water_rippled` 信号及车速音量联动）
  - 坑洼/弹坑低沉颠簸与金属悬挂咯吱声
- **P1（履带压痕持久层）**：新增低开销的地面贴花/缓冲节点（位于 `Ground` 与 `WaterZone` 之间），在泥地/坑洼区域留下逐渐淡出的履带压痕，驶出水面后短暂留下湿润深色履带印。
- **P2（炮塔/火炮俯仰联动与瞄准手感）**：检查玩家坦克位于大弹坑底部时，射线检测点 `hit_center()` 与视觉沉降位置（`terrain_elevation`）之间的视差是否需要给出轻度视觉准星提示或仅保持物理公平判定。
- **P2（配送街区复用与敌方地形 AI）**：
  - 将 `TerrainField` + `WaterZone` 能力以配置表形式抽象，便于未来按场景加载不同地形布局并复用到 `main.tscn`；
  - 可选让敌方 AI 感知 `water_depth` / `roughness`，巡逻时绕开或减缓通过深水与弹坑。
- **P3（预览图与文档更新）**：在有头模式下抓取坑洼颠簸、大弹坑上下坑俯仰、水池涟漪与倒影的 PNG/GIF 放入 `preview/`，并同步更新 `README.md` 与本 `DEVLOG.md`。
