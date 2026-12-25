# Spec 05 — 军用/民用载具、空中劫持与破坏系统（05_VEHICLES_AND_DESTRUCTION）

> 所属领域：`scripts/vehicles/{vehicle_base,armored_ground_vehicle,attack_helicopter,civilian_traffic_car}.gd`、`scripts/player/states/vehicle_hijack_state.gd`、`scenes/vehicles/*.tscn`、`scenes/props/throwable_*.tscn`。

---

## 1. 设计意图与原版手感标杆

《虐杀原形 1》的载具系统是“暴力接管军事机器”的爽感放大器：
- **多样劫持方式**：
  - 处于 **Aegis 军官/士兵伪装** 且未暴露时，可直接从舱门**和平潜入接管**坦克/APC，不触发警戒；
  - 处于暴露/战斗态时，凌空跃上坦克炮塔或挂上直升机舱门，进入短促有力的**撬盖劫持博弈**（快速连按或蓄力掀盖：选择接管驾驶，或直接按攻击键手撕反应堆/引爆炮塔跳车）；
  - 装备 **Whipfist** 时可在空中或屋顶 `18m` 远距一鞭钩中低空武装直升机，顺着生物质长鞭高速拉近直接**空中劫机**！
- **厚重差异化操控与真实弹药循环**：
  - 主战坦克沉重稳健、原地履带转向、120mm 主炮高爆震屏与机枪清扫；
  - 八轮步战车（APC）高速机动、机炮连射压制步兵与感染群；
  - 武装直升机灵活悬停/侧飞/俯仰倾角、机炮与火箭巢倾泻、地狱火导弹真实锁敌追踪；
  - 所有武器遵守**真实弹药计数与装填/过热节奏**（严禁无限空弹夹白嫖）。
- **多阶段战损与物理爆破**：载具血量按 `>50% 完好 → 25–50% 机身冒灰黑烟 + 火花 → <25% 机身起火预警倒计时 → 0% 剧烈殉爆（炮塔/旋翼飞散 + 冲击波掀飞周围民用轿车与杂兵 + 焦黑燃烧残骸在 18s 后渐隐清理）`。

---

## 2. 核心机制、载具参数与破坏契约

### 2.1 四类载具核心参数与武器契约

| 载具类型 | HP / 护甲 | 机动特性 | 主武器（LMB） | 副武器（RMB） | 劫持方式 | 殉爆威力 |
| :--- | :---: | :--- | :--- | :--- | :--- | :---: |
| **Aegis 主战坦克**（`aegis_tank`） | `750 / 0.55` | `12.5 / 6.5 m/s`、原地差速转向、履带防滑 | 120mm 高爆炮（`150` 伤、`6.5m` 溅射、`1.8s` CD、`36` 发真实耗尽） | 同轴机枪（`14` 伤、`0.11s` CD、`300` 发） | 伪装直登 / 撬盖劫持 / 手撕引爆 | `160` 伤 / `11m` |
| **Aegis 八轮步战车**（`aegis_apc`） | `450 / 0.35` | `18.5 / 9.0 m/s`、速度相关前轮转向 | 30mm 链炮（`32` 伤、`2.4m` 溅射、`0.22s` CD、`120` 发） | 顶置机枪（`12` 伤、`0.10s` CD、`360` 发） | 伪装直登 / 撬盖劫持 / 手撕引爆 | `120` 伤 / `9m` |
| **Aegis 武装直升机**（`aegis_heli`） | `520 / 0.25` | 巡航 `28` / 侧飞 `18` / 升降 `14 m/s`、姿态随速度倾斜 | 30mm 机炮 + 火箭弹（`24 / 68` 伤、`400` 发；**修复弹药计数颠倒**） | 锁敌追踪导弹（`165` 伤、`7.2m`、`2.0s` CD、`16` 发、支持锁敌告警与目标框） | 贴近跃机 / **Whipfist 18m 远距钩索劫机** / 手撕尾梁坠机 | 螺旋失控坠毁 + `150` 伤 / `12m` |
| **民用/警用街车**（出租车/轿车/SUV/厢车/警车） | `120 / 0.0` | `12 m/s` 沿车道自动巡航、前向 `7.5m` 让行 | 无 | 无 | 不可驾驶；可抓举过头顶投掷（`95` 伤 / `4.2m`）、可被爆炸冲量掀翻飞出 | `85` 伤 / `6.5m` |

### 2.2 劫持流程与输入规范
```mermaid
stateDiagram-v2
    [*] --> CheckApproach : 按 [E]/[H] 或 Whipfist 钩索
    CheckApproach --> DisguiseBoard : 地面载具 + Aegis 伪装未暴露
    CheckApproach --> WhipReel : 直升机 <= 18m 且装备 Whipfist
    CheckApproach --> LeapApproach : 任意可劫持载具 <= 10m
    WhipReel --> OnHatch : 高速拉近挂附舱门
    LeapApproach --> OnHatch : 0.22s 弧线跃至 HijackSocket
    OnHatch --> RipDestroy : 玩家按攻击键（手撕引爆并向后弹射）
    OnHatch --> Piloting : 撬盖进度条完成（连按或 0.65s 自动完成）
    DisguiseBoard --> Piloting : 直接无缝登车（零警戒增量）
    Piloting --> Eject : 按 [E]/[H] 弹射离车或载具濒爆强制跳车
    Eject --> [*]
```
- **移除硬编码按键**：彻底删除 `vehicle_hijack_state.gd:273` 中的 `Input.is_key_pressed(KEY_CTRL)`，改用 `project.godot` 正式 `InputMap` 动作（如 `vehicle_descend`）。
- **严格弹药门控**：每次开火前必须校验 `ammo > 0`；空弹时播放干火咔哒声并提示 `NO AMMO`（同时修复 `AttackHelicopter` 主/副武器弹药计数互换 Bug）。

### 2.3 多阶段战损、爆炸冲量与残骸回收契约
- **4 级战损状态机**：
  1. `INTACT`（`HP > 50%`）：完整外观。
  2. `DAMAGED`（`25% < HP <= 50%`）：引擎盖/尾部持续冒灰白机械烟 + 偶发火花，移速 `-15%`。
  3. `CRITICAL`（`0% < HP <= 25%`）：持续明火燃烧 + 驾驶舱告警蜂鸣；若玩家正在驾驶给予 `2.5s` 闪烁逃生提示。
  4. `WRECKED`（`HP <= 0`）：触发多层次爆炸 VFX（火球 + 飞散金属碎片 + 高空升腾烟柱 + 地面焦痕 Decal）；对半径内**所有 `RigidBody3D` 以及 `CivilianTrafficCar`（通过显式 `apply_explosion_impulse(vec)` 接口）**施加物理掀飞冲量；焦黑残骸保留 `18s` 后淡出并 `queue_free()`，严禁永久滞留泄漏内存与物理体。
- **弹丸对象池**：废除 `VehicleBase._spawn_ordnance()` 每发子弹现场 `SphereShape3D.new()` / `CylinderMesh.new()` / `StandardMaterial3D.new()` 的堆分配，改为预分配共享 Mesh/Material + 轻量对象池（上限 48 发）。

---

## 3. 场景节点、信号与资源接口

- **载具 GLB 必含标准挂点节点名**（同时约束内部与 `assets/dropin/` 外部高精模型）：
  - 地面装甲车：`TurretYaw`、`GunPitch`、`BarrelMuzzle`、`HijackSocket`、`Wheel_FL/FR/RL/RR`（或履带节点）、`EngineDamageAnchor`。
  - 武装直升机：`MainRotor`、`TailRotor`、`GunPitch`、`BarrelMuzzle`、`HijackSocket`、`EngineDamageAnchor`。
  - 民用街车：`Wheel_*`、`Headlights`（可选）。
- **物理碰撞层**：军用载具主体位于 Layer 3 (`Enemy`) 或驾驶后动态隔离自伤；主角驾驶发出的炮弹走 Layer 4 (`PlayerHitbox`)，敌方载具炮弹走 Layer 5 (`EnemyHitbox`)；民用街车位于 Layer 6 (`Throwable`)。
- **EventBus 信号**：`vehicle_hijacked`、`vehicle_exited`、`vehicle_destroyed`、`sfx_requested`（**严禁**载具开火同时 emit `attack_performed` 导致 `AudioDirector` 误播 `claw_slash`！）。

---

## 4. 视听与动画联动要求

- **写实 3A 载具资产替代程序化方盒**：如 Domain D 审计与 [DROPIN_GUIDE.md](../DROPIN_GUIDE.md) 所述，当前 `build_vehicles.py` 由 129 个倒角方块和 77 个圆柱硬拼，上限极低。目标视觉必须采用真实比例高精度 PBR 军用/民用载具（真实车窗反射、倒角车身、旋转模糊旋翼盘、真实轮毂与炮塔细节）。
- **直升机高速旋翼模糊**：旋翼转速达标时切换半透明动态旋转模糊圆盘（Rotor Blur Disc），消除 `frame_vehicle_heli.png` 中生硬静止长条桨叶观感。
- **燃烧烟柱重写**：彻底替换当前 `burning_wreck_smoke.tscn` 的纯黑不透明球体黑烟，改为垂直升腾、带橙红底火核心与柔和湍流消散的写实烟柱。
- **独立载具音效**：油门转速驱动引擎/旋翼音高动态调制（Pitch Scaling）、坦克重炮低频冲击波、炮塔电机转动声、导弹锁定滴滴警报与金属残骸爆炸。

---

## 5. v0.4.0 实机现状与差距拆解

1. **当前总体定级：`L1.5–L2`（基础驾驶、炮塔瞄准、直升机飞行与贴近劫持可跑通，但视觉硬盒感强、无战损与弹药校验、残骸内存泄漏、缺鞭拳劫机与伪装潜登）**。
2. **源码与截屏实测缺口清单**：
   - **资产硬盒天花板**（`tools/remodel_assets/build_vehicles.py`）：100% 由 `129` 个 `_add_beveled_box` + `77` 个 `_add_cylinder` 程序化拼装（`assets/LICENSES.md` 声称改自 OpenGameArt 源模但脚本实际仅打印了包围盒！）。
   - **弹药永不耗尽 & 直升机计数颠倒**（`armored_ground_vehicle.gd:261`、`attack_helicopter.gd:298,332`）：开火不检查 `ammo > 0`；直升机主炮扣副弹药、导弹扣主弹药。
   - **零战损阶段 & 残骸永不释放**（`vehicle_base.gd` `_destroy_vehicle()`）：死车变炭黑僵立原地，永远留在场景树和 `"vehicle"` 组里泄漏内存。
   - **爆炸掀不动民用轿车**：`VehicleBase` 仅对 `RigidBody3D` 施冲量，但 `CivilianTrafficCar` 是 `CharacterBody3D`。
   - **每次开火误播利爪挥砍音效**（`vehicle_base.gd` + `audio_director.gd:582`）：同时发 `sfx_requested` 和 `attack_performed`，后者落入默认 `&"claw_slash"`！
   - **缺伪装无缝登车、缺鞭拳远距钩索劫机、硬编码 `KEY_CTRL`**（`vehicle_hijack_state.gd:273`）。
   - **每发炮弹现场分配形状与材质**（`vehicle_base.gd:24-44`）。

---

## 6. L2 → L3 验收标准

### 自动化无头测试
- [ ] **弹药与计数契约测试**：坦克/APC/直升机主副武器各自扣减对应弹药，归零后拒绝开火并触发空弹反馈。
- [ ] **4 级战损与残骸回收测试**：血量降至 `45%` / `20%` / `0%` 分别切换 `DAMAGED` / `CRITICAL` / `WRECKED` 视觉节点；摧毁后经过回收周期自动脱离 `"vehicle"` 组并释放。
- [ ] **爆炸掀飞民用轿车测试**：坦克主炮在 `CivilianTrafficCar` 旁引爆后，民用轿车产生明显抛飞位移与损伤。
- [ ] **伪装登车与鞭拳劫机测试**：Aegis 伪装未暴露登坦克不增警戒；装备 `Whipfist` 于 `16m` 处可启动钩索拉近劫持悬停直升机。
- [ ] **开火音效纯净测试**：坦克/APC/直升机开火仅播放对应火炮/机炮/导弹音效，**零** `claw_slash` 触发。

### 实机截屏与操作体感核验
- [ ] `frame_vehicle_heli.png` 与 `frame_military_base.png` 核验：高精 PBR 军车/直升机/出租车无盒拼感、旋翼带动态模糊、燃烧残骸为上升写实烟火柱（零纯黑圆团）。
- [ ] 实机完成一次“鞭拳钩索空中劫持直升机 → 发射导弹轰爆坦克引发连环炸飞街车 → 残血跳机滑翔脱身”高潮片段，帧率稳定 `>= 60 FPS`。
