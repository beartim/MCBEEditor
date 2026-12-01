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
    blocks = {row["name"]: row["raw_id"] for row in json.loads((drop / "Upstream/mojang-blocks.json").read_text())["data_items"]}
    assert all(blocks[row["identifier"]] == row["id"] for row in reference["modernBlocks"]), "modern block IDs differ from Mojang metadata"
    freezing = json.loads((drop / "Upstream/freezing-id.json").read_text())["entry"]
    assert freezing == {"id": 38, "identifier": "freezing", "displayName": "冰冻"}
    assert freezing in reference["statusEffects"], "freezing numeric ID differs from the Bedrock factual row"
    items = {row["name"]: row["raw_id"] for row in json.loads((drop / "Upstream/mojang-items.json").read_text())["data_items"]}
    additions = json.loads((drop / "additions.json").read_text())
    assert all(items[row["identifier"]] == row["id"] for row in additions["items"]), "documented item IDs differ from Mojang metadata"
    for category, module in [("modernBlocks", "blocks"), ("items", "items"), ("entities", "entities"),
                              ("statusEffects", "effects"), ("biomes", "biomes"), ("enchantments", "enchantments")]:
        filename = f"mojang-{module}.json"
        def names(path):
            return {row["name"].removeprefix("minecraft:") for row in json.loads(path.read_text())["data_items"]}
        added = names(drop / "Upstream" / filename) - names(directory / filename)
        expected = {row["identifier"].removeprefix("minecraft:") for row in additions[category]}
        assert added == expected, f"{module} upstream difference: {added ^ expected}"
    assert reference["modernBlocks"] == additions["modernBlocks"]
    audited_items = sorted(additions["items"] + additions["itemVariants"], key=lambda r: (r["id"], r.get("auxiliaryValue", -1)))
    assert reference["deepFreezeItems"] == audited_items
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
        assert "entries: BedrockDataValueCatalog.blocks" in menu and "entries: BedrockDataValueCatalog.deepFreezeItems" in menu
        assert "entries: BedrockDataValueCatalog.modernBlocks" not in menu
    desktop = (ROOT / "Windows/MCBEEditor.Desktop/WorldToolsWindows.cs").read_text()
    assert "=> BedrockDataValueCatalog.Blocks," in desktop and "=> BedrockDataValueCatalog.DeepFreezeItems," in desktop
    print("Verified pinned upstream hashes and all six registry differences, 30 blocks, 28 new items and 8 item variants.")


def run(*args):
    subprocess.run(args, check=True)


verify_upstream()
with tempfile.TemporaryDirectory(prefix="mcbe-catalog-sync-") as temporary:
    work = Path(temporary)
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
    ["modernBlocks"] = BedrockDataValueCatalog.ModernBlocks,
    ["deepFreezeItems"] = BedrockDataValueCatalog.DeepFreezeItems,
};
foreach (var pair in categories)
{
    var expected = reference.GetProperty(pair.Key);
    if (expected.GetArrayLength() != pair.Value.Count) throw new Exception(pair.Key + " count mismatch");
    foreach (var row in expected.EnumerateArray())
    {
        var id = row.GetProperty("id").GetInt32();
        int? aux = row.TryGetProperty("auxiliaryValue", out var value) ? value.GetInt32() : null;
        var entry = pair.Value.Single(e => e.Id == id && e.AuxiliaryValue == aux);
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
if (BedrockDataValueCatalog.LegacyBlocks.Any(row => row.Id > 255)
    || !BedrockDataValueCatalog.Blocks.SequenceEqual(BedrockDataValueCatalog.LegacyBlocks.Concat(BedrockDataValueCatalog.ModernBlocks))
    || !BedrockDataValueCatalog.Search(BedrockDataValueCatalog.Blocks, "0x600").Any(row => row.Id == 1536)
    || !BedrockDataValueCatalog.Search(BedrockDataValueCatalog.Blocks, "冰晶").Any(row => row.Id == 1503))
    throw new Exception("combined block search / legacy conversion");
var items = BedrockDataValueCatalog.DeepFreezeItems;
foreach (var (query, id) in new[] { ("430:47", 430), ("303:49", 303), ("Flurry", 839), ("-1281", -1281), ("0xFFFFFAFF", -1281) })
    if (BedrockDataValueCatalog.Search(items, query).Single().Id != id) throw new Exception("item search: " + query);
foreach (var row in JsonDocument.Parse(File.ReadAllText(args[1])).RootElement.GetProperty("blocks").EnumerateArray())
{
    var name = row.GetProperty("identifier").GetString()!;
    var rgb = Convert.ToUInt32(row.GetProperty("mapColor").GetString()![1..], 16);
    if (BedrockBlockMapColorCatalog.RgbHex(name) != rgb) throw new Exception("vanilla map color: " + name);
}
Console.WriteLine($"C#: {categories.Values.Sum(rows => rows.Count)} audited ID/name rows, entity bridge and Chinese searches passed.");
''')
    dotnet = shutil.which("dotnet") or "dotnet"
    run(dotnet, "build", str(work / "Catalog.csproj"), "-m:1",
        "-p:BuildInParallel=false", "-p:UseSharedCompilation=false", "--nologo", "-v:q")
    run(dotnet, str(work / "bin/Debug/net10.0/Catalog.dll"), str(REFERENCE), str(MAP_COLORS))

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
            "modernBlocks": BedrockDataValueCatalog.modernBlocks,
            "deepFreezeItems": BedrockDataValueCatalog.deepFreezeItems,
        ]
        for (name, entries) in categories {
            let expected = reference[name]!
            precondition(expected.count == entries.count, "\(name) count mismatch")
            for row in expected {
                let id = row["id"] as! Int
                let aux = row["auxiliaryValue"] as? Int
                let entry = entries.first { $0.id == id && $0.auxiliaryValue == aux }!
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
        precondition(!BedrockLegacyBlockCatalog.blocks.contains { $0.id > 255 })
        precondition(BedrockDataValueCatalog.blocks == BedrockLegacyBlockCatalog.blocks + BedrockDataValueCatalog.modernBlocks)
        precondition(BedrockDataValueCatalog.search(BedrockDataValueCatalog.blocks, query: "0x600").contains { $0.id == 1536 })
        precondition(BedrockDataValueCatalog.search(BedrockDataValueCatalog.blocks, query: "冰晶").contains { $0.id == 1503 })
        for (query, id) in [("430:47", 430), ("303:49", 303), ("Flurry", 839), ("-1281", -1281), ("0xFFFFFAFF", -1281)] {
            precondition(BedrockDataValueCatalog.search(BedrockDataValueCatalog.deepFreezeItems, query: query).map { $0.id } == [id])
        }
        let colors = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        let palette = try JSONSerialization.jsonObject(with: colors) as! [String: Any]
        for row in palette["blocks"] as! [[String: String]] {
            let rgb = UInt32(row["mapColor"]!.dropFirst(), radix: 16)!
            precondition(BedrockBlockMapColorCatalog.rgbHex(for: row["identifier"]!) == rgb, row["identifier"]!)
        }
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
    run(str(executable), str(REFERENCE), str(MAP_COLORS))

print("Catalog synchronization checks passed.")
