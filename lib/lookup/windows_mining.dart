import 'dart:convert';

import 'package:http/http.dart' as http;

Uri lookupHttpAddress(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !{'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty) {
    throw const FormatException('Enter a valid HTTP or HTTPS address');
  }
  return uri;
}

Future<String> mineWindowsNote(
  Map<String, dynamic> settings,
  String sentence,
  List<String> entry,
) async {
  final address = lookupHttpAddress(settings['anki'] as String);
  Future<dynamic> call(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    final response = await http
        .post(
          address,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'action': action,
            'version': 6,
            'params': params,
            if ((settings['ankiKey'] as String).isNotEmpty)
              'key': settings['ankiKey'],
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError('AnkiConnect returned HTTP ${response.statusCode}');
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
    if (!data.containsKey('error') || data['error'] != null) {
      throw StateError(
        data['error']?.toString() ?? 'Invalid AnkiConnect response',
      );
    }
    return data['result'];
  }

  const aliases = {
    'word': ['Expression', 'Word', 'Term', 'Front'],
    'meaning': [
      'MainDefinition',
      'Definition',
      'Definitions',
      'Meaning',
      'Glossary',
      'Back',
    ],
    'reading': ['ExpressionReading', 'Reading', 'WordReading', 'Kana'],
    'sentence': ['Sentence', 'Context', 'Example Sentence'],
  };
  String? field(List<String> names, Iterable<String> candidates) {
    for (final alias in candidates) {
      for (final name in names) {
        if (alias.toLowerCase() == name.toLowerCase()) return name;
      }
    }
    return null;
  }

  final models = List<String>.from(await call('modelNames') as List);
  final override = settings['model'] as String;
  final candidates = override.isNotEmpty
      ? [override]
      : [
          for (final family in ['senren', 'lapis', 'kiku'])
            ...models.where(
              (m) => RegExp(
                '^$family(?![\\p{L}\\p{N}])',
                caseSensitive: false,
                unicode: true,
              ).hasMatch(m),
            ),
          if (models.contains('Basic')) 'Basic',
        ];
  var model = '';
  var names = <String>[];
  for (final candidate in candidates) {
    final fields = List<String>.from(
      await call('modelFieldNames', {'modelName': candidate}) as List,
    );
    if (override.isNotEmpty ||
        (field(fields, aliases['word']!) != null &&
            field(fields, aliases['meaning']!) != null)) {
      names = fields;
      model = candidate;
      break;
    }
  }
  if (model.isEmpty) {
    throw StateError('Choose a note type in Kujirage settings');
  }
  var deck = settings['deck'] as String;
  if (deck.isEmpty) {
    final decks = List<String>.from(await call('deckNames') as List);
    if (decks.length == 1) {
      deck = decks.single;
    } else {
      final escaped = model.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
      final recent = await call('findCards', {
        'query': 'note:"$escaped" added:30',
      }) as List;
      if (recent.isNotEmpty) {
        final cards = await call('cardsInfo', {
          'cards': recent.reversed.take(40).toList(),
        }) as List;
        final counts = <String, int>{};
        for (final card in cards) {
          counts.update(
            card['deckName'] as String,
            (count) => count + 1,
            ifAbsent: () => 1,
          );
        }
        if (counts.isNotEmpty) {
          deck = counts.entries
              .reduce((a, b) => a.value >= b.value ? a : b)
              .key;
        }
      }
      if (deck.isEmpty) {
        deck = field(decks, ['Mining', 'Japanese', 'Default']) ?? 'Default';
      }
    }
  }

  String encode(String text) =>
      const HtmlEscape().convert(text).replaceAll('\n', '<br>');
  final fields = <String, String>{};
  final values = {
    'word': entry[1],
    'reading': entry[2],
    'meaning': entry[4],
    'sentence': sentence,
  };
  for (final slot in aliases.keys) {
    final explicit = settings['field-$slot'] as String;
    final name = field(
      names,
      explicit.isNotEmpty
          ? [explicit]
          : [
              if (slot == 'sentence') settings['sentenceHint'] as String,
              ...aliases[slot]!,
            ],
    );
    if (name == null) {
      if (explicit.isNotEmpty || slot == 'word' || slot == 'meaning') {
        throw StateError('Set the $slot field for $model in Kujirage settings');
      }
      continue;
    }
    if (fields.containsKey(name)) {
      throw StateError('Choose a different field for $slot');
    }
    fields[name] = encode(
      slot == 'meaning' && name == 'Back'
          ? [
              entry[2],
              entry[4],
              sentence,
            ].where((s) => s.isNotEmpty).join('\n\n')
          : values[slot]!,
    );
  }
  void optional(List<String> aliases, String value) {
    final target = field(names, aliases);
    if (target != null) fields.putIfAbsent(target, () => encode(value));
  }

  optional(['Frequency', 'Frequencies'], entry[5]);
  optional(['PitchPosition', 'pitchPositions'], entry[6]);
  optional(
    ['ExpressionFurigana'],
    entry[2].isEmpty || entry[2] == entry[1]
        ? entry[1]
        : '${entry[1]}[${entry[2]}]',
  );
  final tags = settings['tags'] as String;
  final result = await call('addNote', {
    'note': {
      'modelName': model,
      'deckName': deck,
      'fields': fields,
      'tags': (tags.isEmpty ? 'kujirage' : tags).split(RegExp(r'\s+')),
      'options': {'allowDuplicate': settings['allowDuplicate']},
    },
  });
  if (result is! int) throw StateError('Anki did not return a note ID');
  return 'Mined ${entry[1]}';
}
