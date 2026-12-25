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

**Blacklight** 是一个基于 **Godot 4.8（GDScript / Forward+）** 从零构建的开源 3D 开放世界动作游戏垂直切片，完整实现了高机动垂直跑酷、生物质武器变形战斗、潜行吞噬与伪装警戒闭环、多阵营城市混战、军用载具劫持驾驶、任务与升级成长，以及全自动化无头测试与可复现的 CC0 资产重构管线。

### 实机展示

| 高空滑翔与曼哈顿天际线 | 重落地与黑曜石地刺特效 |
| :---: | :---: |
| ![高空滑翔](docs/media/aerial_glide.jpg) | ![重落地地刺](docs/media/groundspike_impact.jpg) |

| 八大生物质能力轮盘与战术 HUD |
| :---: |
| ![能力轮盘 HUD](docs/media/power_wheel.jpg) |

---

## 核心特性

- **高机动立体跑酷（严格节点式 FSM）**
  - 冲刺（`Shift`）、蓄力超级跳（`Space`）、垂直爬墙与顶边自动翻越/蹬墙跳、空中滑翔、多段空中冲刺与按落差缩放的重落地冲击波。
  - 内置防晕 3D 调校：中心常驻锚点、相机严格零横滚（Roll=0）、温和 FOV 增量以及一键切换**防晕舒适模式（`F4`）**。
- **八大变形能力与终结技**
  - 通过环形**能力轮盘（`Q`）**、数字快捷槽（`1`–`5`）与防御切换（`C`）自由切换：**拳击（Fists）**、**利爪（Claws）**、**利刃（Blade）**、**重锤（Hammerfist）**、**鞭拳（Whipfist）**、**肌肉强化（Musclemass）**、**护盾（Shield）**与**护甲（Armor）**。
  - 支持打击顿帧（Hitstop）、临界质量槽与**地刺大招（Devastator，`F`）**。
- **吞噬伪装、视觉模式与警戒升级**
  - 抓举/投掷（`E`）与吞噬吸收（`R`）回复生命并获取伪装身份，一键切换**伪装（`V`）**、**热成像/感染视觉（`G`）**，应对**病毒检测门**与**黑守卫警戒/打击小队**围剿，并解锁 12 节点**阴谋之网（Web of Intrigue）**。
- **动态多阵营曼哈顿街区**
  - 主场景为白昼写实曼哈顿开放街区（`scenes/manhattan_slice.tscn`），支持绿/黄/红区大气动态切换、感染巢穴、军事基地与车流系统，并保留雨后黄昏操场场景（`scenes/gym_movement.tscn`，按 `F6` 实时热切换）。
  - 包含平民、感染者（平民/防化服）、猎手、黑守卫步兵/重装/指挥官等多阵营自治 AI。
- **军用载具劫持与成长闭环**
  - 可劫持并驾驶**坦克**、**装甲运兵车（APC）**与**武装直升机**（`E` / `H`）。
  - 内置 5 个主线任务、随机支线事件、18 项能力升级（`M`）与存档/读档系统（`SaveManager`）。
- **无头自动化验收与可复现 CC0 资产管线**
  - 一条命令 `bash tools/verify.sh` 自动完成资源导入、全脚本语法校验、主场景无头启动与 **17 套自动化测试套件**。
  - `tools/remodel_assets/` 提供基于无头 Blender（`bpy`）与 Python DSP 的脚本化管线，可从已核验的 CC0 源资产可复现构建骨骼角色、武器、模块化纽约建筑、载具、道具与 40 个母带级立体声 `.wav` 音效。

---

## 按键操作

| 功能 | 按键 |
| --- | --- |
| 移动 | `W` `A` `S` `D` |
| 视角旋转 | 鼠标（`Esc` 切换鼠标锁定/释放） |
| 冲刺 / 垂直爬墙 | `Shift` |
| 跳跃 / 蓄力跳 / 空中滑翔 | `Space` |
| 轻攻击 / 重攻击 | `鼠标左键` / `鼠标右键` |
| 目标锁定 | `Tab` / `鼠标中键` |
| 能力轮盘 | `Q` |
| 快速切换能力槽 | `1` `2` `3` `4` `5` |
| 切换防御形态（护盾/护甲） | `C` |
| 释放终结技（Devastator） | `F` |
| 抓举 / 投掷 | `E` |
| 吞噬吸收 | `R` |
| 切换伪装 | `V` |
| 劫持/上下载具 | `E` / `H` |
| 切换视觉模式（热成像/感染视觉） | `G` |
| 打开升级菜单 | `M` |
| 暂停菜单 | `P` |
| 切换调试遥测 HUD | `F3` |
| 切换防晕舒适模式 | `F4` |
| 热切换白昼/雨夜场景 | `F6` |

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

窗口化自动截屏验证（输出 `.tmp/frame_check.png` 与 `.tmp/frame_state.json`）：

```bash
godot --path . --windowed --resolution 1280x720 -- --capture
```

---

## 架构概览

本项目遵循严格的解耦工程规范（详见 [AGENTS.md](AGENTS.md)）：

- **节点式状态机（FSM）**：角色移动与动作状态拆分在 `scripts/player/states/*.gd`，避免单体脚本膨胀。
- **全局事件总线**：跨模块通信统一通过 Autoload `EventBus`（`scripts/core/event_bus.gd`）与 `GameState`（`scripts/core/game_state.gd`）。
- **数据驱动**：移动参数、能力配置、实体属性、任务、升级与城区设置均通过 `resources/` 下 `.tres` 资源文件驱动。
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
├── assets/          # CC0/MIT 3D 模型、PBR 贴图、HDRI、音效与授权清单
├── docs/            # 审美圣经、Godot 踩坑笔记、切片规划与展示图
├── resources/       # 数据驱动 .tres 配置（能力、实体、任务、升级等）
├── scenes/          # 白昼曼哈顿主场景、雨夜操场、实体、载具、UI 与特效场景
├── scripts/         # EventBus/FSM、主角、战斗、潜行、AI、载具、世界与 UI 脚本
├── shaders/         # 白昼曼哈顿、视差室内立面、雾霾大气与生物质自定义着色器
├── tests/           # 无头测试运行器与 17 套自动化测试套件
└── tools/           # verify.sh、CC0 拉取器与无头 Blender/Python 资产构建脚本
```

---

## 延伸文档

- [docs/README.md](docs/README.md) — 设计与工程文档总索引及按需阅读路由
- [docs/00_VISION_AND_SCOPE.md](docs/00_VISION_AND_SCOPE.md) — 产品愿景、垂直切片边界、IP 脱敏词表与 L0–L3 成熟度标准
- [docs/01_PARITY_AUDIT_AND_ROADMAP.md](docs/01_PARITY_AUDIT_AND_ROADMAP.md) — v0.4.0 全量实证差距审计矩阵与 P0–P4 精修路线图
- [docs/ART_BIBLE.md](docs/ART_BIBLE.md) — 全系统 AAA 视觉标尺、物理渲染校准与审美黑名单
- [docs/DROPIN_GUIDE.md](docs/DROPIN_GUIDE.md) — 外部高精度 3D/动捕/音频资产清单与 `assets/dropin/` 接驳规范
- [docs/GODOT_PITFALLS.md](docs/GODOT_PITFALLS.md) — Godot 4.8 着色器、骨骼、导出与性能实战避坑库
- [assets/LICENSES.md](assets/LICENSES.md) — 第三方与重制资产完整溯源和许可说明
- [CONTRIBUTING.md](CONTRIBUTING.md) — 贡献指南与 PR 验收清单

---

## 开源许可与资产溯源

- **项目源代码**（`scripts/`、`shaders/`、`scenes/`、`resources/`、`tests/`、`tools/`）：采用 **[MIT 许可证](LICENSE)**。
- **项目自制资产**（生物质武器、模块化纽约建筑、程序化贴图与 DSP 音效）：以 **CC0 1.0 Universal（公有领域）** 发布。
- **第三方开源资产**（Poly Haven、Blender 官方基础人体网格、Quaternius 动作库、AmbientCG、OpenGameArt、Three.js 示例模型）：均已核验为 **CC0 1.0** 或 **MIT** 许可，完整来源详见 [assets/LICENSES.md](assets/LICENSES.md)。

---

## 免责声明

**Blacklight** 为独立、非商业性质的开源技术研究与致敬作品，使用 Godot 4.8 与原创代码及 CC0/MIT 公开资产从零构建。本项目**与 Activision Publishing, Inc. 或 Radical Entertainment 没有任何隶属、授权或赞助关系**；*Prototype* 及相关名称均为其各自所有者的商标。
