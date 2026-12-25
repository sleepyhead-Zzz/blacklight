# Blacklight 设计与工程文档总索引（SSOT）

本目录是 **Blacklight** 项目唯一的规划、设计、美术与工程验收事实源（Single Source of Truth）。所有新功能、手感打磨、资产替换与重构任务必须以本目录规格为基准，严禁仅凭口头描述或“过无头单测即完工”的骨架代码宣称复刻达标。

---

## 1. 文档目录结构

| 文档 | 定位 | 适用对象 / 核心内容 |
| :--- | :--- | :--- |
| [00_VISION_AND_SCOPE.md](00_VISION_AND_SCOPE.md) | 产品愿景与总纲 | 五大体验支柱、单区垂直切片边界（In-Scope / Non-Goals）、**IP 原创脱敏命名表**、**L0–L3 成熟度分级定义** |
| [01_PARITY_AUDIT_AND_ROADMAP.md](01_PARITY_AUDIT_AND_ROADMAP.md) | 现状审计与路线图 | 基于 `v0.4.0` 全量源码与 15 场景实机截屏的 L0–L3 差距矩阵、已知 Bug/IP 泄露清单、P0→P4 精修切片计划 |
| [ART_BIBLE.md](ART_BIBLE.md) | 全系统 AAA 视觉圣经 | 物理渲染校准（沥青反照率/反射探针/SSR）、150m 精装密度、三区大气色板、角色/生物质/载具/HUD 视觉红线与审美黑名单 |
| [DROPIN_GUIDE.md](DROPIN_GUIDE.md) | 外部高精度资产规格书 | 极致视觉优先的 6–8 个核心英雄资产与分级资产清单、面数/骨骼/轴向/PBR 技术契约与 `assets/dropin/` 热替换接入指南 |
| [GODOT_PITFALLS.md](GODOT_PITFALLS.md) | Godot 4.8 实战避坑库 | Shader、粒子渐变、Mixamo/BoneAttachment、PCK 导出、RID 泄漏、物理内存分配与 Forward+ 性能红线 |
| [specs/01_MOVEMENT_AND_CAMERA.md](specs/01_MOVEMENT_AND_CAMERA.md) | 领域 Spec 01 | 立体跑酷、自动翻越、蓄力超级跳、垂直爬墙与外转角、滑翔与空冲、砸地冲击波、舒展相机与防晕 3D |
| [specs/02_POWERS_AND_COMBAT.md](specs/02_POWERS_AND_COMBAT.md) | 领域 Spec 02 | 8 大生物质变形能力、专属连段/蓄力技/空中技、打击顿帧、抓举/人肉盾牌/投掷、临界质量与三大终结技 |
| [specs/03_STEALTH_CONSUME_ALERT.md](specs/03_STEALTH_CONSUME_ALERT.md) | 领域 Spec 03 | 潜行与战斗吞噬、实时换装伪装与破绽、嫁祸（Patsy）、0–5 级警戒与反侦察脱离、病毒检测、打击小队与双视觉模式 |
| [specs/04_WORLD_AI_ECOSYSTEM.md](specs/04_WORLD_AI_ECOSYSTEM.md) | 领域 Spec 04 | 150m 黄金切片与新曼哈顿空间规划、绿/黄/红区大气联动、NavMesh 寻路、多阵营 AI 战术、人群/车流、巢穴与军事基地 |
| [specs/05_VEHICLES_AND_DESTRUCTION.md](specs/05_VEHICLES_AND_DESTRUCTION.md) | 领域 Spec 05 | 坦克/APC/武装直升机/民用车辆操控、炮塔与导弹锁敌、空中与鞭拳劫持、多阶段战损爆炸与可破坏街景道具 |
| [specs/06_MISSIONS_PROGRESSION_UI.md](specs/06_MISSIONS_PROGRESSION_UI.md) | 领域 Spec 06 | 5 段精修主线闭环、4 类支线挑战、12 节点记忆神经网络、EP 与升级树成长、存档架构、HUD/雷达/轮盘与跨分辨率自适应 |
| [specs/07_AUDIO_VFX_ANIMATION.md](specs/07_AUDIO_VFX_ANIMATION.md) | 领域 Spec 07 | `AnimationTree` 混合树与分层遮罩、动作库清单、写实生物质与破坏 VFX 分层、多总线音频/动态配乐/Foley 规范 |
| [specs/08_ARCHITECTURE_AND_CONTRACTS.md](specs/08_ARCHITECTURE_AND_CONTRACTS.md) | 领域 Spec 08 | 全仓分层架构、FSM/EventBus/GameState/SaveManager 契约、Resource Schema、6 层物理碰撞矩阵、性能预算与 QA 门禁 |

---

## 2. 跨会话按需阅读路由表

为防止上下文膨胀并保证跨会话零偏差执行，任何任务开工前按所属领域**只读对应必需文档**：

| 任务类型 | 开工必读文档 | 验收必读 / 回写 |
| :--- | :--- | :--- |
| 跑酷、移动、爬墙、滑翔、镜头、防晕 | `00_VISION_AND_SCOPE.md`、`specs/01_MOVEMENT_AND_CAMERA.md`、`specs/07_AUDIO_VFX_ANIMATION.md` | `01_PARITY_AUDIT_AND_ROADMAP.md` |
| 变形武器、连招、顿帧、抓举投掷、终结技 | `specs/02_POWERS_AND_COMBAT.md`、`specs/07_AUDIO_VFX_ANIMATION.md`、`ART_BIBLE.md` | `01_PARITY_AUDIT_AND_ROADMAP.md` |
| 吞噬、伪装、嫁祸、警戒、检测门、双视觉 | `00_VISION_AND_SCOPE.md`、`specs/03_STEALTH_CONSUME_ALERT.md` | `01_PARITY_AUDIT_AND_ROADMAP.md` |
| 街区布局、AI 寻路/战术、车流/人群、巢穴/基地 | `specs/04_WORLD_AI_ECOSYSTEM.md`、`ART_BIBLE.md`、`GODOT_PITFALLS.md` | `01_PARITY_AUDIT_AND_ROADMAP.md` |
| 坦克/APC/直升机操控、劫持、战损破坏 | `specs/05_VEHICLES_AND_DESTRUCTION.md`、`ART_BIBLE.md`、`DROPIN_GUIDE.md` | `01_PARITY_AUDIT_AND_ROADMAP.md` |
| 主线、支线、记忆网络、升级树、存档、UI/HUD | `00_VISION_AND_SCOPE.md`、`specs/06_MISSIONS_PROGRESSION_UI.md`、`ART_BIBLE.md` | `01_PARITY_AUDIT_AND_ROADMAP.md` |
| 光影、Shader、VFX、建模、动捕、音效、资产替换 | `ART_BIBLE.md`、`DROPIN_GUIDE.md`、`specs/07_AUDIO_VFX_ANIMATION.md`、`GODOT_PITFALLS.md` | 15 场景 `--capture` 对照 + 回写审计表 |
| EventBus/GameState/碰撞层/性能/测试基础设施 | `specs/08_ARCHITECTURE_AND_CONTRACTS.md`、`GODOT_PITFALLS.md` | `bash tools/verify.sh` + 回写审计表 |

---

## 3. 文档治理与防腐烂铁律

1. **禁止文档与代码长期分叉**：每次改变核心数值、状态流转、信号签名、物理层或视觉规范的切片，必须在同一任务内同步更新对应 `docs/specs/*.md` 与 `docs/01_PARITY_AUDIT_AND_ROADMAP.md`。
2. **禁止 L1 冒充 L3**：无头单测全部通过只能证明达到 `L1` 或 `L2` 逻辑契约；任何标称晋升 `L3` 的能力必须同时提供实机操作手感核验与 `--capture` 视觉审验证据。
3. **IP 脱敏增量合规**：所有新写代码、资源 `.tres`、UI 文案与文档统一采用 [00_VISION_AND_SCOPE.md](00_VISION_AND_SCOPE.md#3-ip-脱敏命名标准ssot) 中的 Blacklight 原创命名；旧代码中的遗留原版名称按路线图统一分批清洗，严禁继续新增。
4. **踩坑必沉淀**：遇到新的 Godot 4.8 引擎、骨骼、Shader、渲染或导出陷阱时，第一时间追加到 [GODOT_PITFALLS.md](GODOT_PITFALLS.md)。
