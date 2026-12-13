# Kujirage Dictionaries for Jellyfin

## Install from the Jellyfin dashboard

1. Open **Dashboard → Plugins → Repositories** and add a repository named **Kujirage**. Paste this URL and save.

   ```text
   https://raw.githubusercontent.com/bpwhelan/Kujirage/main/jellyfin/manifest.json
   ```

2. Open the plugin **Catalog**, select **Kujirage Dictionaries** and choose **Install**. If you previously copied the plugin by hand, select the newer catalog version and install it once.
3. Restart Jellyfin. Future versions are available through Jellyfin’s **Update Plugins** scheduled task. Restart Jellyfin after an update to load the new version.

The same repository supports Jellyfin 10.11.x and 12.x on x64 Windows and Linux, including Linux containers with glibc 2.38 or newer. Jellyfin selects the compatible package.

On first startup the plugin downloads and indexes Jitendex, Bee’s Ultimate Grammar Dictionary and Jiten frequency ranks. The indexes live under Jellyfin’s data directory in `kujirage-dictionaries`. Android TV uses Jellyfin dictionaries by default; on phones, tablets and Windows, turn on **Use Jellyfin dictionaries** under **Settings → Kujirage**. In this mode, the app uses the Jellyfin login and connection for the current video.

## Change dictionaries

Open **Dashboard → Plugins → Kujirage Dictionaries**. Enter one Yomitan ZIP URL or absolute server file path per line. Put your preferred term dictionary first. Frequency and pitch dictionaries enrich matching entries. Remove a line to disable a source. For Docker, use a path visible inside the container. Save and restart Jellyfin.

A local ZIP is reindexed when its contents change. A URL is downloaded once per address. To update a remote dictionary, use its new versioned release URL or download the new ZIP to a configured local path. An unsuccessful import is reported in the Jellyfin log and retried on restart. Original local ZIPs stay in place.

## Build the packages

Use Python 3, .NET SDK 10, CMake 3.31 or later and a C++23 compiler. On Windows use Visual Studio 2022 with the Desktop C++ workload. On Linux use a recent GCC (tested with GCC 15) and build for the server’s architecture and glibc version.

From the Kujirage repository root, run the following commands.

```sh
git submodule update --init --recursive native/hoshidicts
python jellyfin/package.py
```

The ZIPs are written to `build/kujirage-plugin/`. Both packages include the native engine built on that host. The engine uses the pinned [hoshidicts submodule](../native/hoshidicts).

## Publish a catalog update

Increase the assembly versions in `Kujirage.csproj`. Keep the 10.11 builds on the 1.x line and the 12 builds on 2.x so Jellyfin prefers the correct build when the server upgrades. Build the Linux x64 and Windows x64 engines from the same source revision, then run the following command with their paths.

```sh
python jellyfin/package.py --catalog-tag TAG --linux-x64 /path/to/libkujirage_lookup.so --windows-x64 /path/to/kujirage_lookup.dll --output build/kujirage-catalog
```

Copy the generated `manifest.json` to `jellyfin/manifest.json` and commit it. Tag that commit and publish the two generated ZIPs on its GitHub release with `--latest=false` so the Android updater keeps finding the app release. Push the manifest to `main` once both downloads are live. The manifest checksums correspond to the exact ZIPs from that build.
