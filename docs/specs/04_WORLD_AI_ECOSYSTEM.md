# Spec 04 — 开放都市生态、三区演进与多阵营 AI（04_WORLD_AI_ECOSYSTEM）

> 所属领域：`scripts/ai/*`、`scripts/ai/states/*`、`scripts/world/*`、`scripts/gym/manhattan_city_*.gd`、`resources/entities/*.tres`、`resources/world/districts/*.tres`、`resources/manhattan_city_config.tres`。

---

## 1. 设计意图与原版手感标杆

《虐杀原形 1》的曼哈顿不是空旷的贴图走廊，而是**由三大危机地带构成、时刻爆发三方混战的高密度垂直都市生态**：
- **空间密度胜过盲目铺面积**：与其在 `400m × 400m` 内稀疏摊平 16 栋楼导致处处空天台和空白柏油路，不如先以 **150m 黄金精装纽约大道 + 1 个高精主天台 + 1 处局部战损/冲突焦点** 打穿写实尺度、路缘高差、25+ 地面/墙面立体 Decal 与密集天台设备，再向南北无缝过渡至绿区（低危戒严）、黄区（隔离封锁）与红区（重度感染核心）；
- **会绕路、能追墙的真实多阵营 AI**：
  - 平民在街头成群漫步，遇袭或见怪后**成群恐慌逃散**而非孤立直线撞墙；
  - 感染者（市民/防化服）成群蜂拥扑咬，具备翻越矮障与持续压迫感；
  - **猎手（Hunter）是真正的立体天敌**——不仅能在平地飞扑，还能**沿着建筑外墙攀爬追上屋顶**，让玩家站上 4m 台阶也不再安全；
  - **宙斯盾特遣部（Aegis Division）**（步兵 / 重装 / 指挥官）懂掩体压制、侧翼包抄、保持安全交火距离、在指挥官存活时获得战术协同，并能与感染者爆发持续街头交火；
- **地标攻防与战线演变**：感染巢穴与军事前哨不再是“打空单条血槽就 Y 轴压扁”的静态靶子，而是具备驻军增援波次、可破坏外围设施（检测门/肉瘤弱点）、多阶段视觉破损与摧毁后真正压低周边感染度的动态地标。

---

## 2. 核心机制、空间规划与 AI 行为契约

### 2.1 新曼哈顿核心街区与三区演进规范

| 区域 ID（规范名 / 遗留名） | 空间定位 | 氛围与视觉基调 | 人口权重（平民 / 特遣部 / 感染者） | 特殊机制 |
| :--- | :--- | :--- | :---: | :--- |
| `green_zone`（旧 `green_midtown`） | 南段低危封锁区（含 150m 黄金精装大道起点） | 通透冷灰阴晴白昼、清洁柏油与高密度立体 Decal、正常车流与密集行人 | `0.72 / 0.25 / 0.03` | 警戒下限 `0`，最适合展示写实纽约街景、跑酷越车与潜行伪装 |
| `yellow_zone`（旧 `yellow_quarantine`） | 中段隔离防线（含军事检查站与 Aegis 前哨） | 淡冷灰雾霾 + 封锁铁马 + 检疫广播 + 局部交火焦点 | `0.30 / 0.45 / 0.25` | 部署病毒检测门、装甲车巡逻、爆发随机三方边境冲突 |
| `red_core`（旧 `red_infected_core`） | 北段重度感染核心（含感染巢穴与战损街区） | 压抑暖褐低能见度烟霾（非黑夜霓虹）、嵌入式建筑生物质囊肿、燃烧残骸烟柱 | `0.05 / 0.20 / 0.75` | `ambient_alert_floor = 1` 真实生效；猎手常态巡逻；摧毁巢穴将区域感染度下降 `0.40` |

> **关键修复**：统一 `GameState.district_infection`、`SaveManager` 与 `resources/world/districts/*.tres` 的区域键名（消除当前 `midtown_green` vs `green_midtown`、`harlem_red` vs `red_infected_core` 字典键错配），并让 `DistrictConfig.ambient_alert_floor` 真正驱动 `AlertDirector`。

### 2.2 多阵营敌我关系矩阵

| 行为主体 \ 目标 | 平民 (`civilian`) | 宙斯盾特遣部 (`aegis`) | 感染阵营 (`infected`) | 零号宿主（未伪装 / 暴露） | 零号宿主（Aegis 伪装未暴露） |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **平民** | 友善 | 畏避/中立 | 恐慌逃离 | 见能力/Alert≥2 逃离 | 中立 |
| **宙斯盾特遣部** | 保护/忽视 | 友军（被嫁祸除外） | **敌对交火** | **警戒/交火** | **视为友军**（检测门可识破） |
| **感染者 / 猎手** | **主动猎杀** | **主动猎杀** | 友军 | **主动猎杀** | **主动猎杀** |

### 2.3 全量 AI 导航与单位差异化行为契约
- **强制接入 `NavigationRegion3D` + `NavigationAgent3D`**：
  - 在 `manhattan_slice.tscn` 烘焙街道、人行道与可通行路口网格（排除建筑 `BoxShape3D` 与静态路障），全部 `AiPatrol`、`AiChase`、`AiFlee`、`SkirmishDirector` 与地面装甲载具改走 `NavigationAgent3D.get_next_path_position()`，彻底消除撞墙卡角；
  - `AiPerception` 改为**分帧错峰扫描（Staggered 5–10Hz）**，消除同帧 28 名 NPC 的 O(N²) 射线峰值。
- **7 类单位差异化战术规格**：
  1. `civilian`（`45 HP`）：结伴慢走；受惊时基于群聚排斥 + 远离威胁点向安全人行道逃散，被感染者击杀可低概率转化为普通感染者。
  2. `walker_civilian`（`70 HP`）/ `walker_hazmat`（`110 HP`）：成群近战扑咬，防化服变体抗轻击硬直；对车辆与路障具备跨跃能力。
  3. `hunter_brawler`（`420 HP`，`25%` 护甲，`<=30%` 可吞噬）：标志性重型扑击（`14m`）+ 震地怒吼 + **垂直爬墙/屋顶跃迁追击状态（`AiWallClimbState`）**，当目标在高于自身 `3.5m` 的屋顶/墙面时沿最近建筑立面爬墙追杀。
  4. `aegis_trooper`（`90 HP`）：3 发点射突击步枪、利用附近掩体/车辆微侧身、距离 `< 5m` 后撤并投掷闪光/破片压制。
  5. `aegis_heavy`（`220 HP`，`40%` 护甲，`<=30%` 可吞噬）：5 连发重火力或火箭筒压制，对未穿护甲玩家具高击退威胁。
  6. `aegis_commander`（`140 HP`）：精准点射 + **战术光环**（存活时提升 `20m` 内友军射速与命中率）+ 可呼叫增援，是潜行吞噬伪装与记忆神经网络的最高价值目标。

### 2.4 生态导演与地标攻防契约
- **车流与人群导演**：
  - **修复车流双重位移 Bug**：彻底明确所有权——由 `CivilianTrafficCar._physics_process()` 唯一负责沿路点/车道行驶与让行，`TrafficDirector` 仅负责生成、分配车道路径与超距回收（严禁在 `_process()` 中篡改 `global_position`）。
  - 人群预算上限 `28`（150m 黄金走廊优先高密配额 `18–24` 制造街头人气），车流上限 `8`（含出租车、轿车、SUV、警车），按视野锥外安全点生成与回收。
- **动态混战与打击小队导演（`SkirmishDirector`）**：
  - **修复混战计数永不清理 Bug**：`_prune_dead_refs()` 必须清理全员阵亡的 `_active_skirmishes` 记录，保证边境三方冲突持续自然循环。
  - **修复打击小队穿楼刷新 Bug**：打击小队（APC/坦克/步兵）刷新点必须在 NavMesh 可达路面节点上采样并做碰撞净空检测，严禁按盲偏移直接刷进建筑盒体；武装直升机从空中边缘切入进场。
- **感染巢穴（`InfectedHive`）与军事基地（`MilitaryBase`）**：
  - 在 `manhattan_slice.tscn` 中恢复合理的守军/刷怪触发开关（距离激活而非永久 `auto_spawn = false` 死摆设）；
  - 废除摧毁时简单的 `scale.y = 0.14` 压扁处理，改为**3 阶段破损（完好 → 50% 龟裂冒烟/肉瘤爆裂 → 0% 爆炸坍塌为真实焦黑废墟）**；
  - 军事基地支持**双解路线**：硬拆破坏，或伪装潜入 + 避开/摧毁检测门 + 吞噬基地指挥官瓦解防线。

---

## 3. 场景节点、信号与资源接口

- **核心场景与节点**：`scenes/manhattan_slice.tscn`（`WorldSystems/{DistrictManager,AtmosphereDirector,PopulationSpawner,TrafficDirector,SkirmishDirector}`、`NavigationRegion3D`、`Buildings`、`EnvironmentDress`、`Landmarks/{InfectedHive,MilitaryBase}`）。
- **数据资源**：`resources/entities/*.tres`（7 类实体）、`resources/world/districts/*.tres`（3 区配置）、`resources/manhattan_city_config.tres`（统一 `skyline_count` 生效，移除 `manhattan_city_builder.gd:1475` 强行覆写 `maxi(..., 200)`）。
- **EventBus 信号**：`zone_entered`、`faction_skirmish_started`、`landmark_destroyed`、`strike_team_dispatched`、`entity_killed`。

---

## 4. 视听与环境叙事要求

- **150m 黄金走廊高密度精装**（详见 [ART_BIBLE.md](../ART_BIBLE.md)）：真实高差路缘石、25+ 实体 Decal（裂纹/沥青补丁/油污/井盖/排水口/焦痕/碎纸）、密集天台空调/通风管/水塔/天线、写实立面与嵌入式红区生物质囊肿（消灭 `frame_street_infected.png` 墙面悬浮蜘蛛球与路中黑尖锥巢穴）。
- **清晰战场音效**：三方交火时的远处步枪齐射、感染者嘶吼、平民尖叫、直升机旋翼与检疫广播共同构成层次分明的城市声景。

---

## 5. v0.4.0 实机现状与差距拆解

1. **当前总体定级：`L1.5`（三区大气过渡与阵营互打框架存在，但零 NavMesh、猎手不能爬墙、车流双移动、混战耗尽、守军被关、400m 空间细节稀释严重）**。
2. **源码与截屏实测缺口清单**：
   - **全仓零寻路**：0 个 `NavigationRegion3D`/`NavigationAgent3D`，所有 AI 与地面载具直线朝目标移动，遇墙/车仅靠 `is_on_wall()` 盲弹。
   - **猎手不能爬墙**：站在 `4m` 高台上猎手完全失效。
   - **车流双位移 Bug**（`traffic_director.gd:167,214`）：`TrafficDirector._process()` 瞬移位置同时 `CivilianTrafficCar._physics_process()` 调用 `move_and_slide()`。
   - **混战 2 次后永久停摆**（`skirmish_director.gd:92,131`）：`_active_skirmishes` 永不清理。
   - **打击小队刷进大楼**（`skirmish_director.gd`）：固定偏移刷车/刷兵无建筑碰撞检验。
   - **巢穴与基地在主场景被关停**（`manhattan_slice.tscn`）：`auto_spawn_enabled=false`、`auto_spawn_garrison=false`，且摧毁仅压扁 Y 轴缩放；基地开启守军时检测门架双重重叠。
   - **区域键名错配 & 配置被静默覆盖**：`GameState.district_infection` 键名与 `.tres` 不一致；`ambient_alert_floor` 未读；`manhattan_city_config.tres` 的 `skyline_count=88` 被硬编码 `200` 覆盖。
   - **静态 `preload()` Shader RID 泄漏债**：`manhattan_city_builder.gd:17-19` 与 `city_visual_builder.gd:10-12`。
   - **视觉稀疏与低模穿帮**（`frame_default.png`、`frame_rooftop.png`、`frame_street_infected.png`）：天台光秃、街道空旷、马路晒白、巢穴像圆锥石头、燃烧黑烟成纯黑圆球。

---

## 6. L2 → L3 验收标准

### 自动化无头测试
- [ ] **NavMesh 绕障测试**：在建筑转角两侧放置玩家与 `AiActor` / `ArmoredGroundVehicle`，验证 AI 沿 `NavigationAgent3D` 绕过建筑接近目标而非卡死在墙角。
- [ ] **猎手攀墙追击测试**：玩家立于 `12m` 屋顶时，`hunter_brawler` 触发攀墙/跃迁状态并成功抵达屋顶高度。
- [ ] **车流与混战长期稳定测试**：连续运行 3 轮车流与 3 轮边境混战后，车流无位移抖动、混战数正确归零并能触发第 3 轮、打击小队刷新点 `100%` 不与 Layer 1 建筑盒体重叠。
- [ ] **地标与区域键名一致性测试**：`GameState.district_infection` 键名与全部 `DistrictConfig.zone_id` 完全一致；摧毁巢穴后所属区感染度实时下降；`red_core` 正确维持最低警戒等级 `1`。
- [ ] **零静态 Shader `preload` 回归测试**：无头退出零 RID 泄漏警告。

### 实机截屏与操作体感核验
- [ ] `frame_default.png`、`frame_rooftop.png`、`frame_street_infected.png`、`frame_military_base.png` 核验：150m 核心大道具备高密度路缘/Decal/天台设备/人群/车流、真实物理沥青亮度、非圆锥有机巢穴与自然火焰烟柱。
- [ ] 实机站在黄红交界处观察 30 秒，肉眼可见平民逃散、特遣部与感染者绕障交火、猎手爬楼追人且帧率稳定 `>= 60 FPS`。
