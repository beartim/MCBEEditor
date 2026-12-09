# 至深寒意 · 基岩版 ID 对照

数据依据中文 Minecraft Wiki「至深寒意」修订 1547336 和 Mojang 基岩版样本 `v1.26.70.26-preview`，与上一轮正式内容样本 `v1.26.50.4` 逐个注册表比对。数值对应这两个样本之间的更新，后续游戏版本可能调整物品编号。[中文 Wiki](https://zh.minecraft.wiki/w/至深寒意?oldid=1547336) · [Mojang 预览样本](https://github.com/Mojang/bedrock-samples/tree/5da555cdbe85316ba56f4bc233fe1076f2af6ea8) · [来源与校验值](sources.json)

## 方块与对应物品

iOS 首页、存档工具和 Windows 的「基岩版数据值 → 方块 ID」显示旧版 0–255 的方块条目。下表记录预览版的方块和物品 ID，供查阅 Minecraft 数值。现代区块在渲染时使用调色板中的方块标识符和状态。

| 中文名称 | 方块类型 ID | 标识符 | 同名物品原始 ID |
| --- | ---: | --- | ---: |
| 冰锥 | 1502 | `minecraft:icicle` | 857 |
| 冰晶 | 1503 | `minecraft:ice_crystal` | 856 |
| 脆冰 | 1504 | `minecraft:brittle_ice` | -1249 |
| 浮冰砖 | 1505 | `minecraft:packed_ice_bricks` | -1250 |
| 浮冰砖台阶 | 1511 | `minecraft:packed_ice_brick_slab` | -1256 |
| 浮冰砖楼梯 | 1512 | `minecraft:packed_ice_brick_stairs` | -1257 |
| 雕纹浮冰 | 1513 | `minecraft:chiseled_packed_ice` | -1258 |
| 浮冰砖墙 | 1514 | `minecraft:packed_ice_brick_wall` | -1259 |
| 浮冰砖双层台阶 | 1515 | `minecraft:packed_ice_brick_double_slab` | — |
| 雪砖 | 1516 | `minecraft:snow_bricks` | -1261 |
| 雪砖楼梯 | 1517 | `minecraft:snow_brick_stairs` | -1262 |
| 雪砖台阶 | 1518 | `minecraft:snow_brick_slab` | -1263 |
| 雪砖双层台阶 | 1519 | `minecraft:snow_brick_double_slab` | — |
| 雪砖墙 | 1520 | `minecraft:snow_brick_wall` | -1265 |
| 方解石楼梯 | 1521 | `minecraft:calcite_stairs` | -1266 |
| 方解石台阶 | 1522 | `minecraft:calcite_slab` | -1267 |
| 方解石双层台阶 | 1523 | `minecraft:calcite_double_slab` | — |
| 方解石墙 | 1524 | `minecraft:calcite_wall` | -1269 |
| 方解石柱 | 1525 | `minecraft:calcite_pillar` | -1270 |
| 磨制方解石楼梯 | 1526 | `minecraft:polished_calcite_stairs` | -1271 |
| 磨制方解石台阶 | 1527 | `minecraft:polished_calcite_slab` | -1272 |
| 磨制方解石双层台阶 | 1528 | `minecraft:polished_calcite_double_slab` | — |
| 磨制方解石墙 | 1529 | `minecraft:polished_calcite_wall` | -1274 |
| 磨制方解石 | 1530 | `minecraft:polished_calcite` | -1275 |
| 磨制方解石砖楼梯 | 1531 | `minecraft:polished_calcite_brick_stairs` | -1276 |
| 磨制方解石砖台阶 | 1532 | `minecraft:polished_calcite_brick_slab` | -1277 |
| 磨制方解石砖双层台阶 | 1533 | `minecraft:polished_calcite_brick_double_slab` | — |
| 磨制方解石砖墙 | 1534 | `minecraft:polished_calcite_brick_wall` | -1279 |
| 磨制方解石砖 | 1535 | `minecraft:polished_calcite_bricks` | -1280 |
| 雕纹灵魂页岩 | 1536 | `minecraft:chiseled_soulshale` | -1281 |

官方样本在 1505 之后的下一项为 1511。五种双层台阶均有方块类型 ID，物品栏由对应的单层台阶表示。25 个方块有独立的同名物品，另外 3 个新物品如下。

| 中文名称 | 物品原始 ID | 标识符 |
| --- | ---: | --- |
| 冻尸刷怪蛋 | 791 | `minecraft:frostbite_spawn_egg` |
| 音乐唱片（Flurry） | 839 | `minecraft:music_disc_flurry` |
| 冰球 | 855 | `minecraft:ice_ball` |

## 冰冻药水与冰冻之箭

编辑冰冻物品 NBT 时，`Name` 填写下表的物品标识符，`Damage` 填写普通或延长版对应的附加值。

| 变体 | 物品标识符 | 基础物品 ID | 普通 Damage | 延长版 Damage |
| --- | --- | ---: | ---: | ---: |
| 冰冻药水 | `minecraft:potion` | 430 | 47 | 48 |
| 喷溅型冰冻药水 | `minecraft:splash_potion` | 571 | 47 | 48 |
| 滞留型冰冻药水 | `minecraft:lingering_potion` | 572 | 47 | 48 |
| 冰冻之箭 | `minecraft:arrow` | 303 | 48 | 49 |

药水类型注册表收录 `minecraft:freezing` 和 `minecraft:long_freezing`。上述附加值来自对应基岩版物品的数据表。[官方药水类型](Upstream/mojang-potion-effects.json) · [冰冻药水](https://zh.minecraft.wiki/w/冰冻药水?oldid=1539246) · [药箭](https://zh.minecraft.wiki/w/药箭?oldid=1514367)

## 实体、群系、状态效果与魔咒

| 类别 | 名称 | 数字 ID | 标识符 |
| --- | --- | ---: | --- |
| 生物 | 冻尸 | 155 | `minecraft:frostbite` |
| 弹射物 | 冰球 | 156 | `minecraft:ice_ball` |
| 生物群系 | 冰封洞穴 | 196 | `minecraft:ice_caves` |
| 状态效果 | 冰冻 | 38 | `freezing` |

实体表使用短 ID，冰球在实体表为 156，在物品表为 855。实体识别、群系选择与 `fillbiome`、`effect give` / `clear` / `ALL` 都复用对应目录。冰冻状态写入玩家或生物 NBT 的 `ActiveEffects.Id` 为 38。[实体协议枚举](https://mojang.github.io/bedrock-protocol-docs/1.26.70-preview.21/types/actor-type/) · [冰冻数据](https://minecraft.wiki/w/Freezing)

两个官方样本的 42 条魔咒注册记录逐项相同。冰霜行者沿用 ID 25。硫方怪吸收蓝冰后切换为低温原型，仍共用硫方怪的实体 ID。冰裂隙、大型冰锥和冰锥簇属于地物。唱片机循环播放上方箱内的唱片属于行为更新，沿用唱片机的方块标识符。[中文 Wiki](https://zh.minecraft.wiki/w/至深寒意?oldid=1547336)

## 地图颜色

| 范围 | 色值 | 依据 |
| --- | --- | --- |
| 浮冰砖系列、雕纹浮冰（6 种） | `#A0A0FF` | 官方方块定义 |
| 雪砖系列（5 种） | `#FFFFFF` | 官方方块定义 |
| 方解石新增装饰、磨制方解石及砖系列（15 种） | `#D1B1A1` | 官方方块定义 |
| 雕纹灵魂页岩 | `#3A8E8C` | 官方方块定义 |
| 冰晶 | `#A5C4FC` | 原版 `ice_crystal.png` |
| 冰锥 | `#9EBCF8` | 原版 `icicle_middle.png` |
| 脆冰 | `#92B7FD` | 原版 `brittle_ice_0.png` |
| 冰封洞穴 | `#9ABBDD` | 编辑器群系配色 |

27 个方块的色值来自固定预览样本的 `minecraft:map_color`。冰晶、冰锥及脆冰取代表性原版纹理中透明度 ≥128 的像素平均值。地图优先使用用户在 Colors.txt 中指定的颜色，其次是自定义 PNG，最后是内置配色。[逐方块颜色及原始文件校验值](Upstream/block-map-colors.json) · [官方原版纹理](https://github.com/Mojang/bedrock-samples/tree/5da555cdbe85316ba56f4bc233fe1076f2af6ea8/resource_pack/textures/blocks)

### 旧存档的颜色校对

| 类型 | 核对结果 |
| --- | --- |
| 圆石楼梯 | Bedrock 的 `minecraft:stone_stairs` 使用与圆石相同的 `#686868` |
| 红砖双层台阶 | 使用红砖材质色 `#9B5146` |
| 末地石砖 | 楼梯、台阶、双层台阶、墙和完整砖块统一使用 `#D0D18F` |
| 旧版隐形基岩与灰化土 | 分别使用 `#3A3A3A` 和 `#6B4B2A` |
| 合并 ID 的台阶和墙 | 根据数值、`val` 或调色板属性识别材质。深色海晶石台阶、苔石台阶、红砂岩墙等沿用各自的材质色 |
| 旧版强化染色玻璃板 | 数字 ID 191 的附加值区分染色，色值对应现代染色玻璃板 |

历史材质属性来自固定 Bedrock 方块注册表，材质别名按游戏使用的标识符校对。[注册表](Upstream/mojang-blocks.json) · [圆石楼梯](https://minecraft.wiki/w/Cobblestone_stairs) · [深色海晶石台阶](https://minecraft.wiki/w/Dark_prismarine_slab) · [验证记录](VALIDATION.md)
