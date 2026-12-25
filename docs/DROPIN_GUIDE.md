# Blacklight — 外部高精度 3D / 动捕 / 音频资产接驳规格书（DROPIN_GUIDE）

> **设计策略（极致视觉优先）**：经实机审计确认，无头脚本（`tools/remodel_assets/*.py`）生成的程序化低模（如 129 方块拼成的载具、3–5 帧脚本动作、岩石改色的巢穴）已触及硬天花板。本指南定义**将画面拉升至写实 3A 垂直切片的外部高精度资产需求清单、硬技术契约与 `assets/dropin/` 热替换流程**。仓库内置资产保留作为“零外设无头 CI 兜底”。

---

## 1. 决定生死的 Tier-0 核心英雄资产清单（优先补齐这 8 件）

先不贪大求全，只需替换以下 **6–8 个英雄级资产 + 强张力动捕**，即可让 150m 黄金垂直切片彻底告别“街机感”：

| 优先级 | 资产槽位（`assets/dropin/` 路径） | 目标写实标准与视觉要求 | 推荐三角面预算 | 参考来源方向（核对协议后本地放入） |
| :---: | :--- | :--- | :---: | :--- |
| **P0-1** | `hero.glb` | 修身哑光黑皮夹克 + 浅灰连帽卫衣 + 牛仔裤 + 军靴；有真实褶皱与布料边缘厚度、可绑骨兜帽与脸部阴影 | `18K – 45K` | 美术师自建 Blender/Marvelous 精模、Sketchfab CC-BY 写实连帽都市主角 |
| **P0-2** | `animations/*.{fbx,glb}` | **核心强张力跑酷与战斗动捕**（彻底替代 3–5 帧 Python 动作）：疾跑、冲刺急停、单手越车（Vault）、蓄力起跳、垂直爬墙、顶边翻越、修长展臂滑翔（`Glide_Dive`）、三点重落地、利爪/利刃/重锤连招与潜行锁喉吞噬 | 骨骼动作（`In Place`） | Adobe Mixamo（勾选 `In Place`）、高质量开源/自采动捕库 |
| **P0-3** | `buildings/nyc_brownstone.glb`<br>`buildings/nyc_office.glb`<br>`buildings/nyc_corner_landmark.glb` | **2–3 栋真实摄影扫描或精模纽约建筑**：真凹凸窗框、石材腰线、铸铁防火梯、底层商铺橱窗与雨棚、**无自带底板** | 单栋 `15K – 40K` | Fab 免费写实城市包、Sketchfab CC-BY 纽约公寓/模块化曼哈顿楼 |
| **P0-4** | `taxi.glb`<br>`vehicles/police_cruiser.glb` | 写实比例四门纽约黄出租车（如经典警用/出租车轮廓）与警车，含独立车轮节点、车窗反射与真实车灯材质 | `12K – 28K` | Sketchfab CC-BY / Poly Haven / Fab 写实写实车辆模型 |
| **P0-5** | `vehicles/aegis_tank.glb`<br>`vehicles/aegis_apc.glb`<br>`vehicles/aegis_heli.glb` | 写实军工旧化主战坦克、八轮步战车与武装直升机，保留炮塔/俯仰/旋翼/劫持挂点节点树 | `18K – 45K` | Fab / Sketchfab 写实军用载具（需按第 2 节规范补齐挂点命名） |
| **P0-6** | `props/rooftop_hvac_kit.glb`<br>`props/street_debris_kit.glb` | 高精天台工业件（空调冷机、通风管道、铁艺水塔、配电箱、楼梯间）+ 街头写实路缘石/消防栓/报箱/翻倒路障 | 单件 `1K – 6K` | Poly Haven CC0（3D Models） / Quixel Megascans（Fab 免费写实扫描件） |
| **P0-7** | `characters/hunter_brawler.glb`<br>`characters/aegis_trooper.glb` | 写实解剖肌肉猎手精模（非光滑棕色人偶）+ 写实战术防弹衣/面具特遣兵 | `15K – 30K` | ZBrush/Blender 精雕或高质量写实战术/怪物 PBR 资产 |
| **P0-8** | `props/hive_organic_growth.glb`<br>`weapons/*.glb` | 有机筋膜与黑曜石甲壳雕塑级感染巢穴、贴墙囊肿及 5 种生物质武器挂件（淘汰多边形石头与细枝利爪） | `5K – 20K` | Blender Sculpt / ZBrush 雕塑级有机生物质网格 |

---

## 2. 硬技术接入契约（放入 `assets/dropin/` 前必核）

为确保 `DropinAssetLoader` 自动热挂载零穿模、零报错、零审美违禁，所有外部模型必须遵守以下规范：

### 2.1 坐标系、单位与碰撞体
- **格式**：优先 `glTF 2.0 Binary (.glb)`（贴图内嵌、Godot 4.8 原生零转换损耗），动画额外支持 `.fbx` / `.gltf`。
- **尺度与朝向**：标准米制 `1 unit = 1 meter`；人物与载具正面严格朝 **`-Z`**（或由挂载器自动检测校正），底部脚底/轮胎最低点归零在 `Y = 0.0`、水平居中于 `X = 0, Z = 0`。
- **绝对零碰撞体**：外部视觉模型内禁止包含 `-col` / `StaticBody3D` / `CollisionShape3D`（`DropinAssetLoader` 也会递归剥离作为双保险；建筑物理仍由场景规整 `BoxShape3D` 承担）。

### 2.2 材质与 PBR 红线（对齐 `ART_BIBLE.md`）
- **贴图通道**：Metallic-Roughness PBR（`Albedo` sRGB、`Normal` OpenGL `+Y`、`ORM / Roughness+Metallic+AO` 线性），推荐 2K 英雄件 / 1K 道具件。
- **绝不覆盖外部高精材质**：`PlayerVisualController` 与建筑载具加载器在命中 `assets/dropin/` 时，**必须完整保留模型自带的高精 PBR 贴图与材质**，绝不可强行套用回退 Shader。
- **零违规自发光**：主角服装、建筑白昼窗户、普通载具车身 `emissiveFactor` 必须为 `[0, 0, 0]`。

### 2.3 骨骼与功能节点命名契约
- **人形角色（主角 / 特遣兵 / 平民 / 感染者）**：
  - 支持标准 **Humanoid / Mixamo（`mixamorig:*`）** 或 **Rigify（`DEF-*`）** 骨骼；
  - 需配合 `SkeletonProfileHumanoid` 重定向，确保 `AnimationTree`、`BoneAttachment3D` 武器挂点（左右前臂/手骨）与 `BiomassTendrils`（胸椎/双肩/前臂）100% 匹配。
- **军用载具必含层级节点名**（在 Blender 导出 `.glb` 前按此命名空物体/网格节点）：
  - 坦克 / APC：`TurretYaw`（炮塔水平转轴）、`GunPitch`（炮管俯仰轴）、`BarrelMuzzle`（炮口发射点）、`HijackSocket`（顶部舱门劫持挂点）、`Wheel_FL / Wheel_FR / Wheel_RL / Wheel_RR`（轮式车辆）、`EngineDamageAnchor`（冒烟/起火锚点）。
  - 武装直升机：`MainRotor`、`TailRotor`、`GunPitch`、`BarrelMuzzle`、`HijackSocket`、`EngineDamageAnchor`。

### 2.4 音频与 Foley 扩展槽位（Tier-1）
- 如引入外部高质量写实 Foley（步枪齐射、重炮震撼、直升机真实旋翼、拳肉钝击、动态战斗配乐 Stem），可放入 `assets/dropin/audio/` 并保持与 `assets/audio/` 同名 `.wav` / `.ogg`（16-bit 44.1kHz 或 48kHz），由 `AudioDirector` 优先热覆盖。

---

## 3. 目标目录结构与当前内置基线

```text
assets/dropin/
├── hero.glb                                   # [P0-1] 英雄级写实主角
├── taxi.glb                                   # [P0-4] 写实纽约黄出租车
├── animations/
│   ├── AnimationLibrary_Godot_Standard.gltf   # 已内置 CC0 1.0 基础 46 动作库
│   ├── AnimationLibrary_Godot_Standard.bin
│   ├── LICENSE_UAL_CC0.txt
│   └── *.fbx / *.glb                          # [P0-2] Mixamo / 动捕跑酷与战斗动作
├── buildings/                                 # [P0-3] 2–3 栋扫描/精模写实纽约楼
├── characters/                                # [P0-7] 精雕猎手、特遣兵、平民
├── vehicles/                                  # [P0-4/5] 警车、主战坦克、APC、武装直升机
├── props/                                     # [P0-6/8] 高精天台件、街景道具、有机巢穴
├── weapons/                                   # [P0-8] 雕塑级生物质武器挂件
└── audio/                                     # [Tier-1] 可选高精 Foley 与动态配乐 Stem
```

---

## 4. 放入资产后的标准化验证步骤

每放入一批外部资产后，执行以下 3 步完成接驳核验：
1. **重新导入与全量契约门禁**：
   ```bash
   bash tools/verify.sh
   ```
   确认 Godot 正常导入模型、剥离碰撞体、无脚本/骨骼报错且全部自动化测试全绿。
2. **多场景实机截屏核验**：
   ```bash
   mise exec -- godot --path . --windowed --resolution 1280x720 -- --capture-batch=all
   ```
   用 `read_file` 检查 `.tmp/frame_hero_closeup.png`、`frame_default.png`、`frame_glide.png`、`frame_vehicle_heli.png`、`frame_military_base.png` 等截屏，核对身高比例、朝向（背向相机朝 `-Z`）、轮胎/鞋底贴地无悬空、PBR 反射质感与 `ART_BIBLE.md` 黑名单零命中。
3. **版权与隔离管理**：
   - 如使用 `CC-BY` 或商业/个人授权的外部高精度模型，建议仅保留在本地 `assets/dropin/`（或在 `.gitignore` 中排除非 CC0 第三方二进制）以免违反开源仓库分发许可；
   - 如确需随开源仓库分发新资产，必须核验其为 `CC0 1.0` / `MIT` / 允许再分发的 `CC-BY` 并同步完整记录在 [assets/LICENSES.md](../assets/LICENSES.md)。
