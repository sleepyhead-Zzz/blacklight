# Blacklight 外部 3D 资产替换指南（DROPIN_GUIDE）

本项目默认已内置完整可运行的 CC0 1.0 重制角色、载具、建筑与 46 动作库。若希望使用自定义的写实 3D 模型覆盖内置资产，可按本指南将 `.glb` / `.gltf` 放入 `assets/dropin/` 目录，由 `DropinAssetLoader` 自动检测并挂载。

目录位于仓库根路径下的 `assets/dropin/`（macOS 可在仓库根目录运行 `open assets/dropin`，Linux 运行 `xdg-open assets/dropin`）。

---

## 0. 标准 46 动作库（已内置）

仓库已在 `assets/dropin/animations/` 内置 Quaternius **CC0 1.0** 人形标准动作库：
- `AnimationLibrary_Godot_Standard.gltf` + `.bin` + `LICENSE_UAL_CC0.txt`（含 46 个标准人形循环与动作片段：`Idle_Loop`、`Walk_Loop`、`Jog_Fwd_Loop`、`Sprint_Loop`、`Jump_Start`、`Jump_Loop`、`Jump_Land`、`Crouch_Idle_Loop`、`Crouch_Fwd_Loop`、`Roll`、`Punch_Jab`、`Punch_Cross`、`Sword_Attack`、`Hit_Chest` 等）。

> **可选扩展**：如需自定义爬墙/着陆动捕片段，可从 [Adobe Mixamo](https://www.mixamo.com/) 导出 `FBX Binary`（移动类动作勾选 `In Place`）放入 `assets/dropin/animations/`。

---

## 1. 自定义主角模型（可选）

将带骨骼或待绑骨的人形 `.glb` 命名为 **`hero.glb`** 并放入 `assets/dropin/`。

- 参考外部社区模型示例（Sketchfab CC-BY，需自行核对署名要求）：
  - [Alex Mercer HD（17K 面 · CC-BY）](https://sketchfab.com/3d-models/alex-mercer-hd-f4542028048940b3a575dfb63fa9ae73)
  - [Prototype Alex Mercer 3D Model（4K 面 · CC-BY）](https://sketchfab.com/3d-models/prototype-alex-mercer-3d-model-ca5bf5f9b93d469cb14ea5afe6b33403)
- 若外部模型不带骨骼，可通过 Mixamo 自动绑骨后导出，以复用 `assets/dropin/animations/` 中的标准动作库。

---

## 2. 自定义纽约出租车（可选）

将 `.glb` 模型命名为 **`taxi.glb`** 放入 `assets/dropin/`。

- 参考示例：[2001 Crown Victoria Taxi Game Prop（19K 面 · CC-BY）](https://sketchfab.com/3d-models/2001-crown-victoria-taxi-game-prop-2429a825ff1646568e8e6e1453f9c501)

---

## 3. 自定义纽约曼哈顿建筑（可选）

将任意单体写实纽约建筑 `.glb` 放入 `assets/dropin/buildings/`（无需重命名，注意优先选择无自带底板的单体建筑以免与地面穿插）。

- 参考示例：
  - [Manhattan modular building（13K 面 · CC-BY）](https://sketchfab.com/3d-models/manhattan-modular-building-9e1415eced744058b02292bfea053023)
  - [New York Apartment（15K 面 · CC-BY）](https://sketchfab.com/3d-models/new-york-apartment-a6ea9f1bba3d47febecba02e7c01ec0d)

---

## 目标目录结构示例

```text
assets/dropin/
├── hero.glb                                   # 可选自定义主角
├── taxi.glb                                   # 可选自定义出租车
├── animations/
│   ├── AnimationLibrary_Godot_Standard.gltf   # 已内置（CC0 1.0）
│   ├── AnimationLibrary_Godot_Standard.bin
│   └── LICENSE_UAL_CC0.txt
└── buildings/
    ├── manhattan_modular_building.glb         # 可选自定义建筑
    └── new_york_apartment.glb
```

> **版权提示**：以上列举的第三方 Sketchfab 示例均为 **`CC Attribution`（需署名）**，未随仓库分发；如在衍生发布中打包了外部模型，请同步在 [assets/LICENSES.md](../assets/LICENSES.md) 中补充原作者署名与协议链接。
