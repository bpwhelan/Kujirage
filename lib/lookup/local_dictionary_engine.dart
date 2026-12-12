import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

final _library = DynamicLibrary.open(
  Platform.isWindows
      ? p.join(p.dirname(Platform.resolvedExecutable), 'kujirage_lookup.dll')
      : 'libkujirage_lookup.so',
);
typedef _NativeRead = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _NativeImport = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);

final _import = _library.lookupFunction<_NativeImport, _NativeImport>(
  'kujirage_import',
);
final _load = _library.lookupFunction<_NativeRead, _NativeRead>(
  'kujirage_load',
);
final _find = _library.lookupFunction<_NativeRead, _NativeRead>(
  'kujirage_find',
);
final _free = _library
    .lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>(
      'kujirage_free',
    );

dynamic _read(Pointer<Utf8> result) {
  if (result == nullptr) {
    throw StateError('Dictionary engine ran out of memory');
  }
  try {
    final value = jsonDecode(result.toDartString());
    if (value is Map) throw StateError(value['error'] as String);
    return value;
  } finally {
    _free(result);
  }
}

Future<String> importDictionary(String archive, String staging) => Isolate.run(
  () => using((arena) {
    return _read(
      _import(
        archive.toNativeUtf8(allocator: arena),
        staging.toNativeUtf8(allocator: arena),
      ),
    ) as String;
  }),
);

Future<void> loadDictionaries(List<(String, int)> paths) => Isolate.run(() {
  using((arena) {
    _read(
      _load(
        jsonEncode(paths.map((e) => [e.$1, e.$2]).toList())
            .toNativeUtf8(allocator: arena),
      ),
    );
  });
});

Future<List<dynamic>> lookupDictionaries(
  String sentence,
  List<int> offsets,
  List<String> order,
  String? dictionary,
) => Isolate.run(() {
  final words = <Map<String, Object>>[];
  var covered = 0;
  for (final at in offsets) {
    if (at < covered) continue;
    // Hoshidicts reads up to 16 Unicode scalars and checks the following one.
    var end = math.min(at + 34, sentence.length);
    if (end < sentence.length &&
        (sentence.codeUnitAt(end) & 0xfc00) == 0xdc00) {
      end--;
    }
    final suffix = sentence.substring(at, end);
    final hits = using(
      (arena) => _read(_find(suffix.toNativeUtf8(allocator: arena))),
    ) as List;
    final pages = <List<String>>[];
    if (hits.isNotEmpty) {
      final longest = hits.first[0] as String;
      final groups = <String, List<List<String>>>{};
      for (final hit in hits) {
        final row = List<String>.from(hit as List);
        if (row[0] != longest) break;
        (groups[row[3]] ??= []).add(row);
      }
      for (final name in order) {
        if (dictionary != null && dictionary != name) continue;
        final group = groups[name];
        if (group == null) continue;
        final head = group.first;
        final meanings = {
          for (final row in group)
            if (row[1] == head[1] && row[2] == head[2]) _glossary(row[4]),
        }..remove('');
        if (meanings.isEmpty) continue;
        head[4] = meanings.join('\n');
        pages.add(head);
      }
      if (pages.isNotEmpty) covered = at + longest.length;
    }
    words.add({'start': at, 'pages': pages});
  }
  return words;
});

String _glossary(String raw) {
  try {
    final node = jsonDecode(raw);
    final text = node is List ? node.map(_render).join('\n') : _render(node);
    return text.replaceAll(RegExp(r'\n[ \t]*\n+'), '\n').trim();
  } on FormatException {
    return raw.trim();
  }
}

String _render(Object? node) {
  if (node is String) return node;
  if (node is List) return node.map(_render).join();
  if (node is! Map) return '';
  final data = node['data'];
  final kind = data is Map ? data['content'] : null;
  if (kind == 'extra-info' || kind == 'forms') return '';
  final body = _render(node['content']);
  return switch (kind) {
    'sense' || 'sense-group' => '\n${body.trim()}\n',
    'glossary' =>
      '${body.trim().replaceFirst(RegExp(r'^• '), '').replaceAll('\n• ', ', ')}\n',
    _ => switch (node['tag']) {
      'li' => '\n• ${body.trim()}',
      'br' => '\n',
      'div' || 'p' || 'ul' || 'ol' || 'tr' => '\n$body\n',
      'img' => (node['alt'] ?? node['description']) as String? ?? '',
      'rt' || 'rp' => '',
      'span' when data is Map && data['class'] == 'tag' => '[$body] ',
      _ => body,
    },
  };
}
