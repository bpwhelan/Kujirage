import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:playback_core/playback_core.dart';

import '../../../playback/media3_player_backend.dart';
import '../../../playback/media_kit_player_backend.dart';
import '../../../playback/subtitle_cues.dart';
import '../../../lookup/subtitle_dictionary.dart';
import 'kujirage_lookup.dart';
import 'hover_lookup_caption.dart';

final _japanese = RegExp(
  r'[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff\u{20000}-\u{2fa1f}]',
  unicode: true,
);

bool isJapaneseLookupSentence(String text) => _japanese.hasMatch(text);

/// Sorted, half-open intervals where the sidecar provides tappable text.
List<int> japaneseCaptionRanges(List<SubtitleCue> cues) {
  final ranges = <int>[];
  for (final cue in cues) {
    if (!isJapaneseLookupSentence(cue.text)) continue;
    final start = (cue.start * 1000).ceil();
    final end = (cue.end * 1000).ceil();
    if (end <= start) continue;
    if (ranges.isNotEmpty && start < ranges.last) {
      if (end > ranges.last) ranges.last = end;
    } else {
      ranges.addAll([start, end]);
    }
  }
  return ranges;
}

class KujirageCaptions extends StatefulWidget {
  const KujirageCaptions({
    super.key,
    this.fetch,
    required this.backend,
    required this.subtitleCodec,
    required this.style,
    required this.loadCues,
    required this.onTap,
    this.onHoverSession,
  });
  final PlayerBackend backend;
  final String? subtitleCodec;
  final SubtitleViewConfiguration style;
  final Future<List<SubtitleCue>?>? Function() loadCues;
  final void Function(String, int) onTap;
  final Future<void> Function(Future<void>)? onHoverSession;
  final FetchDefinitions? fetch;

  @override
  State<KujirageCaptions> createState() => _CaptionsState();
}

class _CaptionsState extends State<KujirageCaptions> {
  String _line = '';
  Timer? _timer;
  StreamSubscription<List<String>>? _sub;
  bool _reading = false, _requestedCues = false;
  bool _media3LookupEnabled = false;
  List<SubtitleCue> _cues = [];
  // Furthest end up to each start, so stacked/overlapping ASS lines are found
  // without scanning an entire movie on every clock tick.
  final List<double> _ends = [];

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (await lookupChannel.invokeMethod<bool>('enabled') != true || !mounted) {
      return;
    }
    final backend = widget.backend;
    if (backend is MediaKitPlayerBackend) {
      void receive(List<String> lines) {
        final text = lines.firstOrNull ?? '';
        final line = isJapaneseLookupSentence(text) ? text.trim() : '';
        if (line.isEmpty != _line.isEmpty) {
          unawaited(backend.setLookupCaptionHidden(line.isNotEmpty));
        }
        _show(line);
      }
      _sub = backend.player.stream.subtitle.listen(receive);
      receive(backend.player.state.subtitle);
    } else if (backend is Media3PlayerBackend) {
      _media3LookupEnabled = true;
      await backend.setLookupCaptions(const []);
      if (!mounted) return;
      final codec = widget.subtitleCodec?.trim().toLowerCase();
      if (codec == 'ass' || codec == 'ssa') unawaited(_loadCues(backend));
      _timer = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => _readMedia3(backend),
      );
      await _readMedia3(backend);
    }
  }

  Future<void> _loadCues(Media3PlayerBackend backend) async {
    _requestedCues = true;
    final lines = await widget.loadCues();
    if (!mounted || lines == null) return;
    _cues = lines;
    double end = 0;
    for (final cue in lines) {
      if (cue.end > end) end = cue.end;
      _ends.add(end);
    }
    final ranges = japaneseCaptionRanges(lines);
    if (ranges.isNotEmpty) await backend.setLookupCaptions(ranges);
  }

  String _cueAt(double time) {
    var lo = 0, hi = _cues.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_ends[mid] <= time) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return [
      for (var i = lo; i < _cues.length && _cues[i].start <= time; i++)
        if (_cues[i].end > time) _cues[i].text,
    ].join('\n');
  }

  Future<void> _readMedia3(Media3PlayerBackend backend) async {
    if (_reading) return;
    _reading = true;
    try {
      final state = await backend.lookupCaption();
      if (!mounted) return;
      var text = state?['text'] as String? ?? '';
      if (state?['ass'] == true && text.isEmpty) {
        if (!_requestedCues) unawaited(_loadCues(backend));
        if (state?['sidecar'] == true) {
          final ms = state?['positionMs'] as int? ?? 0;
          text = _cueAt(ms / 1000 - backend.subtitleDelaySeconds);
        }
      }
      _show(isJapaneseLookupSentence(text) ? text : '');
    } finally {
      _reading = false;
    }
  }

  void _show(String text) {
    if (!mounted) return;
    final line = text.trim();
    if (line == _line) return;
    setState(() => _line = line);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    final backend = widget.backend;
    if (_media3LookupEnabled && backend is Media3PlayerBackend) {
      unawaited(backend.setLookupCaptions(null));
    } else if (_line.isNotEmpty && backend is MediaKitPlayerBackend) {
      unawaited(backend.setLookupCaptionHidden(false));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onHoverSession != null) {
      return Align(alignment: Alignment.bottomCenter, child: Padding(
        padding: widget.style.padding,
        child: HoverLookupCaption(fetch: widget.fetch, line: _line, style: widget.style.style,
          align: widget.style.textAlign, onSession: widget.onHoverSession!),
      ));
    }
    if (_line.isEmpty) return const SizedBox.shrink();
    final sentence = _line;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: widget.style.padding,
        child: LookupSentence(
          sentence,
          widget.style.style,
          (offset) => widget.onTap(sentence, offset),
          align: widget.style.textAlign,
        ),
      ),
    );
  }
}
