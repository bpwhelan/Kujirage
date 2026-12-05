import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/subtitle_cues.dart';
import 'package:moonfin/ui/widgets/playback/english_subtitle_peek.dart';

void main() {
  test('selects full English dialogue before signs and image tracks', () {
    Map<String, dynamic> stream(
      int index,
      String lang,
      String codec, [
      String? title,
    ]) => {
      'Index': index,
      'Type': 'Subtitle',
      'Language': lang,
      'Codec': codec,
      'Title': title,
    };
    final tracks = [
      stream(1, 'eng', 'pgssub'),
      stream(2, 'jpn', 'ass'),
      stream(3, 'eng', 'ass', 'Signs & Songs'),
      stream(4, 'en-US', 'srt'),
    ];
    expect(englishSubtitleIndex(tracks), 4);
    expect(englishSubtitleIndex(tracks.take(2).toList()), isNull);
  });

  testWidgets(
    'tap shows both overlapping lines, another request restarts the timeout',
    (tester) async {
      final requests = StreamController<double?>.broadcast(sync: true);
      addTearDown(requests.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: EnglishSubtitlePeek(
              primaryIndex: 1,
              englishIndex: 2,
              readPosition: () => 2,
              requests: requests.stream,
              showButton: true,
              loadTrack: (index) async => index == 1
                  ? const [SubtitleCue(0, 20, '看板'), SubtitleCue(2, 5, 'こんばんは')]
                  : const [
                      SubtitleCue(1, 2, 'Earlier'),
                      SubtitleCue(2.1, 3, 'Good'),
                      SubtitleCue(3, 5, 'evening.'),
                      SubtitleCue(5, 6, 'Later'),
                    ],
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Show English subtitle'));
      await tester.pump();
      expect(find.text('Good\nevening.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      requests.add(2);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Good\nevening.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Good\nevening.'), findsNothing);
    },
  );

  testWidgets('seeking dismisses an in-flight TV request', (tester) async {
    final requests = StreamController<double?>.broadcast(sync: true);
    final english = Completer<List<SubtitleCue>?>();
    addTearDown(requests.close);
    await tester.pumpWidget(
      MaterialApp(
        home: EnglishSubtitlePeek(
          primaryIndex: null,
          englishIndex: 2,
          readPosition: () => 3,
          requests: requests.stream,
          showButton: false,
          loadTrack: (_) => english.future,
        ),
      ),
    );
    expect(find.byTooltip('Show English subtitle'), findsNothing);
    requests.add(3);
    await tester.pump();
    expect(find.text('Reading English subtitle…'), findsOneWidget);
    requests.add(null);
    english.complete(const [SubtitleCue(2, 4, 'Old line')]);
    await tester.pump();
    expect(find.text('Old line'), findsNothing);
    expect(find.text('Reading English subtitle…'), findsNothing);
  });
}
