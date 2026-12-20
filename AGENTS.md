# Blacklight — 项目工程铁律（AGENTS.md）

本项目采用「Spec-Driven + 微切片 + 自动化自检闭环」方式使用 Godot 4.8 (GDScript) 构建 3D 动作垂直切片。以下铁律不可违反：

## 1. 架构与解耦
- **严格节点式 FSM**：所有角色移动与动作状态必须拆分在 `scripts/player/states/*.gd`，严禁将状态机分支逻辑堆砌进 `scripts/player/player.gd`。
- **全局事件总线通信**：跨模块通信强制通过 Autoload `EventBus`（`scripts/core/event_bus.gd`）的信号完成，禁止使用脆弱的硬编码相对路径（如 `get_node("../../...")`）。
- **数据驱动**：所有移动速度、加速度、重力、相机灵敏度、弹簧臂与射线参数必须通过 `@export` 或 `Resource`（`resources/*.tres`）配置，禁止在脚本中写死魔法数字。

## 2. 物理与场景规范
- **碰撞层写死表**（已在 `project.godot` 同步命名，严禁私改）：
  - Layer 1 (`bit 1`): `World`（地面、建筑与环境静态碰撞）
  - Layer 2 (`bit 2`): `Player`（主角胶囊体）
  - Layer 3 (`bit 4`): `Enemy`（敌人）
  - Layer 4 (`bit 8`): `PlayerHitbox`（主角攻击判定）
  - Layer 5 (`bit 16`): `EnemyHitbox`（敌人攻击判定）
  - Layer 6 (`bit 32`): `Throwable`（可抓举投掷物体）
- **视觉网格与物理碰撞分离**：建筑碰撞体一律使用规整 `BoxShape3D`（`StaticBody3D`），禁止直接从复杂渲染网格生成凹凸碰撞体。

## 3. 目录与参考隔离
- `scenes/` 存放场景；`scripts/core/` 存放 EventBus 与 FSM 基类；`scripts/player/` 与 `scripts/player/states/` 存放主角与状态；`resources/` 存放 `.tres` 调优配置；`tests/` 存放无头自动测试；`tools/` 存放 CLI 工具。
- `_references/` 为只读开源参考目录（已加入 `.gitignore`），严禁将参考仓库代码直接混入主工程。

## 4. 验收门禁（每次改动必过）
- 任何代码或场景改动后，**必须**运行 `bash tools/verify.sh`（包含资源导入、全脚本语法检查、无头主场景启动、无头物理/FSM 自动测试）且全部通过后，才允许汇报完成。
- 涉及视觉或场景布局改动时，额外运行 `--capture` 截屏并核验 `.tmp/frame_check.png` 与 `.tmp/frame_state.json`：
  ```bash
  mise exec -- godot --path . --windowed --resolution 1280x720 -- --capture
  ```

## 5. 美术审美与资产防跑偏红线（视觉改动必读）
- **开工必读**：改动任何场景、材质、Shader、灯光、角色或 VFX 前，必须先读 [docs/ART_BIBLE.md](docs/ART_BIBLE.md) 与 [docs/GODOT_PITFALLS.md](docs/GODOT_PITFALLS.md)。
- **对照原版自审**：汇报视觉任务完成前，若 `docs/references/` 内有参考截图，**必须**用 `read_file` 同步对照原版图与本次实机 `--capture` 图，并逐项排查 `docs/ART_BIBLE.md` 审美黑名单（严禁黑夜霓虹、角色衣服发红光、塑料红锥子、方块粒子、窄巷方盒楼）；命中任一项必须当场返工。
- **资产边界红线**：人形主角、写实车辆与复杂纽约楼群严禁用 `BoxMesh`/`SphereMesh` 硬拼或拿科幻甲兵凑合；优先检测 `assets/dropin/`（见 [docs/DROPIN_GUIDE.md](docs/DROPIN_GUIDE.md)）或 CC0 真模型，仍缺关键 3D 资产时直接给出简洁下载指引让用户补件。
