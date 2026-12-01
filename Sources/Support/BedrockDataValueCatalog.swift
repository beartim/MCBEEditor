import Foundation

// Stable baseline: Bedrock 26.52 / v1.26.50.4; Drop 4 additions: Docs/CatalogSync/Drop4.
// Provenance, legacy group labels and fixed data snapshots: Docs/CatalogSync.

struct BedrockDataValueEntry: Hashable {
    let id: Int
    let identifier: String
    let displayName: String
    let auxiliaryValue: Int?

    init(id: Int, identifier: String, displayName: String, auxiliaryValue: Int? = nil) {
        self.id = id
        self.identifier = identifier
        self.displayName = displayName
        self.auxiliaryValue = auxiliaryValue
    }

    var numericIDText: String { auxiliaryValue.map { "\(id):\($0)" } ?? String(id) }
    var hexadecimalID: String { String(format: "0x%02X", UInt32(truncatingIfNeeded: id)) }
}

enum BedrockDataValueCatalog {
    /// Entity short IDs used by Bedrock's entity type table.
    static let entities: [BedrockDataValueEntry] = [
        value(1, "minecraft:undefined_test_only", "仅测试未定义实体"),
        value(10, "minecraft:chicken", "鸡"),
        value(11, "minecraft:cow", "牛"),
        value(12, "minecraft:pig", "猪"),
        value(13, "minecraft:sheep", "绵羊"),
        value(14, "minecraft:wolf", "狼"),
        value(15, "minecraft:villager", "村民（旧版）"),
        value(16, "minecraft:mooshroom", "哞菇"),
        value(17, "minecraft:squid", "鱿鱼"),
        value(18, "minecraft:rabbit", "兔子"),
        value(19, "minecraft:bat", "蝙蝠"),
        value(20, "minecraft:iron_golem", "铁傀儡"),
        value(21, "minecraft:snow_golem", "雪傀儡"),
        value(22, "minecraft:ocelot", "豹猫"),
        value(23, "minecraft:horse", "马"),
        value(24, "minecraft:donkey", "驴"),
        value(25, "minecraft:mule", "骡"),
        value(26, "minecraft:skeleton_horse", "骷髅马"),
        value(27, "minecraft:zombie_horse", "僵尸马"),
        value(28, "minecraft:polar_bear", "北极熊"),
        value(29, "minecraft:llama", "羊驼"),
        value(30, "minecraft:parrot", "鹦鹉"),
        value(31, "minecraft:dolphin", "海豚"),
        value(32, "minecraft:zombie", "僵尸"),
        value(33, "minecraft:creeper", "苦力怕"),
        value(34, "minecraft:skeleton", "骷髅"),
        value(35, "minecraft:spider", "蜘蛛"),
        value(36, "minecraft:zombie_pigman", "僵尸猪灵"),
        value(37, "minecraft:slime", "史莱姆"),
        value(38, "minecraft:enderman", "末影人"),
        value(39, "minecraft:silverfish", "蠹虫"),
        value(40, "minecraft:cave_spider", "洞穴蜘蛛"),
        value(41, "minecraft:ghast", "恶魂"),
        value(42, "minecraft:magma_cube", "岩浆怪"),
        value(43, "minecraft:blaze", "烈焰人"),
        value(44, "minecraft:zombie_villager", "僵尸村民（旧版）"),
        value(45, "minecraft:witch", "女巫"),
        value(46, "minecraft:stray", "流浪者"),
        value(47, "minecraft:husk", "尸壳"),
        value(48, "minecraft:wither_skeleton", "凋灵骷髅"),
        value(49, "minecraft:guardian", "守卫者"),
        value(50, "minecraft:elder_guardian", "远古守卫者"),
        value(51, "minecraft:npc", "非玩家角色（NPC）"),
        value(52, "minecraft:wither", "凋灵"),
        value(53, "minecraft:ender_dragon", "末影龙"),
        value(54, "minecraft:shulker", "潜影贝"),
        value(55, "minecraft:endermite", "末影螨"),
        value(56, "minecraft:agent", "智能体"),
        value(57, "minecraft:vindicator", "卫道士"),
        value(58, "minecraft:phantom", "幻翼"),
        value(59, "minecraft:ravager", "劫掠兽"),
        value(61, "minecraft:armor_stand", "盔甲架"),
        value(62, "minecraft:tripod_camera", "相机"),
        value(63, "minecraft:player", "玩家"),
        value(64, "minecraft:item", "掉落物"),
        value(65, "minecraft:tnt", "点燃的 TNT"),
        value(66, "minecraft:falling_block", "下落的方块"),
        value(67, "minecraft:moving_block", "移动的方块"),
        value(68, "minecraft:xp_bottle", "附魔之瓶"),
        value(69, "minecraft:xp_orb", "经验球"),
        value(70, "minecraft:eye_of_ender_signal", "末影之眼"),
        value(71, "minecraft:ender_crystal", "末地水晶"),
        value(72, "minecraft:fireworks_rocket", "烟花火箭"),
        value(73, "minecraft:thrown_trident", "三叉戟"),
        value(74, "minecraft:turtle", "海龟"),
        value(75, "minecraft:cat", "猫"),
        value(76, "minecraft:shulker_bullet", "潜影弹"),
        value(77, "minecraft:fishing_hook", "浮漂"),
        value(78, "minecraft:chalkboard", "黑板"),
        value(79, "minecraft:dragon_fireball", "末影龙火球"),
        value(80, "minecraft:arrow", "箭"),
        value(81, "minecraft:snowball", "雪球"),
        value(82, "minecraft:egg", "鸡蛋"),
        value(83, "minecraft:painting", "画"),
        value(84, "minecraft:minecart", "矿车"),
        value(85, "minecraft:fireball", "火球"),
        value(86, "minecraft:splash_potion", "喷溅药水"),
        value(87, "minecraft:ender_pearl", "末影珍珠"),
        value(88, "minecraft:leash_knot", "拴绳结"),
        value(89, "minecraft:wither_skull", "凋灵之首"),
        value(90, "minecraft:boat", "船"),
        value(91, "minecraft:wither_skull_dangerous", "蓝色凋灵之首"),
        value(93, "minecraft:lightning_bolt", "闪电"),
        value(94, "minecraft:small_fireball", "小火球"),
        value(95, "minecraft:area_effect_cloud", "区域效果云"),
        value(96, "minecraft:hopper_minecart", "漏斗矿车"),
        value(97, "minecraft:tnt_minecart", "TNT 矿车"),
        value(98, "minecraft:chest_minecart", "运输矿车"),
        value(100, "minecraft:command_block_minecart", "命令方块矿车"),
        value(101, "minecraft:lingering_potion", "滞留药水"),
        value(102, "minecraft:llama_spit", "羊驼唾沫"),
        value(103, "minecraft:evocation_fang", "尖牙"),
        value(104, "minecraft:evocation_illager", "唤魔者"),
        value(105, "minecraft:vex", "恼鬼"),
        value(106, "minecraft:ice_bomb", "冰弹"),
        value(107, "minecraft:balloon", "气球"),
        value(108, "minecraft:pufferfish", "河豚"),
        value(109, "minecraft:salmon", "鲑鱼"),
        value(110, "minecraft:drowned", "溺尸"),
        value(111, "minecraft:tropicalfish", "热带鱼"),
        value(112, "minecraft:cod", "鳕鱼"),
        value(113, "minecraft:panda", "熊猫"),
        value(114, "minecraft:pillager", "掠夺者"),
        value(115, "minecraft:villager_v2", "村民"),
        value(116, "minecraft:zombie_villager_v2", "僵尸村民"),
        value(117, "minecraft:shield", "盾牌"),
        value(118, "minecraft:wandering_trader", "流浪商人"),
        value(120, "minecraft:elder_guardian_ghost", "远古守卫者幽灵"),
        value(121, "minecraft:fox", "狐狸"),
        value(122, "minecraft:bee", "蜜蜂"),
        value(123, "minecraft:piglin", "猪灵"),
        value(124, "minecraft:hoglin", "疣猪兽"),
        value(125, "minecraft:strider", "炽足兽"),
        value(126, "minecraft:zoglin", "僵尸疣猪兽"),
        value(127, "minecraft:piglin_brute", "猪灵蛮兵"),
        value(128, "minecraft:goat", "山羊"),
        value(129, "minecraft:glow_squid", "发光鱿鱼"),
        value(130, "minecraft:axolotl", "美西螈"),
        value(131, "minecraft:warden", "监守者"),
        value(132, "minecraft:frog", "青蛙"),
        value(133, "minecraft:tadpole", "蝌蚪"),
        value(134, "minecraft:allay", "悦灵"),
        value(138, "minecraft:camel", "骆驼"),
        value(139, "minecraft:sniffer", "嗅探兽"),
        value(140, "minecraft:breeze", "旋风人"),
        value(141, "minecraft:breeze_wind_charge_projectile", "旋风弹"),
        value(142, "minecraft:armadillo", "犰狳"),
        value(143, "minecraft:wind_charge_projectile", "风弹"),
        value(144, "minecraft:bogged", "沼骸"),
        value(145, "minecraft:ominous_item_spawner", "不祥之物生成器"),
        value(146, "minecraft:creaking", "嘎枝"),
        value(147, "minecraft:happy_ghast", "快乐恶魂"),
        value(148, "minecraft:copper_golem", "铜傀儡"),
        value(149, "minecraft:nautilus", "鹦鹉螺"),
        value(150, "minecraft:zombie_nautilus", "僵尸鹦鹉螺"),
        value(151, "minecraft:parched", "焦骸"),
        value(152, "minecraft:camel_husk", "骆驼尸壳"),
        value(153, "minecraft:sulfur_cube", "硫方怪"),
        value(154, "minecraft:cushion", "坐垫"),
        value(155, "minecraft:frostbite", "冻尸"),
        value(156, "minecraft:ice_ball", "冰球"),
        value(157, "minecraft:trader_llama", "行商羊驼"),
        value(218, "minecraft:chest_boat", "运输船"),
    ]

    /// Block type IDs from the Deep Freeze Bedrock registry.
    static let modernBlocks: [BedrockDataValueEntry] = [
        value(1502, "minecraft:icicle", "冰锥"),
        value(1503, "minecraft:ice_crystal", "冰晶"),
        value(1504, "minecraft:brittle_ice", "脆冰"),
        value(1505, "minecraft:packed_ice_bricks", "浮冰砖"),
        value(1511, "minecraft:packed_ice_brick_slab", "浮冰砖台阶"),
        value(1512, "minecraft:packed_ice_brick_stairs", "浮冰砖楼梯"),
        value(1513, "minecraft:chiseled_packed_ice", "雕纹浮冰"),
        value(1514, "minecraft:packed_ice_brick_wall", "浮冰砖墙"),
        value(1515, "minecraft:packed_ice_brick_double_slab", "浮冰砖双层台阶"),
        value(1516, "minecraft:snow_bricks", "雪砖"),
        value(1517, "minecraft:snow_brick_stairs", "雪砖楼梯"),
        value(1518, "minecraft:snow_brick_slab", "雪砖台阶"),
        value(1519, "minecraft:snow_brick_double_slab", "雪砖双层台阶"),
        value(1520, "minecraft:snow_brick_wall", "雪砖墙"),
        value(1521, "minecraft:calcite_stairs", "方解石楼梯"),
        value(1522, "minecraft:calcite_slab", "方解石台阶"),
        value(1523, "minecraft:calcite_double_slab", "方解石双层台阶"),
        value(1524, "minecraft:calcite_wall", "方解石墙"),
        value(1525, "minecraft:calcite_pillar", "方解石柱"),
        value(1526, "minecraft:polished_calcite_stairs", "磨制方解石楼梯"),
        value(1527, "minecraft:polished_calcite_slab", "磨制方解石台阶"),
        value(1528, "minecraft:polished_calcite_double_slab", "磨制方解石双层台阶"),
        value(1529, "minecraft:polished_calcite_wall", "磨制方解石墙"),
        value(1530, "minecraft:polished_calcite", "磨制方解石"),
        value(1531, "minecraft:polished_calcite_brick_stairs", "磨制方解石砖楼梯"),
        value(1532, "minecraft:polished_calcite_brick_slab", "磨制方解石砖台阶"),
        value(1533, "minecraft:polished_calcite_brick_double_slab", "磨制方解石砖双层台阶"),
        value(1534, "minecraft:polished_calcite_brick_wall", "磨制方解石砖墙"),
        value(1535, "minecraft:polished_calcite_bricks", "磨制方解石砖"),
        value(1536, "minecraft:chiseled_soulshale", "雕纹灵魂页岩"),
    ]

    static let deepFreezeItems: [BedrockDataValueEntry] = [
        value(-1281, "minecraft:chiseled_soulshale", "雕纹灵魂页岩"),
        value(-1280, "minecraft:polished_calcite_bricks", "磨制方解石砖"),
        value(-1279, "minecraft:polished_calcite_brick_wall", "磨制方解石砖墙"),
        value(-1277, "minecraft:polished_calcite_brick_slab", "磨制方解石砖台阶"),
        value(-1276, "minecraft:polished_calcite_brick_stairs", "磨制方解石砖楼梯"),
        value(-1275, "minecraft:polished_calcite", "磨制方解石"),
        value(-1274, "minecraft:polished_calcite_wall", "磨制方解石墙"),
        value(-1272, "minecraft:polished_calcite_slab", "磨制方解石台阶"),
        value(-1271, "minecraft:polished_calcite_stairs", "磨制方解石楼梯"),
        value(-1270, "minecraft:calcite_pillar", "方解石柱"),
        value(-1269, "minecraft:calcite_wall", "方解石墙"),
        value(-1267, "minecraft:calcite_slab", "方解石台阶"),
        value(-1266, "minecraft:calcite_stairs", "方解石楼梯"),
        value(-1265, "minecraft:snow_brick_wall", "雪砖墙"),
        value(-1263, "minecraft:snow_brick_slab", "雪砖台阶"),
        value(-1262, "minecraft:snow_brick_stairs", "雪砖楼梯"),
        value(-1261, "minecraft:snow_bricks", "雪砖"),
        value(-1259, "minecraft:packed_ice_brick_wall", "浮冰砖墙"),
        value(-1258, "minecraft:chiseled_packed_ice", "雕纹浮冰"),
        value(-1257, "minecraft:packed_ice_brick_stairs", "浮冰砖楼梯"),
        value(-1256, "minecraft:packed_ice_brick_slab", "浮冰砖台阶"),
        value(-1250, "minecraft:packed_ice_bricks", "浮冰砖"),
        value(-1249, "minecraft:brittle_ice", "脆冰"),
        value(303, "minecraft:arrow", "冰冻之箭", auxiliaryValue: 48),
        value(303, "minecraft:arrow", "冰冻之箭（延长版）", auxiliaryValue: 49),
        value(430, "minecraft:potion", "冰冻药水", auxiliaryValue: 47),
        value(430, "minecraft:potion", "冰冻药水（延长版）", auxiliaryValue: 48),
        value(571, "minecraft:splash_potion", "喷溅型冰冻药水", auxiliaryValue: 47),
        value(571, "minecraft:splash_potion", "喷溅型冰冻药水（延长版）", auxiliaryValue: 48),
        value(572, "minecraft:lingering_potion", "滞留型冰冻药水", auxiliaryValue: 47),
        value(572, "minecraft:lingering_potion", "滞留型冰冻药水（延长版）", auxiliaryValue: 48),
        value(791, "minecraft:frostbite_spawn_egg", "冻尸刷怪蛋"),
        value(839, "minecraft:music_disc_flurry", "音乐唱片（Flurry）"),
        value(855, "minecraft:ice_ball", "冰球"),
        value(856, "minecraft:ice_crystal", "冰晶"),
        value(857, "minecraft:icicle", "冰锥"),
    ]

    /// Numeric status-effect IDs from the Bedrock data-values table.
    static let statusEffects: [BedrockDataValueEntry] = [
        value(1, "speed", "迅捷"),
        value(2, "slowness", "缓慢"),
        value(3, "haste", "急迫"),
        value(4, "mining_fatigue", "挖掘疲劳"),
        value(5, "strength", "力量"),
        value(6, "instant_health", "瞬间治疗"),
        value(7, "instant_damage", "瞬间伤害"),
        value(8, "jump_boost", "跳跃提升"),
        value(9, "nausea", "反胃"),
        value(10, "regeneration", "生命恢复"),
        value(11, "resistance", "抗性提升"),
        value(12, "fire_resistance", "抗火"),
        value(13, "water_breathing", "水下呼吸"),
        value(14, "invisibility", "隐身"),
        value(15, "blindness", "失明"),
        value(16, "night_vision", "夜视"),
        value(17, "hunger", "饥饿"),
        value(18, "weakness", "虚弱"),
        value(19, "poison", "中毒"),
        value(20, "wither", "凋零"),
        value(21, "health_boost", "生命提升"),
        value(22, "absorption", "伤害吸收"),
        value(23, "saturation", "饱和"),
        value(24, "levitation", "飘浮"),
        value(25, "fatal_poison", "中毒（致命）"),
        value(26, "conduit_power", "潮涌能量"),
        value(27, "slow_falling", "缓降"),
        value(28, "bad_omen", "不祥之兆"),
        value(29, "village_hero", "村庄英雄"),
        value(30, "darkness", "黑暗"),
        value(31, "trial_omen", "试炼之兆"),
        value(32, "wind_charged", "蓄风"),
        value(33, "weaving", "盘丝"),
        value(34, "oozing", "渗浆"),
        value(35, "infested", "寄生"),
        value(36, "raid_omen", "袭击之兆"),
        value(37, "breath_of_the_nautilus", "鹦鹉螺之息"),
        value(38, "freezing", "冰冻"),
    ]

    /// Numeric/string biome IDs shared by the map UI and command parser.
    static let biomes: [BedrockDataValueEntry] = [
        value(0, "minecraft:ocean", "海洋"),
        value(1, "minecraft:plains", "平原"),
        value(2, "minecraft:desert", "沙漠"),
        value(3, "minecraft:extreme_hills", "峭壁"),
        value(4, "minecraft:forest", "森林"),
        value(5, "minecraft:taiga", "针叶林"),
        value(6, "minecraft:swampland", "沼泽"),
        value(7, "minecraft:river", "河流"),
        value(8, "minecraft:hell", "下界荒地"),
        value(9, "minecraft:the_end", "末地"),
        value(10, "minecraft:legacy_frozen_ocean", "旧版冻洋"),
        value(11, "minecraft:frozen_river", "冻河"),
        value(12, "minecraft:ice_plains", "雪原"),
        value(13, "minecraft:ice_mountains", "雪山"),
        value(14, "minecraft:mushroom_island", "蘑菇岛"),
        value(15, "minecraft:mushroom_island_shore", "蘑菇岛岸"),
        value(16, "minecraft:beach", "沙滩"),
        value(17, "minecraft:desert_hills", "沙漠丘陵"),
        value(18, "minecraft:forest_hills", "森林丘陵"),
        value(19, "minecraft:taiga_hills", "针叶林丘陵"),
        value(20, "minecraft:extreme_hills_edge", "峭壁边缘"),
        value(21, "minecraft:jungle", "丛林"),
        value(22, "minecraft:jungle_hills", "丛林丘陵"),
        value(23, "minecraft:jungle_edge", "丛林边缘"),
        value(24, "minecraft:deep_ocean", "深海"),
        value(25, "minecraft:stone_beach", "石岸"),
        value(26, "minecraft:cold_beach", "积雪沙滩"),
        value(27, "minecraft:birch_forest", "桦木森林"),
        value(28, "minecraft:birch_forest_hills", "桦木森林丘陵"),
        value(29, "minecraft:roofed_forest", "黑森林"),
        value(30, "minecraft:cold_taiga", "积雪针叶林"),
        value(31, "minecraft:cold_taiga_hills", "积雪针叶林丘陵"),
        value(32, "minecraft:mega_taiga", "巨型针叶林"),
        value(33, "minecraft:mega_taiga_hills", "巨型针叶林丘陵"),
        value(34, "minecraft:extreme_hills_plus_trees", "繁茂峭壁"),
        value(35, "minecraft:savanna", "热带草原"),
        value(36, "minecraft:savanna_plateau", "热带高原"),
        value(37, "minecraft:mesa", "恶地"),
        value(38, "minecraft:mesa_plateau_stone", "繁茂恶地高原"),
        value(39, "minecraft:mesa_plateau", "恶地高原"),
        value(40, "minecraft:warm_ocean", "暖水海洋"),
        value(41, "minecraft:deep_warm_ocean", "暖水深海"),
        value(42, "minecraft:lukewarm_ocean", "温水海洋"),
        value(43, "minecraft:deep_lukewarm_ocean", "温水深海"),
        value(44, "minecraft:cold_ocean", "冷水海洋"),
        value(45, "minecraft:deep_cold_ocean", "冷水深海"),
        value(46, "minecraft:frozen_ocean", "冻洋"),
        value(47, "minecraft:deep_frozen_ocean", "封冻深海"),
        value(48, "minecraft:bamboo_jungle", "竹林"),
        value(49, "minecraft:bamboo_jungle_hills", "竹林丘陵"),
        value(129, "minecraft:sunflower_plains", "向日葵平原"),
        value(130, "minecraft:desert_mutated", "沙漠湖泊"),
        value(131, "minecraft:extreme_hills_mutated", "沙砾山地"),
        value(132, "minecraft:flower_forest", "繁花森林"),
        value(133, "minecraft:taiga_mutated", "针叶林山地"),
        value(134, "minecraft:swampland_mutated", "沼泽丘陵"),
        value(140, "minecraft:ice_plains_spikes", "冰刺之地"),
        value(149, "minecraft:jungle_mutated", "变种丛林"),
        value(151, "minecraft:jungle_edge_mutated", "变种丛林边缘"),
        value(155, "minecraft:birch_forest_mutated", "原始桦木森林"),
        value(156, "minecraft:birch_forest_hills_mutated", "高大桦木丘陵"),
        value(157, "minecraft:roofed_forest_mutated", "黑森林丘陵"),
        value(158, "minecraft:cold_taiga_mutated", "积雪针叶林山地"),
        value(160, "minecraft:redwood_taiga_mutated", "原始云杉针叶林"),
        value(161, "minecraft:redwood_taiga_hills_mutated", "巨型云杉针叶林丘陵"),
        value(162, "minecraft:extreme_hills_plus_trees_mutated", "沙砾山地+"),
        value(163, "minecraft:savanna_mutated", "风袭热带草原"),
        value(164, "minecraft:savanna_plateau_mutated", "破碎热带高原"),
        value(165, "minecraft:mesa_bryce", "风蚀恶地"),
        value(166, "minecraft:mesa_plateau_stone_mutated", "变种繁茂恶地高原"),
        value(167, "minecraft:mesa_plateau_mutated", "变种恶地高原"),
        value(178, "minecraft:soulsand_valley", "灵魂沙峡谷"),
        value(179, "minecraft:crimson_forest", "绯红森林"),
        value(180, "minecraft:warped_forest", "诡异森林"),
        value(181, "minecraft:basalt_deltas", "玄武岩三角洲"),
        value(182, "minecraft:jagged_peaks", "尖峭山峰"),
        value(183, "minecraft:frozen_peaks", "冰封山峰"),
        value(184, "minecraft:snowy_slopes", "积雪山坡"),
        value(185, "minecraft:grove", "雪林"),
        value(186, "minecraft:meadow", "草甸"),
        value(187, "minecraft:lush_caves", "繁茂洞穴"),
        value(188, "minecraft:dripstone_caves", "溶洞"),
        value(189, "minecraft:stony_peaks", "裸岩山峰"),
        value(190, "minecraft:deep_dark", "深暗之域"),
        value(191, "minecraft:mangrove_swamp", "红树林沼泽"),
        value(192, "minecraft:cherry_grove", "樱花树林"),
        value(193, "minecraft:pale_garden", "苍白之园"),
        value(194, "minecraft:sulfur_caves", "硫磺洞穴"),
        value(195, "minecraft:dappled_forest", "斑驳森林"),
        value(196, "minecraft:ice_caves", "冰封洞穴"),
    ]

    /// Numeric enchantment IDs from the Bedrock data-values table.
    static let enchantments: [BedrockDataValueEntry] = [
        value(0, "protection", "保护"),
        value(1, "fire_protection", "火焰保护"),
        value(2, "feather_falling", "摔落缓冲"),
        value(3, "blast_protection", "爆炸保护"),
        value(4, "projectile_protection", "弹射物保护"),
        value(5, "thorns", "荆棘"),
        value(6, "respiration", "水下呼吸"),
        value(7, "depth_strider", "深海探索者"),
        value(8, "aqua_affinity", "水下速掘"),
        value(9, "sharpness", "锋利"),
        value(10, "smite", "亡灵杀手"),
        value(11, "bane_of_arthropods", "节肢杀手"),
        value(12, "knockback", "击退"),
        value(13, "fire_aspect", "火焰附加"),
        value(14, "looting", "抢夺"),
        value(15, "efficiency", "效率"),
        value(16, "silk_touch", "精准采集"),
        value(17, "unbreaking", "耐久"),
        value(18, "fortune", "时运"),
        value(19, "power", "力量"),
        value(20, "punch", "冲击"),
        value(21, "flame", "火矢"),
        value(22, "infinity", "无限"),
        value(23, "luck_of_the_sea", "海之眷顾"),
        value(24, "lure", "饵钓"),
        value(25, "frost_walker", "冰霜行者"),
        value(26, "mending", "经验修补"),
        value(27, "binding", "绑定诅咒"),
        value(28, "vanishing", "消失诅咒"),
        value(29, "impaling", "穿刺"),
        value(30, "riptide", "激流"),
        value(31, "loyalty", "忠诚"),
        value(32, "channeling", "引雷"),
        value(33, "multishot", "多重射击"),
        value(34, "piercing", "穿透"),
        value(35, "quick_charge", "快速装填"),
        value(36, "soul_speed", "灵魂疾行"),
        value(37, "swift_sneak", "迅捷潜行"),
        value(38, "wind_burst", "风爆"),
        value(39, "density", "致密"),
        value(40, "breach", "破甲"),
        value(41, "lunge", "戳刺（突进）"),
    ]

    private static let entityEntriesByID: [Int: BedrockDataValueEntry] = {
        Dictionary(uniqueKeysWithValues: entities.map { ($0.id, $0) })
    }()

    private static let entityEntriesByIdentifier: [String: BedrockDataValueEntry] = {
        Dictionary(uniqueKeysWithValues: entities.map { ($0.identifier.lowercased(), $0) })
    }()

    private static let biomeEntriesByIdentifier: [String: BedrockDataValueEntry] = {
        Dictionary(uniqueKeysWithValues: biomes.map { ($0.identifier.lowercased(), $0) })
    }()

    static func biome(forIdentifier identifier: String) -> BedrockDataValueEntry? {
        biomeEntriesByIdentifier[identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    static func entity(forNumericID id: Int64) -> BedrockDataValueEntry? {
        guard id >= Int64(Int.min), id <= Int64(Int.max) else { return nil }
        return entityEntriesByID[Int(id)]
    }

    static func entity(forIdentifier identifier: String) -> BedrockDataValueEntry? {
        entityEntriesByIdentifier[identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    static func entityIdentifier(forRawValue rawValue: String) -> String? {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let decimal = Int64(value), let entry = entity(forNumericID: decimal) {
            return entry.identifier
        }
        if value.lowercased().hasPrefix("0x"),
           let hexadecimal = Int64(value.dropFirst(2), radix: 16),
           let entry = entity(forNumericID: hexadecimal) {
            return entry.identifier
        }
        return value
    }

    static func search(_ entries: [BedrockDataValueEntry], query rawQuery: String) -> [BedrockDataValueEntry] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return entries }
        return entries.filter { entry in
            entry.numericIDText.contains(query)
                || entry.hexadecimalID.lowercased().contains(query)
                || entry.identifier.lowercased().contains(query)
                || entry.displayName.lowercased().contains(query)
        }
    }

    private static func value(_ id: Int, _ identifier: String, _ displayName: String, auxiliaryValue: Int? = nil) -> BedrockDataValueEntry {
        BedrockDataValueEntry(id: id, identifier: identifier, displayName: displayName, auxiliaryValue: auxiliaryValue)
    }
}
