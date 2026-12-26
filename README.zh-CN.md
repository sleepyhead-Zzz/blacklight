<div align="center">

# BLACKLIGHT

**基于 Godot 4.8 与 CC0 开源资产构建的《虐杀原形（Prototype, 2009）》致敬向 3D 开放世界动作垂直切片**

[English](README.md) · [简体中文](README.zh-CN.md)

[![CI Verification](https://github.com/sleepyhead-Zzz/blacklight/actions/workflows/ci.yml/badge.svg)](https://github.com/sleepyhead-Zzz/blacklight/actions/workflows/ci.yml)
[![Godot 4.8](https://img.shields.io/badge/Godot-4.8%20Forward%2B-478cbf?logo=godotengine&logoColor=white)](https://godotengine.org/)
[![Code License: MIT](https://img.shields.io/badge/Code%20License-MIT-green.svg)](LICENSE)
[![Assets License: CC0 1.0](https://img.shields.io/badge/Assets-CC0%201.0%20%2F%20MIT-blue.svg)](assets/LICENSES.md)

![Blacklight 白昼曼哈顿大道实机截图](docs/media/manhattan_avenue.jpg)

</div>

---

## 项目简介

**Blacklight** 是一个基于 **Godot 4.8（GDScript / Forward+）** 从零构建的开源 3D 开放世界动作游戏垂直切片。玩家扮演失忆生物质宿主 **零号宿主（Subject Zero）**，在写实白昼新曼哈顿体验高机动垂直跑酷、8 大变形能力与 3 种终结技战斗、潜行吞噬与嫁祸伪装博弈、基于 NavMesh 的多阵营与**宙斯盾特遣部（Aegis Division）**城市混战、可劫持军用载具、6 总线动态音频、全自动化主场景无头验收，以及支持 `assets/dropin/` 外部高精度资产热替换的可复现 CC0 管线。

### 实机展示

| 高空滑翔与曼哈顿天际线 | 重落地与黑曜石地刺特效 |
| :---: | :---: |
| ![高空滑翔](docs/media/aerial_glide.jpg) | ![重落地地刺](docs/media/groundspike_impact.jpg) |

| 八大生物质能力轮盘与战术 HUD |
| :---: |
| ![能力轮盘 HUD](docs/media/power_wheel.jpg) |

---

## 核心特性

- **高机动立体跑酷（静态 15 态节点 FSM + `AnimationTree` 分层动画）**
  - 冲刺（`Shift`）、自动翻越街车与障碍、冲刺加成与空中预蓄力超级跳（`Space`）、垂直爬墙与 90° 外转角绕行/屋顶下墙/定向蹬墙跳/自动翻顶、俯冲拉升式空中滑翔、多段空中冲刺以及按落差缩放的重落地冲击波。
  - 内置防晕 3D 调校：中心常驻锚点、相机严格零横滚（Roll=0）、温和 FOV 增量以及一键切换**防晕舒适模式（`F4`）**。
- **八大变形能力、主动攻防与三大终结技**
  - 通过环形**能力轮盘（`Q`）**、数字快捷槽（`1`–`5`）与防御切换（`C`）无缝切换：**拳击（Fists）**、**利爪（Claws）**、**利刃（Blade）**、**重锤（Hammerfist）**、**鞭拳（Whipfist）**、**肌肉强化（Musclemass）**、**护盾（Shield）**与**护甲（Armor）**，均配备专属连段、按住右键蓄力重击与空中技。
  - 支持**护盾主动格挡（`Alt`）**正面 90% 减伤、人肉盾牌与蓄力投掷碰撞伤、本地真顿帧（Hitstop）、轻量 7 骨布娃娃、临界质量槽，以及**三大终结技**（**Groundspike Graveyard 地刺墓场** / **Tendril Barrage 触须弹幕** / **Critical Pain 极痛射线**，`X` 切换、`F` 释放）。
- **潜行吞噬、伪装嫁祸与警戒博弈闭环**
  - 抓举/人肉盾牌/投掷（`E`）与潜行/战斗吞噬（`R`）回复生命并吸收伪装身份，一键切换**伪装（`V`）**、对附近**宙斯盾特遣部（Aegis Division）**单位发动**嫁祸（Patsy，`T`）**、切换**热成像/感染视觉（`G`）**，规避**病毒检测门**与**宙斯盾特遣部警戒/打击小队**失联搜索围剿，并通过全城高价值目标重建 12 节点**记忆神经网络（Memory Web）**。
- **NavMesh 驱动的多阵营动态新曼哈顿**
  - 主场景为物理渲染校准后的白昼新曼哈顿开放街区（`scenes/manhattan_slice.tscn`），配备 `ReflectionProbe` + SSR、旧沥青微湿反射、绿/黄/红区大气与警戒联动、3 阶段可破坏感染巢穴与军事基地，以及动态民用交通车流。
  - 全域烘焙 `NavigationRegion3D` 寻路，涵盖平民、感染者（平民/防化服）、**可垂直爬墙追击的猎手（Hunter Brawler）**，以及具备战术协同的**宙斯盾特遣部**步兵/重装/指挥官。
- **军用载具劫持、脚本化主线与成长体系**
  - 可通过常规、伪装登车或 18 米鞭拳空中钩索劫持并驾驶 **Aegis 主战坦克（Aegis MBT）**、**Aegis 八轮步战车（Aegis IFV）**与 **Aegis 武装直升机（Aegis Gunship）**（`E` / `H` 劫持登机、`Ctrl` 控制直升机下降，具备弹药门控、对象池弹药与 4 阶段战损）。
  - 内置 5 段脚本化主线任务（终章含三阶段 **Apex Strain** Boss 战）、4 座可世界触发的支线挑战信标、18 项真实生效的能力升级（`U`）、统一战术菜单主题与持久化世界存档系统（`SaveSystem` Autoload）。
- **6 总线动态音频、无头自动化验收与可复现 CC0 管线**
  - 6 总线音频架构（`Master`、`SFX_Player`、`SFX_World`、`Ambience`、`Music`、`UI_Radio`）配合动态自适应战斗配乐与 40 份母带级立体声 `.wav` 音效。
  - 一条命令 `bash tools/verify.sh` 自动完成资源导入、全脚本语法校验、主场景无头启动与 **17 套自动化测试套件**（含静态 IP 零泄露审计）。
  - `tools/remodel_assets/` 提供无头 Blender（`bpy`）与 Python DSP 兜底构建管线，并支持经 `assets/dropin/` 热替换 Tier-0 外部高精度 3D/动捕资产（详见 [docs/DROPIN_GUIDE.md](docs/DROPIN_GUIDE.md)）。

---

## 按键操作

| 功能 | 按键 |
| --- | --- |
| 移动 | `W` `A` `S` `D` |
| 视角旋转 | 鼠标（`Esc` 切换鼠标锁定/释放） |
| 冲刺 / 垂直爬墙 | `Shift` |
| 跳跃 / 蓄力跳 / 空中滑翔 | `Space` |
| 轻攻击 / 重攻击（按住右键蓄力） | `鼠标左键` / `鼠标右键` |
| 护盾主动格挡 | `Alt` |
| 目标锁定 | `Tab` / `鼠标中键` |
| 能力轮盘 | `Q` |
| 快速切换能力槽 | `1` `2` `3` `4` `5` |
| 切换防御形态（护盾/护甲） | `C` |
| 释放终结技（Devastator） | `F` |
| 切换终结技（地刺 / 触须弹幕 / 极痛射线） | `X` |
| 抓举 / 人肉盾牌 / 蓄力投掷 | `E` |
| 吞噬吸收（潜行 / 战斗） | `R` |
| 切换伪装 | `V` |
| 嫁祸目标（Patsy） | `T` |
| 劫持 / 上下载具 | `E` / `H` |
| 直升机下降 | `Ctrl` |
| 切换视觉模式（热成像 / 感染视觉） | `G` |
| 打开升级菜单 | `U` |
| 打开记忆神经网络 | `M` |
| 暂停菜单 | `P` |
| 切换调试遥测 HUD | `F3` |
| 切换防晕舒适模式 | `F4` |

---

## 快速开始

### 环境要求

- **Godot 4.8（Forward+）** — 可通过 [mise](https://mise.jdx.dev/) 一键安装，或直接从 [Godot 4.8 官方发布页](https://github.com/godotengine/godot/releases/tag/4.8-stable) 下载。

### 方式一：使用 `mise`（跨平台推荐）

```bash
git clone https://github.com/sleepyhead-Zzz/blacklight.git
cd blacklight
mise install
mise exec -- godot --path .
```

### 方式二：使用本地 Godot 4.8

```bash
git clone https://github.com/sleepyhead-Zzz/blacklight.git
cd blacklight
godot --path .
```

也可直接在 Godot 4.8 编辑器中打开 `project.godot` 并按 **F5** 运行。

---

## 自动化测试与截屏验证

运行完整无头验收门禁（资源导入 + 全量 GDScript 语法检查 + 主场景无头启动 + 17 套测试套件）：

```bash
bash tools/verify.sh
```

如需指定自定义 Godot 可执行文件路径：

```bash
GODOT_BIN=/path/to/godot bash tools/verify.sh
```

窗口化 15 场景全量自动截屏验证（输出 `.tmp/frame_*.png`）：

```bash
godot --path . --windowed --resolution 1280x720 -- --capture-batch=all
```

---

## 架构概览

本项目遵循严格的解耦工程规范（详见 [AGENTS.md](AGENTS.md)）：

- **静态节点式状态机（FSM）**：角色移动与战斗状态拆分在 `scripts/player/states/*.gd` 并静态编排进 `scenes/player.tscn`，避免单体脚本膨胀。
- **全局事件总线与 Autoload**：跨模块通信与持久化统一通过 `EventBus`（`scripts/core/event_bus.gd`）、`GameState`（`scripts/core/game_state.gd`）与 `SaveSystem`（`scripts/core/save_manager.gd`）路由。
- **数据驱动**：移动参数、能力配置、实体属性、任务、升级、记忆档案与城区设置均通过 `resources/` 下 `.tres` 资源文件驱动。
- **渲染与物理分离**：建筑统一采用规整 `BoxShape3D` `StaticBody3D` 碰撞外壳，严禁将复杂视觉网格直接烘焙凹凸碰撞体。

### 物理碰撞层定义

| 层级 | 位掩码 | 名称 | 用途 |
| :---: | :---: | --- | --- |
| 1 | 1 | `World` | 地面、建筑与环境静态碰撞 |
| 2 | 2 | `Player` | 主角胶囊体 |
| 3 | 4 | `Enemy` | 敌对单位与 NPC |
| 4 | 8 | `PlayerHitbox` | 主角攻击与冲击波判定 |
| 5 | 16 | `EnemyHitbox` | 敌人攻击与投射物判定 |
| 6 | 32 | `Throwable` | 可抓举/投掷物体 |

### 目录结构

```text
blacklight/
├── assets/          # CC0/MIT 3D 模型、PBR 贴图、HDRI、音效、dropin 插槽与授权清单
├── docs/            # 产品愿景、实证审计、审美圣经、外挂资产指南、Godot 避坑与领域 Spec
├── resources/       # 数据驱动 .tres 配置（能力、实体、任务、升级、记忆神经网络等）
├── scenes/          # 白昼新曼哈顿主场景、实体、载具、UI 与特效场景
├── scripts/         # EventBus/FSM、主角、战斗、潜行、AI、载具、世界与 UI 脚本
├── shaders/         # 白昼曼哈顿、视差室内立面、雾霾大气与生物质自定义着色器
├── tests/           # 无头测试运行器与 17 套自动化测试套件
└── tools/           # verify.sh、CC0 拉取器与无头 Blender/Python 资产构建脚本
```

---

## 延伸文档

- [docs/README.md](docs/README.md) — 设计与工程文档总索引及按需阅读路由
- [docs/00_VISION_AND_SCOPE.md](docs/00_VISION_AND_SCOPE.md) — 产品愿景、垂直切片边界、IP 脱敏词表与 L0–L3 成熟度标准
- [docs/01_PARITY_AUDIT_AND_ROADMAP.md](docs/01_PARITY_AUDIT_AND_ROADMAP.md) — Wave 1–6 全系统实证审计矩阵与 P0–P4 路线图
- [docs/ART_BIBLE.md](docs/ART_BIBLE.md) — 全系统 AAA 视觉标尺、物理渲染校准与审美黑名单
- [docs/DROPIN_GUIDE.md](docs/DROPIN_GUIDE.md) — 外部高精度 3D/动捕/音频资产清单与 `assets/dropin/` 接驳规范
- [docs/GODOT_PITFALLS.md](docs/GODOT_PITFALLS.md) — Godot 4.8 着色器、骨骼、导出与性能实战避坑库
- [assets/LICENSES.md](assets/LICENSES.md) — 第三方与重制资产完整溯源和许可说明
- [CONTRIBUTING.md](CONTRIBUTING.md) — 贡献指南与 PR 验收清单

---

## 开源许可与资产溯源

- **项目源代码**（`scripts/`、`shaders/`、`scenes/`、`resources/`、`tests/`、`tools/`）：采用 **[MIT 许可证](LICENSE)**。
- **项目自制资产**（生物质武器、模块化纽约建筑、程序化军用/民用载具、程序化贴图与 DSP 音效）：以 **CC0 1.0 Universal（公有领域）** 发布。
- **第三方开源资产**（Poly Haven、Blender 官方基础人体网格、Quaternius 动作库、AmbientCG、OpenGameArt、Three.js 示例模型）：均已核验为 **CC0 1.0** 或 **MIT** 许可，完整来源详见 [assets/LICENSES.md](assets/LICENSES.md)。

---

## 免责声明

**Blacklight** 为独立、非商业性质的开源技术研究与致敬作品，使用 Godot 4.8 与原创代码及 CC0/MIT 公开资产从零构建。本项目**与 Activision Publishing, Inc. 或 Radical Entertainment 没有任何隶属、授权或赞助关系**；*Prototype* 及相关名称均为其各自所有者的商标。
