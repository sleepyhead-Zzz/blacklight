# Blacklight — Godot 4.8 & Mixamo 实战踩坑备忘（GODOT_PITFALLS.md）

以下为本项目实测踩过的硬坑，新建着色器、角色挂件、粒子特效与截屏脚本前必查，避免重复返工。

## 1. 着色器与 GDScript 语法
- **Godot 4.8 纹理采样提示**：禁用 `repeat_clamp`，正确关键字为 **`repeat_disable`**。
- **GLSL `mix()` 维度严格**：两侧必须同维，例如 `mix(vec3(0.65), vec3(1.25), conc_tex)`（不能混用 `float` 和 `vec3`）。
- **GDScript 严格类型**：`Variant` 返回值（如 `get_script()`、无类型数组遍历项）禁用 `:=`，必须显式声明类型（如 `var out: Vector3 = v`）。

## 2. 粒子与渐变陷阱
- **`Gradient.new()` 索引错位**：新建 `Gradient` 默认已有 `[0.0, 1.0]` 两个点；**必须先 `set_color(0, ...)` 与 `set_color(1, ...)`，最后再调用 `add_point(...)`**。否则 `add_point` 会把外缘点挤到索引 `2`，导致索引 `1` 改错位置、外边缘 alpha 保持 `1.0`，渲染出硬边方块粒子。

## 3. Mixamo 骨骼与动画重定向
- **缩放与朝向**：Mixamo / `Soldier.glb` 根常带 `0.01`（cm→m）缩放，骨名中 `:` 会被清洗为 `_`；`mixamorig:Hips` 局部 `+Z` 朝世界前方（`-Z`），故风衣下摆向后飘为 **`+X`**。
- **`BoneAttachment3D` 补偿**：挂接在 Mixamo 骨骼下的米制网格需检测骨骼缩放并做 `1.0 / bone_scale` 逆补偿，否则会缩成 1cm 微缩点。
- **循环与原地移动**：在 `_ready()` 给 `Idle` / `Walk` / `Run` / `WallRun` 设置 `Animation.LOOP_LINEAR`；从 Mixamo 下载移动类动作务必勾选 **`In Place`**。
- **`VisualRoot` 所有权**：`GlideState` 与 `WallSprintState` 掌控 `VisualRoot` 自身旋转/位置；`PlayerVisualController` 仅驱动 `ModelSlot` 与 `Skeleton3D`。

## 4. VFX、贴花与防晕性能
- **防首帧编译卡顿误杀**：定时 VFX（如 `LandingShockwave._process`）必须钳制 `delta = minf(delta, 0.05)`，否则着色器编译卡顿后首帧会把特效直接 `queue_free()`。
- **冲击波生命周期**：在 `setup()` 里同步更新 `CraterDecal.size`，粒子爆发只触发一次（勿在 `_ready()` 和 `setup()` 双触发）；波环结束后隐藏面片（`t >= 1.0`），并接入 `F4` 舒适模式衰减（`0.3x`）。
- **无缝极坐标噪声**：禁用 `atan(p.y, p.x)` 接非周期噪声（会在 `-π/+π` 处产生水平接缝），改用连续单位圆向量 `p / max(r, 0.001)`。
- **视差室内映射边界**：对 `abs(rd.x) > 0.0001` 与 `abs(rd.y) > 0.0001` 包裹整个 `tx`/`ty` 表达式，防止正对楼面时选到负 `t_hit` 伪影。
- **贴花视觉层隔离**：地面 `FloorMesh` 设 `layers = 3`，`CraterDecal` 设 `cull_mask = 2`，确保弹坑裂纹只贴地面、绝不染到主角靴子与街边车辆。
- **CLI 截屏两遍解析**：先扫完 `--hide-hud`，第二遍再解析 `--capture` / `--capture-scenario=...`。
- **M1 Pro 帧率预算**：仅 `DirectionalLight3D` 开启 `shadow_enabled = true`，所有次要灯光关闭阴影。
