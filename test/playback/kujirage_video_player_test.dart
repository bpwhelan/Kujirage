import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/cast/cast_service.dart';
import 'package:moonfin/data/services/cast/cast_target.dart';
import 'package:moonfin/data/services/cast/native_airplay_channel.dart';
import 'package:moonfin/data/services/cast/native_cast_channel.dart';
import 'package:moonfin/data/services/cast/native_dlna_channel.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/theme_music_service.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/lookup/local_dictionaries.dart';
import 'package:moonfin/platform/pip_service.dart';
import 'package:moonfin/playback/media3_player_backend.dart';
import 'package:moonfin/playback/playback_lifecycle_handler.dart';
import 'package:moonfin/playback/subtitle_cue_loader.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/playback/video_player_screen.dart';
import 'package:moonfin/ui/screensaver/screensaver_controller.dart';
import 'package:moonfin/ui/widgets/playback/kujirage_lookup.dart';
import 'package:moonfin/util/platform_detection.dart';

import '../util/media_segment_fakes.dart';

class _Images extends Fake implements ImageApi {
  @override
  String getBackdropImageUrl(
    String itemId, {
    int? index,
    int? maxWidth,
    int? maxHeight,
    String? tag,
  }) => 'https://server/$itemId/backdrop?tag=$tag';

  @override
  String getChapterImageUrl(
    String itemId, {
    required int index,
    int? maxWidth,
    String? tag,
  }) => 'https://server/$itemId/chapter/$index?tag=$tag';
}

class _Client extends Fake implements MediaServerClient {
  final items = FakeItemsApi();

  @override
  ServerType get serverType => ServerType.jellyfin;

  @override
  ItemsApi get itemsApi => items;

  @override
  ImageApi get imageApi => _Images();

  @override
  TrickplayApi? get trickplayApi => null;
}

class _Factory extends Fake implements MediaServerClientFactory {
  @override
  MediaServerClient? getClientIfExists(String id) => null;

  @override
  MediaServerClient clientForServerOrActive(String? serverId) =>
      GetIt.instance<MediaServerClient>();
}

class _Cast extends Fake implements CastService {
  @override
  final activeKindNotifier = ValueNotifier<CastTargetKind?>(null);
  @override
  final castItemNotifier = ValueNotifier<AggregatedItem?>(null);
  @override
  final remoteStateNotifier = ValueNotifier<String?>(null);
  @override
  final remotePositionNotifier = ValueNotifier<int>(0);
  @override
  CastTargetKind? get activeKind => activeKindNotifier.value;
}

class _ThemeMusic extends Fake implements ThemeMusicService {
  @override
  void setExternalAudioActive(bool active) {}
}

class _Screensaver extends Fake implements ScreensaverController {
  @override
  void setPlaybackActive(bool active) {}
}

class _Lifecycle extends Fake implements PlaybackLifecycleHandler {}

class _Users extends Fake implements UserRepository {
  @override
  User? get currentUser => null;
}

class _SubtitleBackend extends Fake implements PlayerBackend {
  @override
  Future<void> setVolume(double volume) async {}

  @override
  Duration get duration => const Duration(minutes: 2);

  @override
  LetterboxCropper get letterboxCropper => const UnsupportedLetterboxCropper();

  @override
  double get subtitleDelaySeconds => 0;

  @override
  bool get supportsLetterboxCrop => false;

  @override
  Future<void> configureSubtitleStyle({
    int? textColor,
    int? backgroundColor,
    int? strokeColor,
    double? fontSize,
    int? fontWeight,
    double? verticalOffset,
    double? strokeScale,
    int? shadowColor,
    double? shadowOffset,
    double? shadowBlur,
    String? fontFamily,
  }) async {}
}

class _Manager extends PlaybackManager {
  @override
  PlayerBackend? backend;

  @override
  int? subtitleStreamIndex;

  final seeks = <Duration>[];
  StreamResolutionResult? resolution;

  @override
  PlaybackBringupState get bringupState => const PlaybackBringupState.idle();

  @override
  StreamResolutionResult? get currentResolution => resolution;

  @override
  Future<void> seekTo(Duration position) async {
    seeks.add(position);
    await super.seekTo(position);
  }
}

void main() {
  late _Manager manager;
  late PipService pip;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    manager = _Manager();
    GetIt.instance.registerSingleton<PlaybackManager>(manager);
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    GetIt.instance.registerSingleton<MediaServerClient>(_Client());
    GetIt.instance.registerSingleton<MediaServerClientFactory>(_Factory());
    GetIt.instance.registerSingleton<CastService>(_Cast());
    GetIt.instance.registerSingleton<NativeCastChannel>(NativeCastChannel());
    GetIt.instance.registerSingleton<NativeDlnaChannel>(NativeDlnaChannel());
    GetIt.instance.registerSingleton<NativeAirPlayChannel>(
      NativeAirPlayChannel(),
    );
    pip = PipService();
    GetIt.instance.registerSingleton<PipService>(pip);
    GetIt.instance.registerSingleton<PlaybackLifecycleHandler>(_Lifecycle());
    GetIt.instance.registerSingleton<ThemeMusicService>(_ThemeMusic());
    GetIt.instance.registerSingleton<ScreensaverController>(_Screensaver());
    GetIt.instance.registerSingleton<UserRepository>(_Users());
  });

  tearDown(() async {
    manager.dispose();
    pip.dispose();
    await GetIt.instance.reset();
  });

  Future<void> mountPlayer(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: const [Locale('en')],
        home: const VideoPlayerScreen(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> advance(WidgetTester tester, int milliseconds) async {
    for (var t = 0; t < milliseconds; t += 10) {
      tester.binding.scheduleFrame();
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> selectTextTrack(WidgetTester tester) async {
    final dir = Directory.systemTemp.createTempSync('quick-rewind');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/lines.srt')
      ..writeAsStringSync(
        '1\n00:00:02,000 --> 00:00:06,000\nFirst\n\n'
        '2\n00:00:11,000 --> 00:00:19,000\nSecond\n\n'
        '3\n00:00:22,000 --> 00:00:50,000\nThird\n',
      );
    manager.backend = _SubtitleBackend();
    manager.subtitleStreamIndex = 2;
    manager.resolution = StreamResolutionResult(
      streamUrl: '/local/video.mkv',
      mediaSourceId: 'local',
      playMethod: StreamPlayMethod.directPlay,
      isLocalMedia: true,
      mediaStreams: const [
        {'Type': 'Subtitle', 'Index': 2, 'Codec': 'srt'},
      ],
      externalSubtitles: [
        ExternalSubtitle(deliveryUrl: file.path, codec: 'srt', streamIndex: 2),
      ],
    );
    await tester.runAsync(() async {
      expect(await SubtitleCueLoader.load(manager, 2), hasLength(3));
    });
    manager.state.setDuration(const Duration(minutes: 2));
    manager.state.setPosition(const Duration(seconds: 40));
    await tester.pump();
  }

  Future<void> playOnTv(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('kujirage/lookup'),
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('kujirage/lookup'),
        null,
      ),
    );
    PlatformDetection.setTvMode(true);
    addTearDown(() => PlatformDetection.setTvMode(false));
    await GetIt.instance<UserPreferences>().set(
      UserPreferences.skipForwardLength,
      10000,
    );
    await mountPlayer(tester);
    manager.state.setDuration(const Duration(hours: 10));
    manager.state.setPlaying(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('quick rewind button and left double tap step back by line', (
    tester,
  ) async {
    await selectTextTrack(tester);
    await mountPlayer(tester);
    await tester.tap(find.byIcon(Icons.replay_rounded));
    await tester.pump();
    expect(manager.seeks, [const Duration(seconds: 11)]);
    await tester.tapAt(const Offset(100, 180));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(const Offset(100, 180));
    await tester.pump();
    expect(manager.seeks.last, const Duration(seconds: 2));
    await tester.tap(find.byIcon(Icons.replay_rounded));
    await tester.pump();
    expect(manager.seeks.last, Duration.zero, reason: 'no earlier line');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Left taps rewind by line from hidden controls and the seek bar', (
    tester,
  ) async {
    await selectTextTrack(tester);
    await playOnTv(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await advance(tester, 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(manager.seeks, const [Duration(seconds: 11), Duration(seconds: 2)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('holding Left scrubs by time even with text subtitles', (
    tester,
  ) async {
    await selectTextTrack(tester);
    await playOnTv(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await advance(tester, 400);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(manager.seeks, [const Duration(seconds: 30)]);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV skips with the seek bar hidden by default until Down opens it', (
    tester,
  ) async {
    await selectTextTrack(tester);
    await playOnTv(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await advance(tester, 30);
    expect(manager.seeks, [const Duration(seconds: 11)]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await advance(tester, 500);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(manager.seeks.last, const Duration(seconds: 41));
    expect(find.byType(Slider), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaRewind);
    await tester.pump();
    expect(manager.seeks.last, const Duration(seconds: 11));
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaFastForward);
    await tester.pump();
    expect(manager.seeks.last, const Duration(seconds: 21));
    expect(find.byType(Slider), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await advance(tester, 100);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'video_player_tv_seekbar',
    );
    expect(find.byType(Slider), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Up peeks on hold and opens lookup on tap from the focused TV seek bar',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        lookupChannel,
        (call) async => switch (call.method) {
          'settings' => {'enabled': true},
          'tokens' => [0],
          _ => null,
        },
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(lookupChannel, null),
      );
      for (final name in [
        'moonfin/media3_video_events',
        'moonfin/media3_video_control',
      ]) {
        messenger.setMockMethodCallHandler(
          MethodChannel(name),
          (call) async =>
              call.method == 'lookupCaption' ? {'text': '日本語'} : null,
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(MethodChannel(name), null),
        );
      }
      PlatformDetection.setTvMode(true);
      addTearDown(() => PlatformDetection.setTvMode(false));
      await GetIt.instance<UserPreferences>().set(
        UserPreferences.useJellyfinDictionaries,
        false,
      );
      final backend = Media3PlayerBackend(GetIt.instance<UserPreferences>());
      addTearDown(backend.dispose);
      manager.backend = backend;
      manager.subtitleStreamIndex = 2;
      await mountPlayer(tester);
      await advance(tester, 100);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'video_player_tv_seekbar',
      );
      // WidgetTester's key helpers timestamp both ends at zero.
      final seekBar = FocusManager.instance.primaryFocus!;
      for (final event in const [
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.arrowUp,
          logicalKey: LogicalKeyboardKey.arrowUp,
          timeStamp: Duration.zero,
        ),
        KeyUpEvent(
          physicalKey: PhysicalKeyboardKey.arrowUp,
          logicalKey: LogicalKeyboardKey.arrowUp,
          timeStamp: Duration(milliseconds: 600),
        ),
      ]) {
        expect(seekBar.onKeyEvent!(seekBar, event), KeyEventResult.handled);
      }
      await tester.pump();
      expect(find.text('No English text subtitle track'), findsOneWidget);
      expect(find.byType(LookupPopup), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      final popup = tester.widget<LookupPopup>(find.byType(LookupPopup));
      expect(popup.sentence, '日本語');
      expect(popup.fetch, localDictionaries.lookup);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
