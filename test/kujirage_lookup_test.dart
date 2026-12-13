import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/settings/kujirage_lookup_settings.dart';
import 'package:moonfin/ui/widgets/playback/kujirage_lookup.dart';
import 'package:moonfin/ui/widgets/playback/kujirage_remote.dart';
import 'package:moonfin/ui/widgets/settings/preference_tiles.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  testWidgets(
    'Jellyfin lookup is opt-in and the duplicate mining preference still saves',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = PreferenceStore();
      await store.init();
      final prefs = UserPreferences(store);
      GetIt.instance.registerSingleton(
        prefs,
        dispose: (prefs) => prefs.dispose(),
      );
      addTearDown(() => GetIt.instance.unregister<UserPreferences>());
      bool? allowDuplicate;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(lookupChannel, (call) async {
        switch (call.method) {
          case 'settings':
            return {'allowDuplicate': ?allowDuplicate};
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

      await tester.pumpWidget(
        const MaterialApp(home: KujirageLookupSettings()),
      );
      final source = find.widgetWithText(
        SwitchListTile,
        'Use Jellyfin dictionaries',
      );
      expect(tester.widget<SwitchListTile>(source).value, isFalse);
      expect(find.text('Import Yomitan ZIP'), findsOneWidget);
      await tester.tap(source);
      await tester.pumpAndSettle();
      expect(prefs.get(UserPreferences.useJellyfinDictionaries), isTrue);
      expect(find.text('Import Yomitan ZIP'), findsNothing);
      await tester.tap(source);
      await tester.pumpAndSettle();
      expect(prefs.get(UserPreferences.useJellyfinDictionaries), isFalse);
      expect(find.text('Import Yomitan ZIP'), findsOneWidget);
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
    },
  );

  testWidgets(
    'TV defaults to Jellyfin dictionaries, highlights focused Kujirage settings, and puts AnkiConnect before optional Nagare import',
    (tester) async {
      PlatformDetection.setTvMode(true);
      addTearDown(() => PlatformDetection.setTvMode(false));

      SharedPreferences.setMockInitialValues({});
      final store = PreferenceStore();
      await store.init();
      final prefs = UserPreferences(store);
      GetIt.instance.registerSingleton(
        prefs,
        dispose: (prefs) => prefs.dispose(),
      );
      addTearDown(() => GetIt.instance.unregister<UserPreferences>());

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(lookupChannel, (call) async {
        switch (call.method) {
          case 'settings':
            return <String, dynamic>{'enabled': true, 'allowDuplicate': true};
          case 'enable':
          case 'set':
          case 'setAllowDuplicate':
            return null;
          default:
            throw MissingPluginException(call.method);
        }
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(lookupChannel, null),
      );

      expect(prefs.get(UserPreferences.useJellyfinDictionaries), isTrue);

      await tester.pumpWidget(
        const MaterialApp(
          home: SettingsListTypography(child: KujirageLookupSettings()),
        ),
      );
      await tester.pumpAndSettle();

      Color? highlightColorOf(String label) {
        final highlight = find.ancestor(
          of: find.text(label),
          matching: find.byType(TvFocusHighlight),
        );
        expect(highlight, findsOneWidget);
        final container = tester.widget<AnimatedContainer>(
          find.descendant(
            of: highlight,
            matching: find.byType(AnimatedContainer),
          ),
        );
        return (container.decoration as BoxDecoration?)?.color;
      }

      // On TV, server dictionaries are enabled by default and local tools are hidden.
      final serverSwitch = find.widgetWithText(
        SwitchListTile,
        'Use Jellyfin dictionaries',
      );
      expect(tester.widget<SwitchListTile>(serverSwitch).value, isTrue);
      expect(find.text('Import Yomitan ZIP'), findsNothing);

      // Focus starts on the first tile and highlights visibly even under SettingsListTypography.
      expect(
        highlightColorOf('Japanese subtitle lookup'),
        AppColorScheme.buttonFocused,
      );
      expect(
        highlightColorOf('Remote buttons'),
        isNot(AppColorScheme.buttonFocused),
      );

      // Moving down shifts the visible focus highlight to Remote buttons, and Select expands it.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        highlightColorOf('Remote buttons'),
        AppColorScheme.buttonFocused,
      );
      expect(
        highlightColorOf('Japanese subtitle lookup'),
        isNot(AppColorScheme.buttonFocused),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('Open lookup'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('Open lookup'), findsNothing);

      // Moving down highlights Use Jellyfin dictionaries and Select switches to local dictionaries.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        highlightColorOf('Use Jellyfin dictionaries'),
        AppColorScheme.buttonFocused,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(prefs.get(UserPreferences.useJellyfinDictionaries), isFalse);
      expect(find.text('Import Yomitan ZIP'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('Import Yomitan ZIP'),
          matching: find.byType(TvFocusHighlight),
        ),
        findsOneWidget,
      );

      // Switch back to server dicts so AnkiConnect and Nagare sections are easy to scroll through.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(prefs.get(UserPreferences.useJellyfinDictionaries), isTrue);

      await tester.scrollUntilVisible(find.text('AnkiConnect'), 200);
      await tester.pumpAndSettle();
      final ankiY = tester.getTopLeft(find.text('AnkiConnect')).dy;

      await tester.scrollUntilVisible(
        find.text('Nagare import (optional)'),
        200,
      );
      await tester.pumpAndSettle();
      expect(find.text('Nagare import (optional)'), findsOneWidget);
      if (find.text('AnkiConnect').evaluate().isNotEmpty) {
        expect(
          tester.getTopLeft(find.text('Nagare import (optional)')).dy,
          greaterThan(tester.getTopLeft(find.text('AnkiConnect')).dy),
        );
      } else {
        // Scrolled past AnkiConnect to reach Nagare below it.
        expect(ankiY, greaterThanOrEqualTo(0));
      }
    },
  );

  testWidgets(
    'TV taps follow tokens, holds follow graphemes, and OK mines the visible dictionary',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(lookupChannel, (call) async {
        calls.add(call);
        if (call.method == 'tokens') return [1, 4];
        return call.method == 'miningConfigured' ? true : null;
      });
      final requests = <List<int>>[];
      Future<List<dynamic>> fetch(
        String text,
        List<int> offsets, {
        String? dictionary,
      }) async {
        requests.add(offsets);
        return [
          for (final at in offsets)
            {
              'start': at,
              'pages': [
                for (final dictionary in ['A', 'B'])
                  [
                    text.substring(at).characters.first,
                    text.substring(at).characters.first,
                    '',
                    dictionary,
                    'meaning $dictionary',
                    '',
                    '',
                  ],
              ],
            },
        ];
      }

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
                  fetch: fetch,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('猫'), findsWidgets);
      expect(requests.length, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('魚'), findsWidgets);
      expect(requests.length, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(milliseconds: 520));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('𠮷'), findsWidgets);
      expect(requests.length, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('𠮷'), findsWidgets);
      expect(requests.length, 2);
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
        if (call.method == 'tokens') return [0, 1, 2];
        return call.method == 'miningConfigured' ? true : null;
      });
      final requests = <String>[];
      Future<List<dynamic>> fetch(
        String text,
        List<int> offsets, {
        String? dictionary,
      }) async {
        requests.add(dictionary ?? text);
        if (dictionary != null) {
          return [
            {
              'start': 0,
              'pages': [
                ['日本', '日本', '', dictionary, 'from $dictionary', '2', ''],
              ],
            },
          ];
        }
        final word = text == '本' ? '本' : '日本';
        return [
          if (text == '猫日本') {'start': 0, 'pages': []},
          {
            'start': text == '本' ? 0 : 1,
            'pages': [
              for (final dict in ['First', 'Second'])
                [
                  word,
                  word,
                  '',
                  dict,
                  dict == 'Second' ? '' : 'from $dict',
                  '2',
                  '',
                ],
            ],
          },
        ];
      }

      addTearDown(
        () => messenger.setMockMethodCallHandler(lookupChannel, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LookupPopup(sentence: '猫日本', offset: 2, fetch: fetch),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('日本'), findsOneWidget);
      await tester.tap(find.byTooltip('Next dictionary'));
      await tester.pump();
      expect(find.text('from Second'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous dictionary'));
      await tester.pump();
      await tester.tap(find.byTooltip('Next dictionary'));
      await tester.pump();
      expect(requests, ['猫日本', 'Second']);
      await tester.tap(find.text('Mine to Anki'));
      await tester.pumpAndSettle();
      expect(calls.last.arguments['sentence'], '猫日本');
      expect(calls.last.arguments['entry'][3], 'Second');
      await tester.tap(find.text('Exact character'));
      await tester.pumpAndSettle();
      expect(requests, ['猫日本', 'Second', '本']);
      expect(find.text('本'), findsOneWidget);
    },
  );
}
