part of 'video_player_screen.dart';

extension _KujirageVideoPlayer on _VideoPlayerScreenState {
  bool get _keepSeekBarHidden =>
      !_controlsVisible &&
      PlatformDetection.isAndroid &&
      PlatformDetection.isTV &&
      !_prefs.get(UserPreferences.showSeekBarWhenSkipping);

  bool get _canPeek =>
      ((!_controlsVisible && !_isSeeking) ||
          (PlatformDetection.isTV && _tvSeekbarFocus.hasPrimaryFocus)) &&
      !_showNextUp &&
      !_isOsdLocked &&
      !_isInPiP &&
      !_routeCovered &&
      !_castOwnsTransport &&
      !_isCurrentPreroll &&
      !_isCinemaSkipVisible &&
      (_activeMediaKitBackend != null || _activeMedia3Backend != null);

  double _subtitlePosition() {
    final backend = _activeBackend!;
    final position = _isSeeking ? _scrubBasePosition : backend.position;
    return position.inMicroseconds / 1000000 - backend.subtitleDelaySeconds;
  }

  Future<void> _loadLookupRemote() async {
    final settings = await lookupChannel.invokeMapMethod<String, dynamic>(
      'settings',
    );
    if (mounted && settings?['enabled'] == true) {
      _lookupRemote = LookupRemote.fromSettings(settings!);
    }
  }

  KeyEventResult _handleLookupButton(KeyEvent event) {
    final remote = _lookupRemote;
    if (remote == null ||
        LookupRemote.normalize(event.logicalKey) !=
            remote.key(LookupButton.open)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      _lookupPress = _canPeek
          ? (time: event.timeStamp, position: _subtitlePosition())
          : null;
    }
    final press = _lookupPress;
    if (press == null) return KeyEventResult.ignored;
    if (event is KeyUpEvent) {
      _lookupPress = null;
      if (_canPeek && !event.synthesized) {
        if (event.timeStamp - press.time >= remote.holdDelay) {
          _englishPeekRequests.add(press.position);
        } else {
          unawaited(_openLookup(remote: remote));
        }
      }
    }
    return KeyEventResult.handled;
  }

  bool get _canSeekSubtitles {
    final index = _manager.subtitleStreamIndex;
    return index != null &&
        index >= 0 &&
        !_castOwnsTransport &&
        !_isCurrentPreroll &&
        _activeBackend != null &&
        _currentPlaybackMediaStreams().any(
          (stream) =>
              stream['Type'] == 'Subtitle' &&
              stream['Index'] == index &&
              isTextSubtitleStream(stream),
        );
  }

  void _quickRewind({bool withIndicator = false}) {
    void timedRewind() {
      final ms = -_prefs.get(UserPreferences.skipBackLength);
      _seekRelative(ms, showControls: false);
      if (withIndicator) _showSkipIndicator(ms);
    }

    if (!_canSeekSubtitles) {
      timedRewind();
      return;
    }
    unawaited(
      _seekSubtitle(
        forward: false,
        onUnavailable: timedRewind,
        withIndicator: withIndicator,
      ),
    );
  }

  Future<void> _seekSubtitle({
    required bool forward,
    VoidCallback? onUnavailable,
    bool withIndicator = false,
  }) async {
    final backend = _activeBackend;
    final item = _queue.currentItem;
    final resolution = _manager.currentResolution;
    final stream = _manager.subtitleStreamIndex;
    if (backend == null || _castOwnsTransport || _isCurrentPreroll) return;
    _noteViewerActivity();
    final position = _directSeekTarget ?? _transportPosition;
    final scrubId = _scrubSeekCommitId;
    final lastSeek = _lastSeekTime;
    final loading = SubtitleCueLoader.load(
      _manager,
      stream,
      client: item is AggregatedItem ? _clientForItem(item) : null,
      itemId: item is AggregatedItem ? item.id : null,
    );
    // A slow first fetch can still fill the cache for the next press.
    final cues = onUnavailable == null
        ? await loading
        : await loading?.timeout(
            const Duration(seconds: 2),
            onTimeout: () => null,
          );
    if (!mounted ||
        scrubId != _scrubSeekCommitId ||
        lastSeek != _lastSeekTime ||
        !identical(backend, _activeBackend) ||
        !identical(item, _queue.currentItem) ||
        _castOwnsTransport ||
        !identical(resolution, _manager.currentResolution) ||
        stream != _manager.subtitleStreamIndex) {
      return;
    }
    final from = _directSeekTarget ?? position;
    final target = cues == null
        ? null
        : adjacentSubtitleStart(
            cues,
            from,
            forward: forward,
            delaySeconds: backend.subtitleDelaySeconds,
          );
    if (target == null ||
        (_state.duration > Duration.zero && target >= _state.duration)) {
      if (onUnavailable != null) {
        onUnavailable();
        return;
      }
      _showPlayerToast(
        cues == null
            ? KujirageStrings.subtitleTimingUnavailable
            : forward
            ? KujirageStrings.noNextSubtitle
            : KujirageStrings.noPreviousSubtitle,
      );
      return;
    }
    _suppressSeekPrompts();
    if (withIndicator) _showSkipIndicator((target - from).inMilliseconds);
    await _seekDirect(target);
  }

  Future<String> _readRemoteCaption(PlayerBackend backend, int? stream) async {
    // Read the native renderer at the paused frame. Some ASS/sidecar renderers
    // expose only timed track events, which the subtitle timeline already loads.
    // A scrub preview can point to a different line from the paused renderer.
    final preview = _isSeeking ? _scrubBasePosition : null;
    final position = preview ?? backend.position;
    String text = '';
    if (preview == null && backend is MediaKitPlayerBackend) {
      text = await backend.lookupCaption();
    }
    if (preview == null && backend is Media3PlayerBackend) {
      final cue = await backend.lookupCaption();
      text = cue?['text'] as String? ?? '';
    }
    if (text.trim().isNotEmpty) return text.trim();
    final item = _queue.currentItem;
    final cues = await SubtitleCueLoader.load(
      _manager,
      stream,
      client: item is AggregatedItem ? _clientForItem(item) : null,
      itemId: item is AggregatedItem ? item.id : null,
    );
    if (cues == null) return '';
    final at = position.inMicroseconds / 1000000 - backend.subtitleDelaySeconds;
    return [
      for (final cue in cues)
        if (cue.start <= at && at < cue.end) cue.text,
    ].join('\n').trim();
  }

  FetchDefinitions? _dictionaryFor(dynamic item) {
    if (!_prefs.get(UserPreferences.useJellyfinDictionaries)) {
      return localDictionaries.lookup;
    }
    final serverId = _serverIdForQueueItem(item);
    final client = serverId == null
        ? GetIt.instance<MediaServerClient>()
        : _clientFactory.getClientIfExists(serverId);
    final server = client is ConnectivityAwareMediaServerClient
        ? client.onlineClient
        : client;
    return server is JellyfinMediaServerClient ? server.lookupSubtitle : null;
  }

  Future<void> _openLookup({
    String? sentence,
    int offset = 0,
    LookupRemote? remote,
    Future<void>? hoverClosed,
  }) async {
    final backend = _activeBackend;
    if (_lookupOpen || _isInPiP || backend == null) return;
    final stream = _manager.subtitleStreamIndex;
    if (remote != null && (stream == null || stream < 0)) {
      _showPlayerToast('Select a Japanese text subtitle track first');
      return;
    }
    _lookupOpen = true;
    final item = _queue.currentItem;
    final resume = _state.isPlaying;
    bool sameItem() =>
        identical(backend, _activeBackend) &&
        identical(item, _queue.currentItem) &&
        stream == _manager.subtitleStreamIndex;
    try {
      if (resume) await _manager.pause();
      if (!mounted || !sameItem() || _routeCovered) return;
      if (hoverClosed != null) {
        await hoverClosed;
        return;
      }
      final line = sentence ?? await _readRemoteCaption(backend, stream);
      if (!mounted || !sameItem() || _routeCovered) return;
      if (!isJapaneseLookupSentence(line)) {
        _showPlayerToast('No Japanese text subtitle at this position');
        return;
      }
      await showFocusRestoringDialog<void>(
        context: context,
        builder: (_) => LookupPopup(
          sentence: line,
          offset: offset,
          remote: remote,
          fetch: _dictionaryFor(item),
        ),
      );
    } finally {
      _lookupOpen = false;
      if (mounted &&
          resume &&
          sameItem() &&
          !_routeCovered &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await _manager.resume();
      }
    }
  }

  Widget _buildLookupCaptions() {
    final backend = _activeBackend!;
    final item = _queue.currentItem;
    final stream = _manager.subtitleStreamIndex;
    final source = _manager.currentResolution;
    return KujirageCaptions(
      fetch: _dictionaryFor(item),
      key: ValueKey((
        backend,
        item is AggregatedItem ? item.id : item,
        source?.mediaSourceId,
        stream,
      )),
      backend: backend,
      subtitleCodec:
          source?.mediaStreams
              .where((s) => s['Type'] == 'Subtitle' && s['Index'] == stream)
              .firstOrNull?['Codec'] as String?,
      style: _buildSubtitleConfig(),
      loadCues: () => SubtitleCueLoader.load(
        _manager,
        stream,
        client: item is AggregatedItem ? _clientForItem(item) : null,
        itemId: item is AggregatedItem ? item.id : null,
      ),
      onTap: (sentence, offset) =>
          _openLookup(sentence: sentence, offset: offset),
      onHoverSession: PlatformDetection.isWindows
          ? (closed) => _openLookup(hoverClosed: closed)
          : null,
    );
  }

  Widget _buildEnglishPeek() {
    final item = _queue.currentItem;
    final source = _manager.currentResolution;
    final primary = _manager.subtitleStreamIndex;
    final english = englishSubtitleIndex(source?.mediaStreams ?? const []);
    return EnglishSubtitlePeek(
      key: ValueKey((_activeBackend, item, source, primary, english)),
      primaryIndex: primary,
      englishIndex: english,
      requests: _englishPeekRequests.stream,
      readPosition: _subtitlePosition,
      showButton: !PlatformDetection.isTV,
      loadTrack: (index) => SubtitleCueLoader.load(
        _manager,
        index,
        client: item is AggregatedItem ? _clientForItem(item) : null,
        itemId: item is AggregatedItem ? item.id : null,
      ),
    );
  }

  Widget _rewindButton(AppLocalizations l10n, double size, double extent) {
    final bySubtitle = _canSeekSubtitles;
    return _controlButton(
      bySubtitle
          ? Icons.replay_rounded
          : seekBackIcon(_prefs.get(UserPreferences.skipBackLength)),
      onPressed: _quickRewind,
      size: size,
      extent: extent,
      tooltip: _tooltipMessage(
        bySubtitle
            ? KujirageStrings.previousSubtitle
            : l10n.playerTooltipSeekBack,
        shortcut: 'Left',
      ),
    );
  }
}
