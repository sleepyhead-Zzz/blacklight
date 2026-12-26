# Blacklight — Wave 1–6 全系统实证审计与美术资产路线图（01_PARITY_AUDIT_AND_ROADMAP）

> **审计基线**：基于 `v0.4.0`（`80eb021`）之后的 **Wave 1–6** 连续精修收口（Wave 1–5 实证主干 `f8be067`..`82ff4ba` + Wave 6 全仓 IP 脱敏与文档同步），覆盖 **113 个 GDScript**、**17 套主场景自动化测试套件（Wave 5 验收 `435 passed / 0 failed`，Wave 6 新增静态 IP 零泄露门禁）**、**6 总线音频布局**，以及每波次 `1280x720` Metal Forward+ 全量 15 场景 `--capture-batch=all` 实机截屏对照 `docs/references/` 原版参考图与 `docs/ART_BIBLE.md` 黑名单审计。
>
> **阅读原则**：本文件绝不粉饰现状。代码、玩法、AI、渲染物理校准、音频与 UI 均按实机与测试证据诚实定级；凡仍受限于程序化兜底低模或街景置景密度的模块，明确维持 `L2` / `L2.5` 并指向下一阶段纯美术切片（**P1.1** 与 **P0.2**），严禁拿逻辑达标冒充 AAA 视觉 L3。

---

## 1. Wave 1–6 根治总览与剩余纯美术缺口

### 已于 Wave 1–6 系统性清零的工程、玩法与渲染物理短板
1. **渲染物理硬伤已校准（Wave 1）**：`manhattan_slice.tscn` 接入区域 `AvenueReflectionProbe` + SSR，校准旧沥青线性反照率至真实 `0.06–0.11` 与微湿反射；瘦身天空（`<=10` 层噪声）与立面 Shader；热成像严格执行白名单剔除冷瞭望塔/路障/检测门；重写燃烧残骸为橙火+半透灰烟柱；修复重落地 `-2.4m` 偏移与灰石块穿帮；修复主角 `BiomassTendrils` 骨骼绑定。
2. **四大玩法与工程假闭环全部打通（Wave 1–5）**：
   - **动作与战斗**：退役旧 `gym_movement.tscn` 并落地静态 15 态节点 FSM、`AnimationTree` 分层混合树与舒展俯冲滑翔姿态；补齐 Auto-Vault 跨 Layer 6 越车、90° 爬墙绕角、俯冲拉升滑翔、8 大能力专属连段/蓄力技/空中技、Shield 90% 正面主动格挡、单触发本地真顿帧、7 骨 `PhysicalBoneSimulator3D` 布娃娃、人肉盾牌、蓄力/碰撞投掷与全部 **3 种终结技**。
   - **潜行、AI 与生态**：烘焙全域曼哈顿 `NavigationRegion3D` + `NavigationAgent3D`、实装可垂直爬墙猎手与步兵战术；实装 `[T]` 军官嫁祸（`Patsy`）、失联搜索阶段与统一 10Hz 视野锥；根治车流双所有权位移、混战 2 次永停、吞噬打断僵直与检测门双重重叠；激活巢穴与基地 3 阶段破损与守军波次。
   - **载具、任务、UI 与工程契约**：补齐载具弹药门控、对象池化弹药、4 阶段战损自动回收、伪装登车、`18m` 鞭拳空中劫机与全翼展 `RotorBlurDisc`；实装 5 段脚本化主线与 M05 三阶段 `Apex Strain` Boss 战、4 座世界 `SideEventBeacon`、12/12 `HvtSpawner` 记忆目标与 18/18 `.tres` 升级（23 项修饰符）全量接线；启用 `SaveSystem` Autoload、`canvas_items` 跨分辨率自适应、4 大菜单统一战术主题、6 总线音频与导出安全单源目录。
3. **全仓 IP 脱敏闭环（Wave 6）**：将全部角色、阵营、载具、任务、12 节点记忆网络档案、场景节点、UI 文案与测试套件一次性迁移至 [00_VISION_AND_SCOPE.md](00_VISION_AND_SCOPE.md#3-ip-脱敏命名标准ssot) 原创词表，修正 `assets/LICENSES.md` 载具溯源，并接入自动化静态 IP 零泄露回归测试。

### 剩余纯美术缺口（通往完整 AAA 视觉 L3 的最后一步）
代码与玩法机制已全面达成垂直切片契约，后续仅剩**两项纯美术/资产工作**：
1. **Tier-0 外部高精度 3D/PBR 与动捕资产接驳（P1.1）**：`assets/dropin/` 热替换通道与全局动画库单次缓存已于 Wave 1 就绪，但当前运行时内置模型仍为可复现无头 Blender CC0 兜底几何（例如程序化方块拼装载具、刚性外壳连帽衫与短帧基础动作）。按 [DROPIN_GUIDE.md](DROPIN_GUIDE.md) 补齐 Tier-0 英雄资产（高精度写实连帽主角、2–3 栋扫描/精模纽约建筑、写实街车/军车/武装直升机、高精度天台工业件、有机生物质武器/猎手及长帧动捕）即可完成最终视觉跃迁。
2. **150m 黄金精装走廊手工置景与高密度 Decal（P0.2）**：需在核心 150m 主大道 + 1 处高精主天台 + 局部冲突焦点手工加密真实高差路缘石、25+ 地面/墙面立体 Decal（裂纹/补丁/油污/排水口/焦痕/碎纸）与天台设备簇，并清理残留程序化占位巢穴圆锥与悬浮墙囊肿。

---

## 2. Wave 1–6 全系统 L0–L3 实证审计矩阵

| 领域 | 子模块 | 当前定级 | 目标定级 | Wave 1–6 实证交付与剩余美术缺口 | 对应 Spec |
| :--- | :--- | :---: | :---: | :--- | :---: |
| **01 跑酷相机** | 地面移动、冲刺与闪避取消 | **L2.5** | L3 | Wave 2 落地 `AnimationTree` 分层混合树与上下半身遮罩消除硬滑步；待 P1.1 外部长帧动捕精修起止过渡 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 自动越障（Auto-Vault） | **L3** | L3 | Wave 2 覆盖 Layer 1 + Layer 6 街车/可抛物、补齐专属越障状态流转与静态 15 态 FSM 编排 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 蓄力超级跳 | **L3** | L3 | Wave 2 实装空中预蓄力落地缓冲、冲刺助跑高度加成与升级修饰符全量生效 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 垂直爬墙、绕角与顶边翻越 | **L3** | L3 | Wave 2 实装 90° 外转角绕行、屋顶下墙、定向墙跳、失速脱离与平滑退态；`w2_frame_wall_sprint.png` 实机通过 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 滑翔与 2 段空冲 | **L2.5** | L3 | Wave 2 实装 Dive-to-Climb 俯冲拉升、3 段空冲升级接线与修长滑翔姿态（`w2_frame_glide.png` 通过）；待 P1.1 动捕与衣摆物理精修 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **01 跑酷相机** | 舒展相机与 `F4` 防晕模式 | **L3** | L3 | 零 Roll、非对称弹簧臂、`F4` 舒适模式稳定，且 Wave 3 本地顿帧期间相机保持流畅不卡顿 | [Spec 01](specs/01_MOVEMENT_AND_CAMERA.md) |
| **02 能力战斗** | 8 大形态差异化招式与变形 | **L2.5** | L3 | Wave 2/3 实装 8 形态专属连段/蓄力重击/空中技、`[Alt]` Shield 90% 正面格挡、Musclemass 膨大视觉与武器平滑溶解收回；待 P1.1 外部高精度生物质武器模型 | [Spec 02](specs/02_POWERS_AND_COMBAT.md) |
| **02 能力战斗** | 近战判定、锁敌与打击顿帧 | **L3** | L3 | Wave 2/3 实装单触发本地真顿帧（同步冻结 `PlayerVisualController` 与 `AiActor`）、轻量 7 骨 `PhysicalBoneSimulator3D` 布娃娃与 `PowerConfig` 全字段消费 | [Spec 02](specs/02_POWERS_AND_COMBAT.md) |
| **02 能力战斗** | 抓举、人肉盾牌与投掷 | **L3** | L3 | Wave 3 实装人肉盾牌正面伤害转移、蓄力投掷、被抛人形碰撞扫掠伤害与零堆分配 `ThrowableObject` | [Spec 02](specs/02_POWERS_AND_COMBAT.md) |
| **02 能力战斗** | 临界质量与三大终结技 | **L3** | L3 | Wave 3 完整实装 `Groundspike Graveyard`、`Tendril Barrage`、`Critical Pain`、`[X]` 切换、对象池 VFX 与升级修饰符接线 | [Spec 02](specs/02_POWERS_AND_COMBAT.md) |
| **03 潜行警戒** | 潜行吞噬与战斗吞噬 | **L3** | L3 | Wave 4 实装背后潜行弧区校验、生物质溶解 VFX、`cancel_consume_grapple()` 根治打断僵直与潜行吞噬升级全量接线 | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 实时换装伪装与怀疑度 | **L3** | L3 | Wave 1/4 实装全局动画库单次缓存消除换装卡顿、动作破绽怀疑累积与逃脱升级接线 | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 嫁祸（Patsy）机制 | **L3** | L3 | Wave 4 实装 `[T]` 军官嫁祸、`is_patsy_framed` 状态、阵营转火逻辑与逃脱升级修饰符 | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 0–5 级警戒与反侦察脱离 | **L3** | L3 | Wave 4 废除背身一键清零 5 级警戒、实装失联搜索阶段与统一 10Hz 视野锥检测 | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 病毒检测门与打击小队 | **L3** | L3 | Wave 4 实装打击小队建筑碰撞安全刷点、单门架去重、红色扫描光幕与贴合横梁的 `AlarmBeacon`（`w4_frame_military_base.png` 通过） | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **03 潜行警戒** | 热成像与感染视觉 | **L3** | L3 | Wave 1/4 校准热成像白名单严格排除冷瞭望塔/路障/检测门，仅高亮活体与热载具（`w1/w4_frame_vision_thermal.png` 通过） | [Spec 03](specs/03_STEALTH_CONSUME_ALERT.md) |
| **04 开放世界** | 曼哈顿街区与渲染质感 | **L2** | L3 | Wave 1 接入 `AvenueReflectionProbe` + SSR、旧沥青 `0.06–0.11` 物理校准与 Shader 瘦身；**视觉 L3 尚待 P0.2（150m 精装 Decal/天台密集置景）与 P1.1（扫描级纽约建筑资产）** | [Spec 04](specs/04_WORLD_AI_ECOSYSTEM.md) |
| **04 开放世界** | AI 寻路与多阵营战术 | **L3** | L3 | Wave 4 全域烘焙曼哈顿 `NavigationRegion3D` + `NavigationAgent3D`、实装可垂直爬墙猎手追击与特遣部战术压制 | [Spec 04](specs/04_WORLD_AI_ECOSYSTEM.md) |
| **04 开放世界** | 人群、车流与混战导演 | **L2.5** | L3 | Wave 4 根治车流双所有权位移与混战永停、补齐安全刷点与裁剪；待 P0.2 街景密度与 P1.1 写实街车/平民资产补强观感 | [Spec 04](specs/04_WORLD_AI_ECOSYSTEM.md) |
| **04 开放世界** | 感染巢穴、基地与三区演进 | **L2.5** | L3 | Wave 1/4 统一 `GameState` 区域键、接线 `ambient_alert_floor`、实装 3 阶段地标破损与守军波次；待 P0.2/P1.1 替换程序化占位巢穴模型 | [Spec 04](specs/04_WORLD_AI_ECOSYSTEM.md) |
| **05 载具破坏** | 坦克 / APC / 武装直升机操控 | **L2.5** | L3 | Wave 5 实装弹药门控、对象池弹药、主副弹药修正、`[Ctrl]` 正式下降键与全翼展 `RotorBlurDisc`（`w5_frame_vehicle_heli.png` 通过）；**尚待 P1.1 外部高精度 PBR 军用载具替换内置程序化方盒模型** | [Spec 05](specs/05_VEHICLES_AND_DESTRUCTION.md) |
| **05 载具破坏** | 载具劫持与多阶段战损 | **L3** | L3 | Wave 5 实装 4 阶段战损与残骸自动清理、爆炸冲击掀飞民车、伪装无缝登车与 Whipfist `18m` 空中钩索劫机 | [Spec 05](specs/05_VEHICLES_AND_DESTRUCTION.md) |
| **06 任务 UI** | 5 段主线与 4 类支线挑战 | **L3** | L3 | Wave 5 实装脚本化遭遇战与无线电简报、玩家击杀精准归因、M05 三阶段 `Apex Strain` Boss 战与 4 座世界 `SideEventBeacon` 触发 | [Spec 06](specs/06_MISSIONS_PROGRESSION_UI.md) |
| **06 任务 UI** | EP 升级与 12 节点记忆网络 | **L3** | L3 | Wave 1/3/5/6 实现 18 份 `.tres` 升级（23 项修饰符）全量运行时消费、12/12 `HvtSpawner` 目标刷新、单源导出安全目录、记忆闪回脉冲与 `Memory Web` 原创档案 | [Spec 06](specs/06_MISSIONS_PROGRESSION_UI.md) |
| **06 任务 UI** | HUD / 雷达 / 轮盘 / 菜单 | **L3** | L3 | Wave 1/5/6 启用 `canvas_items` 自适应、440px 防重叠 `[RADIO]` 任务条换行、4 菜单统一战术主题、情境提示与全量 IP 脱敏文案（`w5_frame_hud_wheel.png` 通过） | [Spec 06](specs/06_MISSIONS_PROGRESSION_UI.md) |
| **07 视听动画** | 骨骼动画与资产管线 | **L2** | L3 | Wave 1/2 落地 `AnimationTree` 分层混合树、全局动画库单次缓存、滑翔姿态修正与 `assets/dropin/` 热替换通道；**视觉 L3 尚待 P1.1 引入 `DROPIN_GUIDE.md` Tier-0 外部高精度 PBR 模型与长帧动捕** | [Spec 07](specs/07_AUDIO_VFX_ANIMATION.md) |
| **07 视听动画** | VFX 与 Shader 性能 | **L2.5** | L3 | Wave 1/3 瘦身天空/立面 Shader、修复触须绑定、居中扁平砸地碎块、燃烧橙火+半透灰烟柱与终结技对象池，零黑名单命中；待 P0.2 立体 Decal 丰富地表层次 | [Spec 07](specs/07_AUDIO_VFX_ANIMATION.md) |
| **07 视听动画** | 多总线音频与混音 | **L3** | L3 | Wave 1 实装 6 总线（`Master` / `SFX_Player` / `SFX_World` / `Ambience` / `Music` / `UI_Radio`）布局、动态自适应配乐，根治双系统重播与载具误播 `claw_slash` | [Spec 07](specs/07_AUDIO_VFX_ANIMATION.md) |
| **08 架构 QA** | 核心契约、存档与测试覆盖 | **L3** | L3 | Wave 1–6 完成 `SaveSystem` Autoload（版本校验+世界重建）、退役 `gym_movement.tscn` 全量测试迁至主场景（17 套件 / 435+ 用例全绿 / 0 RID 泄漏）及静态 IP 零泄露自动审计 | [Spec 08](specs/08_ARCHITECTURE_AND_CONTRACTS.md) |

---

## 3. IP 遗留命名专项清洗清单 `[已完成 — Wave 6]`

> 按 [00_VISION_AND_SCOPE.md](00_VISION_AND_SCOPE.md#3-ip-脱敏命名标准ssot) 原创命名表，Wave 6（`w6-ip-cleanup` + `w6-docs-sync`）已完成全仓一次性 IP 脱敏迁移与自动化门禁固化（历史版本日志 `CHANGELOG.md` 与只读参考目录 `_references/` 保持隔离不动）：

1. **资源文件与数据内容 — `[已完成 — Wave 6]`**：
   - `resources/entities/blackwatch_{trooper,heavy,commander}.tres` → 已迁移为 `resources/entities/aegis_{trooper,heavy,commander}.tres`（阵营 `&"aegis"`、伪装 `&"aegis_*"`）。
   - `resources/missions/m02_blackwatch_infiltration.tres` → 已迁移为 `m02_aegis_infiltration.tres`，全量任务、支线与升级 `.tres` 文案统一替换为 `Subject Zero`、`Aegis Division`、`Memory Web`。
   - `resources/web_of_intrigue/web_01..12*.tres` → 已重构为 `resources/memory_web/mem_01..12*.tres` 原创黑光世界观档案（**Subject Zero / Kael Vance**、**Aegis Division**、**Helix BioCorp**、**Subject Alpha**、**Apex Strain**、**Elena Vance**、**Dr. Aris Voss**、**Gen. Marcus Hale**、**Capt. Cole**、**Aerosol-X**、**Ashvale Incident 1974**、**Midtown Terminal**），且全仓三区 ID 统一。
2. **场景、资产路径与工具链 — `[已完成 — Wave 6]`**：
   - 资产与生成脚本统一迁移至 `assets/remodeled/hero/subject_zero.glb`、`assets/remodeled/animations/zero_actions.glb`、`assets/remodeled/characters/aegis/aegis_*.glb` 与 `assets/remodeled/vehicles/aegis_*.glb`，同步更新 `tools/remodel_assets/*.py`。
   - 场景迁移至 `scenes/entities/aegis_*.tscn`、`scenes/vehicles/aegis_*.tscn`（展示名统一为 `Aegis MBT` / `Aegis IFV` / `Aegis Gunship`），同步清洗 `scenes/manhattan_slice.tscn` 节点命名。
   - 同步更新 `assets/LICENSES.md` 资产路径并如实标注 `build_vehicles.py` 为项目自制程序化 CC0 几何。
3. **脚本标识符、UI 文案与自动化门禁 — `[已完成 — Wave 6]`**：
   - 全脚本与 UI 统一迁移至 `&"zero"`、`&"aegis"`、`AEGIS LOCKDOWN`、`AEGIS BASE`、`BLACKLIGHT`、`MEMORY WEB`、`Subject Zero incapacitated.`，测试套件更名为 `tests/suites/test_08_blacklight_parity_*.gd`。
   - 在 `tests/suites/test_01b_foundation_contracts.gd` 落地 **IP 零泄露静态审计测试**，自动扫描 `scripts/`、`scenes/`、`resources/` 与 UI 字符串，强制断言禁用遗留 IP 专有名词命中数为 `0`。

---

## 4. 精修切片路线图与执行进度（P0 → P4）

严格遵循 **“先止血与拉穿渲染物理校准，再拔高核心动作/战斗手感，再补全开放世界 AI 与潜行博弈，最后收口任务成长与 IP 全量脱敏，再进入纯美术外包/资产精装阶段”** 的推进顺序：

### P0 — 渲染物理急救、高危 Bug 清零与 150m 黄金走廊
- **P0.1 渲染物理校准与着色器瘦身** `[已完成 — Wave 1]`（`f8be067`, `dd25769`, `303ab0a`）
  - 实装 `AvenueReflectionProbe` + SSR、旧沥青线性反照率 `0.06–0.11` 与微湿反射；瘦身天空与立面着色器；热成像白名单剔除冷建筑/路障/门架；重写燃烧残骸橙火+半透灰烟柱；修复砸地 `-2.4m` 偏移与灰石块、`BiomassTendrils` 骨骼绑定、载具误播 `claw_slash` 与双音频重播；全量经 Wave 1 实机截屏审计通过。
- **P0.2 150m 黄金垂直切片精装走廊与高密度 Decal** `[待排期 — 下一阶段纯美术置景]`（`ART_BIBLE` + `Spec 04`）
  - 聚焦核心 `150m` 大道 + `1` 个高精主天台 + `1` 处局部战损/冲突焦点：手工补齐真实高差路缘石、25+ 地面/墙面立体 Decal（裂纹/补丁/油污/排水口/焦痕/碎纸）、密集天台工业件，清理残留程序化占位圆锥巢穴与悬浮墙囊肿。
- **P0.3 工程高危 Bug 一次性清零** `[已完成 — Wave 1 / 3 / 4 / 5]`（`f8be067`, `303ab0a`, `82ba2c8`, `2e04874`, `61258c8`, `2106a71`）
  - 全部修复：车流双所有权位移、吞噬打断永久僵直、`SkirmishDirector` 计数裁剪、打击小队建筑防穿模安全刷点、弹药门控与直升机主副弹药修正、残骸自动回收释放、零堆分配 `ThrowableObject`、零 RID 泄漏、导出安全单源目录与删除 UI 分叉目录、统一 `GameState` 区域键名与 `stretch/mode="canvas_items"`。

### P1 — 3A 级英雄资产接驳、动捕与 `AnimationTree` 动画革命
- **P1.1 6–8 个英雄级外部高精 PBR 资产与长帧动捕接驳** `[待排期 — 下一阶段纯美术资产替换]`（`DROPIN_GUIDE` + `ART_BIBLE`）
  - 按 [DROPIN_GUIDE.md](DROPIN_GUIDE.md) Tier-0 清单引入外部高精度写实连帽主角、2–3 栋扫描/精模纽约建筑、写实黄出租车/警车、战损军车与武装直升机、高精天台件、有机生物质武器/猎手及长帧动捕。（注：底层 `DropinAssetLoader` 热替换通道与全局动画库单次缓存已于 Wave 1 `303ab0a` 提前就绪。）
- **P1.2 `AnimationTree` 分层混合树与跑酷/滑翔运动学升级** `[已完成 — Wave 2]`（`880b050`, `53308f7`）
  - 落地 `AnimationTree` 运动混合空间与上下半身遮罩、修长俯冲滑翔姿态（`w2_frame_glide.png` 通过）、静态 15 态玩家 FSM、`Auto-Vault` 跨 Layer 6 越车、蓄力跳空中预缓冲与冲刺加成、爬墙 90° 外转角绕行/屋顶下墙/定向墙跳与滑翔 Dive-to-Climb 拉升。

### P2 — 战斗手感质变与全能力差异化
- **P2.1 真顿帧、布娃娃与 8 大能力专属招式表** `[已完成 — Wave 2 / 3]`（`ca6c1ce`, `a58d3af`, `82ba2c8`, `8ffa63b`）
  - 实装单触发本地真顿帧（冻结 `PlayerVisualController` 与 `AiActor` 且相机零卡顿）、轻量 7 骨 `PhysicalBoneSimulator3D` 布娃娃、8 形态专属连段/蓄力重击/空中技、`[Alt]` Shield 90% 正面格挡、Musclemass 膨大视觉、武器平滑溶解收回、人肉盾牌正面伤害转移、蓄力投掷与被抛人形碰撞扫掠伤害。
- **P2.2 三大终结技、全量升级接线与 6 总线动态音频** `[已完成 — Wave 1 / 3]`（`303ab0a`, `82ba2c8`, `8ffa63b`）
  - 实装全部 3 种终结技（`Groundspike Graveyard` / `Tendril Barrage` / `Critical Pain`）与 `[X]` 切换及对象池 VFX；全量接线 18 份 `.tres` 升级 / 23 项修饰符并通过测试覆盖；落地 6 总线音频架构与动态自适应战斗配乐。

### P3 — 开放都市 AI、潜行博弈与载具劫持深度
- **P3.1 全域 NavMesh 寻路、猎手攀墙与三方战术混战** `[已完成 — Wave 4]`（`ee4e1ff`, `2e04874`）
  - 全域烘焙 `manhattan_slice.tscn` `NavigationRegion3D` 并接入 `NavigationAgent3D`；实装 `hunter_brawler` 垂直爬墙追击、步兵战术压制与平民逃散；激活巢穴与军事基地三阶段破损与守军波次。
- **P3.2 潜行吞噬升级、嫁祸（Patsy）、真实警戒逃脱与载具劫持深化** `[已完成 — Wave 4 / 5]`（`a12690b`, `8c8e416`, `61258c8`, `82ff4ba`）
  - 实装 `[T]` 军官嫁祸、失联搜索阶段与统一 10Hz LoS 锥检测、背后潜行吞噬与溶解特效、单门架扫描光幕与贴合横梁 `AlarmBeacon`；补齐载具 4 阶段战损、爆炸掀飞民车、伪装无缝登车、Whipfist `18m` 空中钩索劫机与全翼展哑光 `RotorBlurDisc`。

### P4 — 精修主线 Boss 战、支线信标、12 HVT 记忆网络与全量 IP 脱敏
- **P4.1 脚本化主线、Apex Strain 三阶段 Boss、4 支线信标与 12/12 记忆 HVT** `[已完成 — Wave 1 / 5]`（`303ab0a`, `baef552`, `2106a71`, `0b5ad54`）
  - 修复阵营互杀误计分；为 M01–M05 实装脚本化遭遇战、无线电简报与 M05 三阶段 `Apex Strain` Boss 战；部署 4 座可世界触发的 `SideEventBeacon`；实装 `HvtSpawner` 刷新全部 12/12 记忆目标与记忆闪回脉冲；升级 `SaveSystem` Autoload 世界重建、440px 防重叠任务条与 4 个全屏菜单统一战术主题。
- **P4.2 全仓 IP 脱敏清洗与主场景全量回归测试** `[已完成 — Wave 1 / 6]`
  - Wave 1 退役旧 `gym_movement.tscn` 并将全部 17 套自动化测试迁移至 `manhattan_slice.tscn`；Wave 6 完成全仓 IP 脱敏清洗、静态零泄露回归测试、`assets/LICENSES.md` 载具溯源修正与文档/README 全量同步。

> **下一阶段唯一聚焦（Pure-Art Phase）**：随着 Wave 1–6 所有工程、玩法、AI、载具、任务、UI、音频与 IP 脱敏切片全部验收收口，项目下一阶段只需聚焦 **P1.1（按 `docs/DROPIN_GUIDE.md` 引入 Tier-0 外部高精度 PBR 模型与动捕）** 与 **P0.2（150m 黄金走廊密集置景与 Decal 精修）**，即可完成从工程/玩法 L3 到完整 3A 视觉 L3 的最后冲刺。
