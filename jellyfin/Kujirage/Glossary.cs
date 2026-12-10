using System.Text.Json;
using System.Text.RegularExpressions;

namespace Kujirage;

internal static class Glossary
{
    public static string PlainText(string raw)
    {
        try
        {
            using var doc = JsonDocument.Parse(raw);
            var root = doc.RootElement;
            var text = root.ValueKind == JsonValueKind.Array
                ? string.Join("\n", root.EnumerateArray().Select(Render)) : Render(root);
            return Regex.Replace(text, @"\n[ \t]*\n+", "\n").Trim();
        }
        catch (JsonException) { return raw.Trim(); }
    }

    private static string Render(JsonElement node)
    {
        if (node.ValueKind == JsonValueKind.String) return node.GetString()!;
        if (node.ValueKind == JsonValueKind.Array) return string.Concat(node.EnumerateArray().Select(Render));
        if (node.ValueKind != JsonValueKind.Object) return "";
        static string? Field(JsonElement obj, string name) => obj.ValueKind == JsonValueKind.Object
            && obj.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
        node.TryGetProperty("data", out var data);
        var content = Field(data, "content");
        if (content is "extra-info" or "forms") return "";
        var body = node.TryGetProperty("content", out var child) ? Render(child) : "";
        return content switch
        {
            "sense" or "sense-group" => "\n" + body.Trim() + "\n",
            "glossary" => body.Trim().TrimStart('•', ' ').Replace("\n• ", ", ") + "\n",
            _ => Field(node, "tag") switch
            {
                "li" => "\n• " + body.Trim(),
                "br" => "\n",
                "div" or "p" or "ul" or "ol" or "tr" => "\n" + body + "\n",
                "img" => Field(node, "alt") ?? Field(node, "description") ?? "",
                "rt" or "rp" => "",
                "span" when Field(data, "class") == "tag" => "[" + body + "] ",
                _ => body,
            }
        };
    }
}
