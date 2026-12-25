# Blacklight — Godot 4.8 实战踩坑与性能避坑库（GODOT_PITFALLS.md）

本文件沉淀本项目在 Godot 4.8（Forward+ / Apple Silicon & Linux CI）实测踩过的硬坑与全仓源码审计暴露的架构陷阱。新建着色器、角色挂件、粒子特效、资源加载器与测试前必查。

---

## 1. 着色器、纹理与 GPU 性能红线
- **Godot 4.8 采样提示**：禁用 `repeat_clamp`，正确关键字为 **`repeat_disable`**。
- **GLSL `mix()` 维度严格**：两侧参数必须同维，例如 `mix(vec3(0.65), vec3(1.25), tex.rgb)`，禁止混用 `float` 与 `vec3`。
- **静态 `const ...: Shader = preload(...)` 导致无头退出 RID 泄漏**：在程序化建筑生成器（如 `manhattan_city_builder.gd`、`city_visual_builder.gd`）中尽量改用运行期 `ResourceLoader.load()`，并在 `_exit_tree()` 中显式清空自定义材质引用，杜绝退出时 `RID leaked` 警告。
- **天空着色器噪声预算**：`sky()` 着色器中严禁每像素堆叠数十层 `fbm5()`（曾出现 13×5 = **65 noise octaves/pixel** 加 `TIME` 导致每帧重算动态天空辐射度），应控制在 `<= 10` 八度或改用预烘焙云层贴图。
- **立面着色器条件采样**：多风格建筑立面 Shader 严禁在判断 `facade_style` 之前无条件采样全部 6–10 张 PBR 纹理；按风格分支采样或合并图集，避免白昼街景片段瓶颈。
- **物理沥青反照率校准**：在 Forward+ ACES + `1.7–1.85` 太阳光下，沥青线性反照率超过 `0.12` 就会把马路晒成惨白水泥板；真实旧沥青必须压在 **`0.06–0.11`** 并配合 `ReflectionProbe`。
- **视差室内映射防负 `t_hit`**：对 `abs(rd.x) > 0.0001` 与 `abs(rd.y) > 0.0001` 包裹整个 `tx`/`ty` 表达式，防止正视立面出现穿帮黑条。
- **无缝极坐标噪声**：禁用 `atan(p.y, p.x)` 接非周期噪声（会在 `-π/+π` 产生硬接缝），改用连续单位圆向量 `p / max(r, 0.001)`。

## 2. GDScript 严格类型与 PCK 导出陷阱
- **`Variant` 返回值禁用 `:=`**：诸如 `get_script()`、无类型数组元素、字典索引返回值必须显式声明类型（如 `var out: Vector3 = v`），否则 `--check-only` 或严格模式下报错。
- **导出 PCK 中 `DirAccess` 扫描 `res://` 必然静默失效**：
  - 严禁使用 `DirAccess.dir_exists_absolute("res://resources/...")` + `file.ends_with(".tres")` 动态枚举资源！Godot 4 导出为 `.pck` 后 `.tres` 会变成 `.tres.remap`，导致目录枚举返回空并回退到过时/错误数据。
  - **正确做法**：维护显式资源清单（静态路径常量表）或使用 Godot 4.4+ 的 `ResourceLoader.list_directory()` 并自动剥离 `.remap` 后缀。
- **跨平台原子存档**：`DirAccess.rename_absolute()` 在 Windows 上遇到已存在目标文件不保证原子覆盖；写入 `.tmp` 并反序列化校验通过后，需兼容目标已存在时的安全替换策略，并在加载时严格校验 `schema_version`。

## 3. 粒子、贴花与 VFX 生命周期陷阱
- **`Gradient.new()` 索引错位（硬边方块粒子元凶）**：新建 `Gradient` 默认已有 `[0.0, 1.0]` 两点；**务必先 `set_color(0, ...)` 与 `set_color(1, ...)`，最后再 `add_point(...)`**，否则外缘点被挤到索引 2 保持 `alpha = 1.0`，渲染出丑陋硬方块粒子。
- **防首帧着色器编译卡顿误杀定时 VFX**：所有定时 VFX（如 `LandingShockwave._process`）必须钳制 `delta = minf(delta, 0.05)`，防止首帧编译卡顿直接触发 `queue_free()`。
- **禁止高频战斗现场 `new()` 材质与碰撞形状**：
  - 严禁在空中每物理帧 `SphereShape3D.new()`（如旧版 `throwable_object.gd`），或每次命中/发射现场构造 `ShaderMaterial` / `GradientTexture1D` / `QuadMesh`（如旧版 `combat_vfx_spawner.gd`、`vehicle_base.gd`）；高频特效与弹丸必须共享资源并走对象池。
- **贴花层级隔离**：地面 `FloorMesh` 设 `layers = 3`，所有地面裂坑/焦痕/油污 Decal 设 `cull_mask = 2`，绝不染到主角靴子、NPC 与车辆外壳。
- **严禁写死截图偏移 Hack**：VFX 子节点必须以真实世界落点为中心对齐，严禁为迎合某一张截图角度把弹坑或地刺向 `-Z` 硬偏移 `1.2–2.4m`。

## 4. 骨骼重定向、动画缓存与挂件陷阱
- **Mixamo 与 Rigify（`DEF-*`）双骨架命名失配**：
  - Mixamo 骨名带 `mixamorig:`（导入后 `:` 变 `_`）且根常带 `0.01`（cm→m）缩放；Blender Rigify 使用 `DEF-spine.002` / `DEF-shoulder.L`。
  - 任何挂件或程序化骨骼特效（如 `BiomassTendrils`）绝不可只硬编码单套后缀（曾导致在 `DEF-*` 主角上 `0/8` 绑定静默失效）；必须通过 `SkeletonProfileHumanoid` 映射或双命名表兜底。
- **`BoneAttachment3D` 缩放逆补偿**：挂接在 `0.01` 缩放骨骼下的米制网格需检测骨骼世界缩放并做 `1.0 / bone_scale` 逆补偿。
- **禁止每刷 NPC / 每次换装深拷贝 64 个动画**：`DropinAssetLoader.load_extra_animations()` 必须按骨骼签名全局缓存已提取的 `AnimationLibrary`；切忌每次实例化角色都重新加载 GLTF 并 `duplicate(true)` 全部动画轨道（曾导致 24 个 NPC 生成 ~1,500 份冗余资源并卡顿主线程）。
- **动画循环与 `In Place`**：`Idle` / `Walk` / `Run` / `Sprint` / `WallRun` 必须设 `Animation.LOOP_LINEAR`；从 Mixamo 下载移动动作务必勾选 **`In Place`**。
- **`VisualRoot` 变换所有权**：`GlideState` 与 `WallSprintState` 控制 `VisualRoot` 倾斜，退出时必须平滑插值归位（严禁 1 帧 `reset_visual_pose()` 硬跳）；`PlayerVisualController` 仅操作 `ModelSlot` 与骨骼。

## 5. 物理、AI、音频与截屏常见坑
- **单一物理移动所有权**：同一 `CharacterBody3D`（如交通车）严禁被外部导演在 `_process()` 中直接改写 `global_position` 同时自身又在 `_physics_process()` 里跑 `move_and_slide()`。
- **避免 60Hz 全员无效射线**：静止 NPC/载具的 `ContactShadow3D` 必须休眠暂停射线；`AiPerception` 与潜行 `LoS` 检测必须共享结果并错峰降频至 `5–10Hz`，杜绝同帧 O(N²) 射线尖峰。
- **音频语义单源触发**：同一事件（载具开火、升级购买、任务完成、载具爆炸）只允许由单一信号驱动 `AudioDirector` 播放一次，严禁业务层既发业务信号又发 `sfx_requested`，且载具开火严禁走主角近战 `attack_performed`。
- **热成像高亮分组隔离**：`vision_highlight.gdshader` 仅挂接于活体单位与热载具引擎白名单，严禁整组套在静态金属瞭望塔、水泥路障或病毒检测门上。
- **CLI 截屏两遍解析**：第一遍先扫完 `--hide-hud`，第二遍再解析 `--capture` / `--capture-scenario=...` / `--capture-batch=...`。
- **Apple M1 Pro 阴影与拉伸**：仅主 `DirectionalLight3D` 开阴影；`project.godot` 必须配置 `display/window/stretch/mode="canvas_items"` 保证非 720p 窗口 UI 不错位。
