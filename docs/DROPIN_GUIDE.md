# Blacklight 真实 3D 素材一键直链清单（DROPIN_GUIDE）

> **好消息**：我已经帮你**筛完预览图、核验全部免费（CC-BY / CC0）**，并且把 **46 个 CC0 动作库**直接装进去了！
> 你现在只需要点下面 **4 个直链**（需免费登录 Sketchfab），下载 **`glTF / .glb`** 格式拖进对应文件夹，其他全部交给我自动接线、绑骨和调校。

先在 macOS 终端运行这行，直接弹出放置素材的文件夹：

```bash
open /Users/sleepyhead/Code/blacklight/assets/dropin
```

---

## ✅ 第 0 步：Godot 4 标准 46 动作库（已帮你免登录装好！）

已自动安装到 **`assets/dropin/animations/`**：
- `AnimationLibrary_Godot_Standard.gltf` + `.bin` + `LICENSE_UAL_CC0.txt`（Quaternius **CC0**，含 **46 个**标准人形动作：`Idle_Loop`、`Walk_Loop`、`Jog_Fwd_Loop`、`Sprint_Loop`、`Jump_Start`、`Jump_Loop`、`Jump_Land`、`Crouch_Idle_Loop`、`Crouch_Fwd_Loop`、`Roll`、`Punch_Jab`、`Punch_Cross`、`Sword_Attack`、`Hit_Chest` 等）。

> **进阶可选**：如果你还想要更电影化的爬墙/超级英雄落地动捕，可去 [Adobe Mixamo](https://www.mixamo.com/) 下载（`FBX Binary`, 移动类勾 **`In Place`**）丢进 `assets/dropin/animations/`，没必要现在折腾。

---

## 第 1 步：真·Alex Mercer HD 主角（必下，1 分钟）

- **首选直链（已看图确认超还原：灰兜帽 + 白领 + 灰拉链卫衣 + 黑皮衣双白条 + 牛仔裤）**：
  - [Alex Mercer HD（17K 面 · 免费 CC-BY）](https://sketchfab.com/3d-models/alex-mercer-hd-f4542028048940b3a575dfb63fa9ae73)
- 备选（更轻量）：[Prototype Alex Mercer 3D Model（4K 面 · 免费 CC-BY）](https://sketchfab.com/3d-models/prototype-alex-mercer-3d-model-ca5bf5f9b93d469cb14ea5afe6b33403)
- **操作**：点 **Download 3D Model** → 选 **`glTF / .glb`** → 改名为 **`hero.glb`** → 拖进 **`assets/dropin/`**。
- *提示：若该模型本身不带骨骼，告诉我一声——可以顺手丢去 Mixamo 自动点 5 个关节点免费绑骨（1 分钟搞定），然后就能直接复用上面 46 个动作！*

---

## 第 2 步：纽约黄色出租车（强烈推荐，30 秒）

- **直链（已看图确认写实做旧福特皇冠维多利亚黄出租车 + 顶灯 + 价目贴纸）**：
  - [2001 Crown Victoria Taxi Game Prop（19K 面 · 免费 CC-BY）](https://sketchfab.com/3d-models/2001-crown-victoria-taxi-game-prop-2429a825ff1646568e8e6e1453f9c501)
- **操作**：点 **Download 3D Model** → 选 **`glTF / .glb`** → 改名为 **`taxi.glb`** → 拖进 **`assets/dropin/`**。

---

## 第 3 步：真实纽约曼哈顿建筑（强烈推荐，1 分钟）

- **直链 1（经典战前红砖 + 灰石拱顶商铺，窗面反射白昼云天，超适合拼接！）**：
  - [Manhattan modular building（13K 面 · 免费 CC-BY）](https://sketchfab.com/3d-models/manhattan-modular-building-9e1415eced744058b02292bfea053023)
- **直链 2（经典 NYC 棕色石材公寓 + 外挂铁艺防火梯 + 红门檐口）**：
  - [New York Apartment（15K 面 · 免费 CC-BY）](https://sketchfab.com/3d-models/new-york-apartment-a6ea9f1bba3d47febecba02e7c01ec0d)
- **操作**：下载 **`glTF / .glb`**，**不用改名**，全部拖进 **`assets/dropin/buildings/`**。

*(注：下载页还有一个 `City Apartment Building 2 In New York` 自带灰底板易和马路穿插，所以优先下上面 2 栋干净单体建筑。)*

---

## 放完后的目录长这样

```text
assets/dropin/
├── hero.glb                                   （第 1 步 Alex Mercer HD）
├── taxi.glb                                   （第 2 步 皇冠维多利亚黄出租车）
├── animations/
│   ├── AnimationLibrary_Godot_Standard.gltf   ✅ 已帮你装好
│   ├── AnimationLibrary_Godot_Standard.bin    ✅ 已帮你装好
│   └── LICENSE_UAL_CC0.txt                    ✅ 已帮你装好
└── buildings/
    ├── manhattan_modular_building.glb         （第 3 步 红砖拱顶商铺）
    └── new_york_apartment.glb                 （第 3 步 防火梯公寓）
```

> **版权提醒**：上面 4 个 Sketchfab 模型均为 **`CC Attribution`（免费可商用需署名）**，后续公开发布记得在 `assets/LICENSES.md` 补上作者名。

放好之后在新会话直接说一句 **`assets/dropin/ 素材放好了，按 docs/SLICE_1_6_PLAN.md 合体 Phase 2`** 就能直接起飞！
