"""Build Kujirage plugin ZIPs for one host or for the Jellyfin catalog."""
import argparse
import hashlib
import json
import platform
import subprocess
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote
from zipfile import ZIP_DEFLATED, ZipFile


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "jellyfin/Kujirage"


def package(target, framework, engines):
    dll = PROJECT / "bin/Release" / framework / "Jellyfin.Plugin.Kujirage.dll"
    with ZipFile(target, "w", ZIP_DEFLATED) as archive:
        archive.write(dll, dll.name)
        for rid, engine in engines.items():
            # Jellyfin treats every *.dll below the plugin directory as managed.
            archive.write(engine, f"native/{rid}/kujirage_lookup.native")
        hoshi = ROOT / "native/hoshidicts"
        archive.write(hoshi / "LICENSE", "licenses/hoshidicts/LICENSE")
        for notice in sorted((hoshi / "external").glob("*/*")):
            if notice.name.upper().split(".")[0] in ("LICENSE", "COPYING", "NOTICE") and notice.is_file():
                archive.write(notice, "licenses/" + notice.parent.name + "/" + notice.name)
    print(target)


def build_native(native_build):
    system = platform.system().lower()
    if system not in ("windows", "linux"):
        raise SystemExit("Build on the Windows or Linux system that will host Jellyfin.")
    subprocess.run(["cmake", "-S", str(ROOT / "native/lookup"), "-B", str(native_build),
                    "-DCMAKE_BUILD_TYPE=Release"], check=True)
    subprocess.run(["cmake", "--build", str(native_build), "--config", "Release",
                    "--target", "kujirage_lookup", "--parallel", "4"], check=True)
    name = "kujirage_lookup.dll" if system == "windows" else "libkujirage_lookup.so"
    engine = next(path for path in [native_build / "Release" / name, native_build / name] if path.is_file())
    cpu = platform.machine().lower()
    arch = {"amd64": "x64", "x86_64": "x64", "aarch64": "arm64"}.get(cpu, cpu)
    return {f"{system}-{arch}": engine}


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--native-build", type=Path, default=ROOT / "build/kujirage-native")
    cli.add_argument("--output", type=Path, default=ROOT / "build/kujirage-plugin")
    cli.add_argument("--catalog-tag", help="GitHub release tag for the two catalog ZIPs")
    cli.add_argument("--linux-x64", type=Path, help="Compiled x64 libkujirage_lookup.so")
    cli.add_argument("--windows-x64", type=Path, help="Compiled x64 kujirage_lookup.dll")
    args = cli.parse_args()
    if args.catalog_tag:
        if not (args.linux_x64 and args.windows_x64):
            cli.error("--catalog-tag requires --linux-x64 and --windows-x64")
        engines = {"linux-x64": args.linux_x64, "windows-x64": args.windows_x64}
    else:
        if args.linux_x64 or args.windows_x64:
            cli.error("Use --catalog-tag to package prebuilt engines")
        engines = build_native(args.native_build)

    args.output.mkdir(parents=True, exist_ok=True)
    subprocess.run(["dotnet", "build", str(PROJECT), "-c", "Release"], check=True)
    versions = []
    timestamp = datetime.now(timezone.utc).isoformat(timespec="seconds")
    for line, framework in [("12", "net10.0"), ("10.11", "net9.0")]:
        suffix = "x64" if args.catalog_tag else next(iter(engines))
        target = args.output / f"Kujirage-Jellyfin-{line}-{suffix}.zip"
        package(target, framework, engines)
        if args.catalog_tag:
            metadata = subprocess.check_output([
                "dotnet", "msbuild", str(PROJECT / "Kujirage.csproj"),
                f"-p:TargetFramework={framework}", "-getProperty:Version,JellyfinVersion",
            ], text=True)
            props = json.loads(metadata)["Properties"]
            versions.append({
                "version": props["Version"], "targetAbi": props["JellyfinVersion"] + ".0",
                "sourceUrl": f"https://github.com/bpwhelan/Kujirage/releases/download/{quote(args.catalog_tag, safe='')}/{target.name}",
                "checksum": hashlib.md5(target.read_bytes()).hexdigest(),  # Jellyfin's catalog format
                "timestamp": timestamp,
            })

    if args.catalog_tag:
        manifest = [{
            "guid": "c7135e93-e912-4ec6-9ac9-10ba1c5f103a", "name": "Kujirage Dictionaries",
            "overview": "Look up Japanese subtitles in Kujirage using dictionaries on your Jellyfin server.",
            "description": "Hosts and indexes Yomitan dictionaries for Kujirage. Supports x64 Windows and x64 Linux with glibc 2.38 or newer.",
            "owner": "bpwhelan", "category": "General", "versions": versions,
        }]
        destination = args.output / "manifest.json"
        destination.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        print(destination)


if __name__ == "__main__":
    main()
