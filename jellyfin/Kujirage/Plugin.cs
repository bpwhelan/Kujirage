using MediaBrowser.Common.Configuration;
using MediaBrowser.Common.Plugins;
using MediaBrowser.Controller;
using MediaBrowser.Controller.Plugins;
using MediaBrowser.Model.Plugins;
using MediaBrowser.Model.Serialization;
using Microsoft.Extensions.DependencyInjection;

namespace Kujirage;

public sealed class PluginConfiguration : BasePluginConfiguration
{
    // One ZIP URL or absolute server path per line, highest priority first.
    public string Sources { get; set; } = string.Join("\n",
        "https://github.com/stephenmk/stephenmk.github.io/releases/latest/download/jitendex-yomitan.zip",
        "https://github.com/bee-san/bees-ultimate-grammar-dictionary/releases/latest/download/bees-ultimate-grammar-dictionary.zip",
        "https://api.jiten.moe/api/frequency-list/download?downloadType=yomitan");
}

public sealed class Plugin : BasePlugin<PluginConfiguration>, IHasWebPages
{
    public Plugin(IApplicationPaths paths, IXmlSerializer serializer) : base(paths, serializer) => Instance = this;
    internal static Plugin Instance { get; private set; } = null!;
    public override string Name => "Kujirage Dictionaries";
    public override Guid Id => Guid.Parse("c7135e93-e912-4ec6-9ac9-10ba1c5f103a");
    public override string Description => "Japanese subtitle dictionaries for Kujirage clients.";
    public IEnumerable<PluginPageInfo> GetPages() =>
        [new() { Name = "kujirageDictionaries", EmbeddedResourcePath = "Kujirage.config.html" }];
}

public sealed class Registration : IPluginServiceRegistrator
{
    public void RegisterServices(IServiceCollection services, IServerApplicationHost applicationHost)
    {
        services.AddSingleton<DictionaryCatalog>();
        services.AddHostedService(provider => provider.GetRequiredService<DictionaryCatalog>());
    }
}
