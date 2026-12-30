# Switchyard · Godot 2.5D 坦克小关卡

## 坦克关卡

在 Godot 4 中导入 `project.godot` 后按 **F5**，默认进入坦克关卡。按 **空格**出击。三辆敌坦克沿不同路线巡逻。双方在开炮当帧判定命中。细长尖头弹丸沿射线短暂飞过，弹尖对齐命中点后消失并触发装甲爆焰。炮口闪过火光后冒烟。命中时爆焰和烟雾从坦克的受击装甲处冒出。敌车在开炮前锁定方向，持续横移可避开锁定的射线。

| 按键 | 操作 |
|---|---|
| **空格** | 开始战斗 |
| **WASD / 方向键** | 驾驶坦克 |
| **鼠标 / 左键** | 转动炮塔和开火 |
| **F** | 重置至出击界面 |
| **F2** | 从关卡进入静态靶场 |
| **F3** | 从靶场或配送街区返回战斗 |

玩家 **5 格血量**。敌方坦克分别有 **2、2、3 格血量**，命中扣 1 格。击毁全部敌车即通关，玩家血量归零即战败。双方都使用独立的 ply2d 车体、炮塔和炮管，击毁后在场上留下残骸并播放 PixelFX 爆炸。HUD 显示玩家血量、装填进度和剩余敌车。

开火时炮管沿轴线缩回再复位，炮塔保持既有瞄准位置。装甲命中时播放钢板碰撞和低沉爆响，击毁时增加冲击环和 PixelFX 爆炸。双方坦克按车体朝向与来弹方向区分受击面。侧击时另一侧履带作为支点，受击侧轻微掀起。履带重新触地时，从接地点扬起少量灰尘，播放一声履带落地闷响，同时镜头轻轻下沉再回正。车身随悬挂短暂回摆。正面和尾部受击只有贴地晃动，不触发这组落地反馈。碰撞体与射线判定保持原位。玩家中弹还会听到车内受击声，车边浮出 `-1`，刚掉的血格和画面边缘变红。每打一发进入 **1.55 秒自动装填**，装填时播放实录的金属摩擦声，结束时响起独立的金属闷响并亮起 `LOADED`。装填完成后再点一次左键才能开下一炮。引擎使用 Leopard 2 系列坦克的怠速与近距离驶过实录。车速越高，行驶录音中的低频轰鸣和履带机械声越明显。双方坦克掉血后都会切换到带有焦痕和掉漆的装甲切片，半血以下显示重度受损。

[弹丸飞行逐帧预览](preview/tank-shell-flight.gif) · [炮口烟雾](preview/tank-muzzle-smoke.png) · [装甲命中](preview/battle-hit.png) · [命中烟雾](preview/battle-impact-smoke.png) · [玩家受击](preview/battle-damage.png) · [侧击与正面受击对比](preview/tank-hit-directions.gif) · [实战侧击](preview/tank-hit-rock.gif) · [装填声音试听](preview/tank-reload-audio.wav) · [通关](preview/battle-victory.png) · [战败](preview/battle-defeat.png)

关卡复用靶场的驾驶、炮塔、单发装填和射线判定。敌方巡逻、锁定与开火在 `scripts/enemy_tank.gd`，对局与胜负流程在 `scripts/tank_battle.gd`。在 Godot 4.5.1 已验证躲避、双方受击、击毁、通关、战败和重开，也重新运行了静态靶场与配送街区的检查。战斗反馈脚本 `scripts/combat_feedback.gd` 负责命中特效、引擎混音和音效触发。

```bash
godot --headless --path . --editor --quit
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_contacts.gd
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_battle.gd
```

## 坦克靶场

从默认关卡按 **F2** 进入静态靶场。坦克由车体、炮塔与炮管三组 ply2d 切片组成。车体随移动转向，炮塔跟随瞄准位置，炮管独立后坐。开炮时检测射线上最先命中的靶面，每次命中扣 1 格血量。

| 按键 | 操作 |
|---|---|
| **WASD / 方向键** | 驾驶坦克 |
| **鼠标 / 左键** | 瞄准和开火 |
| **F** | 重置坦克、装填状态和靶子 |
| **F2** | 在靶场与配送场景间切换 |
| **F3** | 返回坦克关卡 |

三个靶子依次需要 **1、2、3 发**。每次开炮后自动装填，按住左键不会连发。HUD 显示装填进度、命中数和已击毁靶数。开火时炮管后坐，命中和击毁各有对应动画。开炮、命中和装填完成采用与关卡相同的音效。

[待命](preview/tank-ready.png) · [炮管后坐](preview/tank-recoil.png) · [实机命中](preview/tank-impact.png) · [装填中](preview/tank-reload.png)

- 坦克与靶子均为本 Demo 的原创像素素材，可用 `tools/draw_range_art.py` 重建。
- 炮口火光和烟雾取自 PixelFX 的火炮效果，保留在炮口处的闪光、火星和烟雾。装甲命中特效将其爆炸效果缩为短距离的火光和烟云，叠加命中火花。用 `node tools/export_tank_effects.mjs <PixelFX checkout>` 可重做精灵表和独立弹丸贴图，已用下方链接中的提交验证。[火炮效果](https://github.com/patch-gg/pixelfx/blob/5294518ce7c72e48b6100a744596e0acf57f2826/src/fx/projectiles/cannonball.js) · [命中火花](https://github.com/patch-gg/pixelfx/blob/5294518ce7c72e48b6100a744596e0acf57f2826/src/fx/impacts/hit-spark.js) · [爆炸与烟云](https://github.com/patch-gg/pixelfx/blob/5294518ce7c72e48b6100a744596e0acf57f2826/src/fx/explosions/small-explosion.js)
- 在 Godot 4.5.1 通过模拟键鼠输入检查。覆盖炮塔独立瞄准、装填禁射、按住左键防连发、单次伤害、靶子击毁、特效回收、重置和双向场景切换。

```bash
godot --headless --path . --editor --quit
godot --headless --fixed-fps 60 --path . --script res://tools/verify_tank_range.gd
```

## 配送街区

在固定等距镜头下驾驶小车，依次到达三个路标。用这个场景验证 ply2d 的连续转向、NB3 行人的前后遮挡，以及 PixelFX 烟尘的挂点。

### 运行

在 Godot 4 编辑器里导入 `project.godot` 后按 **F5** 启动。从默认关卡按 **F2** 进入静态靶场，再按一次 **F2** 进入配送街区。也可以打开 `main.tscn` 后按 **F6** 直接运行街区。本样板在 Godot **4.5.1** 的 macOS Compatibility 渲染器上验证。

| 按键 | 操作 |
|---|---|
| **WASD / 方向键** | 手动驾驶，接管自动驾驶 |
| **空格** | 开关自动驾驶，自动经过三个路标 |
| **Tab** | 显示路线、车身与人物的落地原点、车尾挂点 |
| **F** | 开关 PixelFX 烟尘和到站效果 |
| **R** | 重置车辆、路线与行人 |
| **F2** | 返回坦克靶场 |
| **F3** | 返回坦克关卡 |

先按空格观察完整路线。按 R 重开后，可以手动把车开向墙体检查碰撞。行人沿墙两侧循环行走，等约十秒可以看到两种遮挡状态。

### 街区工程结构

| 文件 | 用途 |
|---|---|
| `main.tscn` | 地面、标记、Y 排序场景和 HUD |
| `scripts/street.gd` | 组装小车、行人和墙，处理路线、驾驶与排序 |
| `addons/ply2d/SpriteStack2D.gd` | 上游 Godot 适配器，直接读取本地清单和 11 层 PNG 切片 |
| `assets/nb3/walk.png` | NB3 八方向行走精灵表，32×32 像素一格，脚底锚点为 (16,27) |
| `scripts/effect_atlas.gd` | 将 PixelFX 导出的 PNG 和 JSON 构造成 Godot 动画，读取帧区域、时长和锚点 |
| `tools/draw_art.py` | 重制本 Demo 的原创地面、墙和车辆切片，需 Python 与 Pillow |
| `tools/verify_demo.gd` | 用模拟键盘输入验证可玩流程，也支持在有显示器时抓取引擎截图 |

### 街区验证结果

- Godot 编辑器完成导入，主场景可运行。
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
