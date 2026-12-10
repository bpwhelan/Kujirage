import 'dart:async';

import 'package:flutter/material.dart';

import '../../../lookup/subtitle_dictionary.dart';
import 'kujirage_lookup.dart';

/// Keeps the paused caption and dictionary adjacent so the pointer can travel
/// from a glyph to a definition or the Mine button without closing the lookup.
class HoverLookupCaption extends StatefulWidget {
  const HoverLookupCaption({
    super.key,
    required this.fetch,
    required this.line,
    required this.style,
    required this.align,
    required this.onSession,
  });

  final String line;
  final TextStyle style;
  final TextAlign align;
  final Future<void> Function(Future<void> closed) onSession;

  final FetchDefinitions? fetch;

  @override
  State<HoverLookupCaption> createState() => _HoverLookupCaptionState();
}

class _HoverLookupCaptionState extends State<HoverLookupCaption> {
  Timer? _hover, _leave;
  Completer<void>? _session;
  String _sentence = '';
  int _offset = 0;

  void _enter(String line, int offset) {
    _leave?.cancel();
    _hover?.cancel();
    if (_session != null && offset == _offset) return;
    _hover = Timer(
      Duration(milliseconds: _session == null ? 140 : 50),
      () async {
        if (!mounted) return;
        if (_session != null) {
          setState(() => _offset = offset);
          return;
        }
        if (line != widget.line || line.isEmpty) return;
        final session = Completer<void>();
        setState(() {
          _session = session;
          _sentence = line;
          _offset = offset;
        });
        try {
          await widget.onSession(session.future);
        } finally {
          if (mounted && _session == session) _close();
        }
      },
    );
  }

  void _exit() {
    _hover?.cancel();
    _leave?.cancel();
    _leave = Timer(const Duration(milliseconds: 260), _close);
  }

  void _close() {
    _leave?.cancel();
    _hover?.cancel();
    if (_session == null) return;
    _session!.complete();
    setState(() => _session = null);
  }

  @override
  void dispose() {
    _hover?.cancel();
    _leave?.cancel();
    _session?.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open = _session != null;
    final line = open ? _sentence : widget.line;
    if (line.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (open)
          Flexible(
            child: MouseRegion(
              onEnter: (_) => _leave?.cancel(),
              onExit: (_) => _exit(),
              child: LookupPopup(
                fetch: widget.fetch,
                sentence: line,
                offset: _offset,
                onClose: _close,
              ),
            ),
          ),
        MouseRegion(
          onEnter: (_) => _leave?.cancel(),
          onExit: (_) => _exit(),
          child: LookupSentence(
            line,
            widget.style,
            (offset) => _enter(line, offset),
            hover: true,
            align: widget.align,
          ),
        ),
      ],
    );
  }
}
