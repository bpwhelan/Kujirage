# Kujirage Agent Guidelines

## Auto-Push & Auto-Deploy Policy

This repository is full-vibes auto-deploy: after implementing and verifying changes, **automatically bump the version, build the release APK, commit, push to `origin main`, tag, and publish the GitHub release** without asking for confirmation unless blocked by a real error or missing credentials.

Never push to or publish releases on `upstream` (`Moonfin-Client/Moonfin-Core`). Always target `origin` (`bpwhelan/Kujirage`), and always pass `-R bpwhelan/Kujirage` to `gh` commands because `gh` may default to the upstream fork parent.

## Local Windows Toolchain

- **Flutter**: `C:\Users\Beangate\AppData\Local\KujirageTools\flutter\bin\flutter.bat` (set `FLUTTER_BIN` when running `.\build-android.ps1`)
- **Java 17**: `C:\Users\Beangate\.gradle\jdks\azul_systems__inc_-17-amd64-windows.2` (set `JAVA_HOME` before Gradle or Android builds)
- **Android SDK**: `C:\Users\Beangate\AppData\Local\Android\Sdk`

## Release & Deploy Checklist

1. **Bump version** in `pubspec.yaml`: increment both the version name and the integer build number after `+` (for example, `3.2.0+30000174` -> `3.2.1+30000175`).
2. **Verify**:
   - Run `flutter analyze` on touched Dart files.
   - Run relevant `flutter test` suites (at minimum `test/kujirage_lookup_test.dart`, `test/kujirage_windows_test.dart`, and any tests for modified areas).
   - If Kotlin files under `android/` changed, run `android\gradlew.bat :app:testMobileDebugUnitTest '-Pkotlin.incremental=false'` with `JAVA_HOME` set (disabling incremental Kotlin caches avoids Windows file-lock errors).
3. **Build Android release APK**:
   - Ensure `native/hoshidicts` submodule is initialized (`git submodule update --init --recursive native/hoshidicts` if missing).
   - With `JAVA_HOME`, `FLUTTER_WINDOWS=false`, and `FLUTTER_LINUX=false` set, build directly via Flutter (avoids Windows PowerShell script execution policy restrictions on `.ps1` files):
     ```powershell
     $env:JAVA_HOME='C:\Users\Beangate\.gradle\jdks\azul_systems__inc_-17-amd64-windows.2'
     $env:Path="$env:JAVA_HOME\bin;$env:Path"
     $env:FLUTTER_WINDOWS='false'
     $env:FLUTTER_LINUX='false'
     $env:GRADLE_OPTS='-Dorg.gradle.project.kotlin.incremental=false'
     & 'C:\Users\Beangate\AppData\Local\KujirageTools\flutter\bin\flutter.bat' pub get
     & 'C:\Users\Beangate\AppData\Local\KujirageTools\flutter\bin\flutter.bat' build apk --release --flavor mobile --dart-define=DISTRIBUTION_CHANNEL=apk
     ```
   - Keep signing consistent with prior releases (`~/.android/debug.keystore` unless `android/keystore.properties` and `android/app/release.keystore` are present) so the APK installs cleanly over existing installations.
4. **Commit & push**:
   - Commit the changes (including `pubspec.yaml`) to `main` and push to `origin main`.
   - Do **not** commit generated `.apk` files (they are gitignored).
5. **Publish GitHub release**:
   - Copy the built APK (`build/app/outputs/flutter-apk/app-mobile-release.apk`) to a temporary file literally named `Kujirage-Android.apk` (the in-app updater in `lib/data/services/app_update_service.dart` looks for the exact asset name `Kujirage-Android.apk`).
   - Create and push tag `v<version>` (e.g. `v3.2.1`) and publish the release as latest:
     ```powershell
     gh release create "v<version>" "build/app/outputs/flutter-apk/Kujirage-Android.apk" `
       -R bpwhelan/Kujirage `
       --target main `
       --title "Kujirage <version>" `
       --latest `
       --notes "..."
     ```
   - Verify the published release has `Kujirage-Android.apk` attached and is marked **Latest** so installed copies discover it via **Settings → About → Check for updates**.
