# Switchyard 开发日志、工程方法论与进度交接文档（DEVLOG）

> 本文档用于固化项目的研发思路、可复用引擎架构、开源资源清单、每次迭代修改与后续待办路线图，方便后续智能体或开发者直接学习并接续推进。

---

## 0. 核心工程原则与自研引擎沉淀规范（Engineering Playbook）

**所有后续智能体与开发者在新增任何功能（地形、特效、物理、AI、音频、UI 等）时，必须遵循以下四步工作流：**

1. **先查本地可复用模块**：先检查仓库内是否已有现成基类/模块（如 `addons/ply2d/`、`terrain_engine/`、`scripts/effect_atlas.gd`、`scripts/tank_stack.gd`、`scripts/tank_chassis.gd`），优先扩展而非复制粘贴。
2. **再找成熟开源方案（MIT / CC0 / Apache）**：优先检索可直接使用的开源代码、Shader 或素材，并在文件头与本文档中记录来源 URL 与许可：
   - 2.5D 堆叠渲染：`danielwh2/ply2d`（MIT）
   - 程序化像素特效：`patch-gg/pixelfx`（MIT，导出 PNG + JSON 给 `EffectAtlas` 使用）
   - 像素 Shader：`GodotShaders.com`（4.x `GL Compatibility` 兼容）
   - 载具漂移/物理模型：开源 Godot 4 2D 载具横向摩擦分解方案（如 `DriftCarG4`）
   - 音效：Freesound / Wikimedia Commons 公版或 CC0 实录
3. **无现成方案才自研，且必须沉淀为“可复用子引擎”**：自研时禁止把坐标、参数、贴图绘制散落写死在业务脚本里。统一采用 **单一事实源（Single Source of Truth）** 模式：
   - **声明式配置（JSON / Resource）**：集中定义参数与布局（如 `assets/maps/*.terrain.json`）
   - **预设字典 / 目录（Catalog）**：把物理属性、特效绑定集中管理（如 `terrain_engine/terrain_catalog.gd`）
   - **运行时核心引擎 + 兼容层**：放在独立目录（如 `terrain_engine/`），与具体关卡脚本解耦
   - **离线烘焙工具（Baker）**：读取同一份 JSON 自动生成贴图/资源（如 `tools/terrain_baker.py`），确保**渲染与物理永远零偏差**
   - **配套自动化验证脚本**：写入 `tools/verify_*.gd` 并保留静态验算检查
4. **每次迭代同步更新 `DEVLOG.md`**：记录修改清单、开源署名、实测边界（区分“已跑通”与“待有 Godot CLI 环境实机运行”）及后续路线图。

---

## 1. 项目现状与技术栈速览

- **引擎**：Godot 4.8-stable Steam（`GL Compatibility`，`godot-ai` MCP 已实机连通）
- **渲染规范**：最近邻纹理过滤（`default_texture_filter=0`），`integer` 整数倍缩放，**`16:9` 宽屏比例**：
  - 主探索场景 `tank_battle.tscn`：逻辑视口 **`384×216`**（窗口 3× 缩放 `1152×648`），默认自由探索（四角半透明 HUD，支持 `1` 坦克 / `2` 配送小车 / `3` NB3 行人、`Shift` 冲刺、`Q` 循环切换）
  - 独立植被调试室 `vegetation_studio.tscn`（`F4` 切换）：运行时动态提升至 **`640×360`**（退出自动恢复 `384×216`），支持风力滑条/预设/风向、24h 昼夜光照/自动循环/萤火虫、手动摇树落叶、林地/四季/灌木/草花同屏对比
- **核心引擎与资产库**：
  - 2.5D 载具渲染：`ply2d` 切片堆叠 + `TankStack` 俯仰/侧倾/高程/实时倒影
  - 地形生成引擎 v2：`assets/maps/battle_yard.terrain.json` → `tools/terrain_baker.py`（灰烬地、车辙、残墙与坡地）+ `terrain_engine/terrain_field.gd` + `terrain_catalog.gd`
  - 2.5D 植被库使用 `PlyTree` 渲染水平体素切片，与载具共用 `squash = 0.5` 的等距投影。废土枯树和焦树位于 `assets/vegetation/wasteland/`，干草和灰蕨位于 `assets/vegetation/ply2d/`。植被调试室也提供历史版 `PixelPlayTree` 素材。
  - 备用/实验模块：`terrain_engine/spline_wind.gd`（双周期 Hermite 样条风场）、`terrain_engine/rigged_tree.gd`（骨骼弹簧树 `oak_01`）、`shaders/canopy_rustle.gdshader`
- **场景入口**：
  - `tank_battle.tscn`（默认主探索场景，按 `F4` 进植被调试室，按 `F2` 进靶场）
  - `godot --path . -- --tank-battle`（启动同一场景的三敌车战斗模式，按空格出击）
  - `vegetation_studio.tscn`（`640×360` 植被调试室，按 `F4` 或 `Esc` 返回主场景）
  - `tank_range.tscn`（静态靶场，按 `F2` 进 `main.tscn` 配送街区，按 `F3` 返回主场景）

---

## 2. Terrain Engine v2 可复用地形生成引擎架构

本项目将多地形能力沉淀为独立可复用模块，后续任何新地图或 `main.tscn` 街区均可直接接入：

```
assets/maps/<map_name>.terrain.json   ← 单一事实源（尺寸、可玩边界、地形区域）
            │
            ├──▶ tools/terrain_baker.py          ← 离线烘焙等距地面 PNG（Pillow）
            │        输出: assets/<output>.png
            │
            └──▶ terrain_engine/terrain_field.gd ← 运行时高度场/材质查询引擎
                     依赖: terrain_engine/terrain_catalog.gd（8 种材质预设）
                     包装: scripts/terrain_field.gd（向后兼容门面）
```

### 如何零代码新增一张多地形地图或新材质？
- **新增地图**：复制 `assets/maps/battle_yard.terrain.json` 修改 `canvas_size`、`playable_min/max` 和 `zones` 数组 → 运行：
  ```bash
  python3 tools/terrain_baker.py assets/maps/<new_map>.terrain.json assets/<new_map>.png
  ```
  运行时调用 `terrain.load_map("res://assets/maps/<new_map>.terrain.json")` 即可。
- **新增材质**：在 `terrain_engine/terrain_catalog.gd` 的 `MATERIALS` 添加预设（`speed_scale` / `accel_scale` / `turn_scale` / `lateral_grip` / `sink` / `roughness` / `effect`），并在 `tools/terrain_baker.py` 的 `ZONE_PAINTERS` 注册对应绘制函数。

### 8 种地形材质预设表（`terrain_engine/terrain_catalog.gd`）

| 材质 ID | HUD 标签 | 速度系数 | 加速度系数 | 转向系数 | 横向抓地力 | 下陷量 | 粗糙度 | 绑定的 PixelFX 特效 |
|---|---|---|---|---|---|---|---|---|
| `flat` | `CONCRETE` | 1.00 | 1.00 | 1.00 | 1.00 | 0.00 | 0.00 | — |
| `grass` | `GRASS` | 0.92 | 0.92 | 0.96 | 0.95 | 0.25 | 0.18 | `grass-rustle` |
| `snow` | `SNOW` | 0.70 | 0.62 | 0.78 | 0.82 | 0.95 | 0.22 | `snow-spray` |
| `ice` | `ICE` | 1.12 | 0.34 | 0.75 | **0.14** | 0.00 | 0.00 | `ice-skid` |
| `slope` | `SLOPE` | 0.96 | 0.90 | 0.92 | 0.92 | 0.00 | 0.14 | —（另叠加坡度力矩 `0.65..1.18`） |
| `rough` | `ROUGH` | 0.86 | 0.85 | 0.90 | 0.90 | 0.00 | 1.00 | 周期悬挂震动 |
| `crater` | `CRATER` | 0.88 | 0.82 | 0.88 | 0.90 | 0.00 | 0.35 | 唇部垂向冲击 |
| `water` | `WATER` | 0.76 | 0.72 | 0.82 | 0.85 | 0.00 | 0.00 | `water-ripple` + `water-splash` |

---

## 3. 迭代日志

### 迭代 27 · 履带遮挡与前轮转向

- 为坦克增加连续的上护板和侧裙板。履带、负重轮和装甲使用独立的体素区域，履带动画只作用于外露板节，装甲表面使用固定的金属纹理。
- 坦克负重轮与皮卡轮胎用车辆坐标中的同一半径生成圆形截面。轮毂、螺栓环和动画坐标共用轴心，外缘保持固定。皮卡前轮使用独立的水平切片，在同一高度层先绘制前轮再绘制车体以保留遮挡。内侧前轮转角更大，转角和滚动进度也同步给水面倒影。[载具生成器](tools/build_ply_vehicles.py) · [ply2d 绘制脚本](scripts/tank_stack.gd)
- 在 Godot 4.8 中检查了原地打方向、带转向的滚动、重置回正和车辆倒影。五套项目回归测试通过。

### 迭代 26 · 履带、车轮与皮卡转向

- 重建载具切片时同步烘焙轮毂贴图和运行部件遮罩。运行时在原有 ply2d 切片表面旋转轮毂像素、沿履带闭环移动板节。玩家与敌方坦克分别更新左右履带，皮卡按四个车轮各自的行程更新。倒影复用各自的动画进度。[资源生成器](tools/build_ply_vehicles.py) · [运行部件着色器](shaders/ply_running_gear.gdshaderinc)
- 皮卡用自行车运动模型计算转弯。W/S 控制油门、刹车与倒车，A/D 控制转向。车身转向随实际行进距离变化，高速时最大转角减小，低抓地力地面保留侧滑。探索和配送街区复用同一套逻辑，配送自动路线使用同样的油门和方向输入。[皮卡控制](scripts/truck_actor.gd)
- 验证了原地打方向、前进转弯、倒车转弯、车辆碰撞、内外轮滚动量、坦克履带动画和配送自动路线。用 Godot 4.8 的窗口模式检查了实际画面。

### 迭代 25 · 宽体坦克与废土皮卡

- 从确认的宽体坦克和皮卡三视图重建体素车体，按表面朝向采样对应视图的颜色。保留了坦克的宽履带、低矮炮塔和车尾格栅，以及皮卡的橙色翼子板、开放货斗和竖置备胎。[三视图](art/vehicle-concepts/) · [切片生成器](tools/build_ply_vehicles.py)
- 继续用 `ply2d-stack/1` 清单加载底层在前的水平切片。皮卡有 63 层，坦克车体、炮塔和炮管分别有 36、26、24 层。玩家车和敌车使用同一车体轮廓，敌车采用单独配色，两车都配有两档受损切片。[载具切片](assets/vehicles/wasteland/)
- 每个载具体素占 0.4 个逻辑像素。将 2D 拉伸方式设为 `canvas_items`，在窗口分辨率绘制细节，沿用原来的 384×216 地图坐标和人物大小。碰撞轮廓、悬挂接地点、炮口和倒影按载具的实际尺寸计算。[Godot 多分辨率说明](https://docs.godotengine.org/en/stable/tutorials/rendering/multiple_resolutions.html)
- Godot 4.8 在窗口模式下检查了两车朝前和朝后的轮廓、出生点同屏比例及场景交互。坦克战斗、方向受击、地形、靶场和配送街区五套回归通过。

### 迭代 24 · 废土场景与载具比例

- 主场景将阔叶林改成灰烬地。道路加宽并加上车辙，植被改为枯树、焦树、干草和灰蕨，掩体改成与人物身高相近的风化混凝土墙。枯树和焦树取自同一个 CC0 模型，焦树缩短顶部和外侧枝条并重新配色。[Pixor Dead Tree 素材](https://pixor.art/library/nature/dead-tree/) · [切片生成器](tools/build_wasteland_trees.py)
- 用原尺寸的 NB3 人物校准车辆。相对于上一版，坦克宽度、长度、高度分别为 1.35、1.92、1.90 倍，配送车分别为 1.35、2.00、2.25 倍。碰撞轮廓跟随转向，悬挂采样、炮口和倒影使用同一套比例。
- 重建地面可运行 `python3 tools/terrain_baker.py assets/maps/battle_yard.terrain.json assets/range.png`。重建枯树可从素材页下载原始 GLB，然后运行 `blender -b --python tools/build_wasteland_trees.py -- <dead-tree.glb>`。原始 GLB 的 SHA-256 为 `570edccf94ae79d39677be298906c9a4d4f5b8c1f84a9effe1e20e99c1e377de`。
- Godot 4.8 实机查看了出生点的载具比例、西区的枯树分布和 F4 调试室。坦克战斗、方向受击、地形、靶场和配送场景五套回归检查通过。

### 迭代 23 · 按参考图重做 ply2d 橡树

- 重做 `ply_oak_01`，使用 `75×72×54` 体素切片。粗树干带纵向沟纹，六条盘根向外延伸，前后叶团交叠形成树冠。左上受光叶团使用金橄榄色，右下与内层保留冷绿阴影。[生成脚本](tools/build_ply_vegetation.py) · [切片清单](assets/vegetation/ply2d/ply_oak_01.stack.json)
- 林地里的 `green_tree_01` 与 `tree_oak_01` 共用这套模型。调试室的四树并排视图和橡树单株视图均使用新版，构图给盘根留出了空间。
- Godot 4.8 实机查看了并排和单株视图，空格触发摇树，`F4` 往返林地正常。地形回归 `0 failure(s)`。可用 `python3 tools/build_ply_vegetation.py --oak-only` 只重建这套橡树。

### 迭代 22：修复主场景退出泄漏并恢复战斗回归入口

- **水域节点生命周期**。`WaterZone` 曾在初始化时创建未挂到场景树的占位 `Node2D`，构建第一个水池时又把引用换成实际的涟漪容器，导致退出时报告 `CanvasItem` RID 和 `ObjectDB` 实例泄漏。现在 `ripples` 直接引用水池下的容器，地图没有水域时水效回调提前返回。[水域脚本](scripts/water_zone.gd) · [水效回调](scripts/tank_range.gd)
- **战斗启动模式**。`tank_battle.tscn` 继续默认进入林地探索。传入 `-- --tank-battle` 可在同一场景启用三敌车对局，`F2` 进靶场、`F3` 返回后沿用本次启动模式。回归脚本使用同一个参数，无需手动改脚本常量。[战斗脚本](scripts/tank_battle.gd) · [回归脚本](tools/verify_tank_battle.gd)
- **Godot 4.8 Steam 验证**。用相同命令复测主场景退出，原泄漏警告消失。植被调试室启动与退出正常。坦克战斗、方向受击、地形和静态靶场四套无界面回归均为 `0 failure(s)`。[复现命令](#4-验证状态与复现命令)

### 迭代 21（本次已完成并经 Godot 4.8 MCP 实机验证）：方案 B 分叉树枝与独立叶团重构（参考图风格）+ 方案 A 资产完整保留
- **保留方案 A 供其他项目复用**：`assets/vegetation/pixel_play/`（16 套 `*.pptree.json`）、`terrain_engine/pixel_play_tree.gd`、`tools/recolor_pixel_play_tree.py` 与本地 Git 标签 `option-a-checkpoint`（`441c32b`）均完整保留且零改动，可随时直接拷贝至其他 Godot 4 项目或通过 `USE_PLY_25D_TREES := false` 切换回用。
- **方案 B 阔叶树轮廓与枝干重构（[`tools/build_ply_vegetation.py`](tools/build_ply_vegetation.py)）**：
  - 新增 `build_branching_tree()` 与 `_draw_bezier_branch()`，告别原本“圆圆一团”的棒棒糖剪影；
  - 改为 **粗壮外展盘根 + 二次贝塞尔弯曲分叉可见树枝 + 6~9 团相互分离的蓬松叶团**（叶团置于枝端上方留出呼吸空间，使深色树枝清晰可读）；
  - 为每团叶簇计算独立的 **局部球面法线 + 全局左上受光偏移 + 团间缝隙 AO + 底部压暗 + 4×4 Bayer 像素抖动与微锯齿边缘**，并剔除 `<2` 邻域孤点；
  - **5 种阔叶树采用截然不同的分枝架构**（不再只是换色）：
    - `ply_oak_01`（`62×62×42`）：宽阔伞形古橡，6 根粗壮盘根 + 5 根外展弯枝 + 3 根高位分叉 + 9 团金橄榄→深蓝绿底影叶簇；
    - `ply_birch_01`（`52×52×48`）：修长微曲白皮带黑横纹主干 + 高位 Y 形分叉 + 6 团错落疏朗浅绿叶团；
    - `ply_maple_01`（`60×60×42`）：微倾分层横展秋枫，三层错落火焰色扁平叶垫；
    - `ply_sakura_01`（`62×62×40`）：低垂广展深色枝干 + 蓬松樱粉花云；
    - `ply_emerald_01`（`56×56×46`）：高挑双层非对称林荫榆树剪影；
    - 保留 `ply_frost_01`（雪松）与 5 款灌木不变。
- **缩放微调**：[`scripts/vegetation_studio.gd`](scripts/vegetation_studio.gd) 将 `ply2d_suite` 缩放调整为 `1.75`（`ply2d_oak` `2.3`）；[`terrain_engine/vegetation_system.gd`](terrain_engine/vegetation_system.gd) 微调阔叶树缩放至 `0.96..1.05` 以适配更舒展的树冠宽度。
- **实机验证（Godot 4.8 Steam + `godot-ai` MCP）**：`vegetation_studio.tscn`（`640×360`）与 `tank_battle.tscn`（`384×216`）均 `project_run` 零报错运行（`current_run_errors: []`）并完成截图验收。

### 迭代 20（本次已完成并经 Godot 4.8 MCP 实机验证）：方案 A 回滚点归档 + 方案 B 真 2.5D `ply2d` 体素切片植被系统
- **方案 A 安全回滚点（本地 Git）**：
  - 提交 commit `441c32b`（`checkpoint: option-a 2.5d pixel-play vegetation, woodland map, and studio`）并打上标签 **`option-a-checkpoint`**。
  - 若需随时切回方案 A，有两种方式：
    1. **代码级热切换**：在 [`terrain_engine/vegetation_system.gd`](terrain_engine/vegetation_system.gd) 将 `const USE_PLY_25D_TREES := false`；
    2. **独立查看 Git 检查点**：`git worktree add --detach ../ply2d-option-a option-a-checkpoint`。
- **方案 B 离线 3D 体素切片工厂（[`tools/build_ply_vegetation.py`](tools/build_ply_vegetation.py)）**：
  - 复用项目原生 `ply2d-stack/1` 水平切片条格式（`*.stack.json` + `*_slices.png`，`z=0` 地面层在前），在 `assets/vegetation/ply2d/` 生成 **11 套 2.5D 植被资产**：
    - **6 款树木**：`ply_oak_01`、`ply_emerald_01`、`ply_maple_01`、`ply_sakura_01`（均 `50×50×38`）、`ply_birch_01`（`44×44×42`，白桦横纹树皮）、`ply_frost_01`（`38×38×42`，多层垂枝积雪云杉）；
    - **5 款灌木**：`ply_bush_01`、`ply_bush_emerald_01`、`ply_bush_blossom_01`、`ply_bush_autumn_01`、`ply_bush_frost_01`（均 `26×26×14`）。
  - 实机调试时发现初代宽画布贴边裁剪与零星飞像素，随即扩大体素画布留白、强化 AO 与上下受光对比、加入 3D 6-邻域孤点剔除，最终树冠圆润紧实、盘根与雪松积雪层次锐利。
- **方案 B 运行时 2.5D 切片节点（[`terrain_engine/ply_tree.gd`](terrain_engine/ply_tree.gd)，`class_name PlyTree`）**：
  - 与 `PixelPlayTree` 接口完全对齐（`setup` / `step_wind` / `update_occlusion` / `apply_parallax` / `shake`），支持无痛热切换；
  - 采用与坦克/卡车一致的 `squash = 0.5` 等距堆叠投影、随机 `yaw` 360° 多样性、东南方向软椭圆接触阴影（`z_index = -1`，绝不遮挡车辆）、悬臂梁逐片风弯 `(3p²-p³)/2` + 上层叶冠微颤（`0.6px` 滞回整像素吸附零闪烁）、树后角色/载具自动半透明遮挡淡出及阵风/擦碰落叶。
- **主场景与调试室接入**：
  - [`terrain_engine/vegetation_system.gd`](terrain_engine/vegetation_system.gd)：新增 `USE_PLY_25D_TREES := true` 与 `PLY_SPECS` 映射全部 7 种树与 5 种灌木；草地与野花继续沿用防闪烁 `PixelPlayTree`。
  - [`scripts/vegetation_studio.gd`](scripts/vegetation_studio.gd)：列表顶部新增 **`PLY2D 2.5D SUITE (4X)`**（橡/白桦/枫/雪松）与 **`PLY2D 2.5D OAK (1X)`**，可直接用风力/昼夜/摇树工具检验 2.5D 切片光影。
- **实机验证（Godot 4.8 Steam + `godot-ai` MCP）**：
  - `filesystem_manage(op="scan")` 注册全局类 `PlyTree`（`global_classes_registered_delta: 1`）；
  - `vegetation_studio.tscn`（`640×360`）与 `tank_battle.tscn`（`384×216`）均 `project_run` 零报错运行（`current_run_errors: []`）并经截图目视确认。

### 迭代 8（本次）：三主体同场自由切换（坦克 / 配送小车 / NB3 行人）与差异化地形物理
- **新增可复用多地形交互主体**（直接复用第一版街区资产）：
  - `scripts/truck_actor.gd`（`TruckActor`）：复用 `assets/truck.stack.json` + `TankStack`，轻型轮式悬架（`1.45×` 坑洼颠簸）、更高平地极速（`66`）、雪/水阻力更大、冰面更滑（`lateral_grip * 0.72`），同样拥有 3D 爬坡俯仰/侧倾与水面倒影。
  - `scripts/walker_actor.gd`（`WalkerActor`）：复用 `assets/nb3/walk.png` 八方向精灵表，小碰撞半径（`r=4.5` 可穿行树林），自动跟随高程爬坡/下坑、涉水轻微下沉与步态涟漪、冰面脚底滑步与星芒粒子、起伏颠簸踏步晃动。
- **水域倒影与植被交互全面打通**：
  - `scripts/water_zone.gd` 新增 `register_truck()`（镜像 `TankStack`）与 `register_walker()`（垂直翻转 `Sprite2D` 实时同步行走帧）。
  - `terrain_engine/vegetation_system.gd` 同时响应坦克、小车和行人压弯草丛/蕨类与推开灌木。
- **实时热键切换与 HUD（`scripts/tank_battle.gd` + `scripts/tank_range.gd`）**：
  - 支持 **`1`（坦克）/ `2`（小车）/ `3`（行人）/ `Q`（循环切换）**；镜头自动平滑跟随当前控制主体。
  - 顶部中央显示切换胶囊 `[1 TANK] [2 CAR] [3 WALK]`，右上角显示当前主体实时 `POS / ELEV / SPD`，底部提示更新为 `WASD Move`、`1-3/Q Switch`、`LMB Fire`、`F Reset`、`F2 Range`。
  - 仅坦克可开炮；切换至行人时自动静音引擎声。小地图以黄点标记当前主体、青点标记其余停放主体。
- **Godot 4.8 MCP 实机验收**：`filesystem_manage(op="scan")` + `project_run(mode="main")` 零报错启动（`helper_live: true`, `current_run_errors: []`），`editor_screenshot(source="game")` 验证三主体、倒影与 HUD 切换条显示正常。

### 迭代 7（本次）：自由探索模式（移除敌车）+ SpriteCook 级精细像素植被重构
- **自由探索模式（`scripts/tank_battle.gd`）**：
  - 新增可一键切换开关 `const EXPLORATION_MODE := true`（保留全部敌车与战斗代码以便随时复原）；
  - 移除敌方坦克生成与 `SPACE to deploy` 弹窗，启动即直接可驾驶探索全部地形、测试墙体与大型土坡挡弹；
  - HUD 右上角切换为探索遥测：`POS X, Y`、`ELEV +0.0`、`SPD 0`。
- **精细化 SpriteCook 分层像素植被（`tools/draw_vegetation_art.py` + `terrain_engine/vegetation_system.gd`）**：
  - 彻底告别简单几何圆/三角，按手绘像素风重制全部植被：
    - **阔叶橡树（`48×56`）**：树根与竖纹粗糙树皮 + 分叉粗枝 + 深色内冠底衬 + 5 层锯齿状 5 阶色相偏移叶簇（`broadleaf_base.png` + `broadleaf_clump_0..4.png`）。
    - **松树与雪松（`40×52`）**：4 层参差下垂松针枝条，雪松顶部带自然积雪枕与冷蓝阴影（`pine_*` / `snow_pine_*`）。
    - **灌木（`32×24`）**：4 层锯齿叶簇 + 红/黄/白野花浆果点缀（`bush_*`）。
    - **地被植物**：升级弧形草簇（`grass_tuft.png` `20×16`）并新增蕨类植物（`fern.png` `20×16`），支持风吹柔弯与坦克压伏回弹。
- **Godot 4.8 MCP 实机验收**：`filesystem_manage(op="scan")` + `project_run(mode="main")` 零报错启动（`helper_live: true`, `current_run_errors: []`），`editor_screenshot(source="game")` 实机画面验证通过。

### 迭代 6（本次）：按 SpriteCook 方案升级植被为「静止树干 + 内冠 + 多叶团整像素阵风行波」
- **参考与来源**：
  - [SpriteCook — Pixel Art Trees Wind Animation](https://www.spritecook.ai/blog/pixel-art-trees-wind-animation)
  - 评估过 [aimrdy/dotta-experiments](https://github.com/aimrdy/dotta-experiments)（WebGPU + Three.js，不适合作为 Godot 4 2D 运行时依赖；仅借鉴其离线 3D→像素流程与 Kenney CC0 音效思路）。
- **核心改进**：
  - `tools/draw_vegetation_art.py`：将 `broadleaf_tree`、`pine_tree`、`snow_pine`、`bush` 拆分为 `*_base.png`（地面阴影 + 静止树干 + 深色内冠底衬，杜绝叶团错位露缝）与 `*_clump_*.png`（3~4 个独立外层叶团）。
  - `terrain_engine/vegetation_system.gd`：
    - 移除树木与灌木的整图弯曲 Shader，树干完全静止；
    - 新增空间阵风行波（`WIND_DIR = Vector2(0.86, 0.51)` + 间歇阵风与静风 `smoothstep` 包络）；
    - 叶团按整像素循环微移（`roundf`，无亚像素模糊与像素闪烁），上层叶团摆幅略大于下层；
    - 灌木保留坦克擦过时的整像素推开与回弹，草丛保留 `foliage_sway.gdshader` 柔弯与压伏交互。
- **Godot 4.8 MCP 实机验收**：`filesystem_manage(op="scan")` + `project_run(mode="main")` 零报错启动（`helper_live: true`, `current_run_errors: []`），`editor_screenshot(source="game")` 实机画面树干稳固、叶团无缝隙且层次自然。

### 迭代 5（本次）：静态陆地水洼区分 + 有机不规则土坡 + 可复用风吹/压弯植被引擎
- **内陆水域风格区分（告别“海洋感”）**：
  - 在 `assets/maps/battle_yard.terrain.json` 中为每处水域标定 `water_style`：
    - `puddle`（中央雨水洼 `central_pond`）：完全静态水面（`wave_speed=0`、`caustic_strength=0`、`foam_strength=0`、`glint_strength=0`），仅保留柔和深浅半透梯度、微弱静止天空反光带与潮湿暗色边缘，碾压时才产生 PixelFX 涟漪。
    - `pond`（南侧淡水湖 `south_lake`）：柔和内陆青灰配色与极缓水下光斑（`wave_speed=0.28`、`caustic_strength=0.14`）。
    - `marsh`（西南沼泽池 `southwest_marsh`）：偏苔绿泥色与极慢微澜（`wave_speed=0.22`、`caustic_strength=0.10`）。
  - `tools/terrain_baker.py` 同步区分 `puddle`（无芦苇、紧凑湿润泥边）与 `pond`/`marsh`（苔岸、鹅卵石、石块与芦苇丛）。
- **有机不规则土坡（替代规则椭圆）**：
  - 全部 4 座土坡（`west_flank_mound`、`northwest_ridge`、`north_bastion_hill`、`south_berm`）启用 `"organic": true`、独立 `"seed"` 与 `"irregularity"`。
  - `terrain_engine/terrain_field.gd` 与 `tools/terrain_baker.py` 共享极坐标调制公式，确保不规则山脊外形、高程爬坡物理与 2.5D 挡弹判定严格一致。
- **可复用植被引擎（开源优先：`terrain_engine/vegetation_system.gd`）**：
  - **Shader**：`shaders/foliage_sway.gdshader` 适配自 CC0 [GodotShaders 2D Wind Sway](https://godotshaders.com/shader/2d-wind-sway/) 与 MIT [mlaass/dynamic-2d-grass](https://github.com/mlaass/dynamic-2d-grass) 载具压弯交互思路。
  - **素材**：`tools/draw_vegetation_art.py` 程序化生成 `assets/vegetation/` 下 5 套风格一致的像素精灵（`grass_tuft`、`bush`、`broadleaf_tree`、`pine_tree`、`snow_pine`）。
  - **数据驱动散布**：读取 `assets/maps/battle_yard.terrain.json` 的 `vegetation` 规则，按区域权重将植被种在草地、不规则土坡高地（视觉按 `height_at(pos)` 精准抬升）与雪原上；自动避开中央交战区、水域、冰面、弹坑、泥洼与墙体掩体。
  - **交互与碰撞**：树木底部挂载小半径 `StaticBody2D`（`r=4.5`）阻挡坦克；草丛与灌木非阻挡且支持 `step_interaction(tanks, delta)`，坦克驶过时向两侧压弯并弹簧回弹。
- **Godot 4.8 MCP 实机运行验收**：
  - 通过 `filesystem_manage(op="scan")` 导入新增植被贴图后，`project_run(mode="main")` 零报错启动（`helper_live: true`, `current_run_errors: []`）。
  - 实机截图验收确认：中央雨水洼安静自然（无海洋波纹/海浪白沫）、四周土坡为不规则自然山脊轮廓、草丛/灌木/树木自然生长于土坡高地与草地且随风摇曳。

### 迭代 4（本次）：有机不规则水域/冰面岸线 + Voronoi 焦散像素水面 + Godot 4.8 实机联调
- **自然有机岸线（Single Source of Truth）**：
  - 在 `assets/maps/battle_yard.terrain.json` 为全部 3 处水域与 2 处冰面启用 `"organic": true`、独立 `"seed"` 与 `"irregularity"`。
  - 在 `terrain_engine/terrain_field.gd`、`tools/terrain_baker.py`、`shaders/water_surface.gdshader` 中复用同一套极坐标谐波调制公式，保证岸线碰撞/涉水深度、64 段裁剪多边形、烘焙泥岸/碎石/芦苇和 Shader 浪花像素级对齐。
  - `tools/terrain_baker.py` 升级绘制湿润泥岸、水下鹅卵石、岸边石块与芦苇丛，以及不规则冰湖裂纹。
- **Voronoi 焦散像素水面 Shader（`shaders/water_surface.gdshader`）**：
  - 参考开源 GodotShaders.com 4.x 像素风 Voronoi 焦散与岸线浪花方案（`GL Compatibility` 兼容）。
  - 双层流动 Voronoi 蜂窝焦散光网、浅/中/深三阶半透色彩渐变（浅水可见水下碎石）、有机岸线动态拍岸白沫与随机闪烁高光点。
- **Godot 4.8 MCP 实机运行验收**：
  - 已在本项目 `addons/godot_ai/` 安装 `Godot AI 3.2.4` 并通过 Antigravity MCP 插件连接成功。
  - 通过 `project_run` 启动 `tank_battle.tscn` 零报错运行（`helper_live: true`, `current_run_errors: []`）。
  - 通过 `editor_screenshot(source="game")` 实机截屏验证：10 倍大地图、砖墙掩体接缝与 Y-Sort、立体高坡、有机 Voronoi 焦散水池与 HUD 小地图均显示正常。

### 迭代 3（本次）：10 倍大场景扩建 + 多水域/冰面 + 掩体墙体 + 大型土坡挡弹 + 小地图
- **10 倍面积扩建**：
  - 地图贴图由 `704×440` 扩大至 **`1664×920`**（约 92KB），可玩范围由 `256×192`（49,152）扩至 **`800×600`（480,000，约 9.77×）**。
  - `terrain_engine/terrain_field.gd`、`scripts/water_zone.gd` 与 `tank_range.gd` 全面升级支持**多水域（3 处）与多冰面（2 处）**，共 17 个生态/地形区：草地 ×2、大型阻挡土坡 ×4（高 `12.0~15.0`）、雪地 ×2、冰面 ×2、水域 ×3、坑洼区 ×2、弹坑 ×2。
  - 中央 `START = (-17, 42)`、3 个靶标与 3 辆敌车初始巡逻路线全部保持净空。
- **掩体墙体与可复用构建器（`terrain_engine/obstacle_builder.gd`）**：
  - `assets/maps/battle_yard.terrain.json` 新增 `obstacles` 数组（10 处掩体）。
  - `wall_segment`（4 处）：复用 `scripts/street.gd` 的分段 `res://assets/wall.png` 与前缘 Y-Sort 碰撞方案。
  - `bunker_block` / `rock_barrier`（6 处）：按 `concrete` / `snow` / `ice` / `rock` 主题绘制等距 3D 掩体块并生成 `StaticBody2D`（`collision_layer = 1`）。
  - `tank_battle.gd` 同步为敌方坦克开启 `collision_mask = 1 | 2 | 4`，双方均可被墙体/掩体阻挡移动。
- **2.5D 高程弹道遮挡（墙体 + 大型土坡阻挡攻击）**：
  - `terrain_engine/terrain_field.gd` 新增 `raycast_obstacles()`（精确 Slab 线段-矩形求交）、`raycast_terrain_slope()`（56 步射线采高 + 5 次二分精化）与统一入口 `raycast_cover()`。
  - `tank_range.gd` 与 `tank_battle.gd` 的 `_resolve_shot()` 对**玩家与敌方双向生效**：低地平射遇到高土坡或墙体会被阻挡并触发对应火花/扬尘爆焰（`_play_cover_hit`）；**驶上高坡顶端射击（`origin_z = terrain_elevation + 5.5`）可越过下坡实现高打低**。
- **HUD 战术小地图**：
  - `tank_range.gd` 右下角新增紧凑小地图（`Rect2(298, 152, 78, 58)`），绘制全部生态区、土坡、掩体墙体、玩家黄点及敌车红点（通过 `_minimap_enemies()` 钩子）。
- **Godot MCP 联调状态**：
  - `godot-ai` MCP 已成功安装为独立插件 `~/.gemini/config/plugins/godot-ai/`（不影响 Codex）且已在本会话激活响应；调用 `editor_state` 返回 `PLUGIN_DISCONNECTED`（等待在 Godot 编辑器内打开本项目并启用 Godot AI 插件连上端口 8000/9500）。

### 迭代 2.1（Bug 修复）：修复草地/雪地/坡地/冰面斜向速度爆炸甩飞问题
- **根因**：`scripts/tank_chassis.gd` 的 `drive()` 在对 `velocity` 做前向/侧向分解时，先对 `fwd` 与 `rgt` 施加了等距压扁 `SQUASH = 0.5` 再归一化，导致斜向行驶时两基向量**不再正交**（`fwd.dot(rgt) != 0`），每帧重组 `fwd * dot(fwd) + rgt * dot(rgt)` 产生指数级速度放大，直接把坦克甩到地图边缘（Python 复现旧公式在草地 45° 120 帧内速度飙升远超上限）。
- **修复**：
  - 将前向/侧向速度分解移至**未压扁的正交空间**（`unsq = Vector2(velocity.x, velocity.y / SQUASH)`，`fwd = Vector2.UP.rotated(hull.yaw)`，`rgt = Vector2.RIGHT.rotated(hull.yaw)`），阻尼后乘回 `SQUASH` 并加 `limit_length(maxf(speed * terrain_speed_scale, 1.0) * 1.12)` 兜底。
  - 微调 `terrain_engine/terrain_catalog.gd` 的 `ice` 预设（`accel_scale: 0.34`、`turn_scale: 0.75`、`lateral_grip: 0.14`），保持冰面漂移明显且可控。
  - 在 `tools/verify_tank_terrain.gd` 增加 4 种地形 × 4 个斜向角的回归验证（`Diagonal driving stays within speed cap on all biomes`）。
- **避坑记录**：在等距压扁坐标系中做任何正交投影/分解（速度、摩擦力、受击法线）都必须先**反压扁**（`y / SQUASH`），计算完毕再压回（`y * SQUASH`）。

### 迭代 2（本次）：场景扩大（704×440）+ 地形引擎沉淀 + 草地/雪地/坡地/冰面
- **地图扩大与死区跟随镜头**：
  - 地面贴图从 `384×240` 扩大至 **`704×440`**，可玩范围从 `[-68..68, -53..53]` 扩至 **`[-128..128, -96..96]`**。
  - `$Ground.position` 自动偏移至 `terrain.map_offset()`（`(-160, -94)`），使中心 `ORIGIN = (192, 130)` 像素级不变，**`START` 与旧版战斗/受击测试零回归影响**。
  - 新增平滑死区跟随镜头（`CAMERA_DEADZONE = Rect2(112, 72, 160, 116)`），驶出中央区域后平滑追踪，严格夹紧在地图边界内，并同步更新 `_miss_endpoint()` 与敌车血条屏幕投影。
- **新增 4 类地形区域（`assets/maps/battle_yard.terrain.json`）**：
  - 西侧草地（`west_meadow`）：`Rect2(-124, -16, 52, 74)`，轻阻力、柔和颠簸、飞舞草叶粒子。
  - 西北丘陵（`northwest_hill`）：中心 `(-74, -64)`，高度 `+9.5`，分层等高线立体坡地，上坡低头/抬头俯仰与爬坡减速、下坡加速。
  - 北侧山脊（`north_ridge`）：中心 `(-8, -74)`，高度 `+7.5`，连绵高地。
  - 东北雪地（`northeast_snowfield`）：`Rect2(58, -92, 66, 68)`，明显拖拽减速（`0.70`）、履带下陷（`-0.95`）、粉雪喷溅。
  - 东南冰面（`southeast_ice`）：中心 `(92, 28)`，椭圆半径 `(30, 24)`，**低横向抓地力（`0.07`）漂移打滑**、冰面像素晶面与滑动反光 Shader、冰屑火花。
- **新增开源代码与素材**：
  - `shaders/ice_surface.gdshader`：适配自 [GodotShaders.com 2D Frost/Ice](https://godotshaders.com/shader/frost-and-freeze-for-2d-sprites/)（晶面切分、滑动高光、冰岸白霜、GL Compatibility）。
  - `assets/pixelfx/grass-rustle.{png,json}`（11 帧，16 FPS）、`snow-spray.{png,json}`（12 帧，16 FPS）、`ice-skid.{png,json}`（11 帧，18 FPS）：基于 MIT 开源库 `patch-gg/pixelfx` 的 `Particles`/`Bits`/`drawLeaf` 核心模块导出（`loop: false`）。
  - `scripts/tank_chassis.gd` 的 `drive()` 引入开源 Godot 4 横向速度分解漂移模型（参考 [tomaga-dev/DriftCarG4](https://github.com/tomaga-dev/DriftCarG4)），仅在 `terrain_lateral_grip < 0.99` 时启用，确保平地混凝土手感 100% 不变。
- **新增 HUD**：左上角轻量地形徽章，驶入非平地地形时实时显示当前材质标签与对应配色边框。

### 迭代 19（已完成并经 Godot 4.8 MCP 实机验证）：方案 A — 2.5D 植被深度分层修复 + 投影 + 遮挡渐隐 + 轻微视差
- **问题根因**：*Pixel Play* 的 `Ground`（地面落叶/阴影层）与 `Plant` 同处 `z_index = 0`，当坦克处于树根略上方（`y` 略小）时，整棵树（含地面层）会被 Y-Sort 画在坦克上面，出现“树底盖车”；同时缺少 2.5D 俯视角投影与遮挡透视，显得偏 2D 纸片感。
- **方案 A 实施清单**：
  - **建立明确 Z 层级栈**（[`scripts/tank_range.gd`](scripts/tank_range.gd)）：`$Ground.z_index = -10` → `WaterZone = -5` → `IceZones = -4` → **树底落叶/草边/阴影 = `-1`** → `$Yard` Y-Sort 实体（坦克/汽车/小人/树干/墙体）`= 0`，彻底根治树底遮挡车辆。
  - **2.5D 等距椭圆接地阴影**（[`terrain_engine/pixel_play_tree.gd`](terrain_engine/pixel_play_tree.gd)）：新增 `IsoShadow` 子节点（`z_index = -1`，向东南微偏），让所有树木与灌木稳稳扎在 `SQUASH = 0.5` 等距地面上。
  - **树冠遮挡自动半透明**：新增 `update_occlusion(actors, delta)`，当任意操控主体处于大树后方且位于树冠投影范围内时，仅将 `Plant` / `Leaves` 平滑渐隐至 `alpha = 0.42`，驶离后平滑恢复 `1.0`。
  - **轻微 2.5D 高度视差**：新增 `apply_parallax(view_center)`，镜头平移时树干底部锚定地面不动，树冠产生 `±2.2px × ±1.2px` 的轻微透视偏移，增强立体体积感。
  - [`terrain_engine/vegetation_system.gd`](terrain_engine/vegetation_system.gd) `step_interaction()` 扩展可选参数 `view_center` 并统一调度上述两项效果。
- **实机验证（Godot 4.8 Steam + `godot-ai` MCP）**：
  - `project_run(mode="main")` **`current_run_errors: []`**，`384×216` 实机截图确认每株植物具备柔和 2.5D 东南投影、地面层不再压车。

### 迭代 18（已完成并经 Godot 4.8 MCP 实机验证）：主探索地图全面改造为暖绿森系草地 + 花草去闪烁升级
- **重绘统一森系主探索地图**（[`tools/terrain_baker.py`](tools/terrain_baker.py) + [`project.godot`](project.godot)）：
  - 彻底移除冷蓝灰工业水泥地、灰格子边框与靶场停车虚线；
  - 重构为与 `PixelPlayTree` 植被色调高度统一的 **暖绿林间草地（`#526d3a` + 阳光/苔藓斑块）+ 中央自然泥土空地 + 4 条蜿蜒泥土林间小路**（通往西侧草甸、北侧山丘、东侧雪原与南侧湖泊）；
  - 同步暖化全部地形区配色（苔藓绿分层缓坡、暖褐泥坑/弹坑、湿润泥边静止水洼、柔化雪地过渡边）及 `default_clear_color = #1a2b24`。
- **彻底消除草地与花朵颜色闪烁**（[`tools/build_grass_flower_suite.py`](tools/build_grass_flower_suite.py) + [`terrain_engine/vegetation_system.gd`](terrain_engine/vegetation_system.gd) + [`terrain_engine/pixel_play_tree.gd`](terrain_engine/pixel_play_tree.gd)）：
  - 改用 **`64×44` 原生画布**，主探索场景锁定精确 **`scale = 0.50`（2:1 整数倍，取消草花随机小数缩放）**，杜绝非整数最近邻采样丢像素闪烁；
  - 加粗草叶与蕨叶主体（`>= 1.7px`），加入 **帧间 `0.6px` 滞回吸附**，去除刺眼 `#ffffff` 孤立高光点改用柔和低对比花瓣色阶，并放缓 `breeze` 播放帧率（`7..12 FPS`）。
- **实机验证（Godot 4.8 Steam + `godot-ai` MCP）**：
  - 重新烘焙 `assets/range.png` 与 4 套草花图集 → `filesystem_manage(op="scan")` → `project_run(mode="main")` **`current_run_errors: []`**，实机截图确认地面与植被高度融合、草花扎实清晰无闪烁。

### 迭代 17（已完成并经 Godot 4.8 MCP 实机验证）：整套 16 款 `PixelPlayTree` 植被正式接入主探索场景
- **完善通用基底交互**（[`terrain_engine/pixel_play_tree.gd`](terrain_engine/pixel_play_tree.gd)）：
  - `setup()` 新增 `solid: bool = true` 参数（大树保留树干实体碰撞，灌木/草地/花朵零碰撞可自由穿行）；
  - 新增 `shake(force)` 与 `1.8s` `shake_cooldown` 冷却，载具或行人擦过树干或穿过灌木草花时自动触发摇晃与落叶/落瓣爆发。
- **全量注册 16 款资产**（[`terrain_engine/vegetation_system.gd`](terrain_engine/vegetation_system.gd)）：
  - `PP_SPECS` 注册全部 **7 棵树**（`scale ≈ 0.44..0.46`）、**5 款灌木**（`scale = 0.27`）、**4 款草花**（`scale = 0.40..0.42`），每株带 `±8%` 自然大小微差；统一由 `SplineWind` 阵风场驱动局部风速与状态平滑切换。
- **按生态区重配散布**（[`assets/maps/battle_yard.terrain.json`](assets/maps/battle_yard.terrain.json)）：
  - 出生点周边土坡与草地：混合绿树、白桦、大橡树、红枫、樱花、草地/碎花/深林灌木、高草与野花/薰衣草；
  - 东北雪地与雪坡：切换为 **`tree_frost_01` 覆雪大树** + **`bush_frost_01` 覆雪灌木**。
- **实机验证（Godot 4.8 Steam + `godot-ai` MCP）**：
  - `scene_open("res://tank_battle.tscn")` → `project_run(mode="main")` **`current_run_errors: []`**，`384×216` 实机截图确认草花灌木比例协调、樱花/绿树/薰衣草/野花层次极佳。

### 迭代 16（已完成并经 Godot 4.8 MCP 零报错实机运行）：`PixelPlayTree` 7 树种变体库（双剪影 + 银白树皮 + 四季）
- **扩展换色工厂支持树皮 + 叶色联合精确重映射**（[`tools/recolor_pixel_play_tree.py`](tools/recolor_pixel_play_tree.py)，`--trees` 离线沙箱派生，`fallback_px=0`）：
  - 新增 `BARK_PRESETS`（`birch_white` 银白桦皮、`frost_bark` 冷灰霜皮）与 19 级 `MAPLE_PRESETS`（`oak_summer`、`winter_frost`）。
  - 从本地 `green_tree_01`（轻盈展开剪影）与 `maple_01`（宽厚苍劲剪影）派生出 5 款新树种，连同原有 2 款形成 **7 款高精度动态树种库**：
    1. `tree_birch_01`（银白树皮 + 浅金嫩绿叶冠）
    2. `tree_oak_01`（苍劲剪影 + 19 级暖金橄榄夏日大橡树）
    3. `tree_emerald_01`（冷调深林翡翠绿树）
    4. `tree_frost_01`（苍劲剪影 + 冷灰树皮 + 顶层覆雪寒冬大树）
    5. `tree_sakura_01`（春日柔粉樱花树）
    6. `green_tree_01`（森系嫩绿乔木基底）
    7. `maple_01`（秋日金橙红枫）
- **调试室新增林地与四季同屏套装**（[`scripts/vegetation_studio.gd`](scripts/vegetation_studio.gd)）：
  - 新增 **`TREE SUITE: WOODLAND`**（白桦 / 绿树 / 大橡树 / 翡翠树 4 株并排）与 **`TREE SUITE: SEASONS`**（樱花 / 夏橡 / 秋枫 / 冬雪 4 株并排），以及全部 7 款单株 1:1 切换。
- **验证**：`filesystem_manage(op="scan")` → `project_run(mode="current")` **`current_run_errors: []`**，5 款新树首帧均已目视检查零串色。

### 迭代 15（已完成并经 Godot 4.8 MCP 零报错实机运行）：`PixelPlayTree` 动态草地与花朵套装 + 迷你生态组合视图
- **新增动态草地与花朵离线工厂**（[`tools/build_grass_flower_suite.py`](tools/build_grass_flower_suite.py)）：
  - 配色直接对齐 `bush.hex`，完全遵循 **`PixelPlayTree` `*.pptree.json` 四层多帧协议**（`idle` 1 帧 + `breeze` 36 帧滚动波浪 + `wind` 32 帧强风伏倒 + `shake` 16 帧阻尼回弹 + `drift` 48 帧花粉飘散 + `fall` 48 帧花瓣/草籽爆发，12 FPS）。
  - 导出 4 套可复用草花素材包至 `assets/vegetation/pixel_play/`：
    1. `grass_meadow_01`（`80×56`：草地嫩绿细弯草 + 金色草穗）
    2. `grass_clover_01`（`80×56`：深林翡翠草 + 羽状蕨叶 + 奶白三叶花苞）
    3. `flower_wild_01`（`84×60`：天蓝/金黄/珊瑚红饱满像素野花）
    4. `flower_lavender_01`（`84×60`：紫罗兰薰衣草花穗 + 白瓣金芯雏菊）
- **调试室新增对比与生态组合**（[`scripts/vegetation_studio.gd`](scripts/vegetation_studio.gd)）：
  - 默认展示 **`GRASS & FLOWERS (4X)`**（4 款草花并排，1.3× 清晰特写）；
  - 新增 **`MINI MEADOW (ALL)`**（支持 `multi_pptree` 按单株缩放）：把 **`green_tree_01` + `bush_01` + `bush_blossom_01` + 4 款草花** 组合成同一片会呼吸的生态草坪，统一接受风力滑条、风向、`SHAKE` 摇晃与 24h 昼夜光照测试。
- **验证**：`filesystem_manage(op="scan")` → `project_run(mode="current")` **`current_run_errors: []`**，4 款草花静态首帧均已精修并目视验收。

### 迭代 14（已完成并经 Godot 4.8 MCP 零报错实机运行）：`PixelPlayTree` 5 款灌木丛套装 + 调试室同屏对比
- **扩展换色改造工厂**（[`tools/recolor_pixel_play_tree.py`](tools/recolor_pixel_play_tree.py)）：
  - 新增 `BUSH_SRC_FOLIAGE` 12 级绿叶索引精确映射（木质枝干 `#463b35/#322c28` 100% 保留，`fallback_px=0`），并支持 **`--from-local`** 直接从仓库内 `bush_01` 基底离线派生（零外部依赖）。
  - 一次性导出 5 款风格鲜明的动态灌木（全部保留 46 帧微风、38 帧强风、19 帧摇晃、60 帧飘叶、109 帧落叶）：
    1. `bush_01`（原版草地嫩绿）
    2. `bush_emerald_01`（深林冷调苔藓绿）
    3. `bush_blossom_01`（顶层 4.2% 叶尖转为柔和天蓝奶白碎花，鼠尾草绿叶底）
    4. `bush_autumn_01`（金橙→赤褐暖秋色，呼应 `maple_01`）
    5. `bush_frost_01`（顶部积雪覆盖冷青针叶，专配雪地/冰面生态区）
- **调试室升级同屏展示**（[`scripts/vegetation_studio.gd`](scripts/vegetation_studio.gd)）：
  - 新增 `multi_pptree` 模式，默认显示 **`BUSH SUITE (4X)`**（4 款灌木同屏并排，统一受风力滑条、风向翻转、`SHAKE` 摇晃与 24h 昼夜光照驱动），`< / >` 可切到每一款 1:1 单株特写（含 `BUSH: FROST SNOW`）及乔木对比。
- **验证**：`filesystem_manage(op="scan")` → `project_run(mode="current")` **`current_run_errors: []`**，4 款新灌木静态首帧均已目视检查零串色。

### 迭代 13（已完成并经 Godot 4.8 MCP 实机验证）：固化 `PixelPlayTree` 基底组件 + 换色改造工厂 + `640×360` 高清调试室
- **固化可复用换色改造工厂**（[`tools/recolor_pixel_play_tree.py`](tools/recolor_pixel_play_tree.py)）：
  - 基于 *Pixel Play*（FeralUI 免费商用且允许改造的 `LICENCE.txt`）源目录，对 `cherry` 的 11 级花瓣色阶进行 **1:1 精确 RGB 重映射**（树干/地面草色 100% 保留，零粉像素残留 `fallback_px=0`）。
  - 内置色板预设：`woodland_green`（取自同作者 `bush.hex`）、`deep_emerald`、`golden_oak`、`original`，一键导出 `*.pptree.json` 与全套 `idle/breeze/wind/shake/drift/fall` PNG。
  - 首批导出基底素材：`assets/vegetation/pixel_play/green_tree_01/`（樱花改森系绿乔木）、`maple_01/`、`bush_01/`。
- **固化通用 Godot 4 基底组件**（[`terrain_engine/pixel_play_tree.gd`](terrain_engine/pixel_play_tree.gd)，`PixelPlayTree`）：
  - 共享图集缓存，严格按 `Ground → Plant → Grass → Leaves` 4 层由后到前叠加；
  - 随连续风速 `0.0..1.6` 自动平滑切换 `idle / breeze / wind` 并按风速调帧率，支持风向镜像翻转与 `shake` + 多图集 `fall` 同步播放。
- **调试室升级至 `640×360` 高精度（16:9）**（[`scripts/vegetation_studio.gd`](scripts/vegetation_studio.gd)）：
  - 进入调试室动态提升 `content_scale_size = Vector2i(640, 360)`，退出返回主场景（`F4`）自动恢复 `Vector2i(384, 216)`。
  - 默认居中展示 **`GREEN TREE #1 (BASE)`**，可一键切换对比 `maple_01`、`bush_01`、`oak_01`；实时风力、24h 昼夜、自动循环与摇树落叶全部正常。
- **如何基于此基底新增一棵新树？**
  - 在 `tools/recolor_pixel_play_tree.py` 的 `PALETTE_PRESETS` 中添加一组 11 色阶（或复用 `deep_emerald` / `golden_oak`），调用 `export_variant(pack_root, "cherry", "<new_name>", "<preset>")`，运行时用 `PixelPlayTree.new().setup("res://assets/vegetation/pixel_play/<new_name>/<new_name>.pptree.json", ...)` 即可直接挂载。
- **实机验证**：Godot 4.8 `filesystem_manage(op="scan")` 注册全局类 `PixelPlayTree`，`project_run(mode="current")` **`current_run_errors: []`**，实机 `640×360` 截图确认绿叶层次通透、空中飘落绿叶清晰锐利。

### 迭代 12（已完成并经 Godot 4.8 MCP 实机验证）：独立植被调试室 `vegetation_studio.tscn`（风力 + 昼夜 + 骨骼线框）
- **新增独立调试场景**：[`vegetation_studio.tscn`](vegetation_studio.tscn) + [`scripts/vegetation_studio.gd`](scripts/vegetation_studio.gd)，主场景按 **`F4`** 一键进入/返回。
- **核心调试能力**：
  - 纯净 16:9 草地展示舞台，居中对比 **`OAK #1 (RIGGED)`** 与其他树种/三类灌木（`< / >` 或 `Q / E` 切换）；
  - **`1X / 2X` 特写缩放（`Z`）**、**实时骨骼线框叠加（`B`，依托 `RiggedTree.get_debug_bones()`）**、**手动摇树落叶（`Space`）**；
  - **风力调节面板**：连续滑条（`0.00..1.60`）、`CALM / BREEZE / WIND / STORM` 四档快捷按钮与风向翻转（`-> / <-`）；
  - **24 小时昼夜光照面板**：独立 `CanvasModulate` 曲线驱动、`DAWN / DAY / DUSK / NIGHT` 快捷切换、`AUTO` 自动昼夜循环（`T`）及黄昏/夜晚萤火虫；HUD 置于独立 `CanvasLayer`，黑夜下仍保持锐利清晰。
- **实机验证**：Godot 4.8 直接打开并运行 `res://vegetation_studio.tscn`，**`current_run_errors: []`**，实机截图确认布局零重叠、按钮与滑条清晰直观。

### 迭代 11（已完成并经 Godot 4.8 MCP 实机验证）：路线 B — Pixel Play 骨骼弹簧树木引擎 + 第一棵橡树 `oak_01`
- **通过 REA 逆向解析 `pixel-play-animated-trees 2`（`play/pixel-play.js`）并按复古像素尺度移植核心算法**（不含超高分辨率与鼠标拖拽回弹）：
  - 新增 [`terrain_engine/spline_wind.gd`](terrain_engine/spline_wind.gd)（`SplineWind`）：完整移植互质双周期三次 Hermite 样条风曲线（`4.8s` + `7.3s × 0.93`）与骨骼层级深度延迟（`0.055s/层`），消除机械 `sin()` 循环。
  - 新增 [`terrain_engine/rigged_tree.gd`](terrain_engine/rigged_tree.gd)（`RiggedTree`）：通用数据驱动骨骼树木节点（共享图集缓存、`BackLeaves` / `Trunk` / `Leaves` 前后穿插分层、按骨骼半径插值固有频率与阻尼、`bind` 多骨骼加权蒙皮、**`0.6px` 滞回整像素吸附**消除 `.5` 边界抖动、阵风与载具/角色擦碰触发**单摆式物理落叶**）。
- **第一棵精调样板树 `oak_01`**（[`tools/build_oak_rig.py`](tools/build_oak_rig.py)）：
  - 输出 `assets/vegetation/rigged/oak_01_atlas.png`（`256×97` 紧凑图集）+ `oak_01.rig.json` + `oak_01_preview.png`。
  - 复古 `84×84` 尺度，**9 根层级骨骼** + **28 块无硬黑边的通透碎叶簇**（6 块暗部内衬在枝干后方 + 22 块中亮碎叶在枝干前方，透出弯曲棕色树枝）。
- **接入与实机验证**：
  - [`terrain_engine/vegetation_system.gd`](terrain_engine/vegetation_system.gd) 新增 `RIGGED_SPECS`（将 `oak_a` / `broadleaf_tree` 接入 `oak_01.rig.json`），并在 `step_interaction()` 中接通 `spline_wind` 与靠近树干擦碰摇叶反馈。
  - Godot 4.8 `filesystem_manage(op="scan")` 注册新全局类 `SplineWind`、`RiggedTree`，`project_run(mode="main")` **`current_run_errors: []`**，实机截图确认左上角 `oak_01` 立体通透自然。

### 迭代 10（已完成并经 Godot 4.8 MCP 实机验证）：像素级有机风动 Shader + 阵风落叶 + 多轮廓树种与三类灌木
- **消除纸板式僵硬风动**：
  - 新增 [`shaders/canopy_rustle.gdshader`](shaders/canopy_rustle.gdshader)（`GL Compatibility` 兼容）：在 `WindField` 连续弹簧风偏 `sway_x` 上叠加 **高度柔化倾斜 + 错相行波涟漪 + 2×2 像素微叶簇阵风抖动**，最终严格 `round()` 到整像素采样（锐利无模糊、无纸板生硬平移）。
  - 在 [`terrain_engine/vegetation_system.gd`](terrain_engine/vegetation_system.gd) 新增 **阵风飘落像素落叶**（上限 `24` 片 2×1 像素 `ColorRect`，按树种配色飘落：橡树黄绿、秋枫金橙红、白桦浅金、雪杉雪絮）。
- **彻底拉开树叶与灌木轮廓区分**（重写 `tools/draw_vegetation_art.py`）：
  - **树木 6 种形态**：宽展左倾古橡 `oak_a`（`84×84`，8 团锯齿碎叶簇）、挺拔双层林橡 `oak_b`（`76×86`，深翡翠橄榄）、暖色秋枫 `maple_tree`（`78×82`，掌状尖叶 + 金橙赤红渐变，参考 `Pixel Play: Animated Trees`）、非对称垂枝云杉 `pine_tree` / 雪杉 `snow_pine`（`56×96`）、银白纤细羽叶白桦 `birch_tree`（`54×94`，散落菱形小叶）。保留 `broadleaf_*` 别名兼容旧配置。
  - **灌木 3 种形态**：低矮带枯枝与红浆果的荆棘灌木 `bush_berry`（`38×26`）、高茎疏朗蓝白碎花灌木 `bush_flower`（`36×30`）、放射状 8 大片尖叶的阔叶丛 `bush_broadleaf`（`32×24`，可穿行压弯）。保留 `bush_*` 别名兼容旧配置。
- **实机验证（Godot 4.8 Steam + `godot-ai` MCP）**：
  - `filesystem_manage(op="scan")` → `project_run(mode="main")` → **`current_run_errors: []`**，`canopy_rustle.gdshader` 零编译错误；实机截图确认秋枫、古橡、白桦、三类灌木与苔藓巨石同屏轮廓鲜明区分。

### 迭代 9（已完成并经 Godot 4.8 MCP 实机验证）：NB3 奔跑动画 + 16:9 参考比例 + SpriteCook 原版风场与森林植被升级
- **NB3 奔跑动作（开源素材直用）**：
  - 直接从同源 CC0 仓库 [`cayden970207/nb3-pixel-character-craft`](https://github.com/cayden970207/nb3-pixel-character-craft) 复用 `mannequins/chibi_32/iso8/run.png`（`256×256` RGBA，8×8 等距方向）至 `assets/nb3/run.png`，保留 `assets/nb3/LICENSE`。
  - 升级 `scripts/walker_actor.gd` 与 `scripts/tank_battle.gd`：新增 **`Shift` 冲刺奔跑**（`RUN_SPEED = 60.0` vs 步行 `34.0`），高速时自动切换 `RUN_SHEET`、提速动画频率与轻盈起伏，并在涉水奔跑时触发 `splash = true` 水花及更高频率草雪冰反馈。
- **16:9 无遮挡参考比例与悬浮半透明 HUD**：
  - `project.godot` 切换至标准 16:9 视口 **`384×216`**（窗口 `1152×648`，3× 整数缩放）。
  - `scripts/tank_range.gd` 抽象 `_view_field()` / `_camera_deadzone()` 并适配 `384×216` 边界与底栏坐标（保持 `ORIGIN = (192, 130)` 不变，零地形偏移）。
  - `scripts/tank_battle.gd` 在 `EXPLORATION_MODE` 下移除厚重上下不透明黑栏，改用四角半透明悬浮 HUD（左上 `[1 TANK] [2 CAR] [3 WALK]` + 地形徽章、右上 `POS/ELEV/SPD/RUN` 遥测、左下精简按键提示、右下紧凑小地图）。
- **SpriteCook 原版风场与弹簧质点树冠引擎**：
  - 新增 `terrain_engine/wind_field.gd`：直接移植 [SpriteCook 官方 `wind.gd`](https://www.spritecook.ai/blog/pixel-art-trees-wind-animation) 的阵风/微风高斯带、`LOOP = 20.0`、`WAVE_PERIOD = 1.54`、`WAVE_LENGTH = 69.0` 与行波相位计算（按 `240px` 周期折返 `y` 适配扩大地图）。
  - 升级 `terrain_engine/vegetation_system.gd` 为 SpriteCook 三层结构（`Trunk` + `Inside` + `Clumps`）+ 弹簧质点阻尼响应（`push` / `spring_period` / `damping` / `inner_stiffness` / `trunk_bend`）+ 整像素 `roundf()` 行波偏移，杜绝亚像素闪烁。
- **高品质森林植被美术与配置**：
  - 重写 `tools/draw_vegetation_art.py`，参考用户两张参考图输出：
    - **大橡树 `84×84`**（`broadleaf_base.png` 盘根与分叉大枝 + `broadleaf_inside.png` 暗部内芯 + `broadleaf_clump_0..9.png` 10 团 Bayer 抖动金橄榄/冷青绿叶球）
    - **高云杉 / 雪杉 `56×96`**（6 层自然垂坠羽状针叶裙摆 + `trunk_bend` 轻微风弯）
    - **白桦树 `52×92`**（银白树干带黑横纹 + 6 团通透橄榄金叶簇）
    - **森林灌木 `36×28`**（3 层拆分 + 角色推开交互）
    - **苔藓巨石 `28×20`**（固态圆碰撞体，灰石切面 + 苔藓顶）与 **野花草丛 `20×18`**（红蓝黄像素野花）。
  - 更新 `assets/maps/battle_yard.terrain.json` 在草地与丘陵规则中加入 `birch_tree`、`mossy_rock`、`wildflower_tuft`。
- **实机验证（Godot 4.8 Steam + `godot-ai` MCP）**：
  - 完成 `filesystem_manage(op="scan")` → `project_run(mode="main")` → **`current_run_errors: []`**，截取 `384×216` 游戏实机画面确认 16:9 比例、悬浮 HUD、大橡树/灌木/野花与坦克/汽车/NB3 小人全部清晰正常。

### 迭代 1（已推送 commit `e68d28f`）：坑洼、大弹坑、水池涟漪与实时倒影
- 新增 `scripts/water_zone.gd`、`shaders/water_surface.gdshader`、`shaders/water_reflection.gdshader`。
- 扩展 `scripts/tank_stack.gd` 支持 `terrain_pitch` / `terrain_roll` / `terrain_elevation` / `water_submerge` / `reflection_pass`。
- 从 `patch-gg/pixelfx` 导出 `water-ripple.{png,json}`（16 帧）与 `water-splash.{png,json}`（17 帧）。
- 实现坑洼震动、大弹坑下坑/坑底/上坑俯仰与侧倾、水池涟漪裁剪与实时镜像倒影。

---

## 4. 验证状态与复现命令

### 当前回归结果

本轮使用 macOS 上的 Godot `4.8.stable.steam.6b1d9928d`，在项目目录无界面运行。

| 检查 | 结果与覆盖范围 |
|---|---|
| 主场景启动与退出 | 自由探索运行 60 帧后正常退出，原 `CanvasItem` 和 `ObjectDB` 泄漏警告消失 |
| 植被调试室启动与退出 | 运行 60 帧后正常退出，未输出错误或警告 |
| `verify_tank_battle.gd` | 0 项失败。覆盖三敌车巡逻与反击、躲避、双方受击、侧击落地、自动装填、胜负、重开和靶场往返 |
| `verify_tank_contacts.gd` | 0 项失败。覆盖不同车身朝向下的侧击触地、正尾受击及重置取消触地 |
| `verify_tank_terrain.gd` | 0 项失败。覆盖涟漪、倒影、水花、地形响应、掩体判定和重置 |
| `verify_tank_range.gd` | 0 项失败。覆盖炮管后座、防连发、弹丸与命中特效、清靶和配送街区往返 |

```bash
godot --headless --path . --quit-after 60
godot --headless --path . res://vegetation_studio.tscn --quit-after 60
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_battle.gd -- --tank-battle
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_contacts.gd
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_terrain.gd
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_range.gd
```

### 历史静态检查

1. 全部新增/修改 GDScript、Shader、JSON 路径静态引用检查：**0 缺失**。
2. 5 套新 PixelFX 精灵表（`water-ripple`、`water-splash`、`grass-rustle`、`snow-spray`、`ice-skid`）已目视检查锐利度与透明背景，JSON 均满足 `loop: false` 且匹配 `EffectAtlas.load_frames()`。
3. 扩大版 `assets/range.png`（`704×440`）已通过 `tools/terrain_baker.py` 烘焙并目视核对。
4. Python 数学验算全部 12 个检查点均命中预期：
   - `START (-17, 42)` 与 3 辆敌车出生点均为 `flat (+0.00)`
   - `GRASS` `-0.25`、`SNOW` `-0.95`、`ICE` `+0.00`、`SLOPE_TOP` `+9.50`、`RIDGE_TOP` `+7.50`、`ROUGH` `-1.67`、`CRATER` `-8.00`、`WATER` `-2.00`

### 待在窗口模式验收

- 本轮检查了音效触发与引擎混音状态，实际音频输出、音量峰值与画面仍待窗口模式复测。
- 扩大地图下死区跟随镜头在边界处是否平顺无黑边；
- `IceZone` 与 `WaterZone` 在 `GL Compatibility` 下的着色器反光、岸线裁切与坦克实时倒影切片层序；
- `tank_stack.gd` 在爬上西北丘陵（`+9.5` 高程）时炮塔/炮管及 `visual_muzzle()` 视觉对齐是否自然；
- 冰面转向漂移时的 `lateral_slip_speed` 阻尼手感（可在 `terrain_engine/terrain_catalog.gd` 直接微调 `ice.lateral_grip` 与 `ice.accel_scale`）。

---

## 5. 后续开发路线图（供下一个智能体接续）

> 当前工作区默认使用方案 B 植被和自由探索模式。方案 A 检查点为本地标签 `option-a-checkpoint`（`441c32b`）。方案 B 与本轮修复仍在工作区。最新验证结果见第 4 节。

- **P0（环境美术统一收尾）**：
  - 将目前主探索场景里剩余的**工业灰砖墙/混凝土掩体**（`terrain_engine/obstacle_builder.gd` 的 `wall_segment` / `bunker_block`）替换为契合森系风格的**苔藓石墙 / 木栅栏 / 原木路障**，雪地掩体改为冰岩/积雪石堆。
- **P1（主探索场景昼夜系统与环境氛围）**：
  - 将 `vegetation_studio.gd` 已验证的 24h `CanvasModulate` 昼夜曲线与夜晚萤火虫抽取为独立模块（如 `terrain_engine/day_night_cycle.gd`），接入 `tank_battle.tscn` 并增加快捷键切换晨/午/黄昏/夜（夜晚可给坦克/小车加柔和车灯 `PointLight2D`）。
- **P1（冰面/雪地视觉与边界精修）**：
  - 软化 `battle_yard.terrain.json` 中 `northeast_snowfield` 矩形硬边（改为有机不规则多边形或柔和过渡边缘），并排查用户截图中 `IceZone` 冰面上稀疏亮白方点（来自 `shaders/ice_surface.gdshader` 晶面高光像素，可适当柔化）。
- **P1（多地形专属音效 & 履带/脚印压痕）**：
  - 为涉水、雪地碾压、冰面滑行、草地穿行、树丛摇晃接入 CC0 音效至 `scripts/combat_feedback.gd`；
  - 沉淀可复用 `track_marks` 持久贴花层（雪地压痕、泥地车辙、湿润水渍）。
- **P2（批量新树种 & 场景解耦）**：
  - 方案 B 的新增树种和灌木由 `tools/build_ply_vegetation.py` 生成，方案 A 的配色变体由 `tools/recolor_pixel_play_tree.py` 生成。
  - 场景拆分后用 `-- --tank-battle` 复跑战斗回归，检查主场景和靶场往返。
- **P3（更新预览图）**：抓取新版森系大地图与 `640×360` 调试室截图，更新 `preview/` 和 README 的预览链接。
