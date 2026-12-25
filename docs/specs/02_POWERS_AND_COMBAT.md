# Spec 02 — 八大生物质变形能力与战斗深度（02_POWERS_AND_COMBAT）

> 所属领域：`scripts/player/components/{biomass_power,player_combat,player_health,targeting}_component.gd`、`scripts/player/states/{attack,grab,ground_pound,devastator}_state.gd`、`scripts/combat/*`、`resources/powers/*.tres`。

---

## 1. 设计意图与原版手感标杆

《虐杀原形 1》的战斗不是传统“冷兵器立回”，而是**高机动、高破坏力、按战况秒切形态的捕食者碾压交响**：
- **秒切变形，各司其职**：面对尸潮切**利爪**高速撕碎并释放远程地刺突袭；面对猎手与坦克切**利刃**施展空降斩或**重锤**破甲砸碎装甲；面对武装直升机与远距步兵切**鞭拳**横扫清场或远程钩索抓人/劫机；面对密集弹雨开**护盾**正面对顶或切**护甲**硬抗炮火；想把出租车砸爆直升机则切**肌肉强化**双倍爆发投掷；
- **招式立体且可蓄力**：每个进攻形态必须有**独特的 3–4 段轻连招、重击蓄力派生技（Hold Heavy）与专属空中攻击**，而不是一套动画和帧数套给 5 种武器；
- **拳拳到肉的物理反馈**：命中时**主角动画、受击敌人与击打特效同步进入局部顿帧（Hitstop）**，配合精准击飞、布娃娃物理（Ragdoll）或肢体受击硬直、血液/碎甲飞溅与层次化重击音效；
- **高风险高回报临界质量（Critical Mass）**：连击与吞噬蓄满临界质量溢出槽（生命条右侧电光蓝缓冲槽），关键时刻消耗全槽释放毁天灭地的**三大终结技（Devastator）**清场翻盘。

---

## 2. 核心机制、招式表与数值/帧窗口契约

### 2.1 八大生物质形态定位与差异化招式契约

| 形态 ID | 定位 | 移动/跳跃修正 | 基础轻/重伤 | 破甲 AP | 专属轻连段特点 | 必补专属蓄力重击（Hold RMB） | 必补专属空中技（Air Attack） |
| :--- | :--- | :---: | :---: | :---: | :--- | :--- | :--- |
| `fists` | 敏捷默认 / 徒手格斗 | `1.00 / 1.00` | `18 / 36` | `0.10` | 快速直拳→勾拳→回旋踢 | 蓄力蓄势飞踢（高击飞破防） | 空中下落飞踢（带锁敌追踪） |
| `claws` | 高速清杂 / 撕裂流血 | `1.04 / 1.00` | `28 / 54` | `0.35` | 4 段超高速交叉扑斩（附流血 DoT） | **地刺突袭（Groundspike）**：双手插地朝锁敌方向蹿出直线尖刺串烧 | 俯冲双爪扑杀（落地小范围撕裂） |
| `blade` | 极致单体 / 劈甲屠戮 | `0.98 / 1.00` | `48 / 96` | `0.78` | 大开大合 3 段重劈（大范围弧形判定） | 蓄力回旋斩 / 突刺贯穿 | **空中旋风劈（Air Slice）**：高空垂直旋身劈下，对坦克/猎手 `1.8x` 暴击 |
| `hammerfist` | 极重破甲 / 载具克星 | `0.90 / 0.95` | `44 / 92` | `0.90` | 2 段慢速震地重砸 + 冲锋撞击 | **重锤冲击波（Hammertoss）**：蓄力砸地扇形震荡波翻飞车辆 | **空中肘击坠落（Elbow Drop）**：高速锁敌垂直砸爆载具（`1.35x` 砸地加成） |
| `whipfist` | 中远控场 / 钩索拉扯 | `1.00 / 1.00` | `26 / 58` | `0.45` | 11m 扇形鞭抽（广角压制人群） | **街道横扫（Street Sweeper）**：360° 大半径水平鞭刃割草 | 空中下抽 + `16m` 远程钩索抓人 / **钩索劫持直升机** |
| `musclemass` | 暴力徒手 / 巨力投掷 | `1.02 / 1.06` | `38 / 78` | `0.60` | 超大击退力量拳（双臂视觉明显膨大筋络凸显） | 蓄力震地重拳 + **1.85x 超远距车辆投掷** | 空中砸拳（高冲量震飞载具） |
| `shield` | 正面定向格挡与撞击 | `0.96 / 1.00` | 防御槽 | — | 主动按住格挡键进入 `Guard_Block`（正面 `90%` 减伤 + 反弹子弹）；冲刺开盾撞飞人群 | 盾牌冲锋撞击 | 空中下坠护盾护体 |
| `armor` | 全向重甲硬抗炮火 | `0.84 / 0.86` | 防御槽 | — | 全向 `65%` 减伤 + 抗轻武器硬直；牺牲滑翔高度与冲刺极速换取站撸坦克能力 | 无（被动全向霸体） | 落地自带增强重压震荡 |

### 2.2 攻击判定、打击顿帧（Hitstop）与软锁敌契约
- **判定窗口严格门控**：仅在每次挥击有效时间窗 `[hit_window_start, hit_window_end]` 内开启 Layer 4 (`PlayerHitbox`) 检测，且单次挥击对同一目标 ID 去重只结算一次伤害；支持在收招 `>= 0.25` 进度时用闪避/冲刺取消（Dodge-Cancel）。
- **真·局部打击顿帧（Real Local Hitstop）**：
  - 命中后必须**同步冻结**三处：① 玩家 `AttackState` 计时器与 `AnimationPlayer`（或 `AnimationTree`）播放进度；② 受击目标 `AiActor` 的移动与动画播放器；③ 命中瞬间的斩击 VFX；但**绝不冻结主相机旋转与环境渲染**。
  - **修复双触发 Bug**：统一由 `PlayerCombatComponent` 仅通过 `EventBus.hitstop_requested` 触发一次，严禁既直调 `_hitstop_ctrl.trigger()` 又发信号。
- **目标锁定与近战软吸附**：
  - 硬锁敌（`Tab`/中键）：`34m` 获取、`44m` 脱锁、优先屏幕中心 `60°` 半锥，允许滚轮/方向键切换目标；
  - 近战软吸附：未硬锁时，挥击自动吸附 `12m` 内 `80°` 半锥最近敌方目标并给予轻度前冲步（Lunge），避免挥空打空气。

### 2.3 抓举、人肉盾牌与投掷（Grab / Human Shield / Throw）
- **抓举分类**：
  - **轻型道具/人形**（箱子、步兵、平民、弱化感染者）：可单手/肩扛，按 `R` 直接衔接吞噬，长按左键/投掷键**蓄力投掷**（力量槽决定出手速度与碰撞爆炸伤）；
  - **人肉盾牌（Human Shield）**：抓持人形目标时，来自正面 `120°` 的敌方子弹优先由手中人质吸收伤害直至死亡；
  - **重型载具**（轿车/出租车/警车）：需双手高举过头顶（播放专属举车姿态，移动速率 `0.68x`，肌肉强化下 `0.85x`），可精准瞄准砸击直升机或装甲车并触发碰撞爆炸 AoE；
  - **被抛人形伤害**：被投掷出去的 `CharacterBody3D` 敌人在飞行期间必须具备碰撞检测，撞墙或撞击其他敌人时造成击飞与伤害并触发布娃娃/硬直。

### 2.4 临界质量与三大终结技（Critical Mass & Devastators）
- **双层生命架构**：基础红血（默认 `100`，升级上限 `200`）+ 临界质量溢出血槽（默认 `1.0` = `50 HP` 缓冲，升级后 `2.0`）。满血吞噬或近战连击累积临界质量；受击时优先消耗电光蓝临界质量缓冲，濒死（`<= 25% HP`）触发一次“肾上腺素爆发”允许免费释放一次终结技。
- **必须实装的 3 种差异化终结技**（通过能力组合/升级解锁并可切换触发）：
  1. **地刺墓场（Groundspike Graveyard）**：`r = 14m`、全向破土黑曜石地刺、高破甲 `240` 伤，专克地面装甲集群与尸潮。
  2. **触须弹幕（Tendril Barrage）**：`r = 22m`、向全向 360° 发射数十根高速暗红/黑曜石穿透触须（穿透空中直升机与墙面敌人），清场范围最大。
  3. **极痛射线（Critical Pain）**：正前方直线 `28m` 穿透生物质高压光束（单体/直线超高持续破甲 `420` 伤），专杀猎手群、巢穴与主战坦克。

---

## 3. 场景节点、信号与资源接口

- **数据驱动契约**：所有招式参数、武器挂件路径（`weapon_mesh_path`、`secondary_mesh_path`）、蓄力技倍率、升级加成必须真正从 `resources/powers/*.tres` 与 `UpgradeManager` 读取，**严禁在 `PlayerVisualController` 或 `AttackState` 里硬编码路径与伤害**。
- **升级链路修复**：`PlayerCombatComponent`、`BiomassPowerComponent`、`DevastatorState`、`GrabState` 必须实际消费 `UpgradeManager` 中的全部战斗修饰符（`melee_damage_mult`、`attack_speed_mult`、`claws/blade/hammerfist_damage_mult`、`whipfist_range_mult`、`throw_impulse_mult`、`shield/armor_reduction_bonus`、`critical_mass_gain_mult`、`devastator_damage/radius_mult`）。
- **核心信号**：`power_changed`、`power_wheel_toggled`、`attack_performed`、`damage_dealt`、`entity_killed`、`hitstop_requested`、`target_lock_changed`、`player_health_changed`、`object_grabbed`、`object_thrown`、`devastator_triggered`。

---

## 4. 视听与动画联动要求

- **武器变形出入双向平滑**：切入形态保持 `0.22s` 生物质蠕动生长 Shader 过渡；**切出/收回形态必须同样有 `0.18s` 缩回溶解动画**，消灭当前 1 帧 `visible = false` 瞬闪；`Musclemass` 激活时通过 BlendShape 或骨骼缩放让双臂与肩背明显鼓胀并浮现深暗肌理。
- **鞭拳动态伸缩**：`Whipfist` 平时收束于右前臂成骨刺卷曲形态，仅在出招/钩索帧沿真实目标矢量动态甩出延伸与回弹，严禁如当前 `frame_power_whipfist.png` 那样平时僵直拖着一根固定波浪长鞭满街跑。
- **护甲贴合度**：`Armor` 形态必须采用贴合人体肌肉解剖轮廓的深炭黑甲壳（带自然暗银边缘反射），严禁如当前 `frame_power_blade.png` 那样套一个臃肿发亮圆柱桶头盔并带两个发光白眼点。
- **受击与布娃娃**：轻击触发方向性受击动画与血雾/火花；击杀或超重击飞切换 `PhysicalBone3D` 布娃娃抛飞（设 `2.5s` 休眠预算控制性能）。

---

## 5. v0.4.0 实机现状与差距拆解

1. **当前总体定级：`L1–L1.5`（8 种形态可切换且基础挥击可扣血，但招式同质化、顿帧失效、终结技仅 1 种、13 项战斗升级全为死数据）**。
2. **源码与截屏实测缺口清单**：
   - **招式严重同质化**（`scripts/player/states/attack_state.gd`）：5 种进攻形态共享完全相同的 3 轻 + 1 重模板与相同前冲速度；**零蓄力重击、零空中专属连段**；`Hammerfist`/`Whipfist` 全部 4 个槽位重复播同一段动画；`Fists` 重击误播 `Sword_Attack`。
   - **顿帧不冻动画且双触发**（`player_combat_component.gd:185-188`）：只暂停 `AttackState` 计时，既不冻 `AnimationPlayer` 也不冻受击敌人；还同时直调与发信号导致计数翻倍。
   - **护盾无主动格挡、肌肉强化零视觉、武器收回 1 帧闪消**：`Guard_Block_Loop` 从未播放；`shield.tres` 的 `damage_reduction=0.45` 被硬编码覆盖；`PowerConfig.weapon_mesh_path` 等字段完全未读。
   - **终结技硬编码仅 1 种**（`player.gd:227`）：写死 `&"groundspike_graveyard"`，UI 里可买的 `Tendril Barrage` 升级与 `Critical Pain` 均未实现。
   - **投掷物每帧堆分配 & 无布娃娃**（`throwable_object.gd:127`）：空中每物理帧 `SphereShape3D.new()`；被抛人形无碰撞伤害且全仓零 `PhysicalBone3D` 布娃娃；缺人肉盾牌机制。
   - **战斗类升级全为安慰剂**：`melee_damage_mult`、`claws_damage_mult` 等 10+ 项修饰符写入 `GameState` meta 后全仓零读取。
   - **实机视觉问题**（`frame_power_claws/blade/whipfist.png`）：利爪像细枝条扎在袖口；护甲穿模臃肿且双目发光；鞭拳常驻僵直悬空伸出。

---

## 6. L2 → L3 验收标准

### 自动化无头测试
- [ ] **招式差异化测试**：5 种进攻形态均具备各自独立的轻连段、长按蓄力重击与空中技分支；`Shield` 存在主动格挡状态并触发正面高减伤。
- [ ] **真顿帧测试**：单次命中仅触发 1 次 `hitstop_requested`，期间玩家 `AnimationPlayer` 与受击 `AiActor` 均处于暂停态，主相机仍可正常响应旋转。
- [ ] **全量升级生效测试**：购买每一项战斗/能力/终结技升级后，实际输出的 `DamageInfo.amount`、攻击距离、终结技半径或投掷冲量按预期倍率变化（零死数据）。
- [ ] **三大终结技测试**：`Groundspike Graveyard`、`Tendril Barrage`、`Critical Pain` 三者均能独立触发并产生差异化几何判定范围与伤害。
- [ ] **人肉盾牌与投掷测试**：抓持人形时正面射弹优先扣人质血量；抛出的敌人撞击另一敌人造成碰撞伤害；投掷全程零每帧 `SphereShape3D.new()` 分配。

### 实机截屏与操作体感核验
- [ ] `frame_power_claws/blade/whipfist.png` 与 `frame_heavy_land.png` 逐张核验：无臃肿发光桶装护甲、无常驻僵直鞭拳、利爪贴合前臂、地刺底部无低模棱角灰石块。
- [ ] 实机用 5 种武器分别对战杂兵群、猎手与装甲车，能明显打出顿帧停顿、击飞布娃娃与不同武器的克制节奏。
