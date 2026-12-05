import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moonfin/playback/media3_player_backend.dart';
import 'package:moonfin/playback/subtitle_cues.dart';
import 'package:moonfin/ui/widgets/playback/kujirage_captions.dart';
import 'package:moonfin/ui/widgets/playback/kujirage_lookup.dart';

class _Media3 extends Fake implements Media3PlayerBackend {
  final configurations = <List<int>?>[];
  Map<String, dynamic> cue = {};

  @override
  Future<void> setLookupCaptions(List<int>? ranges) async {
    configurations.add(ranges);
  }

  @override
  Future<Map<dynamic, dynamic>?> lookupCaption() async => cue;

  @override
  double get subtitleDelaySeconds => 0;
}

void main() {
  testWidgets(
    'lookup stays active between cues and releases the native view on exit',
    (tester) async {
      final backend = _Media3();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(lookupChannel, (_) async => true);
      addTearDown(
        () => messenger.setMockMethodCallHandler(lookupChannel, null),
      );
      final tapped = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: KujirageCaptions(
            backend: backend,
            subtitleCodec: 'srt',
            style: const SubtitleViewConfiguration(
              style: TextStyle(fontSize: 40),
            ),
            loadCues: () => null,
            onTap: (text, _) => tapped.add(text),
          ),
        ),
      );
      Future<void> cue(String text) async {
        backend.cue = {'text': text};
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
      }

      for (final text in ['猫', '', 'Station', '次の駅']) {
        await cue(text);
        if (text.isEmpty || text == 'Station') {
          expect(find.byType(LookupSentence), findsNothing);
        } else {
          final caption = tester.widget<LookupSentence>(
            find.byType(LookupSentence),
          );
          expect(caption.text, text);
          expect(caption.style.fontSize, 40);
          await tester.tap(find.byType(LookupSentence));
          expect(tapped.last, text);
        }
        expect(backend.configurations, [<int>[]]);
      }
      await tester.pumpWidget(const SizedBox());
      expect(backend.configurations.last, isNull);
    },
  );

  testWidgets(
    'late sidecar load cannot take captions from a replacement track',
    (tester) async {
      final backend = _Media3();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(lookupChannel, (_) async => true);
      addTearDown(
        () => messenger.setMockMethodCallHandler(lookupChannel, null),
      );
      final cues = Completer<List<SubtitleCue>?>();
      await tester.pumpWidget(
        MaterialApp(
          home: KujirageCaptions(
            backend: backend,
            subtitleCodec: 'ass',
            style: const SubtitleViewConfiguration(),
            loadCues: () => cues.future,
            onTap: (_, _) {},
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      cues.complete([const SubtitleCue(1, 3, '猫')]);
      await tester.pump();
      expect(backend.configurations, [<int>[], null]);
    },
  );

  test(
    'sidecar schedule merges overlaps and keeps adjoining lines distinct',
    () {
      expect(
        japaneseCaptionRanges(const [
          SubtitleCue(0, 1, 'Station'),
          SubtitleCue(1, 3, '駅'),
          SubtitleCue(2, 4, '次'),
          SubtitleCue(4, 5.0002, '猫'),
        ]),
        [1000, 4000, 4000, 5001],
      );
    },
  );
}
