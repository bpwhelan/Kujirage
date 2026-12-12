import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

import 'lookup_channel.dart';

typedef FetchDefinitions = Future<List<dynamic>> Function(
  String,
  List<int>, {
  String? dictionary,
});
typedef DictionaryWord = ({int start, List<List<String>> pages});

/// A popup owns one line. Closing it releases the definitions and the cache.
class SubtitleDictionary {
  SubtitleDictionary(this.sentence, this.fetch);
  final String sentence;
  final FetchDefinitions? fetch;
  Future<Map<int, DictionaryWord>>? _line;
  final _characters = <int, Future<DictionaryWord>>{};

  final _pendingPages = <(int, String), Future<void>>{};

  Future<void> loadPage(int at, List<String> page) {
    if (page[4].isNotEmpty) return Future.value();
    final key = (at, page[3]);
    return _pendingPages.putIfAbsent(key, () async {
      try {
        final word = await _exact(at, dictionary: page[3]);
        final full = word.pages.firstOrNull;
        if (full == null ||
            full[0] != page[0] ||
            full[1] != page[1] ||
            full[2] != page[2] ||
            full[3] != page[3] ||
            full[4].isEmpty) {
          throw PlatformException(
            code: 'dictionary',
            message: 'The dictionary changed. Reopen subtitle lookup.',
          );
        }
        page[4] = full[4];
      } finally {
        _pendingPages.remove(key);
      }
    });
  }

  Future<Map<int, DictionaryWord>> words() async {
    try {
      return await (_line ??= _loadLine());
    } catch (_) {
      _line = null;
      rethrow;
    }
  }

  Future<Map<int, DictionaryWord>> _loadLine() async {
    final offsets = await lookupChannel.invokeListMethod<int>('tokens', {
      'sentence': sentence,
    });
    final starts = offsets == null || offsets.isEmpty ? [0] : offsets;
    final words = <int, DictionaryWord>{};
    var i = 0, covered = 0;
    while (i < starts.length) {
      if (starts[i] < covered) {
        i++;
        continue;
      }
      final base = starts[i];
      // Keep lookahead for compounds at the end of a long or stacked cue.
      var end = math.min(sentence.length, base + 4096);
      if (end < sentence.length && _lowSurrogate(sentence.codeUnitAt(end))) {
        end--;
      }
      final offsets = <int>[];
      while (i < starts.length &&
          offsets.length < 256 &&
          (end == sentence.length || starts[i] + 34 <= end)) {
        offsets.add(starts[i++] - base);
      }
      final batch = await _request(base, end, offsets);
      for (final word in batch) {
        words[word.start] = word;
        covered = word.start + (word.pages.firstOrNull?.first.length ?? 1);
      }
    }
    return words;
  }

  Future<DictionaryWord> at(int tap, {required bool exact}) async {
    final tokens = await words();
    final token = tokens[tap];
    if (token != null) return token;
    if (!exact) {
      for (final word in tokens.values) {
        if (word.start > tap) break;
        if (tap < word.start + (word.pages.firstOrNull?.first.length ?? 0)) {
          return word;
        }
      }
    }
    try {
      return await (_characters[tap] ??= _exact(tap));
    } catch (_) {
      _characters.remove(tap);
      rethrow;
    }
  }

  Future<DictionaryWord> _exact(int at, {String? dictionary}) async {
    var end = math.min(at + 34, sentence.length);
    if (end < sentence.length && _lowSurrogate(sentence.codeUnitAt(end))) end--;
    return (await _request(at, end, [0], dictionary: dictionary)).single;
  }

  static bool _lowSurrogate(int c) => c >= 0xdc00 && c <= 0xdfff;

  Future<List<DictionaryWord>> _request(
    int base,
    int end,
    List<int> offsets, {
    String? dictionary,
  }) async {
    final request = fetch;
    if (request == null) {
      throw PlatformException(
        code: 'server',
        message: 'Switch to on-device dictionaries in Settings → Kujirage to look up subtitles for this video.',
      );
    }
    try {
      final rows = await request(
        sentence.substring(base, end),
        offsets,
        dictionary: dictionary,
      );
      final result = <DictionaryWord>[];
      var previous = -1;
      for (final row in rows) {
        final start = row['start'] as int;
        final pages = [
          for (final page in row['pages'] as List)
            List<String>.from(page as List),
        ];
        if (start <= previous ||
            !offsets.contains(start) ||
            pages.any(
              (p) =>
                  p.length != 7 ||
                  p.first.isEmpty ||
                  !sentence.startsWith(p.first, base + start),
            )) {
          throw const FormatException();
        }
        result.add((start: start + base, pages: pages));
        previous = start;
      }
      if (result.isEmpty || result.first.start != base + offsets.first) {
        throw const FormatException();
      }
      return result;
    } on PlatformException {
      rethrow;
    } on DioException catch (e) {
      final response = e.response;
      final message = switch (response?.statusCode) {
        404 => 'Install Kujirage Dictionaries on the Jellyfin server for this video.',
        401 || 403 => 'Sign in to Jellyfin to look up subtitles.',
        503 when response?.data is String => response!.data as String,
        _ => 'Could not reach Kujirage Dictionaries on Jellyfin.',
      };
      throw PlatformException(code: 'dictionary', message: message);
    } on Object {
      throw PlatformException(
        code: 'dictionary',
        message: 'Invalid response from Kujirage Dictionaries.',
      );
    }
  }
}
