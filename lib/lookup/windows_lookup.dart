import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'windows_mining.dart';

const _textKeys = {
  'anki',
  'nagare',
  'deck',
  'model',
  'tags',
  'field-word',
  'field-reading',
  'field-meaning',
  'field-sentence',
};
const _secret = FlutterSecureStorage();
const _prefix = 'kujirage.lookup.';
final windowsLookup = WindowsLookupChannel();
void startWindowsLookup() => unawaited(windowsLookup.start());

class WindowsLookupChannel extends MethodChannel {
  WindowsLookupChannel() : super('kujirage/lookup');
  late final Future<SharedPreferences> _ready = SharedPreferences.getInstance();
  late SharedPreferences _prefs;
  bool _mining = false;

  Future<void> start() async {
    try {
      final support = await getApplicationSupportDirectory();
      final indexes = Directory(p.join(support.path, 'kujirage-dictionaries'));
      if (await indexes.exists()) await indexes.delete(recursive: true);
    } on FileSystemException {
      // An index may still be held by an older process. Retry on the next launch.
    }
  }

  String _text(String key) =>
      _prefs.getString('$_prefix$key') ??
      (key == 'anki' ? 'http://127.0.0.1:8765' : '');
  bool _flag(String key) => _prefs.getBool('$_prefix$key') ?? true;
  Future<Map<String, dynamic>> _settings() async => {
    for (final key in _textKeys) key: _text(key),
    'ankiKey': await _secret.read(key: '${_prefix}ankiKey') ?? '',
    'enabled': _flag('enabled'),
    'allowDuplicate': _flag('allowDuplicate'),
    'sentenceHint': _text('imported-sentence'),
  };

  Future<void> _importNagare() async {
    final original = _text('nagare');
    final base = lookupHttpAddress(original);
    final url = base
        .replace(
          path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/api/config',
        )
        .removeFragment();
    final response = await http
        .get(url.replace(query: ''))
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw HttpException('Nagare returned HTTP ${response.statusCode}');
    }
    final config = jsonDecode(utf8.decode(response.bodyBytes))['anki'] as Map;
    var address = lookupHttpAddress(config['url'] as String? ?? '');
    if ([
      'localhost',
      '127.0.0.1',
      '::1',
      'host.docker.internal',
    ].contains(address.host)) {
      address = address.replace(host: base.host);
    }
    if (_text('nagare') != original) {
      throw StateError('Nagare address changed. Import again.');
    }
    final old = Uri.tryParse(_text('anki'));
    if (old != null && old.hasAuthority && old.origin != address.origin) {
      await _secret.delete(key: '${_prefix}ankiKey');
    }
    await _prefs.setString('${_prefix}anki', address.toString());
    await _prefs.setString(
      '${_prefix}imported-sentence',
      (config['fields']?['sentence'] as String? ?? '').trim(),
    );
  }

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    try {
      _prefs = await _ready;
      final value = await _dispatch(method, arguments);
      return value as T?;
    } catch (e) {
      throw PlatformException(code: 'lookup', message: e.toString());
    }
  }

  Future<dynamic> _dispatch(String method, dynamic args) async {
    switch (method) {
      case 'enabled':
        return _flag('enabled');
      case 'settings':
        return _settings();
      case 'miningConfigured':
        return _text('anki').isNotEmpty;
      case 'tokens':
        var at = 0;
        final starts = <int>[];
        for (final ch in (args['sentence'] as String).characters) {
          if (ch.trim().isNotEmpty) starts.add(at);
          at += ch.length;
        }
        return starts;
      case 'enable':
        await _prefs.setBool('${_prefix}enabled', args as bool);
        return;
      case 'setAllowDuplicate':
        await _prefs.setBool('${_prefix}allowDuplicate', args as bool);
        return;
      case 'set':
        final key = args['key'] as String;
        final value = (args['value'] as String).trim();
        if (key == 'ankiKey') {
          await _secret.write(key: '${_prefix}ankiKey', value: value);
        } else {
          if (!_textKeys.contains(key)) throw ArgumentError.value(key);
          await _prefs.setString('$_prefix$key', value);
        }
        return;
      case 'importNagare':
        await _importNagare();
        return;
      case 'mine':
        if (_mining) throw StateError('Anki request in progress');
        _mining = true;
        try {
          return await mineWindowsNote(
            await _settings(),
            args['sentence'] as String,
            List<String>.from(args['entry'] as List),
          );
        } finally {
          _mining = false;
        }
      default:
        throw MissingPluginException(method);
    }
  }
}
