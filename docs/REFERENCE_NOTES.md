# 开源参考架构与物理调研笔记（REFERENCE_NOTES.md）

本笔记基于对 `_references/` 下两个开源 Godot 仓库的只读源码分析，总结值得借鉴的架构/数学模式以及当前阶段需要果断舍弃的复杂度（严禁将参考代码直接混入主工程）。

---

## 1. `Souls-Like-Controller`（节点拆分与解耦参考）

核心参考脚本：`scenes/player/player.tscn`、`scripts/player.gd`、`scripts/camaramotion.gd`、`scripts/player/player_lock_on.gd`、`scripts/player/player_ladder.gd`。

### 值得借鉴
1. **单入口确定性物理更新**：由 `Player (CharacterBody3D)` 统一驱动物理帧更新顺序，避免多个子脚本各自在 `_physics_process` 抢写 `velocity` 或重复调用 `move_and_slide()`。
2. **相机水平投影移动 + 视觉节点独立转向**：
   - 将相机 `-basis.z` 与 `basis.x` 投影到水平面后归一化合成世界移动方向；
   - 仅旋转视觉子节点（本项目为 `BodyPivot`）而非旋转 `CharacterBody3D` 根，使相机臂与角色朝向彻底解耦。
3. **标准第三人称防穿墙相机树**：`CameraPivot (Yaw/Pitch)` → `SpringArm3D`（Mask 排除主角层，仅检测 `World`）→ `Camera3D`，支持自由切换鼠标锁定状态。
4. **空中惯性与跌落峰值冲击记录**：空中水平控制使用低加速度 `move_toward` 保留惯性；记录下落峰值速度与空中时长，适合直接服务于 Slice 1.3 的砸地冲击波威力分级。

### 当前阶段舍弃
1. **布尔标志位森林（Boolean Soup）**：原仓在 `player.gd` 中堆砌了十余个并行布尔值（`is_rolling` / `is_attacking` / `is_hard_landing` 等）与巨型 `if/elif` 链；本项目强制改为**节点式 FSM**（`scripts/player/states/*.gd`）。
2. **重型 AnimationTree / VRM / Root Motion 耦合**：白盒验证阶段保持零动画树、纯胶囊体与物理驱动。
3. **非本阶段业务系统**：锁定、武器连段、背包/消耗品、固定 1D 梯子系统均延后或不引入。

---

## 2. `project-white-deer`（墙面射线、攀爬与滑翔数学参考）

核心参考脚本：`characters/player.tscn`、`characters/player.gd`、`kob_physics.gd`、`project.godot`。

### 值得借鉴
1. **墙面切平面投影（Slice 1.2 核心）**：
   - 以 `Plane(-facing)` 为墙面切平面，计算 `wall_up = plane.project(Vector3.UP).normalized()`、`wall_right = facing.cross(wall_up)`，把 WASD 2D 输入稳定映射到任意朝向的墙面。
2. **多射线法线平均与防误触手感参数（Slice 1.2 核心）**：
   - 通过前向主射线保持贴墙距离（`hit_pos + (self - hit_pos).normalized() * radius`），辅以偏移斜射线提前探测外转角；
   - 法线平滑插值避免朝向抖动，并设置防误触顶墙延迟（~0.25–0.33s）与蹬墙脱离后的重吸冷却（~0.5–0.7s）。
3. **四步折线射线顶边翻越（Ledge Mantle，Slice 1.2）**：
   - 前射命墙 → 退开法线向上射确认头顶净空 → 向墙内水平射确认翻越通道 → 向下射找站立面并校验坡度角（`< 54°`）。
4. **滑翔动量继承基线（Slice 1.3）**：
   - 钳制最大下落速度（缓降）+ 有方向输入时低加速度水平转向 + 无输入时保留原有水平动量（天然衔接冲刺/蹬墙跳接滑翔）；后续可在此基线上叠加《虐杀原形》风格俯仰滑翔。
5. **白盒调试可读性**：实时 HUD 遥测 + 地面投影指示对 3D 动作手感调参价值极高。

### 当前阶段舍弃
1. **手写全射线碰撞器 `KobPhysics.move_actor`**：放弃原仓绕开 `CharacterBody3D` 的手写碰撞挤出逻辑，坚持使用 Godot 原生 `CharacterBody3D + move_and_slide()`，仅借鉴其攀爬/翻越射线查询数学。
2. **Q/E 键盘旋转相机 + 手写相机防穿墙射线**：直接使用 Godot 原生鼠标自由视角 + `SpringArm3D`。
3. **560 行单体脚本**：避免把移动、攀爬、滑翔、调试塞进同一个文件。

---

## 3. 对本项目 Slice 1.1 → 1.3 的直接映射

- **Slice 1.1（当前）**：落地 `Player (CharacterBody3D)` + `BodyPivot`（胶囊、朝前指示块、胸/脚双 `-Z` `RayCast3D`，Mask 仅 Layer 1 `World`）+ `CameraPivot/SpringArm3D` + 4 状态节点式 FSM（`Idle` / `Move` / `Jump` / `Fall`）+ `EventBus` 驱动的硬核 Debug HUD。
- **Slice 1.2**：基于胸/脚双射线（以及按需补充的 `intersect_ray` 顶边四步检测）接入 `SprintState` / 蓄力跳 / `WallRunState` / 顶边翻越，复用切平面投影与重吸冷却机制。
- **Slice 1.3**：先落地动量继承缓降滑翔基线与高空砸地冲击波，结合跌落峰值速度计算冲击强度。
