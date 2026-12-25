# Blacklight — 产品愿景、垂直切片边界与治理标准（00_VISION_AND_SCOPE）

---

## 1. 产品定位与设计五大支柱

**Blacklight** 是一款基于 **Godot 4.8（Forward+ / GDScript）** 构建的高还原单区沙盒 + 精修垂直切片 3D 开放世界动作游戏，玩法机制、运动学手感与开放都市冲突哲学 1:1 对标《虐杀原形（Prototype, 2009）》，并以原创脱敏世界观与写实 3A 级视觉标准独立呈现。

所有后续设计与切片评审必须服务于以下 **五大不可妥协的体验支柱**：

1. **零阻滞超级捕食者垂直机动（Unstoppable Vertical Locomotion）**
   - 玩家从冲刺、自动越障、蓄力跃上 15 米高空、贴墙垂直奔跑、绕过墙角、顶边翻越到展开滑翔、空冲变向与高空砸地，全程动量连贯、零卡墙断层、零僵硬滑步。
2. **血肉变形暴力美学与清晰招式分工（Visceral Shapeshifting Combat）**
   - 8 种生物质形态绝不是换皮肤的数值模板，每种形态必须有鲜明的定位、专属连段、蓄力派生、空中技、视觉变形过渡与差异化打击顿帧（Hitstop）及击飞破坏力。
3. **猎手与猎物的隐匿反转（Predator/Prey Stealth & Consume）**
   - 潜行吞噬、实时换装伪装、动作破绽怀疑、嫁祸转移仇恨、病毒检测破伪与 0–5 级军事封锁围剿构成高张力猫鼠闭环；躲避视线后伪装脱身必须有明确博弈成本，而非无脑按键清零。
4. **会呼吸的三方混战都市沙盒（Living Three-Way Urban Sandbox）**
   - 写实阴晴曼哈顿不是空荡的展示廊：平民奔逃、感染者涌动、猎手爬墙追猎、宙斯盾特遣部装甲车/直升机/步兵协同推进、街角实时交火与可劫持载具共同制造不可预测的混乱现场。
5. **写实阴晴都市压迫感与 3A 级物理质感（Grounded 2009 AAA Daylight Realism）**
   - 严拒黑夜霓虹、塑料发光与脚本拼装低模。以「物理校准的冷灰阴晴光照 + 真实反射探针/SSR + 高精度英雄级 PBR 资产 + 150m 高密度精装走廊」打穿画面质感，并兼顾防晕 3D 舒适度与 M1 Pro ≥ 60 FPS。

---

## 2. 垂直切片目标边界（In-Scope vs Non-Goals）

### In-Scope（本项目要打磨到逼近原版的交付范围）
- **核心可玩空间**：以 **150m 黄金精装大道走廊 + 高精主天台 + 局部冲突/战损焦点** 为第一视觉标杆，向外自然衔接绿区（低危戒严）、黄区（隔离封锁）、红区（重度感染核心）三段式单区新曼哈顿核心街区，并保留双环大气透视天际线闭环。
- **完整核心玩法闭环**：
  - 全套高机动跑酷与舒展防晕相机；
  - 8 大生物质能力（Fists / Claws / Blade / Hammerfist / Whipfist / Musclemass / Shield / Armor）+ 3 种终结技（Groundspike / Tendril Barrage / Critical Pain）+ 抓举/人肉盾牌/投掷；
  - 潜行/战斗吞噬、伪装与动作破绽、嫁祸（Patsy）、0–5 级警戒与打击小队、病毒检测门、热成像与感染视觉；
  - 基于 NavMesh 的多阵营 AI（平民、普通/防化感染者、可攀墙猎手、特遣部步兵/重装/指挥官）+ 感染巢穴与军事前哨攻防；
  - 可劫持并驾驶的 3 类军用载具（主战坦克、APC、武装直升机）+ 民用交通车流与多阶段战损爆炸；
  - 5 段带脚本化遭遇战与高潮 Boss 战的精修主线闭环 + 4 类可世界触发的支线挑战 + 12 节点记忆神经网络 + 全部真实生效的 EP 升级树 + 存档/读档 + 响应式战术 HUD/雷达/轮盘。
- **极致视觉资产策略**：放弃用无头脚本程序化硬拼低模英雄件，建立分级外部高精度 PBR/扫描模型与动捕资产接入体系（详见 [DROPIN_GUIDE.md](DROPIN_GUIDE.md)），内置脚本模型仅作无头 CI 兜底。

### Non-Goals（明确不做，防范围失控）
- **不做完整 31 关全曼哈顿岛大地图战役**：不铺设时代广场/中央公园/自由女神等全岛地标，避免空间与资产被严重稀释。
- **不做电影级预渲染 CG 过场与全语音配音管线**：叙事通过实机无线电字幕、任务节点动态镜头与风格化记忆闪回特效完成。
- **不做多人联机、网络同步、内购商店或跨平台手游适配**：专注单机桌面端（macOS / Linux / Windows，键鼠为主、预留手柄映射扩展）。
- **不再新增脱离主闭环的堆砌系统**：在现有系统全部升至 `L2–L3` 前，严禁再塞入新玩法模块或新空壳任务。

---

## 3. IP 脱敏命名标准（SSOT）

**命名原则**：
1. **机制与操作术语 1:1 对齐原版**（方便精确对标手感与验收）：如 `Fists`、`Claws`、`Blade`、`Hammerfist`、`Whipfist`、`Musclemass`、`Shield`、`Armor`、`Devastator`、`Critical Mass`、`Groundspike Graveyard`、`Tendril Barrage`、`Critical Pain`、`Stealth Consume`、`Patsy`、`Strike Team`、`Viral Detector`、`Thermal Vision`、`Infected Vision`、`EP`、`Alert Level 0–5`。
2. **剧情、人物、阵营、组织与专有地名全部原创脱敏**：所有新编写的文档、代码、资源、场景与 UI 字符串严格使用下表“Blacklight 原创规范名”。仓库 `v0.4.0` 中现存的遗留原版名称登记在 [01_PARITY_AUDIT_AND_ROADMAP.md](01_PARITY_AUDIT_AND_ROADMAP.md) 的专项清洗切片中统一替换。

| 概念定位 | Blacklight 原创规范名（中 / 英） | 代码推荐标识符前缀 / ID | 禁止新增的遗留原版名（旧代码待清洗） |
| :--- | :--- | :--- | :--- |
| 主角（失忆生物质宿主） | **零号宿主 / Subject Zero（Kael Vance）** | `zero` / `hero_zero` | `alex`, `alex_mercer`, `Mercer`, `Zeus` |
| 病原体代号 | **黑光毒株 / Blacklight Strain（BL-09）** | `blacklight` / `bl09` | `Redlight`, `DX-1118 C`, `Prototype` |
| 军事封锁特遣部队 | **宙斯盾特遣部 / Aegis Division** | `aegis` / `aegis_trooper` / `aegis_heavy` / `aegis_commander` | `Blackwatch`, `blackwatch_*` |
| 涉事生物医药财团 | **螺旋生科 / Helix BioCorp** | `helix` / `helix_biocorp` | `Gentek` |
| 失控母体 / 终极掠食体 | **始祖母体（Subject Alpha）** / **终极掠食体（Apex Strain）** | `subject_alpha` / `apex_strain` | `Elizabeth Greene`, `Subject Mother`, `Supreme Hunter` |
| 核心剧情人物 | **Elena Vance（妹妹/线人）**、**Dr. Aris Voss（首席病毒学家）**、**Gen. Marcus Hale（封锁总指挥）**、**Capt. Cole（外勤队长）** | `elena` / `voss` / `hale` / `cole` | `Dana`, `McMullen`, `Karen Parker`, `Randall`, `Taggart`, `Cross` |
| 反感染化学武器 | **净蚀气溶胶 / Aerosol-X** | `aerosol_x` | `Bloodtox` |
| 记忆吞噬图谱系统 | **记忆神经网络 / Memory Web** | `memory_web` / `mem_01..12` | `Web of Intrigue`, `web_*`（旧 ID 逐步迁移） |
| 历史疫情事件与地点 | **新曼哈顿核心区（New Manhattan）** / **灰谷隔离事件（Ashvale Incident, 1974）** / **中城枢纽站（Midtown Terminal）** | `new_manhattan`, `green_zone`, `yellow_zone`, `red_core` | `Harlem`, `Penn Station`, `Hope, Idaho`, `Operation Carnival`, `USS Reagan` |
| 军用载具命名 | **Aegis 主战坦克（Aegis MBT）** / **Aegis 八轮步战车（Aegis IFV）** / **Aegis 武装直升机（Aegis Gunship）** | `aegis_tank` / `aegis_apc` / `aegis_heli` | `Blackwatch M1A2 Abrams`, `Stryker`, `AH-64D Apache` |

---

## 4. L0–L3 成熟度分级标准（防虚假完成铁律）

仓库内任何系统、子特性或切片的真实状态，统一按以下四级标准严格定级；**严禁凭无头单测通过直接标为 L3**：

| 等级 | 名称 | 硬性判定定义 | 允许的验收结论 |
| :---: | :--- | :--- | :--- |
| **L0** | **未实现（Missing）** | 无实现代码、无场景接入，或仅有空壳升级/占位配置未绑定任何运行时行为（例如 `Patsy`、后 2 种终结技）。 | 未开工 |
| **L1** | **逻辑骨架（Skeleton / Stub）** | 存在脚本、状态或数据契约且可跑通无头单测，但存在以下任一硬伤：入口未接通（如支线无法触发）、核心效果是死数据（如 13/19 升级未读取）、缺少关键动画/VFX/物理反馈、或实机表现为明显原型占位（如直线寻路卡墙、单血条缩放塌陷）。 | 仅骨架，**不可宣称可玩** |
| **L2** | **可玩闭环（Playable Prototype）** | 实机完整可操作、端到端闭环成立且无严重逻辑/渲染错误，但在手感细腻度、动画混合过渡、AI 战术深度、资产精度或视听冲击力上与《虐杀原形 1》存在明显肉眼/上手代差。 | 可玩待精修 |
| **L3** | **切片达标（Vertical Slice Parity）** | 同时满足 4 项门槛：① 对应 `docs/specs/*.md` 所有机制与数值契约 100% 实装无死数据；② `bash tools/verify.sh` 全绿且新增测试覆盖核心边界；③ 实机多场景 `--capture` 经 `ART_BIBLE.md` 黑名单零命中并对照参考图通过；④ 实机操控手感、动画融合、音画反馈与 Apple M1 Pro ≥ 60 FPS 全部达标。 | **可交付垂直切片** |

---

## 5. 文档体系与其他治理规则的协同

- 本文件定义的 **IP 脱敏命名表** 与 **L0–L3 分级** 受仓库根 [AGENTS.md](../AGENTS.md) 强制约束。
- 涉及工程物理层、FSM 解耦与无头验收门禁的技术细则见 [specs/08_ARCHITECTURE_AND_CONTRACTS.md](specs/08_ARCHITECTURE_AND_CONTRACTS.md)。
- 涉及每一项子系统当前真实定级与推进顺序见 [01_PARITY_AUDIT_AND_ROADMAP.md](01_PARITY_AUDIT_AND_ROADMAP.md)。
