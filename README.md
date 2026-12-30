# Switchyard · Godot 2.5D 像素探索与坦克战斗

## 快速开始

用 **Godot 4.8** 导入 `project.godot`，按 **F5** 进入 `tank_battle.tscn` 的废土自由探索模式。主场景使用 **384×216** 逻辑视口和整数倍缩放。沿着焦土路经过枯树、残墙、坡地、冰面和水域时，可以观察抓地力、悬挂、涟漪和倒影的变化。

宽体坦克和废土皮卡使用根据三视图制作的高密度 `ply2d` 水平切片。皮卡有 63 层，坦克车体、炮塔和炮管各自读取切片清单并独立转动。窗口按实际像素绘制 2D 画面，人物和地图仍按原逻辑尺寸定位。[载具三视图](art/vehicle-concepts/) · [切片资源](assets/vehicles/wasteland/)

| 按键 | 操作 |
|---|---|
| **WASD / 方向键** | 移动坦克或行人 |
| **W / S**，或 **↑ / ↓** | 皮卡前进与倒车。行驶中按相反方向先刹车 |
| **A / D**，或 **← / →** | 皮卡向左或向右转弯 |
| **1 / 2 / 3** | 切换坦克 / 配送小车 / NB3 行人 |
| **Q** | 循环切换 |
| **Shift** | 行人冲刺 |
| **鼠标 / 左键** | 操控坦克时瞄准和开火 |
| **F** | 重置探索场景 |
| **F2** | 进入静态靶场 |
| **F4** | 进入植被调试室 |

废土里的枯树和焦树使用 Pixor 的 CC0 枯树模型改制为 `ply2d` 切片。植被调试室以 **640×360** 运行，打开后可并排查看两款枯树，调整风力、风向和昼夜光照。按 **F4** 或 **Esc** 返回主场景。[枯树素材](https://pixor.art/library/nature/dead-tree/) · [开发日志](DEVLOG.md)

## 坦克关卡

在项目目录执行下列命令进入三敌车战斗，按 **空格**出击。

```bash
godot --path . -- --tank-battle
```

三辆敌坦克沿不同路线巡逻。双方在开炮当帧判定命中。细长尖头弹丸沿射线短暂飞过，弹尖对齐命中点后消失并触发装甲爆焰。炮口闪过火光后冒烟。命中时爆焰和烟雾从坦克的受击装甲处冒出。敌车在开炮前锁定方向，持续横移可避开锁定的射线。

| 按键 | 操作 |
|---|---|
| **空格** | 开始战斗 |
| **WASD / 方向键** | 驾驶坦克 |
| **鼠标 / 左键** | 转动炮塔和开火 |
| **F** | 重置至出击界面 |
| **F2** | 从关卡进入静态靶场 |
| **F3** | 从靶场或配送街区返回主场景，沿用本次启动模式 |

玩家 **5 格血量**。敌方坦克分别有 **2、2、3 格血量**，命中扣 1 格。击毁全部敌车即通关，玩家血量归零即战败。双方都使用独立的 ply2d 车体、炮塔和炮管，击毁后在场上留下残骸并播放 PixelFX 爆炸。HUD 显示玩家血量、装填进度和剩余敌车。

开火时炮管沿轴线缩回再复位，炮塔保持既有瞄准位置。装甲命中时播放钢板碰撞和低沉爆响，击毁时增加冲击环和 PixelFX 爆炸。双方坦克按车体朝向与来弹方向区分受击面。侧击时另一侧履带作为支点，受击侧轻微掀起。履带重新触地时，从接地点扬起少量灰尘，播放一声履带落地闷响，同时镜头轻轻下沉再回正。车身随悬挂短暂回摆。正面和尾部受击只有贴地晃动，不触发这组落地反馈。碰撞体与射线判定保持原位。玩家中弹还会听到车内受击声，车边浮出 `-1`，刚掉的血格和画面边缘变红。每打一发进入 **1.55 秒自动装填**，装填时播放实录的金属摩擦声，结束时响起独立的金属闷响并亮起 `LOADED`。装填完成后再点一次左键才能开下一炮。引擎使用 Leopard 2 系列坦克的怠速与近距离驶过实录。车速越高，行驶录音中的低频轰鸣和履带机械声越明显。双方坦克掉血后都会切换到带有焦痕和掉漆的装甲切片，半血以下显示重度受损。

[弹丸飞行逐帧预览](preview/tank-shell-flight.gif) · [炮口烟雾](preview/tank-muzzle-smoke.png) · [装甲命中](preview/battle-hit.png) · [命中烟雾](preview/battle-impact-smoke.png) · [玩家受击](preview/battle-damage.png) · [侧击与正面受击对比](preview/tank-hit-directions.gif) · [实战侧击](preview/tank-hit-rock.gif) · [装填声音试听](preview/tank-reload-audio.wav) · [通关](preview/battle-victory.png) · [战败](preview/battle-defeat.png)

关卡复用靶场的驾驶、炮塔、单发装填和射线判定。敌方巡逻、锁定与开火在 `scripts/enemy_tank.gd`，对局与胜负流程在 `scripts/tank_battle.gd`。`scripts/combat_feedback.gd` 负责命中特效、引擎混音和音效触发。

### 自动验证

Godot 4.8 Steam 无界面检查已通过主场景和植被调试室的启动与退出，以及坦克战斗、方向受击、地形和静态靶场回归。战斗覆盖巡逻、躲避、受击、自动装填、战败、胜利、重开和场景切换。无界面测试验证音效触发，实际输出混音与画面仍需在窗口模式下验收。[验证记录](DEVLOG.md#4-验证状态与复现命令)

```bash
godot --headless --path . --editor --quit
godot --headless --path . --quit-after 60
godot --headless --path . res://vegetation_studio.tscn --quit-after 60
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_battle.gd -- --tank-battle
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_contacts.gd
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_terrain.gd
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_range.gd
```

## 坦克靶场

从主场景按 **F2** 进入静态靶场。坦克由车体、炮塔与炮管三组 ply2d 切片组成。车体随移动转向，炮塔跟随瞄准位置，炮管独立后坐。开炮时检测射线上最先命中的靶面，每次命中扣 1 格血量。

| 按键 | 操作 |
|---|---|
| **WASD / 方向键** | 驾驶坦克 |
| **鼠标 / 左键** | 瞄准和开火 |
| **F** | 重置坦克、装填状态和靶子 |
| **F2** | 在靶场与配送场景间切换 |
| **F3** | 返回主场景 |

三个靶子依次需要 **1、2、3 发**。每次开炮后自动装填，按住左键不会连发。HUD 显示装填进度、命中数和已击毁靶数。开火时炮管后坐，命中和击毁各有对应动画。开炮、命中和装填完成采用与关卡相同的音效。

[待命](preview/tank-ready.png) · [炮管后坐](preview/tank-recoil.png) · [实机命中](preview/tank-impact.png) · [装填中](preview/tank-reload.png)

- 运行 `python3 tools/build_ply_vehicles.py` 可从项目中的三视图重建坦克和皮卡切片，需要 Pillow、NumPy 和 SciPy。靶子可用 `tools/draw_range_art.py` 重建。
- 炮口火光和烟雾取自 PixelFX 的火炮效果，保留在炮口处的闪光、火星和烟雾。装甲命中特效将其爆炸效果缩为短距离的火光和烟云，叠加命中火花。用 `node tools/export_tank_effects.mjs <PixelFX checkout>` 可重做精灵表和独立弹丸贴图，已用下方链接中的提交验证。[火炮效果](https://github.com/patch-gg/pixelfx/blob/5294518ce7c72e48b6100a744596e0acf57f2826/src/fx/projectiles/cannonball.js) · [命中火花](https://github.com/patch-gg/pixelfx/blob/5294518ce7c72e48b6100a744596e0acf57f2826/src/fx/impacts/hit-spark.js) · [爆炸与烟云](https://github.com/patch-gg/pixelfx/blob/5294518ce7c72e48b6100a744596e0acf57f2826/src/fx/explosions/small-explosion.js)
- Godot 4.8 的模拟键鼠检查覆盖炮塔独立瞄准、装填禁射、按住左键防连发、单次伤害、靶子击毁、特效回收、重置和双向场景切换。

## 配送街区

在固定等距镜头下驾驶小车，依次到达三个路标。用这个场景验证 ply2d 的连续转向、NB3 行人的前后遮挡，以及 PixelFX 烟尘的挂点。

### 运行

从主场景按 **F2** 进入静态靶场，再按一次 **F2** 进入配送街区。也可以在 Godot 编辑器中打开 `main.tscn`，按 **F6** 直接运行街区。下方街区专项检查的历史记录来自 Godot **4.5.1**（macOS，Compatibility）。

| 按键 | 操作 |
|---|---|
| **W / S**，或 **↑ / ↓** | 前进与倒车。行驶中按相反方向先刹车 |
| **A / D**，或 **← / →** | 左转与右转。手动输入会接管自动驾驶 |
| **空格** | 开关自动驾驶，自动经过三个路标 |
| **Tab** | 显示路线、车身与人物的落地原点、车尾挂点 |
| **F** | 开关 PixelFX 烟尘和到站效果 |
| **R** | 重置车辆、路线与行人 |
| **F2** | 返回坦克靶场 |
| **F3** | 返回主场景 |

先按空格观察完整路线。按 R 重开后，可以手动把车开向墙体检查碰撞。行人沿墙两侧循环行走，等约十秒可以看到两种遮挡状态。

皮卡的前轮使用独立的 ply2d 切片。停车时按 A/D 可以看到前轮偏转，车身保持原位。经过弯道时，内侧前轮的转角更大，四个车轮按各自的行程绕轮轴滚动。坦克的两条履带分别计算行程，倒影同步显示载具动画。

### 街区工程结构

| 文件 | 用途 |
|---|---|
| `main.tscn` | 地面、标记、Y 排序场景和 HUD |
| `scripts/street.gd` | 组装小车、行人和墙，处理路线、驾驶与排序 |
| `addons/ply2d/SpriteStack2D.gd` | 上游 Godot 适配器，读取 `ply2d-stack/1` 清单和 PNG 水平切片 |
| `assets/nb3/walk.png` | NB3 八方向行走精灵表，32×32 像素一格，脚底锚点为 (16,27) |
| `scripts/effect_atlas.gd` | 将 PixelFX 导出的 PNG 和 JSON 构造成 Godot 动画，读取帧区域、时长和锚点 |
| `tools/draw_art.py` | 重制原创配送街区地面、墙和早期汽车切片，需 Python 与 Pillow |
| `tools/build_ply_vehicles.py` | 从已确认的三视图重建当前皮卡、宽体坦克和损伤切片 |
| `tools/verify_demo.gd` | 用模拟键盘输入验证可玩流程，也支持在有显示器时抓取引擎截图 |

### 街区验证结果

- Godot 编辑器完成导入，`main.tscn` 可运行。
- 自动检查通过方向键映射中的 **D** 键转向、墙体碰撞、车尾挂点、重置、三站自动驾驶、行人绕墙和特效播放与回收。
- 经查看 Godot 实际渲染帧，行人在[墙后](preview/behind.png)被墙体遮挡，在[墙前](preview/ahead.png)完整显示。墙被拆成四段，分别按各段的落地位置参与排序。
- 碰撞体以矩形近似车辆底盘，行人只展示动画与排序。该样板验证单车和少量精灵的组合，批量绘制与复杂遮挡留待扩展场景验证。

有 Godot CLI 时，可重复运行下列命令。首次运行先执行编辑器导入。

```bash
godot --headless --path . --editor --quit
godot --headless --fixed-fps 60 --path . --script res://tools/verify_demo.gd
```

## 素材来源

- ply2d 的原版 Godot 适配器和 MIT 许可保存在 `addons/ply2d/`。[适配器源码](https://github.com/danielwh2/ply2d/blob/main/adapters/godot/SpriteStack2D.gd)
- NB3 行人来自 CC0 的 `mannequins/chibi_32/iso8/walk.png`，许可文本保存在 `assets/nb3/`。使用公开样例，运行时无需出图服务。[精灵表](https://github.com/cayden970207/nb3-pixel-craft/blob/4735224b41d8a8e888bca3c7c32e063b5e872add/mannequins/chibi_32/iso8/walk.png) · [导入说明](https://github.com/cayden970207/nb3-pixel-craft/blob/main/references/engine-import-guide.md)
- PixelFX `spawn/poof` 用上游导出器生成透明精灵表与 JSON，调整了配色，以 16 FPS 采样。保留 Patch 和 Hugo Duprez 的 MIT 许可文本。运行时只需要导出文件。[效果源码](https://github.com/patch-gg/pixelfx/blob/5294518ce7c72e48b6100a744596e0acf57f2826/src/fx/spawn/poof.js)

- 开炮使用 qubodup 从实录整理的 CC0 素材。[坦克开炮](https://freesound.org/people/qubodup/sounds/168707/)
- 坦克引擎和行驶声来自 JoniHeinonen 于 2011 年在芬兰坦佩雷录制的 Leopard 坦克。从公开试听中截取怠速 18.0–24.7 秒，近距离驶过 9.6–14.3 秒。工程版本经过截取、均衡、归一化和循环交叉淡化，以单声道 WAV 保存在 `assets/audio/`。[Leopard 2A4 怠速原录音](https://freesound.org/people/JoniHeinonen/sounds/161897/) · [Leopard 坦克驶过原录音](https://freesound.org/people/JoniHeinonen/sounds/161885/) · [CC BY 3.0 许可](https://creativecommons.org/licenses/by/3.0/)
- 钢板撞击使用 loganzsound 的 CC0 实录，车内受击和爆响混合了 Sound 生成的拟音层。[钢板撞击](https://freesound.org/people/loganzsound/sounds/784154/)
- 装填声剪自美国陆军 Abrams 车内公版录像。从 3.794–4.035 秒及 4.184–5.175 秒取装填中的机械声，从 5.395–5.632 秒取最后一声金属撞击。两段对齐到关卡的装填开始与完成，保留录音质感并做了单声道归一化。[装填声音来源](https://commons.wikimedia.org/wiki/File:M1A2_Abrams_Loader_3_seconds.webm)

- 履带落地扬尘取自 PixelFX 的 Heavy Landing 并缩小为贴地尘雾，落地闷响为 Sound 生成的短拟音。两者由履带触地事件同时触发。[PixelFX 落地特效](https://github.com/patch-gg/pixelfx/blob/5294518ce7c72e48b6100a744596e0acf57f2826/src/fx/impacts/heavy-landing.js)
