import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/app_update_service.dart';
import '../../l10n/app_localizations.dart';
import '../../util/focus/dpad_keys.dart';
import '../../util/platform_detection.dart';
import 'adaptive/adaptive_dialog.dart';
import 'settings/preference_tiles.dart';
import 'track_selector_dialog.dart';

/// Checks for an update and shows the dialog or an appropriate snackbar.
Future<void> checkAndShowUpdateResult(BuildContext context) async {
  final result = await GetIt.instance<AppUpdateService>()
      .checkForUpdateNowDetailed();
  if (!context.mounted) return;

  final update = result.update;
  if (update != null) {
    await showAppUpdateDialog(context, update);
    return;
  }

  final l10n = AppLocalizations.of(context);
  final message = switch (result.status) {
    DesktopUpdateCheckStatus.upToDate => l10n.youAreUpToDate,
    DesktopUpdateCheckStatus.checkFailed => l10n.couldNotCheckForUpdates,
    DesktopUpdateCheckStatus.unsupportedPlatform =>
      l10n.updateChecksNotSupported,
    DesktopUpdateCheckStatus.managedByStore => l10n.updateChecksNotSupported,
    DesktopUpdateCheckStatus.disabledByPreference =>
      l10n.updateNotificationsDisabled,
    DesktopUpdateCheckStatus.rateLimited => l10n.pleaseWaitBeforeChecking,
    DesktopUpdateCheckStatus.alreadyNotified => l10n.latestUpdateAlreadyShown,
    DesktopUpdateCheckStatus.updateAvailable => l10n.updateAvailable,
  };
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
  );
}

Future<void> showAppUpdateDialog(
  BuildContext context,
  DesktopUpdateInfo update,
) async {
  final l10n = AppLocalizations.of(context);

  final showDownload = !PlatformDetection.isTV || Platform.isAndroid;
  var picked = false;
  void pick(BuildContext dialogContext, String? value) {
    if (picked) return;
    picked = true;
    Navigator.of(dialogContext).pop(value);
  }

  final choice = await showStyledPlayerDialog<String>(
    context,
    title: l10n.updateAvailableTitle(update.version),
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showDownload)
          _UpdateOption(
            icon: Icons.download_rounded,
            label: l10n.download,
            autofocus: true,
            onSelected: () => pick(ctx, 'download'),
          ),
        _UpdateOption(
          icon: Icons.article_outlined,
          label: l10n.readReleaseNotes,
          autofocus: !showDownload,
          onSelected: () => pick(ctx, 'notes'),
        ),
        const SizedBox(height: 4),
        Container(height: 1, color: Colors.white.withValues(alpha: 0.08)),
        const SizedBox(height: 4),
        _UpdateOption(
          icon: Icons.close_rounded,
          label: l10n.cancel,
          dimmed: true,
          onSelected: () => pick(ctx, null),
        ),
      ],
    ),
  );

  if (choice == null || !context.mounted) return;

  if (choice == 'download') {
    await downloadAppUpdate(context, update);
  } else {
    await launchUrl(
      Uri.parse(update.releaseNotesUrl),
      mode: LaunchMode.externalApplication,
    );
  }
}

Future<void> downloadAppUpdate(
  BuildContext context,
  DesktopUpdateInfo update,
) async {
  if (!(Platform.isAndroid || Platform.isWindows) ||
      !update.downloadUri.isScheme('https')) {
    await launchUrl(update.downloadUri, mode: LaunchMode.externalApplication);
    return;
  }
  await showStyledPlayerDialog<void>(
    context,
    title: AppLocalizations.of(context).updating,
    barrierDismissible: false,
    builder: (_) => _UpdateDownload(update: update),
  );
}

class _UpdateDownload extends StatefulWidget {
  const _UpdateDownload({required this.update});

  final DesktopUpdateInfo update;

  @override
  State<_UpdateDownload> createState() => _UpdateDownloadState();
}

class _UpdateDownloadState extends State<_UpdateDownload> {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  double? _progress;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _download();
  }

  @override
  void dispose() {
    _client.close(force: true);
    super.dispose();
  }

  Future<void> _download() async {
    File? partial;
    try {
      final cache = await getTemporaryDirectory();
      final dir = await Directory('${cache.path}/updates')
          .create(recursive: true);
      final file = File(
        '${dir.path}/${Platform.isAndroid ? "Kujirage.apk" : "moonfin_updater.exe"}',
      );
      final staging = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.part',
      );
      partial = staging;
      final request = await _client.getUrl(widget.update.downloadUri);
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Download returned ${response.statusCode}');
      }

      final length = response.contentLength;
      var received = 0;
      final stream = response.timeout(const Duration(seconds: 30)).map((chunk) {
        received += chunk.length;
        if (mounted && length > 0) {
          setState(() => _progress = received / length);
        }
        return chunk;
      });
      await stream.pipe(staging.openWrite());
      if (!mounted) return;
      if (received == 0 || (length >= 0 && length != received)) {
        throw const FormatException('Incomplete update');
      }
      final expected = widget.update.digest;
      if (expected != null &&
          expected != 'sha256:${await sha256.bind(staging.openRead()).first}') {
        throw const FormatException('Update checksum mismatch');
      }
      if (!mounted) return;
      await staging.rename(file.path);
      if (!mounted) return;
      if (Platform.isAndroid) {
        await const MethodChannel('kujirage/updates')
            .invokeMethod<void>('install');
        if (mounted) Navigator.of(context).pop();
      } else {
        await Process.start(file.path, [], mode: ProcessStartMode.detached);
        exit(0);
      }
    } catch (e) {
      debugPrint('In-app update failed: $e');
      if (mounted) setState(() => _failed = true);
    } finally {
      _client.close(force: true);
      try {
        if (partial != null && await partial.exists()) await partial.delete();
      } on FileSystemException catch (e) {
        debugPrint('Could not remove partial update: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final progress = _progress;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_failed) ...[
            Text(l10n.updateDownloadFailed),
            const SizedBox(height: 12),
            adaptiveDialogAction(
              autofocus: true,
              focusRingColor: AppColorScheme.accent,
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.close),
            ),
          ] else ...[
            LinearProgressIndicator(value: progress),
            if (progress != null) Text('${(progress * 100).round()}%'),
          ],
        ],
      ),
    );
  }
}

class _UpdateOption extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onSelected;
  final bool autofocus;
  final bool dimmed;

  const _UpdateOption({
    required this.icon,
    required this.label,
    required this.onSelected,
    this.autofocus = false,
    this.dimmed = false,
  });

  @override
  State<_UpdateOption> createState() => _UpdateOptionState();
}

class _UpdateOptionState extends State<_UpdateOption> {
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (!event.logicalKey.isSelectKey) return KeyEventResult.ignored;
        if (event is KeyDownEvent) widget.onSelected();
        return KeyEventResult.handled;
      },
      child: TvFocusHighlight(
        quiet: true,
        outerPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        builder: (context, focused) {
          final invert = focused && settingsTileInvertsOnFocus;
          final labelColor = invert
              ? AppColors.black.withValues(alpha: 0.87)
              : widget.dimmed
              ? Colors.white.withValues(alpha: 0.65)
              : Colors.white;
          final iconColor = invert
              ? AppColors.black.withValues(alpha: 0.65)
              : widget.dimmed
              ? Colors.white.withValues(alpha: 0.5)
              : Colors.white70;
          return InkWell(
            focusNode: _focusNode,
            autofocus: widget.autofocus,
            focusColor: Colors.transparent,
            borderRadius: AppRadius.circular(12),
            onTap: widget.onSelected,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(widget.icon, size: 22, color: iconColor),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: focused
                            ? FontWeight.w600
                            : FontWeight.normal,
                        color: labelColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
