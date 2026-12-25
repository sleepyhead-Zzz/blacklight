# Spec 01 — 立体跑酷、物理手感与防晕相机（01_MOVEMENT_AND_CAMERA）

> 所属领域：`scripts/player/player.gd`、`scripts/player/player_movement_config.gd`、`scripts/player/states/{idle,move,sprint,jump,charge_jump,fall,wall_sprint,glide,air_dash,ground_pound}_state.gd`、`resources/*_player_movement.tres`。

---

## 1. 设计意图与原版手感标杆

《虐杀原形 1》最不可替代的第一分钟体验，就是**“无视城市重力的捕食者自由度”**：
- 玩家按住冲刺（`Shift`）时，主角像野兽般压低重心提速，遇到轿车、护栏、路障或杂兵时**毫不减速地单手撑越/跨跃（Auto-Vault）**；
- 冲刺途中可提前长按跳跃（`Space`）进入**蓄力缓冲**，甚至在空中下落最后半秒就开始按住 `Space`，落地瞬间弹射出 15 米以上超级跳，且**助跑速度越快，起跳弧线越舒展高远**；
- 正面撞向任意摩天楼墙面时，顺滑吸附进入**垂直全向爬墙（Wall-Run）**，可沿墙斜向跑动、绕过建筑 90° 外转角不掉墙、从楼顶边缘向下贴墙奔跑、随时沿相机/方向键指定角度**蹬墙大跳（Wall-Kick）**，冲到楼顶自动触发干脆的**顶边翻越（Ledge Mantle）**；
- 高空展开**滑翔（Glide）**时身体舒展前倾，允许通过俯冲积蓄速度再抬头拉升（Dive-to-Climb 抬升转换），期间可穿插 2–3 段爆发**空中冲刺（Air Dash）**重定方向，最终衔接俯冲**重落地砸地（Ground Pound）**轰碎柏油路并震飞周围杂兵与车辆。
- **相机哲学**：舒展、稳定、永不眩晕——高空与高速时自动拉开呼吸感，严格锁定零横滚（`Roll = 0°`），保留 `F4` 防晕舒适模式，不因激烈动作让玩家头晕。

---

## 2. 核心机制、状态机与数值/帧窗口契约

### 2.1 跑酷移动状态机流转

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Move : WASD > 0.1
    Move --> Idle : 速度归零
    Move --> Sprint : 按住 Shift
    Sprint --> Move : 松开 Shift
    Idle --> ChargeJump : 按住 Space > 0.12s
    Move --> ChargeJump : 按住 Space > 0.12s
    Sprint --> ChargeJump : 按住 Space > 0.12s
    Idle --> Jump : 短按 Space
    Move --> Jump : 短按 Space
    Sprint --> Jump : 短按 Space / Auto-Vault 越障
    ChargeJump --> Jump : 松开 Space 或满蓄力释放
    Jump --> Fall : vy <= 0
    Sprint --> WallSprint : 胸/脚射线命墙且速度达标
    Jump --> WallSprint : 按住 Shift + 胸/脚射线命墙
    Fall --> WallSprint : 按住 Shift + 胸/脚射线命墙
    WallSprint --> Jump : Wall-Kick（按相机/输入角）或 Ledge Mantle
    WallSprint --> Fall : 松开 Shift 或耗尽贴墙条件
    Jump --> Glide : 空中高度 >= 1.5m 触发滑翔
    Fall --> Glide : 空中高度 >= 1.5m 触发滑翔
    Glide --> AirDash : 触发空冲（有剩余次数）
    Jump --> AirDash : 触发空冲（有剩余次数）
    Fall --> AirDash : 触发空冲（有剩余次数）
    AirDash --> Glide : 维持滑翔态
    AirDash --> Fall : 空冲结束
    Jump --> GroundPound : 空中重击/俯冲砸地
    Fall --> GroundPound : 空中重击/俯冲砸地
    Glide --> GroundPound : 空中重击/俯冲砸地
    GroundPound --> Idle : 落地冲击波 + 恢复帧
    Fall --> Idle : 落地（含重落地分级冲击波）
    Fall --> ChargeJump : 空中预蓄力落地瞬间直出超级跳
```

### 2.2 关键机制与数学契约

| 子系统 | 目标规格与物理/数学规则 | 基准参数（配置于 `.tres`） |
| :--- | :--- | :--- |
| **地面移动与冲刺** | 相机水平投影合成移动方向；仅旋转 `BodyPivot` 保持相机与身体解耦；冲刺支持闪避取消（Dodge-Cancel，`0.20s` 无敌帧 + `20 m/s` 突进）。 | `move_speed = 7.5 m/s`、`sprint_speed = 18.0 m/s`（升级上限 `21.6`）、`ground_accel = 42`、`turn_speed = 12` |
| **全层自动越障（Auto-Vault）** | 冲刺中脚部射线命中低矮障碍且头部上方净空（`<= 1.35m`）时自动单手撑越，**射线掩码必须同时检测 Layer 1（`World`）+ Layer 6（`Throwable`/街车）+ 矮体 Layer 3（`Enemy`）**；保留 `>= 90%` 前向动量并播专属越障动作（严禁直接丢进普通 `JumpState`）。 | `vault_max_height = 1.35m`、`vault_forward_boost = 15.0 m/s`、`vault_up_boost = 7.5 m/s`、`vault_duration = 0.24s` |
| **蓄力超级跳（Charge Jump）** | 支持地面蓄力与**空中预蓄力缓冲**（下落最后 `0.6s` 按住 `Space` 提前蓄力，着地瞬间释放直接跳出）；起跳高度按 `charge_ratio` 非线性递增，并叠加**冲刺助跑系数**（满速冲刺蓄力跳比原地高 `+15%`、水平初速继承 `100%`）。 | `normal_jump = 2.0m`、`max_charge_jump = 15.0m`（冲刺满蓄 `17.2m`）、`max_charge_time = 0.75s`、`coyote = 0.12s`、`jump_buffer = 0.14s` |
| **垂直全向爬墙（Wall-Run）** | 1. **切平面投影**：以 `Plane(-wall_normal)` 投影构建 `wall_up` 与 `wall_right`，支持垂直向上与斜向跑墙。<br>2. **最低吸附速度**：地面起跑需 `speed >= 4.0 m/s` 或空中按住 `Shift` 才吸墙，杜绝贴墙静止时误粘墙。<br>3. **90° 外转角绕行**：胸射线失靶时，发射斜向/侧向探角射线探测相邻垂直墙面，命中则平滑插值法线绕角续跑（0.18s 过渡），不突然掉墙。<br>4. **楼顶下墙（Wall-Descent）**：按住 `Shift` 冲出屋顶边缘时，脚下回折射线探测外立面可顺滑转入向下贴墙疾跑。<br>5. **顶边四步翻越（Ledge Mantle）**：前射命墙 → 退开法线上射净空 → 向墙内平射通道 → 下射站立面（坡度 `< 54°`）。<br>6. **定向蹬墙跳（Wall-Kick）**：按玩家当前 WASD/相机方向与墙法线的合成方向起跳（不再永远死板垂直法线弹飞）。 | `climb_speed = 18.0 m/s`、`stick_speed = 4.5`、`wall_ray_length = 1.15m`、`reattach_cd = 0.25s`、`ledge_topout = (8.5 fwd, 11.5 up, 0.28s)` |
| **空中滑翔与空冲（Glide & Air Dash）** | 支持配置切换“单击切换”或“按住滑翔”模式（默认兼顾键鼠舒适度）；下落俯冲（`pitch < -18°`）积蓄俯冲动能，**拉高视角抬头时允许将俯冲超速按能量守恒转换回短时平飞/微抬升（Dive-to-Climb Flare）**；空冲默认 2 次（升级 3 次），空冲结束平滑保留动量回归滑翔。 | `glide_base = 19.0`、`glide_max = 26.0`、`min_height = 1.5m`、`air_dash = 28.0 -> 20.5 m/s (0.18s)`、`max_bank = 28°` |
| **重落地与俯冲砸地（Heavy Land & Ground Pound）** | 自由落体速度超过阈值自动触发分级重落地冲击波（仅压震与尘爆）；空中重击主动进入 `GroundPoundState`（短暂蜷身蓄势 `0.08s` → `36 m/s` 垂直俯冲 → 落地按落差缩放半径/伤害/击飞，重锤形态享受 `1.35x` 毁伤加成）。 | `heavy_land_thresh = 18.0..40.0 m/s`、`gp_radius = 7.5m`、`gp_damage = 75`、`gp_ap = 0.80` |
| **舒展防晕相机（Camera & Comfort Mode）** | 越肩微偏心/中心舒展第三人称，带指数跟随阻尼与非对称 `SpringArm3D` 防穿墙回弹（拉近快 `20`、回退缓 `6`）；高速与高空温和外拉视野；**严格锁死 `rotation.z = 0.0`（零 Roll）**；`F4` 舒适模式冻结动态 FOV、关闭锁敌自动偏航并压低震屏至 `0.3x`；中心常驻低干扰防晕锚点。 | `spring_length = 6.2m`、`pivot_height = 1.68m`、`initial_pitch = -7.5°`、`base_fov = 78°`、`sprint_fov = 83°`（增量 `<= +5°`）、`mouse_sens = 0.0018` |

---

## 3. 场景节点、信号与资源接口

- **主角场景树契约（`scenes/player.tscn`）**：
  - `Player (CharacterBody3D)`：Layer 2 (`Player`)，Mask 1 (`World`)；胶囊碰撞 `r = 0.4m, h = 1.8m`。
  - `BodyPivot` → `VisualRoot`（**严禁含任何碰撞体**；`GlideState`/`WallSprintState` 负责 `VisualRoot` 姿态倾斜，`PlayerVisualController` 仅操作 `ModelSlot` 与骨骼动画，退态须平滑插值而非 1 帧硬切）。
  - `BodyPivot/WallRayChest` & `WallRayFoot`（+ 规划新增 `WallRayCornerL/R`、`VaultRayLow/High`、`LedgeDownRay`）。
  - `CameraPivot` → `SpringArm3D`（Mask 仅 Layer 1）→ `Camera3D`。
  - `StateMachine`：所有 15 个状态节点统一静态编排进 `player.tscn`，**消除 `player.gd` 运行时动态拼装状态与调用私有 `_register_states()` 的坏味道**。
- **核心资源**：`resources/manhattan_player_movement.tres`（主场景）与 `resources/default_player_movement.tres`（旧测试操场），所有魔法数字（含越障高度、转角探测距离、闪避窗）统一收口进 `PlayerMovementConfig`。
- **EventBus 信号**：`player_state_changed`、`player_telemetry_updated`、`comfort_mode_toggled`、`player_heavy_landed`、`camera_shake_requested`。

---

## 4. 视听与动画联动要求

| 动作节点 | 目标动画与身体姿态 | 镜头 / VFX / SFX 联动 |
| :--- | :--- | :--- |
| 疾跑 & 急停 | 强前倾压低重心疾跑循环 + 转弯身体自然内倾 + 急停滑步刹车动作（经 `AnimationTree` 混合防滑步） | 温和 `+5°` FOV + 脚下柏油扬尘微粒 + 速度驱动低频风噪与实感脚步 Foley |
| 自动越障 | 单手撑车顶/护栏跨跃（Vault）短片段（`0.24s`） | 轻微镜头前推顿感 + 金属/手掌拍击闷响 |
| 蓄力跳 | 下蹲蓄力压低脊柱 + 脚下微尘聚拢 → 弹射舒展升空 | 蓄力期微拉近镜头，松手瞬间微扩 FOV + 柏油震裂尘圈 + 低频破空轰鸣 |
| 垂直爬墙 | 四肢高频抓踏立面动作，绕外转角时顺滑侧倾过渡，顶边翻越接单手撑沿翻滚 | 脚底碎屑与微弱暗灰气流（零霓虹红线），玻璃/砖墙差异化抓踏声 |
| 滑翔 & 空冲 | **精修滑翔姿态**：双臂向两侧微后舒展、双腿修长向后伸直微曲（严禁当前 `frame_glide.png` 中双腿向上蜷折的僵硬姿势）；空冲瞬间身体前刺爆发 | 暗灰+极淡深红破风空气流丝 + 强风呼啸循环 + 空冲瞬间爆音 |
| 重落地 / 砸地 | 三点落地砸拳姿势（单膝跪地、拳砸柏油、另臂后扬） | 物理水泥裂坑 Decal（`cull_mask=2`）+ 滚滚暖灰白水泥尘爆 + 写实碎混凝土飞石 + 低频地震冲击波 + 按落差缩放震屏 |

---

## 5. v0.4.0 实机现状与差距拆解（基于源码与实机截屏审计）

1. **当前总体定级：`L2`（地面/墙面/滑翔/相机核心闭环跑通，但多项原版关键微手感与动画融合缺失）**。
2. **源码实测缺口清单**：
   - **Auto-Vault 仅测 Layer 1**（`scripts/player/player.gd` `can_vault_low_obstacle`）：无法翻越街车与可抛掷物（Layer 6）或敌人（Layer 3），且直接跳入普通 `JumpState` 无越障动作。
   - **Wall-Run 缺外转角与下墙**（`scripts/player/states/wall_sprint_state.gd`）：`wall_sprint_min_speed = 0.0` 允许原地静止粘墙；胸/脚双射线一离墙角立刻掉落 `FallState`；墙跳始终垂直 `_wall_normal` 无视玩家输入；退出时调用 `reset_visual_pose()` 造成 1 帧视角/模型硬跳。
   - **Charge Jump 缺空中预蓄力与助跑加成**（`charge_jump_state.gd`、`fall_state.gd`）：空中提前按住 `Space` 落地后从 `0.0` 重头蓄力，且冲刺蓄力跳与原地蓄力跳高度完全一样。
   - **Glide 缺俯冲转抬升（Dive-to-Climb）且姿态僵硬**：`frame_glide.png` 实测角色双腿向上折起，缺乏原版 `alex_mercer_glide.jpg` 的修长俯冲气场。
   - **双处写入 `jump_buffer_timer` 与死字段**：`player.gd:180,265` 重复写缓冲计时器；`PlayerMovementConfig.jump_velocity = 9.5` 为无用死字段。
   - **单一 `AnimationPlayer` 导致普遍滑步**：`player_visual_controller.gd` 通过粗暴缩放 `speed_scale` 播放跑步，加速、转向、爬墙、停步均有明显滑步。

---

## 6. L2 → L3 验收标准

### 自动化无头测试（`tests/suites/`）
- [ ] `Auto-Vault` 测试：冲刺面对 Layer 1 矮墙 **与 Layer 6 静止街车** 均能触发越障并保持水平速度 `>= 85%`。
- [ ] `ChargeJump` 测试：下落末段按住 `Space` 落地 1 帧内即具备预蓄力进度；满速冲刺满蓄力跳顶点高度显著高于原地满蓄力跳（`>= +12%`）。
- [ ] `WallSprint` 测试：贴墙绕过 90° 建筑外转角保持在 `WallSprintState` 不掉落；按斜向输入蹬墙跳速度矢量偏离纯法线方向；静止贴墙不误触发爬墙。
- [ ] `Glide` 测试：俯冲加速后再抬头拉升，垂直下落率较稳定滑翔显著降低并延长滞空距离。
- [ ] `Camera` 与防晕测试：任意状态组合下 `abs(camera.rotation.z) < 0.0001`；`F4` 舒适模式下动态 FOV 增量 `== 0`、震屏衰减 `0.3x`；退出爬墙/滑翔 `VisualRoot` 旋转单帧跳变 `< 15°`。

### 实机截屏与操作体感核验
- [ ] `frame_glide.png` 对照 `docs/references/alex_mercer_glide.jpg`：双臂舒展、双腿后伸、空气破风流自然、无硬红条。
- [ ] `frame_wall_sprint.png` 对照 `docs/references/street_wallrun.jpg`：抓踏姿态有力、贴墙距离无悬空无穿模。
- [ ] 连续 60 秒实机跑酷（街面冲刺越车 → 蓄力跳 → 爬楼绕角 → 顶边翻越 → 滑翔空冲 → 砸地），零卡墙、零明显滑步、无眩晕感、Apple M1 Pro 稳态 `>= 60 FPS`。
