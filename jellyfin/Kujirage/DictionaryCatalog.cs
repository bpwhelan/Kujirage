using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MediaBrowser.Common.Configuration;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Kujirage;

internal sealed record DictionaryIndex(string Title, string Path, int Kinds)
{
    public static DictionaryIndex Open(string directory)
    {
        using var json = JsonDocument.Parse(File.ReadAllBytes(System.IO.Path.Combine(directory, "index.json")));
        var counts = json.RootElement.GetProperty("counts");
        bool Has(string group, string key) => counts.TryGetProperty(group, out var section)
            && section.TryGetProperty(key, out var value) && value.GetInt32() > 0;
        int kinds = (Has("terms", "total") ? 1 : 0) | (Has("termMeta", "freq") ? 2 : 0) | (Has("termMeta", "pitch") ? 4 : 0);
        if (kinds == 0) throw new InvalidDataException("Choose a term, frequency or pitch dictionary.");
        return new DictionaryIndex(System.IO.Path.GetFileName(directory), directory, kinds);
    }
}

public sealed class DictionaryCatalog(IApplicationPaths paths, ILogger<DictionaryCatalog> log) : BackgroundService
{
    private readonly string _root = Path.Combine(paths.DataPath, "kujirage-dictionaries");
    internal sealed record State(string[] Order, string Message);
    internal volatile State Current = new([], "Jellyfin is opening the subtitle dictionaries.");

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Yield();
        try
        {
            Directory.CreateDirectory(_root);
            foreach (var stale in Directory.GetDirectories(_root, ".import-*")) CleanUp(stale);
            var active = new List<DictionaryIndex>();
            var used = new HashSet<string>();
            using var http = new HttpClient { Timeout = TimeSpan.FromMinutes(10) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd("Kujirage-Dictionaries/1.0");
            var sources = Plugin.Instance.Configuration.Sources ?? "";
            bool failed = false;
            int sourceNumber = 0;
            foreach (var source in sources.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).Distinct())
            {
                sourceNumber++;
                stoppingToken.ThrowIfCancellationRequested();
                try
                {
                    var (key, dictionary) = await InstallAsync(source, http, stoppingToken);
                    if (active.Any(d => d.Title == dictionary.Title)) continue;
                    NativeEngine.Load(active.Append(dictionary));
                    active.Add(dictionary);
                    used.Add(key);
                    Current = new(active.Where(d => (d.Kinds & 1) != 0).Select(d => d.Title).ToArray(),
                        "Jellyfin is opening the subtitle dictionaries.");
                }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
                {
                    failed = true;
                    log.LogError(ex, "Could not open Kujirage dictionary source {Number}", sourceNumber);
                }
            }

            Current = Current with { Message = failed
                ? "A dictionary could not be opened. Check the Jellyfin server log."
                : "Add a Japanese term dictionary in the Kujirage plugin settings on Jellyfin." };
            if (!failed)
                foreach (var dir in Directory.GetDirectories(_root, "index-*"))
                    if (!used.Contains(Path.GetFileName(dir))) Directory.Delete(dir, true);
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
        catch (Exception ex)
        {
            log.LogError(ex, "Could not initialize Kujirage dictionaries");
            Current = Current with { Message = "Could not open dictionaries. Check the Jellyfin server log." };
        }
    }

    private void CleanUp(string staging)
    {
        try { Directory.Delete(staging, true); }
        catch (IOException ex) { log.LogWarning(ex, "Could not clean up dictionary staging directory {Path}", staging); }
    }

    private async Task<(string Key, DictionaryIndex Index)> InstallAsync(string source, HttpClient http, CancellationToken ct)
    {
        var local = Path.IsPathFullyQualified(source);
        if (!local && (!Uri.TryCreate(source, UriKind.Absolute, out var url) ||
            (url.Scheme != Uri.UriSchemeHttps && url.Scheme != Uri.UriSchemeHttp)))
            throw new InvalidDataException("Expected a URL or an absolute ZIP path.");

        // Versioned URLs are immutable; local replacements are detected by content.
        using var file = local ? File.OpenRead(source) : null;
        var hash = file == null ? SHA256.HashData(Encoding.UTF8.GetBytes(source)) : await SHA256.HashDataAsync(file, ct);
        string key = "index-" + Convert.ToHexString(hash);
        string final = Path.Combine(_root, key);
        if (!Directory.Exists(final))
        {
            string stage = Path.Combine(_root, ".import-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(stage);
            try
            {
                string zip = Path.Combine(stage, "archive.zip");
                if (file != null) file.Position = 0;
                using (var output = File.Create(zip))
                {
                    if (file != null) await file.CopyToAsync(output, ct);
                    else
                    {
                        using var input = await http.GetStreamAsync(source, ct);
                        await input.CopyToAsync(output, ct);
                    }
                }
                string indexes = Directory.CreateDirectory(Path.Combine(stage, "indexes")).FullName;
                var title = NativeEngine.Import(zip, indexes);
                DictionaryIndex.Open(Path.Combine(indexes, title));
                // Windows indexers can briefly hold a newly written blob open.
                for (int attempt = 0; ; attempt++)
                {
                    try { Directory.Move(indexes, final); break; }
                    catch (IOException) when (OperatingSystem.IsWindows() && attempt < 6)
                    {
                        await Task.Delay(TimeSpan.FromMilliseconds(100 << attempt), ct);
                    }
                }
            }
            finally { CleanUp(stage); }
        }
        return (key, DictionaryIndex.Open(Directory.GetDirectories(final).Single()));
    }
}
