"""Build installable Kujirage plugin ZIPs for the current server OS and CPU."""
import argparse
import platform
import subprocess
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "jellyfin/Kujirage"


def package(engine, system, arch, output):
    output.mkdir(parents=True, exist_ok=True)
    for line, framework in [("10.11", "net9.0"), ("12", "net10.0")]:
        dll = PROJECT / "bin/Release" / framework / "Jellyfin.Plugin.Kujirage.dll"
        target = output / f"Kujirage-Jellyfin-{line}-{system}-{arch}.zip"
        with ZipFile(target, "w", ZIP_DEFLATED) as archive:
            archive.write(dll, dll.name)
            # Jellyfin treats every *.dll below the plugin directory as managed.
            archive.write(engine, "native/kujirage_lookup.native")
            hoshi = ROOT / "native/hoshidicts"
            archive.write(hoshi / "LICENSE", "licenses/hoshidicts/LICENSE")
            for notice in sorted((hoshi / "external").glob("*/*")):
                if notice.name.upper().split(".")[0] in ("LICENSE", "COPYING", "NOTICE") and notice.is_file():
                    archive.write(notice, "licenses/" + notice.parent.name + "/" + notice.name)
        print(target)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--native-build", type=Path, default=ROOT / "build/kujirage-native")
    cli.add_argument("--output", type=Path, default=ROOT / "build/kujirage-plugin")
    args = cli.parse_args()
    system = platform.system().lower()
    if system not in ("windows", "linux"):
        cli.error("Build on the Windows or Linux system that will host Jellyfin.")
    subprocess.run(["cmake", "-S", str(ROOT / "native/lookup"), "-B", str(args.native_build),
                    "-DCMAKE_BUILD_TYPE=Release"], check=True)
    subprocess.run(["cmake", "--build", str(args.native_build), "--config", "Release",
                    "--target", "kujirage_lookup", "--parallel", "4"], check=True)
    subprocess.run(["dotnet", "build", str(PROJECT), "-c", "Release"], check=True)
    name = "kujirage_lookup.dll" if system == "windows" else "libkujirage_lookup.so"
    engine = next(path for path in [args.native_build / "Release" / name, args.native_build / name] if path.is_file())
    cpu = platform.machine().lower()
    arch = {"amd64": "x64", "x86_64": "x64", "aarch64": "arm64"}.get(cpu, cpu)
    package(engine, system, arch, args.output)


if __name__ == "__main__":
    main()
