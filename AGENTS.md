# Blacklight — 项目工程铁律（AGENTS.md）

本项目采用「Spec-Driven + 微切片 + 自动化与实机截屏双验收闭环」使用 Godot 4.8 (GDScript) 构建高还原 3D 动作垂直切片。以下铁律不可违反：

## 1. Spec-Driven 路由与防假完成（开工必读）
- **按领域读 Spec**：动工前按 [docs/README.md](docs/README.md) 路由表读取对应 [docs/specs/](docs/specs/01_MOVEMENT_AND_CAMERA.md) 规格书；涉及愿景边界或命名先查 [docs/00_VISION_AND_SCOPE.md](docs/00_VISION_AND_SCOPE.md)，涉及排期与当前短板先查 [docs/01_PARITY_AUDIT_AND_ROADMAP.md](docs/01_PARITY_AUDIT_AND_ROADMAP.md)。
- **L0–L3 诚实定级**：严禁把仅过无头单测的 L1 逻辑骨架冒充 L3 交付；每个切片验收通过后必须同步回写 `docs/01_PARITY_AUDIT_AND_ROADMAP.md` 状态与实机证据。
- **IP 脱敏红线**：机制术语 1:1 对标原版，但所有新增剧情、人物、阵营、地名与 UI 文案须遵循 `docs/00_VISION_AND_SCOPE.md` 原创脱敏词表，禁止继续新增遗留原版专有名词。

## 2. 架构与解耦
- **严格节点式 FSM**：角色与 AI 状态分别拆分在 `scripts/player/states/*.gd` 与 `scripts/ai/states/*.gd`，严禁向 `player.gd` 堆砌巨型状态分支；主角状态静态编排进 `scenes/player.tscn`。
- **全局事件总线通信**：跨模块通信强制通过 Autoload `EventBus`（`scripts/core/event_bus.gd`），禁止脆弱相对路径（如 `get_node("../../...")`）；导出安全的资源发现禁用 `DirAccess` 扫 `res://` `.tres`。
- **数据驱动**：所有移动、相机、武器、AI、区域、升级与任务参数须经 `@export` 或 `resources/*.tres` 配置并确保 100% 运行时消费，严禁写死魔法数字或遗留未读死字段。

## 3. 物理与场景规范
- **碰撞层写死表**（已在 `project.godot` 同步命名，严禁私改）：
  - Layer 1 (`bit 1`): `World` ｜ Layer 2 (`bit 2`): `Player` ｜ Layer 3 (`bit 4`): `Enemy`
  - Layer 4 (`bit 8`): `PlayerHitbox` ｜ Layer 5 (`bit 16`): `EnemyHitbox` ｜ Layer 6 (`bit 32`): `Throwable`
- **视觉与碰撞分离**：建筑碰撞体一律用规整 `BoxShape3D`（`StaticBody3D`），禁止从渲染网格生成凹凸碰撞体；`VisualRoot` 与装饰子树严格零碰撞体。
- **参考隔离**：`_references/` 为只读参考目录（已 `.gitignore`），严禁将参考代码混入主工程。

## 4. 验收门禁（每次改动必过）
- 任何代码或场景改动后，**必须**运行 `bash tools/verify.sh`（import + 全脚本语法检查 + 无头主场景启动 + 全量自动化测试）全绿通过才允许汇报完成。
- 涉及视觉、光照、Shader、角色、载具、VFX 或 UI 改动时，额外执行窗口截屏并核验 `.tmp/frame_*.png`：
  ```bash
  mise exec -- godot --path . --windowed --resolution 1280x720 -- --capture-batch=all
  ```

## 5. 美术审美与资产防跑偏红线（视觉改动必读）
- **开工必读**：先读 [docs/ART_BIBLE.md](docs/ART_BIBLE.md) 与 [docs/GODOT_PITFALLS.md](docs/GODOT_PITFALLS.md)（严守沥青线性反照率 `0.06–0.11`、`ReflectionProbe`、150m 精装密度与热成像白名单）。
- **对照原版自审**：交付视觉任务前，用 `read_file` 同步对照 `docs/references/` 原版参考图与本次 `--capture` 实机图，逐条排查 `docs/ART_BIBLE.md` 审美黑名单；命中任一项当场返工。
- **极致视觉资产红线**：停止用脚本程序化硬拼低模英雄资产；优先接入 `assets/dropin/` 高精度 PBR 模型与动捕（见 [docs/DROPIN_GUIDE.md](docs/DROPIN_GUIDE.md)），缺关键 3D 资产时直接对照清单提示用户补件。
