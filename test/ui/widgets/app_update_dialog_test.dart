import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/app_update_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/ui/widgets/app_update_dialog.dart';
import 'package:moonfin/ui/widgets/settings/preference_tiles.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:moonfin_design/moonfin_design.dart';

void main() {
  final update = DesktopUpdateInfo(
    version: '3.2.1',
    downloadUri: Uri.parse('https://example.invalid/Kujirage-Android.apk'),
    releaseNotesUrl: 'https://example.invalid/notes',
  );

  testWidgets(
    'showAppUpdateDialog highlights focused options on TV and closes on Select Cancel',
    (tester) async {
      PlatformDetection.setTvMode(true);
      addTearDown(() => PlatformDetection.setTvMode(false));

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsListTypography(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      unawaited(showAppUpdateDialog(context, update)),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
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

      // First visible option autofocuses and highlights brightly on TV.
      final firstLabel = find.text('Download').evaluate().isNotEmpty
          ? 'Download'
          : 'Read Release Notes';
      expect(highlightColorOf(firstLabel), AppColorScheme.buttonFocused);
      expect(highlightColorOf('Cancel'), isNot(AppColorScheme.buttonFocused));

      // Moving down through the choices highlights Cancel clearly.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      if (firstLabel == 'Download') {
        expect(
          highlightColorOf('Read Release Notes'),
          AppColorScheme.buttonFocused,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(highlightColorOf('Cancel'), AppColorScheme.buttonFocused);
      expect(
        highlightColorOf(firstLabel),
        isNot(AppColorScheme.buttonFocused),
      );

      // Selecting Cancel closes the dialog cleanly.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('Cancel'), findsNothing);
    },
  );
}
