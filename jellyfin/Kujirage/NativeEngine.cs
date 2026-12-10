using System.Runtime.InteropServices;
using System.Text.Json;

namespace Kujirage;

internal static class NativeEngine
{
    private const string Library = "kujirage_lookup";

    static NativeEngine()
    {
        NativeLibrary.SetDllImportResolver(typeof(NativeEngine).Assembly, (name, assembly, _) =>
        {
            if (name != Library) return IntPtr.Zero;
            // Jellyfin scans *.dll recursively for managed assemblies.
            string platform = OperatingSystem.IsWindows() ? "windows" :
                OperatingSystem.IsLinux() ? "linux" : throw new PlatformNotSupportedException();
            string cpu = RuntimeInformation.ProcessArchitecture.ToString().ToLowerInvariant();
            return NativeLibrary.Load(Path.Combine(Path.GetDirectoryName(assembly.Location)!, "native",
                $"{platform}-{cpu}", Library + ".native"));
        });
    }

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr kujirage_import([MarshalAs(UnmanagedType.LPUTF8Str)] string archive,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string staging);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr kujirage_load([MarshalAs(UnmanagedType.LPUTF8Str)] string dictionaries);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr kujirage_find([MarshalAs(UnmanagedType.LPUTF8Str)] string suffix);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void kujirage_free(IntPtr result);

    private static JsonElement Read(IntPtr ptr)
    {
        if (ptr == IntPtr.Zero) throw new OutOfMemoryException();
        try
        {
            using var json = JsonDocument.Parse(Marshal.PtrToStringUTF8(ptr)!);
            var root = json.RootElement;
            if (root.ValueKind == JsonValueKind.Object && root.TryGetProperty("error", out var error))
                throw new InvalidDataException(error.GetString());
            return root.Clone();
        }
        finally { kujirage_free(ptr); }
    }

    internal static string Import(string zip, string staging) => Read(kujirage_import(zip, staging)).GetString()!;
    internal static void Load(IEnumerable<DictionaryIndex> indexes) =>
        Read(kujirage_load(JsonSerializer.Serialize(indexes.Select(d => new object[] { d.Path, d.Kinds }))));
    internal static string[][] Find(string suffix) => Read(kujirage_find(suffix)).Deserialize<string[][]>()!;
}
