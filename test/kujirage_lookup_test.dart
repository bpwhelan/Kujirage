import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/widgets/playback/kujirage_lookup.dart';

void main() {
  testWidgets('both halves of a wrapped glyph select its UTF-16 start', (
    tester,
  ) async {
    final offsets = <int>[];
    const text = '猫𠮷野家猫魚食';
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 74,
            child: LookupSentence(
              text,
              const TextStyle(fontSize: 20),
              offsets.add,
            ),
          ),
        ),
      ),
    );
    final p = tester.renderObject<RenderParagraph>(find.byType(RichText));
    final first = p
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 1),
        )
        .first;
    for (final (start, end) in [(1, 3), (6, 7)]) {
      final box = p
          .getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: end),
          )
          .first
          .toRect();
      if (start == 6) expect(box.top, greaterThan(first.top));
      for (final f in [0.15, 0.85]) {
        await tester.tapAt(
          p.localToGlobal(Offset(box.left + box.width * f, box.center.dy)),
        );
        expect(offsets.last, start);
      }
    }
  });

  testWidgets(
    'exact lookup, dictionary paging and mining use the displayed entry',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(lookupChannel, (call) async {
        calls.add(call);
        if (call.method == 'mine') return null;
        final exact = call.arguments['exact'] == true;
        return {
          'start': exact ? 2 : 1,
          'mining': true,
          'message': '',
          'pages': [
            for (final dict in ['First', 'Second'])
              [
                exact ? '本' : '日本',
                exact ? '本' : '日本',
                '',
                dict,
                'from $dict',
                '2',
                '',
              ],
          ],
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(lookupChannel, null),
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: LookupPopup(sentence: '猫日本', offset: 2)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('日本'), findsOneWidget);
      await tester.tap(find.byTooltip('Next dictionary'));
      await tester.pump();
      expect(find.text('from Second'), findsOneWidget);
      await tester.tap(find.text('Mine to Anki'));
      await tester.pumpAndSettle();
      expect(calls.last.arguments['sentence'], '猫日本');
      expect(calls.last.arguments['entry'][3], 'Second');
      await tester.tap(find.text('Exact character'));
      await tester.pumpAndSettle();
      expect(calls.last.arguments['exact'], true);
      expect(calls.last.arguments['offset'], 2);
      expect(find.text('本'), findsOneWidget);
    },
  );
}
