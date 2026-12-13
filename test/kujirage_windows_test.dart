import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/lookup/windows_lookup.dart';
import 'package:moonfin/ui/widgets/playback/hover_lookup_caption.dart';
import 'package:moonfin/ui/widgets/playback/kujirage_lookup.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LoopbackHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'hover opens a word, keeps mining reachable, and closes after leaving',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(lookupChannel, (call) async {
        calls.add(call);
        if (call.method == 'mine') return 'Mined 猫';
        if (call.method == 'tokens') return [0, 1];
        return true;
      });
      var requests = 0;
      Future<List<dynamic>> fetch(
        String text,
        List<int> offsets, {
        String? dictionary,
      }) async {
        requests++;
        return [
          for (final at in offsets)
            {
              'start': at,
              'pages': [
                [text[at], text[at], '', 'Test', 'cat', '', ''],
              ],
            },
        ];
      }

      addTearDown(
        () => messenger.setMockMethodCallHandler(lookupChannel, null),
      );
      var sessions = 0, closed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: HoverLookupCaption(
                fetch: fetch,
                line: '猫だ',
                style: const TextStyle(fontSize: 30),
                align: TextAlign.center,
                onSession: (done) async {
                  sessions++;
                  await done;
                  closed++;
                },
              ),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      final caption = tester.getRect(find.text('猫だ'));
      await mouse.moveTo(caption.centerLeft + const Offset(5, 0));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(sessions, 1);
      expect(find.text('cat'), findsOneWidget);
      // Move along the original subtitle without opening a second pause session.
      await mouse.moveTo(caption.centerRight - const Offset(3, 0));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpAndSettle();
      expect(find.text('だ'), findsWidgets);
      expect(requests, 1);
      final mine = tester.getCenter(find.text('Mine to Anki'));
      await mouse.moveTo(mine);
      await tester.pump(const Duration(milliseconds: 350));
      expect(closed, 0);
      await mouse.down(mine);
      await mouse.up();
      await tester.pump();
      expect(calls.last.method, 'mine');
      expect(calls.last.arguments['sentence'], '猫だ');
      await mouse.moveTo(const Offset(2, 2));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(closed, 1);
      expect(find.byType(LookupPopup), findsNothing);
      await mouse.removePointer();
    },
  );

  test(
    'Windows mines the displayed server definition with the original sentence',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        final backend = WindowsLookupChannel();
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final requests = <Map>[];
        server.listen((request) async {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          requests.add(body);
          final result = switch (body['action']) {
            'modelNames' => ['Basic'],
            'modelFieldNames' => ['Front', 'Back'],
            'deckNames' => ['Japanese'],
            'addNote' => 42,
            _ => null,
          };
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'result': result, 'error': null}));
          await request.response.close();
        });
        final entry = ['食べた', '食べる', 'たべる', '辞典', 'to eat', '', ''];
        await backend.invokeMethod<void>('set', {
          'key': 'anki',
          'value': 'http://127.0.0.1:${server.port}',
        });
        await backend.invokeMethod<void>('setAllowDuplicate', false);
        expect(await backend.invokeMethod<bool>('miningConfigured'), true);
        expect(
          await backend.invokeMethod<String>('mine', {
            'entry': entry,
            'sentence': '🍙食べた',
          }),
          'Mined 食べる',
        );
        final note = requests.last['params']['note'];
        expect(note['fields']['Front'], '食べる');
        expect(note['fields']['Back'], contains('🍙食べた'));
        expect(note['options']['allowDuplicate'], false);
        expect(note['deckName'], 'Japanese');

        // Clearing or switching the AnkiConnect address drops any stale Nagare sentence hint.
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('kujirage.lookup.imported-sentence', 'CustomSentence');
        var current = await backend.invokeMapMethod<String, dynamic>('settings');
        expect(current?['sentenceHint'], 'CustomSentence');

        await backend.invokeMethod<void>('set', {'key': 'anki', 'value': ''});
        current = await backend.invokeMapMethod<String, dynamic>('settings');
        expect(current?['sentenceHint'], '');
      }, _LoopbackHttp());
    },
  );
}
