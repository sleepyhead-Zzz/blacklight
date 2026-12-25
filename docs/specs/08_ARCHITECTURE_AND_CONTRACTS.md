# Spec 08 — 技术架构、数据契约、性能预算与 QA 门禁（08_ARCHITECTURE_AND_CONTRACTS）

> 所属领域：`project.godot`、`scripts/core/*`、`scripts/data/*`、`tests/*`、`tools/verify.sh`、`.github/workflows/ci.yml`。

---

## 1. 系统分层与依赖架构

```mermaid
flowchart TB
    subgraph L1["核心底座层 (Autoload & Base)"]
        EB["EventBus (GameEventBus)<br/>35+ 强类型全局信号"]
        GS["GameState (BlacklightGameState)<br/>运行时持久化状态"]
        SM["SaveManager (升格 Autoload)<br/>版本化原子 JSON 存取"]
        FSM["State / StateMachine<br/>节点式有限状态机基类"]
        DATA["scripts/data/*.gd<br/>7 类 Resource / RefCounted Schema"]
        DL["DropinAssetLoader<br/>remodeled / dropin 统一加载与缓存"]
    end

    subgraph L2["玩法表现层 (Player / AI / Vehicles / World)"]
        PL["Player + 15 States + 5 Components"]
        AI["AiActor + 8 States + NavMesh + Factions"]
        VH["VehicleBase + Tank/APC/Heli/Traffic"]
        WD["District / Atmosphere / Pop / Traffic / Skirmish / Landmarks"]
        ST["AlertDirector / ViralDetector / MemoryWeb"]
    end

    subgraph L3["演出与界面层 (UI / VFX / Audio)"]
        UI["GameplayHUD / Radar / Wheel / Menus"]
        VFX["VfxSpawner / CombatVfxSpawner (Pooled)"]
        AUD["AudioDirector (6 Buses)"]
    end

    L2 -->|"仅通过信号/接口解耦"| EB
    L2 -->|"读写持久化状态"| GS
    L2 --> DATA
    L3 -->|"订阅 EventBus 驱动表现"| EB
    L3 -->|"只读状态展示"| GS
```

### 不可违反的架构铁律
1. **严格节点式 FSM**：主角与 AI 状态分别拆分在 `scripts/player/states/*.gd` 与 `scripts/ai/states/*.gd`；`player.gd`（当前 811 行，目标瘦身至 `<= 450` 行）与 `player_visual_controller.gd`（当前 1,127 行，目标按职责拆分为武器挂接器 + 动画树驱动器）严禁堆叠巨型状态分支；**所有主角状态均应静态编排在 `scenes/player.tscn` 内**，严禁运行时动态 `new()` 后调用私有 `_register_states()`。
2. **跨模块通信仅走 `EventBus`**：严禁跨系统写脆弱相对路径 `get_node("../../...")` 或反向强依赖具体 UI/导演单例。
3. **数据驱动零魔法数字**：移动、相机、武器、实体、区域、任务、升级、记忆节点全部通过 `.tres` Resource 配置并确保**每个导出字段都被运行时真实消费**（消灭死字段）。
4. **渲染与物理严格分离**：建筑碰撞体一律使用规整 `BoxShape3D`（`StaticBody3D`, Layer 1）；视觉装饰、`VisualRoot` 与外部导入模型加载时强制剥离一切碰撞节点。
5. **导出安全资源发现**：严禁对 `res://` 使用 `DirAccess.dir_exists_absolute()` + `.ends_with(".tres")`（Godot 4 导出 PCK 会将 `.tres` 转为 `.remap` 导致静默失效）；统一改用静态资源注册表或 `ResourceLoader.list_directory()` 并剥离 `.remap` 后缀。

---

## 2. 物理碰撞层写死矩阵（严禁私改编号）

| 层级 | 位掩码 | 名称 | 谁位于此层（Collision Layer） | 标准检测掩码（Collision Mask）说明 |
| :---: | :---: | :--- | :--- | :--- |
| **1** | `1` | `World` | 地面、退台建筑 `BoxShape3D`、高架桥、不可破坏静物 | 相机 `SpringArm3D`、爬墙射线、接触阴影射线、所有角色/载具/投掷物均碰撞此层 |
| **2** | `2` | `Player` | 主角胶囊体（`r=0.4, h=1.8`）、`PlayerHurtbox` | 角色物理掩码 `1`；Hurtbox 掩码 `16`（`EnemyHitbox`） |
| **3** | `4` | `Enemy` | 平民、感染者、猎手、特遣兵、军用载具、巢穴、基地、检测门、木桩 | 角色物理掩码 `1`；主角近战与友军炮弹命中此层 |
| **4** | `8` | `PlayerHitbox` | 主角近战判定盒、重落地/砸地/终结技冲击波、玩家驾驶载具炮弹 | 掩码 `4 \| 32`（`Enemy \| Throwable`，不含 `Player`） |
| **5** | `16` | `EnemyHitbox` | 敌方子弹、火箭弹、导弹、近战挥击判定 | 掩码 `1 \| 2 \| 4 \| 32`（需带同阵营友伤过滤） |
| **6** | `32` | `Throwable` | 民用/警用街车、可抓举木箱/油桶/路障 | 掩码 `1 \| 4 \| 32`；主角冲刺 Auto-Vault 射线必须同时覆盖 `1 \| 32` |

> **渲染视觉层隔离契约**：地面 `FloorMesh` 设 `layers = 3`（Layer 1 + Layer 2），所有地面裂坑/焦痕/油污 Decal 设 `cull_mask = 2`，确保 Decal 绝不污染主角靴子、NPC 或车辆外壳。

---

## 3. 核心数据契约与信号规范

### 3.1 `EventBus`（`scripts/core/event_bus.gd`）核心信号域
- **基线不可破坏信号（6）**：`player_state_changed`、`player_telemetry_updated`、`debug_hud_toggled`、`comfort_mode_toggled`、`player_heavy_landed`、`camera_shake_requested`。
- **战斗与能力（11）**：`power_changed`、`power_wheel_toggled`、`vision_mode_changed`、`attack_performed`（**仅限近战，载具炮火严禁发出**）、`damage_dealt`、`entity_killed`、`hitstop_requested`、`target_lock_changed`、`player_health_changed`、`player_died`、`object_grabbed`、`object_thrown`、`devastator_triggered`。
- **潜行与警戒（5+1）**：`entity_consumed`、`disguise_changed`、`stealth_state_changed`、`alert_level_changed`、`web_node_unlocked` + 新增 `patsy_triggered`。
- **世界与载具（7）**：`faction_skirmish_started`、`vehicle_hijacked`、`vehicle_exited`、`vehicle_destroyed`、`zone_entered`、`landmark_destroyed`、`strike_team_dispatched`。
- **任务、成长与系统（11）**：`ep_changed`、`upgrade_purchased`、`mission_started`、`mission_objective_updated`、`mission_completed`、`mission_failed`、`side_event_started`、`side_event_completed`、`game_paused_changed`、`save_completed`、`load_completed`、`sfx_requested`。

### 3.2 `scripts/data/` 7 大 Resource Schema 与字段完整性
- `DamageInfo`（`RefCounted`）：`amount`, `source`, `damage_type`, `knockback_vector`, `armor_penetration`, `hit_position`, `power_id`, `is_stealth`。
- `PowerConfig`（`Resource`）：必须让 `weapon_mesh_path`、`secondary_mesh_path`、`tendril_flare`、`is_devastator_compatible`、`damage_reduction` 等全部 25 个导出字段被运行时真实消费。
- `EntityStatsConfig`（`Resource`）、`DistrictConfig`（`Resource`）、`MissionDefinition`（`Resource`）、`UpgradeDefinition`（`Resource`）、`WebNodeDefinition`（`Resource`）：保持强类型加载，全部区域 ID 统一为 `green_zone` / `yellow_zone` / `red_core`（清洗过渡期同步更新 `GameState` 与 `SaveManager`）。

### 3.3 `SaveManager` 持久化契约
- 提升为 `project.godot` Autoload（或保留明确单一实例入口），存储路径 `user://saves/<slot>.json`。
- **强 Schema 校验**：加载时强制校验 `schema_version`，不支持版本给出清晰降级/报错；兼容跨平台（macOS/Linux/Windows）安全原子覆写（先删旧或写入后安全替换）；支持递归序列化嵌套 `Vector3`/字典，并触发现场世界重建钩子。

---

## 4. Apple M1 Pro（Forward+）性能预算

| 指标 | 硬预算上限 | 当前实测风险项（待优化） |
| :--- | :--- | :--- |
| 1280×720 窗口稳态帧率（激战态） | **≥ 60 FPS**（99% 帧时间 `< 18ms`） | `smog_sky_atmosphere` 65 层噪声/像素、`cinematic_grade` 全屏采样拷帧 |
| 实时阴影投射光源 | **仅 1 盏主 `DirectionalLight3D`**（其余全关阴影） | 已遵守，继续严守 |
| 同屏活跃 NPC / 交通车 / 军用载具 | NPC `<= 28`、街车 `<= 8`、军车 `<= 4` | `AiPerception` 需错峰降频至 5–10Hz；`ContactShadow3D` 静止休眠 |
| 同屏活跃 VFX 与射弹 | VFX 对象池 `<= 24`、射弹池 `<= 48` | `CombatVfxSpawner`、`VehicleBase`、`ThrowableObject` 须清零每帧堆分配 |
| 反射与后处理预算 | `1–2` 个区域 `ReflectionProbe`（`update_mode = ONCE`）+ 半分辨率适度 SSR + SSAO | 严禁开启高耗实时每帧更新探针或过量动态光源 |
| 资源与内存 | 全局动画库单次缓存、退出零 RID 泄漏 | 消除 `DropinAssetLoader` 1,500 份重复动画与静态 `preload()` Shader |

---

## 5. 自动化 QA 与视觉回归门禁（反“假绿”体系）

### 5.1 必过门禁命令
1. **无头全量门禁（每次代码/场景改动必过）**：
   ```bash
   bash tools/verify.sh
   ```
   包含：① `--import` 资源与 `class_name` 缓存校验；② 全量 GDScript `--check-only` 严格语法检查；③ 主场景无头启动冒烟（`--quit-after 30`）；④ 全部测试套件执行 + `0-tests-ran` 防假绿校验。
2. **多场景实机截屏取证（任何视觉/场景/角色/Shader/VFX/UI 改动必过）**：
   ```bash
   mise exec -- godot --path . --windowed --resolution 1280x720 -- --capture-batch=all
   ```
   核验 15 个预设场景（`default`, `rooftop`, `wall_sprint`, `glide`, `heavy_land`, `power_claws`, `power_blade`, `power_whipfist`, `vision_infected`, `vision_thermal`, `street_infected`, `military_base`, `vehicle_heli`, `hud_wheel`, `hero_closeup`），并与 `docs/references/` 原版参考图逐张对照。

### 5.2 当前 17 套测试的 6 大盲区（后续切片必须补齐）
1. **主场景覆盖率过低**：当前仅 `test_07` 与 `test_09`（2/17）实例化 `manhattan_slice.tscn`，其余 15 套在空测试台中通过 `120+` 次手动 `EventBus.emit()` 与 `29+` 次强制 `transition_to()` 绕过真实输入与物理链。
2. **125 项跑酷回归仍绑定已退居二线的 `gym_movement.tscn`**：从未在 `manhattan_slice.tscn` 的退台建筑、遮阳棚、高架桥与街车上自动回归爬墙、翻越与越障。
3. **无头渲染器无法发现视觉回归**：必须把 `--capture-batch=all` 截屏读图审验作为视觉与美术切片的硬性人工/Agent 验收步骤，不可仅凭字符串 `contains()` 测试代替。
4. **未覆盖真实主角骨骼挂接**：导致 `BiomassTendrils` 0/8 绑定失败静默上线。
5. **零 AI 寻路测试**：全套测试无一条断言验证 `NavigationAgent3D` 绕过建筑障碍。
6. **零完整读档现场还原测试**：仅校验内存字典字段，未验证重载后地标状态、任务目标与实体重建。

---

## 6. L2 → L3 验收标准
- [ ] `SaveManager` 升格 Autoload 且支持版本校验与完整世界重建；全仓零 `DirAccess` 扫描 `res://` `.tres`（导出安全）。
- [ ] `tests/suites/` 新增针对 `manhattan_slice.tscn` 的真实跑酷、NavMesh 绕障、19/19 升级实效、骨骼挂接与零堆分配/零 RID 泄漏回归测试。
- [ ] `bash tools/verify.sh` 100% 全绿，`--benchmark-fps` 在 Apple M1 Pro 1280×720 激战场景实测 `>= 60 FPS`。
