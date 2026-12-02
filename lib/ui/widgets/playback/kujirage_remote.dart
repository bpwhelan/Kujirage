import 'dart:convert';

import 'package:flutter/services.dart';

import '../../../util/focus/dpad_keys.dart';

enum LookupButton {
  open('Open lookup', LogicalKeyboardKey.arrowUp),
  previous('Previous word', LogicalKeyboardKey.arrowLeft),
  next('Next word', LogicalKeyboardKey.arrowRight),
  previousDictionary('Previous dictionary', LogicalKeyboardKey.arrowUp),
  nextDictionary('Next dictionary', LogicalKeyboardKey.arrowDown),
  mine('Mine definition', LogicalKeyboardKey.select),
  exit('Exit lookup', LogicalKeyboardKey.goBack);

  const LookupButton(this.label, this.defaultKey);
  final String label;
  final LogicalKeyboardKey defaultKey;

  bool get horizontal => this == previous || this == next;
  bool get vertical => this == previousDictionary || this == nextDictionary;
  int get direction => this == previous || this == previousDictionary ? -1 : 1;
}

class LookupRemote {
  LookupRemote([
    this._keys = const {},
    this.holdDelay = const Duration(milliseconds: 500),
  ]);
  final Map<LookupButton, LogicalKeyboardKey> _keys;
  final Duration holdDelay;

  factory LookupRemote.fromSettings(Map<dynamic, dynamic> settings) {
    final raw = settings['remoteKeys'] as String?;
    final values = raw == null || raw.isEmpty
        ? const {}
        : jsonDecode(raw) as Map<String, dynamic>;
    return LookupRemote({
      for (final button in LookupButton.values)
        if (values[button.name] is int)
          button: LogicalKeyboardKey(values[button.name] as int),
    }, Duration(milliseconds: settings['longPressMs'] as int? ?? 500));
  }

  String encode() => jsonEncode({
    for (final entry in _keys.entries) entry.key.name: entry.value.keyId,
  });

  LogicalKeyboardKey key(LookupButton button) =>
      _keys[button] ?? button.defaultKey;

  static LogicalKeyboardKey normalize(LogicalKeyboardKey key) {
    if (key.isSelectKey) return LogicalKeyboardKey.select;
    if (key.isBackKey) return LogicalKeyboardKey.goBack;
    return key;
  }

  String label(LookupButton button) {
    final k = key(button);
    if (k == LogicalKeyboardKey.select) return 'OK';
    if (k.isBackKey) return 'Back';
    if (k.isLeftKey) return 'Left';
    if (k.isRightKey) return 'Right';
    if (k.isUpKey) return 'Up';
    if (k.isDownKey) return 'Down';
    return k.keyLabel;
  }

  LookupButton? inPopup(LogicalKeyboardKey pressed) {
    if (pressed.isBackKey) return LookupButton.exit;
    final k = normalize(pressed);
    return LookupButton.values
        .where((b) => b != LookupButton.open && key(b) == k)
        .firstOrNull;
  }

  LookupRemote bind(LookupButton button, LogicalKeyboardKey pressed) {
    final k = normalize(pressed);
    if (k.isBackKey && button != LookupButton.exit) return this;
    final keys = {..._keys};
    if (button != LookupButton.open) {
      final other = inPopup(k);
      if (other != null && other != button) keys[other] = key(button);
    }
    keys[button] = k;
    return LookupRemote(keys, holdDelay);
  }
}
