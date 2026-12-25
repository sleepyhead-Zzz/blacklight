# Spec 06 — 主线任务、支线挑战、记忆网络、成长与 UI/HUD（06_MISSIONS_PROGRESSION_UI）

> 所属领域：`scripts/missions/*`、`scripts/progression/upgrade_manager.gd`、`scripts/stealth/web_of_intrigue_manager.gd`、`scripts/ui/*`（10 脚本）、`scripts/core/save_manager.gd`、`resources/{missions,upgrades,web_of_intrigue}/*.tres`。

---

## 1. 设计意图与原版手感标杆

单区精修垂直切片虽不铺 31 关全岛战役，但必须提供**一条有起承转合、高潮迭起的 20–30 分钟精修主线闭环 + 高重玩度沙盒挑战 + 零虚假数据的成长反馈 + 犀利克制的《虐杀原形 1》战术 HUD**：
- **主线任务像“导演编排的实战演习”，而非被动计数器**：每个任务都有**明确场景遭遇战刷怪、3D 世界光柱/路径信标、简洁无线电字幕简报、阶段目标动态转场**，并在第 5 关以具备多阶段技能的**终极掠食体（Apex Strain）Boss 战**收官；
- **支线事件即刻可见、随地可开**：街区中悬浮醒目的 3D 挑战信标（滑翔打靶、屋顶竞速、利爪屠戮、坦克狂潮），玩家路过按交互键即刻倒计时开战、实时刷新 3D 竞速光圈/靶心并按金/银/铜牌发 EP；
- **12 节点记忆神经网络（Memory Web）活在世界里**：高价值目标（HVT）携带醒目的头顶 DNA 螺旋扫描标志在对应区域动态刷新；吞噬瞬间触发**0.8s 风格化黑白猩红记忆闪回脉冲 + 档案语音/文本解锁**，拼接出螺旋生科（Helix BioCorp）、灰谷隔离事件与零号宿主的真相；
- **每一分 EP 升级都立竿见影**：所有 18 项升级必须 100% 接入真实游戏机制，**彻底消灭任何未读取的安慰剂数值**；
- **战术 HUD 与跨分辨率自适应**：延续现有高质量斜切血条/临界质量槽、旋转街区小地图雷达与时停能力轮盘，补齐**全分辨率自适应拉伸（`canvas_items`）**、统一菜单视觉风格与彻底的 IP 文本脱敏。

---

## 2. 核心机制、数据与界面契约

### 2.1 精修 5 段主线闭环设计（原创脱敏剧本）

| 任务 ID | 标题（脱敏规范名） | 阶段遭遇战与脚本化演出（取代纯计数器） | EP / 解锁 |
| :--- | :--- | :--- | :---: |
| `m01_outbreak_awakening` | **觉醒逃离（Outbreak Awakening）** | 1. 无线电警告 + 3D 屋顶光柱引导垂直爬楼俯瞰疫情 → 2. 解锁并试用 `Claws` 清除屋顶/街角脚本刷新的感染先遣队（严格校验 `killer == player`）→ 3. 首次潜行/战斗吞噬回血。 | `2500 EP` / `Claws` |
| `m02_aegis_infiltration` | **宙斯盾潜入（Aegis Infiltration）** | 1. 吞噬外围游荡士兵伪装 → 2. 潜入中城前哨，利用视觉识别并摧毁/绕过病毒检测门 → 3. 潜行吞噬基地指挥官解锁记忆节点（若暴露则自动转入强攻守军波次）。 | `4000 EP` / `Blade` |
| `m03_hive_assault` | **红区巢穴强攻（Hive Assault）** | 1. 深入红区核心遭遇 2 只攀墙猎手伏击 → 2. 应对巢穴持续涌出的感染波次并打爆三阶段肉瘤弱点 → 3. 巢穴坍塌，红区感染浓度肉眼可见回落。 | `6000 EP` / `Hammerfist` |
| `m04_strike_team_hunt` | **打击小队反围剿（Strike Team Hunt）** | 1. 封锁升级至 4 级，无线电播报打击小队进场 → 2. 劫持重型载具（坦克或武装直升机）摧毁 2 辆敌方增援载具 → 3. 甩开视野换装完成真实反侦察脱离。 | `8000 EP` / `Whipfist` |
| `m05_apex_showdown` | **终极掠食体决战（Apex Showdown）** | **多阶段 Boss 战**：1. 广场遭遇高阶强化目标 **Apex Strain**（三阶段：常规扑杀 → `60% HP` 召唤猎手与狂暴震地 → `25% HP` 释放范围生物质突刺），期间 Aegis 武装直升机介入形成三方混战 → 2. 终结吞噬 Boss 揭开零号宿主起源，开启自由高能沙盒态。 | `15000 EP` / `Armor` |

> **关键逻辑修复**：`MissionManager._on_entity_killed()` 与 `SideEventManager._on_entity_killed()` 必须严格过滤 `killer == player`（或其正在驾驶的载具），绝不允许路人阵营互杀帮玩家自动涨任务进度！

### 2.2 4 类支线挑战世界触发契约
- `SideEventManager` 必须配合 `SideEventBeacon`（3D 悬浮发光战术标柱 + 小地图专属图标 + 靠近显示 `[E] 开始挑战` 提示）部署在 `manhattan_slice.tscn` 的 4 个固定地标位：
  1. `ev_glide_target`（高楼顶触发：地面投放真实 3D 靶心 Decal，按落点距圆心距离评铜/银/金）；
  2. `ev_rooftop_race`（屋顶起点触发：动态生成连贯 3D 发光竞速门环链）；
  3. `ev_kill_claws`（红区街角触发：持续刷新感染者波次，强制统计玩家使用 `claws` 击杀数）；
  4. `ev_tank_rampage`（黄区路口触发：起点旁直接刷 1 辆可劫持坦克，严格校验 `_is_in_vehicle == true && killer == player`）。

### 2.3 12 节点记忆神经网络（Memory Web）在世刷新契约
- **全量 12 名 HVT 真实可寻**：在 `WebOfIntrigueManager` 中新增 `HvtSpawner` 逻辑，按当前区域与主线进度在对应分区巡逻点动态维持 `2–3` 名未解锁 HVT（带头顶旋转 DNA 标志 + 小地图高亮红橙双环标识），**确保全部 12/12 节点均可在游戏内通过吞噬解锁**。
- **修复 ID 断链与 IP 脱敏**：
  - 修复 `blackwatch_commander.tscn` 的无效 `&"web_01"` 与 `military_base.gd` 的无效 `&"web_03_base_commander"`；
  - 全部 12 份记忆档案按 [00_VISION_AND_SCOPE.md](../00_VISION_AND_SCOPE.md) 完成原创脱敏（移除 `Gentek`、`Dana`、`Greene`、`McMullen`、`Bloodtox`、`Hope, Idaho`、`USS Reagan`、`Alex Mercer` 等，统一改为 `Helix BioCorp`、`Elena Vance`、`Subject Alpha`、`Dr. Aris Voss`、`Aerosol-X`、`Ashvale 1974`、`Subject Zero`）；
  - 吞噬解锁时播放 `0.8s` 风格化黑白高反差 + 猩红神经突触闪回叠加特效，而非仅弹一行 Toast。

### 2.4 EP 经济与 18 项升级 100% 实效契约
- 废除“写进 `GameState.meta` 无人读取”的安慰剂设计：建立 `UpgradeManager.get_modifier(key: StringName, default_val: float)` 强类型查询接口，并在所有消费者脚本强制接入全部 19 个修饰符键：
  - **移动（4）**：`sprint_speed_mult`、`jump_height_mult`、`glide_speed_mult`、`air_dash_bonus_charges`（已接，继续保留）；
  - **战斗/能力（9）**：`melee_damage_mult`、`attack_speed_mult`、`claws_damage_mult`、`blade_damage_mult`、`hammerfist_damage_mult`、`whipfist_range_mult`、`throw_impulse_mult`、`shield_reduction_bonus`、`armor_reduction_bonus`；
  - **生存/终结技（4）**：`max_hp_bonus`、`max_critical_mass_bonus`、`critical_mass_gain_mult`、`devastator_damage_mult`、`devastator_radius_mult`；
  - **潜行（4）**：`consume_speed_mult`、`consume_heal_mult`、`suspicion_rate_mult`、`evasion_speed_mult`。
- **修复导出 PCK 兼容性与消除双份分叉目录**：`UpgradeManager`、`UpgradeMenuUI`、`WebOfIntrigueManager`、`WebOfIntrigueUI` 严禁再用 `DirAccess.dir_exists_absolute("res://...")` 扫 `.tres`；统一改为单一注册表清单（或 `ResourceLoader.list_directory()` + 去掉 `.remap` 后缀），并**删除 UI 内部与 `.tres` 矛盾的硬编码 fallback 目录**！

### 2.5 UI / HUD 架构与跨分辨率自适应契约
- **全局响应式拉伸**：在 `project.godot` 启用 `display/window/stretch/mode="canvas_items"`、`display/window/stretch/aspect="expand"`，确保 `1280x720`、`1920x1080`、`2560x1440`、`3840x2160` 下 HUD、雷达、轮盘与菜单比例精确无裁切。
- **统一暗红/冷白战术视觉主题**：把 `UpgradeMenuUI`、`WebOfIntrigueUI`、`PauseMenuUI`、`MainMenuUI` 从 Godot 原生灰按钮升级为与 `GameplayHUD`/`PowerWheelUI` 一致的半透明深炭黑斜切面板、猩红高亮边线与定制字体。
- **动态交互提示与手柄预留**：屏幕底部情境提示按真实状态切换（靠近可吞噬单位显示 `[R] 潜行吞噬 / 处决吞噬`，靠近载具显示 `[E] 劫持 / 潜入`，靠近支线信标显示 `[E] 开始挑战`）；输入层预留标准手柄右摇杆选轮盘与扳机冲刺扩展位。

---

## 3. 场景节点、信号与资源接口

- **CanvasLayer 分层规范**：Layer 5 `GameplayHUD`（含 `MinimapRadar`、`AlertIndicatorUI`）→ Layer 10 `ComfortReticle` / `DebugHUD` → Layer 15 `PowerWheelUI` → Layer 20 `UpgradeMenuUI` / `WebOfIntrigueUI` → Layer 25 `PauseMenuUI` → Layer 30 `MainMenuUI`。
- **存档还原契约（`SaveManager`）**：升级为 Autoload 或统一服务；读档后除恢复 `BlacklightGameState` 数值外，必须触发世界状态重建（玩家坐标、已摧毁地标状态、当前主线阶段目标与已解锁能力视觉状态）；加载时严格校验 `schema_version`，并兼容 Windows 原子覆写。
- **EventBus 信号**：`ep_changed`、`upgrade_purchased`、`mission_started`、`mission_objective_updated`、`mission_completed`、`mission_failed`、`side_event_started`、`side_event_completed`、`web_node_unlocked`、`game_paused_changed`、`save_completed`、`load_completed`。

---

## 4. 视听与反馈联动要求

- **消除音频双播**：升级购买、任务完成、记忆解锁、载具爆炸统一由 `AudioDirector` 监听各自语义信号播放一次，严禁业务层既发语义信号又发 `sfx_requested` 造成双重叠音。
- **能力轮盘手感**：按住 `Q` 时 `Engine.time_scale` 平滑减速至 `0.2`（`0.12s` 缓动）并叠加轻度边缘暗角，松手立刻恢复 `1.0` 并触发装备变形音效与武器生长动画。

---

## 5. v0.4.0 实机现状与差距拆解

1. **当前总体定级：`HUD/雷达/轮盘 L2.5`、`任务/支线/记忆网络 L1`、`成长升级 L1.5`（UI 表现力是当前最亮点，但背后任务/支线/升级/记忆网络存在大量骨架占位与未接线数据）**。
2. **源码与截屏实测缺口清单**：
   - **13/19 升级为死数据**（`upgrade_manager.gd`）：除 4 项移动与 2 项血量/临界质量外，所有战斗/潜行/终结技修饰符全仓零读取。
   - **支线事件完全不可达**（`side_event_manager.gd`）：`start_event()` 在实机游戏与 UI 中**从未被调用**；无任何 3D 信标、竞速圈或靶心。
   - **11/12 记忆目标永不刷新**：主场景仅挂 1 个 `web_04_bw_checkpoint_capt`，且 `blackwatch_commander.tscn` 与 `military_base.gd` 填了不存在的 ID。
   - **主线为被动计数器且存在误计分**：零遭遇战刷新、零 Boss 阶段（M05 只是打 3 只普通猎手），且 `MissionManager` / `SideEventManager` 忽略 `killer` 参数，阵营互杀也算玩家完成！
   - **导出 PCK 致命陷阱 & 分叉硬编码目录**：4 处 `DirAccess.dir_exists_absolute("res://...")` 扫 `.tres` 在导出包必然失效，并回退到 `UpgradeMenuUI`（16 项）与 `WebOfIntrigueUI`（12 项）中与 `.tres` 不一致的硬编码旧表。
   - **零分辨率拉伸 & 原生灰菜单**：`project.godot` 缺 `stretch/mode`，非 720p 窗口界面错位；4 个全屏菜单仍为默认按钮样式。
   - **密集 IP 泄露**：`BLACKWATCH LOCKDOWN`、`BLACKLIGHT // PROTOTYPE`、`WEB OF INTRIGUE`、`Alex Mercer`、`Gentek`、`Dana`、`Greene`、`McMullen`、`Bloodtox` 等遍布全部 12 份记忆 `.tres`、任务与 UI 字符串。

---

## 6. L2 → L3 验收标准

### 自动化无头测试
- [ ] **19/19 升级实效测试**：逐项验证 18 个 `.tres` 升级购买后真实改变对应运行时行为（战斗伤害、攻击速度、吞噬速度、脱离速度、终结技威力等），零安慰剂项。
- [ ] **任务与支线防误计分测试**：模拟 Aegis 击杀感染者，玩家主线/支线击杀计数**严格为 `0`**；模拟玩家驾坦克击杀才推进 `ev_tank_rampage`。
- [ ] **12/12 记忆节点与单源加载测试**：移除 UI 内分叉硬编码目录，验证导出安全加载器能读出全部 18 升级 + 12 记忆节点且 `HvtSpawner` 能合法生成全部 12 个目标 ID。
- [ ] **存档世界重建测试**：保存后重置场景并读档，验证玩家位置、已毁地标、主线进度、EP 与解锁升级 100% 一致还原。
- [ ] **IP 脱敏静态扫描测试**：自动化断言所有 UI 展示文本、任务标题、记忆档案与新资源零遗留禁用原版专有名词。

### 实机截屏与操作体感核验
- [ ] `frame_hud_wheel.png` 与 `1920x1080` 窗口复测：HUD/雷达/轮盘/升级与记忆网络菜单视觉统一、清晰锐利、零 IP 遗留文字、零像素错位。
- [ ] 实机从 M01 玩通至 M05 Boss 战并触发至少 2 个世界支线信标，全程引导清晰、目标反馈明确。
