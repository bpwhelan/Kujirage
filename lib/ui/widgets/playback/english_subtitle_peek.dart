import 'dart:async';

import 'package:flutter/material.dart';

import '../../../playback/subtitle_cues.dart';
import '../../../util/language_matching.dart';
import '../../../util/subtitle_track_logic.dart';

int? englishSubtitleIndex(List<Map<String, dynamic>> streams) {
  int? fallback;
  for (final stream in streams) {
    final index = stream['Index'];
    if (index is! int ||
        stream['Type'] != 'Subtitle' ||
        !languageMatchesPreferred(stream['Language'] as String?, 'en', 'eng') ||
        !isTextSubtitleStream(stream)) {
      continue;
    }
    final title = '${stream['Title'] ?? ''} ${stream['DisplayTitle'] ?? ''}';
    if (!isForcedSubtitleStream(stream) &&
        !isSpecialSubtitleStream(stream) &&
        !RegExp(r'\b(signs|songs)\b', caseSensitive: false).hasMatch(title)) {
      return index;
    }
    fallback ??= index;
  }
  return fallback;
}

/// Shows a snapshot of the requested line above the normal subtitle renderer.
class EnglishSubtitlePeek extends StatefulWidget {
  const EnglishSubtitlePeek({
    super.key,
    required this.englishIndex,
    required this.primaryIndex,
    required this.loadTrack,
    required this.readPosition,
    required this.requests,
    required this.showButton,
  });

  final int? englishIndex, primaryIndex;
  final Future<List<SubtitleCue>?>? Function(int index) loadTrack;
  final double Function() readPosition;
  final Stream<double?> requests;
  final bool showButton;

  @override
  State<EnglishSubtitlePeek> createState() => _EnglishSubtitlePeekState();
}

class _EnglishSubtitlePeekState extends State<EnglishSubtitlePeek> {
  late final StreamSubscription<double?> _requests;
  Timer? _timeout;
  String? _text;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _requests = widget.requests.listen(_show);
  }

  Future<void> _show(double? position) async {
    final revision = ++_revision;
    _timeout?.cancel();
    if (position == null) {
      if (_text != null) setState(() => _text = null);
      return;
    }
    final english = widget.englishIndex;
    String text;
    if (english == null) {
      text = 'No English text subtitle track';
    } else {
      final primary = widget.primaryIndex;
      setState(() => _text = 'Reading English subtitle…');
      final (anchors, lines) = await (
        Future<List<SubtitleCue>?>.value(
          primary == null || primary == english
              ? null
              : widget.loadTrack(primary),
        ),
        Future<List<SubtitleCue>?>.value(widget.loadTrack(english)),
      ).wait;
      if (!mounted || revision != _revision) return;
      if (lines == null) {
        text = 'Could not read English subtitle';
      } else {
        final match = matchingEnglishText(anchors ?? const [], lines, position);
        text = match.isEmpty ? 'No English subtitle at this position' : match;
      }
    }
    setState(() => _text = text);
    _timeout = Timer(
      const Duration(seconds: 3),
      () => setState(() => _text = null),
    );
  }

  @override
  void dispose() {
    _requests.cancel();
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Stack(
      children: [
        if (_text case final text?)
          Align(
            alignment: Alignment.topCenter,
            child: IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Text(
                      text,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (widget.showButton &&
            widget.englishIndex != null &&
            widget.englishIndex != widget.primaryIndex)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton.filled(
                tooltip: 'Show English subtitle',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.translate),
                onPressed: () => _show(widget.readPosition()),
              ),
            ),
          ),
      ],
    ),
  );
}
