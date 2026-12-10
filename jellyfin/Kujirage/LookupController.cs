using System.Text.Json.Serialization;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Kujirage;

public sealed record LookupRequest(string Sentence, int[] Offsets, string? Dictionary = null);
public sealed record Token([property: JsonPropertyName("start")] int Start,
    [property: JsonPropertyName("pages")] List<string[]> Pages);

[ApiController, Authorize, Route("Kujirage")]
public sealed class LookupController(DictionaryCatalog catalog) : ControllerBase
{
    [HttpPost("Lookup"), RequestSizeLimit(64 * 1024)]
    public ActionResult<List<Token>> Lookup([FromBody] LookupRequest request, CancellationToken ct)
    {
        var sentence = request.Sentence;
        if (string.IsNullOrEmpty(sentence) || sentence.Length > 4096 || request.Offsets is not { Length: > 0 and <= 256 })
            return BadRequest();
        if (request.Dictionary != null && request.Offsets.Length != 1) return BadRequest();

        var last = -1;
        foreach (var at in request.Offsets)
        {
            if (at <= last || at >= sentence.Length || char.IsLowSurrogate(sentence[at])) return BadRequest();
            last = at;
        }

        var state = catalog.Current;
        if (state.Order.Length == 0) return StatusCode(StatusCodes.Status503ServiceUnavailable, state.Message);
        var tokens = new List<Token>();
        int covered = 0;
        foreach (var at in request.Offsets)
        {
            ct.ThrowIfCancellationRequested();
            if (at < covered) continue;
            // Hoshidicts scans 16 Unicode scalars and consults the following scalar.
            int end = at;
            for (int i = 0; i < 17 && end < sentence.Length; i++)
                end += char.IsSurrogatePair(sentence, end) ? 2 : 1;
            var hits = NativeEngine.Find(sentence[at..end]);
            var pages = new List<string[]>();
            if (hits.Length != 0)
            {
                var longest = hits[0][0];
                var groups = hits.TakeWhile(row => row[0] == longest).ToLookup(row => row[3]);
                foreach (var dict in state.Order)
                {
                    if (request.Dictionary != null && dict != request.Dictionary) continue;
                    var rows = groups[dict];
                    var head = rows.FirstOrDefault();
                    if (head == null) continue;
                    var meanings = rows.Where(r => r[1] == head[1] && r[2] == head[2])
                        .Select(r => Glossary.PlainText(r[4])).Where(s => s.Length > 0).Distinct();
                    head[4] = string.Join("\n", meanings);
                    if (head[4].Length == 0) continue;
                    // Empty meaning on the wire denotes an available long page.
                    // Fetching a single named dictionary always returns its complete text.
                    if (request.Dictionary == null && head[4].Length > 4096) head[4] = "";
                    pages.Add(head);
                }
                if (pages.Count != 0) covered = at + longest.Length;
            }
            tokens.Add(new(at, pages));
        }
        return tokens;
    }
}
