#!/usr/bin/env python3
"""Compile both production catalogs and check the independently audited snapshot.

This also exercises Chinese search and the entity scanner's numeric ID bridge,
so a translated reference cannot silently diverge from the command consumers.
The upstream evidence and legacy group descriptions are in Docs/CatalogSync.
"""
from pathlib import Path
import hashlib
import json
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
REFERENCE = ROOT / "Docs/CatalogSync/catalog-reference.json"
MAP_COLORS = REFERENCE.parent / "Drop4/Upstream/block-map-colors.json"
BLOCK_REGISTRY = MAP_COLORS.with_name("mojang-blocks.json")


def verify_upstream():
    """Catch an incorrect ID copied into both implementation and review snapshot."""
    reference = json.loads(REFERENCE.read_text())
    directory = REFERENCE.parent / "Upstream"
    sources = json.loads((REFERENCE.parent / "sources.json").read_text())
    for source in sources["files"]:
        path = directory / Path(source["path"]).name
        if path.exists():
            assert hashlib.sha256(path.read_bytes()).hexdigest() == source["sha256"], str(path)
    entity_ids = json.loads((directory / "entity-ids.json").read_text())
    drop = REFERENCE.parent / "Drop4"
    supplement = json.loads((drop / "sources.json").read_text())
    for source in supplement["files"]:
        path = drop / source["path"]
        assert hashlib.sha256(path.read_bytes()).hexdigest() == source["sha256"], str(path)
    actors = json.loads((drop / "Upstream/actor-type-additions.json").read_text())["entries"]
    assert all(row["shortId"] == (row["fullId"] & 255) for row in actors), "protocol full/short actor IDs"
    assert {r["identifier"]: r["id"] for r in reference["entities"]} == {
        r["identifier"]: r["shortId"] for r in entity_ids + actors
    }, "entity IDs differ from the factual Microsoft document rows"
    biomes = json.loads((drop / "Upstream/mojang-biomes.json").read_text())["data_items"]
    assert {r["identifier"]: r["id"] for r in reference["biomes"]} == {
        r["name"]: r["id"] for r in biomes
    }, "biome IDs differ from Mojang metadata"
    for category, filename in [("entities", "mojang-entities.json"),
                               ("statusEffects", "mojang-effects.json"),
                               ("enchantments", "mojang-enchantments.json")]:
        upstream = json.loads((drop / "Upstream" / filename).read_text())["data_items"]
        known = {r["identifier"].removeprefix("minecraft:") for r in reference[category]}
        assert {r.get("value", r["name"]).removeprefix("minecraft:") for r in upstream} <= known, category
    additions = json.loads((drop / "additions.json").read_text())
    blocks = {row["name"]: row["raw_id"] for row in json.loads(BLOCK_REGISTRY.read_text())["data_items"]}
    assert all(blocks[row["identifier"]] == row["id"] for row in additions["modernBlocks"]), "documented modern block IDs differ from Mojang metadata"
    freezing = json.loads((drop / "Upstream/freezing-id.json").read_text())["entry"]
    assert freezing == {"id": 38, "identifier": "freezing", "displayName": "冰冻"}
    assert freezing in reference["statusEffects"], "freezing numeric ID differs from the Bedrock factual row"
    items = {row["name"]: row["raw_id"] for row in json.loads((drop / "Upstream/mojang-items.json").read_text())["data_items"]}
    assert all(items[row["identifier"]] == row["id"] for row in additions["items"]), "documented item IDs differ from Mojang metadata"
    for category, module in [("modernBlocks", "blocks"), ("items", "items"), ("entities", "entities"),
                              ("statusEffects", "effects"), ("biomes", "biomes"), ("enchantments", "enchantments")]:
        filename = f"mojang-{module}.json"
        def names(path):
            return {row["name"].removeprefix("minecraft:") for row in json.loads(path.read_text())["data_items"]}
        added = names(drop / "Upstream" / filename) - names(directory / filename)
        expected = {row["identifier"].removeprefix("minecraft:") for row in additions[category]}
        assert added == expected, f"{module} upstream difference: {added ^ expected}"
    assert [row["id"] for row in reference["legacyBlocks"]] == list(range(256))
    potion_types = json.loads((drop / "Upstream/mojang-potion-effects.json").read_text())["data_items"]
    assert {"minecraft:freezing", "minecraft:long_freezing"} <= {row["name"] for row in potion_types}
    variants = {(r["identifier"], r["id"], r["auxiliaryValue"]) for r in additions["itemVariants"]}
    assert variants == {
        ("minecraft:" + base, items["minecraft:" + base], aux)
        for base in ("arrow", "potion", "splash_potion", "lingering_potion")
        for aux in ((48, 49) if base == "arrow" else (47, 48))
    }
    block_names = {r["identifier"] for r in additions["modernBlocks"]}
    colors = json.loads(MAP_COLORS.read_text())["blocks"]
    assert {r["identifier"] for r in colors} == block_names - {"minecraft:" + n for n in ("ice_crystal", "icicle", "brittle_ice")}
    for filename in ("WorldListViewController.swift", "WorldToolsViewController.swift"):
        menu = (ROOT / "Sources/UI" / filename).read_text()
        assert "entries: BedrockLegacyBlockCatalog.blocks" in menu and "物品ID（至深寒意）" not in menu
    desktop = (ROOT / "Windows/MCBEEditor.Desktop/WorldToolsWindows.cs").read_text()
    assert "=> BedrockDataValueCatalog.LegacyBlocks," in desktop and "物品 ID（至深寒意）" not in desktop
    print("Verified pinned registry evidence and five-category menus with legacy block IDs 0–255.")


def run(*args):
    subprocess.run(args, check=True)


verify_upstream()
with tempfile.TemporaryDirectory(prefix="mcbe-catalog-sync-") as temporary:
    work = Path(temporary)
    vanilla_names = [row["name"] for row in json.loads(BLOCK_REGISTRY.read_text())["data_items"]]
    legacy = json.loads(REFERENCE.read_text())["legacyBlocks"]
    color_cases = vanilla_names + [
        f'{row["identifier"]}\t{row["id"]}\t{meta}' for row in legacy for meta in range(16)
    ]
    cases_path = work / "block-colors.tsv"
    cases_path.write_text("\n".join(color_cases) + "\n")
    (work / "Catalog.csproj").write_text(f'''<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net10.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings><Nullable>enable</Nullable></PropertyGroup>
  <ItemGroup><ProjectReference Include="{ROOT / 'Windows/MCBEEditor.Core/MCBEEditor.Core.csproj'}" /></ItemGroup>
</Project>
''')
    (work / "Program.cs").write_text(r'''
using System.Text.Json;
using MCBEEditor.Core.Chunk;
using MCBEEditor.Core.World;
using MCBEEditor.Core.Entity;
var reference = JsonDocument.Parse(File.ReadAllText(args[0])).RootElement;
var categories = new Dictionary<string, IReadOnlyList<BedrockDataValueEntry>> {
    ["entities"] = BedrockDataValueCatalog.Entities,
    ["statusEffects"] = BedrockDataValueCatalog.StatusEffects,
    ["biomes"] = BedrockDataValueCatalog.Biomes,
    ["enchantments"] = BedrockDataValueCatalog.Enchantments,
    ["legacyBlocks"] = BedrockDataValueCatalog.LegacyBlocks,
};
foreach (var pair in categories)
{
    var expected = reference.GetProperty(pair.Key);
    if (expected.GetArrayLength() != pair.Value.Count) throw new Exception(pair.Key + " count mismatch");
    foreach (var row in expected.EnumerateArray())
    {
        var id = row.GetProperty("id").GetInt32();
        var entry = pair.Value.Single(e => e.Id == id);
        if (entry.Identifier != row.GetProperty("identifier").GetString()
            || entry.DisplayName != row.GetProperty("displayName").GetString())
            throw new Exception($"{pair.Key} {id}: catalog differs from audited reference");
        if (pair.Key == "entities" && (BedrockEntityCatalog.IdentifierForNumericId(id) != entry.Identifier
            || BedrockEntityCatalog.NumericIdForIdentifier(entry.Identifier) != id))
            throw new Exception($"entity scanner numeric bridge differs at {id}");
    }
}
if (!BedrockDataValueCatalog.Search(BedrockDataValueCatalog.LegacyBlocks, "强化玻璃").Any(e => e.Id == 253)
    || !BedrockDataValueCatalog.Search(BedrockDataValueCatalog.Entities, "非玩家角色").Any(e => e.Id == 51))
    throw new Exception("Chinese catalog search missed a translated entry");
if (BedrockDataValueCatalog.Search(BedrockDataValueCatalog.LegacyBlocks, "0xFF").Single().Id != 255
    || BedrockDataValueCatalog.Search(BedrockDataValueCatalog.LegacyBlocks, "冰晶").Count != 0)
    throw new Exception("Legacy block search");
foreach (var row in JsonDocument.Parse(File.ReadAllText(args[1])).RootElement.GetProperty("blocks").EnumerateArray())
{
    var name = row.GetProperty("identifier").GetString()!;
    var rgb = Convert.ToUInt32(row.GetProperty("mapColor").GetString()![1..], 16);
    if (BedrockBlockMapColorCatalog.RgbHex(name) != rgb) throw new Exception("vanilla map color: " + name);
}
File.WriteAllLines(args[3], File.ReadLines(args[2]).Select(line =>
{
    var fields = line.Split('\t');
    var color = fields.Length == 1
        ? BedrockBlockMapColorCatalog.RgbHex(fields[0])
        : BedrockBlockMapColorCatalog.RgbHex(fields[0], ushort.Parse(fields[1]), byte.Parse(fields[2]));
    return color?.ToString("X6") ?? "-";
}));
Console.WriteLine($"C#: {categories.Values.Sum(rows => rows.Count)} audited ID/name rows, entity bridge and Chinese searches passed.");
''')
    dotnet = shutil.which("dotnet") or "dotnet"
    run(dotnet, "build", str(work / "Catalog.csproj"), "-m:1",
        "-p:BuildInParallel=false", "-p:UseSharedCompilation=false", "--nologo", "-v:q")
    managed_colors = work / "managed-colors.txt"
    run(dotnet, str(work / "bin/Debug/net10.0/Catalog.dll"), str(REFERENCE), str(MAP_COLORS), str(cases_path), str(managed_colors))

    (work / "Catalog.swift").write_text(r'''
import Foundation
struct UIColor {
    let red: CGFloat, green: CGFloat, blue: CGFloat
    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = red; self.green = green; self.blue = blue
    }
    init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat, alpha: CGFloat) {
        fatalError("known biome color test unexpectedly took unknown-ID path")
    }
}
@main struct CatalogTest {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let reference = try JSONSerialization.jsonObject(with: data) as! [String: [[String: Any]]]
        let categories: [String: [BedrockDataValueEntry]] = [
            "entities": BedrockDataValueCatalog.entities,
            "statusEffects": BedrockDataValueCatalog.statusEffects,
            "biomes": BedrockDataValueCatalog.biomes,
            "enchantments": BedrockDataValueCatalog.enchantments,
            "legacyBlocks": BedrockLegacyBlockCatalog.blocks,
        ]
        for (name, entries) in categories {
            let expected = reference[name]!
            precondition(expected.count == entries.count, "\(name) count mismatch")
            for row in expected {
                let id = row["id"] as! Int
                let entry = entries.first { $0.id == id }!
                precondition(entry.identifier == row["identifier"] as! String
                    && entry.displayName == row["displayName"] as! String,
                    "\(name) \(id): catalog differs from audited reference")
                if name == "entities" {
                    precondition(BedrockDataValueCatalog.entityIdentifier(forRawValue: String(id)) == entry.identifier)
                }
            }
        }
        precondition(BedrockDataValueCatalog.search(BedrockLegacyBlockCatalog.blocks, query: "强化玻璃").contains { $0.id == 253 })
        precondition(BedrockDataValueCatalog.search(BedrockDataValueCatalog.entities, query: "非玩家角色").contains { $0.id == 51 })
        precondition(BedrockDataValueCatalog.search(BedrockLegacyBlockCatalog.blocks, query: "0xFF").map { $0.id } == [255])
        precondition(BedrockDataValueCatalog.search(BedrockLegacyBlockCatalog.blocks, query: "冰晶").isEmpty)
        let colors = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        let palette = try JSONSerialization.jsonObject(with: colors) as! [String: Any]
        for row in palette["blocks"] as! [[String: String]] {
            let rgb = UInt32(row["mapColor"]!.dropFirst(), radix: 16)!
            precondition(BedrockBlockMapColorCatalog.rgbHex(for: row["identifier"]!) == rgb, row["identifier"]!)
        }
        let cases = try String(contentsOfFile: CommandLine.arguments[3], encoding: .utf8)
        let output = cases.split(separator: "\n").map { line in
            let fields = line.split(separator: "\t")
            let color = BedrockBlockMapColorCatalog.rgbHex(
                for: String(fields[0]), legacyID: fields.count == 1 ? nil : UInt16(fields[1]),
                legacyData: fields.count == 1 ? nil : UInt8(fields[2]))
            return color.map { String(format: "%06X", $0) } ?? "-"
        }
        try output.joined(separator: "\n").write(toFile: CommandLine.arguments[4], atomically: true, encoding: .utf8)
        let color = BedrockBiomeCatalog.color(for: 196)
        precondition(Int((color.red * 255).rounded()) == 154 && Int((color.green * 255).rounded()) == 187
            && Int((color.blue * 255).rounded()) == 221, "ice cave color parity")
        print("Swift: \(categories.values.reduce(0) { $0 + $1.count }) audited ID/name rows, numeric lookup, biome color and Chinese searches passed.")
    }
}
''')
    executable = work / "catalog-test"
    # Only the UIKit scalar-color boundary is substituted; execute the production
    # biome classification and color calculations unchanged.
    biome_source = work / "BiomeCatalog.swift"
    biome_source.write_text((ROOT / "Sources/Chunk/BedrockBiomeCatalog.swift").read_text().replace("import UIKit", "import Foundation", 1))
    run(shutil.which("swiftc") or "swiftc", "-o", str(executable), str(work / "Catalog.swift"),
        str(ROOT / "Sources/Support/BedrockDataValueCatalog.swift"),
        str(ROOT / "Sources/Support/BedrockLegacyBlockCatalog.swift"),
        str(ROOT / "Sources/Support/BedrockLegacyBlockStateConverter.swift"),
        str(ROOT / "Sources/Support/BedrockBlockIdentifier.swift"),
        str(ROOT / "Sources/Support/Errors.swift"),
        str(ROOT / "Sources/Support/Hex.swift"),
        str(ROOT / "Sources/NBT/NBTTypes.swift"),
        str(ROOT / "Sources/NBT/NBTJSONCodec.swift"),
        str(ROOT / "Sources/NBT/BinaryCursor.swift"),
        str(ROOT / "Sources/NBT/BedrockNBTCodec.swift"),
        str(ROOT / "Sources/Chunk/BedrockBlockMapColorCatalog.swift"),
        str(ROOT / "Sources/Chunk/BedrockSubChunk.swift"), str(biome_source))
    swift_colors = work / "swift-colors.txt"
    run(str(executable), str(REFERENCE), str(MAP_COLORS), str(cases_path), str(swift_colors))
    swift_rows = swift_colors.read_text().splitlines()
    managed_rows = managed_colors.read_text().splitlines()
    assert len(swift_rows) == len(managed_rows) == len(color_cases)
    for case, swift_rgb, managed_rgb in zip(color_cases, swift_rows, managed_rows):
        assert swift_rgb == managed_rgb, f"Color differs for {case}: Swift {swift_rgb}, C# {managed_rgb}"
    assert "-" not in swift_rows[:len(vanilla_names)], "Known vanilla block still uses a hash color"
    print(f"Matched color lookup for {len(vanilla_names)} vanilla block names and {len(legacy) * 16} legacy ID/data combinations.")

print("Catalog synchronization checks passed.")
