import 'package:flutter/services.dart';

import '../util/platform_detection.dart';
import 'windows_lookup_stub.dart'
    if (dart.library.io) 'windows_lookup.dart'
    as desktop;

const _android = MethodChannel('kujirage/lookup');
MethodChannel get lookupChannel =>
    PlatformDetection.isWindows ? desktop.windowsLookup : _android;
bool get supportsSubtitleLookup =>
    PlatformDetection.isAndroid || PlatformDetection.isWindows;

void startDesktopLookup() {
  if (PlatformDetection.isWindows) desktop.startWindowsLookup();
}
