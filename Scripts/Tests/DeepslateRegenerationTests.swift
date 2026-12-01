import Foundation

enum DeepslateRegenerationTests {
    static func run() throws {
        let session = WorldSession()
        let target = ChunkPosition(x: -2, z: 3, dimension: 0)
        func key(_ type: ChunkRecordType, _ y: Int8? = nil) -> Data {
            BedrockDBKey(position: target, recordType: type, subChunkIndex: y).encoded()
        }
        let air = BedrockBlockState.editableAir(version: 0x01120000)
        let water = BedrockBlockState(nbt: .compound([
            NBTNamedTag(name: "name", value: .string("minecraft:water")),
            NBTNamedTag(name: "states", value: .compound([])),
            NBTNamedTag(name: "version", value: .int(0x01120000))
        ]), legacyID: nil, legacyData: nil)
        let wet = SubChunkStorage.airFilled(with: water)
        let subChunk = BedrockSubChunk(version: 9, yIndex: 0,
            storages: [wet, .airFilled(with: air), wet], trailingData: Data([0x55]))
        try session.db.put(try subChunk.encodePersistent(), for: key(.subChunk, 0))
        let explicitNegative = BedrockRawChunkKey.prefixes(for: target)[0] + Data([0x2F, 0x80])
        try session.db.put(Data([9]), for: explicitNegative)
        try session.db.put(Data([9]), for: key(.subChunk, -1))
        try session.db.put(Data([4, 5]), for: key(.subChunk, 1))
        try session.db.put(Data([40]), for: key(.version))
        try session.db.put(Data([2, 0, 0, 0]), for: key(.finalizedState))
        try session.db.put(Data([5]), for: key(.data3D))
        try session.db.put(Data([6]), for: key(.blendingData))
        try session.db.put(Data([0]), for: key(.actorDigestVersion))
        let nether = ChunkPosition(x: target.x, z: target.z, dimension: 1)
        let netherKey = BedrockDBKey.subChunk(x: nether.x, z: nether.z, dimension: nether.dimension, index: -1)
        try session.db.put(Data([8]), for: netherKey)
        let neighborKey = BedrockDBKey.subChunk(x: -1, z: 3, dimension: 0, index: -1)
        try session.db.put(Data([8]), for: neighborKey)
        var digest = Data("digp".utf8)
        digest.appendLE(target.x)
        digest.appendLE(target.z)
        try session.db.put(Data([1, 2]), for: digest)
        func blockEntity(_ y: Int32) throws -> Data {
            try BedrockNBTCodec.encode(.init(rootName: "", root: .compound([
                .init(name: "x", value: .int(-30)),
                .init(name: "y", value: .int(y)),
                .init(name: "z", value: .int(50))
            ])))
        }
        let above = try blockEntity(1)
        try session.db.put(try blockEntity(-4) + blockEntity(0) + above, for: key(.blockEntity))
        let store = BedrockChunkStore(session: session)
        let targetSummary = try store.summary(at: target)
        let netherSummary = try store.summary(at: nether)
        precondition(targetSummary.canRegenerateDeepslate && !netherSummary.canRegenerateDeepslate)

        let command = try WorldCommandParser.parse("chunk regenerate deepslate -2 3")
        let result = try WorldCommandExecutor(session: session).execute(command)
        precondition(result.changedWorld)
        let values = session.db.values
        precondition(values[key(.subChunk, -1)] == nil && values[explicitNegative] == nil)
        precondition(values[key(.subChunk, 1)] == Data([4, 5]) && values[key(.blockEntity)] == above)
        precondition(values[netherKey] == Data([8]) && values[neighborKey] == Data([8]) && values[digest] == Data([1, 2]))
        precondition(values[key(.actorDigestVersion)] == Data([0]))
        precondition(values[key(.data3D)] == nil && values[key(.blendingData)] == nil)
        precondition(values[key(.finalizedState)] == Data([2, 0, 0, 0]) && values[key(.version)] == Data([22]))
        let floor = try BedrockSubChunk.decode(values[key(.subChunk, 0)]!, keyYIndex: 0)
        precondition(floor.trailingData == Data([0x55]) && floor.storages.count == 3)
        for x in 0..<16 {
            for z in 0..<16 {
                precondition(floor.storages[0].blockState(x: x, y: 0, z: z)?.name == "minecraft:bedrock")
                precondition(floor.storages[2].blockState(x: x, y: 0, z: z)?.isAir == true)
                precondition(floor.storages[0].blockState(x: x, y: 1, z: z)?.name == "minecraft:water")
                precondition(floor.storages[2].blockState(x: x, y: 1, z: z)?.name == "minecraft:water")
            }
        }
        for position in [target, nether] {
            do {
                _ = try store.regenerateDeepslate(position)
                preconditionFailure("ineligible chunk accepted")
            } catch { precondition(session.db.values == values) }
        }
        try session.db.put(Data([9]), for: key(.subChunk, -4))
        try session.db.put(Data([255]), for: key(.subChunk, 0))
        let damaged = session.db.values
        do {
            _ = try store.regenerateDeepslate(target)
            preconditionFailure("unknown floor format was overwritten")
        } catch { precondition(session.db.values == damaged) }
        try session.db.delete(key(.subChunk, 0))
        _ = try store.regenerateDeepslate(target)
        let created = try BedrockSubChunk.decode(session.db.values[key(.subChunk, 0)]!, keyYIndex: 0)
        precondition(created.storages[0].blockState(x: 15, y: 0, z: 15)?.name == "minecraft:bedrock")
        precondition(created.storages[0].blockState(x: 15, y: 1, z: 15)?.isAir == true)
        print("deepslate regeneration regression passed")
    }
}
