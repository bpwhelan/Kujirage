# Kujirage Dictionaries for Jellyfin

Download the plugin ZIP for your Jellyfin version and server operating system from the [Kujirage releases](https://github.com/bpwhelan/Kujirage/releases). The prebuilt packages target x64. Linux packages for Kujirage 3.1.9 require glibc 2.38 or newer. Use the 10.11 package for Jellyfin 10.11.x and the 12 package for Jellyfin 12.x.

Extract the ZIP into a dedicated `Kujirage` folder inside Jellyfin’s plugins directory, then restart Jellyfin. The folder should contain `Jellyfin.Plugin.Kujirage.dll` and `native/kujirage_lookup.native`. For the official Docker image the destination is normally `/config/plugins/Kujirage`.

On first startup the plugin downloads and indexes Jitendex, Bee’s Ultimate Grammar Dictionary and Jiten frequency ranks. The indexes live under Jellyfin’s data directory in `kujirage-dictionaries`. Clients use their existing Jellyfin login and the server for the current video. Dictionary lookup requires a connection to that server.

## Change dictionaries

Open **Dashboard → Plugins → Kujirage Dictionaries**. Enter one Yomitan ZIP URL or absolute server file path per line. Put your preferred term dictionary first. Frequency and pitch dictionaries enrich matching entries. Remove a line to disable a source. For Docker, use a path visible inside the container. Save and restart Jellyfin.

A local ZIP is reindexed when its contents change. A URL is downloaded once per address. To update a remote dictionary, use its new versioned release URL or download the new ZIP to a configured local path. An unsuccessful import is reported in the Jellyfin log and retried on restart. Original local ZIPs stay in place.

## Build the packages

Use Python 3, .NET SDK 10, CMake 3.22.1 or later and a C++23 compiler. On Windows use Visual Studio 2022 with the Desktop C++ workload. On Linux use a recent GCC (tested with GCC 15) and build for the server’s architecture and glibc version.

From the Kujirage repository root, run the following commands.

```sh
git submodule update --init --recursive native/hoshidicts
python jellyfin/package.py
```

The ZIPs are written to `build/kujirage-plugin/`. Both packages include the native engine built on that host. The engine uses the pinned [hoshidicts submodule](../native/hoshidicts).
