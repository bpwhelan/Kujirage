import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/app_update_service.dart';
import '../../l10n/app_localizations.dart';
import '../../util/platform_detection.dart';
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

  final choice = await showStyledPlayerDialog<String>(
    context,
    title: l10n.updateAvailableTitle(update.version),
    showCancel: true,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!PlatformDetection.isTV || Platform.isAndroid)
          _UpdateOption(
            icon: Icons.download_rounded,
            label: l10n.download,
            value: 'download',
          ),
        _UpdateOption(
          icon: Icons.article_outlined,
          label: l10n.readReleaseNotes,
          value: 'notes',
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
            TextButton(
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

class _UpdateOption extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _UpdateOption({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context).pop(value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 22, color: Colors.white70),
            const SizedBox(width: 16),
            Text(
              label,
              style: const TextStyle(fontSize: 15, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}
