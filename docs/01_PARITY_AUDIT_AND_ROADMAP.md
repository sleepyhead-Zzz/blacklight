# Blacklight — v0.4.0 实证差距审计与精修路线图（01_PARITY_AUDIT_AND_ROADMAP）

> **审计基线**：`v0.4.0`（commit `80eb021`）全量 94 个 GDScript（~28,000 LOC）、62 份 `.tres` 资源、17 个着色器、9 个 Blender/DSP 脚本、17 套无头测试，以及 `2026-12-25` 实机 `1280x720` 全量 15 场景 `--capture-batch=all` 截屏对照 `docs/references/` 原版参考图。
>
> **阅读原则**：本文件绝不粉饰现状。任何仅靠无头单测通过、但实机手感/动画/美术未达原版标准的模块，严格定级为 `L1` 或 `L2`。后续每个切片完工验收后，必须同步回写本表。

---

## 1. 为什么 v0.4.0“什么系统都有，看着却仍像街机原型”——核心病根总览

经过代码全量排查与 15 张实机截屏交叉印证，当前版本的代差来自 **视觉渲染三大病根** 与 **玩法系统四大假闭环**：

### 视觉与质感三大病根（决定第一眼观感）
1. **资产硬天花板（占视觉差距 60%）**：`assets/dropin/` 目前为空，现役 `assets/remodeled/` 实质是无头 Python 脚本程序化拼装的低模——`build_vehicles.py` 100% 由 `129` 个倒角方块 + `77` 个圆柱拼成；`build_animations.py` 18 段动作每段仅 `3–5` 关键帧（滑翔仅 3 帧）；`hive_core_spire` 是刷褐漆的 `boulder_01` 岩石；主角皮衣是刚性 `Solidify` 壳体无布料物理。再强的光影打在低模上只会放大塑料感。
2. **渲染物理硬伤（占视觉差距 25%）**：`manhattan_slice.tscn` 缺少 `ReflectionProbe` 且 `ssr_enabled = false`，导致车漆、玻璃幕墙、皮衣与湿路面毫无环境反射；`manhattan_day_asphalt.gdshader` 将沥青线性反照率配到 `0.18–0.26 × 1.12` 再配 `1.85` 太阳光，把马路直接晒成惨白水泥板（真实旧沥青仅 `0.06–0.11`）；热成像误将冷金属瞭望塔/路障/检测门染成 100°C 亮橙块；燃烧车辆黑烟成纯黑圆球。
3. **空间稀释（占视觉差距 15%）**：试图用 16 栋重复模块楼平铺 `400m × 400m` 与三区地标，导致到处是光秃天台、大面积重复柏油与稀疏街景。必须先收缩打穿 **150m 黄金精装纽约大道 + 高精主天台 + 局部冲突焦点** 的真实密度。

### 玩法与工程四大假闭环（决定上手十分钟体验）
1. **死数据与未接入口**：`UpgradeManager` 中 **13/19 项升级修饰符全仓零读取**；`SideEventManager.start_event()` 在游戏与 UI 中**从未被调用**；`WebOfIntrigue` **11/12 名高价值目标从未刷新**；`BiomassTendrils` 因骨名失配在主角身上 `0/8` 静默死亡。
2. **手感与打击反馈断层**：5 种进攻能力共用同一套 3 轻 + 1 重模板且零蓄力技/空中连段；`HitstopController` 既不冻动画也不冻敌人（还双触发）；全仓零布娃娃物理；终结技硬编码仅 1 种；单层 `AnimationPlayer` 普遍滑步且每次刷怪/换装深拷贝 64 个动画。
3. **生态与潜行深度缺口**：全仓**零 `NavigationRegion3D` / `NavigationAgent3D`**（AI 与军车直线撞墙）；猎手不能爬墙上屋顶；嫁祸（`Patsy`）完全为 `L0`；暗中按 `V` 一键清零 5 级警戒；巢穴与军事基地在主场景被关停守军；存在车流双移动、吞噬打断永久僵直、混战 2 次后永停、载具开火误播利爪音效等实装 Bug。
4. **测试与导出盲区**：仅 `2/17` 测试套件触碰主场景 `manhattan_slice.tscn`（125 项跑酷测试仍在旧 `gym_movement.tscn`）；多处 `DirAccess.dir_exists_absolute("res://...")` 扫 `.tres` 在导出 PCK 中必然失效。

---

## 2. v0.4.0 全系统 L0–L3 实证审计矩阵

| 领域 | 子模块 | 当前定级 | 目标定级 | 源码与实机截屏实证短板 | 对应 Spec |
| :--- | :--- | :---: | :---: | :--- | :---: |
| **01 跑酷相机** | 地面移动、冲刺与闪避取消 | **L2** | L3 | 响应流畅，但无 `AnimationTree` 导致加速/转弯明显滑步 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 自动越障（Auto-Vault） | **L1** | L3 | `player.gd` 仅测 Layer 1，漏检街车/可抛物（Layer 6），无越障动作直进 `JumpState` | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 蓄力超级跳 | **L1.5** | L3 | 无空中预蓄力落地缓冲、无冲刺助跑高度加成 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 垂直爬墙、绕角与顶边翻越 | **L2** | L3 | 无 90° 外转角绕行、无屋顶下墙、允许静止粘墙、墙跳仅垂直法线、退态 1 帧硬切 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 滑翔与 2 段空冲 | **L2** | L3 | 无俯冲转抬升（Dive-to-Climb）；`frame_glide.png` 双腿向上蜷折姿势僵硬 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 舒展相机与 `F4` 防晕模式 | **L2.5** | L3 | 零 Roll、非对称弹簧臂与舒适模式扎实；需配合越肩微偏心与高光影镜头微调 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **02 能力战斗** | 8 大形态差异化招式与变形 | **L1** | L3 | 5 进攻形态同模板、零蓄力技/空中连段、Shield 仅被动、Musclemass 零外观、收回 1 帧瞬消、护甲臃肿发光、鞭拳僵直悬空 | [Spec 02](specs/02_POWERS_AND_COMBAT.md) |
| **02 能力战斗** | 近战判定、锁敌与打击顿帧 | **L1.5** | L3 | 顿帧不冻动画与敌人且双触发；全仓零布娃娃；`PowerConfig` 多字段未读 | [Spec 02](specs/02_POWERS_AND_COMBAT.md) |
| **02 能力战斗** | 抓举、人肉盾牌与投掷 | **L1.5** | L3 | 无人肉盾牌、无蓄力投掷、被抛人形无碰撞伤、每帧 `SphereShape3D.new()` 堆分配 | [Spec 02](specs/02_POWERS_AND_COMBAT.md) |
| **02 能力战斗** | 临界质量与三大终结技 | **L1** | L3 | `player.gd:227` 硬编码仅地刺 1 种；触须弹幕与极痛射线缺失；升级修饰符未读 | [Spec 02](specs/02_POWERS_AND_COMBAT.md) |
| **03 潜行警戒** | 潜行吞噬与战斗吞噬 | **L2** | L3 | 无背后潜行弧区校验与溶解 VFX；打断时调未实现的 `cancel_consume_grapple()` 致受害者永久卡死 | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 实时换装伪装与怀疑度 | **L2** | L3 | 真 3D 换模已通，但每次换装同步重载 64 动画卡顿；怀疑/脱离升级为死数据 | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 嫁祸（Patsy）机制 | **L0** | L3 | **完全未实现**，仅有未读取的安慰剂升级 `upg_stl_patsy_evasion.tres` | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 0–5 级警戒与反侦察脱离 | **L2** | L3 | 背身换装 1 帧清零 5 级警戒；失联无搜索阶段；双套 60Hz 冲突 LoS 遍历 | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 病毒检测门与打击小队 | **L1** | L3 | 打击小队盲坐标刷进大楼；基地开启守军时检测门架双重重叠 | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 热成像与感染视觉 | **L1.5** | L3 | `frame_vision_thermal.png` 误将冷瞭望塔/路障/门架染成 100°C 亮橙；缺乏穿烟/穿障深测 | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **04 开放世界** | 曼哈顿街区与渲染质感 | **L1.5** | L3 | 缺 `ReflectionProbe`/SSR、沥青反照率过曝泛白、400m 均匀稀释、天台光秃、楼群 4 模重复 | [Spec 04](specs/04_WORLD_AI_ECOSYSTEM.md) |
| **04 开放世界** | AI 寻路与多阵营战术 | **L1** | L3 | **零 NavMesh** 直线撞墙；猎手不能爬墙；步兵无掩体战术；`AiPerception` 同帧 O(N²) | [Spec 04](specs/04_WORLD_AI_ECOSYSTEM.md) |
| **04 开放世界** | 人群、车流与混战导演 | **L1** | L3 | 车流双位移 Bug；混战 2 次后永停；街道稀疏缺乏逃散人潮 | [Spec 04](specs/04_WORLD_AI_ECOSYSTEM.md) |
| **04 开放世界** | 感染巢穴、基地与三区演进 | **L1** | L3 | 主场景双地标守军均被关停；摧毁仅 Y 轴压扁；`GameState` 区域键名错配；`ambient_alert_floor` 未读 | [Spec 04](specs/04_WORLD_AI_ECOSYSTEM.md) |
| **05 载具破坏** | 坦克 / APC / 武装直升机操控 | **L2** | L3 | 基础驾驶/飞行/导弹追踪可玩，但弹药永不耗尽、直升机主副弹药写反、程序化方盒低模 | [Spec 05](specs/05_VEHICLES_AND_DESTRUCTION.md) |
| **05 载具破坏** | 载具劫持与多阶段战损 | **L1** | L3 | 零战损阶段、残骸永不释放内存泄漏、爆炸掀不动民用轿车、缺伪装登车与鞭拳劫机、硬编码 `KEY_CTRL` | [Spec 05](specs/05_VEHICLES_AND_DESTRUCTION.md) |
| **06 任务 UI** | 5 段主线与 4 类支线挑战 | **L1** | L3 | 主线为被动计数器且阵营互杀误计分、M05 无 Boss 阶段；支线 `start_event()` 全仓无人调用 | [Spec 06](specs/06_MISSIONS_PROGRESSION_UI.md) |
| **06 任务 UI** | EP 升级与 12 节点记忆网络 | **L1** | L3 | 13/19 升级未读取；11/12 记忆 HVT 不刷新且 ID 断链；导出 PCK `DirAccess` 失效并回退分叉旧表 | [Spec 06](specs/06_MISSIONS_PROGRESSION_UI.md) |
| **06 任务 UI** | HUD / 雷达 / 轮盘 / 菜单 | **L2.5** | L3 | 矢量 HUD/雷达/轮盘水准高；缺 `stretch/mode` 跨分辨率拉伸、4 菜单为原生灰按钮、含 IP 文本 | [Spec 06](specs/06_MISSIONS_PROGRESSION_UI.md) |
| **07 视听动画** | 骨骼动画与资产管线 | **L1** | L3 | 18 动作仅 3–5 关键帧、无 `AnimationTree`/分层/IK、24 NPC 深拷贝 1500 动画、低模车辆溯源失实 | [Spec 07](specs/07_AUDIO_VFX_ANIMATION.md) |
| **07 视听动画** | VFX 与 Shader 性能 | **L1.5** | L3 | 触须 0/8 失配死亡、砸地硬编码 `-2.4m` 偏移、无对象池、天空 65 层噪声/像素、黑烟纯黑圆球 | [Spec 07](specs/07_AUDIO_VFX_ANIMATION.md) |
| **07 视听动画** | 多总线音频与混音 | **L1.5** | L3 | 单 `Master` 总线无配乐、双音频系统同场重播、载具开火误播 `claw_slash`、4 事件双播 | [Spec 07](specs/07_AUDIO_VFX_ANIMATION.md) |
| **08 架构 QA** | 核心契约、存档与测试覆盖 | **L2** | L3 | `SaveManager` 非 Autoload 且缺版本校验与世界重建；仅 2/17 测试覆盖主场景；零 NavMesh/视觉回归 | [Spec 08](specs/08_ARCHITECTURE_AND_CONTRACTS.md) |

---

## 3. IP 遗留命名专项清洗清单（登记待后续切片执行）

> 本清单记录 `v0.4.0` 源码、资源与资产中必须按 [00_VISION_AND_SCOPE.md](00_VISION_AND_SCOPE.md#3-ip-脱敏命名标准ssot) 替换为 Blacklight 原创名的全部遗留项：

1. **资源文件与数据内容**：
   - `resources/entities/blackwatch_{trooper,heavy,commander}.tres` → `aegis_*`
   - `resources/missions/m02_blackwatch_infiltration.tres` 及 `m01..m05.tres`、`ev_tank_rampage.tres` 内文中的 `Blackwatch` / `Web of Intrigue`
   - `resources/upgrades/upg_*.tres` 内文中的 `Alex Mercer` / `Blackwatch`
   - `resources/web_of_intrigue/web_01..12*.tres`（含 `Gentek`、`Dana`、`Elizabeth Greene`、`McMullen`、`Bloodtox`、`Hope, Idaho`、`Penn Station`、`USS Reagan`、`Alex Mercer`、`Zeus`、`Redlight`、`Blackwatch`、`Cross`、`Randall`、`Taggart`）→ 迁移为原创 `memory_web` 档案
2. **场景与资产路径**：
   - `assets/remodeled/hero/alex_mercer.glb`、`assets/remodeled/animations/prototype_actions.glb`、`assets/remodeled/characters/blackwatch/*`、`assets/remodeled/vehicles/blackwatch_*`
   - `scenes/entities/blackwatch_*.tscn`、`scenes/vehicles/blackwatch_*.tscn`（节点展示名 `M1A2 Tank` / `Stryker APC` / `AH-64 Gunship`）
   - `scenes/manhattan_slice.tscn` 节点名与 `web_04_bw_checkpoint_capt`
3. **脚本标识符与 UI 字符串**：
   - `scripts/core/game_state.gd`（`&"alex"`, `&"harlem_red"`, `&"blackwatch_base"`）、`scripts/core/dropin_asset_loader.gd`
   - `scripts/player/components/disguise_stealth_component.gd`（`&"alex"`, `&"blackwatch*"`, `_collect_blackwatch_witnesses`）
   - `scripts/ui/alert_indicator_ui.gd`（`"BLACKWATCH LOCKDOWN"`）、`main_menu_ui.gd`（`"BLACKLIGHT // PROTOTYPE"`）、`gameplay_hud.gd`（`"BLACKWATCH BASE"`, `"WEB OF INTRIGUE"`, `&"alex"`）、`web_of_intrigue_ui.gd` & `upgrade_menu_ui.gd`（删除整个含原版人名的分叉 fallback 目录）
   - `scripts/missions/mission_manager.gd:487`（`"Alex Mercer incapacitated."`）、`scripts/ai/*`、`scripts/stealth/*`、`scripts/world/*`、以及 `tests/suites/test_08_prototype_parity_*`

---

## 4. 下一阶段精修切片路线图（P0 → P4）

严格遵循 **“先止血与拉穿第一眼 3A 视觉，再拔高核心动作/战斗手感，再补全开放世界 AI 与潜行博弈，最后收口任务成长与 IP 全量脱敏”** 的顺序，按可编译、可自动化+截屏双验收的微切片逐步推进：

### P0 — 渲染物理急救、高危 Bug 清零与 150m 黄金走廊（视觉 + 稳定性杠杆最大）
- **P0.1 渲染物理校准与着色器瘦身**（`ART_BIBLE` + `Spec 07/08`）
  - 接入区域 `ReflectionProbe` + 适度 SSR；校准 `manhattan_day_asphalt.gdshader` 线性反照率为真实旧沥青 **`0.06–0.11`** + 适度微湿反射；校准低角度侧逆光主灯与强接触阴影；瘦身 `smog_sky_atmosphere`（65 层→`<=10` 层噪声）与 `manhattan_day_facade` 条件采样。
  - 同步修好 5 个立竿见影的视觉/音频硬伤：热成像白名单剔除冷瞭望塔/路障/检测门、重写燃烧残骸上升烟火柱、`LandingShockwave` 删除 `-2.4m` 硬编码偏移与低模灰石块、修复 `BiomassTendrils` 双骨名绑定、修复载具误播 `claw_slash` 与 `ProceduralAudio` 重播。
- **P0.2 150m 黄金垂直切片精装走廊与高密度 Decal**（`ART_BIBLE` + `Spec 04`）
  - 聚焦核心 `150m` 大道 + `1` 个高精主天台 + `1` 处局部战损/冲突焦点：补齐真实高差路缘石、25+ 地面/墙面立体 Decal（裂纹/补丁/油污/排水口/焦痕/碎纸）、密集天台工业件，清理穿帮圆锥巢穴与悬浮墙囊肿。
- **P0.3 工程高危 Bug 一次性清零**（`Spec 03/04/05/06/08`）
  - 修复：车流双移动、吞噬打断永久僵直、`SkirmishDirector` 计数永不清理、打击小队刷新建筑碰撞检测、弹药门控与直升机弹药互换、残骸回收释放、每帧 `SphereShape3D.new()` 堆分配、静态 `preload()` Shader RID 泄漏、导出 PCK `DirAccess` 替换与删除 UI 分叉目录、统一 `GameState` 区域键名与 `stretch/mode="canvas_items"`。

### P1 — 3A 级英雄资产接驳、动捕与 `AnimationTree` 动画革命（`L1 → L3` 质感跃迁）
- **P1.1 6–8 个英雄级外部高精 PBR 资产接驳**（`DROPIN_GUIDE` + `ART_BIBLE`）
  - 按 [DROPIN_GUIDE.md](DROPIN_GUIDE.md) Tier-0 清单引入并验证高精写实连帽主角、2–3 栋扫描/精模纽约建筑、写实黄出租车/警车、战损军车与武装直升机（带旋翼模糊盘）、高精天台件与有机生物质武器/猎手，并实现 `DropinAssetLoader` 全局动画库单次缓存。
- **P1.2 `AnimationTree` 分层混合树与跑酷/滑翔动捕升级**（`Spec 01` + `Spec 07`）
  - 接入 `AnimationTree`（1D/2D 运动混合空间 + 上下半身遮罩）消除脚底滑步；替换 3–5 帧 Python 动作（重点重做 `Glide_Dive`、`WallRun`、`Vault_Car`、`HeavyLand_3Pt` 与连招）；补齐 `Auto-Vault` 跨 Layer 6 越车、蓄力跳空中预缓冲与冲刺加成、爬墙 90° 绕角/屋顶下墙/定向墙跳与滑翔俯冲拉升。

### P2 — 战斗手感质变与全能力差异化（`L1 → L3`）
- **P2.1 真顿帧、布娃娃与 8 大能力专属招式表**（`Spec 02`）
  - 顿帧同步冻结动画播放器与受击 AI（修复双触发）；接入受控 `PhysicalBone3D` 布娃娃；为 5 种进攻形态补齐专属蓄力重击与空中技；实装 `Shield` 主动格挡、`Musclemass` 双臂膨大视觉与武器收回平滑溶解；实现人肉盾牌与被抛人形碰撞伤害。
- **P2.2 三大终结技与 19/19 升级全量接线**（`Spec 02` + `Spec 06`）
  - 实装 `Tendril Barrage` 与 `Critical Pain`；全量接入 13 项原未读取的战斗/潜行/终结技升级修饰符并写满单测；升级 6 总线音频与动态自适应战斗配乐。

### P3 — 开放都市 AI、潜行博弈与载具劫持深度（`L1 → L3`）
- **P3.1 全域 NavMesh 寻路、猎手攀墙与三方战术混战**（`Spec 04`）
  - 为 `manhattan_slice.tscn` 烘焙 `NavigationRegion3D`，所有 AI 与地面军车接入 `NavigationAgent3D`；实装 `hunter_brawler` 垂直爬墙追击；补齐步兵掩体压制与平民群聚逃散；激活巢穴与基地三阶段破损与守军波次。
- **P3.2 潜行吞噬升级、嫁祸（Patsy）与真实警戒逃脱**（`Spec 03`）
  - 实装 `Patsy` 军官嫁祸；废除 5 级警戒一键清零并加入失联搜索 AI；统一 10Hz 视野锥检测；实装潜行背后吞噬提示与生物质溶解特效；补齐载具 4 级战损、伪装无缝登车与 Whipfist `18m` 空中钩索劫机。

### P4 — 精修主线 Boss 战、支线信标、12 HVT 记忆网络与全量 IP 脱敏（`L1 → L3` 终验收口）
- **P4.1 脚本化主线、Apex Strain 多阶段 Boss、4 支线信标与 12/12 记忆 HVT**（`Spec 06`）
  - 修复阵营互杀误计分；为 M01–M05 补齐 3D 光柱、无线电简报、遭遇战刷新与 M05 三阶段 Boss；部署 4 个世界支线信标；实装 `HvtSpawner` 刷新全部 12 名记忆目标 + 闪回特效；升级 `SaveManager` 世界重建与 4 个全屏菜单统一视觉主题。
- **P4.2 全仓 IP 脱敏清洗与主场景全量回归测试**（`00_VISION` + `Spec 08`）
  - 按第 3 节清单一次性清洗全部遗留原版名称并修正 `assets/LICENSES.md` 载具溯源；把跑酷/AI/升级/存档核心测试迁移/补充至 `manhattan_slice.tscn`，达成全系统 `L3` 与 `bash tools/verify.sh` + 15 场景截屏双全绿。
