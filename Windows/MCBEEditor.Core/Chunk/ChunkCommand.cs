namespace MCBEEditor.Core.Chunk;

public enum ChunkCommandKind
{
    Query,
    Empty,
    Regenerate,
    RegenerateDeepslate
}

public sealed record ChunkCommandRequest(ChunkCommandKind Kind, int? Dimension, int? X, int? Z)
{
    public bool IsDestructive => Kind is ChunkCommandKind.Empty or ChunkCommandKind.Regenerate or ChunkCommandKind.RegenerateDeepslate;
}

public static class ChunkCommandParser
{
    public const string Usage = "chunk\nchunk query [维度 [区块X 区块Z]]\nchunk empty 维度 区块X 区块Z\nchunk regenerate 维度 区块X 区块Z\nchunk regenerate deepslate 区块X 区块Z";

    public static ChunkCommandRequest Parse(string text, Func<string,int>? dimensionResolver = null)
    {
        if (string.IsNullOrWhiteSpace(text)) throw new InvalidDataException("命令不能为空");
        var parts = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (parts.Length == 1 && parts[0].Equals("chunk", StringComparison.OrdinalIgnoreCase))
            return new ChunkCommandRequest(ChunkCommandKind.Query, null, null, null);
        if (parts.Length < 2 || !parts[0].Equals("chunk", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException(" 当前只开放 chunk 命令。\n" + Usage);

        var action = parts[1].ToLowerInvariant();
        if (action == "query")
        {
            return parts.Length switch
            {
                2 => new ChunkCommandRequest(ChunkCommandKind.Query, null, null, null),
                3 => new ChunkCommandRequest(ChunkCommandKind.Query, ParseDimension(parts[2], dimensionResolver), null, null),
                5 => new ChunkCommandRequest(ChunkCommandKind.Query, ParseDimension(parts[2], dimensionResolver), ParseCoordinate(parts[3], "区块 X"), ParseCoordinate(parts[4], "区块 Z")),
                _ => throw new InvalidDataException("参数格式错误。\n" + Usage)
            };
        }

        if (action is "empty" or "regenerate")
        {
            if (parts.Length != 5) throw new InvalidDataException("参数格式错误。\n" + Usage);
            if (action == "regenerate" && parts[2].Equals("deepslate", StringComparison.OrdinalIgnoreCase))
                return new ChunkCommandRequest(ChunkCommandKind.RegenerateDeepslate, 0,
                    ParseCoordinate(parts[3], "区块 X"), ParseCoordinate(parts[4], "区块 Z"));
            return new ChunkCommandRequest(
                action == "empty" ? ChunkCommandKind.Empty : ChunkCommandKind.Regenerate,
                ParseDimension(parts[2], dimensionResolver),
                ParseCoordinate(parts[3], "区块 X"),
                ParseCoordinate(parts[4], "区块 Z"));
        }

        throw new InvalidDataException("不存在的 chunk 操作。\n" + Usage);
    }

    public static int ParseDimension(string text, Func<string,int>? dimensionResolver = null)
        => BlockCommandParser.ParseDimension(text,dimensionResolver);

    public static string DimensionName(int dimension) => dimension switch
    {
        0 => "overworld",
        1 => "nether",
        2 => "the_end",
        _ => dimension.ToString(System.Globalization.CultureInfo.InvariantCulture)
    };

    private static int ParseCoordinate(string text, string name)
        => int.TryParse(text, out var value)
            ? value
            : throw new InvalidDataException($"{name} 必须是 Int32 区块坐标：{text}");
}
