# Blacklight Slice 1.6 —《虐杀原形 1》1:1 白昼曼哈顿舒展重构与真资产接驳计划

> 本文档是**完全自闭环**的跨会话执行蓝图。新会话可直接依据本文件零上下文开工，无需读取旧聊天记录。

---

## 1. 背景复盘：为什么 Slice 1.5 视觉未达标 & 已对齐的 4 项决策

### Slice 1.5 实际问题（用户实机试玩反馈）
1. **光照与气氛跑偏**：压成黑夜霓虹 + 探照灯死白光斑 + 发光 `RED ZONE` 大屏，背离了《虐杀原形 1》（2009）经典的**通透冷灰白昼阴晴曼哈顿**。
2. **主角失真**：底层 `assets/characters/protagonist_base.glb`（Three.js `Soldier.glb`）是科幻重甲兵，叠加球壳兜帽与发光红脉络后像“发红光岩浆人”，既不像朴素黑皮衣+灰卫衣的 Alex Mercer，动作也僵硬。
3. **空间与建筑缺乏“舒展度”**：`scenes/gym_movement.tscn` 受制于旧测试坐标，8 栋平板方盒挤在 `120m × 120m` 窄巷里；远景 68 栋纯盒子挂黄格灯像乐高积木，缺乏宽阔纽约大道与阶梯退台（Setback）摩天楼的呼吸感。
4. **特效廉价感**：重落地 10 根发光红锥子与激光红波纹圈塑料感过强，缺少原作写实的**水泥碎裂坑洞 + 灰白混凝土尘爆 + 物理飞石**质感。

### 已与用户确认的 4 项核心决策（`/grill-me` 结论）
1. **引擎保持 Godot 4.8 Forward+（Apple M1 Pro）**：硬件性能远超 2009 年 PS3/X360《虐杀原形 1》（Slice 1.5 全开 SSR+SSAO+体积雾稳态实测 `118.0 FPS`），问题在资产与美术方向，不在引擎。
2. **两步走半自动 1:1 路线**：
   - **Phase 1**：立刻重做正宗《虐杀原形 1》**冷灰白昼阴晴曼哈顿中城大道**、洗白主角、物理水泥尘爆与舒展镜头，并预埋 `assets/dropin/` 自动热替换管线。
   - **Phase 2**：若 `assets/dropin/` 已存在用户按 [DROPIN_GUIDE.md](file:///Users/sleepyhead/Code/blacklight/docs/DROPIN_GUIDE.md) 放入的真模型/动画（`hero.{glb,fbx}`、`animations/*.{glb,fbx}`、`taxi.{glb,fbx}`、`buildings/*.{glb,fbx}`），立即自动挂载、骨骼对齐并接入流畅跑酷动画！
3. **双场景共存策略**：**完整保留 `scenes/gym_movement.tscn` 及其 8 栋楼物理契约与全部 110 项自动化测试**（零破坏）；新建宽阔 **400m × 400m `scenes/manhattan_slice.tscn`** 并设为 `run/main_scene`（运行时按 `F6` 自由互切）。
4. **视觉标杆**：**《虐杀原形 1》经典冷灰白昼/阴晴曼哈顿**——高远灰蓝薄云天空 + 自然室外阳光与空气雾透视 + 24m 宽四车道大道（建筑间 **35m 开阔间距**）+ 阶梯退台纽约楼群/防火梯/雨棚/行道树/黄出租车 + **平时零发光**的哑光黑皮衣灰卫衣主角 + **写实水泥尘爆物理砸地**。

---

## 2. 不可破坏的工程铁律与当前仓基线

### 既有基线
- **引擎**：Godot `4.8-stable` (`mise exec -- godot`)，渲染器 `Forward Plus`。
- **门禁**：`bash tools/verify.sh` 当前为 **110 passed, 0 failed**（`27` 个脚本严格 `--check-only` 通过）。
- **已缓存 CC0 资产（可复用）**：
  - `assets/textures/pbr/asphalt/`、`assets/textures/pbr/sidewalk/`、`assets/textures/pbr/concrete/`、`assets/textures/pbr/leather/`
  - `assets/textures/custom/crater_decal_albedo.png`、`assets/textures/custom/crater_decal_normal.png`、`assets/textures/custom/office_interior_atlas.png`
  - `assets/models/props/`（`concrete_road_barrier`、`fire_hydrant`、`metal_trash_can` 等）
  - `assets/characters/protagonist_base.glb`（49 骨骼 Mixamo 人形，仅作未放入 `assets/dropin/hero.*` 时的回退底座）
- **红线约束（来自 `AGENTS.md`）**：
  - 严禁修改物理碰撞层：`1=World`, `2=Player`, `3=Enemy`, `4=PlayerHitbox`, `5=EnemyHitbox`, `6=Throwable`。
  - 严格节点式 FSM（`scripts/player/states/*.gd`），跨模块通信一律走 `EventBus` Autoload，参数一律 `@export` 或 `Resource`。
  - 建筑碰撞体一律使用规整 `BoxShape3D`（`StaticBody3D`, Layer 1），视觉构件与物理碰撞严格分离。
  - `Player/BodyPivot/VisualRoot` 子树与所有环境装饰子树严禁含任何 `CollisionShape3D` / `CollisionObject3D`。
  - 严禁触碰 `_references/` 目录；严禁私自安装宿主机包（`pip`/`brew`）；**保持 `scenes/gym_movement.tscn` 的 8 栋楼与 110 项测试 100% 绿灯**。
  - `BiomassTrail` 保持 `top_level = true`、`global_transform == Transform3D.IDENTITY` 与 `_points` 采样契约；`DebugHUD` 保持 `F3` 开关与 `COMFORT [F4] : ON/OFF` 文本；`ComfortReticle` 常驻；`F4` 防晕舒适模式（零相机 Roll、动态 FOV 上限）全场景生效。

---

## 3. 分切片执行蓝图（Slices 1.6-A ～ 1.6-D）

### 架构总览

```mermaid
flowchart LR
    subgraph DropIn["assets/dropin/ (自动热替换槽位)"]
        H["hero.glb / hero.fbx"]
        A["animations/*.fbx|.glb"]
        T["taxi.glb / taxi.fbx"]
        B["buildings/*.glb|.fbx"]
    end

    subgraph Slice16["scenes/manhattan_slice.tscn (新默认主场景)"]
        SKY["白昼薄云 HDRI<br/>kloofendal_28d_misty_puresky<br/>+ 自然日光 + 大气远雾"]
        AVE["400m×400m 中城大道<br/>24m 四车道 + 5.5m 人行道<br/>(35m 建筑间距)"]
        BLD["16 栋三段式退台纽约楼<br/>Brick/Limestone/Concrete/Glass<br/>+ 雨棚/防火梯/水塔/行道树"]
        SKYL["88 栋大气透视远景天际线<br/>冷灰蓝空气雾融合"]
        HERO["零发光写实主角 + 6.2m 舒展镜头"]
        VFX["水泥裂坑 + 灰白尘爆 + 碎石 + 淡灰气浪"]
    end

    H & A --> HERO
    T --> AVE
    B --> BLD
```

---

### Slice 1.6-A：白昼 CC0 素材拉取与 `DropinAssetLoader` 自动接驳管线

1. **[MODIFY] `tools/fetch_assets.py`**
   - 保持幂等（不删除旧资产），增补已验证存在的 Poly Haven CC0 白昼资产：
     - `kloofendal_28d_misty_puresky` (`d["hdri"]["2k"]["hdr"]["url"]`) → `assets/hdri/manhattan_daylight.hdr`
     - `clean_asphalt` (1K `Diffuse`, `nor_gl`, `Rough`) → `assets/textures/pbr/day_asphalt/{albedo,normal,roughness}.jpg`
     - `brick_wall_005` (1K `Diffuse`, `nor_gl`, `Rough`) → `assets/textures/pbr/nyc_brick/{albedo,normal,roughness}.jpg`
   - 同步更新 `assets/LICENSES.md` 记录上述 3 项新增 CC0 资产。
   - 执行 `python3 tools/fetch_assets.py` 并运行 `mise exec -- godot --headless --path . --import`。

2. **[NEW] `scripts/core/dropin_asset_loader.gd` (`class_name DropinAssetLoader`)**
   - 纯静态/无状态辅助类，自动扫描 `res://assets/dropin/`（全部操作对空目录安全回退 `null` / `[]`）：
     - `find_dropin_file(base_name: String) -> String`：按 `.glb`, `.gltf`, `.fbx` 顺序检查 `res://assets/dropin/<base_name>.<ext>`。
     - `load_normalized_scene(res_path: String, target_height: float) -> Node3D`：实例化并递归剥离全部 `CollisionShape3D` / `CollisionObject3D`，按可视化 AABB 等比缩放到 `target_height` 并把脚底/轮底对齐到局部 `y = 0.0`。
     - `load_hero_instance(target_height: float = 1.80) -> Node3D`：探测 `hero.{glb,gltf,fbx}`。
     - `load_extra_animations(anim_player: AnimationPlayer) -> int`：扫描 `res://assets/dropin/animations/` 下全部 `.glb`/`.gltf`/`.fbx` 文件，按文件名关键字映射至标准名（`idle`→`Idle`, `walk`→`Walk`, `run`/`sprint`→`Run`, `jump`→`Jump`, `fall`→`Fall`, `land`→`Land`, `wall`→`WallRun`）并拷贝动画轨至 `anim_player` 动画库（为 `Idle`/`Walk`/`Run`/`WallRun` 设 `LOOP_LINEAR`）。
     - `load_taxi_instance(target_height: float = 1.50) -> Node3D`：探测 `taxi.{glb,gltf,fbx}`。
     - `list_dropin_buildings() -> PackedStringArray`：列出 `res://assets/dropin/buildings/` 下所有 `.glb`/`.gltf`/`.fbx`。
   - **重要**：执行新会话时先 `ls -la assets/dropin assets/dropin/animations assets/dropin/buildings`。如果用户已经放入文件，则在 Phase 1 完成后立刻核验导入结果、骨骼朝向（确保背向相机面朝 `-Z`）、身高对齐与动画混合（即一并完成 Phase 2）！

---

### Slice 1.6-B：正宗《虐杀原形 1》白昼写实材质、主角洗白与物理水泥尘爆特效

1. **[NEW] `shaders/manhattan_day_asphalt.gdshader`**
   - 适配 **24m 宽四车道曼哈顿大道**（`road_half_width = 12.0`）与 `5.5m` 宽人行道：
     - 采样 `day_asphalt` PBR（干燥微尘中浅灰沥青，tinted `vec3(0.72, 0.73, 0.76)`）与 `concrete_pavement_02` 暖灰人行道方砖（带 `4m` 扩展缝与路沿阴影 AO）。
     - 彻底移除黑夜深色油膜水洼与死白探照灯高光（粗糙度控制在自然干燥/微湿区间 `0.68–0.92`）。
     - 绘制清晰克制的纽约大道标线：中央双黄实线、左右四车道白色虚线、宽大白色斑马线、停止线、轮胎压痕微暗化及井盖细节，带距离衰减防高速频闪。

2. **[NEW] `shaders/manhattan_day_facade.gdshader`**
   - 4 套白昼纽约经典建筑风格（`facade_style` `0..3`）：
     - `0`: 经典纽约战前红棕砖公寓（接入 `brick_wall_005` PBR）
     - `1`: 米白石灰岩 Art Deco 办公楼（接入 `concrete_panels` PBR，暖灰石材）
     - `2`: 冷灰现代混凝土写字楼（接入 `concrete_panels` PBR，冷灰）
     - `3`: 蓝灰幕墙玻璃金融塔（宽幅玻璃 + 金属竖挺）
   - **白昼玻璃光学逻辑（关键！消除“大白天亮黄灯”违和感）**：
     - 玻璃以高菲涅尔天空反射（冷灰蓝白昼环境反射，低粗糙度 `0.06–0.12`，高 `SPECULAR`/`METALLIC`）+ 暗灰低对比百叶窗/室内微弱视差景深为主。
     - **彻底关闭白昼高亮黄/白自发光窗户**（`EMISSION = vec3(0.0)`，仅保留极微弱深室内层次），让自然日光阴影与窗台凹陷压边主导立面立体感！
     - 保留 Slice 1.5 修复好的防负 `t_hit` 射线守卫：
       ```glsl
       float tx = (abs(rd.x) > 0.0001) ? ((rd.x > 0.0 ? (1.0 - pane_uv.x) : -pane_uv.x) / rd.x) : 10000.0;
       float ty = (abs(rd.y) > 0.0001) ? ((rd.y > 0.0 ? (1.0 - pane_uv.y) : -pane_uv.y) / rd.y) : 10000.0;
       float tz = room_depth / rd.z;
       ```

3. **[NEW] `shaders/manhattan_day_skyline.gdshader`**
   - 远景天际线**白昼大气透视着色器**：彻底取消黑夜发光黄格！
   - 仅用克制的低对比冷灰蓝建筑剪影 + 稀疏暗窗纹理，在片段阶段按相机距离 `smoothstep(130.0, 460.0, dist)` 自然混入白昼地平线雾霾色 `Color(0.68, 0.73, 0.79)`，营造真实曼哈顿远景层次。

4. **[MODIFY] `shaders/blacklight_suit.gdshader`、`scripts/player/player_visual_controller.gd`、`scripts/vfx/biomass_tendrils.gd`**
   - **彻底洗白“发光岩浆人”**：
     - `blacklight_suit.gdshader`：默认 `biomass_intensity = 0.0`（零自发光！）；将服装重着色为写实**哑光炭黑皮夹克 + 浅灰连帽卫衣内搭 + 深蓝灰牛仔裤 + 磨损深棕黑靴**；去掉亮红脊柱条纹与发光领圈；保留极其克制的自然布料/皮革法线细节。
     - `player_visual_controller.gd`：
       - 启动时先调用 `DropinAssetLoader.load_hero_instance(1.80)`；若存在真主角模型，替换 `ModelSlot` 下默认的 `ProtagonistRig`（注意保留外部真模型自身高质量 PBR 贴图，**绝不要强行覆写 `blacklight_suit.gdshader`！**）；再调用 `DropinAssetLoader.load_extra_animations(_anim_player)` 注入全部外部跑酷动作。
       - 仅在回退到内置 `ProtagonistRig` 时应用洗白后的哑光皮衣 Shader，并**移除夸张的球壳大帽子（`SphereMesh`）**，改为紧贴颈肩、简洁利落的暗灰卫衣连帽领口，避免像科幻太空头盔。
       - 保持 `mixamorig:Hips` 风衣下摆 `+X` 向后飘扬修正（保留 Slice 1.5 回归断言通过）。
       - **注意**：`PlayerVisualController` 严禁覆写 `VisualRoot` 自身变换（归 `GlideState` 与 `WallSprintState` 所有）。
     - `biomass_tendrils.gd`：日常 `Idle` / `Move` / `Sprint` / `WallSprint` / `Glide` 均收敛为 `0.0`（**平时不顶着红刺满街跑！**），仅在 `AirDashState` 或极端 `HeavyLand` 瞬间克制闪现 `0.25s` 暗黑红生物质残影（兼容 `showcase` 手动覆盖接口）。

5. **[MODIFY] `scripts/vfx/landing_shockwave.gd`、`shaders/shockwave_ring.gdshader`、`shaders/biomass_trail.gdshader`**
   - **重落地从“霓虹激光锥”彻底改为“写实物理水泥尘爆”**：
     - 保留 `LandingShockwave` 所有节点名（`CraterDecal`, `OuterRing`, `InnerRing`, `BiomassSpikes`, `DebrisParticles`, `DustParticles`, `ImpactFlash`）及 `setup(max_radius, duration, impact_ratio, comfort_scale)` 契约，确保既有测试 **100% 兼容**。
     - `BiomassSpikes`（`10` 个子网格）：**取消发光红锥子材质**，改造成贴近裂坑边缘的低矮**不规则哑光暗灰混凝土/沥青翻起碎块**（`StandardMaterial3D` 灰黑粗糙混凝土 `roughness = 0.92`，零自发光！）。
     - `shockwave_ring.gdshader`：改造成**半透明白昼灰白空气冲击尘浪**（保持无 `atan` 接缝的连续单位圆噪声采样！），零霓虹红光。
     - `DustParticles`：放大并加密为**滚滚日光暖灰白色混凝土烟尘爆团**（`amount = 42`，使用已验证正确的 `Gradient` 柔边径向贴图）。
     - `DebrisParticles`：高速飞溅的**深灰/浅灰大小不一混凝土碎块**，带重力反弹感。
     - `CraterDecal`：保留 `cull_mask = 2`（只投射 `FloorMesh` `layers = 3`，不染鞋子和车辆！）。
     - `ImpactFlash`：压低为极克制的微弱地面灰白尘散反光（`1.2 * _impact_ratio * _comfort_scale`，保留 `F4` 舒适模式 `0.3x` 衰减测试断言！）。
   - `biomass_trail.gdshader`：收敛为克制半透明的**烟灰+极暗绯红高速破风残影**（像原版疾跑/滑翔时的空气残流，不再像激光红带），柔边火星同步改为暗灰碎风/克制微粒。

---

### Slice 1.6-C：宽阔 400m×400m 曼哈顿中城大道主场景与舒展镜头

1. **[NEW] `resources/manhattan_player_movement.tres`**
   - 基于 `default_player_movement.tres` 复制并专调“原版舒展感”镜头参数（不影响旧测试场）：
     - `camera_spring_length = 6.2`（拉远 24%，人物、宽阔大道、行道树与摩天楼冠舒展同框）
     - `camera_pivot_height = 1.68`
     - `camera_initial_pitch_deg = -7.5`（略低平视仰角，抬头即见高远云天与阶梯楼冠）
     - 保留防晕上限：`base_fov = 78.0`, `sprint_fov = 83.0`, `glide_fov_offset = 3.0`, `air_dash_fov_offset = 4.0`, `camera_shake_max_roll_deg = 0.0`。

2. **[NEW] `scripts/gym/manhattan_city_config.gd` & `resources/manhattan_city_config.tres`**
   - 数据驱动参数：大道半宽 `12.0m`（24m 四车道）、人行道宽 `5.5m`（建筑立面间距 **35m**）、远景天际线数量 `88`（`145m–480m`）、行道树密度、街灯间距、黄出租车数量。

3. **[NEW] `scripts/gym/manhattan_city_builder.gd`**
   - 动态生成（或增强）**零冗余物理**的写实白昼曼哈顿街区：
     - **16 栋三段式阶梯退台（Setback）纽约建筑群**（放在 `$Buildings` 节点下，每一层退台都是独立干净的 `StaticBody3D` + `BoxShape3D` on Layer 1 `World`，方便玩家**分段爬上裙楼露台、中层平台和 86m 塔顶**！）：
       - 覆盖经典红棕砖公寓（`16m–28m`）、Art Deco 石灰岩阶梯塔楼（`44m–86m`）、冷灰混凝土写字楼（`32m–58m`）、蓝灰幕墙金融塔（`54m–78m`）。
       - 若 `DropinAssetLoader.list_dropin_buildings()` 非空，自动替换近景建筑视觉网格并剥离碰撞体（仍保留规整 `BoxShape3D` 碰撞契约）。
     - **纽约街景立体构件（全部严格零碰撞体）**：
       - 深绿/酒红底层商铺遮阳雨棚（Awning）、黑色铁艺**之字形外挂防火梯（Fire Escape）**、凸出石材腰线与女儿墙压顶、木桶水塔（NYC Water Tower）与屋顶楼梯间。
       - 5.5m 宽人行道：成排**纽约行道树**（方形树池 + 树干 + 多层次自然绿树冠，白昼写实与尺度感核心！）、经典纽约灰绿色交通信号灯架与白天熄灭的金属路灯杆、消防栓、路边垃圾桶、街角护柱。
       - **纽约黄色出租车**（沿外侧车道停放 6–8 辆，绝不堵中央 `x ∈ [-6, 6]` 主冲刺线）：优先加载 `assets/dropin/taxi.*`，缺省时构建干净写实比例的四门黄出租车组合网格（车身/车窗/车顶 TAXI 灯牌/车轮，严禁再放黑灰帆布包！）。
     - **88 栋阶梯式远景天际线（`EnvironmentDress/DistantSkyline`）**：双环 `MultiMeshInstance3D`（`145m–280m` + `280m–480m`，高度 `38m–180m`），使用 `manhattan_day_skyline.gdshader` 自然融进淡灰蓝远雾。

4. **[NEW] `scenes/manhattan_slice.tscn` & `scripts/gym/manhattan_controller.gd`**
   - 场景结构与 `gym_movement.tscn` 保持一致核心节点名（`Floor/FloorMesh` `layers=3`, `Buildings`, `EnvironmentDress`, `Player`, `DebugHUD`, `ComfortReticle`, `VfxSpawner`, `ProceduralAudio`），并给 `Player` 挂载 `manhattan_player_movement.tres`。
   - **白昼阴晴电影级 `WorldEnvironment`**：
     - `PanoramaSkyMaterial` -> `res://assets/hdri/manhattan_daylight.hdr` (`energy_multiplier = 1.15`)
     - `DirectionalLight3D` -> 柔和明亮自然日光 `Color(1.0, 0.97, 0.92)`, `light_energy = 1.75`, `shadow_enabled = true`, `shadow_opacity = 0.72`, `directional_shadow_mode = 2`, `directional_shadow_max_distance = 180.0`
     - `ambient_light_source = 3`, `ambient_light_color = Color(0.68, 0.75, 0.85)`, `ambient_light_energy = 0.75`
     - `tonemap_mode = 3` (ACES), `tonemap_exposure = 1.0`, `adjustment_saturation = 0.84`, `adjustment_contrast = 1.06`
     - `ssao_enabled = true` (`intensity = 1.15`, `radius = 1.5`)
     - **关闭 Volumetric Fog 与 SSR**（干燥白昼街道不需要高耗油膜反光），**Glow 极克制（`glow_bloom = 0.03`, `hdr_threshold = 1.6`）**——换来极致通透锐利与超高帧率！
     - 线性大气雾：`fog_enabled = true`, `fog_mode = 1`, `fog_light_color = Color(0.68, 0.73, 0.79)`, `fog_depth_begin = 65.0`, `fog_depth_end = 420.0`, `fog_depth_curve = 1.15`。
   - 运行时支持 **`F6`** 切换 `scenes/manhattan_slice.tscn` ↔ `scenes/gym_movement.tscn`。
   - 截屏 CLI 参数（务必两遍扫描，先扫 `--hide-hud` 再扫 `--capture-scenario=...`）：
     - `--capture`（开阔曼哈顿大道默认游玩视角）
     - `--capture-scenario=rooftop`（站在中高层楼顶俯瞰整条 24m 宽曼哈顿大道与 88 栋大气透视天际线）
     - `--capture-scenario=wall_sprint`（贴墙高速垂直奔跑在纽约红砖/石灰岩立面上）
     - `--capture-scenario=glide`（从高楼俯冲滑翔穿过 35m 宽大道）
     - `--capture-scenario=heavy_land`（高空砸地水泥裂坑 + 灰白尘爆 + 碎石飞溅）

---

### Slice 1.6-D：主入口切换、文档与回归测试

1. **[MODIFY] `project.godot`**：将 `run/main_scene` 设为 `"res://scenes/manhattan_slice.tscn"`（同时在 `DebugHUD` 标题/提示中写清 `F6` 可切回旧操场）。
2. **[MODIFY] `SLICE_PLAN.md`**：新增 Slice 1.6 条目记录。
3. **[MODIFY] `tests/run_tests.gd`**：
   - **完整保留既有 110 项测试**（它们继续实例化 `gym_movement.tscn` 并 100% 通过！）。
   - 追加 Slice 1.6 测试组：
     - `manhattan_slice.tscn` 无头加载零报错、玩家稳立地面 `y ~= 0`、相机 `spring_length >= 6.0` 且 `camera_roll == 0`。
     - `manhattan_slice.tscn` 所有 `$Buildings` 下碰撞体均为规整 `BoxShape3D`（Layer 1），`EnvironmentDress` 与 `Player/BodyPivot/VisualRoot` 子树严格零碰撞体。
     - `DropinAssetLoader` 在空或有文件状态下均安全无报错。
     - `LandingShockwave` 保持 `CraterDecal` (`cull_mask = 2`)、`BiomassSpikes` (`>= 8` 混凝土碎块)、`ImpactFlash` 舒适模式 `0.3x` 衰减。

---

## 4. Slice 1.5 踩坑避雷清单（严禁重犯）

1. **Godot 4.8 着色器语法**：禁用 `repeat_clamp`（正确是 `repeat_disable`）；`mix()` 两侧参数必须同维（`mix(vec3, vec3, vec3)`）。
2. **GDScript 严格类型**：`Variant` 返回值禁止使用 `:=`，必须显式声明类型（如 `var out: Vector3 = v`）。
3. **`Gradient.add_point()` 索引陷阱**：`Gradient.new()` 默认含 `0` 与 `1` 两点；**务必先 `set_color(0, ...)` 和 `set_color(1, ...)`，再调用 `add_point(...)`**，否则外缘 alpha 会保持 `1.0` 画出硬方块粒子！
4. **Mixamo 骨骼坐标系**：`Soldier.glb` 等 Mixamo 模型根带 `0.01` 缩放且 `mixamorig:Hips` 局部 `+Z` 朝世界前方（`-Z`），风衣下摆向后飘为 `+X`，挂接物需按 `1.0 / bone_scale` 逆缩放补偿。
5. **VFX 计时防卡顿**：`LandingShockwave._process()` 中必须 `delta = minf(delta, 0.05)`，防止着色器首帧编译卡顿直接把特效 `queue_free()`。
6. **波纹噪声无缝**：禁用 `atan(p.y, p.x)` 接非周期噪声（会出接缝），统一用连续单位圆向量 `p / max(r, 0.001)`。
7. **贴花层级隔离**：`FloorMesh` 设 `layers = 3`，`CraterDecal` 设 `cull_mask = 2`，绝不污染主角鞋子和街头车辆。
8. **两遍解析 CLI 参数**：先遍历完 `--hide-hud`，再解析 `--capture` / `--capture-scenario=...`。

---

## 5. 验收门禁与视觉自检循环

1. **自动化门禁（必过）**：
   ```bash
   bash tools/verify.sh
   ```
   要求：import + 全脚本严格语法检查 + 无头主场景（`manhattan_slice.tscn`）启动 + 全部测试（110 旧 + Slice 1.6 新）**100% 全绿，`0 failed`**。
2. **5 组 1280×720 窗口模式实机截图逐张读图核验**：
   ```bash
   mise exec -- godot --path . --windowed --resolution 1280x720 -- --capture --hide-hud
   mise exec -- godot --path . --windowed --resolution 1280x720 -- --capture-scenario=rooftop --hide-hud
   mise exec -- godot --path . --windowed --resolution 1280x720 -- --capture-scenario=wall_sprint --hide-hud
   mise exec -- godot --path . --windowed --resolution 1280x720 -- --capture-scenario=glide --hide-hud
   mise exec -- godot --path . --windowed --resolution 1280x720 -- --capture-scenario=heavy_land --hide-hud
   ```
   - 必须用 `read_file` 检查**每一张** PNG，重点严审：
     - **白昼通透舒展**：明亮灰蓝云天、35m 宽阔大道、远景天际线自然融入雾霾（零黑夜、零霓虹、零发光黄格、零死白光斑）。
     - **真实纽约感**：阶梯退台楼群、红砖/石材/玻璃立面、商铺雨棚、防火梯、屋顶水塔、绿色行道树、纽约黄出租车比例自然且贴地无悬空。
     - **主角洗白与物理砸地**：哑光黑皮衣 + 灰卫衣零发红光；重落地是写实灰白水泥尘爆 + 碎石飞溅 + 地面裂纹（零红锥子、零激光环、零方块粒子）。
     - 若发现任何丑点或穿模，当场修正并重截复验！
3. **帧率实测**：在 Apple M1 Pro 1280×720 窗口预热 90 帧后采样 120 帧稳态 FPS，要求 **≥ 60 FPS**（预计可达 120+ FPS）。
4. **对抗终审与总结**：跑 `adversarial-critic` 审查本轮 Diff，修复任何真实 P0/P1 问题并复验 `verify.sh` 后，将最终 5 张截屏拷入产物目录并生成 `walkthrough.md`。

---

## 6. 新会话一键启动口令（直接复制粘贴）

打开新会话后，直接发送下面这段话即可立即开工：

> 请读取 `/Users/sleepyhead/Code/blacklight/docs/SLICE_1_6_PLAN.md` 并严格按计划执行 Blacklight Slice 1.6（先检查 `assets/dropin/` 目录，如果我已放入外部模型/动画/出租车/建筑文件就一并完成 Phase 2 接驳融合；若为空则完成 Phase 1 白昼曼哈顿重构并保留全部自动接驳接口）。全程跑通 `bash tools/verify.sh`、5 组 1280×720 实机截屏逐张读图精修、Apple M1 Pro 帧率实测和 `adversarial-critic` 终审，最后给我生成 `walkthrough.md` 和启动命令。
