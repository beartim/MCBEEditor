import Foundation

struct CommandBlockCoordinate: Hashable {
    let x: Int64
    let y: Int32
    let z: Int64
}

enum CommandBlockEntitySpec {
    case preserve
    case empty
    case template(tags: [NBTNamedTag])

    static func parse(_ text: String) throws -> CommandBlockEntitySpec {
        if text.lowercased() == "preserve" { return .preserve }
        if text.lowercased() == "empty" { return .empty }
        guard text.hasPrefix("'") else {
            throw MCBEEditorError.malformedData("方块实体参数必须为 preserve、empty 或完整 MCBE-SNBT 标签")
        }
        let tags = try WorldCommandParser.parseStates(text)
        return .template(tags: tags.filter { !["x", "y", "z"].contains($0.name.lowercased()) })
    }

    func validate(in region: CommandBlockBox) throws {
        guard case .template = self else { return }
        _ = try document(at: region.minimum)
        _ = try document(at: region.maximum)
    }

    func document(at position: CommandBlockCoordinate) throws -> NBTDocument {
        guard case .template(let tags) = self else {
            throw MCBEEditorError.malformedData("没有方块实体模板")
        }
        guard let x = Int32(exactly: position.x), let z = Int32(exactly: position.z) else {
            throw MCBEEditorError.malformedData("方块实体目标坐标超出 Int32 范围")
        }
        var output = tags
        output.append(contentsOf: [
            NBTNamedTag(name: "x", value: .int(x)),
            NBTNamedTag(name: "y", value: .int(position.y)),
            NBTNamedTag(name: "z", value: .int(z))
        ])
        return NBTDocument(rootName: "", root: .compound(output))
    }

    static func coordinate(in root: NBTValue) -> CommandBlockCoordinate? {
        guard case .compound(let tags) = root else { return nil }
        var numbers = [Int32]()
        for name in ["x", "y", "z"] {
            let matches = tags.filter { $0.name.lowercased() == name }
            guard matches.count == 1, [.byte, .short, .int, .long].contains(matches[0].value.type),
                  let number = matches[0].value.integerValue(), let exact = Int32(exactly: number) else { return nil }
            numbers.append(exact)
        }
        return CommandBlockCoordinate(x: Int64(numbers[0]), y: numbers[1], z: Int64(numbers[2]))
    }

}

/// Floating-point world coordinates used by commands that read or write entity Pos.
/// Block-editing commands intentionally continue to use CommandBlockCoordinate.
struct CommandEntityCoordinate: Hashable {
    let x: Double
    let y: Double
    let z: Double
}

struct CommandEntityBox: Hashable {
    let minimum: CommandEntityCoordinate
    let maximum: CommandEntityCoordinate

    init(_ first: CommandEntityCoordinate, _ second: CommandEntityCoordinate) {
        minimum = CommandEntityCoordinate(x: min(first.x, second.x), y: min(first.y, second.y), z: min(first.z, second.z))
        maximum = CommandEntityCoordinate(x: max(first.x, second.x), y: max(first.y, second.y), z: max(first.z, second.z))
    }

    func contains(x: Double, y: Double, z: Double) -> Bool {
        x >= minimum.x && x <= maximum.x
            && y >= minimum.y && y <= maximum.y
            && z >= minimum.z && z <= maximum.z
    }
}

struct CommandBlockBox: Hashable {
    let minimum: CommandBlockCoordinate
    let maximum: CommandBlockCoordinate

    init(_ first: CommandBlockCoordinate, _ second: CommandBlockCoordinate) {
        self.minimum = CommandBlockCoordinate(
            x: min(first.x, second.x),
            y: min(first.y, second.y),
            z: min(first.z, second.z)
        )
        self.maximum = CommandBlockCoordinate(
            x: max(first.x, second.x),
            y: max(first.y, second.y),
            z: max(first.z, second.z)
        )
    }

    var volume: UInt64? {
        guard let width = Self.inclusiveSpan(minimum.x, maximum.x),
              let height = Self.inclusiveSpan(Int64(minimum.y), Int64(maximum.y)),
              let depth = Self.inclusiveSpan(minimum.z, maximum.z) else { return nil }
        let (plane, overflow1) = width.multipliedReportingOverflow(by: height)
        let (volume, overflow2) = plane.multipliedReportingOverflow(by: depth)
        return overflow1 || overflow2 ? nil : volume
    }

    private static func inclusiveSpan(_ minimum: Int64, _ maximum: Int64) -> UInt64? {
        let (difference, overflow) = maximum.subtractingReportingOverflow(minimum)
        guard !overflow, difference >= 0 else { return nil }
        let (inclusive, plusOverflow) = UInt64(difference).addingReportingOverflow(1)
        return plusOverflow ? nil : inclusive
    }

    func contains(_ coordinate: CommandBlockCoordinate) -> Bool {
        (minimum.x...maximum.x).contains(coordinate.x)
            && (minimum.y...maximum.y).contains(coordinate.y)
            && (minimum.z...maximum.z).contains(coordinate.z)
    }

    func intersects(_ other: CommandBlockBox) -> Bool {
        minimum.x <= other.maximum.x && maximum.x >= other.minimum.x
            && minimum.y <= other.maximum.y && maximum.y >= other.minimum.y
            && minimum.z <= other.maximum.z && maximum.z >= other.minimum.z
    }
}

struct CommandCloneTraversal {
    let startX: Int64
    let startY: Int32
    let startZ: Int64
    let stepX: Int64
    let stepY: Int32
    let stepZ: Int64

    init(source: CommandBlockBox, target: CommandBlockBox, sameDimension: Bool) {
        let overlaps = sameDimension && source.intersects(target)
        let deltaX = target.minimum.x - source.minimum.x
        let deltaY = target.minimum.y - source.minimum.y
        let deltaZ = target.minimum.z - source.minimum.z
        stepX = overlaps && deltaX > 0 ? -1 : 1
        stepY = overlaps && deltaY > 0 ? -1 : 1
        stepZ = overlaps && deltaZ > 0 ? -1 : 1
        startX = stepX > 0 ? source.minimum.x : source.maximum.x
        startY = stepY > 0 ? source.minimum.y : source.maximum.y
        startZ = stepZ > 0 ? source.minimum.z : source.maximum.z
    }
}

struct CommandBlockStateSpec {
    let name: String
    let states: [NBTNamedTag]

    var isAir: Bool {
        BedrockBlockIdentifier.isAir(name)
    }

    func modernState(version: Int32?) -> BedrockBlockState {
        var tags = [
            NBTNamedTag(name: "name", value: .string(name)),
            NBTNamedTag(name: "states", value: .compound(states))
        ]
        tags.append(NBTNamedTag(name: "version", value: .int(version ?? BedrockBlockState.defaultPaletteVersion)))
        return BedrockBlockState(nbt: .compound(tags), legacyID: nil, legacyData: nil)
    }

    func canRemainLegacy(layer: Int) -> Bool {
        guard layer == 0 || layer == 1,
              let block = BedrockLegacyBlockCatalog.block(forIdentifier: name), (0...255).contains(block.id),
              let data = BedrockLegacyBlockStateConverter.numericData(for: modernState(version: nil)) else { return false }
        return layer == 1 || data <= 15
    }

    func legacyState() throws -> BedrockBlockState {
        guard let block = BedrockLegacyBlockCatalog.block(forIdentifier: name), (0...255).contains(block.id) else {
            throw MCBEEditorError.unsupported("方块 \(name) 没有可用的旧版数字 ID")
        }
        guard let data = BedrockLegacyBlockStateConverter.numericData(for: modernState(version: nil)) else {
            throw MCBEEditorError.unsupported("旧版数字 ID 无法无损表示 \(name) 的 states")
        }
        return BedrockBlockState(nbt: nil, legacyID: UInt16(block.id), legacyData: data)
    }
}

enum CommandTarget: Hashable {
    case uniqueID(Int64)
    case localPlayer
    case allPlayers
    case allEntities
    case identifier(String)
    case region(dimension: Int32, bounds: CommandEntityBox)

    var displayText: String {
        switch self {
        case .uniqueID(let value): return String(value)
        case .localPlayer: return "@s"
        case .allPlayers: return "@a"
        case .allEntities: return "@e"
        case .identifier(let value): return value
        case .region(let dimension, _): return "\(WorldCommandParser.dimensionName(for: dimension)) 的坐标范围"
        }
    }
}

enum CommandTeleportY: Hashable {
    /// `integerLiteral` records how the user typed the coordinate. `70` and
    /// `70.0` have the same numeric value but deliberately have different
    /// player-position semantics.
    case fixed(Double, integerLiteral: Bool)
    case automatic

    var displayText: String {
        switch self {
        case .fixed(let value, _): return WorldCommandParser.coordinateText(value)
        case .automatic: return "Auto"
        }
    }

    var addsPlayerEyeHeight: Bool {
        switch self {
        case .automatic: return true
        case .fixed(_, let integerLiteral): return integerLiteral
        }
    }
}

enum CommandWeatherCondition: String {
    case clear
    case rain
    case thunder
}

struct CommandWeatherSettings {
    let condition: CommandWeatherCondition
    let duration: Int32?
    let intensity: Float?
    let automaticChange: Bool
}

enum CommandTimeQuery: String {
    case daytime
    case gametime
    case day
}

enum CommandTimePeriod: String {
    case day
    case sunset
    case night
    case sunrise
    case noon
    case midnight

    var startTick: Int64 {
        switch self {
        case .day: return 0
        case .noon: return 6_000
        case .sunset: return 12_001
        case .night: return 13_801
        case .midnight: return 18_000
        case .sunrise: return 22_201
        }
    }
}

enum CommandTimeOperation {
    case query(CommandTimeQuery)
    case add(Int64)
    case set(Int64)
    case ceil(CommandTimePeriod)
    case floor(CommandTimePeriod)
}

enum CommandExperienceOperation {
    case add(target: CommandTarget, delta: Int64)
    case addLevel(target: CommandTarget, delta: Int64)
    case level(target: CommandTarget, value: Int32)
    case percent(target: CommandTarget, progress: Float)
    case query(target: CommandTarget)
    case set(target: CommandTarget, total: Int64)
}

struct CommandBiomeID: Hashable {
    /// Raw 32-bit value stored by Data3D. Numeric input need not exist in the catalog.
    let rawValue: UInt32
    let displayText: String
}

enum CommandGiveSlot: Hashable {
    case automatic
    case indexed(Int8)

    var displayText: String {
        switch self {
        case .automatic: return "Auto"
        case .indexed(let value): return String(value)
        }
    }
}

enum ParsedWorldCommand {
    case help(command: String?)
    case info
    case dimensionQuery
    case dimensionEmpty(target: String)
    case dimensionPurge(target: String)
    case dimensionAdd(name: String, id: Int32)
    case entity(dimension: Int32?, region: CommandEntityBox?, target: CommandTarget = .allEntities)
    case clear(target: CommandTarget)
    case clearSpawnPoint(target: CommandTarget)
    case give(target: CommandTarget, slot: CommandGiveSlot, itemIdentifier: String, count: Int64, itemTags: [NBTNamedTag])
    case kill(target: CommandTarget, killCreativePlayers: Bool)
    case kick(target: CommandTarget)
    case summon(identifier: String, dimension: Int32, position: CommandEntityCoordinate, additions: [NBTNamedTag], uniqueID: Int64? = nil)
    case summonNBT(tags: [NBTNamedTag])
    case effect(operation: CommandEffectOperation, target: CommandTarget, selection: CommandEffectSelection)
    case clone(
        sourceDimension: Int32,
        source: CommandBlockBox,
        targetDimension: Int32,
        destination: CommandBlockCoordinate
    )
    case fill(
        targetDimension: Int32,
        region: CommandBlockBox,
        storages: [CommandBlockStateSpec],
        blockEntity: CommandBlockEntitySpec = .empty
    )
    case fillBiome(targetDimension: Int32, region: CommandBlockBox, biome: CommandBiomeID)
    case setBlock(
        targetDimension: Int32,
        position: CommandBlockCoordinate,
        storages: [CommandBlockStateSpec],
        blockEntity: CommandBlockEntitySpec = .empty
    )
    case getBlock(targetDimension: Int32, position: CommandBlockCoordinate)
    case chunk(operation: CommandChunkOperation)
    case storage(operation: CommandStorageOperation)
    case setWorldSpawn(position: CommandBlockCoordinate)
    case spawnPoint(target: CommandTarget, dimension: Int32, position: CommandBlockCoordinate)
    case teleport(target: CommandTarget, dimension: Int32, x: Double, y: CommandTeleportY, z: Double)
    case spread(target: CommandTarget)
    case dayLock(locked: Bool)
    case weatherQuery
    case weather(settings: CommandWeatherSettings)
    case time(operation: CommandTimeOperation)
    case experience(operation: CommandExperienceOperation)
    case structure(operation: CommandStructureOperation)
    case tickingArea(operation: CommandTickingAreaOperation)
}


enum CommandChunkOperation {
    case query(dimension: Int32?, x: Int32?, z: Int32?)
    case empty(dimension: Int32, x: Int32, z: Int32)
    case regenerate(dimension: Int32, x: Int32, z: Int32)
    case regenerateDeepslate(x: Int32, z: Int32)
}

enum CommandStorageOperation {
    case query(dimension: Int32, position: CommandBlockCoordinate)
    case set(dimension: Int32, position: CommandBlockCoordinate, layer: Int, block: CommandBlockStateSpec)
    case delete(dimension: Int32, position: CommandBlockCoordinate, layer: Int)
    case clear(dimension: Int32, position: CommandBlockCoordinate, keepThroughLayer: UInt8)
}

enum CommandStructureOperation {
    case query
    case importFile(name: String?)
    case exportFile(format: StructureFileFormat, name: String?)
    case save(name: String, dimension: Int32, region: CommandBlockBox)
    case load(name: String, dimension: Int32, destination: CommandBlockCoordinate)
    case delete(name: String?)
}

struct CommandTickingAreaSpec {
    let dimension: Int32
    let isCircle: Bool
    let minimumX: Int32
    let minimumZ: Int32
    let maximumX: Int32
    let maximumZ: Int32
    let name: String
    let preload: Bool
}

enum CommandTickingAreaOperation {
    case add(CommandTickingAreaSpec)
    case delete(name: String?)
    case list(dimension: Int32?)
}

enum CommandEffectSelection {
    case all
    case single(BedrockDataValueEntry)

    var displayText: String {
        switch self {
        case .all: return "ALL"
        case .single(let entry): return entry.identifier
        }
    }

    var entries: [BedrockDataValueEntry] {
        switch self {
        case .all: return BedrockDataValueCatalog.statusEffects
        case .single(let entry): return [entry]
        }
    }
}

enum CommandEffectOperation {
    case give(duration: Int32, amplifier: UInt8)
    case clear
}

enum CommandEffectNBT {
    static let rootName = "ActiveEffects"

    static func applying(
        operation: CommandEffectOperation,
        selection: CommandEffectSelection,
        to root: NBTValue
    ) throws -> (value: NBTValue, changed: Bool) {
        guard case .compound(var rootTags) = root else {
            throw MCBEEditorError.malformedData("实体或玩家的 NBT 根必须是 Compound")
        }
        let matchingIndexes = rootTags.indices.filter {
            rootTags[$0].name.caseInsensitiveCompare(rootName) == .orderedSame
        }
        guard matchingIndexes.count <= 1 else {
            throw MCBEEditorError.malformedData("NBT 根中存在多个 ActiveEffects 标签")
        }
        let activeIndex = matchingIndexes.first

        switch operation {
        case .give(let duration, let amplifier):
            var existing = try activeIndex.map { try effectValues(from: rootTags[$0].value) } ?? []
            let requestedIDs = Set(selection.entries.map(\.id))
            existing.removeAll { value in
                guard let id = try? effectID(in: value) else { return false }
                return requestedIDs.contains(id)
            }
            existing.append(contentsOf: selection.entries.map {
                effectCompound(id: $0.id, duration: duration, amplifier: amplifier)
            })
            let value: NBTValue = .list(.compound, existing)
            if let activeIndex = activeIndex {
                rootTags[activeIndex] = NBTNamedTag(name: rootTags[activeIndex].name, value: value)
            } else {
                rootTags.append(NBTNamedTag(name: rootName, value: value))
            }
            return (.compound(rootTags), true)

        case .clear:
            guard let activeIndex = activeIndex else { return (root, false) }
            if case .all = selection {
                rootTags.remove(at: activeIndex)
                return (.compound(rootTags), true)
            }
            let requestedIDs = Set(selection.entries.map(\.id))
            let existing = try effectValues(from: rootTags[activeIndex].value)
            var removed = false
            let remaining = try existing.filter { value in
                let id = try effectID(in: value)
                if requestedIDs.contains(id) {
                    removed = true
                    return false
                }
                return true
            }
            guard removed else { return (root, false) }
            if remaining.isEmpty {
                rootTags.remove(at: activeIndex)
            } else {
                rootTags[activeIndex] = NBTNamedTag(
                    name: rootTags[activeIndex].name,
                    value: .list(.compound, remaining)
                )
            }
            return (.compound(rootTags), true)
        }
    }

    static func effectCompound(id: Int, duration: Int32, amplifier: UInt8) -> NBTValue {
        .compound([
            NBTNamedTag(name: "Ambient", value: .byte(0)),
            NBTNamedTag(name: "Amplifier", value: .byte(Int8(bitPattern: amplifier))),
            NBTNamedTag(name: "DisplayOnScreenTextureAnimation", value: .byte(0)),
            NBTNamedTag(name: "Duration", value: .int(duration)),
            NBTNamedTag(name: "DurationEasy", value: .int(duration)),
            NBTNamedTag(name: "DurationNormal", value: .int(duration)),
            NBTNamedTag(name: "DurationHard", value: .int(duration)),
            NBTNamedTag(name: "Id", value: .byte(Int8(clamping: id))),
            NBTNamedTag(name: "ShowParticles", value: .byte(0))
        ])
    }

    private static func effectValues(from value: NBTValue) throws -> [NBTValue] {
        switch value {
        case .list(.compound, let values):
            guard values.allSatisfy({ $0.type == .compound }) else {
                throw MCBEEditorError.malformedData("ActiveEffects 必须是 Compound List")
            }
            for value in values { _ = try effectID(in: value) }
            return values
        case .list(.end, let values) where values.isEmpty:
            return []
        default:
            throw MCBEEditorError.malformedData("ActiveEffects 必须是 Compound List")
        }
    }

    private static func effectID(in value: NBTValue) throws -> Int {
        guard case .compound(let tags) = value,
              let tag = tags.first(where: { $0.name.caseInsensitiveCompare("Id") == .orderedSame }) else {
            throw MCBEEditorError.malformedData("状态效果 Compound 缺少数字 Id 标签")
        }
        let raw: Int64
        switch tag.value {
        case .byte(let value): raw = Int64(UInt8(bitPattern: value))
        case .short(let value): raw = Int64(value)
        case .int(let value): raw = Int64(value)
        case .long(let value): raw = value
        default:
            throw MCBEEditorError.malformedData("状态效果 Id 必须是数字标签")
        }
        guard raw >= 0, raw <= Int64(Int.max) else {
            throw MCBEEditorError.malformedData("状态效果 Id 超出有效范围")
        }
        return Int(raw)
    }
}

enum WorldCommandParser {
    static let commandNames = [
        "help", "info", "dimension", "clear", "clearspawnpoint", "clone", "chunk", "daylock", "effect", "entity", "experience", "fill", "fillbiome", "getblock", "give", "kill", "kick",
        "setblock", "setworldspawn", "spawnpoint", "spread", "storage", "structure", "summon", "teleport",
        "tickingarea", "time", "weather"
    ]

    static let usage: [String: String] = [
        "help": "help [命令]\n无参数：显示全部命令；指定已存在的命令：显示该命令的使用方法。\n示例：help\n示例：help give\n语法约定：[参数] 可省略，嵌套方括号从右向左省略；坐标必须成组填写。命令、子命令及 Auto/NULL/default/preserve/empty 不区分大小写；ALL 必须大写；ID 和 NBT 内容保持原样。目标、维度及坐标不推断。",
        "dimension": "dimension\ndimension query\ndimension add 名称 ID\ndimension empty 名称或ID\ndimension purge 名称或ID\nquery 列出存档中存在的维度名称、ID 和区块数，包含已登记的空维度。add 支持有或无 namespace 的名称及 Int32 ID；名称、ID 不得重复。缺失原版维度可用 overworld 0、nether 1、the_end 2 重建。\n示例：dimension query\n示例：dimension add wzn:bear 1000\n示例：dimension add bear 1003\n示例：dimension add nether 1\nempty 清空目标维度内容，保留维度登记；示例：dimension empty wzn:cat\n示例：dimension empty 1001\npurge 彻底删除维度及登记；受影响玩家迁到剩余主世界或最小ID维度，当前位置(0.5,65.62,0.5)，重生点(0,64,0)。无剩余维度且有玩家引用时拒绝。\n示例：dimension purge wzn:bear\n示例：dimension purge 1000\n省略子命令时默认 query，只读查询。",
        "entity": "entity [目标]\nentity 维度 [x1 y1 z1 x2 y2 z2]\nentity 目标 维度 [x1 y1 z1 x2 y2 z2]\n只读查询玩家与普通实体，不包含方块实体。默认目标为 @e，entity 与 entity @e 完全等价，列出所有维度的全部实体（包括玩家）。\n目标支持非零有符号 Int64 UniqueID、@s（本机玩家）、@a（全部玩家）、@e（全部实体，含玩家）或完整实体 identifier；minecraft:player 可用于选择玩家。UniqueID 会返回所有匹配的独立存储记录，不按 ID 去重。\n单独数字始终表示 UniqueID，例如 entity 12345678；若要查询数字维度，写 entity @e 0。单个普通名称按维度解析，原版 minecraft:overworld/nether/the_end 别名保留；其他单个 namespace:name 按实体 identifier 解析。自定义 namespaced 维度请写在目标之后，例如 entity @e custom:moon。\n维度接受当前存档的名称或 Int32 ID。六个范围坐标须整组填写，支持有限小数、负数、反向角点，范围包含边界；按玩家和实体的实际维度与 Pos 筛选，玩家坐标不加眼高补偿。没有有效坐标的记录仍可按目标/维度查询，显示 Pos=NULL，但不进入坐标范围结果。\n每个实体一行：判断的实体类型 Dimension=维度名称(ID) Pos=(X,Y,Z) NBT=[全部MCBE-SNBT标签]。自定义维度可显示登记名称；无法读取名称时显示数字 ID。坐标保留 Double 精度。NBT 使用 MCBE-SNBT 文件格式的无损表示，保留全部标签、类型、顺序、嵌套列表、Int64 和 NaN 原始位，不向原 NBT 补写推断出的类型或坐标。\n无匹配时返回“entity：没有匹配的实体。”；损坏实体记录仍显示扫描提示；查询不修改数据库或 level.dat。\n示例：entity\n示例：entity @s\n示例：entity @a\n示例：entity @e\n示例：entity 12345678\n示例：entity minecraft:pig\n示例：entity overworld 50 60 65 100 120 150\n示例：entity @a overworld 0 0 0 1 1 1\n示例：entity @e 0\n示例：entity @e custom:moon",
        "info": "info\n无参数。输出信息栏目中的全部世界信息，每条信息单独一行。\n示例：info",
        "clear": "clear 目标\n目标必须是非零 UniqueID、@s、@a、@e 或实体 identifier。清除所有匹配玩家与实体的物品；村民交易数据不会清除。\n示例：clear @e",
        "clearspawnpoint": "clearspawnpoint 目标\n目标必须是非零 UniqueID、@s、@a、@e 或实体 identifier。只对匹配的玩家清除出生点。\n示例：clearspawnpoint @a",
        "daylock": "daylock 0或1\n1 表示锁定时间并将 level.dat 的 dodaylightcycle 写为 0；0 表示解除锁定并写为 1。命令不修改当前 time。\n示例：daylock 1",
        "clone": "clone 源维度 x1 y1 z1 x2 y2 z2 目标维度 x3 y3 z3\n维度接受当前存档的名称或 Int32 ID。复制源区域两角到目标维度的目标起点；v8 或更新的已知结构化 SubChunk 会逐方块复制所有实际存在的 storage，并把目标多余 storage 在复制位置清为空气；旧数字格式仍按 layer0 + LegacyBlockExtraData layer1 处理。涉及未加载区块时会先写入空气区块与生成完成状态；重叠区域使用命令开始时的原始源数据。\n示例：clone overworld 0 0 0 5 100 46 nether 9 50 9\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。",
        "chunk": "chunk\nchunk query [维度 [区块X 区块Z]]\nchunk empty 维度 区块X 区块Z\nchunk regenerate 维度 区块X 区块Z\nchunk regenerate deepslate 区块X 区块Z\n维度接受当前存档的名称或 Int32 ID。query 无参数时按当前存档维度顺序逐行以蓝色显示全部已加载区块的信息与生成情况；只给维度时仅显示该维度；再给区块坐标时返回指定区块信息。所有 query 输出行都会追加 IsSlimeChunk=True/False 和 Ticking=True/False。empty 清空指定区块并写入最小空气区块与 FinalizedState=2；regenerate 删除指定区块记录，使游戏按世界种子重新生成。deepslate 仅用于有负索引子区块的主世界区块，删除负索引子区块、填充 Y=0 基岩层，供游戏重新加载后升级地下地形。\n示例：chunk query\n示例：chunk query overworld\n示例：chunk query overworld 0 0\n示例：chunk empty nether -2 5\n示例：chunk regenerate the_end 0 0\n示例：chunk regenerate deepslate 0 0\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。\n裸命令 chunk 等同 chunk query；要限定维度或区块仍须写 query。区块 X/Z 必须成对填写。",
        "effect": "effect give 目标 状态效果ID或ALL [持续游戏刻 [原始等级]]\neffect clear 目标 [状态效果ID或ALL]\n目标必须是非零 UniqueID、@s、@a、@e 或实体 identifier。状态效果 ID 必须存在于当前基岩版数据值中；ALL 必须大写。give 的持续时间接受完整 Int32（包括负数）；效果等级接受 -128～255，仍按 Bedrock Byte 原始值写入（例如 -1 与 255 都写为 0xFF）。持续时间单位为游戏刻；等级仍为原始 Byte 值，不额外加减 1。\n示例：effect give @a strength 12000 50\n示例：effect give @a strength -1 -1\n示例：effect clear @e ALL\n已收录冰冻效果 freezing（数字 ID 38）；命令参数使用字符串 ID，give、clear 和 ALL 均支持该效果。\n示例：effect give @a freezing 200 1\n示例：effect clear @e freezing\n字符串 ID 可带 minecraft: 前缀；数字 ID 不作为命令参数。give 省略持续时间默认 600 游戏刻，省略原始等级默认 0；若指定等级，须先填写持续时间。clear 省略效果默认 ALL；目标必填。\n示例：effect give @s freezing\n示例：effect clear @s",
        "experience": "experience add 目标 整数\nexperience addlevel 目标 整数\nexperience level 目标 0到24791整数\nexperience percent 目标 0到1浮点数\nexperience query 目标\nexperience set 目标 非负整数\n目标只能匹配玩家。基岩版实际保存 PlayerLevel 与 PlayerLevelProgress，经验总数由等级曲线计算。add 按总经验增减并自动换算等级和经验条；addlevel 增减经验等级并保留当前经验条百分比；level 直接设定经验等级并把经验条进度设为 0，等级范围均为 0～24791；percent 修改当前经验条百分比；query 逐行显示 minecraft:player、UniqueID、经验总数、等级和经验条进度；set 按总经验重新计算并写入 PlayerLevel 与 PlayerLevelProgress。\n示例：experience add @a 100\n示例：experience addlevel -4294967270 -3\n示例：experience level @s 30\n示例：experience percent @s 0.5\n示例：experience query @a\n示例：experience set @s 2500",
        "fill": "fill 维度 x1 y1 z1 x2 y2 z2 方块ID [states] [方块ID [states] ...] [方块实体]\n维度接受当前存档的名称或 Int32 ID。至少提供 storage0，layer1 及之后都可省略；每个方块 ID 表示一层，最多 255 个 storage。states 可输入 NULL 或任意 NBT 标签。只修改命令中实际提供的 storage，省略 layer1 时保留原 layer1 及更高层。旧数字 ID SubChunk 保持原格式，仅支持可无损转换为数字 ID 的 layer0/1；无法表示的方块或 states、超过两层的请求会报错，不会自动升级或写入部分修改。\n最后的方块实体参数可省略，默认 preserve：preserve 保留原方块实体，empty 清空目标坐标的方块实体；也可传入方块实体的全部 MCBE-SNBT 标签，设定目标方块实体。允许任意 id，不要求与方块类型对应。根 x/y/z 可省略；输入的根坐标标签会自动忽略（名称不区分大小写），写入时按命令选定位置生成唯一的小写 Int 类型 x/y/z。 fill 将模板复制到闭合范围内每个坐标，每份方块实体均使用该位置的实际坐标。 嵌套坐标、Pos 和其他标签保持原样。全部检查及编码通过后一次提交方块、方块实体与区块元数据。\n示例：fill overworld 0 64 0 15 64 15 minecraft:stone NULL preserve\n示例：fill overworld 0 64 0 15 64 15 minecraft:stone NULL empty\n示例：fill the_end 0 0 0 60 200 16 minecraft:leaves 'String'\"old_leaf_type\"=\"oak\" minecraft:water NULL minecraft:air NULL empty\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。\n每层 states 可省略，默认 NULL（空 states）；方块 ID 必须使用完整字符串 ID。方块后第一个 NBT 参数属于该层 states；若要传入方块实体模板，必须先写该层 states 或 NULL 占位，再写模板。连续方块 ID 表示连续 storage；省略的高层 storage 保持原样。只允许末尾出现一个方块实体参数。\n示例：fill overworld 0 64 0 15 64 15 minecraft:stone\n示例：fill overworld 0 64 0 15 64 15 minecraft:stone minecraft:water empty",
        "fillbiome": "fillbiome 维度 x1 y1 z1 x2 y2 z2 生物群系数字ID或字符串ID\n维度接受当前存档的名称或 Int32 ID。字符串 ID 必须能在内置生物群系表中找到对应数字 ID，否则报错；数字 ID 不要求存在于内置表，可输入 32 位整数原始值。Data3D 只修改两组坐标之间的 Y 范围；Data2D/Data2DLegacy 忽略 Y 坐标并修改水平选区（其格式只能保存 0～255）。\n示例：fillbiome overworld 0 -64 0 15 319 15 minecraft:plains\n示例：fillbiome nether -32 0 -32 31 127 31 178\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。\n已收录冰封洞穴 minecraft:ice_caves（数字 ID 196）。\n示例：fillbiome overworld 0 -64 0 15 64 15 minecraft:ice_caves",
        "give": "give 目标 [Slot] 物品ID [数目 [物品标签]]\nSlot 只能是 Auto 或 0～35 的整数。目标必须是非零 UniqueID、@s、@a、@e 或实体 identifier；物品必须使用完整字符串 ID；数目必须是大于 0 的 Int64。物品标签可输入 NULL，或输入任意类型、可多重嵌套的 NBT 标签。玩家：Auto 沿用第一个空 Inventory 槽位、满时最后一格的逻辑，整数 Slot 写入对应 Inventory 槽位。非玩家实体必须已经存在可写入的 Mainhand 标签，否则直接跳过；命令任何时候都不会创建 Mainhand。实体 Auto 写入已有 Mainhand；整数 Slot 在有 ChestItems 时写入对应槽位，超过槽位数时写入最后槽位并同步写入已有 Mainhand；没有 ChestItems 时只写入已有 Mainhand。\n示例：give @s Auto minecraft:stone 64 NULL\n示例：give @a 5 minecraft:diamond 3 NULL\n示例：give minecraft:cow 2 minecraft:lit_smoker 99 'Compound'\"tag\"=\"{'Byte'\"Unbreakable\"=\"1\"}\",'Short'\"Damage\"=\"1\"\n省略 Slot 默认 Auto；省略数目默认 1；省略物品标签默认 NULL。槽位若填写仍位于物品 ID 之前，以 Auto/整数和完整物品 ID 区分；提供标签时须先填写数目。\n示例：give @s minecraft:stone\n示例：give @s 5 minecraft:diamond 3",
        "kill": "kill 目标 [是否杀死创造模式玩家]\nkill 维度 x1 y1 z1 x2 y2 z2 [是否杀死创造模式玩家]\n目标支持非零 UniqueID、@s、@a、@e、实体 identifier，或指定维度与两角坐标。范围包含边界，支持小数、负数和反向角点，按实际 Pos 筛选玩家与非玩家实体，不包含方块实体。\n末尾开关只能是 0 或 1，且只影响创造模式玩家：0 跳过创造模式玩家，1 将其生命值 Current 设为 0.0。选中的非创造模式玩家无论开关为 0 或 1 都将生命值 Current 设为 0.0；选中的非玩家实体直接删除。\n示例：kill @a 1\n示例：kill overworld 0 0 0 1 1 1 1\n示例：kill overworld 0 0 0 1 1 1 0\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。\n省略末尾开关默认 0，仅跳过创造模式玩家；目标或维度与完整六坐标范围仍须填写。\n示例：kill @e\n示例：kill overworld 0 0 0 1 1 1",
        "kick": "kick 目标\n目标只能是在线玩家的非零 UniqueID或 @a。UniqueID 删除对应在线玩家数据，@a 删除全部在线玩家数据。\n示例：kick @a\n示例：kick -4294967270",
        "setblock": "setblock 维度 x y z 方块ID [states] [方块ID [states] ...] [方块实体]\nfill 的单方块版本。至少提供 storage0，layer1 及之后均可省略；最多 255 个 storage。省略的 storage 保持原样。\n最后的方块实体参数可省略，默认 preserve：preserve 保留原方块实体，empty 清空目标坐标的方块实体；也可传入方块实体的全部 MCBE-SNBT 标签，设定目标方块实体。允许任意 id，不要求与方块类型对应。根 x/y/z 可省略；输入的根坐标标签会自动忽略（名称不区分大小写），写入时按命令选定位置生成唯一的小写 Int 类型 x/y/z。 嵌套坐标、Pos 和其他标签保持原样。全部检查及编码通过后一次提交方块、方块实体与区块元数据。\n示例：setblock overworld 0 64 0 minecraft:stone NULL preserve\n示例：setblock overworld 0 64 0 minecraft:stone NULL empty\n示例：setblock overworld 0 64 0 minecraft:stone NULL minecraft:water NULL empty\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。\n每层 states 可省略，默认 NULL（空 states）；方块 ID 必须使用完整字符串 ID。方块后第一个 NBT 参数属于该层 states；若要传入方块实体模板，必须先写该层 states 或 NULL 占位，再写模板。连续方块 ID 表示连续 storage；省略的高层 storage 保持原样。只允许末尾出现一个方块实体参数。\n示例：setblock overworld 0 64 0 minecraft:stone\n示例：setblock overworld 0 64 0 minecraft:stone minecraft:water empty",
        "getblock": "getblock 维度 x y z\n返回指定方块位置所有存在的 storage 方块状态以及该坐标的方块实体 NBT。Block 行使用蓝色，BlockEntity 行使用紫色；没有方块实体时显示 BlockEntity=NULL。\n示例：getblock overworld -24 64 0\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。",
        "storage": "storage query 维度 x y z\nstorage set 维度 x y z 层数 方块ID [states]\nstorage delete 维度 x y z 层数\nstorage clear 维度 x y z 保留到的层数\n直接操作指定坐标所在 v8 或更新的已知结构化 SubChunk 的物理 storage。query 逐行用蓝色显示所有 storage 在该坐标的方块状态；set 可设置 layer 0～254，并按需要创建中间空气 storage，最多 255 层；delete 删除整个指定 storage（该 SubChunk 内 4096 个位置都会受影响）并在安全时裁掉后续全空气 storage；clear 参数为 UInt8，0 仅保留 storage0，1 保留 storage0/1，其余类推，255 表示不主动裁剪。\n示例：storage query overworld 0 64 0\n示例：storage set overworld 0 64 0 8 minecraft:water NULL\n示例：storage delete overworld 0 64 0 8\n示例：storage clear overworld 0 64 0 1\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。\nstorage set 省略 states 默认 NULL；层数仍必填。delete/clear 作用于整个 SubChunk 的 storage，层号或保留到的层数不可省略。",
        "setworldspawn": "setworldspawn x y z\n设置世界重生点；坐标必须恰好输入三个整数。世界重生点位于主世界。\n示例：setworldspawn 0 80 0",
        "spawnpoint": "spawnpoint 目标 维度 x y z\n目标必须是非零 UniqueID、@s、@a、@e 或 minecraft:player，且最终只能匹配玩家；维度接受当前存档的名称或 Int32 ID。\n示例：spawnpoint @a the_end 0 100 0\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。",
        "spread": "spread 目标\n目标可以是非零 UniqueID、@s、@a、@e 或实体 identifier。每个匹配对象会独立随机选择一个有已加载区块的维度、一个已加载区块及其中一列非全空气的 X/Z，再按 teleport Auto 逻辑传送。输出格式为 identifier UniqueID 维度 X Y Z，并优先显示玩家。\n示例：spread @e\n示例：spread minecraft:cow",
        "structure": "structure\nstructure query\nstructure import [名称]\nstructure export mcstructure|nbt|json|txt [名称]\nquery 每行显示一个结构；import 打开文件选择器，export 打开保存窗口；省略名称时通过窗口选择或输入；nbt 为 Big Endian，mcstructure 为 Little Endian；txt 为保留 NBT 类型与根标签的 MCBE-SNBT。\nstructure save 名称 维度 x1 y1 z1 x2 y2 z2\nstructure load 名称 维度 x y z\nstructure delete 名称或ALL\nsave/load/delete 的名称必须为 namespace:name。save 会直接覆盖同名 structuretemplate_ 记录；load/delete 找不到名称时失败。\n示例：structure save mystructure:1 overworld 0 0 0 50 50 50\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。\n裸命令 structure 默认 query。save/load/delete 的名称、维度及坐标按对应格式必填；导出格式必填。GUI 或交互 CLI 可省略 import/export 名称并按提示选择；非交互 CLI 的名称与 --file 必填。",
        "summon": "summon 实体类型 维度 x y z [NBT标签或default [UniqueID或Auto]]\nsummon 实体NBT标签\n实体维度接受当前存档的名称或 Int32 ID；x/y/z 均接受整数或浮点数并直接写入 Pos。第一种格式的 NBT 参数输入 default 时使用实体通用 NBT，否则接受任意类型、可多重嵌套的非空附加标签，不能为 NULL，也不能覆盖命令控制的身份、坐标、维度标签。\n末尾 UniqueID 接受 Auto 或非零 Long 整数（-9223372036854775808～9223372036854775807）；省略时按 Auto 处理。Auto 自动生成未占用 ID，手动 ID 与已有实体或要使用的 actor 存储引用冲突时拒绝创建。\n第二种格式直接保留提供的 NBT 标签、类型和顺序，必须包含恰好三个可写入 Float 的有限数值组成的 Pos 或 Position List；UniqueID 若提供必须为非零 Long，缺少时自动生成。DimensionId 或 Dimension 必须为 Int32 范围内的整数标签，缺少时写入主世界且不补写维度标签。\n示例：summon minecraft:pig overworld 0 64 0 default Auto\n示例：summon minecraft:pig overworld 10.5 64.25 -3.75 default 9007199254740993\n示例：summon minecraft:pig overworld 0 64 0 'Byte'\"Invulnerable\"=\"1\",'String'\"CustomName\"=\"MyPig\" Auto\n示例：summon 'String'\"identifier\"=\"minecraft:cow\",'List''Float'\"Pos\"=\"0.0,64.0,0.0\",'Long'\"UniqueID\"=\"12345678\"\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。\n省略 NBT 参数默认 default，省略 UniqueID 默认 Auto。若指定 UniqueID，须先提供 NBT 或 default 占位；NULL 不代替 default。完整 NBT 写法的 Pos、Dimension 和 UniqueID 规则保持不变。\n示例：summon minecraft:pig overworld 0 64 0",
        "teleport": "teleport 目标 维度 x y或Auto z\n目标可以是非零 UniqueID、@s、@a、@e 或实体 identifier；维度接受当前存档的名称或 Int32 ID。x/z 接受整数或浮点数，Y 接受整数、浮点数或 Auto。实体缺少 identifier 标签时会读取 definitions[0]（例如 +minecraft:cow）。Y 输入 Auto 时，主世界和末地使用最高非空气方块上方；下界会越过最上层非空气方块与其下方空气层，优先落在更低一层非空气方块上方。回退规则为最高非空气方块上方，整列无非空气方块时使用 Y=63。玩家目标在 Y 参数为整数或 Auto 时，实际写入 Pos 的 Y 会在落脚点基础上增加 1.62；若 Y 参数以浮点数形式输入（例如 70.0），则不增加 1.62。\n示例：teleport -4294967270 the_end 10.5 70.25 10\n示例：teleport @a overworld -10.0 64 5\n示例：teleport @a overworld 100.0 70.0 100.0\n示例：teleport @a overworld 0 Auto 0\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。",
        "tickingarea": "tickingarea\ntickingarea add square 维度 x1 z1 x2 z2 名称 [预加载0或1]\ntickingarea add circle 维度 x1 z1 半径 名称 [预加载0或1]\ntickingarea delete 名称或ALL\ntickingarea list [维度或ALL]\n圆形 add 的 x1/z1 是中心区块坐标，半径单位为区块，允许 0～4；list 逐行显示。\n示例：tickingarea add square nether 0 0 1 1 Base 1\n示例：tickingarea add circle overworld 0 0 4 Spawn 1\n示例：tickingarea list overworld\n维度参数接受当前存档登记名称（含或不含 namespace）或有符号 Int32 ID；原版名称为 overworld、nether、the_end，也接受 minecraft: 别名。\ntickingarea query [维度或ALL]\n裸命令 tickingarea、list 和 query 都默认列出 ALL；query 是 list 的别名。add 省略末尾预加载开关默认 0，区域名称仍必填；delete 必须显式提供名称或大写 ALL。坐标单位保持不变：square 的 X/Z 为区块坐标，circle 的中心和半径也以区块为单位。\n示例：tickingarea list\n示例：tickingarea add circle overworld 0 0 1 Spawn",
        "time": "time\ntime query [daytime|gametime|day]\ntime add 整数\ntime set 非负整数\ntime ceil day|sunset|night|sunrise|noon|midnight\ntime floor day|sunset|night|sunrise|noon|midnight\nday=0、noon=6000、sunset=12001、night=13801、midnight=18000、sunrise=22201；24000 等价于下一天的 0。query daytime 同时显示当前时段进度和全天进度。\n示例：time query daytime\n示例：time add -1000\n示例：time ceil sunset\n示例：time floor midnight\n裸命令 time 和 time query 均默认查询 daytime，不修改时间。",
        "weather": "weather\nweather query\nquery 打印 rainLevel、rainTime、lightningLevel、lightningTime、doWeatherCycle；时间单位为游戏刻；doWeatherCycle 缺失时显示 1，与天气界面默认开关一致，其他缺失标签显示 NULL。\nweather clear [自动变化0或1]\nweather rain [持续游戏刻 [强度 [自动变化0或1]]]\nweather thunder [持续游戏刻 [强度 [自动变化0或1]]]\n强度必须是 0.0～1.0 的浮点数；最后一个参数控制天气是否自动变化。clear 只接受可省略的自动变化参数。\n示例：weather clear 1\n示例：weather thunder 12000 1.0 0\n裸命令 weather 默认 query。clear 省略自动变化默认 1；rain/thunder 从右向左省略时，持续时间默认 6000 游戏刻、强度默认 1.0、自动变化默认 1。指定后项时须补齐前项；显式的 0 不使用默认值。\n示例：weather rain\n示例：weather thunder 12000 0.5"
    ]

    static func parse(_ line: String, dimensionResolver: ((String) throws -> Int32)? = nil) throws -> ParsedWorldCommand {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MCBEEditorError.malformedData("请输入命令") }
        guard !trimmed.hasPrefix("/") else {
            throw MCBEEditorError.malformedData("命令不需要斜杠，请直接输入命令名称")
        }
        let tokens = try tokenize(trimmed)
        guard let command = tokens.first?.lowercased() else { throw MCBEEditorError.malformedData("请输入命令") }
        let arguments = Array(tokens.dropFirst())
        func parseDimension(_ token: String) throws -> Int32 {
            if let dimensionResolver = dimensionResolver { return try dimensionResolver(token) }
            return try Self.parseDimension(token)
        }
        switch command {
        case "dimension":
            if arguments.isEmpty { return .dimensionQuery }
            if arguments.count == 2, arguments[0].lowercased() == "purge" { return .dimensionPurge(target: arguments[1]) }
            if arguments.count == 2, arguments[0].lowercased() == "empty" { return .dimensionEmpty(target: arguments[1]) }
            if arguments.count == 1, arguments[0].lowercased() == "query" { return .dimensionQuery }
            guard arguments.count == 3, arguments[0].lowercased() == "add", let id = Int32(arguments[2]) else { throw usageError(command) }
            return .dimensionAdd(name: try DimensionNameRules.validateAddition(name: arguments[1], id: id), id: id)
        case "help":
            guard arguments.count <= 1 else { throw usageError(command) }
            let target = arguments.first?.lowercased()
            if let target = target, !commandNames.contains(target) {
                throw MCBEEditorError.malformedData("不存在的命令：\(arguments.first ?? target)")
            }
            return .help(command: target)
        case "info":
            guard arguments.isEmpty else { throw usageError(command) }
            return .info
        case "clear":
            guard arguments.count == 1 else { throw usageError(command) }
            return .clear(target: try parseTarget(arguments[0]))
        case "clearspawnpoint":
            guard arguments.count == 1 else { throw usageError(command) }
            return .clearSpawnPoint(target: try parseTarget(arguments[0]))
        case "daylock":
            guard arguments.count == 1 else { throw usageError(command) }
            return .dayLock(locked: try parseBooleanFlag(arguments[0], name: "是否锁定时间"))
        case "effect":
            guard let action = arguments.first?.lowercased() else { throw usageError(command) }
            switch action {
            case "give":
                guard (3...5).contains(arguments.count) else { throw usageError(command) }
                return .effect(
                    operation: .give(
                        duration: arguments.count >= 4 ? try parseEffectDuration(arguments[3]) : 600,
                        amplifier: arguments.count == 5 ? try parseEffectAmplifier(arguments[4]) : 0
                    ),
                    target: try parseTarget(arguments[1]),
                    selection: try parseEffectSelection(arguments[2])
                )
            case "clear":
                guard (2...3).contains(arguments.count) else { throw usageError(command) }
                return .effect(
                    operation: .clear,
                    target: try parseTarget(arguments[1]),
                    selection: arguments.count == 3 ? try parseEffectSelection(arguments[2]) : .all
                )
            default:
                throw usageError(command)
            }
        case "experience":
            guard let action = arguments.first?.lowercased() else { throw usageError(command) }
            switch action {
            case "add":
                guard arguments.count == 3 else { throw usageError(command) }
                return .experience(operation: .add(
                    target: try parseTarget(arguments[1]),
                    delta: try parseExperienceInteger(arguments[2], name: "经验值变化量", allowNegative: true)
                ))
            case "addlevel":
                guard arguments.count == 3 else { throw usageError(command) }
                return .experience(operation: .addLevel(
                    target: try parseTarget(arguments[1]),
                    delta: try parseExperienceInteger(arguments[2], name: "经验等级变化量", allowNegative: true)
                ))
            case "level":
                guard arguments.count == 3 else { throw usageError(command) }
                return .experience(operation: .level(
                    target: try parseTarget(arguments[1]),
                    value: try parseExperienceLevel(arguments[2])
                ))
            case "percent":
                guard arguments.count == 3 else { throw usageError(command) }
                return .experience(operation: .percent(
                    target: try parseTarget(arguments[1]),
                    progress: try parseExperiencePercent(arguments[2])
                ))
            case "query":
                guard arguments.count == 2 else { throw usageError(command) }
                return .experience(operation: .query(target: try parseTarget(arguments[1])))
            case "set":
                guard arguments.count == 3 else { throw usageError(command) }
                return .experience(operation: .set(
                    target: try parseTarget(arguments[1]),
                    total: try parseExperienceInteger(arguments[2], name: "经验总数", allowNegative: false)
                ))
            default:
                throw usageError(command)
            }
        case "give":
            guard arguments.count >= 2 else { throw usageError(command) }
            let itemIndex = arguments[1].contains(":") ? 1 : 2
            guard (itemIndex + 1...itemIndex + 3).contains(arguments.count) else { throw usageError(command) }
            return .give(
                target: try parseTarget(arguments[0]),
                slot: itemIndex == 1 ? .automatic : try parseGiveSlot(arguments[1]),
                itemIdentifier: try parseNamespacedIdentifier(arguments[itemIndex], kind: "物品"),
                count: arguments.count > itemIndex + 1 ? try parseItemCount(arguments[itemIndex + 1]) : 1,
                itemTags: arguments.count > itemIndex + 2 ? try parseStates(arguments[itemIndex + 2]) : []
            )
        case "kill":
            guard [1, 2, 7, 8].contains(arguments.count) else { throw usageError(command) }
            let target: CommandTarget
            if arguments.count <= 2 {
                target = try parseTarget(arguments[0])
            } else {
                target = .region(
                    dimension: try parseDimension(arguments[0]),
                    bounds: CommandEntityBox(
                        try parseEntityCoordinate(Array(arguments[1...3])),
                        try parseEntityCoordinate(Array(arguments[4...6]))
                    )
                )
            }
            return .kill(
                target: target,
                killCreativePlayers: [2, 8].contains(arguments.count) ? try parseBooleanFlag(arguments[arguments.count - 1], name: "是否杀死创造模式玩家") : false
            )
        case "kick":
            guard arguments.count == 1 else { throw usageError(command) }
            let target = try parseTarget(arguments[0])
            switch target {
            case .uniqueID, .allPlayers:
                return .kick(target: target)
            default:
                throw usageError(command)
            }
        case "summon":
            if arguments.count == 1 {
                let tags = try parseStates(arguments[0])
                _ = try summonNBTMetadata(tags)
                return .summonNBT(tags: tags)
            }
            guard (5...7).contains(arguments.count) else { throw usageError(command) }
            let identifier = try parseNamespacedIdentifier(arguments[0], kind: "实体")
            let dimension = try parseDimension(arguments[1])
            let position = try parseEntityCoordinate(Array(arguments[2...4]))
            let additions: [NBTNamedTag]
            if arguments.count == 5 || arguments[5].lowercased() == "default" {
                additions = []
            } else {
                additions = try parseStates(arguments[5])
                guard !additions.isEmpty else {
                    throw MCBEEditorError.malformedData("summon 的 NBT 参数只能是 default 或非空 NBT 标签")
                }
            }
            let protected = Set(["uniqueid", "pos", "position", "dimensionid", "dimension", "identifier", "id", "definitions"])
            if let invalid = additions.first(where: { protected.contains($0.name.lowercased()) }) {
                throw MCBEEditorError.malformedData("summon 不能覆盖由命令控制的标签：\(invalid.name)")
            }
            let uniqueID = arguments.count == 7 ? try parseSummonUniqueID(arguments[6]) : nil
            return .summon(identifier: identifier, dimension: dimension, position: position, additions: additions, uniqueID: uniqueID)
        case "clone":
            guard arguments.count == 11 else { throw usageError(command) }
            let sourceDimension = try parseDimension(arguments[0])
            let sourceCoordinates = try parseCoordinates(Array(arguments[1...6]))
            let targetDimension = try parseDimension(arguments[7])
            let destination = try parseCoordinates(Array(arguments[8...10]))[0]
            return .clone(
                sourceDimension: sourceDimension,
                source: CommandBlockBox(sourceCoordinates[0], sourceCoordinates[1]),
                targetDimension: targetDimension,
                destination: destination
            )
        case "fill":
            guard arguments.count >= 8 else { throw usageError(command) }
            let targetDimension = try parseDimension(arguments[0])
            let coordinates = try parseCoordinates(Array(arguments[1...6]))
            let (storages, blockEntity) = try parseBlockArguments(arguments, offset: 7)
            return .fill(
                targetDimension: targetDimension,
                region: CommandBlockBox(coordinates[0], coordinates[1]),
                storages: storages,
                blockEntity: blockEntity
            )
        case "fillbiome":
            guard arguments.count == 8 else { throw usageError(command) }
            let targetDimension = try parseDimension(arguments[0])
            let coordinates = try parseCoordinates(Array(arguments[1...6]))
            return .fillBiome(
                targetDimension: targetDimension,
                region: CommandBlockBox(coordinates[0], coordinates[1]),
                biome: try parseBiomeID(arguments[7])
            )
        case "setblock":
            guard arguments.count >= 5 else { throw usageError(command) }
            let (storages, blockEntity) = try parseBlockArguments(arguments, offset: 4)
            let position = try parseCoordinates(Array(arguments[1...3]))[0]
            return .setBlock(
                targetDimension: try parseDimension(arguments[0]),
                position: position,
                storages: storages,
                blockEntity: blockEntity
            )
        case "entity":
            guard [0, 1, 2, 7, 8].contains(arguments.count) else { throw usageError(command) }
            guard let first = arguments.first else { return .entity(dimension: nil, region: nil) }
            if arguments.count == 7 && first.hasPrefix("@") { throw usageError(command) }
            let hasTarget = arguments.count == 2 || arguments.count == 8
                || arguments.count == 1 && isEntityQueryTarget(first)
            let target: CommandTarget = hasTarget ? try parseTarget(first) : .allEntities
            if arguments.count == 1 && hasTarget { return .entity(dimension: nil, region: nil, target: target) }
            let dimensionIndex = hasTarget ? 1 : 0
            let dimension = try parseDimension(arguments[dimensionIndex])
            let region: CommandEntityBox?
            if arguments.count >= 7 {
                let offset = dimensionIndex + 1
                region = CommandEntityBox(
                    try parseEntityCoordinate(Array(arguments[offset...offset + 2])),
                    try parseEntityCoordinate(Array(arguments[offset + 3...offset + 5]))
                )
            } else {
                region = nil
            }
            return .entity(dimension: dimension, region: region, target: target)
        case "getblock":
            guard arguments.count == 4 else { throw usageError(command) }
            return .getBlock(
                targetDimension: try parseDimension(arguments[0]),
                position: try parseCoordinates(Array(arguments[1...3]))[0]
            )
        case "chunk":
            if arguments.isEmpty { return .chunk(operation: .query(dimension: nil, x: nil, z: nil)) }
            guard let action = arguments.first?.lowercased() else { throw usageError(command) }
            switch action {
            case "query":
                switch arguments.count {
                case 1:
                    return .chunk(operation: .query(dimension: nil, x: nil, z: nil))
                case 2:
                    return .chunk(operation: .query(
                        dimension: try parseDimension(arguments[1]), x: nil, z: nil
                    ))
                case 4:
                    return .chunk(operation: .query(
                        dimension: try parseDimension(arguments[1]),
                        x: try parseChunkCoordinate(arguments[2], name: "区块 X"),
                        z: try parseChunkCoordinate(arguments[3], name: "区块 Z")
                    ))
                default:
                    throw usageError(command)
                }
            case "empty":
                guard arguments.count == 4 else { throw usageError(command) }
                return .chunk(operation: .empty(
                    dimension: try parseDimension(arguments[1]),
                    x: try parseChunkCoordinate(arguments[2], name: "区块 X"),
                    z: try parseChunkCoordinate(arguments[3], name: "区块 Z")
                ))
            case "regenerate":
                guard arguments.count == 4 else { throw usageError(command) }
                let x = try parseChunkCoordinate(arguments[2], name: "区块 X")
                let z = try parseChunkCoordinate(arguments[3], name: "区块 Z")
                if arguments[1].lowercased() == "deepslate" {
                    return .chunk(operation: .regenerateDeepslate(x: x, z: z))
                }
                return .chunk(operation: .regenerate(dimension: try parseDimension(arguments[1]), x: x, z: z))
            default:
                throw usageError(command)
            }
        case "storage":
            guard let action = arguments.first?.lowercased() else { throw usageError(command) }
            switch action {
            case "query":
                guard arguments.count == 5 else { throw usageError(command) }
                return .storage(operation: .query(
                    dimension: try parseDimension(arguments[1]),
                    position: try parseCoordinates(Array(arguments[2...4]))[0]
                ))
            case "set":
                guard (7...8).contains(arguments.count) else { throw usageError(command) }
                return .storage(operation: .set(
                    dimension: try parseDimension(arguments[1]),
                    position: try parseCoordinates(Array(arguments[2...4]))[0],
                    layer: try parseStorageLayer(arguments[5]),
                    block: CommandBlockStateSpec(
                        name: try parseBlockName(arguments[6]),
                        states: arguments.count == 8 ? try parseStates(arguments[7]) : []
                    )
                ))
            case "delete":
                guard arguments.count == 6 else { throw usageError(command) }
                return .storage(operation: .delete(
                    dimension: try parseDimension(arguments[1]),
                    position: try parseCoordinates(Array(arguments[2...4]))[0],
                    layer: try parseStorageLayer(arguments[5])
                ))
            case "clear":
                guard arguments.count == 6, let keepThrough = UInt8(arguments[5]) else { throw usageError(command) }
                return .storage(operation: .clear(
                    dimension: try parseDimension(arguments[1]),
                    position: try parseCoordinates(Array(arguments[2...4]))[0],
                    keepThroughLayer: keepThrough
                ))
            default:
                throw usageError(command)
            }
        case "setworldspawn":
            guard arguments.count == 3 else { throw usageError(command) }
            return .setWorldSpawn(position: try parseCoordinates(arguments)[0])
        case "spawnpoint":
            guard arguments.count == 5 else { throw usageError(command) }
            return .spawnPoint(
                target: try parseTarget(arguments[0]),
                dimension: try parseDimension(arguments[1]),
                position: try parseCoordinates(Array(arguments[2...4]))[0]
            )
        case "spread":
            guard arguments.count == 1 else { throw usageError(command) }
            return .spread(target: try parseTarget(arguments[0]))
        case "teleport":
            guard arguments.count == 5 else { throw usageError(command) }
            return .teleport(
                target: try parseTarget(arguments[0]),
                dimension: try parseDimension(arguments[1]),
                x: try parseTeleportCoordinate(arguments[2], name: "X"),
                y: try parseTeleportY(arguments[3]),
                z: try parseTeleportCoordinate(arguments[4], name: "Z")
            )
        case "time":
            if arguments.isEmpty { return .time(operation: .query(.daytime)) }
            guard let action = arguments.first?.lowercased() else { throw usageError(command) }
            switch action {
            case "query":
                if arguments.count == 1 { return .time(operation: .query(.daytime)) }
                guard arguments.count == 2,
                      let query = CommandTimeQuery(rawValue: arguments[1].lowercased()) else { throw usageError(command) }
                return .time(operation: .query(query))
            case "add":
                guard arguments.count == 2 else { throw usageError(command) }
                return .time(operation: .add(try parseTimeInteger(arguments[1], allowNegative: true)))
            case "set":
                guard arguments.count == 2 else { throw usageError(command) }
                return .time(operation: .set(try parseTimeInteger(arguments[1], allowNegative: false)))
            case "ceil":
                guard arguments.count == 2,
                      let period = CommandTimePeriod(rawValue: arguments[1].lowercased()) else { throw usageError(command) }
                return .time(operation: .ceil(period))
            case "floor":
                guard arguments.count == 2,
                      let period = CommandTimePeriod(rawValue: arguments[1].lowercased()) else { throw usageError(command) }
                return .time(operation: .floor(period))
            default:
                throw usageError(command)
            }
        case "weather":
            if arguments.isEmpty { return .weatherQuery }
            if arguments.count == 1, arguments[0].lowercased() == "query" { return .weatherQuery }
            guard let rawCondition = arguments.first?.lowercased(),
                  let condition = CommandWeatherCondition(rawValue: rawCondition) else {
                throw usageError(command)
            }
            switch condition {
            case .clear:
                guard (1...2).contains(arguments.count) else { throw usageError(command) }
                return .weather(settings: CommandWeatherSettings(
                    condition: .clear,
                    duration: nil,
                    intensity: nil,
                    automaticChange: arguments.count == 1 ? true : try parseBooleanFlag(arguments[1], name: "天气是否自动变化")
                ))
            case .rain, .thunder:
                guard (1...4).contains(arguments.count) else { throw usageError(command) }
                return .weather(settings: CommandWeatherSettings(
                    condition: condition,
                    duration: arguments.count >= 2 ? try parseWeatherDuration(arguments[1]) : 6000,
                    intensity: arguments.count >= 3 ? try parseWeatherIntensity(arguments[2]) : 1,
                    automaticChange: arguments.count == 4 ? try parseBooleanFlag(arguments[3], name: "天气是否自动变化") : true
                ))
            }
        case "structure":
            if arguments.isEmpty { return .structure(operation: .query) }
            guard let action = arguments.first?.lowercased() else { throw usageError(command) }
            switch action {
            case "query":
                guard arguments.count == 1 else { throw usageError(command) }
                return .structure(operation: .query)
            case "import":
                guard (1...2).contains(arguments.count) else { throw usageError(command) }
                return .structure(operation: .importFile(name: arguments.count == 2 ? arguments[1] : nil))
            case "export":
                guard (2...3).contains(arguments.count),
                      let format = StructureFileFormat(token: arguments[1]) else { throw usageError(command) }
                return .structure(operation: .exportFile(format: format, name: arguments.count == 3 ? arguments[2] : nil))
            case "save":
                guard arguments.count == 9 else { throw usageError(command) }
                let name = try parseNamespacedIdentifier(arguments[1], kind: "结构名称")
                let dimension = try parseDimension(arguments[2])
                let coordinates = try parseCoordinates(Array(arguments[3...8]))
                return .structure(operation: .save(
                    name: name,
                    dimension: dimension,
                    region: CommandBlockBox(coordinates[0], coordinates[1])
                ))
            case "load":
                guard arguments.count == 6 else { throw usageError(command) }
                return .structure(operation: .load(
                    name: try parseNamespacedIdentifier(arguments[1], kind: "结构名称"),
                    dimension: try parseDimension(arguments[2]),
                    destination: try parseCoordinates(Array(arguments[3...5]))[0]
                ))
            case "delete":
                guard arguments.count == 2 else { throw usageError(command) }
                if arguments[1] == "ALL" { return .structure(operation: .delete(name: nil)) }
                return .structure(operation: .delete(
                    name: try parseNamespacedIdentifier(arguments[1], kind: "结构名称")
                ))
            default:
                throw usageError(command)
            }
        case "tickingarea":
            if arguments.isEmpty { return .tickingArea(operation: .list(dimension: nil)) }
            guard let action = arguments.first?.lowercased() else { throw usageError(command) }
            switch action {
            case "add":
                guard arguments.count >= 2 else { throw usageError(command) }
                let shape = arguments[1].lowercased()
                guard shape == "square" || shape == "circle" else { throw usageError(command) }
                let area: CommandTickingAreaSpec
                if shape == "square" {
                    guard (8...9).contains(arguments.count) else { throw usageError(command) }
                    let dimension = try parseDimension(arguments[2])
                    let x1 = try parseChunkCoordinate(arguments[3], name: "X1")
                    let z1 = try parseChunkCoordinate(arguments[4], name: "Z1")
                    let x2 = try parseChunkCoordinate(arguments[5], name: "X2")
                    let z2 = try parseChunkCoordinate(arguments[6], name: "Z2")
                    area = CommandTickingAreaSpec(
                        dimension: dimension,
                        isCircle: false,
                        minimumX: min(x1, x2),
                        minimumZ: min(z1, z2),
                        maximumX: max(x1, x2),
                        maximumZ: max(z1, z2),
                        name: try parseTickingAreaName(arguments[7]),
                        preload: arguments.count == 9 ? try parseBooleanFlag(arguments[8], name: "是否预加载") : false
                    )
                } else {
                    guard (7...8).contains(arguments.count) else { throw usageError(command) }
                    let dimension = try parseDimension(arguments[2])
                    let chunkX = try parseChunkCoordinate(arguments[3], name: "中心区块 X")
                    let chunkZ = try parseChunkCoordinate(arguments[4], name: "中心区块 Z")
                    let radius = try parseTickingAreaRadius(arguments[5])
                    let centerBlockX = Int64(chunkX) * MapCoordinate.blocksPerChunk
                    let centerBlockZ = Int64(chunkZ) * MapCoordinate.blocksPerChunk
                    let radiusBlocks = Int64(radius) * MapCoordinate.blocksPerChunk
                    guard let minimumX = Int32(exactly: centerBlockX - radiusBlocks),
                          let minimumZ = Int32(exactly: centerBlockZ - radiusBlocks),
                          let maximumX = Int32(exactly: centerBlockX + radiusBlocks),
                          let maximumZ = Int32(exactly: centerBlockZ + radiusBlocks) else {
                        throw MCBEEditorError.malformedData("圆形常加载区域坐标或半径溢出")
                    }
                    area = CommandTickingAreaSpec(
                        dimension: dimension,
                        isCircle: true,
                        minimumX: minimumX,
                        minimumZ: minimumZ,
                        maximumX: maximumX,
                        maximumZ: maximumZ,
                        name: try parseTickingAreaName(arguments[6]),
                        preload: arguments.count == 8 ? try parseBooleanFlag(arguments[7], name: "是否预加载") : false
                    )
                }
                try validateTickingAreaSpec(area)
                return .tickingArea(operation: .add(area))
            case "delete":
                guard arguments.count == 2 else { throw usageError(command) }
                return .tickingArea(operation: .delete(name: arguments[1] == "ALL" ? nil : try parseTickingAreaName(arguments[1])))
            case "list", "query":
                guard (1...2).contains(arguments.count) else { throw usageError(command) }
                return .tickingArea(operation: .list(dimension: arguments.count == 1 || arguments[1] == "ALL" ? nil : try parseDimension(arguments[1])))
            default:
                throw usageError(command)
            }
        default:
            throw MCBEEditorError.malformedData("不存在的命令：\(command)。输入 help 查看全部命令。")
        }
    }

    static func helpText(for command: String? = nil) -> String {
        if let command = command { return usage[command] ?? "不存在的命令：\(command)" }
        return commandNames.compactMap { usage[$0] }.joined(separator: "\n\n")
    }

    private static func usageError(_ command: String) -> MCBEEditorError {
        .malformedData("参数格式错误。\n\(usage[command] ?? command)")
    }

    static func dimensionName(for rawValue: Int32) -> String {
        switch rawValue {
        case 0: return "overworld"
        case 1: return "nether"
        case 2: return "the_end"
        default: return String(rawValue)
        }
    }

    private static func parseDimension(_ text: String) throws -> Int32 {
        switch text.lowercased() {
        case "overworld", "minecraft:overworld": return 0
        case "nether", "minecraft:nether": return 1
        case "the_end", "minecraft:the_end": return 2
        default:
            guard let id = Int32(text) else { throw MCBEEditorError.malformedData("维度名称或Int32 ID无效：\(text)") }
            return id
        }
    }

    private static func validateTickingAreaSpec(_ area: CommandTickingAreaSpec) throws {
        let count: Int64
        if area.isCircle {
            let centerX = (Int64(area.minimumX) + Int64(area.maximumX)) / 2
            let centerZ = (Int64(area.minimumZ) + Int64(area.maximumZ)) / 2
            let radiusBlocks = max(
                abs(Int64(area.maximumX) - centerX),
                abs(Int64(area.maximumZ) - centerZ)
            )
            let radius = (radiusBlocks + 15) / 16
            guard radius <= 4 else {
                throw MCBEEditorError.unsupported("圆形常加载区域半径最多为 4 个区块")
            }
            var total: Int64 = 0
            for dz in -radius...radius {
                for dx in -radius...radius where dx * dx + dz * dz <= radius * radius { total += 1 }
            }
            count = total
        } else {
            count = (Int64(abs(Int64(area.maximumX) - Int64(area.minimumX))) + 1)
                * (Int64(abs(Int64(area.maximumZ) - Int64(area.minimumZ))) + 1)
        }
        guard count > 0, count <= 100 else {
            throw MCBEEditorError.unsupported("每个常加载区域最多包含 100 个区块")
        }
    }

    private static func parseChunkCoordinate(_ text: String, name: String) throws -> Int32 {
        guard let value = Int32(text) else {
            throw MCBEEditorError.malformedData("\(name) 必须是 Int32 区块坐标：\(text)")
        }
        return value
    }

    private static func parseTickingAreaName(_ text: String) throws -> String {
        guard !text.isEmpty, text != "ALL" else {
            throw MCBEEditorError.malformedData("常加载区域名称不能为空，也不能使用保留字 ALL")
        }
        guard text.range(of: "^[A-Za-z0-9_.:-]+$", options: .regularExpression) != nil else {
            throw MCBEEditorError.malformedData("常加载区域名称只能包含字母、数字、下划线、点、冒号和连字符")
        }
        return text
    }

    private static func parseTickingAreaRadius(_ text: String) throws -> Int32 {
        guard let value = Int32(text), value >= 0, value <= 4 else {
            throw MCBEEditorError.malformedData("圆形常加载区域半径必须是 0～4 的区块数整数")
        }
        return value
    }

    private static func parseTimeInteger(_ text: String, allowNegative: Bool) throws -> Int64 {
        guard let value = Int64(text), allowNegative || value >= 0 else {
            let range = allowNegative ? "Int64 整数" : "0…9223372036854775807 的非负整数"
            throw MCBEEditorError.malformedData("time 参数必须是\(range)：\(text)")
        }
        return value
    }

    private static func parseExperienceInteger(_ text: String, name: String, allowNegative: Bool) throws -> Int64 {
        guard let value = Int64(text), allowNegative || value >= 0 else {
            let range = allowNegative ? "Int64 整数" : "非负 Int64 整数"
            throw MCBEEditorError.malformedData("\(name)必须是\(range)：\(text)")
        }
        return value
    }

    private static func parseExperienceLevel(_ text: String) throws -> Int32 {
        guard let value = Int32(text), (0...24_791).contains(value) else {
            throw MCBEEditorError.malformedData("经验等级必须是 0～24791 的整数")
        }
        return value
    }

    private static func parseExperiencePercent(_ text: String) throws -> Float {
        guard let value = Float(text), value.isFinite, value >= 0, value <= 1 else {
            throw MCBEEditorError.malformedData("经验条进度必须是 0～1 的浮点数")
        }
        return value
    }

    private static func parseTeleportCoordinate(_ text: String, name: String) throws -> Double {
        guard let value = Double(text), value.isFinite, Float(value).isFinite else {
            throw MCBEEditorError.malformedData("teleport 的 \(name) 坐标必须是可写入 Pos 的有限整数或浮点数：\(text)")
        }
        return value
    }

    private static func parseTeleportY(_ text: String) throws -> CommandTeleportY {
        if text.lowercased() == "auto" { return .automatic }
        guard let value = Double(text), value.isFinite, Float(value).isFinite else {
            throw MCBEEditorError.malformedData("teleport 的 Y 坐标必须是有限整数、浮点数或 Auto：\(text)")
        }
        return .fixed(value, integerLiteral: Int64(text) != nil)
    }

    private static func parseSummonUniqueID(_ text: String) throws -> Int64? {
        if text.lowercased() == "auto" { return nil }
        guard let value = Int64(text), value != 0 else {
            throw MCBEEditorError.malformedData("summon 的 UniqueID 必须是 Auto 或非零 Long 整数")
        }
        return value
    }

    // Validate before batch execution, without rewriting the original tags.
    static func summonNBTMetadata(_ tags: [NBTNamedTag]) throws -> (position: CommandEntityCoordinate, dimension: Int32, uniqueID: Int64?) {
        let positionTag = try summonReservedTag(tags, names: ["pos", "position"])
        guard case .list(let elementType, let values)? = positionTag?.value, values.count == 3 else {
            throw MCBEEditorError.malformedData("summon 的完整 NBT 必须包含 Pos：恰好三个可写入 Float 的有限数字组成的 List")
        }
        let coordinates: [Double] = values.compactMap { value in
            guard value.type == elementType else { return nil }
            switch value {
            case .byte, .short, .int, .long: return value.integerValue().map(Double.init)
            case .float(let value): return Double(value)
            case .double(let value): return value
            default: return nil
            }
        }
        guard coordinates.count == 3,
              coordinates.allSatisfy({ $0.isFinite && abs($0) <= Double(Float.greatestFiniteMagnitude) }) else {
            throw MCBEEditorError.malformedData("summon 的 Pos 必须为恰好三个可写入 Float 的有限数字组成的 List")
        }
        var dimension: Int32 = 0
        if let tag = try summonReservedTag(tags, names: ["dimensionid", "dimension"]) {
            guard [.byte, .short, .int, .long].contains(tag.value.type),
                  let number = tag.value.integerValue(), let value = Int32(exactly: number) else {
                throw MCBEEditorError.malformedData("summon 的 DimensionId/Dimension 必须是 Int32 范围内的整数 NBT 标签")
            }
            dimension = value
        }
        var uniqueID: Int64?
        if let tag = try summonReservedTag(tags, names: ["uniqueid"]) {
            guard case .long(let value) = tag.value, value != 0 else {
                throw MCBEEditorError.malformedData("summon 的 UniqueID 必须是非零 Long 标签")
            }
            uniqueID = value
        }
        return (CommandEntityCoordinate(x: coordinates[0], y: coordinates[1], z: coordinates[2]), dimension, uniqueID)
    }

    private static func summonReservedTag(_ tags: [NBTNamedTag], names: [String]) throws -> NBTNamedTag? {
        let matches = tags.filter { names.contains($0.name.lowercased()) }
        guard matches.count <= 1 else {
            throw MCBEEditorError.malformedData("summon 的 \(names[0]) 标签重复或存在多个别名")
        }
        return matches.first
    }

    private static func parseEntityCoordinate(_ values: [String]) throws -> CommandEntityCoordinate {
        guard values.count == 3 else {
            throw MCBEEditorError.malformedData("实体坐标必须恰好包含 X、Y、Z 三个数值")
        }
        let names = ["X", "Y", "Z"]
        var parsed = [Double]()
        parsed.reserveCapacity(3)
        for (index, text) in values.enumerated() {
            guard let value = Double(text), value.isFinite, Float(value).isFinite else {
                throw MCBEEditorError.malformedData("实体 \(names[index]) 坐标必须是可写入 Pos 的有限整数或浮点数：\(text)")
            }
            parsed.append(value)
        }
        return CommandEntityCoordinate(x: parsed[0], y: parsed[1], z: parsed[2])
    }

    static func coordinateText(_ value: Double) -> String {
        guard value.isFinite else { return String(value) }
        if value.rounded() == value {
            return String(format: "%.0f", value)
        }
        return String(format: "%.9g", value)
    }

    private static func parseWeatherDuration(_ text: String) throws -> Int32 {
        guard let value = Int32(text), value >= 0 else {
            throw MCBEEditorError.malformedData("天气持续时间必须是 0…2147483647 的游戏刻整数")
        }
        return value
    }

    private static func parseWeatherIntensity(_ text: String) throws -> Float {
        guard let value = Float(text), value.isFinite, value >= 0, value <= 1 else {
            throw MCBEEditorError.malformedData("天气强度必须是 0.0～1.0 的浮点数")
        }
        return value
    }

    private static func parseTarget(_ text: String) throws -> CommandTarget {
        switch text {
        case "@s": return .localPlayer
        case "@a": return .allPlayers
        case "@e": return .allEntities
        default:
            if let uniqueID = Int64(text), uniqueID != 0 { return .uniqueID(uniqueID) }
            return .identifier(try parseNamespacedIdentifier(text, kind: "目标实体"))
        }
    }

    private static func isEntityQueryTarget(_ text: String) -> Bool {
        let vanillaDimension = ["minecraft:overworld", "minecraft:nether", "minecraft:the_end"].contains(text.lowercased())
        return text.hasPrefix("@") || text.range(of: "^[+-]?[0-9]+$", options: .regularExpression) != nil
            || text.contains(":") && !vanillaDimension
    }

    private static func parseNamespacedIdentifier(_ text: String, kind: String) throws -> String {
        let pattern = "^[a-z0-9_.-]+:[a-z0-9_./-]+$"
        guard text.range(of: pattern, options: .regularExpression) != nil else {
            throw MCBEEditorError.malformedData("\(kind)字符串 ID 格式无效：\(text)")
        }
        return text
    }

    private static func parseEffectSelection(_ text: String) throws -> CommandEffectSelection {
        if text == "ALL" { return .all }
        let identifier = text.hasPrefix("minecraft:") ? String(text.dropFirst(10)) : text
        guard let entry = BedrockDataValueCatalog.statusEffects.first(where: { $0.identifier == identifier }) else {
            throw MCBEEditorError.malformedData(
                "状态效果字符串 ID 没有对应的数字 ID：\(text)"
            )
        }
        return .single(entry)
    }

    private static func parseEffectDuration(_ text: String) throws -> Int32 {
        guard let value = Int32(text) else {
            throw MCBEEditorError.malformedData("状态效果持续时间必须是 Int32 整数（-2147483648…2147483647）")
        }
        return value
    }

    private static func parseEffectAmplifier(_ text: String) throws -> UInt8 {
        guard let value = Int16(text), value >= -128, value <= 255 else {
            throw MCBEEditorError.malformedData("状态效果等级必须是 -128…255 的整数；按 Bedrock Byte 原始值写入")
        }
        if value < 0 { return UInt8(bitPattern: Int8(value)) }
        return UInt8(value)
    }

    private static func parseStorageLayer(_ text: String) throws -> Int {
        guard let value = UInt8(text), value < UInt8.max else {
            throw MCBEEditorError.malformedData("storage 层数必须是 0…254；最多只能持久化 255 个 storage")
        }
        return Int(value)
    }

    private static func parseGiveSlot(_ text: String) throws -> CommandGiveSlot {
        if text.lowercased() == "auto" { return .automatic }
        guard let value = Int8(text), (0...35).contains(Int(value)) else {
            throw MCBEEditorError.malformedData("give 的 Slot 必须是 Auto 或 0～35 的整数")
        }
        return .indexed(value)
    }

    private static func parseItemCount(_ text: String) throws -> Int64 {
        guard let value = Int64(text), value > 0 else {
            throw MCBEEditorError.malformedData("物品数目必须是大于 0 的 Int64 整数")
        }
        return value
    }

    private static func parseBooleanFlag(_ text: String, name: String) throws -> Bool {
        switch text {
        case "0": return false
        case "1": return true
        default: throw MCBEEditorError.malformedData("\(name)只能输入 0 或 1")
        }
    }

    private static func parseCoordinates(_ values: [String]) throws -> [CommandBlockCoordinate] {
        guard values.count % 3 == 0 else { throw MCBEEditorError.malformedData("坐标必须每组三个整数") }
        var result = [CommandBlockCoordinate]()
        for offset in stride(from: 0, to: values.count, by: 3) {
            guard let x = Int32(values[offset]),
                  let y = Int32(values[offset + 1]),
                  let z = Int32(values[offset + 2]) else {
                throw MCBEEditorError.malformedData("方块坐标必须是 Int32 整数：\(values[offset...offset + 2].joined(separator: " "))")
            }
            result.append(CommandBlockCoordinate(x: Int64(x), y: y, z: Int64(z)))
        }
        return result
    }

    private static func parseBiomeID(_ text: String) throws -> CommandBiomeID {
        if let numeric = Int64(text) {
            guard numeric >= Int64(Int32.min), numeric <= Int64(UInt32.max) else {
                throw MCBEEditorError.malformedData(
                    "生物群系数字 ID 必须能表示为 32 位整数原始值：\(text)"
                )
            }
            return CommandBiomeID(rawValue: UInt32(truncatingIfNeeded: numeric), displayText: text)
        }
        let identifier = text.lowercased()
        guard let entry = BedrockDataValueCatalog.biome(forIdentifier: identifier) else {
            throw MCBEEditorError.malformedData(
                "生物群系字符串 ID 没有对应的数字 ID：\(text)"
            )
        }
        return CommandBiomeID(rawValue: UInt32(entry.id), displayText: entry.identifier)
    }

    private static func parseBlockName(_ text: String) throws -> String {
        let pattern = "^[a-z0-9_.-]+:[a-z0-9_./-]+$"
        guard text.range(of: pattern, options: .regularExpression) != nil else {
            throw MCBEEditorError.malformedData("方块名称格式无效：\(text)")
        }
        return text
    }

    /// A block consumes its first following NBT as states. Another final NBT is
    /// the block entity; NULL separates an empty states list from its template.
    private static func parseBlockArguments(_ arguments: [String], offset: Int) throws -> ([CommandBlockStateSpec], CommandBlockEntitySpec) {
        var storages = [CommandBlockStateSpec]()
        var index = offset
        while index < arguments.count {
            let token = arguments[index]
            if !storages.isEmpty, index == arguments.count - 1,
               ["preserve", "empty"].contains(token.lowercased()) || token.hasPrefix("'") {
                return (storages, try CommandBlockEntitySpec.parse(token))
            }
            let name = try parseBlockName(token)
            index += 1
            guard storages.count < Int(UInt8.max) else {
                throw MCBEEditorError.malformedData("fill/setblock 最多接受 255 个 storage")
            }
            var states = [NBTNamedTag]()
            if index < arguments.count, arguments[index].lowercased() == "null" || arguments[index].hasPrefix("'") {
                states = try parseStates(arguments[index])
                index += 1
            }
            storages.append(CommandBlockStateSpec(name: name, states: states))
        }
        return (storages, .preserve)
    }

    static func parseStates(_ text: String) throws -> [NBTNamedTag] {
        if text.lowercased() == "null" { return [] }
        guard !text.isEmpty else {
            throw MCBEEditorError.malformedData("NBT 标签不能为空；不添加标签请填写 NULL")
        }
        var parser = CommandNBTTextParser(text: text)
        let tags = try parser.parseNamedTags()
        parser.skipWhitespace()
        guard parser.isAtEnd else {
            throw MCBEEditorError.malformedData("NBT 标签末尾存在无法识别的内容：\(parser.remainingText)")
        }
        return tags
    }

    private static func tokenize(_ text: String) throws -> [String] {
        var tokens = [String]()
        var index = text.startIndex
        while index < text.endIndex {
            while index < text.endIndex, text[index].isWhitespace {
                index = text.index(after: index)
            }
            guard index < text.endIndex else { break }
            let start = index
            if text[index] == "'" {
                var parser = CommandNBTTextParser(text: text, index: index)
                _ = try parser.parseNamedTags()
                index = parser.index
                if index < text.endIndex, !text[index].isWhitespace {
                    throw MCBEEditorError.malformedData("NBT 参数后必须使用空格分隔下一个命令参数")
                }
            } else {
                while index < text.endIndex, !text[index].isWhitespace {
                    index = text.index(after: index)
                }
            }
            tokens.append(String(text[start..<index]))
        }
        return tokens
    }

    private indirect enum CommandNBTTypeDescriptor {
        case value(NBTTagType)
        case list(CommandNBTTypeDescriptor?)

        var tagType: NBTTagType {
            switch self {
            case .value(let type): return type
            case .list: return .list
            }
        }
    }

    private struct CommandNBTTextParser {
        let text: String
        var index: String.Index

        init(text: String, index: String.Index? = nil) {
            self.text = text
            self.index = index ?? text.startIndex
        }

        var isAtEnd: Bool { index >= text.endIndex }
        var remainingText: String { isAtEnd ? "" : String(text[index...]) }

        mutating func skipWhitespace() {
            while !isAtEnd, text[index].isWhitespace { index = text.index(after: index) }
        }

        mutating func parseNamedTags(until closing: Character? = nil) throws -> [NBTNamedTag] {
            skipWhitespace()
            if let closing = closing, peek == closing { return [] }
            var tags = [NBTNamedTag]()
            var names = Set<String>()
            while true {
                let tag = try parseNamedTag()
                guard names.insert(tag.name).inserted else {
                    throw MCBEEditorError.malformedData("同一 Compound 中存在重复 NBT 标签：\(tag.name)")
                }
                tags.append(tag)
                let endOfTag = index
                skipWhitespace()
                if let closing = closing, peek == closing { break }
                if peek != "," {
                    // At the command root, whitespace terminates the NBT argument.
                    // Restore the exact end so the tokenizer can keep the next
                    // command parameter separate. Nested Compound whitespace is
                    // still consumed because it has an explicit closing brace.
                    if closing == nil { index = endOfTag }
                    break
                }
                advance()
                skipWhitespace()
                if isAtEnd || (closing != nil && peek == closing) {
                    throw MCBEEditorError.malformedData("NBT 标签列表末尾不能有逗号")
                }
            }
            return tags
        }

        private mutating func parseNamedTag() throws -> NBTNamedTag {
            let descriptor = try parseTypeDescriptor()
            let name = try parseQuotedString(quote: "\"")
            guard !name.isEmpty else { throw MCBEEditorError.malformedData("NBT 标签名称不能为空") }
            try expect("=")
            try expect("\"")
            let value = try parsePayload(descriptor, listTerminator: "\"")
            try expect("\"")
            return NBTNamedTag(name: name, value: value)
        }

        private mutating func parseTypeDescriptor(listElement: Bool = false) throws -> CommandNBTTypeDescriptor {
            let name = try parseQuotedString(quote: "'")
            if name.isEmpty, listElement { return .value(.end) }
            guard let type = tagType(named: name), type != .end else {
                throw MCBEEditorError.malformedData("不支持的 NBT 类型：\(name)")
            }
            if type == .list {
                // List<List> may use anonymous values with a separate descriptor
                // for each child. The outer element type is still known as List.
                if listElement, peek != "'" { return .list(nil) }
                return .list(try parseTypeDescriptor(listElement: true))
            }
            return .value(type)
        }

        private func tagType(named name: String) -> NBTTagType? {
            switch name {
            case "Byte": return .byte
            case "Short": return .short
            case "Int": return .int
            case "Long": return .long
            case "Float": return .float
            case "Double": return .double
            case "ByteArray": return .byteArray
            case "String": return .string
            case "List": return .list
            case "Compound": return .compound
            case "IntArray": return .intArray
            case "LongArray": return .longArray
            default: return nil
            }
        }

        private mutating func parsePayload(
            _ descriptor: CommandNBTTypeDescriptor,
            listTerminator: Character
        ) throws -> NBTValue {
            switch descriptor {
            case .list(let element):
                guard let element else { throw MCBEEditorError.malformedData("List 缺少元素类型") }
                return .list(element.tagType, try parseListValues(element: element, terminator: listTerminator))
            case .value(let type):
                switch type {
                case .byte:
                    let raw = try readScalarUntilQuote()
                    guard let number = Int8(raw) else { throw invalidValue(type, raw) }
                    return .byte(number)
                case .short:
                    let raw = try readScalarUntilQuote()
                    guard let number = Int16(raw) else { throw invalidValue(type, raw) }
                    return .short(number)
                case .int:
                    let raw = try readScalarUntilQuote()
                    guard let number = Int32(raw) else { throw invalidValue(type, raw) }
                    return .int(number)
                case .long:
                    let raw = try readScalarUntilQuote()
                    guard let number = Int64(raw) else { throw invalidValue(type, raw) }
                    return .long(number)
                case .float:
                    let raw = try readScalarUntilQuote()
                    guard let number = Float(raw), number.isFinite else { throw invalidValue(type, raw) }
                    return .float(number)
                case .double:
                    let raw = try readScalarUntilQuote()
                    guard let number = Double(raw), number.isFinite else { throw invalidValue(type, raw) }
                    return .double(number)
                case .string:
                    return .string(try readEscaped(until: "\""))
                case .byteArray:
                    let values: [Int8] = try parseNumericArray(type: type, convert: { Int8($0) })
                    return .byteArray(Data(values.map { UInt8(bitPattern: $0) }))
                case .intArray:
                    let values: [Int32] = try parseNumericArray(type: type, convert: { Int32($0) })
                    return .intArray(values)
                case .longArray:
                    let values: [Int64] = try parseNumericArray(type: type, convert: { Int64($0) })
                    return .longArray(values)
                case .compound:
                    try expect("{")
                    let tags = try parseNamedTags(until: "}")
                    try expect("}")
                    return .compound(tags)
                case .list, .end:
                    throw MCBEEditorError.malformedData("NBT 类型描述无效")
                }
            }
        }

        private mutating func parseListValues(
            element: CommandNBTTypeDescriptor,
            terminator: Character
        ) throws -> [NBTValue] {
            skipWhitespace()
            if peek == terminator { return [] }
            guard element.tagType != .end else {
                throw MCBEEditorError.malformedData("未指定元素类型的 List 必须为空")
            }
            var values = [NBTValue]()
            while true {
                values.append(try parseListElement(element, terminator: terminator))
                skipWhitespace()
                if peek == terminator { break }
                guard peek == "," else {
                    throw MCBEEditorError.malformedData("List 元素之间必须使用英文逗号分隔")
                }
                advance()
                skipWhitespace()
                if peek == terminator {
                    throw MCBEEditorError.malformedData("List 末尾不能有逗号")
                }
            }
            return values
        }

        private mutating func parseListElement(
            _ descriptor: CommandNBTTypeDescriptor,
            terminator: Character
        ) throws -> NBTValue {
            if descriptor.tagType == .list, peek == "[" {
                let saved = index
                advance()
                skipWhitespace()
                if startsAnonymousValue() {
                    do {
                        let actual = try parseTypeDescriptor()
                        guard actual.tagType == .list else {
                            throw MCBEEditorError.malformedData("匿名元素类型与 List 声明不一致")
                        }
                        try expect("=")
                        let closing: Character = peek == "\"" ? "\"" : "]"
                        try expect(closing == "\"" ? "\"" : "[")
                        let value = try parsePayload(actual, listTerminator: closing)
                        try expect(closing)
                        try expect("]")
                        return value
                    } catch {
                        // A legacy compact String can look like a descriptor.
                        // Accept it as typed only after the whole wrapper parses.
                        guard case .list(.some(.value(.string))) = descriptor else { throw error }
                    }
                }
                index = saved
            }
            switch descriptor {
            case .list(let child):
                guard let child else {
                    throw MCBEEditorError.malformedData("嵌套 List 元素必须使用带类型的匿名值")
                }
                try expect("[")
                let values = try parseListValues(element: child, terminator: "]")
                try expect("]")
                return .list(child.tagType, values)
            case .value(let type):
                switch type {
                case .compound:
                    try expect("{")
                    let tags = try parseNamedTags(until: "}")
                    try expect("}")
                    return .compound(tags)
                case .byteArray:
                    let values: [Int8] = try parseNumericArray(type: type, convert: { Int8($0) })
                    return .byteArray(Data(values.map { UInt8(bitPattern: $0) }))
                case .intArray:
                    return .intArray(try parseNumericArray(type: type, convert: { Int32($0) }))
                case .longArray:
                    return .longArray(try parseNumericArray(type: type, convert: { Int64($0) }))
                case .string:
                    return .string(try readListScalar(terminator: terminator, preserveWhitespace: true))
                case .byte:
                    let raw = try readListScalar(terminator: terminator)
                    guard let number = Int8(raw) else { throw invalidValue(type, raw) }
                    return .byte(number)
                case .short:
                    let raw = try readListScalar(terminator: terminator)
                    guard let number = Int16(raw) else { throw invalidValue(type, raw) }
                    return .short(number)
                case .int:
                    let raw = try readListScalar(terminator: terminator)
                    guard let number = Int32(raw) else { throw invalidValue(type, raw) }
                    return .int(number)
                case .long:
                    let raw = try readListScalar(terminator: terminator)
                    guard let number = Int64(raw) else { throw invalidValue(type, raw) }
                    return .long(number)
                case .float:
                    let raw = try readListScalar(terminator: terminator)
                    guard let number = Float(raw), number.isFinite else { throw invalidValue(type, raw) }
                    return .float(number)
                case .double:
                    let raw = try readListScalar(terminator: terminator)
                    guard let number = Double(raw), number.isFinite else { throw invalidValue(type, raw) }
                    return .double(number)
                case .list, .end:
                    throw MCBEEditorError.malformedData("List 元素类型无效")
                }
            }
        }

        private func startsAnonymousValue() -> Bool {
            // A compact String child can start with an apostrophe, including
            // a type name. Only a complete descriptor plus a payload is typed.
            var probe = self
            guard probe.peek == "'", (try? probe.parseTypeDescriptor()) != nil,
                  probe.peek == "=" else { return false }
            probe.advance()
            return probe.peek == "\"" || probe.peek == "["
        }

        private mutating func parseNumericArray<T>(
            type: NBTTagType,
            convert: (String) -> T?
        ) throws -> [T] {
            try expect("[")
            skipWhitespace()
            if peek == "]" { advance(); return [] }
            var values = [T]()
            while true {
                let raw = try readUntilAny([",", "]"]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty, let value = convert(raw) else { throw invalidValue(type, raw) }
                values.append(value)
                guard let character = peek else {
                    throw MCBEEditorError.malformedData("\(type.displayName) 缺少右中括号")
                }
                if character == "]" { advance(); break }
                advance()
                skipWhitespace()
                if peek == "]" { throw MCBEEditorError.malformedData("数组末尾不能有逗号") }
            }
            return values
        }

        private mutating func readScalarUntilQuote() throws -> String {
            let raw = try readEscaped(until: "\"").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { throw MCBEEditorError.malformedData("数值 NBT 标签不能为空") }
            return raw
        }

        private mutating func readListScalar(
            terminator: Character,
            preserveWhitespace: Bool = false
        ) throws -> String {
            var result = ""
            var escaped = false
            while let character = peek {
                if escaped {
                    result.append(character)
                    escaped = false
                    advance()
                    continue
                }
                if character == "\\" {
                    escaped = true
                    advance()
                    continue
                }
                if character == "," || character == terminator { break }
                result.append(character)
                advance()
            }
            if escaped { result.append("\\") }
            let value = preserveWhitespace ? result : result.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty, !preserveWhitespace {
                throw MCBEEditorError.malformedData("List 中存在空元素")
            }
            return value
        }

        private mutating func readEscaped(until terminator: Character) throws -> String {
            var result = ""
            var escaped = false
            while let character = peek {
                if escaped {
                    result.append(character)
                    escaped = false
                    advance()
                    continue
                }
                if character == "\\" {
                    escaped = true
                    advance()
                    continue
                }
                if character == terminator { return result }
                result.append(character)
                advance()
            }
            throw MCBEEditorError.malformedData("NBT 字符串缺少结束引号")
        }

        private mutating func readUntilAny(_ terminators: Set<Character>) throws -> String {
            var result = ""
            while let character = peek, !terminators.contains(character) {
                result.append(character)
                advance()
            }
            guard peek != nil else { throw MCBEEditorError.malformedData("NBT 数组未闭合") }
            return result
        }

        private mutating func parseQuotedString(quote: Character) throws -> String {
            try expect(quote)
            let value = try readEscaped(until: quote)
            try expect(quote)
            return value
        }

        private func invalidValue(_ type: NBTTagType, _ value: String) -> MCBEEditorError {
            .malformedData("\(type.displayName) 值无效：\(value)")
        }

        private var peek: Character? { isAtEnd ? nil : text[index] }

        private mutating func advance() {
            guard !isAtEnd else { return }
            index = text.index(after: index)
        }

        private mutating func expect(_ expected: Character) throws {
            guard peek == expected else {
                throw MCBEEditorError.malformedData("NBT 格式错误：应为 \(expected)，当前位置为 \(remainingText.prefix(24))")
            }
            advance()
        }
    }
}
