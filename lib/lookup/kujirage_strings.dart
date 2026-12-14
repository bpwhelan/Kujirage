import '../l10n/app_localizations.dart';

/// Kujirage-specific UI strings kept outside `lib/l10n/` so upstream Weblate
/// localization updates merge cleanly without conflicts.
abstract final class KujirageStrings {
  static const previousSubtitle = 'Previous subtitle';
  static const nextSubtitle = 'Next subtitle';
  static const noPreviousSubtitle = 'Already at the first subtitle';
  static const noNextSubtitle = 'No later subtitle';
  static const subtitleTimingUnavailable =
      'Could not read the timing for this subtitle track';
  static const showSeekBarWhenSkipping = 'Show seek bar when skipping';
  static const showSeekBarWhenSkippingDescription =
      'Turn off to keep the controls hidden when you skip with the remote. Press Down to open them.';

  static String checkForUpdatesSubtitle(AppLocalizations l10n) =>
      l10n.settingsCheckForUpdatesSubtitle.replaceAll('Moonfin', 'Kujirage');
}
