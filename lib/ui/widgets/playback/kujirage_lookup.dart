import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../lookup/lookup_channel.dart';
import '../../../lookup/subtitle_dictionary.dart';
import '../../../util/focus/dpad_keys.dart';
import '../overlay_sheet.dart' show DialogBackSuppressor;
import 'kujirage_remote.dart';

export '../../../lookup/lookup_channel.dart' show lookupChannel;

const _mint = Color(0xff98dfcd);

/// Each recognizer belongs to the span that paints that grapheme. Flutter
/// hit-tests it using the shaped glyph boxes, including on wrapped lines.
class LookupSentence extends StatefulWidget {
  const LookupSentence(
    this.text,
    this.style,
    this.onCharacter, {
    super.key,
    this.hover = false,
    this.start = -1,
    this.end = -1,
    this.align = TextAlign.center,
  });
  final String text;
  final TextStyle style;
  final void Function(int) onCharacter;
  final bool hover;
  final int start, end;
  final TextAlign align;

  @override
  State<LookupSentence> createState() => _LookupSentenceState();
}

class _LookupSentenceState extends State<LookupSentence> {
  final _spans = <(String, int, TapGestureRecognizer)>[];

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(LookupSentence old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _clear();
      _prepare();
    }
  }

  void _prepare() {
    var offset = 0;
    for (final ch in widget.text.characters) {
      final start = offset;
      _spans.add((
        ch,
        start,
        TapGestureRecognizer()..onTap = () => widget.onCharacter(start),
      ));
      offset += ch.length;
    }
  }

  void _clear() {
    for (final span in _spans) {
      span.$3.dispose();
    }
    _spans.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final (ch, offset, recognizer) in _spans)
          TextSpan(
            text: ch,
            recognizer: ch.trim().isEmpty || widget.hover ? null : recognizer,
            mouseCursor: widget.hover && ch.trim().isNotEmpty
                ? SystemMouseCursors.precise
                : null,
            onEnter: widget.hover && ch.trim().isNotEmpty
                ? (_) => widget.onCharacter(offset)
                : null,
            style: offset >= widget.start && offset < widget.end
                ? const TextStyle(
                    color: Colors.black,
                    backgroundColor: _mint,
                    fontWeight: FontWeight.bold,
                  )
                : null,
          ),
      ],
    ),
    textAlign: widget.align,
    style: widget.style,
  );
}

class LookupPopup extends StatefulWidget {
  const LookupPopup({
    super.key,
    required this.fetch,
    required this.sentence,
    required this.offset,
    this.remote,
    this.onClose,
  });
  final FetchDefinitions? fetch;
  final String sentence;
  final int offset;
  final LookupRemote? remote;
  final VoidCallback? onClose;
  @override
  State<LookupPopup> createState() => _LookupPopupState();
}

class _LookupPopupState extends State<LookupPopup> {
  late int _tap, _start;
  int _revision = 0, _page = 0;
  bool _exact = false, _canMine = false, _mining = false;
  List<List<String>> _pages = [];
  String _message = 'Looking up…';
  List<int> _tokens = const [];
  final _characters = <int>[];
  final _scroll = ScrollController();
  Timer? _timer;
  LookupButton? _pressed;
  Duration _pressedAt = Duration.zero;
  bool _held = false;

  late SubtitleDictionary _dictionary;
  bool _failed = false;

  void _step(LookupButton button, {required bool held}) {
    final direction = button.direction;
    if (button.horizontal) {
      final offsets = held ? _characters : _tokens;
      final next = direction < 0
          ? offsets.where((i) => i < _tap).lastOrNull
          : offsets.where((i) => i > _tap).firstOrNull;
      if (next != null) unawaited(_lookup(next));
    } else if (button.vertical && held) {
      if (_scroll.hasClients) {
        final at = _scroll.position;
        _scroll.jumpTo(
          (at.pixels + 65 * direction).clamp(
            at.minScrollExtent,
            at.maxScrollExtent,
          ),
        );
      }
    } else if (button.vertical && _pages.isNotEmpty) {
      _selectPage(_page + direction);
    }
  }

  void _cancelHold() {
    _timer?.cancel();
    _pressed = null;
  }

  void _beginHold(LookupButton button) {
    _timer?.cancel();
    _held = true;
    _step(button, held: true);
    _timer = Timer.periodic(
      const Duration(milliseconds: 135),
      (_) => _step(button, held: true),
    );
  }

  KeyEventResult _remoteKey(FocusNode node, KeyEvent event) {
    final button = widget.remote!.inPopup(event.logicalKey);
    if (button == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _cancelHold();
      _pressed = button;
      _pressedAt = event.timeStamp;
      _held = false;
      if (button.horizontal || button.vertical) {
        _timer = Timer(widget.remote!.holdDelay, () => _beginHold(button));
      }
    } else if (event is KeyRepeatEvent &&
        _pressed == button &&
        !_held &&
        (button.horizontal || button.vertical)) {
      _beginHold(button);
    } else if (event is KeyUpEvent && _pressed == button) {
      _cancelHold();
      if (!event.synthesized && !_held) {
        if (button == LookupButton.exit) {
          if (event.logicalKey.isBackKey) DialogBackSuppressor.markDismissed();
          Navigator.of(context).pop();
        } else if (button == LookupButton.mine) {
          if (_failed) {
            _retry();
          } else if (_canMine && _pages.isNotEmpty) {
            unawaited(_mine());
          }
        } else {
          _step(
            button,
            held: event.timeStamp - _pressedAt >= widget.remote!.holdDelay,
          );
        }
      }
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _cancelHold();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _tap = _start = widget.offset;
    _dictionary = SubtitleDictionary(widget.sentence, widget.fetch);
    lookupChannel.invokeMethod<bool>('miningConfigured').then((enabled) {
      if (mounted) setState(() => _canMine = enabled == true);
    });
    if (widget.remote != null) {
      var offset = 0;
      for (final ch in widget.sentence.characters) {
        _characters.add(offset);
        offset += ch.length;
      }
    }
    _lookup(_tap, firstWord: widget.remote != null);
  }

  @override
  void didUpdateWidget(LookupPopup old) {
    super.didUpdateWidget(old);
    if (old.sentence != widget.sentence || old.fetch != widget.fetch) {
      _dictionary = SubtitleDictionary(widget.sentence, widget.fetch);
      _tokens = const [];
    }
    if (widget.onClose != null &&
        (old.offset != widget.offset ||
            old.sentence != widget.sentence ||
            old.fetch != widget.fetch)) {
      _lookup(widget.offset);
    }
  }

  Future<void> _lookup(int tap, {bool firstWord = false}) async {
    final revision = ++_revision;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _tap = _start = tap;
      _page = 0;
      _pages = [];
      _message = 'Looking up…';
      _failed = false;
    });
    try {
      final words = await _dictionary.words();
      if (!mounted || revision != _revision) return;
      _tokens = words.keys.toList();
      if (firstWord) tap = _tokens.firstOrNull ?? tap;
      final word = await _dictionary.at(
        tap,
        exact: widget.remote != null || _exact,
      );
      if (!mounted || revision != _revision) return;
      setState(() {
        _tap = tap;
        _start = word.start;
        _pages = word.pages;
        _message = 'No definition at this position';
      });
      if (_pages.isNotEmpty && _pages.first[4].isEmpty) await _selectPage(0);
    } on PlatformException catch (e) {
      if (mounted && revision == _revision) {
        setState(() {
          _message = e.message ?? 'Lookup failed';
          _failed = true;
        });
      }
    }
  }

  void _retry() {
    if (_pages.isEmpty) {
      _lookup(_tap, firstWord: widget.remote != null && _tokens.isEmpty);
    } else {
      _selectPage(_page);
    }
  }

  Future<void> _selectPage(int index) async {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _page = index % _pages.length;
      _failed = false;
      _message = 'Loading definition…';
    });
    final row = _pages[_page];
    if (row[4].isNotEmpty) return;
    String? error;
    try {
      await _dictionary.loadPage(_start, row);
    } on PlatformException catch (e) {
      error = e.message ?? 'Could not read definition';
    }
    if (!mounted || _pages.isEmpty || !identical(_pages[_page], row)) return;
    setState(() {
      _failed = error != null;
      _message = error ?? '';
    });
  }

  Future<void> _mine() async {
    if (_mining || _pages.isEmpty || _pages[_page][4].isEmpty) return;
    setState(() => _mining = true);
    try {
      final messenger = ScaffoldMessenger.of(context);
      final message = await lookupChannel.invokeMethod<String>('mine', {
        'sentence': widget.sentence,
        'entry': _pages[_page],
      });
      if (message != null && messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    } on PlatformException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message ?? 'Mining failed')));
      }
    } finally {
      if (mounted) setState(() => _mining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = _pages.isEmpty ? null : _pages[_page];
    final length =
        row?[0].length ??
        widget.sentence.substring(_start).characters.first.length;
    final remote = widget.remote;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(18, 8, 12, 14),
        child: DefaultTextStyle(
          style: const TextStyle(
            color: Colors.white,
            fontSize: 17,
            height: 1.35,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: LookupSentence(
                      widget.sentence,
                      const TextStyle(color: Colors.white, fontSize: 19),
                      _lookup,
                      hover: widget.onClose != null,
                      start: _start,
                      end: _start + length,
                      align: TextAlign.start,
                    ),
                  ),
                  if (remote == null)
                    IconButton(
                      tooltip: 'Close lookup',
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: widget.onClose ?? () => Navigator.pop(context),
                    ),
                ],
              ),
              if (row == null)
                Text(_message, style: const TextStyle(color: _mint))
              else ...[
                Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      row[1],
                      style: const TextStyle(
                        fontSize: 27,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (row[2] != row[1])
                      Text(row[2], style: const TextStyle(color: _mint)),
                    if (row[5].isNotEmpty)
                      Text('#${row[5]}', style: const TextStyle(color: _mint)),
                    if (row[6].isNotEmpty)
                      Text(
                        'Pitch ${row[6]}',
                        style: const TextStyle(color: _mint),
                      ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${row[3]}   ${_page + 1} / ${_pages.length}',
                        style: const TextStyle(color: _mint, fontSize: 14),
                      ),
                    ),
                    if (remote == null && _pages.length > 1) ...[
                      IconButton(
                        tooltip: 'Previous dictionary',
                        icon: const Icon(Icons.chevron_left, color: _mint),
                        onPressed: () => _selectPage(_page - 1),
                      ),
                      IconButton(
                        tooltip: 'Next dictionary',
                        icon: const Icon(Icons.chevron_right, color: _mint),
                        onPressed: () => _selectPage(_page + 1),
                      ),
                    ],
                  ],
                ),
                Text(row[4].isEmpty ? _message : row[4]),
              ],
              if (_failed && remote == null)
                TextButton(onPressed: _retry, child: const Text('Retry')),
              if (_failed && remote != null)
                Text('${remote.label(LookupButton.mine)} to retry'),
              if (remote != null)
                Text(
                  [
                    '${remote.label(LookupButton.previous)} / ${remote.label(LookupButton.next)} move by word · hold for character',
                    '${remote.label(LookupButton.previousDictionary)} / ${remote.label(LookupButton.nextDictionary)} switch dictionary · hold to scroll',
                    if (_canMine && row != null && row[4].isNotEmpty)
                      '${remote.label(LookupButton.mine)} to mine',
                    '${remote.label(LookupButton.exit)} to close',
                  ].join('    '),
                  style: const TextStyle(color: _mint, fontSize: 13),
                )
              else
                Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilterChip(
                      label: const Text('Exact character'),
                      selected: _exact,
                      onSelected: (v) {
                        _exact = v;
                        _lookup(_tap);
                      },
                    ),
                    if (_canMine && row != null && row[4].isNotEmpty)
                      TextButton.icon(
                        icon: const Icon(Icons.add_card),
                        label: const Text('Mine to Anki'),
                        onPressed: _mining ? null : _mine,
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    if (widget.onClose != null) {
      return Material(
        shape: shape,
        color: const Color(0xf51a2028),
        child: content,
      );
    }
    final dialog = Dialog(
      alignment: Alignment.topCenter,
      backgroundColor: const Color(0xf51a2028),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      shape: shape,
      child: content,
    );
    if (remote == null) return dialog;
    return Focus(
      autofocus: true,
      descendantsAreFocusable: false,
      onFocusChange: (focused) {
        if (!focused) _cancelHold();
      },
      onKeyEvent: _remoteKey,
      child: dialog,
    );
  }
}
