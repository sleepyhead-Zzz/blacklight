# Blacklight — 切片演进规划（SLICE_PLAN.md）

本项目按可编译、可自动化验证的微切片逐步推进，严禁跨切片提前堆叠未排期功能。

---

## Slice 1.1：白盒测试操场（当前基座）
- **目标**：搭建可玩、可测、可自动截屏的 3D 白盒测试操场与基础角色移动闭环。
- **范围**：
  - 120m × 120m 网格纹理地面 + 8 栋 15m–60m `BoxShape3D` 灰白高楼（Layer 1 `World`）。
  - 胶囊体主角（Layer 2 `Player`）、自由朝向 `BodyPivot` + 朝前指示块、`SpringArm3D` 第三人称防穿墙相机（鼠标视角 + `Esc` 释放/锁定）。
  - 基础节点式 FSM：`IdleState`、`MoveState`、`JumpState`、`FallState`（基于相机水平朝向移动）。
  - 预留胸/脚双 `-Z` `RayCast3D`（Mask 仅 Layer 1），暂不触发爬墙，实时输出到 Debug HUD。
  - 硬核 Debug HUD（`F3` 开关，默认开启）与 `tools/verify.sh` + `--capture` 自检闭环。
- **验收标准**：
  - `bash tools/verify.sh` 全部通过（import + 全脚本 `--check-only` + 无头启动 + `tests/run_tests.gd` 全绿）。
  - `--capture` 输出 `.tmp/frame_check.png`（无黑屏、胶囊稳立地面、高楼与 HUD 清晰）与 `.tmp/frame_state.json`。

---

## Slice 1.2：冲刺 / 蓄力跳 / 垂直爬墙
- **目标**：实现《虐杀原形》标志性的高机动垂直探索手感。
- **范围**：
  - 接入已预留的 `sprint`（`Shift`）输入，新增 `SprintState` 与高速 FOV/相机轻微后拉反馈。
  - 蓄力跳（长按 `Space` 蓄力，依据蓄力曲线提升起跳初速度，支持地面/冲刺衔接）。
  - 利用 Slice 1.1 预留的双前向 `RayCast3D` 实现 `WallRunState` / 垂直爬墙：贴墙法线对齐、墙面向上冲刺、顶边翻越（Ledge Mantle）与蹬墙跳（Wall Kick）。
- **验收标准**：
  - 无头测试覆盖冲刺加速、蓄力跳高度高于普通跳、胸/脚双射线触发垂直爬墙并沿墙上升、离开墙顶正确脱出。
  - 60m 高楼可一气呵成跑上楼顶，无卡墙或穿模。

---

## Slice 1.3：空中滑翔与砸地冲击波
- **目标**：形成「高楼垂直攀爬 → 空中高速滑翔 → 俯冲砸地」的完整立体机动闭环。
- **范围**：
  - 新增 `GlideState`（空中触发低重力滑翔、前向动量维持与俯仰/转向控制、限次空中冲刺可选）。
  - 新增 `GroundPoundState`（高空俯冲加速下落，落地触发径向冲击波范围检测与相机震动反馈，冲击波占位使用 Layer 4 `PlayerHitbox`）。
  - 白盒可击飞方块（Layer 6 `Throwable`）用于直观验证冲击波推力。
- **验收标准**：
  - 无头测试验证滑翔垂直下落速率显著低于自由落体、砸地命中半径内测试刚体产生径向冲量。
  - 视觉截屏验证冲击波扩散特效与 HUD 状态切换清晰可见。

---

## Slice 1.4：防晕 3D 专项调校 + 末世都市尺度/氛围 + 程序化视听与视觉换皮插槽
- **目标**：在进入 Phase 2 战斗前消除 3D 晕动症诱因、消灭高频白盒网格频闪、建立《虐杀原形》冷灰末世都市真实尺度氛围，并落位主角换皮插槽与零依赖程序化视听反馈。
- **范围**：
  - 防晕 3D 参数化调校（全部纳入 `PlayerMovementConfig` / `default_player_movement.tres`）：基准 FOV `78.0`、温和动态 FOV 增量（冲刺 `<= +5.0`、滑翔 `<= +3.0`、空冲 `<= +4.0`）、`CameraPivot` 平滑跟随阻尼、`SpringArm3D` 贴墙回弹阻尼、稳重鼠标灵敏度、相机水平 Roll 严格锁定为 `0`、屏幕中心常驻防晕锚点圆点，以及 `F4` 防晕舒适模式开关（`EventBus.comfort_mode_toggled`，开启时动态 FOV 增量清零并将重落地镜头震动压低 70%）。
  - 末世都市程序化视觉（严禁改动现有 8 栋高楼 `StaticBody3D` 坐标、`BoxShape3D` 尺寸与 Layer 1 碰撞契约）：暗灰哑光柏油路面 Shader（替代 1m 高对比白网格）、8 栋高楼 `3.5m` 层高程序化摩天楼立面 Shader 与纯视觉无碰撞天台女儿墙/空调机组、`WorldEnvironment` 冷灰白昼雾霾与低饱和环境光（保留猩红高对比）。
  - 主角视觉换皮插槽 `BodyPivot/VisualRoot`（无碰撞体）与 `PlayerVisualController`，以暗黑兜帽外套人形剪影替代纯白胶囊，并增加速度驱动的猩红/暗黑程序化生物质拖尾（`BiomassTrail`）。
  - 零依赖程序化音效 `scripts/audio/procedural_audio.gd`（纯 GDScript 内存生成 `AudioStreamWAV`）：速度驱动动态风声、重落地低频轰鸣、空冲破风声，`--headless` 下零报错运行。
  - Debug HUD 标题更新为 `BLACKLIGHT // SLICE 1.4 ATMOSPHERE [F3]` 并补充 `COMFORT [F4] : ON/OFF`。
- **验收标准**：
  - 干净非登录子 Shell 直接运行 `bash tools/verify.sh` 一次全绿通过（保留全部既有 77 项测试并新增碰撞/换皮插槽、防晕 FOV/Roll/`F4` 舒适模式、程序化音效无头断言）。
  - 四组窗口模式截屏（默认、`wall_sprint`、`glide`、`heavy_land`）读图核验通过：无白盒频闪网格、写字楼层高与冷灰雾霾纵深清晰、中心防晕锚点常驻、兜帽人形无穿模陷地、猩红拖尾与冲击波醒目、HUD 清晰无重叠。

---

## Slice 1.5：雨后黄昏曼哈顿次世代视觉复刻（Visual Remaster）
- **目标**：采用混合极限流资产管线（Poly Haven CC0 HDRI/PBR/街景模型 + Three.js MIT 49 骨骼人形 + AI 定制贴图 + Godot 4.8 Forward+ 视差室内映射/SSR/SSAO/体积雾/Bloom），原地将主场景升级为雨后阴霾黄昏曼哈顿垂直切片，严守 8 栋楼物理碰撞契约、`F4` 防晕模式与 60fps 流畅体验。
- **范围**：
  - 资产管线：`tools/fetch_assets.py`（CC0 `modern_evening_street` HDRI、4 套实拍 PBR 贴图、8 种街头道具 glTF、MIT `protagonist_base.glb`）、`tools/process_decal.gd`（碎裂柏油贴花透明羽化与 Sobel 法线）及 `assets/textures/custom/` 定制贴图。
  - 环境光照与着色器：`PanoramaSkyMaterial` + ACES + SSR + SSAO + HDR Bloom + 体积雾；雨后水洼涟漪柏油路面 Shader；真光线投射 3D 视差室内映射（Parallax Interior Mapping）写字楼立面 Shader（4 种建筑风格变体）。
  - 曼哈顿生态（零碰撞体）：`CityVisualBuilder` + `CityVisualConfig`，为 8 栋楼加装檐口/壁柱/木桶水塔/航空警示天线/黑守卫隔离警示大屏；街角布置路障/废车/探照灯/消防栓/井盖蒸汽/细雨与 68 栋 `MultiMeshInstance3D` 远景天际线环。
  - 全骨骼主角与生物质特写：`ModelSlot` 接入 49 骨骼人形、定制皮革+猩红脉络着色器、平滑曲面兜帽/猩红高领/动态风衣下摆、FSM 驱动动画与三点式砸地/滑翔姿态覆盖，以及肩背双臂爆发式暗红有机生物质触须（`BiomassTendrils`）。
  - 五层复合砸地冲击波（碎裂 Decal + HDR 能量波环 + 10 根破土地刺 + 碎石烟尘粒子 + 瞬态红光闪烁）、有机烟雾拖尾 Shader 与精修战术 `DebugHUD`。
- **验收标准**：
  - `bash tools/verify.sh` 全绿通过（保留全部既有测试并新增骨骼/天际线/零碰撞/五层冲击波断言）。
  - 常规 4 组验收截屏与 4 组纯净无 HUD 电影级特写截屏逐张核验通过。

---

## Slice 1.6：白昼写实曼哈顿开放街区（Daylight Manhattan Vertical Slice）
- **目标**：构建独立主场景 `scenes/manhattan_slice.tscn`（400m × 400m 24m 四车道宽阔大道 + 5.5m 人行道 + 十字路口），采用白昼阴晴写实光照与零发光玻璃光学，保留 Slice 1.5 雨夜场景并支持 `F6` 实时热切换。
- **范围**：
  - 资产与载入管线：`manhattan_daylight.hdr`、`day_asphalt` / `nyc_brick` PBR 贴图及 `DropinAssetLoader` 标准化出租车/建筑替换接口。
  - 白昼着色器：`manhattan_day_asphalt.gdshader`（干爽粗粝柏油路面 `roughness 0.68..0.92`、双黄线/四车道虚线/斑马线/停线/井盖）、`manhattan_day_facade.gdshader`（4 种 NYC 建筑风格、严格 `EMISSION = 0`、天空 Fresnel 反射 + 遮蔽视差室内深浅）、`manhattan_day_skyline.gdshader`（雾化蓝灰远景天际线）。
  - 城市与街景（零额外碰撞）：`ManhattanCityConfig` / `ManhattanCityBuilder` 生成 16 栋 1–3 层退台式 NYC 建筑（`BoxShape3D` 物理外壳）、商铺遮阳棚、铸铁逃生梯、女儿墙、木桶水塔、人行道行道树、交通灯龙门架、消防栓/垃圾桶/防撞柱、外侧车道 8 辆 NYC 黄色出租车与 88 栋双环远景天际线。
  - 独立配置与入口：`resources/manhattan_player_movement.tres`（`camera_spring_length = 6.2`、`camera_pivot_height = 1.68`、`camera_initial_pitch_deg = -7.5`）、`ManhattanController`（支持 `default`/`rooftop`/`wall_sprint`/`glide`/`heavy_land` 五组截屏与 `--benchmark-fps`）、`F6` 双场景切换、`DebugHUD` 标题更新及 `project.godot` 主场景切换。
- **验收标准**：
  - `bash tools/verify.sh` 全部通过，且五组白昼截屏与 FPS 基准验证达标。

---

## Slice 2.1：武器变形与打击顿帧
- **目标**：建立近战战斗手感基座与模块化武器形态切换。
- **范围**：
  - 武器形态切换状态/组件（如利爪 / 拳锤白盒变形网格 + 参数 Resource 切换）。
  - 攻击连段状态（`AttackState`），按动画/时间窗口开启与关闭 Layer 4 `PlayerHitbox`，命中 Layer 3 `Enemy` 木桩触发受击反馈。
  - 打击顿帧（Hitstop，通过局部时间缩放或状态冻结计时器实现，不破坏相机流畅度）与受击击退/伤害事件走 `EventBus`。
- **验收标准**：
  - 无头测试验证攻击判定窗口仅在有效帧开启、单次挥击对同一目标仅结算一次伤害、命中触发顿帧与 `EventBus` 战斗信号。
  - 手动试玩可清晰感受形态切换、连击节奏与打击顿帧反馈。
