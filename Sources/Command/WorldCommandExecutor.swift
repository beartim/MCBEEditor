import Foundation

enum WorldCommandOutputStyle {
    case success
    case localPlayer
    case onlinePlayer
    case entity
    case block
    case blockEntity
}

struct WorldCommandOutputLine {
    let text: String
    let style: WorldCommandOutputStyle
}

struct WorldCommandExecutionResult {
    let message: String
    let changedWorld: Bool
    let outputLines: [WorldCommandOutputLine]

    init(message: String, changedWorld: Bool, outputLines: [WorldCommandOutputLine] = []) {
        self.message = message
        self.changedWorld = changedWorld
        self.outputLines = outputLines
    }
}

private struct SpreadDestination {
    let dimension: Int32
    let x: Int64
    let y: Int32
    let z: Int64
}

private struct ResolvedCommandTargets {
    let players: [PlayerNBTRecord]
    let entities: [BedrockWorldObject]

    var isEmpty: Bool { players.isEmpty && entities.isEmpty }
}

private enum EntitySelectionIdentity: Hashable {
    case uniqueID(Int64)
    case modernActor(Data, Int)
    case chunkRecord(Data, Int)
}

final class WorldCommandExecutor {
    private let session: WorldSession

    init(session: WorldSession) {
        self.session = session
    }

    func execute(_ command: ParsedWorldCommand) throws -> WorldCommandExecutionResult {
        switch command {
        case .help(let target):
            return WorldCommandExecutionResult(message: WorldCommandParser.helpText(for: target), changedWorld: false)
        case .dimensionAdd(let name, let id):
            try DimensionStore(database: session.database()).add(name: name, id: id)
            return WorldCommandExecutionResult(message: "dimension add 完成：\(name)=\(id)。", changedWorld: true)
        case .dimensionEmpty(let target):
            let store = try DimensionStore(database: session.database())
            let id = try store.resolve(target)
            let result = try store.empty(id: id)
            return WorldCommandExecutionResult(message: "dimension empty 完成：ID=\(id)；删除键=\(result.deletedKeyCount)，actor=\(result.removedActorCount)；维度已保留。", changedWorld: true)
        case .dimensionPurge(let target):
            let store = try DimensionStore(database: session.database())
            let id = try store.resolve(target)
            let result = try store.purge(id: id)
            return WorldCommandExecutionResult(message: "dimension purge 完成：ID=\(id)；删除键=\(result.deletedKeyCount)，actor=\(result.removedActorCount)，迁移玩家记录=\(result.affectedPlayerCount)；维度已删除。迁移坐标：当前位置(0.5,65.62,0.5)，重生点(0,64,0)。", changedWorld: true)
        case .dimensionQuery:
            let rows = try DimensionStore(database: session.database()).snapshot()
            let message = "dimension query：找到 \(rows.count) 个维度。"
            let lines = rows.map { WorldCommandOutputLine(text: $0.queryText, style: .success) }
            return WorldCommandExecutionResult(message: message, changedWorld: false,
                outputLines: lines.isEmpty ? [WorldCommandOutputLine(text: message, style: .success)] : lines)
        case .info:
            let rows = try WorldInspector().inspect(session: session)
            let lines = rows.map {
                WorldCommandOutputLine(text: "\($0.title)=\($0.value)", style: .success)
            }
            return WorldCommandExecutionResult(
                message: lines.map(\.text).joined(separator: "\n"),
                changedWorld: false,
                outputLines: lines
            )
        case .entity(let dimension, let region, let target):
            return try executeEntity(dimension: dimension, region: region, target: target)
        case .clear(let target):
            return WorldCommandExecutionResult(message: try clearItems(target: target), changedWorld: true)
        case .clearSpawnPoint(let target):
            return WorldCommandExecutionResult(message: try clearSpawnPoints(target: target), changedWorld: true)
        case .give(let target, let slot, let itemIdentifier, let count, let itemTags):
            let result = try give(target: target, slot: slot, itemIdentifier: itemIdentifier, count: count, itemTags: itemTags)
            return WorldCommandExecutionResult(message: result.message, changedWorld: result.changed)
        case .kill(let target, let killCreativePlayers):
            return WorldCommandExecutionResult(
                message: try kill(target: target, killCreativePlayers: killCreativePlayers),
                changedWorld: true
            )
        case .kick(let target):
            return WorldCommandExecutionResult(message: try kick(target: target), changedWorld: true)
        case .summon(let identifier, let dimension, let position, let additions, let uniqueID):
            return WorldCommandExecutionResult(
                message: try summon(identifier: identifier, dimension: dimension, position: position, additions: additions, requestedUniqueID: uniqueID),
                changedWorld: true
            )
        case .summonNBT(let tags):
            return WorldCommandExecutionResult(message: try summonNBT(tags), changedWorld: true)
        case .effect(let operation, let target, let selection):
            let result = try effect(operation: operation, target: target, selection: selection)
            return WorldCommandExecutionResult(message: result.message, changedWorld: result.changed)
        case .clone(let sourceDimension, let source, let targetDimension, let destination):
            let result = try CommandBlockStore.clone(
                session: session,
                sourceDimension: sourceDimension,
                source: source,
                targetDimension: targetDimension,
                destination: destination
            )
            return WorldCommandExecutionResult(message: result, changedWorld: true)
        case .fill(let targetDimension, let region, let storages, let blockEntity):
            return try CommandBlockStore(session: session, dimension: targetDimension)
                .fill(region: region, storages: storages, blockEntity: blockEntity)
        case .fillBiome(let targetDimension, let region, let biome):
            let horizontalRegion = BedrockMapRegion(
                minimumX: region.minimum.x,
                minimumZ: region.minimum.z,
                maximumX: region.maximum.x,
                maximumZ: region.maximum.z,
                dimension: targetDimension
            )
            let result = try BedrockChunkStore(session: session).setBiomeID(
                biome.rawValue,
                in: horizontalRegion,
                data3DYRange: region.minimum.y...region.maximum.y
            )
            let message = "fillbiome 完成：ID \(biome.displayText)，修改 \(result.changedChunkCount) 个区块、\(result.detailCount) 个生物群系位置；跳过 \(result.skippedChunkCount) 个无记录区块。"
            return WorldCommandExecutionResult(message: message, changedWorld: true)
        case .setBlock(let targetDimension, let position, let storages, let blockEntity):
            let region = CommandBlockBox(position, position)
            let result = try CommandBlockStore(session: session, dimension: targetDimension)
                .fill(region: region, storages: storages, blockEntity: blockEntity)
            return WorldCommandExecutionResult(
                message: result.message.replacingOccurrences(of: "fill 完成", with: "setblock 完成"),
                changedWorld: result.changedWorld
            )
        case .getBlock(let targetDimension, let position):
            return try executeGetBlock(dimension: targetDimension, position: position)
        case .chunk(let operation):
            return try executeChunk(operation)
        case .storage(let operation):
            return try executeStorage(operation)
        case .setWorldSpawn(let position):
            return WorldCommandExecutionResult(message: try setWorldSpawn(position), changedWorld: true)
        case .spawnPoint(let target, let dimension, let position):
            return WorldCommandExecutionResult(
                message: try setPlayerSpawnPoints(target: target, dimension: dimension, position: position),
                changedWorld: true
            )
        case .teleport(let target, let dimension, let x, let y, let z):
            return WorldCommandExecutionResult(
                message: try teleport(target: target, dimension: dimension, x: x, y: y, z: z),
                changedWorld: true
            )
        case .spread(let target):
            return try spread(target: target)
        case .dayLock(let locked):
            return WorldCommandExecutionResult(message: try setDayLock(locked), changedWorld: true)
        case .weatherQuery:
            let root = try session.document.readLevelDat().document.root
            guard case .compound = root else { throw MCBEEditorError.malformedData("level.dat 根标签不是 Compound") }
            let lines = ["rainLevel", "rainTime", "lightningLevel", "lightningTime", "doWeatherCycle"].map { name in
                let fallback = name == "doWeatherCycle" ? "1" : "NULL"
                return "\(name)=\(root.compoundValue(named: name).map(CommandNBTOutputFormatter.root) ?? fallback)"
            }
            return WorldCommandExecutionResult(message: lines.joined(separator: "\n"), changedWorld: false)
        case .weather(let settings):
            return WorldCommandExecutionResult(message: try setWeather(settings), changedWorld: true)
        case .time(let operation):
            let result = try executeTime(operation)
            return WorldCommandExecutionResult(message: result.message, changedWorld: result.changed)
        case .experience(let operation):
            return try executeExperience(operation)
        case .structure(let operation):
            let result = try executeStructure(operation)
            return WorldCommandExecutionResult(message: result.message, changedWorld: result.changed,
                outputLines: result.message.components(separatedBy: "\n").map { WorldCommandOutputLine(text: $0, style: .success) })
        case .tickingArea(let operation):
            let result = try executeTickingArea(operation)
            return WorldCommandExecutionResult(message: result.message, changedWorld: result.changed)
        }
    }

    // MARK: block/storage query and direct storage editing

    private func executeEntity(dimension: Int32?, region: CommandEntityBox?, target: CommandTarget) throws -> WorldCommandExecutionResult {
        struct QueryRecord {
            let identifier: String
            let uniqueID: Int64?
            let dimension: Int32
            let position: BedrockWorldObjectPosition?
            let root: NBTValue
            let isPlayer: Bool
            let isLocal: Bool
        }
        // Scan before filtering: the NBT dimension can differ from its stored
        // chunk/digp location. An explicit all-entity query has no GUI result cap.
        let scan = try BedrockWorldObjectScanner(database: session.database()).scanAll(
            dimensions: nil, includeEntities: true, includeBlockEntities: false, maximumObjects: Int.max
        )
        let players = PlayerNBTStore(session: session)
        let playerRecords = try players.records()
        let playerKeys = Set(playerRecords.map(\.key))
        var records = playerRecords.map { player -> QueryRecord in
            let position = players.currentPosition(for: player)
            return QueryRecord(identifier: "minecraft:player", uniqueID: players.uniqueID(for: player),
                dimension: players.currentDimension(for: player),
                position: position.map { BedrockWorldObjectPosition(x: $0.x, y: $0.y, z: $0.z) },
                root: player.document.root, isPlayer: true, isLocal: players.isLocalPlayer(player))
        }
        // A short player key may also parse as a binary chunk Entity key.
        // Suppress that duplicate storage view, preserving repeated UniqueIDs.
        records.append(contentsOf: scan.objects.filter { !playerKeys.contains($0.storage.primaryKey) }.map {
            QueryRecord(identifier: $0.identifier, uniqueID: $0.uniqueID, dimension: $0.dimension, position: $0.position,
                root: $0.document.root, isPlayer: $0.identifier == "minecraft:player", isLocal: false)
        })
        func oneLine(_ text: String) -> String {
            text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\r", with: "\\r")
                .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t")
        }
        var names = [Int32: String]()
        var diagnostics = scan.diagnostics
        do {
            names = Dictionary(uniqueKeysWithValues: try DimensionStore(database: session.database()).snapshot().map { ($0.id, $0.name) })
        } catch {
            diagnostics.append("无法读取维度名称，使用维度 ID：\(error.localizedDescription)")
        }
        func dimensionText(_ value: Int32) -> String {
            let name = names[value] ?? WorldCommandParser.dimensionName(for: value)
            return name == String(value) ? name : "\(oneLine(name))(\(value))"
        }
        func coordinateText(_ value: Double) -> String {
            let text = String(format: "%.17g", locale: Locale(identifier: "en_US_POSIX"), value)
            let parts = text.lowercased().split(separator: "e", omittingEmptySubsequences: false)
            if parts.count == 2, let exponent = Int(parts[1]) { return "\(parts[0])e\(exponent)" }
            return text
        }
        func positionText(_ position: BedrockWorldObjectPosition?) -> String {
            guard let position = position else { return "NULL" }
            return "(\(coordinateText(position.x)),\(coordinateText(position.y)),\(coordinateText(position.z)))"
        }
        func nbtText(_ root: NBTValue) throws -> String {
            if case .compound(let tags) = root { return try MCBESNBTCodec.encodeNamedTags(tags) }
            return try MCBESNBTCodec.encodeNamedTags([NBTNamedTag(name: "", value: root)])
        }
        var lines = try records.filter { object in
            switch target {
            case .allEntities: break
            case .localPlayer: guard object.isLocal else { return false }
            case .allPlayers: guard object.isPlayer else { return false }
            case .uniqueID(let value): guard object.uniqueID == value else { return false }
            case .identifier(let value): guard object.identifier == value else { return false }
            case .region: return false
            }
            guard dimension == nil || object.dimension == dimension else { return false }
            guard let region = region else { return true }
            guard let position = object.position else { return false }
            return region.contains(x: position.x, y: position.y, z: position.z)
        }.map { object in
            WorldCommandOutputLine(
                text: "\(oneLine(object.identifier)) Dimension=\(dimensionText(object.dimension)) Pos=\(positionText(object.position)) NBT=[\(try nbtText(object.root))]", style: .entity
            )
        }
        if lines.isEmpty {
            lines.append(WorldCommandOutputLine(text: "entity：没有匹配的实体。", style: .entity))
        }
        lines.append(contentsOf: diagnostics.map {
            WorldCommandOutputLine(text: "entity 扫描提示：\(oneLine($0))", style: .entity)
        })
        return WorldCommandExecutionResult(
            message: lines.map(\.text).joined(separator: "\n"), changedWorld: false, outputLines: lines
        )
    }

    private func executeGetBlock(
        dimension: Int32,
        position: CommandBlockCoordinate
    ) throws -> WorldCommandExecutionResult {
        let store = try CommandBlockStore(session: session, dimension: dimension)
        let result = try store.getBlock(at: position)
        let blockText: String
        if let storages = result.storages {
            blockText = "Block=[" + storages.enumerated().map { index, state in
                "Storage\(index)=[\(CommandNBTOutputFormatter.blockState(state))]"
            }.joined(separator: ",") + "]"
        } else {
            blockText = "Block=NULL"
        }
        let blockEntityText: String
        if let document = result.blockEntity {
            blockEntityText = "BlockEntity=[\(CommandNBTOutputFormatter.root(document.root))]"
        } else {
            blockEntityText = "BlockEntity=NULL"
        }
        return WorldCommandExecutionResult(
            message: blockText + "\n" + blockEntityText,
            changedWorld: false,
            outputLines: [
                WorldCommandOutputLine(text: blockText, style: .block),
                WorldCommandOutputLine(text: blockEntityText, style: .blockEntity)
            ]
        )
    }

    private func executeChunk(_ operation: CommandChunkOperation) throws -> WorldCommandExecutionResult {
        let store = BedrockChunkStore(session: session)
        switch operation {
        case .query(let dimension, let x, let z):
            let summaries: [BedrockChunkSummary]
            if let dimension = dimension, let x = x, let z = z {
                summaries = [try store.summary(at: ChunkPosition(x: x, z: z, dimension: dimension))]
            } else {
                let allowedDimensions: [Int32] = try dimension.map { [$0] } ?? DimensionStore(database: session.database()).snapshot().map(\.id)
                let allowedSet = Set(allowedDimensions)
                summaries = try store.listChunks()
                    .filter { allowedSet.contains($0.position.dimension) }
                    .sorted { lhs, rhs in
                        let leftDimension = allowedDimensions.firstIndex(of: lhs.position.dimension) ?? Int.max
                        let rightDimension = allowedDimensions.firstIndex(of: rhs.position.dimension) ?? Int.max
                        if leftDimension != rightDimension { return leftDimension < rightDimension }
                        if lhs.position.z != rhs.position.z { return lhs.position.z < rhs.position.z }
                        return lhs.position.x < rhs.position.x
                    }
            }

            let tickingAreas = (try? TickingAreaStore(session: session).records().map(\.area)) ?? []
            let lines = try summaries.map { summary in
                WorldCommandOutputLine(text: try chunkQueryText(summary, tickingAreas: tickingAreas), style: .block)
            }
            let message = lines.isEmpty
                ? "chunk query：没有匹配的已加载区块。"
                : lines.map(\.text).joined(separator: "\n")
            return WorldCommandExecutionResult(message: message, changedWorld: false, outputLines: lines)

        case .empty(let dimension, let x, let z):
            let position = ChunkPosition(x: x, z: z, dimension: dimension)
            let result = try store.clearChunk(position)
            let digest = result.deletedDigestCount > 0 ? "、\(result.deletedDigestCount) 条 digp" : ""
            let actors = result.deletedActorCount > 0 ? "、\(result.deletedActorCount) 个 Actor" : ""
            return WorldCommandExecutionResult(
                message: "chunk empty 完成：\(WorldCommandParser.dimensionName(for: dimension)) (\(x), \(z))，删除 \(result.deletedChunkRecordCount) 条旧区块记录\(digest)\(actors)，创建 \(result.createdMetadataRecordCount) 条纯空气区块元数据（\(result.versionRecordType.displayName) + FinalizedState=2）。",
                changedWorld: true
            )

        case .regenerateDeepslate(let x, let z):
            let position = ChunkPosition(x: x, z: z, dimension: 0)
            let result = try store.regenerateDeepslate(position)
            return WorldCommandExecutionResult(message: result.message(at: position), changedWorld: true)

        case .regenerate(let dimension, let x, let z):
            let position = ChunkPosition(x: x, z: z, dimension: dimension)
            let result = try store.regenerateChunk(position)
            let digest = result.deletedDigestCount > 0 ? "、\(result.deletedDigestCount) 条 digp" : ""
            let actors = result.deletedActorCount > 0 ? "、\(result.deletedActorCount) 个 Actor" : ""
            return WorldCommandExecutionResult(
                message: "chunk regenerate 完成：\(WorldCommandParser.dimensionName(for: dimension)) (\(x), \(z))，完整移除 \(result.deletedChunkRecordCount) 条区块记录\(digest)\(actors)；Minecraft 下次加载时会按种子重新生成。",
                changedWorld: true
            )
        }
    }

    private func chunkQueryText(_ summary: BedrockChunkSummary, tickingAreas: [BedrockTickingArea]) throws -> String {
        let dimension = WorldCommandParser.dimensionName(for: summary.position.dimension)
        let detail = summary.recordCount == 0 ? "无区块记录" : summary.detailText
        let generation = try chunkGenerationDescription(summary)
        let isSlime = BedrockSlimeChunk.isSlimeChunk(x: summary.position.x, z: summary.position.z)
        let isTicking = tickingAreas.contains { area in
            area.dimension == summary.position.dimension
                && area.contains(chunkX: summary.position.x, chunkZ: summary.position.z)
        }
        return "\(dimension) \(summary.coordinateText) · \(detail) · 生成情况：\(generation) · IsSlimeChunk=\(isSlime ? "True" : "False") · Ticking=\(isTicking ? "True" : "False")"
    }

    private func chunkGenerationDescription(_ summary: BedrockChunkSummary) throws -> String {
        let database = try session.database()
        let key = BedrockDBKey(
            position: summary.position,
            recordType: .finalizedState,
            subChunkIndex: nil
        ).encoded()
        if let raw = try database.get(key) {
            guard raw.count >= 4 else { return "已加载（FinalizedState 数据异常）" }
            var cursor = BinaryCursor(data: raw)
            let finalizedState = try cursor.readInt32LE()
            if finalizedState == 2 { return "已生成（FinalizedState=2）" }
            return "已加载（FinalizedState=\(finalizedState)）"
        }
        if summary.recordCount == 0 { return "未生成" }
        if summary.hasTerrain || summary.biomeRecordType != nil {
            return "已加载（无 FinalizedState）"
        }
        return "已加载元数据（无 FinalizedState）"
    }

    private func executeStorage(_ operation: CommandStorageOperation) throws -> WorldCommandExecutionResult {
        switch operation {
        case .query(let dimension, let position):
            let result = try CommandBlockStore(session: session, dimension: dimension).queryStorages(at: position)
            if result.isNotGenerated {
                let line = WorldCommandOutputLine(text: "Block not generated", style: .success)
                return WorldCommandExecutionResult(message: line.text, changedWorld: false, outputLines: [line])
            }
            let lines = result.states.enumerated().map { index, state in
                WorldCommandOutputLine(
                    text: "层\(index)=[\(CommandNBTOutputFormatter.blockState(state))]",
                    style: .block
                )
            }
            let message = lines.isEmpty ? "storage query：该位置没有可用的 storage。" : lines.map(\.text).joined(separator: "\n")
            return WorldCommandExecutionResult(message: message, changedWorld: false, outputLines: lines)


        case .set(let dimension, let position, let layer, let block):
            let result = try CommandBlockStore(session: session, dimension: dimension)
                .setStorage(at: position, layer: layer, block: block)
            return WorldCommandExecutionResult(message: result.message, changedWorld: result.changed)

        case .delete(let dimension, let position, let layer):
            let result = try CommandBlockStore(session: session, dimension: dimension)
                .deleteStorage(at: position, layer: layer)
            return WorldCommandExecutionResult(message: result.message, changedWorld: result.changed)

        case .clear(let dimension, let position, let keepThroughLayer):
            let result = try CommandBlockStore(session: session, dimension: dimension)
                .clearStorages(at: position, keepThroughLayer: keepThroughLayer)
            return WorldCommandExecutionResult(message: result.message, changedWorld: result.changed)
        }
    }

    // MARK: world spawn / player spawn

    private func setWorldSpawn(_ position: CommandBlockCoordinate) throws -> String {
        guard let x = Int32(exactly: position.x), let z = Int32(exactly: position.z) else {
            throw MCBEEditorError.malformedData("世界重生点 X/Z 必须在 Int32 范围内")
        }
        var file = try session.document.readLevelDat()
        guard case .compound(var tags) = file.document.root else {
            throw MCBEEditorError.malformedData("level.dat 根标签不是 Compound")
        }
        setTopLevelTag(name: "SpawnX", value: .int(x), in: &tags)
        setTopLevelTag(name: "SpawnY", value: .int(position.y), in: &tags)
        setTopLevelTag(name: "SpawnZ", value: .int(z), in: &tags)
        file.document.root = .compound(tags)
        try session.document.writeLevelDat(file)
        return "setworldspawn 完成：世界重生点设为 \(x) \(position.y) \(z)。"
    }

    private func setPlayerSpawnPoints(
        target: CommandTarget,
        dimension: Int32,
        position: CommandBlockCoordinate
    ) throws -> String {
        guard let x = Int32(exactly: position.x), let z = Int32(exactly: position.z) else {
            throw MCBEEditorError.malformedData("玩家重生点 X/Z 必须在 Int32 范围内")
        }
        let targets = try resolveTargets(target)
        guard !targets.players.isEmpty else {
            throw MCBEEditorError.unsupported("目标 \(target.displayText) 没有匹配到玩家；spawnpoint 不能用于普通实体")
        }
        var puts = [(key: Data, value: Data)]()
        puts.reserveCapacity(targets.players.count)
        for record in targets.players {
            guard case .compound(var tags) = record.document.root else {
                throw MCBEEditorError.malformedData("玩家 \(playerIdentity(record)) 的 NBT 根不是 Compound")
            }
            setTopLevelTag(name: "SpawnX", value: .int(x), in: &tags)
            setTopLevelTag(name: "SpawnY", value: .int(position.y), in: &tags)
            setTopLevelTag(name: "SpawnZ", value: .int(z), in: &tags)
            setTopLevelTag(name: "SpawnDimension", value: .int(dimension), in: &tags)
            setTopLevelTag(name: "SpawnForced", value: .byte(1), in: &tags)
            let document = NBTDocument(rootName: record.document.rootName, root: .compound(tags))
            puts.append((record.key, try BedrockNBTCodec.encode(document, encoding: .littleEndian)))
        }
        try session.database().applyBatch(puts: puts, deletes: [], sync: true)
        return "spawnpoint 完成：设置 \(puts.count) 个玩家的重生点为 \(WorldCommandParser.dimensionName(for: dimension)) \(x) \(position.y) \(z)。"
    }

    private func setTopLevelTag(name: String, value: NBTValue, in tags: inout [NBTNamedTag]) {
        let matches = tags.indices.filter { tags[$0].name.caseInsensitiveCompare(name) == .orderedSame }
        if let first = matches.first {
            tags[first] = NBTNamedTag(name: name, value: value)
            for index in matches.dropFirst().reversed() { tags.remove(at: index) }
        } else {
            tags.append(NBTNamedTag(name: name, value: value))
        }
    }

    // MARK: teleport / weather

    private func teleport(
        target: CommandTarget,
        dimension: Int32,
        x: Double,
        y: CommandTeleportY,
        z: Double
    ) throws -> String {
        let resolvedY: Double
        switch y {
        case .fixed(let value, _):
            resolvedY = value
        case .automatic:
            resolvedY = Double(try automaticTeleportY(x: x, z: z, dimension: dimension))
        }

        let targets = try resolveTargets(target)
        let entityPosition = BedrockWorldObjectPosition(x: x, y: resolvedY, z: z)
        let playerY = resolvedY + (y.addsPlayerEyeHeight ? 1.62 : 0)
        guard Float(playerY).isFinite else {
            throw MCBEEditorError.malformedData("玩家 teleport 的 Y 坐标增加 1.62 后超出 Pos 可写入范围")
        }
        let playerPosition = BedrockWorldObjectPosition(x: x, y: playerY, z: z)

        var playerPuts = [(key: Data, value: Data)]()
        playerPuts.reserveCapacity(targets.players.count)
        for record in targets.players {
            let document = try teleportedDocument(
                record.document,
                position: playerPosition,
                dimension: dimension
            )
            playerPuts.append((
                key: record.key,
                value: try BedrockNBTCodec.encode(document, encoding: .littleEndian)
            ))
        }
        if !playerPuts.isEmpty {
            try session.database().applyBatch(puts: playerPuts, deletes: [], sync: true)
        }

        let entityStore = BedrockWorldObjectNBTStore(session: session)
        var movedEntities = 0
        for object in stableEntityMutationOrder(targets.entities) {
            let document = try teleportedDocument(
                object.document,
                position: entityPosition,
                dimension: dimension
            )
            _ = try entityStore.save(object: object, document: document)
            movedEntities += 1
        }

        let resolvedText = WorldCommandParser.coordinateText(resolvedY)
        let yText = y.displayText == "Auto" ? "Auto→\(resolvedText)" : y.displayText
        let playerSuffix = targets.players.isEmpty || !y.addsPlayerEyeHeight
            ? ""
            : "；玩家 Pos Y=\(WorldCommandParser.coordinateText(playerY))"
        return "teleport 完成：将 \(targets.players.count) 个玩家和 \(movedEntities) 个实体传送到 \(WorldCommandParser.dimensionName(for: dimension)) 的 \(WorldCommandParser.coordinateText(x)) \(yText) \(WorldCommandParser.coordinateText(z))\(playerSuffix)。"
    }

    private func automaticTeleportY(x: Double, z: Double, dimension: Int32) throws -> Int32 {
        let blockX = try teleportAutoBlockCoordinate(x, name: "X")
        let blockZ = try teleportAutoBlockCoordinate(z, name: "Z")
        let renderer = BedrockBlockReader(database: try session.database())
        return try nonAirTeleportY(x: blockX, z: blockZ, dimension: dimension, renderer: renderer) ?? 63
    }

    private func teleportAutoBlockCoordinate(_ value: Double, name: String) throws -> Int64 {
        guard value.isFinite else {
            throw MCBEEditorError.malformedData("Auto 的 \(name) 坐标必须是有限数值")
        }
        let floored = floor(value)
        guard let coordinate = Int64(exactly: floored) else {
            throw MCBEEditorError.malformedData("Auto 的 \(name) 坐标超出 Int64 方块坐标范围")
        }
        return coordinate
    }

    private func nonAirTeleportY(
        x: Int64,
        z: Int64,
        dimension: Int32,
        renderer: BedrockBlockReader
    ) throws -> Int32? {
        let minimum = Int64(Int32.min) * 16
        let maximum = Int64(Int32.max) * 16 + 15
        guard (minimum...maximum).contains(x), (minimum...maximum).contains(z) else {
            throw MCBEEditorError.malformedData("Auto 的 X/Z 超出 Bedrock Int32 区块坐标范围")
        }
        let column = try renderer.blockColumn(blockX: x, blockZ: z, dimension: dimension)
        let blocks = column.blocks
        guard let highestIndex = blocks.firstIndex(where: isGeneratedNonAirBlock) else { return nil }
        let highest = blocks[highestIndex]

        if dimension == 1 {
            let belowHighest = blocks.index(after: highestIndex)..<blocks.endIndex
            if let airIndex = belowHighest.first(where: { isGeneratedAirBlock(blocks[$0]) }) {
                let belowAir = blocks.index(after: airIndex)..<blocks.endIndex
                if let lowerSolidIndex = belowAir.first(where: { isGeneratedNonAirBlock(blocks[$0]) }) {
                    return try blockAboveY(blocks[lowerSolidIndex], context: "下界内部最高非空气方块")
                }
            }
        }
        return try blockAboveY(highest, context: "最高非空气方块")
    }

    private func isGeneratedNonAirBlock(_ block: BedrockBlockRecord) -> Bool {
        block.isGenerated && block.layers.contains(where: { !$0.isAir })
    }

    private func isGeneratedAirBlock(_ block: BedrockBlockRecord) -> Bool {
        block.isGenerated && !block.layers.contains(where: { !$0.isAir })
    }

    private func blockAboveY(_ block: BedrockBlockRecord, context: String) throws -> Int32 {
        guard block.y < Int32.max else {
            throw MCBEEditorError.malformedData("\(context)上方的 Y 坐标溢出")
        }
        return block.y + 1
    }

    private func teleportedDocument(
        _ source: NBTDocument,
        position: BedrockWorldObjectPosition,
        dimension: Int32
    ) throws -> NBTDocument {
        guard case .compound(var tags) = source.root else {
            throw MCBEEditorError.malformedData("玩家或实体 NBT 根必须是 Compound")
        }
        setTopLevelTag(
            name: "Pos",
            value: .list(.float, [
                .float(Float(position.x)),
                .float(Float(position.y)),
                .float(Float(position.z))
            ]),
            in: &tags
        )
        setTopLevelTag(name: "DimensionId", value: .int(dimension), in: &tags)
        setTopLevelTag(name: "LastDimensionId", value: .int(dimension), in: &tags)
        setTopLevelTag(
            name: "Motion",
            value: .list(.float, [.float(0), .float(0), .float(0)]),
            in: &tags
        )
        return NBTDocument(rootName: source.rootName, root: .compound(tags))
    }

    private func spread(target: CommandTarget) throws -> WorldCommandExecutionResult {
        let targets = try resolveTargets(target)
        let summaries = try BedrockChunkStore(session: session).listChunks().filter {
            $0.hasTerrain
        }
        let grouped = Dictionary(grouping: summaries, by: { $0.position.dimension })
            .mapValues { $0.map(\.position) }
        let dimensions = grouped.keys.sorted()
        guard !dimensions.isEmpty else {
            throw MCBEEditorError.unsupported("世界中没有包含方块数据的已加载区块，无法执行 spread。")
        }

        let renderer = BedrockBlockReader(database: try session.database())
        var generator = SystemRandomNumberGenerator()
        var lines = [WorldCommandOutputLine]()
        var playerPuts = [(key: Data, value: Data)]()
        playerPuts.reserveCapacity(targets.players.count)

        // PlayerNBTStore already sorts the local player before online players.
        for record in targets.players {
            let destination = try randomSpreadDestination(
                groupedChunks: grouped,
                dimensions: dimensions,
                renderer: renderer,
                generator: &generator
            )
            let position = BedrockWorldObjectPosition(
                x: Double(destination.x), y: Double(destination.y) + 1.62, z: Double(destination.z)
            )
            let document = try teleportedDocument(
                record.document,
                position: position,
                dimension: destination.dimension
            )
            playerPuts.append((
                key: record.key,
                value: try BedrockNBTCodec.encode(document, encoding: .littleEndian)
            ))
            let style: WorldCommandOutputStyle = isLocalPlayer(record) ? .localPlayer : .onlinePlayer
            lines.append(WorldCommandOutputLine(
                text: spreadOutputLine(
                    identifier: "minecraft:player",
                    uniqueID: playerUniqueID(record),
                    dimension: destination.dimension,
                    position: position
                ),
                style: style
            ))
        }
        if !playerPuts.isEmpty {
            try session.database().applyBatch(puts: playerPuts, deletes: [], sync: true)
        }

        let entityStore = BedrockWorldObjectNBTStore(session: session)
        for object in stableEntityMutationOrder(targets.entities) {
            let destination = try randomSpreadDestination(
                groupedChunks: grouped,
                dimensions: dimensions,
                renderer: renderer,
                generator: &generator
            )
            let position = BedrockWorldObjectPosition(
                x: Double(destination.x), y: Double(destination.y), z: Double(destination.z)
            )
            let document = try teleportedDocument(
                object.document,
                position: position,
                dimension: destination.dimension
            )
            _ = try entityStore.save(object: object, document: document)
            lines.append(WorldCommandOutputLine(
                text: spreadOutputLine(
                    identifier: selectableIdentifier(object),
                    uniqueID: object.uniqueID,
                    dimension: destination.dimension,
                    position: position
                ),
                style: .entity
            ))
        }

        return WorldCommandExecutionResult(
            message: lines.map(\.text).joined(separator: "\n"),
            changedWorld: true,
            outputLines: lines
        )
    }

    private func randomSpreadDestination<R: RandomNumberGenerator>(
        groupedChunks: [Int32: [ChunkPosition]],
        dimensions: [Int32],
        renderer: BedrockBlockReader,
        generator: inout R
    ) throws -> SpreadDestination {
        guard let firstDimension = dimensions.randomElement(using: &generator) else {
            throw MCBEEditorError.unsupported("没有可用于 spread 的维度。")
        }
        var dimensionOrder = [firstDimension]
        dimensionOrder.append(contentsOf: dimensions.filter { $0 != firstDimension }.shuffled(using: &generator))

        for dimension in dimensionOrder {
            guard let chunks = groupedChunks[dimension], !chunks.isEmpty else { continue }
            for chunk in chunks.shuffled(using: &generator) {
                var columns = Array(0..<256)
                columns.shuffle(using: &generator)
                for columnIndex in columns {
                    let localX = columnIndex & 15
                    let localZ = columnIndex >> 4
                    let x = MapCoordinate.blockOrigin(ofChunk: chunk.x) + Int64(localX)
                    let z = MapCoordinate.blockOrigin(ofChunk: chunk.z) + Int64(localZ)
                    do {
                        if let y = try nonAirTeleportY(
                            x: x,
                            z: z,
                            dimension: dimension,
                            renderer: renderer
                        ) {
                            return SpreadDestination(dimension: dimension, x: x, y: y, z: z)
                        }
                    } catch {
                        // A damaged column must not prevent trying the remaining
                        // loaded chunks and coordinates.
                        continue
                    }
                }
            }
        }
        throw MCBEEditorError.unsupported("所有已加载区块都没有可用的非空气方块列，无法执行 spread。")
    }

    private func spreadOutputLine(
        identifier: String,
        uniqueID: Int64?,
        dimension: Int32,
        position: BedrockWorldObjectPosition
    ) -> String {
        let dimensionName: String
        switch dimension {
        case 0: dimensionName = "主世界"
        case 1: dimensionName = "下界"
        case 2: dimensionName = "末地"
        default: dimensionName = "维度 \(dimension)"
        }
        return "\(identifier) \(uniqueID.map(String.init) ?? "无UniqueID") \(dimensionName) \(WorldCommandParser.coordinateText(position.x)) \(WorldCommandParser.coordinateText(position.y)) \(WorldCommandParser.coordinateText(position.z))"
    }

    private func setDayLock(_ locked: Bool) throws -> String {
        var file = try session.document.readLevelDat()
        guard case .compound(var tags) = file.document.root else {
            throw MCBEEditorError.malformedData("level.dat 根标签不是 Compound")
        }
        let cycleEnabled = !locked
        setTopLevelTag(name: "dodaylightcycle", value: .byte(cycleEnabled ? 1 : 0), in: &tags)
        file.document.root = .compound(tags)
        try session.document.writeLevelDat(file)
        return "daylock 完成：锁定=\(locked ? 1 : 0)，dodaylightcycle=\(cycleEnabled ? 1 : 0)"
    }

    private func setWeather(_ command: CommandWeatherSettings) throws -> String {
        let settings: BedrockWeatherSettings
        switch command.condition {
        case .clear:
            settings = .clear(automaticChange: command.automaticChange)
        case .rain:
            guard let duration = command.duration, let intensity = command.intensity else {
                throw MCBEEditorError.malformedData("weather rain 缺少持续时间或强度")
            }
            settings = .rain(
                duration: duration,
                intensity: intensity,
                automaticChange: command.automaticChange
            )
        case .thunder:
            guard let duration = command.duration, let intensity = command.intensity else {
                throw MCBEEditorError.malformedData("weather thunder 缺少持续时间或强度")
            }
            settings = .thunder(
                duration: duration,
                intensity: intensity,
                automaticChange: command.automaticChange
            )
        }
        try WeatherStore(session: session).save(settings)
        let automatic = settings.automaticChange ? "允许自动变化" : "禁止自动变化"
        switch command.condition {
        case .clear:
            return "weather 完成：天气设为晴朗，\(automatic)。"
        case .rain, .thunder:
            return String(
                format: "weather 完成：天气设为%@，持续 %d 游戏刻，强度 %.3g，%@。",
                settings.conditionName,
                settings.rainTime,
                Double(settings.rainLevel),
                automatic
            )
        }
    }

    // MARK: experience

    private func executeExperience(_ operation: CommandExperienceOperation) throws -> WorldCommandExecutionResult {
        let target: CommandTarget
        switch operation {
        case .add(let value, _), .addLevel(let value, _), .level(let value, _),
             .percent(let value, _), .query(let value), .set(let value, _):
            target = value
        }
        let targets = try resolveTargets(target)
        guard !targets.players.isEmpty else {
            throw MCBEEditorError.unsupported("目标 \(target.displayText) 没有匹配到玩家；experience 不能用于普通实体")
        }

        let store = ExperienceStore(session: session)
        if case .query = operation {
            let lines = try targets.players.map { record -> WorldCommandOutputLine in
                let experience = try ExperienceStore.read(from: record.document)
                let uniqueID = playerUniqueID(record).map(String.init) ?? "无UniqueID"
                let text = String(
                    format: "minecraft:player %@ 经验总数=%lld 经验等级=%d 当前经验条进度=%.3f",
                    uniqueID,
                    experience.total,
                    experience.level,
                    Double(experience.progress)
                )
                return WorldCommandOutputLine(
                    text: text,
                    style: isLocalPlayer(record) ? .localPlayer : .onlinePlayer
                )
            }
            return WorldCommandExecutionResult(
                message: lines.map(\.text).joined(separator: "\n"),
                changedWorld: false,
                outputLines: lines
            )
        }

        var updates = [(record: PlayerNBTRecord, experience: BedrockPlayerExperience)]()
        updates.reserveCapacity(targets.players.count)
        for record in targets.players {
            var experience = try ExperienceStore.read(from: record.document)
            switch operation {
            case .add(_, let delta):
                let (sum, overflow) = experience.total.addingReportingOverflow(delta)
                guard !overflow else {
                    throw MCBEEditorError.malformedData("experience add 结果超出 Int64 范围")
                }
                let bounded = min(BedrockPlayerExperience.maximumTotal, max(0, sum))
                experience = try BedrockPlayerExperience.fromTotal(bounded)
            case .addLevel(_, let delta):
                let current = Int64(experience.level)
                let (sum, overflow) = current.addingReportingOverflow(delta)
                guard !overflow else {
                    throw MCBEEditorError.malformedData("experience addlevel 结果超出 Int64 范围")
                }
                let level = Int32(clamping: min(Int64(BedrockPlayerExperience.maximumLevel), max(0, sum)))
                experience = BedrockPlayerExperience(level: level, progress: experience.progress)
            case .level(_, let value):
                experience = BedrockPlayerExperience(level: value, progress: 0)
            case .percent(_, let progress):
                experience = BedrockPlayerExperience(level: experience.level, progress: progress)
            case .set(_, let total):
                experience = try BedrockPlayerExperience.fromTotal(total)
            case .query:
                break
            }
            updates.append((record, experience))
        }
        try store.saveBatch(updates)

        let action: String
        switch operation {
        case .add(_, let delta): action = "add \(delta)"
        case .addLevel(_, let delta): action = "addlevel \(delta)"
        case .level(_, let value): action = "level \(value)"
        case .percent(_, let progress): action = String(format: "percent %.3f", Double(progress))
        case .set(_, let total): action = "set \(total)"
        case .query: action = "query"
        }
        return WorldCommandExecutionResult(
            message: "experience \(action) 完成：修改 \(updates.count) 个玩家。",
            changedWorld: true
        )
    }

    // MARK: time

    private func executeTime(_ operation: CommandTimeOperation) throws -> (message: String, changed: Bool) {
        let current = try BedrockTimeStore.read(session: session).time

        switch operation {
        case .query(let query):
            switch query {
            case .gametime:
                return ("gametime=\(current)", false)
            case .day:
                return ("day=\(BedrockTimeStore.floorDivision(current, by: 24_000))", false)
            case .daytime:
                return (BedrockTimeStore.daytimeSummary(current), false)
            }

        case .add(let delta):
            let (updated, overflow) = current.addingReportingOverflow(delta)
            guard !overflow else {
                throw MCBEEditorError.malformedData("time add 结果超出 Int64 范围")
            }
            try BedrockTimeStore.saveTime(updated, session: session)
            return ("time add 完成：time=\(updated)", true)

        case .set(let value):
            try BedrockTimeStore.saveTime(value, session: session)
            return ("time set 完成：time=\(value)", true)

        case .ceil(let period):
            let value = try BedrockTimeStore.alignedTime(current, startTick: period.startTick, roundingUp: true)
            try BedrockTimeStore.saveTime(value, session: session)
            return ("time ceil \(period.rawValue) 完成：time=\(value)", true)

        case .floor(let period):
            let value = try BedrockTimeStore.alignedTime(current, startTick: period.startTick, roundingUp: false)
            try BedrockTimeStore.saveTime(value, session: session)
            return ("time floor \(period.rawValue) 完成：time=\(value)", true)
        }
    }

    // MARK: structure

    private func executeStructure(_ operation: CommandStructureOperation) throws -> (message: String, changed: Bool) {
        let store = StructureNBTStore(session: session)
        switch operation {
        case .query:
            let records = try store.records()
            let lines = records.map { record in
                "\(record.displayName.replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r")) · \(record.detailDescription)"
            }
            return (lines.isEmpty ? "没有已保存的结构。" : lines.joined(separator: "\n"), false)
        case .importFile, .exportFile:
            throw MCBEEditorError.unsupported("结构文件操作需要在命令窗口中执行。")
        case .save(let name, let dimension, let region):
            let document = try CommandBlockStore.makeStructureDocument(
                session: session,
                dimension: dimension,
                region: region
            )
            try store.save(document: document, named: name, overwrite: true)
            return (
                "structure save 完成：\(name)，维度 \(WorldCommandParser.dimensionName(for: dimension))，范围 \(region.minimum.x) \(region.minimum.y) \(region.minimum.z) 至 \(region.maximum.x) \(region.maximum.y) \(region.maximum.z)。",
                true
            )
        case .load(let name, let dimension, let destination):
            guard let record = try store.record(named: name), let document = record.document else {
                throw MCBEEditorError.unsupported("不存在结构：\(name)")
            }
            let result = try CommandBlockStore.loadStructure(
                session: session,
                document: document,
                targetDimension: dimension,
                destination: destination
            )
            return ("structure load 完成：\(name)。\n\(result.message)", result.changed)
        case .delete(let name):
            if let name = name {
                guard try store.delete(named: name) else {
                    throw MCBEEditorError.unsupported("不存在结构：\(name)")
                }
                return ("structure delete 完成：已删除 \(name)。", true)
            }
            let count = try store.deleteAll()
            return ("structure delete 完成：删除全部 \(count) 个已保存结构。", count > 0)
        }
    }

    // MARK: tickingarea

    private func executeTickingArea(_ operation: CommandTickingAreaOperation) throws -> (message: String, changed: Bool) {
        let store = TickingAreaStore(session: session)
        var records = try store.records()
        switch operation {
        case .add(let spec):
            let area = BedrockTickingArea(
                dimension: spec.dimension,
                isCircle: spec.isCircle,
                minimumX: spec.minimumX,
                minimumZ: spec.minimumZ,
                maximumX: spec.maximumX,
                maximumZ: spec.maximumZ,
                name: spec.name,
                preload: spec.preload
            ).normalized
            let removedCount = records.count
            records.removeAll { $0.area.name.caseInsensitiveCompare(area.name) == .orderedSame }
            let replaced = records.count != removedCount
            records.append(try store.makeRecord(area: area))
            try store.save(records)
            let action = replaced ? "覆盖" : "创建"
            return ("tickingarea add 完成：已\(action) \(tickingAreaLine(area, index: records.count))", true)
        case .delete(let name):
            if let name = name {
                let originalCount = records.count
                records.removeAll { $0.area.name.caseInsensitiveCompare(name) == .orderedSame }
                guard records.count != originalCount else {
                    throw MCBEEditorError.unsupported("不存在常加载区域：\(name)")
                }
                try store.save(records)
                return ("tickingarea delete 完成：删除名称为 \(name) 的 \(originalCount - records.count) 个区域。", true)
            }
            let count = records.count
            try store.save([])
            return ("tickingarea delete 完成：删除全部 \(count) 个常加载区域。", count > 0)
        case .list(let dimension):
            let filtered = records.filter { dimension == nil || $0.area.dimension == dimension }
            if filtered.isEmpty {
                let scope = dimension.map { WorldCommandParser.dimensionName(for: $0) } ?? "ALL"
                return ("tickingarea list：\(scope) 没有常加载区域。", false)
            }
            let lines = filtered.enumerated().map { tickingAreaLine($0.element.area, index: $0.offset + 1) }
            return (lines.joined(separator: "\n"), false)
        }
    }

    private func tickingAreaLine(_ area: BedrockTickingArea, index: Int) -> String {
        let name = area.name.isEmpty ? "未命名" : area.name
        if area.isCircle {
            let center = area.centerChunk
            return "[\(index)]\(name): \(center.x) \(center.z) radius: \(area.radius)"
        }
        let value = area.normalized
        return "[\(index)]\(name): \(value.minimumX) \(value.minimumZ) to \(value.maximumX) \(value.maximumZ)"
    }

    private func summon(
        identifier: String,
        dimension: Int32,
        position: CommandEntityCoordinate,
        additions: [NBTNamedTag],
        requestedUniqueID: Int64?
    ) throws -> String {
        let store = BedrockWorldObjectNBTStore(session: session)
        let uniqueID = try requestedUniqueID ?? store.suggestedUniqueID()
        let worldPosition = BedrockWorldObjectPosition(
            x: position.x,
            y: position.y,
            z: position.z
        )
        var root: NBTValue = .compound([
            NBTNamedTag(name: "identifier", value: .string(identifier))
        ] + BedrockEntityCommonNBT.tags(
            identifier: identifier,
            position: worldPosition,
            dimension: dimension,
            uniqueID: uniqueID
        ))
        root = try BedrockEntityCommonNBT.mergingTopLevel(additions, into: root)
        let result = try store.create(
            kind: .entity,
            identifier: identifier,
            position: worldPosition,
            dimension: dimension,
            uniqueID: uniqueID,
            template: nil,
            templateDocument: NBTDocument(rootName: "", root: root)
        )
        return "summon 完成：创建 \(identifier)，维度 \(WorldCommandParser.dimensionName(for: dimension))，坐标 \(WorldCommandParser.coordinateText(position.x)) \(WorldCommandParser.coordinateText(position.y)) \(WorldCommandParser.coordinateText(position.z))，UniqueID \(uniqueID)，存储方式 \(result.source.rawValue)。"
    }

    private func summonNBT(_ sourceTags: [NBTNamedTag]) throws -> String {
        let metadata = try WorldCommandParser.summonNBTMetadata(sourceTags)
        let store = BedrockWorldObjectNBTStore(session: session)
        let uniqueID = try metadata.uniqueID ?? store.suggestedUniqueID()
        var tags = sourceTags
        if metadata.uniqueID == nil {
            tags.append(NBTNamedTag(name: "UniqueID", value: .long(uniqueID)))
        }
        let result = try store.createEntity(
            from: NBTDocument(rootName: "", root: .compound(tags)), fallbackDimension: metadata.dimension
        )
        let position = metadata.position
        return "summon 完成：按完整 NBT 创建实体，维度 \(WorldCommandParser.dimensionName(for: metadata.dimension))，坐标 \(WorldCommandParser.coordinateText(position.x)) \(WorldCommandParser.coordinateText(position.y)) \(WorldCommandParser.coordinateText(position.z))，UniqueID \(uniqueID)，存储方式 \(result.source.rawValue)。"
    }


    // MARK: effect

    private func effect(
        operation: CommandEffectOperation,
        target: CommandTarget,
        selection: CommandEffectSelection
    ) throws -> (message: String, changed: Bool) {
        let targets = try resolveTargets(target)
        var playerPuts = [(key: Data, value: Data)]()
        var entityReplacements = [(object: BedrockWorldObject, document: NBTDocument)]()
        var changedPlayers = 0
        var changedEntities = 0
        var skippedPlayers = 0
        var skippedEntities = 0

        // Build every mutation before the first write. A malformed ActiveEffects
        // value in any target therefore aborts the whole command instead of
        // leaving a partially modified selector result.
        for record in targets.players {
            let mutation = try CommandEffectNBT.applying(
                operation: operation,
                selection: selection,
                to: record.document.root
            )
            guard mutation.changed else {
                skippedPlayers += 1
                continue
            }
            var document = record.document
            document.root = mutation.value
            playerPuts.append((
                key: record.key,
                value: try BedrockNBTCodec.encode(document, encoding: .littleEndian)
            ))
            changedPlayers += 1
        }

        for object in targets.entities {
            let mutation = try CommandEffectNBT.applying(
                operation: operation,
                selection: selection,
                to: object.document.root
            )
            guard mutation.changed else {
                skippedEntities += 1
                continue
            }
            var document = object.document
            document.root = mutation.value
            entityReplacements.append((object: object, document: document))
            changedEntities += 1
        }

        let entityPuts = try encodedUnmovedEntityReplacements(entityReplacements)
        let allPuts = playerPuts + entityPuts
        if !allPuts.isEmpty {
            try session.database().applyBatch(puts: allPuts, deletes: [], sync: true)
        }

        let effectText = selection.displayText
        switch operation {
        case .give(let duration, let amplifier):
            return (
                "effect give 完成：向 \(changedPlayers) 个玩家和 \(changedEntities) 个实体给予 \(effectText)，持续 \(duration) 游戏刻，等级 \(Int(amplifier) + 1)。",
                !allPuts.isEmpty
            )
        case .clear:
            return (
                "effect clear 完成：从 \(changedPlayers) 个玩家和 \(changedEntities) 个实体移除 \(effectText)；跳过 \(skippedPlayers) 个玩家和 \(skippedEntities) 个没有对应状态效果的实体。",
                !allPuts.isEmpty
            )
        }
    }

    private func encodedUnmovedEntityReplacements(
        _ replacements: [(object: BedrockWorldObject, document: NBTDocument)]
    ) throws -> [(key: Data, value: Data)] {
        guard !replacements.isEmpty else { return [] }
        let database = try session.database()
        var groups = [Data: [(object: BedrockWorldObject, document: NBTDocument)]]()
        for replacement in replacements {
            groups[replacement.object.storage.primaryKey, default: []].append(replacement)
        }

        var puts = [(key: Data, value: Data)]()
        puts.reserveCapacity(groups.count)
        for (key, group) in groups {
            guard let original = try database.get(key) else {
                throw MCBEEditorError.malformedData("实体源 NBT 记录已不存在，请重新扫描。")
            }
            var records = try ConsecutiveNBTCodec.decode(original)
            var occupiedIndexes = Set<Int>()
            for replacement in group {
                let object = replacement.object
                let index: Int
                let preferred = object.storage.recordIndex
                if records.indices.contains(preferred), records[preferred].rawData == object.rawData {
                    index = preferred
                } else if let uniqueID = object.uniqueID,
                          let located = records.firstIndex(where: {
                              $0.document.root.int64Value(namedAny: ["UniqueID", "UniqueId", "uniqueID", "uniqueId"]) == uniqueID
                          }) {
                    index = located
                } else if let located = records.firstIndex(where: { $0.rawData == object.rawData }) {
                    index = located
                } else {
                    throw MCBEEditorError.malformedData("实体记录已经变化，无法应用状态效果；请重新扫描。")
                }
                guard occupiedIndexes.insert(index).inserted else {
                    throw MCBEEditorError.malformedData("同一实体在目标选择器中重复出现。")
                }
                let originalID = object.document.root.int64Value(namedAny: ["UniqueID", "UniqueId", "uniqueID", "uniqueId"])
                let editedID = replacement.document.root.int64Value(namedAny: ["UniqueID", "UniqueId", "uniqueID", "uniqueId"])
                guard originalID == editedID else {
                    throw MCBEEditorError.malformedData("effect 命令不能修改实体 UniqueID。")
                }
                records[index].document = replacement.document
                records[index].rawData = try BedrockNBTCodec.encode(
                    replacement.document,
                    encoding: records[index].encoding
                )
            }
            puts.append((key: key, value: try ConsecutiveNBTCodec.encode(records)))
        }
        return puts
    }

    // MARK: Target selectors

    private func resolveTargets(_ target: CommandTarget) throws -> ResolvedCommandTargets {
        let playerStore = PlayerNBTStore(session: session)
        let allPlayers = try playerStore.records()
        let allEntities: [BedrockWorldObject]
        switch target {
        case .localPlayer, .allPlayers:
            allEntities = []
        case .identifier(let identifier) where normalizedIdentifier(identifier) == "minecraft:player":
            allEntities = []
        default:
            let scan = try BedrockWorldObjectScanner(database: session.database()).scanAll(
                dimensions: nil,
                includeEntities: true,
                includeBlockEntities: false,
                maximumObjects: Int.max
            )
            let scannedEntities = scan.objects.filter { $0.kind == .entity && !isPlayerEntity($0) }
            // Ranges select stored records, even when separate entities have
            // the same UniqueID. The scanner already resolves actor references.
            if case .region = target {
                allEntities = scannedEntities
            } else {
                allEntities = deduplicatedEntities(scannedEntities)
            }
        }

        let players: [PlayerNBTRecord]
        let entities: [BedrockWorldObject]
        switch target {
        case .localPlayer:
            players = allPlayers.filter(isLocalPlayer)
            entities = []
        case .allPlayers:
            players = allPlayers
            entities = []
        case .allEntities:
            players = allPlayers
            entities = allEntities
        case .region(let dimension, let bounds):
            players = allPlayers.filter { record in
                guard let position = playerStore.currentPosition(for: record), position.dimension == dimension else { return false }
                return bounds.contains(x: position.x, y: position.y, z: position.z)
            }
            entities = allEntities.filter { object in
                guard object.dimension == dimension, let position = object.position else { return false }
                return bounds.contains(x: position.x, y: position.y, z: position.z)
            }
        case .identifier(let identifier):
            if normalizedIdentifier(identifier) == "minecraft:player" {
                players = allPlayers
                entities = []
            } else {
                players = []
                let wanted = normalizedIdentifier(identifier)
                entities = allEntities.filter { selectableIdentifier($0) == wanted }
            }
        case .uniqueID(let uniqueID):
            players = allPlayers.filter { playerUniqueID($0) == uniqueID }
            entities = allEntities.filter { $0.uniqueID == uniqueID }
        }
        let resolved = ResolvedCommandTargets(players: players, entities: entities)
        guard !resolved.isEmpty else {
            throw MCBEEditorError.unsupported("目标 \(target.displayText) 没有匹配到玩家或实体")
        }
        return resolved
    }

    private func deduplicatedEntities(_ entities: [BedrockWorldObject]) -> [BedrockWorldObject] {
        var seen = Set<EntitySelectionIdentity>()
        return entities.filter { seen.insert(entitySelectionIdentity($0)).inserted }
    }

    private func stableEntityMutationOrder(_ entities: [BedrockWorldObject]) -> [BedrockWorldObject] {
        entities.sorted { lhs, rhs in
            let left = entityStoragePosition(lhs)
            let right = entityStoragePosition(rhs)
            if left.key != right.key { return left.key.lexicographicallyPrecedes(right.key) }
            return left.recordIndex > right.recordIndex
        }
    }

    private func entitySelectionIdentity(_ object: BedrockWorldObject) -> EntitySelectionIdentity {
        if let uniqueID = object.uniqueID { return .uniqueID(uniqueID) }
        switch object.storage {
        case .modernActor(let actorKey, _, let recordIndex, _):
            return .modernActor(actorKey, recordIndex)
        case .chunkRecord(let sourceKey, let recordIndex, _):
            return .chunkRecord(sourceKey, recordIndex)
        }
    }

    private func entityStoragePosition(_ object: BedrockWorldObject) -> (key: Data, recordIndex: Int) {
        switch object.storage {
        case .modernActor(let actorKey, _, let recordIndex, _): return (actorKey, recordIndex)
        case .chunkRecord(let sourceKey, let recordIndex, _): return (sourceKey, recordIndex)
        }
    }

    private func isPlayerEntity(_ object: BedrockWorldObject) -> Bool {
        selectableIdentifier(object) == "minecraft:player"
    }

    private func selectableIdentifier(_ object: BedrockWorldObject) -> String {
        let root = object.document.root
        if let direct = root.stringValue(namedAny: ["identifier", "Identifier"]), !direct.isEmpty {
            return normalizedIdentifier(direct)
        }
        if let first = root.value(namedAny: ["definitions", "Definitions"])?.listValues?.first,
           case .string(var definition) = first {
            while definition.first == "+" || definition.first == "-" { definition.removeFirst() }
            if !definition.isEmpty { return normalizedIdentifier(definition) }
        }
        return normalizedIdentifier(object.identifier)
    }

    private func normalizedIdentifier(_ value: String) -> String {
        let lowered = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return lowered.contains(":") ? lowered : "minecraft:\(lowered)"
    }

    private func isLocalPlayer(_ record: PlayerNBTRecord) -> Bool {
        record.keyText == "~local_player" || record.keyText == "LocalPlayer"
    }

    private func isOnlinePlayer(_ record: PlayerNBTRecord) -> Bool { !isLocalPlayer(record) }

    private func playerIdentity(_ record: PlayerNBTRecord) -> String {
        playerUniqueID(record).map { "UniqueID \($0)" } ?? record.keyText
    }

    private func playerUniqueID(_ record: PlayerNBTRecord) -> Int64? {
        if let value = numericTag(in: record.document.root, names: ["UniqueID", "UniqueId", "uniqueID", "uniqueId"]) {
            return value
        }
        for prefix in ["player_server_", "player_"] where record.keyText.hasPrefix(prefix) {
            if let value = Int64(record.keyText.dropFirst(prefix.count)) { return value }
        }
        return nil
    }

    // MARK: clear / clearspawnpoint

    private func clearItems(target: CommandTarget) throws -> String {
        let targets = try resolveTargets(target)
        let playerStore = PlayerNBTStore(session: session)
        let entityStore = BedrockWorldObjectNBTStore(session: session)
        var changedPlayers = 0
        var changedEntities = 0
        var removedItems = 0
        var containerCount = 0

        for record in targets.players {
            let mutation = clearItemContainers(in: record.document.root)
            guard mutation.containerCount > 0 else { continue }
            var document = record.document
            document.root = mutation.value
            try playerStore.save(record: record, document: document)
            changedPlayers += 1
            removedItems += mutation.itemCount
            containerCount += mutation.containerCount
        }
        for object in targets.entities {
            let mutation = clearItemContainers(in: object.document.root)
            guard mutation.containerCount > 0 else { continue }
            var document = object.document
            document.root = mutation.value
            _ = try entityStore.save(object: object, document: document)
            changedEntities += 1
            removedItems += mutation.itemCount
            containerCount += mutation.containerCount
        }
        guard changedPlayers + changedEntities > 0 else {
            throw MCBEEditorError.unsupported("目标 \(target.displayText) 没有可清除的物品容器")
        }
        return "clear 完成：修改 \(changedPlayers) 个玩家和 \(changedEntities) 个实体，清除 \(removedItems) 个物品条目，处理 \(containerCount) 个容器；村民交易数据保持不变。"
    }

    private func clearSpawnPoints(target: CommandTarget) throws -> String {
        let targets = try resolveTargets(target)
        guard !targets.players.isEmpty else {
            throw MCBEEditorError.unsupported("目标 \(target.displayText) 没有匹配到玩家；实体不具有玩家出生点")
        }
        var puts = [(key: Data, value: Data)]()
        var removed = 0
        for record in targets.players {
            let mutation = removeSpawnTags(in: record.document.root)
            guard mutation.removedCount > 0 else { continue }
            var document = record.document
            document.root = mutation.value
            puts.append((record.key, try BedrockNBTCodec.encode(document, encoding: .littleEndian)))
            removed += mutation.removedCount
        }
        guard !puts.isEmpty else {
            throw MCBEEditorError.unsupported("目标玩家当前没有可清除的出生点标签")
        }
        try session.database().applyBatch(puts: puts, deletes: [], sync: true)
        return "clearspawnpoint 完成：清除 \(puts.count) 个玩家的出生点，移除 \(removed) 个相关标签。"
    }

    // MARK: give

    private func give(target: CommandTarget, slot: CommandGiveSlot, itemIdentifier: String, count: Int64, itemTags: [NBTNamedTag]) throws -> (message: String, changed: Bool) {
        let targets = try resolveTargets(target)
        let playerStore = PlayerNBTStore(session: session)
        let entityStore = BedrockWorldObjectNBTStore(session: session)
        var changedPlayers = 0
        var changedEntities = 0
        var chestWrites = 0
        var mainhandWrites = 0
        var chestOverflowWrites = 0
        var skippedEntities = 0

        for record in targets.players {
            let requestedSlot: Int8?
            switch slot {
            case .automatic: requestedSlot = nil
            case .indexed(let value): requestedSlot = value
            }
            let mutation = placingPlayerItem(
                in: record.document.root,
                requestedSlot: requestedSlot,
                identifier: itemIdentifier,
                count: count,
                itemTags: itemTags
            )
            guard mutation.changed else { continue }
            var document = record.document
            document.root = mutation.value
            try playerStore.save(record: record, document: document)
            changedPlayers += 1
        }

        for object in targets.entities {
            guard hasWritableMainhandTag(in: object.document.root) else {
                skippedEntities += 1
                continue
            }
            let mutation: (value: NBTValue, changed: Bool, chestWritten: Bool, mainhandWritten: Bool, exceededChestSlots: Bool)
            switch slot {
            case .automatic:
                let mainhand = replacingMainhandItem(
                    in: object.document.root,
                    identifier: itemIdentifier,
                    count: count,
                    itemTags: itemTags
                )
                mutation = (mainhand.value, mainhand.changed, false, mainhand.changed, false)
            case .indexed(let requestedSlot):
                mutation = placingEntityItem(
                    in: object.document.root,
                    requestedSlot: requestedSlot,
                    identifier: itemIdentifier,
                    count: count,
                    itemTags: itemTags
                )
            }
            guard mutation.changed else {
                skippedEntities += 1
                continue
            }
            var document = object.document
            document.root = mutation.value
            _ = try entityStore.save(object: object, document: document)
            changedEntities += 1
            if mutation.chestWritten { chestWrites += 1 }
            if mutation.mainhandWritten { mainhandWrites += 1 }
            if mutation.exceededChestSlots { chestOverflowWrites += 1 }
        }

        if changedPlayers + changedEntities == 0 && skippedEntities == 0 {
            throw MCBEEditorError.unsupported("目标没有可写入的玩家 Inventory；非玩家实体必须已有 Mainhand 标签")
        }
        return ("give 完成：Slot=\(slot.displayText)，修改 \(changedPlayers) 个玩家和 \(changedEntities) 个实体；ChestItems 写入 \(chestWrites) 次，Mainhand 写入 \(mainhandWrites) 次，其中 \(chestOverflowWrites) 个实体因 Slot 超出 ChestItems 槽位数而同时写入最后槽位与已有 Mainhand；物品 \(itemIdentifier) × \(count)，跳过 \(skippedEntities) 个没有可写入 Mainhand 的实体。", changedPlayers + changedEntities > 0)
    }

    private func itemStack(
        identifier: String,
        count: Int64,
        slot: Int8? = nil,
        wasPickedUp: Int8 = 0,
        itemTags: [NBTNamedTag] = []
    ) -> NBTValue {
        var tags = [
            NBTNamedTag(name: "Name", value: .string(identifier)),
            NBTNamedTag(name: "Count", value: unboundedCountValue(count)),
            NBTNamedTag(name: "Damage", value: .short(0)),
            NBTNamedTag(name: "WasPickedUp", value: .byte(wasPickedUp))
        ]
        if let slot = slot { tags.append(NBTNamedTag(name: "Slot", value: .byte(slot))) }
        for addition in itemTags {
            if let index = tags.firstIndex(where: {
                $0.name.caseInsensitiveCompare(addition.name) == .orderedSame
            }) {
                tags[index] = addition
            } else {
                tags.append(addition)
            }
        }
        // The dedicated command parameters remain authoritative even when the
        // optional item-NBT argument contains tags with the same names.
        replaceItemTag(named: "Name", with: .string(identifier), in: &tags)
        replaceItemTag(named: "Count", with: unboundedCountValue(count), in: &tags)
        replaceItemTag(named: "WasPickedUp", with: .byte(wasPickedUp), in: &tags)
        if let slot = slot { replaceItemTag(named: "Slot", with: .byte(slot), in: &tags) }
        return .compound(tags)
    }

    private func replaceItemTag(named name: String, with value: NBTValue, in tags: inout [NBTNamedTag]) {
        if let index = tags.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            tags[index] = NBTNamedTag(name: name, value: value)
        } else {
            tags.append(NBTNamedTag(name: name, value: value))
        }
    }

    private func unboundedCountValue(_ count: Int64) -> NBTValue {
        if let value = Int8(exactly: count) { return .byte(value) }
        if let value = Int16(exactly: count) { return .short(value) }
        if let value = Int32(exactly: count) { return .int(value) }
        return .long(count)
    }

    private func placingPlayerItem(
        in value: NBTValue,
        requestedSlot: Int8?,
        identifier: String,
        count: Int64,
        itemTags: [NBTNamedTag]
    ) -> (value: NBTValue, changed: Bool) {
        guard case .compound(var tags) = value else { return (value, false) }
        let inventoryNames: Set<String> = ["inventory", "playerinventory"]
        for index in tags.indices where inventoryNames.contains(normalized(tags[index].name)) {
            if case .list(let type, var values) = tags[index].value, type == .compound || values.isEmpty {
                var targetSlot = requestedSlot ?? 35
                if requestedSlot == nil {
                    // Sparse Inventory lists omit empty slots; list position is not Slot.
                    let occupied = Set(values.enumerated().compactMap { (index, item) -> Int64? in
                        isEmptyInventorySlot(item) ? nil : (itemSlot(item) ?? Int64(index))
                    })
                    targetSlot = Int8((0..<36).first { !occupied.contains(Int64($0)) } ?? 35)
                }
                if let existing = values.firstIndex(where: { itemSlot($0) == Int64(targetSlot) }) {
                    values[existing] = itemStack(identifier: identifier, count: count, slot: targetSlot, itemTags: itemTags)
                } else if Int(targetSlot) < values.count, itemSlot(values[Int(targetSlot)]) == nil {
                    values[Int(targetSlot)] = itemStack(identifier: identifier, count: count, slot: targetSlot, itemTags: itemTags)
                } else {
                    values.append(itemStack(identifier: identifier, count: count, slot: targetSlot, itemTags: itemTags))
                }
                tags[index].value = .list(.compound, values)
                return (.compound(tags), true)
            }
        }
        for index in tags.indices {
            if tradeContainerNames.contains(normalized(tags[index].name)) { continue }
            let nested = placingPlayerItem(
                in: tags[index].value,
                requestedSlot: requestedSlot,
                identifier: identifier,
                count: count,
                itemTags: itemTags
            )
            if nested.changed {
                tags[index].value = nested.value
                return (.compound(tags), true)
            }
        }
        return (value, false)
    }

    private func itemSlot(_ value: NBTValue) -> Int64? {
        numericTag(in: value, names: ["Slot", "slot"])
    }

    private func isEmptyInventorySlot(_ value: NBTValue) -> Bool {
        guard case .compound(let tags) = value else { return false }
        return tags.contains { tag in
            guard normalized(tag.name) == "name", case .string(let name) = tag.value else { return false }
            return name.isEmpty
        }
    }

    private func placingEntityItem(
        in value: NBTValue,
        requestedSlot: Int8,
        identifier: String,
        count: Int64,
        itemTags: [NBTNamedTag]
    ) -> (value: NBTValue, changed: Bool, chestWritten: Bool, mainhandWritten: Bool, exceededChestSlots: Bool) {
        let chest = placingChestItem(
            in: value,
            requestedSlot: requestedSlot,
            identifier: identifier,
            count: count,
            itemTags: itemTags
        )
        if chest.found {
            guard chest.exceededSlots else {
                return (chest.value, true, true, false, false)
            }
            let mainhand = replacingMainhandItem(
                in: chest.value,
                identifier: identifier,
                count: count,
                itemTags: itemTags
            )
            guard mainhand.changed else {
                return (value, false, false, false, false)
            }
            return (mainhand.value, true, true, true, true)
        }
        let mainhand = replacingMainhandItem(
            in: value,
            identifier: identifier,
            count: count,
            itemTags: itemTags
        )
        return (mainhand.value, mainhand.changed, false, mainhand.changed, false)
    }

    private func placingChestItem(
        in value: NBTValue,
        requestedSlot: Int8,
        identifier: String,
        count: Int64,
        itemTags: [NBTNamedTag]
    ) -> (value: NBTValue, found: Bool, exceededSlots: Bool) {
        guard case .compound(var tags) = value else { return (value, false, false) }
        for index in tags.indices where normalized(tags[index].name) == "chestitems" {
            guard case .list(let type, var values) = tags[index].value,
                  type == .compound || values.isEmpty else { continue }
            let requestedIndex = Int(requestedSlot)
            if requestedIndex < values.count {
                let exact = values.firstIndex(where: { itemSlot($0) == Int64(requestedSlot) }) ?? requestedIndex
                values[exact] = itemStack(
                    identifier: identifier,
                    count: count,
                    slot: requestedSlot,
                    wasPickedUp: 1,
                    itemTags: itemTags
                )
                tags[index].value = .list(.compound, values)
                return (.compound(tags), true, false)
            }
            if values.isEmpty {
                values.append(itemStack(identifier: identifier, count: count, slot: 0, wasPickedUp: 1, itemTags: itemTags))
            } else {
                let lastIndex = values.count - 1
                let existingLastSlot = itemSlot(values[lastIndex]).flatMap(Int8.init(exactly:))
                let lastSlot = existingLastSlot ?? Int8(clamping: lastIndex)
                values[lastIndex] = itemStack(
                    identifier: identifier,
                    count: count,
                    slot: lastSlot,
                    wasPickedUp: 1,
                    itemTags: itemTags
                )
            }
            tags[index].value = .list(.compound, values)
            return (.compound(tags), true, true)
        }
        for index in tags.indices {
            if tradeContainerNames.contains(normalized(tags[index].name)) { continue }
            let nested = placingChestItem(
                in: tags[index].value,
                requestedSlot: requestedSlot,
                identifier: identifier,
                count: count,
                itemTags: itemTags
            )
            if nested.found {
                tags[index].value = nested.value
                return (.compound(tags), true, nested.exceededSlots)
            }
        }
        return (value, false, false)
    }

    private func hasWritableMainhandTag(in value: NBTValue) -> Bool {
        guard case .compound(let tags) = value else { return false }
        let names: Set<String> = ["mainhand", "mainhanditem", "mainhandinventory"]
        for tag in tags where names.contains(normalized(tag.name)) {
            switch tag.value {
            case .compound, .list:
                return true
            default:
                continue
            }
        }
        for tag in tags {
            if tradeContainerNames.contains(normalized(tag.name)) { continue }
            if hasWritableMainhandTag(in: tag.value) { return true }
        }
        return false
    }

    private func replacingMainhandItem(
        in value: NBTValue,
        identifier: String,
        count: Int64,
        itemTags: [NBTNamedTag]
    ) -> (value: NBTValue, changed: Bool) {
        guard case .compound(var tags) = value else { return (value, false) }
        let names: Set<String> = ["mainhand", "mainhanditem", "mainhandinventory"]
        for index in tags.indices where names.contains(normalized(tags[index].name)) {
            let stack = itemStack(identifier: identifier, count: count, wasPickedUp: 1, itemTags: itemTags)
            switch tags[index].value {
            case .compound:
                tags[index].value = stack
                return (.compound(tags), true)
            case .list(_, var values):
                if values.isEmpty { values.append(stack) }
                else { values[0] = stack }
                tags[index].value = .list(.compound, values)
                return (.compound(tags), true)
            default:
                continue
            }
        }
        for index in tags.indices {
            if tradeContainerNames.contains(normalized(tags[index].name)) { continue }
            let nested = replacingMainhandItem(in: tags[index].value, identifier: identifier, count: count, itemTags: itemTags)
            if nested.changed {
                tags[index].value = nested.value
                return (.compound(tags), true)
            }
        }
        return (value, false)
    }

    // MARK: kill / kick

    private func kill(target: CommandTarget, killCreativePlayers: Bool) throws -> String {
        let targets = try resolveTargets(target)
        let playerStore = PlayerNBTStore(session: session)
        let entityStore = BedrockWorldObjectNBTStore(session: session)
        var killedPlayers = 0
        var skippedCreative = 0
        var deletedEntities = 0
        var playersWithoutHealth = 0

        for record in targets.players {
            if isCreativePlayer(record.document.root), !killCreativePlayers {
                skippedCreative += 1
                continue
            }
            let mutation = settingHealthCurrentToZero(in: record.document.root)
            guard mutation.changed else {
                playersWithoutHealth += 1
                continue
            }
            var document = record.document
            document.root = mutation.value
            try playerStore.save(record: record, document: document)
            killedPlayers += 1
        }
        if !targets.entities.isEmpty {
            deletedEntities = try entityStore.delete(objects: targets.entities)
        }
        guard killedPlayers + deletedEntities > 0 else {
            throw MCBEEditorError.unsupported("没有可杀死的目标；跳过 \(skippedCreative) 个创造模式玩家，\(playersWithoutHealth) 个玩家缺少 Health Current")
        }
        return "kill 完成：删除 \(deletedEntities) 个非玩家实体，将 \(killedPlayers) 个玩家的生命值 Current 设为 0.0；跳过 \(skippedCreative) 个创造模式玩家和 \(playersWithoutHealth) 个缺少生命值标签的玩家。"
    }

    private func kick(target: CommandTarget) throws -> String {
        let store = PlayerNBTStore(session: session)
        let records = try store.records()
        let selected: [PlayerNBTRecord]
        switch target {
        case .allPlayers:
            selected = records.filter(isOnlinePlayer)
        case .uniqueID(let uniqueID):
            selected = records.filter { isOnlinePlayer($0) && playerUniqueID($0) == uniqueID }
        default:
            throw MCBEEditorError.malformedData("kick 目标只能是在线玩家 UniqueID 或 @a")
        }
        guard !selected.isEmpty else { throw MCBEEditorError.unsupported("没有匹配到在线玩家数据") }
        let deletedKeys = try store.deleteOnlinePlayerData(records: selected)
        return "kick 完成：删除 \(selected.count) 个在线玩家的全部匹配数据，共移除 \(deletedKeys) 条 LevelDB 记录。"
    }

    private func isCreativePlayer(_ value: NBTValue) -> Bool {
        numericTag(in: value, names: ["PlayerGameMode", "playerGameMode", "GameMode", "gameMode"]) == 1
    }

    private func settingHealthCurrentToZero(in value: NBTValue) -> (value: NBTValue, changed: Bool) {
        switch value {
        case .compound(var tags):
            let attributeName = tags.first(where: {
                ["name", "id", "identifier"].contains(normalized($0.name))
            }).flatMap { tag -> String? in
                guard case .string(let text) = tag.value else { return nil }
                return normalizedIdentifier(text)
            }
            if attributeName == "minecraft:health" || attributeName == "minecraft:attributehealth" {
                if let index = tags.firstIndex(where: { normalized($0.name) == "current" }) {
                    tags[index].value = .float(0.0)
                } else {
                    tags.append(NBTNamedTag(name: "Current", value: .float(0.0)))
                }
                return (.compound(tags), true)
            }
            for index in tags.indices where ["health", "currenthealth"].contains(normalized(tags[index].name)) {
                switch tags[index].value {
                case .byte, .short, .int, .long, .float, .double:
                    tags[index].value = .float(0.0)
                    return (.compound(tags), true)
                default:
                    break
                }
            }
            for index in tags.indices {
                let nested = settingHealthCurrentToZero(in: tags[index].value)
                if nested.changed {
                    tags[index].value = nested.value
                    return (.compound(tags), true)
                }
            }
            return (value, false)
        case .list(let type, var values):
            for index in values.indices {
                let nested = settingHealthCurrentToZero(in: values[index])
                if nested.changed {
                    values[index] = nested.value
                    return (.list(type, values), true)
                }
            }
            return (value, false)
        default:
            return (value, false)
        }
    }

    // MARK: shared NBT mutations

    private var tradeContainerNames: Set<String> {
        ["offers", "recipes", "tradetable", "tradeoffers", "trades", "economytradeablecomponent"]
    }

    private func numericTag(in value: NBTValue, names: Set<String>) -> Int64? {
        guard case .compound(let tags) = value else { return nil }
        let normalizedNames = Set(names.map(normalized))
        for tag in tags where normalizedNames.contains(normalized(tag.name)) {
            if let number = numericValue(tag.value) { return number }
        }
        return nil
    }

    private func numericValue(_ value: NBTValue) -> Int64? {
        value.integerValue()
    }

    private func clearItemContainers(in value: NBTValue) -> (value: NBTValue, itemCount: Int, containerCount: Int) {
        let names: Set<String> = [
            "inventory", "items", "chestitems", "hotbar",
            "armor", "armoritems", "armorinventory", "equipment",
            "hand", "handitems", "mainhand", "mainhanditem", "mainhandinventory",
            "offhand", "offhanditem", "offhandinventory",
            "playerinventory", "enderchestinventory", "cursorselecteditem", "selecteditem"
        ]
        switch value {
        case .compound(var tags):
            var itemCount = 0
            var containerCount = 0
            for index in tags.indices {
                let tagName = normalized(tags[index].name)
                if tradeContainerNames.contains(tagName) { continue }
                if names.contains(tagName) {
                    switch tags[index].value {
                    case .list(let type, let values):
                        itemCount += values.filter { !isEmptyItem($0) }.count
                        tags[index].value = .list(type == .end ? .compound : type, [])
                        containerCount += 1
                    case .compound(let values):
                        if !values.isEmpty { itemCount += 1 }
                        tags[index].value = .compound([])
                        containerCount += 1
                    default:
                        break
                    }
                } else {
                    let nested = clearItemContainers(in: tags[index].value)
                    tags[index].value = nested.value
                    itemCount += nested.itemCount
                    containerCount += nested.containerCount
                }
            }
            return (.compound(tags), itemCount, containerCount)
        case .list(let type, var values):
            var itemCount = 0
            var containerCount = 0
            for index in values.indices {
                let nested = clearItemContainers(in: values[index])
                values[index] = nested.value
                itemCount += nested.itemCount
                containerCount += nested.containerCount
            }
            return (.list(type, values), itemCount, containerCount)
        default:
            return (value, 0, 0)
        }
    }

    private func isEmptyItem(_ value: NBTValue) -> Bool {
        guard case .compound(let tags) = value else { return false }
        if tags.isEmpty { return true }
        let names = tags.compactMap { tag -> String? in
            guard normalized(tag.name) == "name", case .string(let name) = tag.value else { return nil }
            return name.lowercased()
        }
        return names.contains(where: { $0.isEmpty || BedrockBlockIdentifier.isAir($0) })
    }

    private func removeSpawnTags(in value: NBTValue) -> (value: NBTValue, removedCount: Int) {
        // Player spawn fields belong to the root; item/custom compounds can use
        // the same names and must remain untouched, matching the Windows store.
        let fields: Set<String> = ["spawnx", "spawny", "spawnz", "spawndimension", "spawnforced"]
        guard case .compound(let original) = value else { return (value, 0) }
        let kept = original.filter { !fields.contains($0.name.lowercased()) }
        return (.compound(kept), original.count - kept.count)
    }

    private func normalized(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

private enum CommandNBTOutputFormatter {
    static func blockState(_ state: BedrockBlockState) -> String {
        if case .compound(let tags)? = state.nbt {
            return namedTags(tags)
        }
        let name = state.name
        let legacyID = state.legacyID ?? 0
        let legacyData = state.legacyData ?? 0
        return namedTags([
            NBTNamedTag(name: "name", value: .string(name)),
            NBTNamedTag(name: "legacy_id", value: .short(Int16(bitPattern: legacyID))),
            NBTNamedTag(name: "legacy_data", value: .byte(Int8(bitPattern: legacyData)))
        ])
    }

    static func root(_ value: NBTValue) -> String {
        if case .compound(let tags) = value { return namedTags(tags) }
        return valueText(value)
    }

    private static func namedTags(_ tags: [NBTNamedTag]) -> String {
        tags.map(namedTag).joined(separator: ",")
    }

    private static func namedTag(_ tag: NBTNamedTag) -> String {
        let name = escape(tag.name)
        switch tag.value {
        case .compound(let tags):
            return "'Compound'\"\(name)\"=\"{\(namedTags(tags))}\""
        case .list(let elementType, let values):
            return "\(listDescriptor(elementType, values: values))\"\(name)\"=\"\(listPayload(values, elementType: elementType, terminator: "\""))\""
        case .string(let value):
            return "'String'\"\(name)\"=\"\(escape(NBTRawStringCodec.displayText(for: value)))\""
        default:
            return "'\(tag.value.type.displayName)'\"\(name)\"=\"\(valueText(tag.value))\""
        }
    }

    private static func valueText(_ value: NBTValue) -> String {
        switch value {
        case .byte(let value): return String(value)
        case .short(let value): return String(value)
        case .int(let value): return String(value)
        case .long(let value): return String(value)
        case .float(let value): return String(value)
        case .double(let value): return String(value)
        case .byteArray(let data):
            return "[" + data.map { String(Int8(bitPattern: $0)) }.joined(separator: ",") + "]"
        case .string(let value): return escape(NBTRawStringCodec.displayText(for: value))
        case .list(let elementType, let values): return listPayload(values, elementType: elementType, terminator: "]")
        case .compound(let tags): return "{" + namedTags(tags) + "}"
        case .intArray(let values): return "[" + values.map(String.init).joined(separator: ",") + "]"
        case .longArray(let values): return "[" + values.map(String.init).joined(separator: ",") + "]"
        }
    }

    private static func listDescriptor(_ type: NBTTagType, values: [NBTValue]) -> String {
        "'List'" + (commonElementDescriptor(type, values: values) ?? "'List'")
    }

    /// A List<List> may contain differently typed child lists. A shared
    /// descriptor is truthful only when every child's recursive shape agrees.
    private static func commonElementDescriptor(_ type: NBTTagType, values: [NBTValue]) -> String? {
        guard type == .list else { return "'\(type == .end ? "" : type.displayName)'" }
        var common: String?
        for value in values {
            guard case .list(let childType, let children) = value,
                  let descriptor = commonElementDescriptor(childType, values: children) else { return nil }
            if let previous = common, previous != descriptor { return nil }
            common = descriptor
        }
        return "'List'" + (common ?? "'Byte'")
    }

    private static func listPayload(_ values: [NBTValue], elementType: NBTTagType, terminator: Character) -> String {
        guard !values.isEmpty else { return "" }
        let typedChildren = elementType == .list && commonElementDescriptor(elementType, values: values) == nil
        return values.map { value in
            switch value {
            case .list(let childType, let children):
                let payload = listPayload(children, elementType: childType, terminator: "]")
                if typedChildren {
                    return "[" + listDescriptor(childType, values: children) + "=[" + payload + "]]"
                }
                return "[" + payload + "]"
            case .compound(let tags): return "{" + namedTags(tags) + "}"
            case .string(let text):
                let escaped = escape(NBTRawStringCodec.displayText(for: text)).replacingOccurrences(of: ",", with: "\\,")
                return terminator == "]" ? escaped.replacingOccurrences(of: "]", with: "\\]") : escaped
            default: return valueText(value)
            }
        }.joined(separator: ",")
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }
}

private final class CommandBlockStore {
    private struct SubKey: Hashable {
        let chunk: ChunkPosition
        let y: Int8
    }

    private struct BlockEntityCoordinate: Hashable {
        let x: Int64
        let y: Int32
        let z: Int64
    }

    private enum CachedSubChunk {
        case missing
        case value(MutableCommandSubChunk)
    }

    struct StorageQueryResult {
        let states: [BedrockBlockState]
        let isNotGenerated: Bool
    }

    private let session: WorldSession
    private let dimension: Int32
    private let database: MojangLevelDB
    private var availableChunks: Set<ChunkPosition>
    private var cache = [SubKey: CachedSubChunk]()
    private var changedKeys = Set<SubKey>()
    private var globalPaletteVersion: Int32?
    private var chunkSubChunkVersion = [ChunkPosition: UInt8]()
    private var emptyChunkProfiles = [Bool: BedrockEmptyChunkProfile]()
    private var pendingMetadataPuts = [Data: Data]()

    init(session: WorldSession, dimension: Int32) throws {
        self.session = session
        self.dimension = dimension
        self.database = try session.database()
        let summaries = try BedrockChunkStore(session: session).listChunks()
        self.availableChunks = Set(summaries.filter { summary in
            summary.position.dimension == dimension
                && (summary.hasTerrain || summary.biomeRecordType != nil
                    || summary.hasBlockEntities || summary.hasLegacyEntities
                    || summary.recordCount > (summary.hasActorDigest ? 1 : 0))
        }.map(\.position))
        self.globalPaletteVersion = nil
    }

    @discardableResult
    private func ensureGenerated(_ chunks: Set<ChunkPosition>) throws -> Int {
        let missing = chunks.subtracting(availableChunks)
        guard !missing.isEmpty else { return 0 }
        var puts = [(key: Data, value: Data)]()
        for chunk in missing.sorted(by: { lhs, rhs in
            if lhs.dimension != rhs.dimension { return lhs.dimension < rhs.dimension }
            if lhs.z != rhs.z { return lhs.z < rhs.z }
            return lhs.x < rhs.x
        }) {
            let profile = try emptyChunkProfile(preferLegacy: false)
            let version = profile.subChunkVersion
            puts.append(contentsOf: BedrockEmptyChunk.metadataRecords(at: chunk, profile: profile).map { ($0.key, $0.value) })
            chunkSubChunkVersion[chunk] = version
        }
        for put in puts { pendingMetadataPuts[put.key] = put.value }
        availableChunks.formUnion(missing)
        return missing.count
    }

    private func emptyChunkProfile(preferLegacy: Bool) throws -> BedrockEmptyChunkProfile {
        if let cached = emptyChunkProfiles[preferLegacy] { return cached }
        let profile = try BedrockEmptyChunk.profile(
            database: database,
            dimension: dimension,
            preferLegacy: preferLegacy,
            preferredPaletteVersion: try? BedrockEmptyChunk.persistedBlockPaletteVersion(database: database)
        )
        emptyChunkProfiles[preferLegacy] = profile
        if globalPaletteVersion == nil { globalPaletteVersion = profile.blockPaletteVersion }
        return profile
    }

    // MARK: direct block/storage commands

    func getBlock(at coordinate: CommandBlockCoordinate) throws -> (storages: [BedrockBlockState]?, blockEntity: NBTDocument?) {
        try validateHorizontal(coordinate.x, name: "X")
        try validateHorizontal(coordinate.z, name: "Z")
        let key = try subKey(for: coordinate)
        let entityKey = BlockEntityCoordinate(x: coordinate.x, y: coordinate.y, z: coordinate.z)
        let blockEntityKey = BedrockDBKey(position: key.chunk, recordType: .blockEntity, subChunkIndex: nil).encoded()
        let entityRecords = try database.get(blockEntityKey).map { try ConsecutiveNBTCodec.decode($0) } ?? []
        // Match Windows: report the first stored record at this coordinate.
        let blockEntity = entityRecords.first { blockEntityCoordinate($0.document.root) == entityKey }?.document
        guard availableChunks.contains(key.chunk) else {
            return (nil, blockEntity)
        }
        let index = localIndex(for: coordinate)
        let states: [BedrockBlockState]
        switch try load(key) {
        case .missing:
            states = [try isLegacyTarget(key)
                ? BedrockBlockState(nbt: nil, legacyID: 0, legacyData: 0)
                : .editableAir(version: try paletteVersion(for: key))]
        case .value(let subChunk):
            guard subChunk.supportsStructuredStorageCommands else {
                throw MCBEEditorError.unsupported("SubChunk v\(subChunk.version) 为未知/不可结构化版本，getblock 无法解析其中方块")
            }
            states = subChunk.allStates(linearIndex: index)
        }
        return (states, blockEntity)
    }

    func queryStorages(at coordinate: CommandBlockCoordinate) throws -> StorageQueryResult {
        let key = try subKey(for: coordinate)
        guard availableChunks.contains(key.chunk) else {
            return StorageQueryResult(states: [], isNotGenerated: true)
        }
        guard case .value(let subChunk) = try load(key) else {
            return StorageQueryResult(states: [], isNotGenerated: true)
        }
        try requireV8OrNewerStructured(subChunk)
        return StorageQueryResult(states: subChunk.allStates(linearIndex: localIndex(for: coordinate)), isNotGenerated: false)
    }

    func setStorage(at coordinate: CommandBlockCoordinate, layer: Int, block: CommandBlockStateSpec) throws -> (message: String, changed: Bool) {
        guard (0..<Int(UInt8.max)).contains(layer) else {
            throw MCBEEditorError.malformedData("storage set 层数必须为 0…254")
        }
        let key = try subKey(for: coordinate)
        _ = try ensureGenerated([key.chunk])
        switch try load(key) {
        case .value(let subChunk):
            try requireV8OrNewerStructured(subChunk)
        case .missing:
            let preferred = try preferredSubChunkVersion(for: key)
            guard preferred == 8 || preferred == 9 else {
                throw MCBEEditorError.unsupported("storage set 只支持 v8 或更新的已知结构化 SubChunk；当前新建格式为 v\(preferred)")
            }
        }
        let state = block.modernState(version: try paletteVersion(for: key))
        let changed = try setState(state, layer: layer, at: coordinate, createWhenAir: true, trimTrailingAir: false)
        let written = try commit()
        return ("storage set 完成：\(WorldCommandParser.dimensionName(for: dimension)) \(coordinate.x) \(coordinate.y) \(coordinate.z)，storage\(layer)=\(block.name)；变化=\(changed ? 1 : 0)，写入 \(written) 个 SubChunk。", changed || written > 0)
    }

    func deleteStorage(at coordinate: CommandBlockCoordinate, layer: Int) throws -> (message: String, changed: Bool) {
        let key = try subKey(for: coordinate)
        guard case .value(var subChunk) = try load(key) else {
            return ("Block not generated", false)
        }
        try requireV8OrNewerStructured(subChunk)
        guard subChunk.storages.indices.contains(layer) else {
            throw MCBEEditorError.unsupported("storage\(layer) 不存在；当前共有 \(subChunk.storages.count) 层")
        }
        let before = subChunk.storages.count
        try subChunk.deleteStorage(at: layer)
        cache[key] = .value(subChunk)
        changedKeys.insert(key)
        let written = try commit()
        return ("storage delete 完成：删除 storage\(layer)，storage 数量 \(before)→\(subChunk.storages.count)，写入 \(written) 个 SubChunk。", written > 0)
    }

    func clearStorages(at coordinate: CommandBlockCoordinate, keepThroughLayer: UInt8) throws -> (message: String, changed: Bool) {
        let key = try subKey(for: coordinate)
        guard case .value(var subChunk) = try load(key) else {
            return ("Block not generated", false)
        }
        try requireV8OrNewerStructured(subChunk)
        let before = subChunk.storages.count
        let changed = subChunk.clearStorages(keepingThrough: Int(keepThroughLayer))
        if changed {
            cache[key] = .value(subChunk)
            changedKeys.insert(key)
        }
        let written = changed ? try commit() : 0
        return ("storage clear 完成：保留 storage0…storage\(keepThroughLayer)，storage 数量 \(before)→\(subChunk.storages.count)，写入 \(written) 个 SubChunk。", changed)
    }

    private func requireV8OrNewerStructured(_ subChunk: MutableCommandSubChunk) throws {
        guard subChunk.version >= 8, subChunk.supportsStructuredStorageCommands else {
            throw MCBEEditorError.unsupported("storage 命令只支持 v8 或更新的已知结构化 SubChunk；当前为 v\(subChunk.version)")
        }
    }

    // MARK: structure save / load

    static func makeStructureDocument(
        session: WorldSession,
        dimension: Int32,
        region: CommandBlockBox
    ) throws -> NBTDocument {
        let store = try CommandBlockStore(session: session, dimension: dimension)
        try store.validateVolume(region)
        guard let volumeValue = region.volume, volumeValue <= 16_777_216 else {
            throw MCBEEditorError.unsupported("structure save 一次最多保存 16,777,216 个方块")
        }
        let sizeX = try structureSpan(region.minimum.x, region.maximum.x, name: "X")
        let sizeY = try structureSpan(Int64(region.minimum.y), Int64(region.maximum.y), name: "Y")
        let sizeZ = try structureSpan(region.minimum.z, region.maximum.z, name: "Z")
        let volume = Int(volumeValue)
        var primary = [Int32](repeating: -1, count: volume)
        var secondary = [Int32](repeating: -1, count: volume)
        var palette = [NBTValue]()
        var paletteLookup = [Data: Int32]()

        func paletteIndex(for state: BedrockBlockState, coordinate: CommandBlockCoordinate) throws -> Int32 {
            let key = try store.subKey(for: coordinate)
            let modern = state.nbt != nil
                ? store.normalizedModernState(state, version: try store.paletteVersion(for: key))
                : store.modernState(from: state)
            guard let nbt = modern.nbt else {
                throw MCBEEditorError.malformedData("结构调色板方块缺少现代 NBT 状态")
            }
            let encoded = try BedrockNBTCodec.encode(
                NBTDocument(rootName: "", root: nbt),
                encoding: .littleEndian
            )
            if let existing = paletteLookup[encoded] { return existing }
            guard palette.count < Int(Int32.max) else {
                throw MCBEEditorError.unsupported("结构调色板条目过多")
            }
            let index = Int32(palette.count)
            palette.append(nbt)
            paletteLookup[encoded] = index
            return index
        }

        var x = region.minimum.x
        while x <= region.maximum.x {
            var y = region.minimum.y
            while y <= region.maximum.y {
                var z = region.minimum.z
                while z <= region.maximum.z {
                    let coordinate = CommandBlockCoordinate(x: x, y: y, z: z)
                    let dx = Int(x - region.minimum.x)
                    let dy = Int(Int64(y) - Int64(region.minimum.y))
                    let dz = Int(z - region.minimum.z)
                    let flat = dx * sizeY * sizeZ + dy * sizeZ + dz
                    primary[flat] = try paletteIndex(for: store.state(layer: 0, at: coordinate), coordinate: coordinate)
                    secondary[flat] = try paletteIndex(for: store.state(layer: 1, at: coordinate), coordinate: coordinate)
                    if z == Int64.max { break }
                    z += 1
                }
                if y == Int32.max { break }
                y += 1
            }
            if x == Int64.max { break }
            x += 1
        }

        let sourceEntities = try store.structureSourceEntities(in: region)
        var positionData = [NBTNamedTag]()
        for (coordinate, document) in sourceEntities {
            let commandCoordinate = CommandBlockCoordinate(x: coordinate.x, y: coordinate.y, z: coordinate.z)
            guard region.contains(commandCoordinate) else { continue }
            let dx = Int(coordinate.x - region.minimum.x)
            let dy = Int(Int64(coordinate.y) - Int64(region.minimum.y))
            let dz = Int(coordinate.z - region.minimum.z)
            let flat = dx * sizeY * sizeZ + dy * sizeZ + dz
            positionData.append(NBTNamedTag(
                name: String(flat),
                value: .compound([
                    NBTNamedTag(name: "block_entity_data", value: document.root)
                ])
            ))
        }
        positionData.sort { (Int($0.name) ?? 0) < (Int($1.name) ?? 0) }
        guard let originX = Int32(exactly: region.minimum.x),
              let originZ = Int32(exactly: region.minimum.z) else {
            throw MCBEEditorError.malformedData("structure save 的世界原点 X/Z 必须在 Int32 范围内")
        }

        return NBTDocument(rootName: "", root: .compound([
            NBTNamedTag(name: "format_version", value: .int(1)),
            NBTNamedTag(name: "size", value: .list(.int, [
                .int(Int32(sizeX)), .int(Int32(sizeY)), .int(Int32(sizeZ))
            ])),
            NBTNamedTag(name: "structure_world_origin", value: .list(.int, [
                .int(originX),
                .int(region.minimum.y),
                .int(originZ)
            ])),
            NBTNamedTag(name: "structure", value: .compound([
                NBTNamedTag(name: "block_indices", value: .list(.list, [
                    .list(.int, primary.map(NBTValue.int)),
                    .list(.int, secondary.map(NBTValue.int))
                ])),
                NBTNamedTag(name: "entities", value: .list(.end, [])),
                NBTNamedTag(name: "palette", value: .compound([
                    NBTNamedTag(name: "default", value: .compound([
                        NBTNamedTag(name: "block_palette", value: .list(.compound, palette)),
                        NBTNamedTag(name: "block_position_data", value: .compound(positionData))
                    ]))
                ]))
            ]))
        ]))
    }

    static func loadStructure(
        session: WorldSession,
        document: NBTDocument,
        targetDimension: Int32,
        destination: CommandBlockCoordinate
    ) throws -> (message: String, changed: Bool) {
        let normalized = try JavaStructureConverter.convertIfNeeded(document).document
        let parsed = try parseStructure(normalized)
        let maxX = destination.x.addingReportingOverflow(Int64(parsed.sizeX - 1))
        let maxY = destination.y.addingReportingOverflow(Int32(parsed.sizeY - 1))
        let maxZ = destination.z.addingReportingOverflow(Int64(parsed.sizeZ - 1))
        guard !maxX.overflow, !maxY.overflow, !maxZ.overflow else {
            throw MCBEEditorError.malformedData("structure load 目标坐标溢出")
        }
        let targetRegion = CommandBlockBox(
            destination,
            CommandBlockCoordinate(x: maxX.partialValue, y: maxY.partialValue, z: maxZ.partialValue)
        )
        let store = try CommandBlockStore(session: session, dimension: targetDimension)
        try store.validateVolume(targetRegion)
        var generatedCount = 0
        var initializedChunks = Set<ChunkPosition>()
        var writtenEntityCoordinates = Set<BlockEntityCoordinate>()
        var copiedBlockEntities = [BlockEntityCoordinate: NBTDocument]()
        var changedEntityChunks = Set<ChunkPosition>()
        var changedBlocks: UInt64 = 0

        for dx in 0..<parsed.sizeX {
            for dy in 0..<parsed.sizeY {
                for dz in 0..<parsed.sizeZ {
                    let flat = dx * parsed.sizeY * parsed.sizeZ + dy * parsed.sizeZ + dz
                    let coordinate = CommandBlockCoordinate(
                        x: destination.x + Int64(dx),
                        y: destination.y + Int32(dy),
                        z: destination.z + Int64(dz)
                    )
                    let primary = try parsed.state(layer: 0, flatIndex: flat)
                    let secondary = try parsed.state(layer: 1, flatIndex: flat)
                    guard primary != nil || secondary != nil else { continue }
                    let chunk = store.chunkPosition(x: coordinate.x, z: coordinate.z)
                    if initializedChunks.insert(chunk).inserted {
                        generatedCount += try store.ensureGenerated([chunk])
                    }
                    let targetKey = try store.subKey(for: coordinate)
                    var wroteAnyLayer = false
                    if let state = primary {
                        let adapted = try store.adaptedState(state, layer: 0, for: targetKey)
                        if try store.setState(adapted, layer: 0, at: coordinate, createWhenAir: false) {
                            changedBlocks += 1
                        }
                        wroteAnyLayer = true
                    }
                    if let state = secondary {
                        let adapted = try store.adaptedState(state, layer: 1, for: targetKey)
                        if try store.setState(adapted, layer: 1, at: coordinate, createWhenAir: false) {
                            changedBlocks += 1
                        }
                        wroteAnyLayer = true
                    }
                    guard wroteAnyLayer else { continue }
                    let entityCoordinate = BlockEntityCoordinate(x: coordinate.x, y: coordinate.y, z: coordinate.z)
                    writtenEntityCoordinates.insert(entityCoordinate)
                    if let sourceEntity = parsed.blockEntities[flat] {
                        copiedBlockEntities[entityCoordinate] = store.offsetBlockEntity(sourceEntity, to: coordinate)
                    }
                    changedEntityChunks.insert(store.chunkPosition(x: coordinate.x, z: coordinate.z))
                }
            }
        }

        let entityWrites = try store.planStructureBlockEntities(
            written: writtenEntityCoordinates, copied: copiedBlockEntities, chunks: changedEntityChunks
        )
        let written = try store.commit(extraPuts: entityWrites.puts, extraDeletes: entityWrites.deletes)
        let changed = written > 0 || !entityWrites.puts.isEmpty || !entityWrites.deletes.isEmpty || generatedCount > 0
        return ("写入 \(written) 个 SubChunk，修改 \(changedBlocks) 个图层方块，处理 \(changedEntityChunks.count) 个方块实体区块，先生成 \(generatedCount) 个空气区块。", changed)
    }

    private struct ParsedStructure {
        let sizeX: Int
        let sizeY: Int
        let sizeZ: Int
        let layers: [[Int32]]
        let palette: [BedrockBlockState]
        let blockEntities: [Int: NBTDocument]

        func state(layer: Int, flatIndex: Int) throws -> BedrockBlockState? {
            guard layers.indices.contains(layer), layers[layer].indices.contains(flatIndex) else { return nil }
            let raw = layers[layer][flatIndex]
            if raw == -1 { return nil }
            guard raw >= 0, palette.indices.contains(Int(raw)) else {
                throw MCBEEditorError.malformedData("结构方块索引超出调色板范围：\(raw)")
            }
            return palette[Int(raw)]
        }
    }

    private static func parseStructure(_ document: NBTDocument) throws -> ParsedStructure {
        guard case .compound = document.root,
              let sizeValue = document.root.compoundValue(named: "size"),
              let size = integerVector(sizeValue), size.count >= 3,
              size[0] > 0, size[1] > 0, size[2] > 0,
              size[0] <= Int64(Int32.max), size[1] <= Int64(Int32.max), size[2] <= Int64(Int32.max),
              let structure = document.root.compoundValue(named: "structure"),
              let indicesValue = structure.compoundValue(named: "block_indices"),
              case .list(.list, let layerValues) = indicesValue,
              let paletteContainer = structure.compoundValue(named: "palette")?.compoundValue(named: "default"),
              case .list(.compound, let paletteValues)? = paletteContainer.compoundValue(named: "block_palette") else {
            throw MCBEEditorError.malformedData("结构缺少 size、structure.block_indices 或 default.block_palette")
        }
        let sizeX = Int(size[0]), sizeY = Int(size[1]), sizeZ = Int(size[2])
        let volumeResult = sizeX.multipliedReportingOverflow(by: sizeY)
        let volumeFinal = volumeResult.partialValue.multipliedReportingOverflow(by: sizeZ)
        guard !volumeResult.overflow, !volumeFinal.overflow, volumeFinal.partialValue <= 16_777_216 else {
            throw MCBEEditorError.unsupported("结构体积过大")
        }
        let volume = volumeFinal.partialValue
        var layers = [[Int32]]()
        for value in layerValues.prefix(2) {
            guard case .list(.int, let values) = value else {
                throw MCBEEditorError.malformedData("structure.block_indices 图层必须是 Int List")
            }
            let numbers = values.compactMap { item -> Int32? in
                if case .int(let number) = item { return number }
                return nil
            }
            guard numbers.count == values.count else {
                throw MCBEEditorError.malformedData("structure.block_indices 包含非 Int 值")
            }
            var normalized = numbers
            if normalized.count < volume { normalized.append(contentsOf: repeatElement(-1, count: volume - normalized.count)) }
            if normalized.count > volume { normalized = Array(normalized.prefix(volume)) }
            layers.append(normalized)
        }
        while layers.count < 2 { layers.append([Int32](repeating: -1, count: volume)) }
        let palette = try paletteValues.map { value -> BedrockBlockState in
            guard case .compound = value else {
                throw MCBEEditorError.malformedData("结构 block_palette 条目不是 Compound")
            }
            return BedrockBlockState(nbt: value, legacyID: nil, legacyData: nil)
        }
        guard !palette.isEmpty else { throw MCBEEditorError.malformedData("结构调色板为空") }

        var blockEntities = [Int: NBTDocument]()
        if case .compound(let positions)? = paletteContainer.compoundValue(named: "block_position_data") {
            for position in positions {
                guard let flat = Int(position.name), (0..<volume).contains(flat),
                      let entityRoot = position.value.compoundValue(named: "block_entity_data"),
                      case .compound = entityRoot else { continue }
                guard blockEntities[flat] == nil else {
                    throw MCBEEditorError.malformedData("结构 block_position_data 包含重复位置：\(flat)")
                }
                blockEntities[flat] = NBTDocument(rootName: "", root: entityRoot)
            }
        }
        return ParsedStructure(
            sizeX: sizeX,
            sizeY: sizeY,
            sizeZ: sizeZ,
            layers: layers,
            palette: palette,
            blockEntities: blockEntities
        )
    }

    private static func integerVector(_ value: NBTValue) -> [Int64]? {
        switch value {
        case .intArray(let values): return values.map(Int64.init)
        case .longArray(let values): return values
        case .list(_, let values):
            let result = values.compactMap { item -> Int64? in
                switch item {
                case .byte(let value): return Int64(value)
                case .short(let value): return Int64(value)
                case .int(let value): return Int64(value)
                case .long(let value): return value
                default: return nil
                }
            }
            return result.count == values.count ? result : nil
        default: return nil
        }
    }

    private static func structureSpan(_ minimum: Int64, _ maximum: Int64, name: String) throws -> Int {
        let difference = maximum.subtractingReportingOverflow(minimum)
        guard !difference.overflow, difference.partialValue >= 0 else {
            throw MCBEEditorError.malformedData("structure \(name) 轴尺寸溢出")
        }
        let inclusive = difference.partialValue.addingReportingOverflow(1)
        guard !inclusive.overflow, let value = Int(exactly: inclusive.partialValue), value > 0 else {
            throw MCBEEditorError.malformedData("structure \(name) 轴尺寸无效")
        }
        return value
    }

    func fill(region: CommandBlockBox, storages storageSpecs: [CommandBlockStateSpec], blockEntity: CommandBlockEntitySpec) throws -> WorldCommandExecutionResult {
        guard !storageSpecs.isEmpty, storageSpecs.count <= Int(UInt8.max) else {
            throw MCBEEditorError.malformedData("fill/setblock 必须提供 1…255 个 storage")
        }
        try validateVolume(region)
        try blockEntity.validate(in: region)
        let requestedChunks = chunks(in: region)
        let generatedCount = try ensureGenerated(requestedChunks)
        var changedBlocks: UInt64 = 0
        var touchedChunks = Set<ChunkPosition>()

        var x = region.minimum.x
        while x <= region.maximum.x {
            var z = region.minimum.z
            while z <= region.maximum.z {
                let chunk = chunkPosition(x: x, z: z)
                touchedChunks.insert(chunk)
                var y = region.minimum.y
                while y <= region.maximum.y {
                    let coordinate = CommandBlockCoordinate(x: x, y: y, z: z)
                    let key = try subKey(for: coordinate)
                    let formatLegacy = try isLegacyTarget(key)
                    let version = try paletteVersion(for: key)
                    let keepLegacy = formatLegacy
                        && storageSpecs.count <= 2
                        && storageSpecs.enumerated().allSatisfy { $0.element.canRemainLegacy(layer: $0.offset) }
                    var changedAtPosition = false
                    for (layer, spec) in storageSpecs.enumerated() {
                        let state = try keepLegacy ? spec.legacyState() : spec.modernState(version: version)
                        if try setState(state, layer: layer, at: coordinate, createWhenAir: true, trimTrailingAir: false) {
                            changedAtPosition = true
                        }
                    }
                    if changedAtPosition { changedBlocks += 1 }
                    if y == Int32.max { break }
                    y += 1
                }
                if z == Int64.max { break }
                z += 1
            }
            if x == Int64.max { break }
            x += 1
        }

        let entityResult = try fillBlockEntities(in: region, spec: blockEntity)
        let written = try commit(extraPuts: entityResult.puts, extraDeletes: entityResult.deletes)
        return WorldCommandExecutionResult(
            message: "fill 完成：修改 \(changedBlocks) 个方块位置，命令包含 \(storageSpecs.count) 个 storage，写入 \(written) 个 SubChunk，移除 \(entityResult.changedCount) 个原方块实体、写入 \(entityResult.writtenCount) 个方块实体；处理 \(touchedChunks.count) 个区块，其中先生成 \(generatedCount) 个空气区块。",
            changedWorld: written > 0 || entityResult.changedCount > 0 || entityResult.writtenCount > 0 || generatedCount > 0
        )
    }

    static func clone(
        session: WorldSession,
        sourceDimension: Int32,
        source: CommandBlockBox,
        targetDimension: Int32,
        destination: CommandBlockCoordinate
    ) throws -> String {
        let sourceStore = try CommandBlockStore(session: session, dimension: sourceDimension)
        let targetStore = sourceDimension == targetDimension
            ? sourceStore
            : try CommandBlockStore(session: session, dimension: targetDimension)
        return try targetStore.clone(
            from: sourceStore,
            source: source,
            destination: destination
        )
    }

    private func clone(
        from sourceStore: CommandBlockStore,
        source: CommandBlockBox,
        destination: CommandBlockCoordinate
    ) throws -> String {
        try sourceStore.validateVolume(source)
        let targetRegion = try destinationRegion(for: source, destination: destination)
        try validateVolume(targetRegion)
        let generatedSourceChunks = try sourceStore.ensureGenerated(sourceStore.chunks(in: source))
        let generatedTargetChunks = try ensureGenerated(chunks(in: targetRegion))

        let deltaXResult = destination.x.subtractingReportingOverflow(source.minimum.x)
        let deltaYResult = destination.y.subtractingReportingOverflow(source.minimum.y)
        let deltaZResult = destination.z.subtractingReportingOverflow(source.minimum.z)
        guard !deltaXResult.overflow, !deltaYResult.overflow, !deltaZResult.overflow else {
            throw MCBEEditorError.malformedData("clone 目标坐标偏移溢出")
        }
        let deltaX = deltaXResult.partialValue
        let deltaY = deltaYResult.partialValue
        let deltaZ = deltaZResult.partialValue

        var changedBlocks: UInt64 = 0
        var touchedDestinationChunks = Set<ChunkPosition>()

        // Plan entities from the original records before touching any target cache.
        let entityWrites = try planCloneBlockEntities(from: sourceStore, source: source, target: targetRegion)
        // Freeze every source SubChunk before the first target write. This is
        // required not only for overlapping X/Z ranges, but also when Y3 differs
        // from Y1 and source/target share the same CommandBlockStore cache.
        let sourceSnapshot = try sourceStore.snapshotSubChunks(in: source)
        let targetSnapshot = try snapshotSubChunks(in: targetRegion)

        // Equivalent to memmove: when source and target overlap, traverse each
        // shifted axis from the far side toward the near side. Future source reads
        // therefore always see the original source block instead of a block written
        // by an earlier iteration. This prevents one source block from cascading
        // through the entire overlap region.
        let traversal = CommandCloneTraversal(
            source: source,
            target: targetRegion,
            sameDimension: sourceStore.dimension == dimension
        )
        var x = traversal.startX
        while axisContains(x, minimum: source.minimum.x, maximum: source.maximum.x, step: traversal.stepX) {
            var y = traversal.startY
            while axisContains(y, minimum: source.minimum.y, maximum: source.maximum.y, step: traversal.stepY) {
                var z = traversal.startZ
                while axisContains(z, minimum: source.minimum.z, maximum: source.maximum.z, step: traversal.stepZ) {
                    let targetX = x.addingReportingOverflow(deltaX)
                    let targetY = y.addingReportingOverflow(deltaY)
                    let targetZ = z.addingReportingOverflow(deltaZ)
                    guard !targetX.overflow, !targetY.overflow, !targetZ.overflow else {
                        throw MCBEEditorError.malformedData("clone 目标坐标溢出")
                    }
                    let sourceCoordinate = CommandBlockCoordinate(x: x, y: y, z: z)
                    let targetCoordinate = CommandBlockCoordinate(
                        x: targetX.partialValue,
                        y: targetY.partialValue,
                        z: targetZ.partialValue
                    )
                    let targetChunk = chunkPosition(x: targetCoordinate.x, z: targetCoordinate.z)
                    touchedDestinationChunks.insert(targetChunk)
                    let sourceLayerCount = try sourceStore.storageCount(at: sourceCoordinate, snapshot: sourceSnapshot)
                    let targetLayerCount = try storageCount(at: targetCoordinate, snapshot: targetSnapshot)
                    let copiedLayerCount = max(sourceLayerCount, targetLayerCount)
                    guard copiedLayerCount <= Int(UInt8.max) else {
                        throw MCBEEditorError.malformedData("clone 遇到超过 255 个 storage 的 SubChunk")
                    }
                    let targetKey = try subKey(for: targetCoordinate)
                    var changedAtPosition = false
                    for layer in 0..<copiedLayerCount {
                        let sourceState = try sourceStore.state(layer: layer, at: sourceCoordinate, snapshot: sourceSnapshot)
                        let targetState = try adaptedState(sourceState, layer: layer, for: targetKey)
                        if try setState(targetState, layer: layer, at: targetCoordinate, createWhenAir: false) {
                            changedAtPosition = true
                        }
                    }
                    if changedAtPosition { changedBlocks += 1 }

                    z = nextAxisValue(z, step: traversal.stepZ)
                }
                y = nextAxisValue(y, step: traversal.stepY)
            }
            x = nextAxisValue(x, step: traversal.stepX)
        }

        let sourceMetadata = sourceStore.pendingMetadataPuts.map { (key: $0.key, value: $0.value) }
        let written = try commit(extraPuts: sourceMetadata + entityWrites.puts, extraDeletes: entityWrites.deletes)
        guard written > 0 || !entityWrites.puts.isEmpty || !entityWrites.deletes.isEmpty
                || generatedSourceChunks > 0 || generatedTargetChunks > 0 else {
            throw MCBEEditorError.unsupported("源区域内没有可复制的方块变化")
        }
        return "clone 完成：从 \(WorldCommandParser.dimensionName(for: sourceStore.dimension)) 复制到 \(WorldCommandParser.dimensionName(for: dimension))；修改 \(changedBlocks) 个方块位置，写入 \(written) 个 SubChunk；处理 \(touchedDestinationChunks.count) 个目标区块，先生成 \(generatedSourceChunks) 个源空气区块和 \(generatedTargetChunks) 个目标空气区块。重叠区域和不同 Y 偏移均按命令开始时的原始源数据复制。"
    }

    private func destinationRegion(
        for source: CommandBlockBox,
        destination: CommandBlockCoordinate
    ) throws -> CommandBlockBox {
        let width = source.maximum.x.subtractingReportingOverflow(source.minimum.x)
        let height = source.maximum.y.subtractingReportingOverflow(source.minimum.y)
        let depth = source.maximum.z.subtractingReportingOverflow(source.minimum.z)
        guard !width.overflow, !height.overflow, !depth.overflow else {
            throw MCBEEditorError.malformedData("clone 源区域尺寸溢出")
        }
        let maximumX = destination.x.addingReportingOverflow(width.partialValue)
        let maximumY = destination.y.addingReportingOverflow(height.partialValue)
        let maximumZ = destination.z.addingReportingOverflow(depth.partialValue)
        guard !maximumX.overflow, !maximumY.overflow, !maximumZ.overflow else {
            throw MCBEEditorError.malformedData("clone 目标区域坐标溢出")
        }
        return CommandBlockBox(
            destination,
            CommandBlockCoordinate(
                x: maximumX.partialValue,
                y: maximumY.partialValue,
                z: maximumZ.partialValue
            )
        )
    }

    private func axisContains<T: FixedWidthInteger>(
        _ value: T,
        minimum: T,
        maximum: T,
        step: T
    ) -> Bool {
        step > 0 ? value <= maximum : value >= minimum
    }

    private func nextAxisValue<T: FixedWidthInteger>(_ value: T, step: T) -> T {
        value.addingReportingOverflow(step).partialValue
    }

    private func validateVolume(_ region: CommandBlockBox) throws {
        try validateHorizontal(region.minimum.x, name: "X1")
        try validateHorizontal(region.maximum.x, name: "X2")
        try validateHorizontal(region.minimum.z, name: "Z1")
        try validateHorizontal(region.maximum.z, name: "Z2")
        guard let volume = region.volume else { throw MCBEEditorError.malformedData("区域体积溢出") }
        guard volume <= 67_108_864 else {
            throw MCBEEditorError.unsupported("一次命令最多处理 67,108,864 个方块；当前为 \(volume)")
        }
        _ = try subChunkY(for: region.minimum.y)
        _ = try subChunkY(for: region.maximum.y)
    }

    private func validateHorizontal(_ coordinate: Int64, name: String) throws {
        let minimum = Int64(Int32.min) * 16
        let maximum = Int64(Int32.max) * 16 + 15
        guard (minimum...maximum).contains(coordinate) else {
            throw MCBEEditorError.malformedData("\(name)=\(coordinate) 超出 Bedrock 区块坐标范围")
        }
    }

    private func chunkPosition(x: Int64, z: Int64) -> ChunkPosition {
        ChunkPosition(x: MapCoordinate.chunk(fromBlock: x), z: MapCoordinate.chunk(fromBlock: z), dimension: dimension)
    }

    private func subKey(for coordinate: CommandBlockCoordinate) throws -> SubKey {
        try validateHorizontal(coordinate.x, name: "X")
        try validateHorizontal(coordinate.z, name: "Z")
        return SubKey(chunk: chunkPosition(x: coordinate.x, z: coordinate.z), y: try subChunkY(for: coordinate.y))
    }

    private func subChunkY(for y: Int32) throws -> Int8 {
        let quotient = MapCoordinate.floorDiv16(y)
        guard let value = Int8(exactly: quotient) else {
            throw MCBEEditorError.unsupported("Y=\(y) 超出可编码的 SubChunk 范围")
        }
        return value
    }

    private func localIndex(for coordinate: CommandBlockCoordinate) -> Int {
        let chunkX = MapCoordinate.chunk(fromBlock: coordinate.x)
        let chunkZ = MapCoordinate.chunk(fromBlock: coordinate.z)
        let localX = Int(coordinate.x - MapCoordinate.blockOrigin(ofChunk: chunkX))
        let localZ = Int(coordinate.z - MapCoordinate.blockOrigin(ofChunk: chunkZ))
        let wideY = Int64(coordinate.y)
        let subY = MapCoordinate.floorDiv16(coordinate.y)
        let localY = Int(wideY - subY * 16)
        return (localX << 8) | (localZ << 4) | localY
    }

    private func load(_ key: SubKey) throws -> CachedSubChunk {
        if let cached = cache[key] { return cached }
        if let stored = try BedrockChunkSubChunkAccess.record(
            database: database, position: key.chunk, yIndex: key.y
        ) {
            let mutable = try MutableCommandSubChunk(stored.subChunk)
            let cached = CachedSubChunk.value(mutable)
            cache[key] = cached
            if globalPaletteVersion == nil { globalPaletteVersion = mutable.paletteVersion }
            return cached
        }
        cache[key] = .missing
        return .missing
    }

    private func state(layer: Int, at coordinate: CommandBlockCoordinate) throws -> BedrockBlockState {
        let key = try subKey(for: coordinate)
        switch try load(key) {
        case .missing:
            if try isLegacyTarget(key) {
                return BedrockBlockState(nbt: nil, legacyID: 0, legacyData: 0)
            }
            return .editableAir(version: try paletteVersion(for: key))
        case .value(let subChunk):
            return subChunk.state(layer: layer, linearIndex: localIndex(for: coordinate))
        }
    }


    private func snapshotSubChunks(in region: CommandBlockBox) throws -> [SubKey: CachedSubChunk] {
        let minimumSubY = try subChunkY(for: region.minimum.y)
        let maximumSubY = try subChunkY(for: region.maximum.y)
        var snapshot = [SubKey: CachedSubChunk]()
        for chunk in chunks(in: region) where availableChunks.contains(chunk) {
            for rawY in Int(minimumSubY)...Int(maximumSubY) {
                guard let y = Int8(exactly: rawY) else { continue }
                let key = SubKey(chunk: chunk, y: y)
                snapshot[key] = try load(key)
            }
        }
        return snapshot
    }

    private func storageCount(
        at coordinate: CommandBlockCoordinate,
        snapshot: [SubKey: CachedSubChunk]
    ) throws -> Int {
        let key = try subKey(for: coordinate)
        switch snapshot[key] ?? .missing {
        case .missing:
            return 1
        case .value(let subChunk):
            guard subChunk.supportsStructuredStorageCommands else {
                throw MCBEEditorError.unsupported("clone 无法结构化复制未知 SubChunk v\(subChunk.version)")
            }
            return max(1, subChunk.storages.count)
        }
    }

    private func state(
        layer: Int,
        at coordinate: CommandBlockCoordinate,
        snapshot: [SubKey: CachedSubChunk]
    ) throws -> BedrockBlockState {
        let key = try subKey(for: coordinate)
        switch snapshot[key] ?? .missing {
        case .missing:
            // A missing source SubChunk is air. Use modern air here; adaptedState
            // converts it to numeric ID 0 when the destination is legacy.
            return .editableAir(version: globalPaletteVersion)
        case .value(let subChunk):
            return subChunk.state(layer: layer, linearIndex: localIndex(for: coordinate))
        }
    }

    @discardableResult
    private func setState(
        _ state: BedrockBlockState,
        layer: Int,
        at coordinate: CommandBlockCoordinate,
        createWhenAir: Bool,
        trimTrailingAir: Bool = true
    ) throws -> Bool {
        let key = try subKey(for: coordinate)
        let index = localIndex(for: coordinate)
        var writable = try adaptedState(state, layer: layer, for: key)
        var mutable: MutableCommandSubChunk
        let created: Bool
        switch try load(key) {
        case .value(let value):
            mutable = value
            created = false
        case .missing:
            if writable.isAir && !createWhenAir { return false }
            created = true
            let persistentVersion = try preferredSubChunkVersion(for: key)
            if try isLegacyTarget(key) {
                mutable = try MutableCommandSubChunk.emptyLegacy(y: key.y, subChunkVersion: persistentVersion)
            } else {
                let records = try BedrockChunkSubChunkAccess.records(database: database, position: key.chunk)
                let air = try BedrockEmptyChunk.airForMissingSubChunk(database: database, at: key.chunk,
                    records: records, fallbackProfile: try emptyChunkProfile(preferLegacy: false))
                mutable = try MutableCommandSubChunk.emptyModern(y: key.y, air: air, subChunkVersion: persistentVersion)
            }
        }
        if !mutable.isLegacy {
            writable = try BedrockLegacyBlockStateConverter.forPalette(writable,
                format: BedrockPaletteFormat.detect(mutable.storages.flatMap(\.palette)))
        }
        // Persist an explicitly created empty slice even when its initial air
        // already equals the requested layer0 state.
        let changed = try mutable.setState(writable, layer: layer, linearIndex: index, trimTrailingAir: trimTrailingAir) || created
        if changed {
            cache[key] = .value(mutable)
            changedKeys.insert(key)
        }
        return changed
    }

    private func modernState(from state: BedrockBlockState) -> BedrockBlockState {
        if state.nbt != nil { return state }
        return BedrockLegacyBlockStateConverter.stateForNumeric(state)
    }

    private func isLegacyTarget(_ key: SubKey) throws -> Bool {
        switch try load(key) {
        case .value(let value): return value.isLegacy
        case .missing:
            let version = try preferredSubChunkVersion(for: key)
            return [UInt8(0), 2, 3, 4, 5, 6, 7].contains(version)
        }
    }

    private func preferredSubChunkVersion(for key: SubKey) throws -> UInt8 {
        if let cached = chunkSubChunkVersion[key.chunk] { return cached }
        let profile = try emptyChunkProfile(preferLegacy: false)
        let version = try BedrockEmptyChunk.preferredSubChunkVersion(
            database: database,
            at: key.chunk,
            fallback: profile.subChunkVersion
        )
        chunkSubChunkVersion[key.chunk] = version
        return version
    }

    private func paletteVersion(for key: SubKey) throws -> Int32? {
        switch try load(key) {
        case .value(let value):
            if let version = value.paletteVersion { return version }
        case .missing:
            break
        }
        if let globalPaletteVersion = globalPaletteVersion { return globalPaletteVersion }
        // A sparse End may have many metadata-only chunks, and v1 palettes
        // can omit `version`. An arbitrary 32-chunk sample could miss every
        // persisted version and introduce the app's newer schema into a v8
        // world. The dimension profile already performs complete inference.
        let version = try emptyChunkProfile(preferLegacy: false).blockPaletteVersion
        globalPaletteVersion = version
        return version
    }


    private func adaptedState(
        _ state: BedrockBlockState,
        layer: Int,
        for targetKey: SubKey
    ) throws -> BedrockBlockState {
        let targetLegacy = try isLegacyTarget(targetKey)
        if targetLegacy {
            guard layer <= 1 else { throw MCBEEditorError.unsupported("旧版数字 ID 仅支持 storage 0/1") }
            if state.nbt == nil { return state }
            guard let block = BedrockLegacyBlockCatalog.block(forIdentifier: state.name),
                  let id = UInt16(exactly: block.id), id <= 255,
                  let data = BedrockLegacyBlockStateConverter.numericData(for: state),
                  layer == 1 || data <= 15 else {
                throw MCBEEditorError.unsupported("目标存档的旧版数字 ID 无法无损表示 \(state.name) 的 states")
            }
            return BedrockBlockState(nbt: nil, legacyID: id, legacyData: data)
        }
        return state.nbt != nil
            ? normalizedModernState(state, version: try paletteVersion(for: targetKey))
            : modernState(from: state)
    }

    private func normalizedModernState(_ state: BedrockBlockState, version: Int32?) -> BedrockBlockState {
        guard case .compound(var tags)? = state.nbt else { return state }
        let resolved = state.paletteVersion ?? version ?? BedrockBlockState.defaultPaletteVersion
        if let index = tags.firstIndex(where: { $0.name.caseInsensitiveCompare("version") == .orderedSame }) {
            tags[index] = NBTNamedTag(name: tags[index].name, value: .int(resolved))
        } else if state.nbt?.compoundValue(named: "val") == nil {
            tags.append(NBTNamedTag(name: "version", value: .int(resolved)))
        }
        return BedrockBlockState(nbt: .compound(tags), legacyID: nil, legacyData: nil)
    }

    private func commit(
        extraPuts: [(key: Data, value: Data)] = [],
        extraDeletes: [Data] = []
    ) throws -> Int {
        var puts = pendingMetadataPuts.map { (key: $0.key, value: $0.value) }
        puts.append(contentsOf: extraPuts)

        // Group coordinate edits per chunk. Existing SubChunkPrefix records keep
        // their physical key, while virtual slices backed by one LegacyTerrain
        // record are merged and written back as one 0x30 value.
        var editedByChunk = [ChunkPosition: [Int8: BedrockSubChunk]]()
        for key in changedKeys.sorted(by: commandSubKeyOrder) {
            guard case .value(let mutable)? = cache[key] else { continue }
            editedByChunk[key.chunk, default: [:]][key.y] = try mutable.persistentSubChunk()
        }
        for (chunk, edited) in editedByChunk {
            puts.append(contentsOf: try BedrockChunkSubChunkAccess.persistentPuts(
                database: database, position: chunk, edited: edited,
                preferLegacyTerrainIfMissing: try emptyChunkProfile(preferLegacy: false).usesLegacyTerrain,
                metadataProfile: try emptyChunkProfile(preferLegacy: false)))
        }
        // A LegacyTerrain placeholder and its edited terrain share a key.
        // Commit each final value once, after every edit has been validated.
        var finalPuts = [Data: Data]()
        for put in puts { finalPuts[put.key] = put.value }
        try database.applyBatch(puts: finalPuts.map { (key: $0.key, value: $0.value) }, deletes: extraDeletes, sync: true)
        pendingMetadataPuts.removeAll()
        return changedKeys.count
    }

    private func commandSubKeyOrder(_ lhs: SubKey, _ rhs: SubKey) -> Bool {
        if lhs.chunk.z != rhs.chunk.z { return lhs.chunk.z < rhs.chunk.z }
        if lhs.chunk.x != rhs.chunk.x { return lhs.chunk.x < rhs.chunk.x }
        return lhs.y < rhs.y
    }

    // MARK: Block entities

    private func chunks(in box: CommandBlockBox) -> Set<ChunkPosition> {
        let minX = MapCoordinate.chunk(fromBlock: box.minimum.x)
        let maxX = MapCoordinate.chunk(fromBlock: box.maximum.x)
        let minZ = MapCoordinate.chunk(fromBlock: box.minimum.z)
        let maxZ = MapCoordinate.chunk(fromBlock: box.maximum.z)
        var result = Set<ChunkPosition>()
        for z in minZ...maxZ {
            for x in minX...maxX { result.insert(ChunkPosition(x: x, z: z, dimension: dimension)) }
        }
        return result
    }

    private func planCloneBlockEntities(
        from sourceStore: CommandBlockStore,
        source: CommandBlockBox,
        target: CommandBlockBox
    ) throws -> (puts: [(key: Data, value: Data)], deletes: [Data]) {
        var copied = [(BlockEntityCoordinate, ConsecutiveNBTRecord)]()
        var seen = Set<BlockEntityCoordinate>()
        for chunk in sourceStore.chunks(in: source).sorted(by: { $0.z == $1.z ? $0.x < $1.x : $0.z < $1.z }) {
            let key = BedrockDBKey(position: chunk, recordType: .blockEntity, subChunkIndex: nil).encoded()
            guard let raw = try sourceStore.database.get(key) else { continue }
            for record in try ConsecutiveNBTCodec.decode(raw) {
                guard let coordinate = blockEntityCoordinate(record.document.root),
                      source.contains(CommandBlockCoordinate(x: coordinate.x, y: coordinate.y, z: coordinate.z)) else { continue }
                guard seen.insert(coordinate).inserted else {
                    throw MCBEEditorError.malformedData("clone 源区域包含重复坐标的方块实体")
                }
                copied.append((coordinate, record))
            }
        }
        var recordsByChunk = [ChunkPosition: [ConsecutiveNBTRecord]]()
        var original = [ChunkPosition: Data]()
        var encodings = [ChunkPosition: NBTEncoding]()
        for chunk in chunks(in: target) {
            let key = BedrockDBKey(position: chunk, recordType: .blockEntity, subChunkIndex: nil).encoded()
            guard let raw = try database.get(key) else { continue }
            original[chunk] = raw
            let records = try ConsecutiveNBTCodec.decode(raw)
            encodings[chunk] = records.first?.encoding
            recordsByChunk[chunk] = records.filter { record in
                guard let coordinate = blockEntityCoordinate(record.document.root) else { return true }
                return !target.contains(CommandBlockCoordinate(x: coordinate.x, y: coordinate.y, z: coordinate.z))
            }
        }
        for (coordinate, sourceRecord) in copied {
            // Validated source/target boxes guarantee these relative offsets fit.
            let x = target.minimum.x + (coordinate.x - source.minimum.x)
            let y = target.minimum.y + (coordinate.y - source.minimum.y)
            let z = target.minimum.z + (coordinate.z - source.minimum.z)
            let chunk = chunkPosition(x: x, z: z)
            var record = sourceRecord
            guard case .compound(var tags) = record.document.root else { continue }
            func number(_ value: Int64) -> NBTValue {
                if let value32 = Int32(exactly: value) { return .int(value32) }
                return .long(value)
            }
            for index in tags.indices {
                switch tags[index].name.lowercased() {
                case "x": tags[index].value = number(x)
                case "y": tags[index].value = .int(y)
                case "z": tags[index].value = number(z)
                case "dimensionid", "dimension": tags[index].value = .int(dimension)
                default: break
                }
            }
            record.document.root = .compound(tags)
            record.encoding = encodings[chunk] ?? sourceRecord.encoding
            encodings[chunk] = record.encoding
            recordsByChunk[chunk, default: []].append(record)
        }
        var puts = [(key: Data, value: Data)]()
        var deletes = [Data]()
        for (chunk, records) in recordsByChunk {
            let key = BedrockDBKey(position: chunk, recordType: .blockEntity, subChunkIndex: nil).encoded()
            if records.isEmpty {
                if original[chunk] != nil { deletes.append(key) }
            } else {
                // The current VarInt fallback supports one root only. Never
                // persist a concatenation that this reader cannot reopen.
                guard records.count == 1 || records.allSatisfy({ $0.encoding == .littleEndian }) else {
                    throw MCBEEditorError.unsupported("clone 暂不支持目标包含多个 VarInt NBT 根")
                }
                let data = try ConsecutiveNBTCodec.encode(records)
                if original[chunk] != data { puts.append((key, data)) }
            }
        }
        return (puts, deletes)
    }

    private func structureSourceEntities(in region: CommandBlockBox) throws -> [BlockEntityCoordinate: NBTDocument] {
        var result = [BlockEntityCoordinate: NBTDocument]()
        for chunk in chunks(in: region) {
            let key = BedrockDBKey(position: chunk, recordType: .blockEntity, subChunkIndex: nil).encoded()
            guard let raw = try database.get(key) else { continue }
            for record in try ConsecutiveNBTCodec.decode(raw) {
                guard let coordinate = blockEntityCoordinate(record.document.root),
                      region.contains(CommandBlockCoordinate(x: coordinate.x, y: coordinate.y, z: coordinate.z)) else { continue }
                guard result[coordinate] == nil else {
                    throw MCBEEditorError.malformedData("structure save 源区域包含重复坐标的方块实体")
                }
                result[coordinate] = record.document
            }
        }
        return result
    }

    private func planStructureBlockEntities(
        written: Set<BlockEntityCoordinate>, copied: [BlockEntityCoordinate: NBTDocument], chunks: Set<ChunkPosition>
    ) throws -> (puts: [(key: Data, value: Data)], deletes: [Data]) {
        var puts = [(key: Data, value: Data)]()
        var deletes = [Data]()
        for chunk in chunks {
            let key = BedrockDBKey(position: chunk, recordType: .blockEntity, subChunkIndex: nil).encoded()
            let original = try database.get(key)
            let records = try original.map { try ConsecutiveNBTCodec.decode($0) } ?? []
            var kept = records.filter { record in
                guard let coordinate = blockEntityCoordinate(record.document.root) else { return true }
                return !written.contains(coordinate)
            }
            let additions = copied.filter { chunkPosition(x: $0.key.x, z: $0.key.z) == chunk }
                .sorted { lhs, rhs in
                    if lhs.key.x != rhs.key.x { return lhs.key.x < rhs.key.x }
                    if lhs.key.y != rhs.key.y { return lhs.key.y < rhs.key.y }
                    return lhs.key.z < rhs.key.z
                }
            guard kept.count != records.count || !additions.isEmpty else { continue }
            for (_, document) in additions {
                kept.append(ConsecutiveNBTRecord(document: document, rawData: Data(), encoding: records.first?.encoding ?? .littleEndian))
            }
            guard kept.count <= 1 || kept.allSatisfy({ $0.encoding == .littleEndian }) else {
                throw MCBEEditorError.unsupported("structure load 暂不支持目标包含多个 VarInt NBT 根")
            }
            if kept.isEmpty { deletes.append(key) }
            else {
                let encoded = try ConsecutiveNBTCodec.encode(kept)
                if encoded != original { puts.append((key, encoded)) }
            }
        }
        return (puts, deletes)
    }

    private func fillBlockEntities(
        in region: CommandBlockBox,
        spec: CommandBlockEntitySpec
    ) throws -> (puts: [(key: Data, value: Data)], deletes: [Data], changedCount: Int, writtenCount: Int) {
        if case .preserve = spec { return ([], [], 0, 0) }
        if case .empty = spec {
            let result = try removeBlockEntities(in: region, onlyLoadedChunks: false)
            return (result.puts, result.deletes, result.changedCount, 0)
        }
        var puts = [(key: Data, value: Data)]()
        var removed = 0
        var written = 0
        for chunk in chunks(in: region) {
            let key = BedrockDBKey(position: chunk, recordType: .blockEntity, subChunkIndex: nil).encoded()
            let records = try database.get(key).map { try ConsecutiveNBTCodec.decode($0) } ?? []
            var payload = Data()
            for record in records {
                if let coordinate = blockEntityCoordinate(record.document.root),
                   region.contains(CommandBlockCoordinate(x: coordinate.x, y: coordinate.y, z: coordinate.z)) {
                    removed += 1
                } else {
                    // Preserve little-endian peers byte-for-byte. Canonicalize
                    // a legacy single VarInt fallback before appending records.
                    if record.encoding == .littleEndian { payload.append(record.rawData) }
                    else { payload.append(try BedrockNBTCodec.encode(record.document, encoding: .littleEndian)) }
                }
            }
            let minX = max(region.minimum.x, Int64(chunk.x) * 16)
            let maxX = min(region.maximum.x, Int64(chunk.x) * 16 + 15)
            let minZ = max(region.minimum.z, Int64(chunk.z) * 16)
            let maxZ = min(region.maximum.z, Int64(chunk.z) * 16 + 15)
            for x in minX...maxX { for z in minZ...maxZ {
                for y in Int64(region.minimum.y)...Int64(region.maximum.y) {
                    payload.append(try BedrockNBTCodec.encode(spec.document(at: CommandBlockCoordinate(x: x, y: Int32(y), z: z)), encoding: .littleEndian))
                    written += 1
                }
            } }
            puts.append((key, payload))
        }
        return (puts, [], removed, written)
    }

    private func removeBlockEntities(
        in region: CommandBlockBox,
        onlyLoadedChunks: Bool
    ) throws -> (puts: [(key: Data, value: Data)], deletes: [Data], changedCount: Int) {
        let relevant = chunks(in: region).filter { !onlyLoadedChunks || availableChunks.contains($0) }
        var puts = [(key: Data, value: Data)]()
        var deletes = [Data]()
        var removed = 0
        for chunk in relevant {
            let key = BedrockDBKey(position: chunk, recordType: .blockEntity, subChunkIndex: nil).encoded()
            guard let raw = try database.get(key) else { continue }
            let records = try ConsecutiveNBTCodec.decode(raw)
            // Keep original order, duplicate positions and unlocatable records.
            // A coordinate dictionary would silently discard unrelated data.
            let kept = records.filter { record in
                guard let coordinate = blockEntityCoordinate(record.document.root) else { return true }
                return !region.contains(CommandBlockCoordinate(x: coordinate.x, y: coordinate.y, z: coordinate.z))
            }
            guard kept.count != records.count else { continue }
            removed += records.count - kept.count
            if kept.isEmpty { deletes.append(key) }
            else { puts.append((key, try ConsecutiveNBTCodec.encode(kept))) }
        }
        return (puts, deletes, removed)
    }

    private func blockEntityCoordinate(_ root: NBTValue) -> BlockEntityCoordinate? {
        guard let coordinate = CommandBlockEntitySpec.coordinate(in: root) else { return nil }
        return BlockEntityCoordinate(x: coordinate.x, y: coordinate.y, z: coordinate.z)
    }

    private func offsetBlockEntity(_ document: NBTDocument, to coordinate: CommandBlockCoordinate) -> NBTDocument {
        var document = document
        guard case .compound(var tags) = document.root else { return document }
        func number(_ value: Int64) -> NBTValue {
            if let small = Int32(exactly: value) { return .int(small) }
            return .long(value)
        }
        let coordinates: [(String, NBTValue)] = [("x", number(coordinate.x)), ("y", .int(coordinate.y)), ("z", number(coordinate.z))]
        for (name, value) in coordinates {
            let indices = tags.indices.filter { tags[$0].name.lowercased() == name }
            if indices.isEmpty { tags.append(NBTNamedTag(name: name, value: value)) }
            else { for index in indices { tags[index].value = value } }
        }
        for index in tags.indices where ["dimensionid", "dimension"].contains(tags[index].name.lowercased()) {
            tags[index].value = .int(dimension)
        }
        document.root = .compound(tags)
        return document
    }

}

private struct MutableCommandStorage {
    var palette: [BedrockBlockState]
    var indices: [UInt16]
    private var lookup: [Data: UInt16]

    init(_ storage: SubChunkStorage) throws {
        self.palette = storage.palette
        self.indices = storage.indices
        self.lookup = [:]
        for (index, state) in palette.enumerated() {
            lookup[try Self.key(for: state)] = UInt16(index)
        }
    }

    mutating func set(_ state: BedrockBlockState, at index: Int) throws -> Bool {
        guard indices.indices.contains(index) else { return false }
        let key = try Self.key(for: state)
        let paletteIndex: UInt16
        if let existing = lookup[key] {
            paletteIndex = existing
        } else {
            guard palette.count < Int(UInt16.max) else {
                throw MCBEEditorError.unsupported("方块调色板条目过多")
            }
            paletteIndex = UInt16(palette.count)
            palette.append(state)
            lookup[key] = paletteIndex
        }
        guard indices[index] != paletteIndex else { return false }
        indices[index] = paletteIndex
        return true
    }

    func state(at index: Int) -> BedrockBlockState? {
        guard indices.indices.contains(index), Int(indices[index]) < palette.count else { return nil }
        return palette[Int(indices[index])]
    }

    var isEntirelyAir: Bool {
        indices.allSatisfy { index in
            Int(index) < palette.count && palette[Int(index)].isAir
        }
    }

    func persistentStorage() throws -> SubChunkStorage {
        SubChunkStorage(bitsPerBlock: try Self.bitsRequired(paletteCount: palette.count), palette: palette, indices: indices)
    }

    private static func key(for state: BedrockBlockState) throws -> Data {
        if let nbt = state.nbt {
            var data = Data([1])
            data.append(try BedrockNBTCodec.encode(NBTDocument(rootName: "", root: nbt), encoding: .littleEndian))
            return data
        }
        var data = Data([0])
        data.appendLE(state.legacyID ?? 0)
        data.append(state.legacyData ?? 0)
        return data
    }

    private static func bitsRequired(paletteCount: Int) throws -> Int {
        guard paletteCount > 0 else { throw MCBEEditorError.malformedData("方块调色板不能为空") }
        if paletteCount == 1 { return 0 }
        let needed = Int(ceil(log2(Double(paletteCount))))
        for allowed in [1, 2, 3, 4, 5, 6, 8, 16] where allowed >= needed { return allowed }
        throw MCBEEditorError.unsupported("方块调色板条目过多")
    }
}

private struct MutableCommandSubChunk {
    let version: UInt8
    let yIndex: Int8?
    var storages: [MutableCommandStorage]
    let trailingData: Data
    let fallbackAir: BedrockBlockState

    init(_ subChunk: BedrockSubChunk) throws {
        self.version = subChunk.version
        self.yIndex = subChunk.yIndex
        self.storages = try subChunk.storages.map(MutableCommandStorage.init)
        self.trailingData = subChunk.trailingData
        let paletteVersion = subChunk.storages.flatMap(\.palette).compactMap(\.paletteVersion).first
        self.fallbackAir = subChunk.storages.flatMap(\.palette).first(where: { $0.isAir }) ?? .editableAir(version: paletteVersion)
    }

    static func emptyModern(y: Int8, air: BedrockBlockState, subChunkVersion: UInt8) throws -> MutableCommandSubChunk {
        let storage = SubChunkStorage(bitsPerBlock: 0, palette: [air], indices: Array(repeating: 0, count: 4096))
        let persistentVersion: UInt8 = [UInt8(1), 8, 9].contains(subChunkVersion) ? subChunkVersion : 9
        return try MutableCommandSubChunk(BedrockSubChunk(version: persistentVersion, yIndex: y, storages: [storage], trailingData: Data()))
    }

    static func emptyLegacy(y: Int8, subChunkVersion: UInt8) throws -> MutableCommandSubChunk {
        let persistentVersion: UInt8 = [UInt8(0), 2, 3, 4, 5, 6, 7].contains(subChunkVersion) ? subChunkVersion : 7
        return try MutableCommandSubChunk(try BedrockSubChunk.emptyLegacy(version: persistentVersion, yIndex: y))
    }

    var isLegacy: Bool { [UInt8(0), 2, 3, 4, 5, 6, 7].contains(version) }
    var paletteVersion: Int32? { storages.flatMap(\.palette).compactMap(\.paletteVersion).first }
    var supportsStructuredStorageCommands: Bool { [UInt8(0), 1, 2, 3, 4, 5, 6, 7, 8, 9].contains(version) }

    func allStates(linearIndex: Int) -> [BedrockBlockState] {
        if storages.isEmpty { return [fallbackAir] }
        return storages.map { $0.state(at: linearIndex) ?? fallbackAir }
    }

    func state(layer: Int, linearIndex: Int) -> BedrockBlockState {
        guard storages.indices.contains(layer), let state = storages[layer].state(at: linearIndex) else { return fallbackAir }
        return state
    }

    mutating func setState(
        _ state: BedrockBlockState,
        layer: Int,
        linearIndex: Int,
        trimTrailingAir: Bool = true
    ) throws -> Bool {
        guard (0..<Int(UInt8.max)).contains(layer) else {
            throw MCBEEditorError.malformedData("storage 层数必须为 0…254；持久化格式最多 255 层")
        }
        guard supportsStructuredStorageCommands else {
            throw MCBEEditorError.unsupported("SubChunk v\(version) 不能进行结构化 storage 编辑")
        }
        if isLegacy {
            guard layer <= 1 else {
                throw MCBEEditorError.unsupported("旧版数字 ID SubChunk 只支持 layer0 和 0x34 layer1")
            }
            guard state.nbt == nil, state.legacyID != nil else {
                throw MCBEEditorError.unsupported("不能把现代方块状态写入旧版数字 ID SubChunk")
            }
        } else if state.nbt == nil {
            throw MCBEEditorError.unsupported("不能把旧版数字 ID 方块写入现代 SubChunk")
        }
        if trimTrailingAir, layer > 0, storages.count <= layer, state.isAir { return false }
        let originalStorageCount = storages.count
        while storages.count <= layer {
            guard storages.count < Int(UInt8.max) else {
                throw MCBEEditorError.unsupported("SubChunk 已达到 255 个 storage 的持久化上限")
            }
            let air = isLegacy
                ? BedrockBlockState(nbt: nil, legacyID: 0, legacyData: 0)
                : fallbackAir
            let storage = SubChunkStorage(bitsPerBlock: 0, palette: [air], indices: Array(repeating: 0, count: 4096))
            storages.append(try MutableCommandStorage(storage))
        }
        let changed = try storages[layer].set(state, at: linearIndex) || storages.count != originalStorageCount
        if changed, trimTrailingAir, layer == storages.count - 1 {
            while storages.count > 1, storages.last?.isEntirelyAir == true {
                storages.removeLast()
            }
        }
        return changed
    }

    mutating func deleteStorage(at layer: Int) throws {
        guard storages.indices.contains(layer) else {
            throw MCBEEditorError.unsupported("storage\(layer) 不存在")
        }
        storages.remove(at: layer)
        if storages.isEmpty {
            let storage = SubChunkStorage(bitsPerBlock: 0, palette: [fallbackAir], indices: Array(repeating: 0, count: 4096))
            storages.append(try MutableCommandStorage(storage))
        }
        while storages.count > 1, storages.last?.isEntirelyAir == true {
            storages.removeLast()
        }
    }

    mutating func clearStorages(keepingThrough layer: Int) -> Bool {
        guard !storages.isEmpty else { return false }
        let keepCount = min(storages.count, layer >= Int(UInt8.max) ? storages.count : layer + 1)
        guard storages.count > keepCount else { return false }
        storages.removeSubrange(keepCount..<storages.count)
        return true
    }

    func persistentSubChunk() throws -> BedrockSubChunk {
        let outputVersion: UInt8 = version == 1 && storages.count > 1 ? 8 : version
        return BedrockSubChunk(
            version: outputVersion,
            yIndex: yIndex,
            storages: try storages.map { try $0.persistentStorage() },
            trailingData: trailingData
        )
    }
}
