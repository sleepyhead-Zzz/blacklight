# Spec 07 — 骨骼动画、写实 VFX 与多总线音频架构（07_AUDIO_VFX_ANIMATION）

> 所属领域：`scripts/player/player_visual_controller.gd`、`scripts/vfx/*`（6 文件）、`scripts/audio/*`（2 文件）、`shaders/*`（17 文件）、`tools/remodel_assets/*`（9 脚本）、`assets/`。与 [ART_BIBLE.md](../ART_BIBLE.md)、[DROPIN_GUIDE.md](../DROPIN_GUIDE.md) 强联动。

---

## 1. 设计意图与原版视听标杆

为什么当前 `v0.4.0` 拥有 2.8 万行代码、40 个 WAV 音效与 17 个着色器，实机看着仍像“街机原型”？根源在**动画混合缺失、程序化低模/3 帧关键帧的硬天花板、VFX 写实度不足以及音频混音失控**：
- **动画质感**：从单层 `AnimationPlayer` 暴躁切帧升级为 **`AnimationTree` 状态机 + 1D/2D 运动混合空间（BlendSpace）+ 上下半身分层遮罩（UpperBody Mask）+ 脚部接触微调**；用真实动捕/手工精调关键帧彻底取代当前仅 `3–5` 帧的 Python Euler 脚本动作；
- **资产与渲染分工明确**：放弃用无头 `bpy` 脚本硬拼主角、猎手、军车与 18 段动作；聚焦 **6–8 个决定生死的英雄级高精 PBR/扫描资产 + 强张力动捕**（详见 [DROPIN_GUIDE.md](../DROPIN_GUIDE.md)），让脚本化资产退居“无头 CI 保底兜底”角色；
- **物理写实 VFX**：重落地、生物质武器、斩击、吞噬溶解、燃烧黑烟与爆炸火光全部具备真实层次、对象池复用与正确空间坐标（消灭硬编码 `-2.4m` 截屏偏移 Hack 与死骨骼触须）；
- **多总线电影级音频**：建立独立 `Master / SFX / Ambience / Music / Voice_Radio / UI` 音频总线，彻底清除 `ProceduralAudio` 与 `AudioDirector` 双重叠播与载具误播 `claw_slash` 的低级 Bug，接入动态战斗配乐层、转速音高调制与多变体写实 Foley。

---

## 2. 核心技术规格与生产契约

### 2.1 骨骼动画架构升级（`AnimationPlayer` → `AnimationTree`）

```mermaid
flowchart LR
    AP["AnimationPlayer<br/>(预缓存标准人形库 + 动捕扩展库)"] --> AT["AnimationTree"]
    AT --> LOCO["LowerBody / FullBody StateMachine<br/>(Idle/Walk/Run/Sprint 1D BlendSpace<br/>+ WallRun + Glide + Jump/Fall/Land)"]
    AT --> UPPER["UpperBody BoneMask Layer<br/>(武器攻击/格挡/抓举/变身/手势叠加)"]
    LOCO --> BLEND["Blend2 / Add2 融合层"]
    UPPER --> BLEND
    BLEND --> PROC["轻量程序化叠加<br/>(转向侧倾 / 相机头部微追随 / 顿帧同步暂停)"]
```

- **标准骨骼与缓存契约**：
  - 所有主角、伪装角色与人形 NPC 统一使用标准 Humanoid 骨骼映射（`SkeletonProfileHumanoid` 兼容 Mixamo 与 `DEF-*` 骨架），避免如 `BiomassTendrils` 只认 Mixamo 骨名导致在 `DEF-*` 上 `0/8` 绑定失效的静默死亡 Bug；
  - `DropinAssetLoader` 必须实现**全局静态动画库缓存（按骨骼签名缓存一次）**，严禁每刷一个 NPC 或每次换装重新加载并 `duplicate(true)` 64 个动画（消灭当前 24 NPC = 1,500 份重复动画资源与主线程卡顿）。
- **核心动作质量门槛（严禁 3–5 帧脚本木偶动作）**：
  - 移动循环（`Idle` / `Walk` / `Jog` / `Sprint` / `WallRun_Up` / `WallRun_Side`）：`>= 24–36` 帧平滑循环，勾选 `In Place`，由 `AnimationTree` 按实际水平速率驱动混合权重，消除脚底滑步；
  - 标志性动作（`Glide_Dive`、`Glide_Flare`、`HeavyLand_3Pt`、`Vault_Car`、`Ledge_Mantle`、`AirDash`、5 种武器各自连招与蓄力技、`Stealth_Consume`、`Hijack_Hatch`）：采用 Mixamo/高质量动捕或 Blender 美术手 K 精修动作（含完整预备帧 Anticipation → 爆发帧 Action → 缓冲帧 Follow-Through）。

### 2.2 写实 VFX 分层与对象池规范
- **统一对象池（`CombatVfxSpawner`）**：预分配并复用高频特效（斩击、枪口火花、受击血雾、爆炸火球、墙跑碎屑），严禁战斗中每次命中 `new()` `ShaderMaterial`/`GradientTexture1D`/`QuadMesh`。
- **关键特效纠偏清单**：
  1. **重落地 & 地刺（`LandingShockwave`）**：**删除所有为单张截图妥协的 `-1.2m ~ -2.4m` `-Z` 硬编码偏移**，全部以真实落点 `Vector3.ZERO` 为中心；替换底部低模棱角灰石块为碎裂沥青薄片与高频飞溅混凝土碎砾；`_exit_tree()` 彻底置空全部材质引用杜绝 RID 泄漏；
  2. **生物质触须（`BiomassTendrils`）**：同时支持 `DEF-*` 与 `mixamorig:*` 双骨名表（或经 `SkeletonProfileHumanoid` 解析），日常状态保持 `0.0` 隐藏，仅在 `AirDash` / `Consume` / `Devastator` / 极端重落地瞬间爆发 `0.25–0.45s` 暗红黑曜石有机触须；
  3. **燃烧残骸烟柱（`burning_wreck_smoke.tscn`）**：彻底替换当前 `frame_street_infected.png` 中的 pitch-black 纯黑圆团，改为底部橙红明火 + 中段深炭灰湍流上升烟柱 + 顶部淡灰消散（使用柔软多帧翻书烟雾贴图或梯度 Alpha 衰减）；
  4. **接触阴影（`ContactShadow3D`）**：改为**移动触发或低频节流（静止单位暂停射线，移动单位 15–20Hz）**，消灭 60Hz 全场景静止物体无效射线检测；
  5. **着色器性能瘦身**：
     - `smog_sky_atmosphere.gdshader`：废除每像素 `65` 层噪声八度（13×`fbm5`），改为预烘焙/低八度（`<= 10` octaves）云雾叠加，关闭无必要的每帧动态天空重算；
     - `manhattan_day_facade.gdshader`：按 `facade_style` 条件采样或合并为纹理图集，禁止每片元无条件采样全部 10 张纹理；
     - 清理 4 个遗留未用着色器（或明确隔离于可选旧操场，不进入主场景预编译管线）。

### 2.3 多总线音频架构与 Foley 规范
- **废除双系统冲突**：将 `ProceduralAudio` 的连续风声合成能力收编或由 `AudioDirector` 统一调度，**主场景严禁同时挂载两套音频播放器重复播放重落地与空冲音效**。
- **标准 `default_bus_layout.tres`（6 条音频总线）**：
  - `Master`（硬限幅器 Limiter `-0.5 dB` 防爆音）
  - `SFX_Player`（主角脚步/变形/近战/吞噬，高优先）
  - `SFX_World`（交火/爆炸/载具/环境，3D 空间衰减 + 距离低通滤波）
  - `Ambience`（三区城市底噪 + 高度/速度风声，随警戒微微避让）
  - `Music`（动态多轨自适应配乐：探索低沉工业脉动 ↔ 战斗高张力弦乐打击乐 ↔ 高警戒追捕急奏，平滑 2.5s 交叉淡入淡出）
  - `UI_Radio`（轮盘/升级/记忆闪回 + 战术无线电简报滤镜音效）
- **修复音频路由 Bug**：
  - `AudioDirector._on_attack_performed()` 仅响应主角近战攻击，**严禁**对载具炮火回退播放 `claw_slash`；
  - 消除 `upgrade_purchased`、`mission_completed`、`web_node_unlocked`、`vehicle_destroyed` 的双信号叠播；
  - 为坦克/APC/直升机增加随速度/油门实时调制的引擎与旋翼音高曲线；为近战/脚步/受击提供 3–5 组随机微变体 Foley。

---

## 3. 场景节点、信号与资产管线边界

- **两条资产管线的清晰边界**：
  - **高精外部/手制资产通道（生产主路，`assets/dropin/`）**：承载 6–8 个决定视觉生死的核心英雄资产与动捕动作，详列于 [DROPIN_GUIDE.md](../DROPIN_GUIDE.md)。
  - **无头 Blender/DSP 脚本通道（CI 兜底与辅助道具，`tools/remodel_assets/`）**：仅用于保证仓库克隆后零外部依赖也能跑通 `bash tools/verify.sh` 的基础可编译资产及程序化辅助贴图/音频，**严禁再投入时间靠 `bpy` 拼装低模汽车、建筑或 4 帧脚本动作去冒充 AAA 美术**，同时须如实修正 `assets/LICENSES.md` 中对 `build_vehicles.py` 溯源的不实描述。

---

## 4. v0.4.0 实机现状与差距拆解

1. **当前总体定级：`动画 L1`、`VFX L1.5`、`Shader L2`、`音频 L1.5`、`资产管线 L1.5`**。
2. **源码与截屏实测缺口清单**：
   - **动画硬伤**：`build_animations.py` 18 段动作每段仅 `3–5` 关键帧（`Glide_Dive` 仅 3 帧），无 `AnimationTree`、无上下半身分层、无 IK、换装/刷怪触发 1,500 份动画深拷贝。
   - **资产天花板**：`build_vehicles.py` 100% 为 129 方块 + 77 圆柱；`hive_core_spire` 为刷红棕色的 `boulder_01` 岩石；主角外套为刚性 `Solidify` 壳体无布料物理；4 栋 20m 模块楼在 400m 内高频重复。
   - **VFX 缺陷**：`BiomassTendrils` 在 `DEF-*` 主角上 `0/8` 骨名失配彻底死亡；`LandingShockwave` 硬编码 `-1.2m ~ -2.4m` 截屏偏移；`CombatVfxSpawner` 零对象池每击 `new()` 材质；燃烧黑烟为不透明纯黑球。
   - **着色器与性能风险**：`smog_sky_atmosphere.gdshader` 每像素 65 层噪声；`manhattan_day_facade.gdshader` 10 采样器无分支全采；`ContactShadow3D` 60Hz 全员静止射线。
   - **音频缺陷**：单 `Master` 总线无混音/配乐；`ProceduralAudio` 与 `AudioDirector` 同场重播；载具每开一炮放一声 `claw_slash`；4 类事件双播。

---

## 5. L2 → L3 验收标准

### 自动化无头测试
- [ ] **骨骼与触须绑定测试**：`BiomassTendrils` 在活跃主角模型（`DEF-*` 与 Mixamo）上成功绑定 `>= 6/8` 挂点，日常强度 `0.0`，空冲/终结技瞬间 `> 0.5`。
- [ ] **动画缓存零重复测试**：连续刷出 10 个 NPC + 执行 3 次换装，动画库仅加载/重定向 1 次，总耗时与内存无线性暴涨。
- [ ] **冲击波零偏移与零泄漏测试**：`LandingShockwave` 各子组件相对落点水平偏移 `<= 0.15m`；`_exit_tree()` 清空材质引用，无头退出零 RID 泄漏。
- [ ] **音频纯洁与多总线测试**：存在 6 条标准音频总线；主场景仅 1 套主音频路由；载具开火、重落地、空冲、升级、任务完成全部**严格单次触发且音效 ID 匹配**。
- [ ] **VFX 对象池与静止阴影休眠测试**：高频 20 次连击不增加新材质分配；静止 NPC 的 `ContactShadow3D` 不触发每帧物理射线。

### 实机截屏与操作体感核验
- [ ] `frame_hero_closeup.png`、`frame_glide.png`、`frame_heavy_land.png`、`frame_street_infected.png` 逐张通过 [ART_BIBLE.md](../ART_BIBLE.md) 黑名单零命中复审。
- [ ] 实机激战（20+ 实体 + 燃烧残骸 + 爆炸 + 终结技）在 Apple M1 Pro 1280×720 下稳态 `>= 60 FPS`，无首帧明显卡顿，音画同步、混音不破音。
