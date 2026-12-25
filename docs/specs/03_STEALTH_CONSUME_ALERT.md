# Spec 03 — 吞噬、伪装潜行、警戒围剿与双视觉（03_STEALTH_CONSUME_ALERT）

> 所属领域：`scripts/player/components/disguise_stealth_component.gd`、`scripts/player/states/consume_state.gd`、`scripts/stealth/{alert_director,viral_detector,web_of_intrigue_manager}.gd`、`scripts/world/atmosphere_director.gd`、`shaders/vision_highlight.gdshader`。

---

## 1. 设计意图与原版手感标杆

《虐杀原形 1》区别于其他超级英雄动作游戏的灵魂系统，是**“在军事封锁线中随时化身为敌人的掠食潜行”**：
- **潜行吞噬（Stealth Consume）**：身披军官伪装混入宙斯盾基地，观察雷达与视觉标示确认**无人目击（Unseen）**，从背后悄无声息将孤立的指挥官瞬息吸干并顶替其身份，整个基地毫无察觉；
- **动作破绽与社会工程伪装**：伪装不是无敌隐身衣——穿着士兵服却以 18m/s 冲刺、垂直爬墙、亮出利爪或当众变身，周围士兵会迅速生疑并戳穿伪装；
- **嫁祸（Patsy）**：军官伪装状态下，当场指向另一名士兵高喊“他才是感染体！”——周围己方部队立刻调转枪口集火倒霉队友，玩家趁乱脱身或制造内讧；
- **真实博弈的警戒逃脱（Alert & Evasion）**：一旦暴露并引发 2–5 级警戒（最高召唤打击小队与武装直升机围剿），玩家必须先**冲出敌方视线锥与雷达搜索圈**，在无人目击的巷道或楼顶切换新伪装，并**熬过合理的搜捕/降级倒计时**才能脱险（绝不允许按键 0 秒从 5 级瞬间清零）；
- **高战术价值双视觉（Thermal & Infected Vision）**：
  - **热成像视觉（Thermal Vision）**：穿透滚滚黑烟与尘雾清晰看穿活体士兵、平民与滚烫载具引擎（冷冰冰的金属瞭望塔与水泥路障必须保持深蓝低温！）；
  - **感染视觉（Infected Vision）**：在昏黄高压滤镜下凸显一切感染体、猎手、巢穴弱点与潜伏病毒携带者。

---

## 2. 核心机制、状态机与数值/帧窗口契约

### 2.1 潜行、怀疑与警戒升级闭环

```mermaid
stateDiagram-v2
    [*] --> Clear_Undisguised : Alert 0
    Clear_Undisguised --> Disguised_Clear : 吞噬人形 / 切换伪装（无人目击）
    Disguised_Clear --> Suspicious : 异常移动 / 靠近病毒检测门
    Suspicious --> Disguised_Clear : 恢复正常步行且离开检测区
    Suspicious --> Compromised : 怀疑度满 100% / 亮出能力 / 当众变身 / 攻击
    Clear_Undisguised --> Alerted : 敌方目击暴力/感染行为或进入禁区
    Compromised --> Alerted : 触发 >= Alert 2 + 记录最后目击点
    Alerted --> StrikeTeam : Alert 3–5 倒计时归零，派遣打击小队
    Alerted --> Evading : 脱离全部敌方视野锥并保持 Grace 1.4s
    StrikeTeam --> Evading : 脱离全员与直升机视野
    Evading --> Alerted : 再次被目击或未换装被认出
    Evading --> Disguised_Clear : 无人目击换新伪装 + 走完加速脱离条（非瞬间清零）
    Evading --> Clear_Undisguised : 走完完整脱离倒计时
```

### 2.2 核心子系统精确契约

| 子系统 | 精确行为规则 | 基准参数与平衡要求 |
| :--- | :--- | :--- |
| **统一目击与视野判定** | **废除双套冲突 LoS**：由单一权威服务（`DisguiseStealthComponent` 或 `AlertDirector` 共享查询）统一按**分帧摊平（Staggered 10–15Hz）**执行视野锥检测（前向 `135°` FOV、`32m` 距离 + `4.5m` 360° 贴身感知 + Layer 1 建筑遮挡射线），同时驱动怀疑度、潜行吞噬判定与警戒脱离。 | 视野 `32m / 135°`、贴身 `4.5m`、查询频率 `10Hz`（取代 60Hz 双重全员遍历） |
| **潜行吞噬 vs 战斗吞噬** | - **潜行吞噬**：处于伪装态且目标周围无其他目击者、靠近目标（优先背后 `140°` 弧区）显示“暗杀吞噬”提示，耗时 `0.45s`、零噪音不加警戒、额外 `+25%` 临界质量。<br>- **战斗吞噬**：可强抓普通单位，或将装甲重装/猎手打至 `<= 30% HP` / 硬直态后按 `R` 触发处决吞噬（耗时 `0.65s`，播放配对抓捕与生物质溶解特效）。<br>- **打断安全**：若吞噬被爆炸/外部强打断，`AiActor` 必须实现 `cancel_consume_grapple()` 清理 `_is_being_consumed` 并恢复 AI，严禁永久僵直。 | 抓取半径 `3.2m`、潜行 `0.45s` / 战斗 `0.65s`、接入 `consume_speed_mult` & `consume_heal_mult` 升级 |
| **动态伪装与破绽** | 保留实机真 3D 模型替换（`DropinHero` ↔ 目标角色模型），但必须**预缓存已重定向的动画库**（禁止每次换装同步重读 64 个 GLTF 动画造成主线程卡顿）。正常行走/小跑安全；冲刺（`+0.35/s`）、爬墙/超级跳（`+0.85/s`）、亮武器/当众变身（瞬间暴露 `100%`）。 | 怀疑阈值 `0.20` 预警、`1.0` 暴露；接入 `suspicion_rate_mult` 升级 |
| **嫁祸（Patsy）机制（当前 L0，必补）** | **前置条件**：已解锁嫁祸升级 + 处于 Aegis 军官/指挥官伪装态 + 锁定 1 名 `22m` 内 Aegis 士兵且当前未被完全识破（`Alert <= 2`）。<br>**执行效果**：触发嫁祸指令（手势指向 + 无线电播报），将该士兵临时覆写为“伪装感染体”目标标记（持续 `12s`），周围 `30m` 内所有 Aegis 单位与载具立即将其设为最高仇恨目标并开火集火，同时降低玩家自身 `50%` 怀疑度与延长脱离缓冲。 | 冷却 `18s`、射程 `22m`、集火持续 `12s`、仅军官/指挥官伪装可用 |
| **警戒 0–5 级与反侦察脱离** | L0 `CLEAR` → L1 `SUSPICIOUS`（15）→ L2 `ALERT`（35）→ L3 `HUNTED`（75，打击小队 ETA `22s`）→ L4 `STRIKE TEAM`（130，ETA `16s`）→ L5 `LOCKDOWN`（200，ETA `11s`）。<br>**修复一键清零漏洞**：无人目击切换伪装不再直接将 `evasion` 归零（`unseen_disguise_clear_bonus` 从 `1.0` 改为 `0.45`，即缩短 45% 剩余脱离时间，且仅在 `Evading` 阶段且更换为**不同**伪装身份时生效一次）；敌人失联后必须先向 `last_known_position` 推进搜索 `8s` 再退回巡逻。 | 接入 `evasion_speed_mult` 升级；`DistrictConfig.ambient_alert_floor` 真实生效 |
| **病毒检测门（Viral Detector）** | 军事前哨与检查站部署可破坏检测拱门（`120 HP`，`r = 9.0m`），扫描穿透伪装（`2.0s` 警报拉响），需配备可见的**红色激光扫描面/脉冲警报灯与蜂鸣提示音**，支持高空绕过或一击砸毁。 | `120 HP`、`9.0m`、`2.0s`、避免基地静态拱门与实体检测门重叠生成 |
| **热成像 & 感染视觉** | - **热成像**：全屏冷深蓝底色；**仅活体单位（Human/Trooper/Civilian）与启动中/刚开火的载具引擎及热弹药**应用高温亮橙/黄白叠加层，**严格排除冷静态建筑、瞭望塔、水泥路障、检测门架**；着色器开启穿透烟雾与薄遮挡的高亮通道（或分阶段深测渲染）确保穿烟索敌价值。<br>- **感染视觉**：全屏暖褐/深红高压氛围；仅感染体、猎手、感染巢穴弱点与隐性感染携带者高亮猩红脉动。 | `vision_highlight.gdshader` 按白名单热源/感染组渲染，彻底剔除静态军事建筑 |

---

## 3. 场景节点、信号与资源接口

- **核心脚本**：`scripts/player/components/disguise_stealth_component.gd`、`scripts/player/states/consume_state.gd`、`scripts/stealth/alert_director.gd`、`scripts/stealth/viral_detector.gd`、`scripts/world/atmosphere_director.gd`。
- **分组规范（修复热成像误标）**：
  - 严格拆分 `"thermal_hot_body"`（仅活体 NPC 与载具引擎网格）与 `"military_structure"`（瞭望塔、路障、检查站拱门），禁止 `AtmosphereDirector` 把整个 `"military"` 或 `"viral_detector"` 静态结构挂上热成像高温覆盖材质。
- **EventBus 信号**：`entity_consumed`、`disguise_changed`、`stealth_state_changed`、`alert_level_changed`、`strike_team_dispatched`、`vision_mode_changed`、`patsy_triggered`（新增）。

---

## 4. 视听与动画联动要求

- **吞噬演出**：潜行吞噬配快速背后锁喉压制 + 暗黑红生物质卷须瞬时包覆溶解动画（`consume_vortex_vfx.tscn` 绑定至受害者胸骨并驱动溶解 Shader，取代当前生硬平移后突然 `queue_free()`）；战斗吞噬配强抓震屏与低频撕裂/吸收重音。
- **视觉切换音效与镜头**：切换热成像/感染视觉瞬间播放 `0.18s` 脉冲扫描波纹过渡与电子/生物高频脉冲音效。
- **警戒氛围层次**：L2 以上小地图外圈红环脉冲 + 顶部 Aegis 封锁条（已脱敏）滑出 + 无线电警报声；L3–L5 打击小队逼近时叠加螺旋桨远景低鸣与倒计时紧迫脉冲。

---

## 5. v0.4.0 实机现状与差距拆解

1. **当前总体定级：`L1.5`（伪装换模、警戒等级与双视觉滤镜已成形，但嫁祸完全缺失、热成像误染冷建筑、一键清 5 级警戒与多处逻辑 Bug 严重拉低博弈深度）**。
2. **源码与截屏实测缺口清单**：
   - **热成像严重视觉 Bug（`frame_vision_thermal.png` 实证）**：冷金属瞭望塔、水泥路障和病毒检测拱门全部亮成 100°C 纯橙色固体块，且 `vision_highlight.gdshader` 缺穿透烟雾/遮挡能力，失去热成像穿烟索敌意义。
   - **嫁祸机制为 L0**：仅存在安慰剂升级 `upg_stl_patsy_evasion.tres`，全仓无任何指认/嫁祸代码。
   - **一键清零 5 级警戒漏洞**（`alert_director.gd`）：`unseen_disguise_clear_bonus = 1.0` 允许高警戒下背身按一下 `V` 瞬间归零；失联后 AI 不会搜索 `last_known_position`。
   - **吞噬打断永久僵直 Bug**（`consume_state.gd:67`）：调用 `cancel_consume_grapple()` 但 `AiActor` 未实现该方法，受害者 `_is_being_consumed` 永远卡死。
   - **吞噬演出生硬**：无背后潜行弧区校验、无配对抓捕动画、无生物质溶解特效，受害者直接被线性平移至身前 `0.85m` 后原地消失。
   - **换装主线程卡顿**（`player_visual_controller.gd:155,204`）：每次 `swap_disguise_model()` 同步重载并深拷贝 64 个 GLTF 动画。
   - **双重 60Hz 冲突 LoS 遍历**：`AlertDirector`（360° / 42m）与 `DisguiseStealthComponent`（135° / 28m）各自每帧扫全员做射线检测。
   - **基地静态拱门与实体检测门重叠**（`military_base.gd:163,179`）：开启 `auto_spawn_garrison` 时会在同一坐标 `(0, 0, 6.2)` 生成双份重叠门架。
   - **潜行升级全为死数据**：`consume_speed_mult`、`consume_heal_mult`、`suspicion_rate_mult`、`evasion_speed_mult` 均未被读取。

---

## 6. L2 → L3 验收标准

### 自动化无头测试
- [ ] **热成像白名单测试**：开启 `thermal` 视觉后，仅活体 NPC 与载具拥有高温覆盖层；静态瞭望塔、水泥路障、检测门架 `material_overlay == null`。
- [ ] **嫁祸闭环测试**：军官伪装触发嫁祸后，目标士兵临时转为敌对焦点并受到周围友军 AI 攻击，且玩家怀疑度显著下降。
- [ ] **警戒脱离防作弊测试**：Alert 5 脱离视野后无人目击换装，仅加速剩余脱离进度（`evasion_progress < 1.0`），不会 1 帧清零；`DistrictConfig.ambient_alert_floor` 生效。
- [ ] **吞噬打断恢复测试**：吞噬进行中受强击打断退出 `ConsumeState` 后，受害者 `_is_being_consumed == false` 并能正常恢复受击/战斗状态。
- [ ] **潜行升级实效测试**：购买 `upg_stl_stealth_consume` 与 `upg_stl_patsy_evasion` 后，吞噬耗时、回血量、怀疑增速与脱离速率按对应倍率真实变化。
- [ ] **换装零重载测试**：二次及后续 `swap_disguise_model()` 命中缓存动画库，单次换装耗时 `< 2ms`。

### 实机截屏与操作体感核验
- [ ] `frame_vision_thermal.png` 复截：瞭望塔/路障/检测门为冷深蓝，士兵与装甲车引擎呈清晰暖橙热源，且隔着燃烧车辆浓烟仍可辨识敌方轮廓。
- [ ] `frame_vision_infected.png` 复截：感染者与巢穴弱点呈猩红高亮，非感染平民与建筑保持压抑暗调。
- [ ] 实机完成一次“潜行吞噬军官 → 混入基地 → 嫁祸士兵制造内讧 → 炸毁检测门引爆 4 级警戒 → 甩开视线换装脱离”全闭环体验。
