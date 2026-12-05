import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/settings/kujirage_lookup_settings.dart';
import 'package:moonfin/ui/widgets/playback/kujirage_lookup.dart';
import 'package:moonfin/ui/widgets/playback/kujirage_remote.dart';

void main() {
  test('remote remapping swaps colliding popup bindings and keeps Open independent', () {
    final remote = LookupRemote()
        .bind(LookupButton.previous, LogicalKeyboardKey.arrowRight)
        .bind(LookupButton.open, LogicalKeyboardKey.arrowRight);
    final saved = LookupRemote.fromSettings({'remoteKeys': remote.encode()});
    expect(saved.key(LookupButton.open), LogicalKeyboardKey.arrowRight);
    expect(saved.inPopup(LogicalKeyboardKey.arrowRight), LookupButton.previous);
    expect(saved.inPopup(LogicalKeyboardKey.arrowLeft), LookupButton.next);
    expect(saved.inPopup(LogicalKeyboardKey.numpadEnter), LookupButton.mine);
    expect(saved.inPopup(LogicalKeyboardKey.escape), LookupButton.exit);
  });

  testWidgets('duplicate Anki mining defaults to on and the switch saves changes', (
    tester,
  ) async {
    bool? allowDuplicate;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(lookupChannel, (call) async {
      switch (call.method) {
        case 'settings':
          return {'allowDuplicate': ?allowDuplicate};
        case 'dictionaries':
          return {'installed': []};
        case 'setAllowDuplicate':
          allowDuplicate = call.arguments as bool;
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(lookupChannel, null),
    );

    await tester.pumpWidget(const MaterialApp(home: KujirageLookupSettings()));
    final setting = find.widgetWithText(
      SwitchListTile,
      'Allow duplicate Anki notes',
    );
    await tester.scrollUntilVisible(setting, 200);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(setting).value, isTrue);

    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(allowDuplicate, isFalse);
    expect(tester.widget<SwitchListTile>(setting).value, isFalse);

    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(allowDuplicate, isTrue);
    expect(tester.widget<SwitchListTile>(setting).value, isTrue);
  });

  testWidgets(
    'TV taps follow tokens, holds follow graphemes, and OK mines the visible dictionary',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(lookupChannel, (call) async {
        calls.add(call);
        if (call.method == 'tokens') return [1, 4];
        if (call.method == 'mine') return null;
        final start = call.arguments['offset'] as int;
        return {
          'start': start,
          'mining': true,
          'message': '',
          'pages': [
            for (final dictionary in ['A', 'B'])
              ['猫', '猫', 'ねこ', dictionary, 'meaning $dictionary', '', ''],
          ],
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(lookupChannel, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => LookupPopup(
                  sentence: '「猫𠮷魚」',
                  offset: 0,
                  remote: LookupRemote(),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(calls.last.arguments['offset'], 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(calls.last.arguments['offset'], 4);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(milliseconds: 520));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(calls.last.arguments['offset'], 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(calls.last.arguments['offset'], 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(find.text('meaning B'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls.last.method, 'mine');
      expect(calls.last.arguments['entry'][3], 'B');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(LookupPopup), findsNothing);
    },
  );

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
