import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:synchronized/synchronized.dart';

import 'local_dictionary_engine_stub.dart'
    if (dart.library.ffi) 'local_dictionary_engine.dart'
    as engine;
import 'lookup_channel.dart';

const starterDictionaries = {
  'Jitendex': 'https://github.com/stephenmk/stephenmk.github.io/releases/latest/download/jitendex-yomitan.zip',
  'Bee’s Ultimate Grammar Dictionary': 'https://github.com/bee-san/bees-ultimate-grammar-dictionary/releases/latest/download/bees-ultimate-grammar-dictionary.zip',
  'Jiten Frequency':
      'https://api.jiten.moe/api/frequency-list/download?downloadType=yomitan',
  'JMnedict names': 'https://github.com/yomidevs/jmdict-yomitan/releases/latest/download/JMnedict.zip',
};

typedef InstalledDictionary = ({String name, String source, int kinds});

final localDictionaries = LocalDictionaries();

class LocalDictionaries extends ChangeNotifier {
  static const _preferencesKey = 'kujirage.localDictionaries';
  final _reader = Lock();
  Directory? _root;
  Future<void>? _opening;
  late SharedPreferences _prefs;
  List<InstalledDictionary> _installed = [];
  List<String> _priority = [];
  Set<String> _disabled = {};
  bool _loaded = false;
  bool _busy = false;
  String? _status;

  bool get busy => _busy || _root == null;
  Iterable<InstalledDictionary> get installed => _installed;
  bool enabled(String name) => !_disabled.contains(name);
  String get status =>
      _status ??
      (_root == null
          ? 'Opening dictionaries…'
          : _installed.isEmpty
          ? 'Install a Japanese dictionary to look up subtitles on this device.'
          : _installed.any(
              (entry) => enabled(entry.name) && entry.kinds & 1 != 0,
            )
          ? 'Ready for subtitle lookup'
          : 'Enable a term dictionary to look up subtitles.');

  Future<void> open() => _opening ??= _open();

  Future<void> _open() async {
    try {
      final support = await getApplicationSupportDirectory();
      final root = await Directory(
        p.join(
          support.path,
          Platform.isAndroid
              ? 'japanese-dictionaries'
              : 'kujirage-dictionaries',
        ),
      ).create(recursive: true);
      _prefs = await SharedPreferences.getInstance();
      final saved = _prefs.getString(_preferencesKey);
      if (saved != null) {
        final settings = jsonDecode(saved) as Map;
        _priority = List<String>.from(settings['priority'] as List);
        _disabled = Set<String>.from(settings['disabled'] as List);
      } else if (Platform.isAndroid) {
        final legacy =
            await lookupChannel.invokeMapMethod<String, dynamic>(
              'legacyDictionaryPreferences',
            ) ??
            {};
        final ranks =
            legacy.entries
                .where((entry) => entry.key.startsWith('order/'))
                .toList()
              ..sort((a, b) => (a.value as int).compareTo(b.value as int));
        _priority = [
          for (final entry in ranks) entry.key.substring('order/'.length),
        ];
        _disabled = {
          for (final entry in legacy.entries)
            if (entry.key.startsWith('off/') && entry.value == true)
              entry.key.substring('off/'.length),
        };
      }
      await for (final entry in root.list(followLinks: false)) {
        if (entry is! Directory || p.basename(entry.path).startsWith('.')) {
          continue;
        }
        final name = p.basename(entry.path);
        final source = File(p.join(entry.path, 'source.txt'));
        _installed.add((
          name: name,
          source: await source.exists()
              ? await source.readAsString()
              : 'Local ZIP',
          kinds: await _kinds(entry.path),
        ));
      }
      _sort();
      _root = root;
      _status = null;
    } catch (error) {
      _installed = [];
      _opening = null;
      _status =
          'Could not open on-device dictionaries. ${_errorMessage(error)}';
    }
    notifyListeners();
  }

  Future<int> _kinds(String path) async {
    try {
      final index = jsonDecode(
        await File(p.join(path, 'index.json')).readAsString(),
      ) as Map;
      final counts = index['counts'] as Map;
      final meta = counts['termMeta'] as Map?;
      return ((counts['terms']?['total'] as int? ?? 0) > 0 ? 1 : 0) |
          ((meta?['freq'] as int? ?? 0) > 0 ? 2 : 0) |
          ((meta?['pitch'] as int? ?? 0) > 0 ? 4 : 0);
    } on FormatException {
      return 0;
    } on FileSystemException {
      return 0;
    } on TypeError {
      return 0;
    }
  }

  void _sort() {
    final presets = starterDictionaries.keys.toList();
    int priority(InstalledDictionary entry) {
      final custom = _priority.indexOf(entry.name);
      if (custom >= 0) return custom;
      final preset = presets.indexOf(entry.source);
      return _priority.length + (preset < 0 ? presets.length : preset);
    }

    _installed.sort((a, b) {
      final ranked = priority(a).compareTo(priority(b));
      return ranked == 0 ? a.name.compareTo(b.name) : ranked;
    });
  }

  Future<void> _save(List<String> priority, Set<String> disabled) async {
    final saved = await _prefs.setString(
      _preferencesKey,
      jsonEncode({'priority': priority, 'disabled': disabled.toList()}),
    );
    if (!saved) throw StateError('Could not save dictionary settings');
    _priority = priority;
    _disabled = disabled;
    _sort();
    _loaded = false;
  }

  Future<void> _edit(Future<void> Function() edit) async {
    if (busy) return;
    _busy = true;
    _status = null;
    notifyListeners();
    try {
      await edit();
    } catch (error) {
      _status = _errorMessage(error);
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> download(String source) => _import(source, (file) async {
    final url = Uri.tryParse(starterDictionaries[source] ?? source);
    if (url == null ||
        !{'http', 'https'}.contains(url.scheme) ||
        url.host.isEmpty) {
      throw StateError('Enter an HTTP or HTTPS ZIP URL');
    }
    final client = http.Client();
    const timeout = Duration(seconds: 30);
    try {
      final reply = await client
          .send(http.Request('GET', url))
          .timeout(timeout);
      if (reply.statusCode != 200) {
        throw StateError(
          'Dictionary download returned HTTP ${reply.statusCode}',
        );
      }
      final sink = file.openWrite();
      try {
        await sink.addStream(reply.stream.timeout(timeout));
      } finally {
        await sink.close();
      }
    } finally {
      client.close();
    }
  });

  Future<void> importFile(String path) => _import('Local ZIP', (file) async {
    await File(path).copy(file.path);
  });

  Future<void> _import(String source, Future<void> Function(File) copy) =>
      _edit(() async {
        final root = _root!;
        final staging = await root.createTemp('.import-');
        try {
          _status = source == 'Local ZIP'
              ? 'Copying ZIP…'
              : 'Downloading $source…';
          notifyListeners();
          final archive = File(p.join(staging.path, 'archive.zip'));
          await copy(archive);
          _status = 'Indexing $source…';
          notifyListeners();
          final output = await Directory(p.join(staging.path, 'index'))
              .create();
          final name = await engine.importDictionary(archive.path, output.path);
          final path = p.join(output.path, name);
          final kinds = await _kinds(path);
          if (kinds == 0) {
            throw StateError(
              'Choose a Japanese term, frequency or pitch dictionary',
            );
          }
          final target = p.join(root.path, name);
          if (await FileSystemEntity.type(target) !=
              FileSystemEntityType.notFound) {
            throw StateError('Already installed: $name');
          }
          await File(p.join(path, 'source.txt')).writeAsString(source);
          await _reader.synchronized(() async {
            await Directory(path).rename(target);
            _installed.add((name: name, source: source, kinds: kinds));
            _sort();
            _loaded = false;
          });
          _status = 'Installed $name';
        } finally {
          await staging.delete(recursive: true);
        }
      });

  Future<void> toggle(String name) => _edit(
    () => _reader.synchronized(() {
      final disabled = {..._disabled};
      if (!disabled.remove(name)) disabled.add(name);
      return _save(_priority, disabled);
    }),
  );

  Future<void> moveUp(String name) => _edit(
    () => _reader.synchronized(() async {
      final names = _installed.map((entry) => entry.name).toList();
      final index = names.indexOf(name);
      if (index < 1) return;
      names.insert(index - 1, names.removeAt(index));
      await _save(names, _disabled);
    }),
  );

  Future<void> remove(String name) => _edit(
    () => _reader.synchronized(() async {
      final root = _root!;
      // Release memory maps before moving an index on Windows. A prior edit may
      // already have invalidated the engine while leaving the old maps open.
      await engine.loadDictionaries([]);
      _loaded = false;
      final trash = await root.createTemp('.removed-');
      try {
        await Directory(p.join(root.path, name))
            .rename(p.join(trash.path, name));
        _installed.removeWhere((entry) => entry.name == name);
        await _save(
          _priority.where((value) => value != name).toList(),
          {..._disabled}..remove(name),
        );
      } finally {
        await trash.delete(recursive: true);
      }
    }),
  );

  Future<List<dynamic>> lookup(
    String sentence,
    List<int> offsets, {
    String? dictionary,
  }) async {
    await open();
    try {
      return await _reader.synchronized(() async {
        final root = _root;
        if (root == null) throw StateError(status);
        final active = _installed
            .where((entry) => enabled(entry.name) && entry.kinds != 0)
            .toList();
        if (!active.any((entry) => entry.kinds & 1 != 0)) {
          throw StateError(
            'Install or enable a term dictionary in Settings → Kujirage.',
          );
        }
        if (!_loaded) {
          await engine.loadDictionaries([
            for (final entry in active)
              (p.join(root.path, entry.name), entry.kinds),
          ]);
          _loaded = true;
        }
        return engine.lookupDictionaries(
          sentence,
          offsets,
          active.map((entry) => entry.name).toList(),
          dictionary,
        );
      });
    } catch (error) {
      throw PlatformException(
        code: 'dictionary',
        message: _errorMessage(error),
      );
    }
  }
}

String _errorMessage(Object error) =>
    error is StateError ? error.message : error.toString();
