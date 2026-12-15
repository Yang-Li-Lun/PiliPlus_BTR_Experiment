import 'dart:io';

import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart';

// Compile exact controller methods against a deterministic native contract.
// This covers the controller wiring without pretending to run Android/mpv.
String method(String source, String marker) {
  final start = source.indexOf(marker);
  if (start < 0) throw StateError('missing method: $marker');
  // These methods have named parameter braces before the body.
  final body = source.indexOf(RegExp(r'\)\s*(?:async\s*)?\{'), start);
  final open = source.indexOf('{', body);
  var depth = 1;
  var end = open + 1;
  while (depth != 0) {
    final char = source[end++];
    if (char == '{') depth++;
    if (char == '}') depth--;
  }
  return source.substring(start, end);
}

String block(String source, int start) {
  final open = source.indexOf('{', start);
  var depth = 1, end = open + 1;
  while (depth > 0) {
    final c = source[end++];
    if (c == '{') depth++;
    if (c == '}') depth--;
  }
  return source.substring(start, end);
}

void main() {
  test('actual controller: late EOF, queued seek, reopen and failure contracts', () async {
    // package:test may supply a data URI as Platform.script; use the test path.
    final root = Directory.current.path.endsWith('btr_tests')
        ? Directory.current.parent.parent
        : Directory.current;
    final controllerSource = File(
      Platform.environment['BTR_CONTROLLER_SOURCE'] ??
          '${root.path}/lib/plugin/pl_player/controller.dart',
    ).readAsStringSync();
    final source = controllerSource + '\n' + File(
      '${root.path}/lib/services/btr/player_integration.dart',
    ).readAsStringSync();
    final seek = method(source, 'Future<void> seek(');
    final play = method(source, 'Future<void> play({');
    final pause = method(source, 'Future<void> pause({');
    final systemPause = method(source, 'static Future<void>? pauseIfExists(');
    final pending = source.substring(
      source.indexOf('bool get btrRecoveryPending'),
      source.indexOf('int? get btrPlaybackIntentRevision'),
    );
    const pausedGetter = 'bool get _btrPausedDuringPlayback';
    final pausedDuringPlayback = source.contains(pausedGetter)
        ? block(source, source.indexOf(pausedGetter))
        : '';
    final lifecycle = method(
      File('${root.path}/lib/plugin/pl_player/view/view.dart').readAsStringSync(),
      'void didChangeAppLifecycleState(',
    );
    final detailSource = File(
      '${root.path}/lib/pages/video/controller.dart',
    ).readAsStringSync();
    final detailIntegration = File(
      '${root.path}/lib/services/btr/video_detail_integration.dart',
    ).readAsStringSync();
    final querySource = method(detailSource, 'Future<void> queryVideoUrl(');
    final ownership = detailSource.substring(
      detailSource.indexOf('bool _pageActive ='),
      detailSource.indexOf('List<String> _btrVideoUrls'),
    );
    final renewalKey = detailIntegration.substring(
      detailIntegration.indexOf('Object get _renewalKey'),
      detailIntegration.indexOf('Future<void> _renewBtrPlayback'),
    );
    final manualRetry = method(
      detailSource,
      'Future<void> retryBtrFromHere(',
    );
    final renewSource = method(
      detailIntegration,
      'Future<void> _renewBtrPlayback(',
    );
    final historyStart = source.indexOf(
      "session?.metrics.playerOpening('source'",
    );
    final historyOpen = source.substring(
      historyStart,
      source.indexOf('return isCurrent()', historyStart),
    );
    final refresh = method(source, 'Future<void>? refreshPlayer(');
    final positionHandler = source.substring(source.indexOf('final wasSeeking ='),
        source.indexOf('final posInSeconds = position.inSeconds;', source.indexOf('final wasSeeking =')));
    final resume = source.contains('Future<void> _resumeAfterSeek(')
        ? method(source, 'Future<void> _resumeAfterSeek(')
        : '';
    final recovery = source.contains('void _scheduleBtrReadRecovery(')
        ? method(source, 'void _scheduleBtrReadRecovery(')
        : '';
    final errorCallback = block(
      source,
      source.indexOf('(String event)', source.indexOf('stream.error.listen')),
    );
    final completedCallback = block(
      source,
      source.indexOf(
        '(bool completed)',
        source.indexOf('stream.completed.listen'),
      ),
    );
    final handlers = [
      'Future<void> _seekWithIntent(',
      'bool _handleBtrNativeError(',
      'bool _acceptBtrCompleted(',
      'Future<void> _recoverBtrSeekEof(',
      'void _checkBtrPlayback(',
      'int? _visibleVideoStamp(',
      'Future<void>? _reopenPlayer(',
      'Future<void> _stopTerminalBtr(',
      'Future<void> _retryFailedBtrSource(',
      'void _scheduleBtrSourceRenewal(',
      'Future<void> _resumePausedBtr(',
    ].where(source.contains).map((marker) => method(source, marker)).join('\n');
    final nativeLib = '${root.path}/.toolchain/pub-cache/git/media-kit-73771ec38176be2d984a3049c28177bce23b54a0/media_kit/lib';
    final native = File('$nativeLib/src/player/native/player/real.dart').readAsStringSync();
    final flagStart = native.indexOf("case 'pause':");
    final playbackFlags = native.substring(flagStart, native.indexOf("case 'demuxer-cache-time':", flagStart));
    final nativeDispatch = block(
      native,
      native.indexOf(
        'if (!logController.isClosed)',
        native.indexOf('case generated.mpv_event_id.MPV_EVENT_LOG_MESSAGE:'),
      ),
    );
    final fixture =
        File(
          '${root.path}/tool/btr_tests/.dart_tool/controller_recovery_fixture.dart',
        )..writeAsStringSync('''
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import '${File('$nativeLib/generated/libmpv/bindings.dart').uri}' as generated;
import 'package:collection/collection.dart';
import 'package:PiliPlus/services/btr/transport.dart';
import 'package:PiliPlus/services/btr/scheduler.dart';
import '${File('${root.path}/test/btr/fake_cdn.dart').uri}';
import '${File('${root.path}/test/btr/demand_lifecycle_test.dart').uri}' show waitUntil;
import 'package:PiliPlus/services/playback_seek_intent.dart';
import 'package:PiliPlus/services/playback_source_sequence.dart';
import 'package:PiliPlus/services/btr/metrics.dart';
import 'package:PiliPlus/services/btr/policy.dart';
import 'package:PiliPlus/services/btr/read_recovery.dart';
import 'package:PiliPlus/services/btr/source_prefetch.dart';
import 'package:PiliPlus/services/btr/recovery_budget.dart';
const kDebugMode = false;
void debugPrint(String message) {}
class PlayerLog { PlayerLog({required String prefix, required String level, required String text}); }
class SmartDialog { static int toasts = 0; static void showToast(String text, {Duration? displayTime}) { toasts++; } }
class Utils { static void reportError(String text) {} }
class EasyThrottle { static void throttle(String key, Duration d, void Function() f) => f(); }
enum Beat { completed }
enum DataStatus {error, loaded}
enum Status {completed, paused, playing; bool get isCompleted => this == completed; bool get isPlaying => this == playing;}
class Value<T> { Value(this.value); T value; }
enum AppLifecycleState { paused, detached, resumed, inactive, hidden }
class WidgetsBinding {
  static final instance = WidgetsBinding();
  AppLifecycleState lifecycleState = AppLifecycleState.resumed;
}
typedef PlPlayerController = Subject;
class BtrNativeProperty {
  static int? frameProgress(Player player) => player.frameStamp == null
      ? -1 : player.frameStamp! * 2 + (player.framePending ? 1 : 0);
}
class IOSPipHelper { static const isActive = false; }
class BackgroundView {
  final plPlayerController = BackgroundPlayer();
  bool _pauseDueToPauseUponEnteringBackgroundMode = false;
  int? _backgroundBtrIntent;
  $lifecycle
}
class BackgroundPlayer {
  final continuePlayInBackground = Value(false);
  final Player? videoPlayerController = Player();
  int? btrPlaybackIntentRevision = 2;
  bool btrRecoveryPending = true;
  int plays = 0;
  void pause() { btrRecoveryPending = false; btrPlaybackIntentRevision = (btrPlaybackIntentRevision ?? 0) + 1; }
  void play() { plays++; }
}
class RetryDetail {
  final heroTag = 'current';
  final isFileSource = false;
  Future<void>? _videoQuery;
  final queries = <Completer<void>>[];
  Future<void> initPlayerIfNeeded(bool full) async {}
  Future<void> _queryVideoUrl(bool fromReset, bool full, int revision) {
    final call = Completer<void>();
    queries.add(call);
    return call.future;
  }
  $ownership
  $querySource
  final cid = Value<int?>(7);
  final plPlayerController = Subject();
  bool isClosed = false;
  final opens = <Duration?>[];
  var firstVideo = Rendition(80, 'avc', 7, ['old-video']);
  final currentAudioQa = (code: 3,);
  final currLang = Value('zh');
  int _queryRevision = 1;
  final _renewal = BtrSourcePrefetch<Success>();
  $renewalKey
  dynamic data;
  String? audioUrl = 'old-audio', videoUrl = 'old-video';
  final response = Completer<Success>();
  final qualities = <int>[];
  Future<Success?> _getVideoUrl(int quality) { qualities.add(quality); return response.future; }
  String _dashUrl(List<String> urls, {bool isAudio = false}) => urls.first;
  Future<void> playerInit({required bool autoplay, Duration? retryFrom}) async {
    if (!autoplay) throw StateError('manual request did not request play');
    plPlayerController.btrRetryPosition.value = null;
    opens.add(retryFrom);
  }
  $renewSource
  $manualRetry
}
class Rendition {
  Rendition(this.id, this.codecs, this.codecid, this.playUrls);
  final int id, codecid;
  final String codecs;
  final List<String> playUrls;
}
class Success {
  Success(List<Rendition> video, List<Rendition> audio): response = (dash: (video: video, audio: audio),);
  final ({({List<Rendition> video, List<Rendition> audio}) dash}) response;
}
class FileSource {}
class Scope { bool closed = false; }
class Media { Media(dynamic source, {Duration? start, dynamic extras}): start = start ?? (source is Duration ? source : Duration.zero); final Duration start; Media copyWith({required Duration start}) => Media(start); }
class State { bool completed = true, playing = false, buffering = false; final playlist = <Object>[]; Duration position = Duration.zero, buffer = Duration.zero, duration = const Duration(seconds: 120); }
class NativeLock { Future<T> synchronized<T>(Future<T> Function() work) => work(); }
class Player {
  int? frameStamp;
  bool framePending = false;
  final lock = NativeLock();
  final state = State();
  final current = [Media(Duration.zero)];
  final calls = <String>[];
  final errorController = StreamController<String>.broadcast(sync: true);
  final logController = StreamController<PlayerLog>.broadcast(sync: true);
  final completedController = StreamController<bool>.broadcast(sync: true);
  final playingController = StreamController<bool>.broadcast(sync: true);
  final bufferingController = StreamController<bool>.broadcast(sync: true);
  bool isBufferingStateChangeAllowed = false;
  void nativeFlag(String key, bool enabled) {
    using((arena) {
      final flag = arena<Int32>()..value = enabled ? 1 : 0;
      final prop = arena<generated.mpv_event_property>();
      prop.ref..format = generated.mpv_format.MPV_FORMAT_FLAG..data = flag.cast();
      switch (key) {
        $playbackFlags
      }
    });
  }
  late final stream = (buffer: const Stream<Duration>.empty(), error: errorController.stream, completed: completedController.stream);
  void nativeLog(String prefix, String level, String text) {
    $nativeDispatch
  }
  bool isPlayingStateChangeAllowed = false, lateEof = true, failSeek = false, lateOpenEof = false;
  Completer<void>? stopping;
  bool eofDuringSeek = false, failStop = false;
  Future<void> Function()? onSeek;
  Future<void> Function()? onOpen;
  Future<void> seek(Duration p) async {
    calls.add('seek:\${p.inSeconds}');
    if (failSeek) throw StateError('secret URL');
    await onSeek?.call();
    state.position = p;
    if (eofDuringSeek) {
      state.playing = false;
      state.completed = true;
      completedController.add(true);
    }
    state.completed = false;
    if (lateEof) state.completed = true;
  }
  Future<void> play({bool synchronized = true}) async {
    // Locked media-kit real.dart:321: completed play seeks 0 and playlist-pos 0.
    if (state.completed) { calls.add('replay:0'); state.position = Duration.zero; }
    state.playing = true;
  }
  Future<void> command(List<String> args) async {
    calls.add(args.join(':')); state.playing = args.last == 'no';
  }
  Future<void> stop() async { calls.add('stop'); if (failStop) throw StateError('stop failed'); await stopping?.future; state.position = Duration.zero; state.completed = false; }
  Future<void> pause() async { calls.add('pause'); state.playing = false; }
  Future<void> open(Media media, {required bool play}) async { calls.add('open:\${media.start.inSeconds}'); await onOpen?.call(); state.position = media.start; state.playing = play; if (lateOpenEof) state.completed = true; }
}
class Transport implements BtrTransport {
  @override dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  Transport(this.player); final Player player;
  bool currentSeekHasLocalFailure = false;
  bool seekRequiresPlayerRetirement = false;
  int? currentReadFailureAt;
  (String, int)? interruptedRead;
  final tracks = <String, BtrTrack>{};
  void seek([Duration? target]) { currentSeekHasLocalFailure = false; }
  Completer<void>? retiring;
  Future<void> retirePlayerRequests() async { player.calls.add('retire'); await retiring?.future; seekRequiresPlayerRetirement = false; }
  Future<void> close() async { player.calls.add('transport-close'); }
}
class TerminalTrack implements BtrTrack {
  bool terminal = true;
  @override dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
typedef BtrPlayback = Session;
class Session {
  Session(Player p): transport = Transport(p);
  BtrTransport transport;
  int now = 0;
  late final metrics = BtrMetrics(BtrMode.combined, clock: () => now);
  final readRecovery = BtrReadRecovery();
  void seek(Duration p) { readRecovery.reset(); metrics.seek(p.inMilliseconds); transport.seek(p); }
  Future<void> close() => transport.close();
}
class Subject {
  static ({String tag})? playOwner = (tag: 'current',);
  Subject() { _btrPlayback = Session(_videoPlayerController!); }
  static Subject? _instance;
  $systemPause
  $pending
  $pausedDuringPlayback
  static bool _isCurrVideoPage = true;
  bool isPipMode = false;
  final onlyPlayAudio = Value(false);
  final _statusListeners = <void Function(Status)>[];
  int completionCount = 0;
  void _startWakeLockTimer() {}
  void publishPosition(Duration position) {
    final player = _videoPlayerController!;
    player.state.position = position;
    $positionHandler
  }
  void makeHeartBeat(int value, {Beat? type}) { if (value == -1) completionCount++; }
  void wire() {
    final player = _videoPlayerController!;
    player.stream.error.listen($errorCallback);
    player.stream.completed.listen($completedCallback);
  }
  $handlers
  Player? _videoPlayerController = Player();
  Session? _btrPlayback;
  final _seekIntent = PlaybackSeekIntent()..reset(playing: true);
  final _sourceSequence = PlaybackSourceSequence();
  final _taskScope = Scope();
  int _btrOpenGeneration = 1, _btrFailedGeneration = -1;
  late final _btrRecovery = BtrRecoveryBudget(clock: () => _btrPlayback!.now);
  final btrRetryPosition = Value<Duration?>(null);
  final cid = 7;
  Future<void> Function(Duration, bool Function())? _renewBtrSource;
  void Function()? _primeBtrSource;
  int? _renewBtrIntent;
  bool _loadingRenewedBtr = false;
  double playbackSpeed = 1;
  bool _processing = false, _reopening = false, isLive = false;
  bool Function()? _btrSourceIsCurrent;
  final dataSource = Object();
  final dataStatus = Value(DataStatus.error);
  final showControls = Value(false);
  final isBuffering = Value(false);
  final buffered = Value(0);
  final dynamic danmakuController = null, audioSessionHandler = null;
  Status playerStatus = Status.completed;
  Timer? _retryTimer;
  void _cancelSubForSeek() {}
  void _updatePlaybackState({Duration? position}) {}
  void _updateIOSPip(Duration position) {}
  int _playerCount = 1, _seekToRequest = 0;
  bool controls = true;
  Future<void> seekTo(Duration p, {bool isSeek = false}) => seek(p, isSeek: isSeek);
  Future<void> historyOpen(Duration seekTo) async {
    final session = _btrPlayback, player = _videoPlayerController!;
    const video = 'fixture'; const extras = <String, String>{};
    $historyOpen
  }
  $play
  $pause
  $seek
  $refresh
  $resume
  $recovery
}
void check(bool ok, String message) { if (!ok) throw StateError(message); }
Future<void> main() async {
  final failures = <String>[];
  Future<void> scenario(String name, Future<void> Function() run) async {
    try { await run(); print('PASS: \$name'); } catch (e) { failures.add(name); print('FAIL: \$name: \$e'); }
  }
  await scenario('history open EOF corrects saved target after source ownership is released', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.state.duration = const Duration(seconds: 4079); p.lateOpenEof = true;
    p.onOpen = () async {
      p.state..position = p.state.duration..completed = true..playing = false;
      p.completedController.add(true);
    };
    await c._sourceSequence.runCurrent((_) async {
      c._processing = true;
      await c.historyOpen(const Duration(seconds: 3648));
      await c.play();
      c._processing = false;
    }).timeout(const Duration(seconds: 1));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    check(p.state.position.inSeconds == 3648 && p.state.playing, 'history EOF lost saved target');
    check(!p.calls.contains('replay:0') && !p.calls.contains('stop'), 'history recovery replayed or reloaded');
    await c.seek(const Duration(seconds: 600));
    await c.seek(const Duration(seconds: 700));
    check(p.state.position.inSeconds == 700, 'post-history seeks lost latest target');
  });
  await scenario('late source open cannot replace a queued user seek target', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    final gate = Completer<void>();
    final owner = c._sourceSequence.runCurrent((_) => gate.future);
    final seek = c.seek(const Duration(seconds: 600));
    await c.historyOpen(const Duration(seconds: 3648));
    check(c._seekIntent.pendingTarget!.inSeconds == 600, 'history open overwrote user seek');
    gate.complete(); await owner; await seek;
    check(p.state.position.inSeconds == 600, 'queued seek never reached native player');
  });
  await scenario('EOF resume never replays zero on a late EOF event', () async {
    final c = Subject(); await c.seek(const Duration(seconds: 40));
    check(c._videoPlayerController!.state.position.inSeconds == 40, 'target lost');
    check(!c._videoPlayerController!.calls.contains('replay:0'), 'replayed zero');
    check(c._videoPlayerController!.state.playing, 'did not resume');
  });
  await scenario('EOF arriving during a playing seek restores native play intent', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.state..playing = true..completed = false;
    p.eofDuringSeek = true;
    await c.seek(const Duration(seconds: 40));
    await Future<void>.delayed(Duration.zero);
    check(p.state.playing, 'EOF during command left native playback paused');
    check(p.state.position.inSeconds == 40, 'requested target lost');
    check(p.calls.where((s) => s.startsWith('seek:')).length == 1, 'in-flight EOF caused a redundant re-seek');
    check(!p.calls.any((s) => s == 'stop' || s.startsWith('open:') || s == 'replay:0'), 'seek forced a reload/replay');
  });
  await scenario('late EOF after command re-seeks target once without reopening', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.lateEof = false; p.state..playing = true..completed = false;
    await c.seek(const Duration(seconds: 40));
    p.state..position = p.state.duration..playing = false..completed = true;
    p.completedController.add(true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    check(p.state.position.inSeconds == 40 && p.state.playing, 'late EOF never restored target/playback');
    check(p.calls.where((s) => s == 'seek:40').length == 2, 'expected one bounded native re-seek');
    check(!p.calls.any((s) => s == 'stop' || s.startsWith('open:') || s == 'replay:0'), 'late EOF used reload/replay');
    p.state..playing = false..completed = true;
    p.completedController.add(true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    check(p.calls.where((s) => s.startsWith('seek:')).length == 2, 'unbounded EOF re-seek');
  });
  await scenario('queued EOF correction yields to new seek pause source and task close', () async {
    for (final action in ['seek', 'pause', 'source', 'close']) {
      final c = Subject()..wire(); final p = c._videoPlayerController!;
      p.lateEof = false;
      await c.seek(const Duration(seconds: 40));
      final held = Completer<void>();
      final owner = c._sourceSequence.runCurrent((_) => held.future);
      p.state..playing = false..completed = true;
      p.completedController.add(true);
      Future<void>? newer;
      if (action == 'seek') newer = c.seek(const Duration(seconds: 60));
      if (action == 'pause') c._seekIntent.requestPlaying(false);
      if (action == 'source') newer = c._sourceSequence.run((_) async {});
      if (action == 'close') c._taskScope.closed = true;
      held.complete(); await owner; await newer;
      await Future<void>.delayed(Duration.zero);
      check(p.calls.where((s) => s == 'seek:40').length == 1, 'stale EOF correction ran after \$action');
      if (action == 'pause') check(!p.state.playing, 'EOF overrode pause');
    }
  });
  await scenario('pause or new seek during native EOF correction owns final playback', () async {
    for (final pause in [true, false]) {
      final c = Subject()..wire(); final p = c._videoPlayerController!;
      p.lateEof = false; await c.seek(const Duration(seconds: 40));
      final entered = Completer<void>(), gate = Completer<void>();
      p.onSeek = () async { if (!entered.isCompleted) entered.complete(); await gate.future; };
      p.state..completed = true..playing = false;
      p.completedController.add(true); await entered.future;
      Future<void>? newer;
      if (pause) { c._seekIntent.requestPlaying(false); } else { newer = c.seek(const Duration(seconds: 60)); }
      gate.complete(); await newer; await Future<void>.delayed(Duration.zero);
      if (pause) check(!p.state.playing, 'correction overrode in-flight pause');
      else check(p.state.position.inSeconds == 60, 'correction overwrote newest target');
    }
  });
  await scenario('classified read failure does not also spend native EOF correction', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.lateEof = false; await c.seek(const Duration(seconds: 40));
    c._btrPlayback!.readRecovery.record('ffurl_read returned -1', const Duration(seconds: 40));
    p.state.completed = true; p.completedController.add(true);
    await Future<void>.delayed(Duration.zero); c._retryTimer?.cancel();
    check(p.calls.where((s) => s.startsWith('seek:')).length == 1, 'read failure triggered both correction paths');
  });
  await scenario('original mode receives no new mid-seek EOF recovery', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    c._btrPlayback = null;
    p.state..playing = true..completed = false;
    p.eofDuringSeek = true; await c.seek(const Duration(seconds: 40));
    await Future<void>.delayed(Duration.zero);
    check(!p.state.playing, 'BTR resume change leaked into original mode');
    check(p.calls.where((s) => s.startsWith('seek:')).length == 1, 'BTR correction leaked into original mode');
  });
  await scenario('queued burst coalesces before native dispatch', () async {
    final c = Subject(); final held = Completer<void>();
    final owning = c._sourceSequence.runCurrent((_) => held.future);
    final seeks = [for (var i = 1; i <= 20; i++) c.seek(Duration(seconds: i))];
    await Future<void>.delayed(Duration.zero);
    check(c._videoPlayerController!.calls.isEmpty, 'seek escaped source/reopen sequence');
    held.complete(); await owning; await Future.wait(seeks);
    check(c._videoPlayerController!.calls.where((s) => s.startsWith('seek:')).join() == 'seek:20', 'stale native seeks dispatched');
  });
  await scenario('reopen stops then retires GETs and preserves target', () async {
    final c = Subject(); await c.seek(const Duration(seconds: 40));
    c._videoPlayerController!.calls.clear();
    await c.refreshPlayer();
    check(c._videoPlayerController!.calls.take(3).join(',') == 'stop,retire,open:40', 'old requests survive reopen');
  });
  await scenario('late EOF after reopen cannot replay from zero', () async {
    final c = Subject(); await c.seek(const Duration(seconds: 40));
    c._videoPlayerController!.lateOpenEof = true;
    await c.refreshPlayer();
    check(c._videoPlayerController!.state.position.inSeconds == 40, 'reopen late EOF replayed zero');
  });
  await scenario('failed seek is diagnosed without a reopen', () async {
    final c = Subject(); c._videoPlayerController!.failSeek = true;
    await c.seek(const Duration(seconds: 40));
    check(c._btrPlayback!.metrics.snapshot()['seekCommandFailures'] == 1, 'seek failure not diagnosed');
    check(!c._videoPlayerController!.calls.any((s) => s.startsWith('open:')), 'failure reopens source');
  });
  await scenario('paused EOF back-drag never unpauses', () async {
    final c = Subject(); c._seekIntent.requestPlaying(false);
    await c.seek(const Duration(seconds: 30));
    check(!c._videoPlayerController!.state.playing, 'paused seek resumed');
    check(c._videoPlayerController!.state.position.inSeconds == 30, 'paused target lost');
  });
  await scenario('new seek during reopen runs after load and keeps latest target', () async {
    final c = Subject(); final stopping = Completer<void>();
    c._videoPlayerController!.stopping = stopping;
    final reopening = c.refreshPlayer();
    await Future<void>.delayed(Duration.zero);
    final seeking = c.seek(const Duration(seconds: 50));
    check(!c._videoPlayerController!.calls.contains('seek:50'), 'seek overtook reopen');
    stopping.complete(); await reopening; await seeking;
    check(c._videoPlayerController!.state.position.inSeconds == 50, 'reopen discarded new seek');
  });
  await scenario('pause during reopen wins over captured play intent', () async {
    final c = Subject(); final stopping = Completer<void>();
    c._videoPlayerController!.stopping = stopping;
    final reopening = c.refreshPlayer();
    await Future<void>.delayed(Duration.zero);
    c._seekIntent.requestPlaying(false);
    stopping.complete(); await reopening;
    check(!c._videoPlayerController!.state.playing, 'reopen overrode pause');
  });
  await scenario('new source while stop is pending prevents old media reopening', () async {
    final c = Subject(); final stopping = Completer<void>();
    c._videoPlayerController!.stopping = stopping;
    final reopening = c.refreshPlayer();
    await Future<void>.delayed(Duration.zero);
    c._seekIntent.reset();
    final next = c._sourceSequence.run((_) async {});
    stopping.complete(); await reopening; await next;
    check(!c._videoPlayerController!.calls.any((s) => s.startsWith('open:')), 'stale media reopened');
  });
  await scenario('automatic reopen is bounded per source and manual recovery remains available', () async {
    final c = Subject();
    await (c as dynamic).refreshPlayer(automatic: true);
    await (c as dynamic).refreshPlayer(automatic: true);
    check(c._videoPlayerController!.calls.where((s) => s.startsWith('open:')).length == 1, 'unbounded automatic reopen');
    await c.refreshPlayer();
    check(c._videoPlayerController!.calls.where((s) => s.startsWith('open:')).length == 2, 'manual recovery blocked');
  });
  await scenario('automatic reopen does not unload a new queued seek', () async {
    final c = Subject(); final held = Completer<void>();
    final owner = c._sourceSequence.runCurrent((_) => held.future);
    final reopening = (c as dynamic).refreshPlayer(automatic: true);
    final seeking = c.seek(const Duration(seconds: 50));
    held.complete(); await owner; await reopening; await seeking;
    check(!c._videoPlayerController!.calls.contains('stop'), 'retry unloaded newer seek');
    check(c._videoPlayerController!.state.position.inSeconds == 50, 'new seek lost');
  });
  await scenario('automatic reopen is suppressed while target is unconfirmed', () async {
    final c = Subject(); await c.seek(const Duration(seconds: 50));
    await (c as dynamic).refreshPlayer(automatic: true);
    check(!c._videoPlayerController!.calls.contains('stop'), 'retry interrupted pending seek');
  });
  await scenario('correlated local read failure reopens pending seek once at its target', () async {
    await runZoned(() async {
      final c = Subject(); await c.seek(const Duration(seconds: 40));
      (c._btrPlayback!.transport as Transport).currentSeekHasLocalFailure = true;
      (c as dynamic)._scheduleBtrReadRecovery(c._btrPlayback!);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      check(c._videoPlayerController!.calls.contains('open:40'), 'local failure did not recover target');
      check(!c._videoPlayerController!.calls.contains('replay:0'), 'local recovery replayed zero');
      (c as dynamic)._scheduleBtrReadRecovery(c._btrPlayback!);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      check(c._videoPlayerController!.calls.where((s) => s.startsWith('open:')).length == 1, 'unbounded seek recovery');
    }, zoneSpecification: ZoneSpecification(createTimer: (self, parent, zone, duration, callback) =>
      parent.createTimer(zone, duration == const Duration(seconds: 3) ? const Duration(milliseconds: 5) : duration, callback)));
  });
  await scenario('seek alone never triggers read recovery', () async {
    final c = Subject(); await c.seek(const Duration(seconds: 40));
    (c as dynamic)._scheduleBtrReadRecovery(c._btrPlayback!);
    check(c._retryTimer == null, 'unconfirmed local failure scheduled a retry');
    check(!c._videoPlayerController!.calls.contains('stop'), 'seek cancelled active streams');
  });
  await scenario('new seek cancels recovery of old target', () async {
    final c = Subject(); await c.seek(const Duration(seconds: 40));
    (c._btrPlayback!.transport as Transport).currentSeekHasLocalFailure = true;
    (c as dynamic)._scheduleBtrReadRecovery(c._btrPlayback!);
    final timer = c._retryTimer;
    await c.seek(const Duration(seconds: 50));
    check(timer != null && !timer.isActive, 'old recovery timer survived seek');
    check(!c._videoPlayerController!.calls.contains('stop'), 'new seek was interrupted');
  });
  await scenario('timeline recovery prevents a delayed reopen', () async {
    await runZoned(() async {
      final c = Subject(); await c.seek(const Duration(seconds: 40));
      (c._btrPlayback!.transport as Transport).currentSeekHasLocalFailure = true;
      (c as dynamic)._scheduleBtrReadRecovery(c._btrPlayback!);
      c._seekIntent.position(const Duration(seconds: 40));
      c._seekIntent.position(const Duration(milliseconds: 40100));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      check(!c._videoPlayerController!.calls.contains('stop'), 'recovered playback was reopened');
    }, zoneSpecification: ZoneSpecification(createTimer: (self, parent, zone, duration, callback) =>
      parent.createTimer(zone, duration == const Duration(seconds: 3) ? const Duration(milliseconds: 5) : duration, callback)));
  });

  Future<void> fast(Future<void> Function() work) => runZoned(work,
    zoneSpecification: ZoneSpecification(createTimer: (self, parent, zone, duration, callback) =>
      parent.createTimer(zone, duration == const Duration(seconds: 3) ? const Duration(milliseconds: 15) : duration, callback)));
  await scenario('native ffmpeg HTTP error enters actual stream listener before any local failure', () => fast(() async {
    final c = Subject()..wire(); await c.seek(const Duration(seconds: 40));
    c._videoPlayerController!.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    check(c._retryTimer != null, 'native HTTP error bypassed recovery listener');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(c._videoPlayerController!.calls.contains('open:40'), 'first native error needed a later proxy failure');
    check(c._videoPlayerController!.calls.where((s) => s == 'stop').length == 1, 'not exactly one stop');
  }));
  await scenario('read failure during opening is reconsidered after opening finishes', () => fast(() async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    final s = c._btrPlayback!;
    c._processing = true;
    p.state.position = const Duration(seconds: 37);
    p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    p.completedController.add(true);
    check(c._retryTimer == null, 'recovery ran inside open');
    check(s.readRecovery.failed && s.readRecovery.abnormalCompleted, 'read evidence lost');
    check(s.transport.currentReadFailureAt == null, 'test invented a proxy failure');
    c._processing = false;
    (c as dynamic)._checkBtrPlayback(s);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(p.calls.contains('open:37'), 'opening-time native failure was never reconsidered');
    check(c.completionCount == 0, 'read error became natural EOF');
  }));
  await scenario('queued non-seek read recovery yields to resumed playback', () => fast(() async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    final s = c._btrPlayback!, held = Completer<void>();
    final owner = c._sourceSequence.runCurrent((_) => held.future);
    p.state.position = const Duration(seconds: 37);
    p.state.buffering = true; c.isBuffering.value = true;
    p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(c._reopening, 'retry did not reach the source queue');
    p.state.buffering = false; c.isBuffering.value = false;
    s.readRecovery.position(const Duration(seconds: 37), advancing: true);
    s.readRecovery.position(const Duration(seconds: 38), advancing: true);
    held.complete(); await owner;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    check(!p.calls.contains('stop'), 'queued recovery unloaded recovered playback');
    check(!c._btrRecovery.spent, 'stale recovery consumed automatic budget');
  }));
  await scenario('deferred opening-time failure respects pause, reset, source and task close', () => fast(() async {
    for (final mode in ['pause', 'reset', 'source', 'closed', 'progress']) {
      final c = Subject()..wire(); final p = c._videoPlayerController!;
      final s = c._btrPlayback!;
      c._processing = true;
      p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
      p.completedController.add(true);
      c._processing = false;
      if (mode == 'pause') c._seekIntent.requestPlaying(false);
      if (mode == 'reset') s.seek(const Duration(seconds: 50));
      if (mode == 'source') c._btrSourceIsCurrent = () => false;
      if (mode == 'closed') c._taskScope.closed = true;
      if (mode == 'progress') {
        s.readRecovery.position(const Duration(seconds: 37), advancing: true);
        s.readRecovery.position(const Duration(seconds: 38), advancing: true);
      }
      (c as dynamic)._checkBtrPlayback(s);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      check(!p.calls.contains('stop'), 'deferred failure ignored guard: \$mode');
      check(c._retryTimer == null, 'deferred invalid evidence armed timer: \$mode');
    }
  }));
  await scenario('exhausted native-only read recovery ends sustained waiting', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    final s = c._btrPlayback!;
    c._btrRecovery.trySpend(const Duration(seconds: 37));
    p.state.position = const Duration(seconds: 37);
    p.state.buffering = true; c.isBuffering.value = true;
    p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    check(s.transport.currentReadFailureAt == null, 'test invented a proxy failure');
    (c as dynamic)._checkBtrPlayback(s);
    s.now = 14999; (c as dynamic)._checkBtrPlayback(s);
    check(c._btrFailedGeneration == -1, 'short native wait stopped playback');
    s.now = 15000; (c as dynamic)._checkBtrPlayback(s);
    await Future<void>.delayed(Duration.zero);
    check(c._btrFailedGeneration == c._btrOpenGeneration, 'native-only exhausted recovery waits forever');
    check(p.calls.contains('pause') && p.calls.contains('transport-close'), 'exhausted recovery did not clean up');
    check(!p.calls.contains('stop'), 'retry budget was bypassed');
    check(c.btrRetryPosition.value == const Duration(seconds: 37), 'manual retry lost position');
  });
  await scenario('repeated native errors cannot postpone the first recovery deadline', () => fast(() async {
    final c = Subject()..wire(); await c.seek(const Duration(seconds: 40));
    final p = c._videoPlayerController!;
    p.nativeLog('ffmpeg', 'error', '[tcp @ 0x123] ffurl_read returned 0xffffff99');
    final first = c._retryTimer;
    check(first != null, 'prefixed read error lost');
    for (var i = 0; i < 20; i++) p.nativeLog('ffmpeg', 'error', 'tcp: ffurl_read returned -5');
    check(identical(first, c._retryTimer), 'error burst reset recovery deadline');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(p.calls.where((s) => s.startsWith('open:')).length == 1, 'native errors bypassed retry budget');
  }));
  await scenario('read-error completed at mid-file cannot auto-next and resumes saved position', () => fast(() async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.state.position = const Duration(seconds: 37); p.state.buffer = const Duration(seconds: 42);
    c.buffered.value = 42;
    p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    p.state.completed = true; p.state.playing = false; p.state.buffering = false;
    p.completedController.add(true);
    check(c.completionCount == 0, 'read failure published natural completion');
    p.state.position = Duration.zero;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(p.calls.contains('open:37'), 'abnormal EOF lost saved position');
    check(!p.calls.contains('replay:0'), 'abnormal EOF replayed zero');
  }));
  await scenario('premature EOF without read evidence is suppressed but never retries by guess', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.state.position = const Duration(seconds: 37); p.completedController.add(true);
    check(c.completionCount == 0, 'premature EOF accepted');
    check(c._retryTimer == null, 'EOF alone invented a read failure');
  });
  await scenario('persistent mid-file EOF recovers, transient EOF and actual end do not', () => fast(() async {
    for (final mode in ['stuck', 'cleared', 'end']) {
      final c = Subject()..wire(); final p = c._videoPlayerController!;
      final s = c._btrPlayback!;
      p.state.position = mode == 'end' ? p.state.duration : const Duration(seconds: 37);
      p.completedController.add(true);
      c._checkBtrPlayback(s);
      s.now = 14999; c._checkBtrPlayback(s);
      check(c._retryTimer == null, 'early EOF recovery');
      if (mode == 'cleared') p.state.completed = false;
      s.now = 15000; c._checkBtrPlayback(s);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      check(p.calls.contains('open:37') == (mode == 'stuck'), 'wrong EOF recovery: '+mode);
    }
  }));
  await scenario('zero native errors plus sustained current transport stall reopens once', () => fast(() async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    final s = c._btrPlayback!; p.state.position = const Duration(seconds: 37);
    p.state.buffering = true; c.isBuffering.value = true;
    (s.transport as Transport).currentReadFailureAt = 0;
    (c as dynamic)._checkBtrPlayback(s);
    s.now = 14999; (c as dynamic)._checkBtrPlayback(s);
    check(c._retryTimer == null, 'short stall reopened');
    s.now = 15000; (c as dynamic)._checkBtrPlayback(s);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(p.calls.contains('open:37'), 'no-error stall never entered recovery');
    check(s.metrics.playerErrors == 0, 'fabricated native error');
    (s.transport as Transport).currentReadFailureAt = 15000;
    (c as dynamic)._checkBtrPlayback(s);
    s.now = 30000; (c as dynamic)._checkBtrPlayback(s);
    check(c._btrFailedGeneration == c._btrOpenGeneration && p.calls.contains('pause'), 'exhausted recovery buffers forever');
    check(p.calls.where((v) => v.startsWith('open:')).length == 1, 'unbounded reopen');
  }));
  await scenario('abnormal EOF followed by proxy failure enters stall recovery without classifying unknown errors', () => fast(() async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    final s = c._btrPlayback!; p.state.position = const Duration(seconds: 2);
    p.completedController.add(true);
    (c as dynamic)._checkBtrPlayback(s);
    s.now = 2500; (s.transport as Transport).currentReadFailureAt = s.now;
    s.now = 15000; (c as dynamic)._checkBtrPlayback(s);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(p.calls.contains('open:2') && c.completionCount == 0, 'completed/local failure chain lost');
  }));
  await scenario('pause, stale source and unsupported stall evidence do not reopen', () async {
    for (final mode in ['pause', 'source', 'no-evidence']) {
      final c = Subject(); final p = c._videoPlayerController!; final s = c._btrPlayback!;
      p.state.buffering = true;
      if (mode != 'no-evidence') (s.transport as Transport).currentReadFailureAt = 0;
      if (mode == 'pause') c._seekIntent.requestPlaying(false);
      if (mode == 'source') c._btrSourceIsCurrent = () => false;
      (c as dynamic)._checkBtrPlayback(s); s.now = 20000;
      (c as dynamic)._checkBtrPlayback(s);
      check(c._retryTimer == null, 'invalid stall recovered: \$mode');
    }
  });
  await scenario('natural EOF and deliberate end seek still publish completed', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.state.position = p.state.duration; p.completedController.add(true);
    check(c.completionCount == 1, 'natural EOF swallowed');
    await c.seek(p.state.duration); p.completedController.add(true);
    check(c.completionCount == 2, 'explicit end seek swallowed');
  });
  await scenario('native recovery respects pause and cancels on newer seek or source', () => fast(() async {
    final c = Subject()..wire(); await c.seek(const Duration(seconds: 40));
    final p = c._videoPlayerController!;
    p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    await c.seek(const Duration(seconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(!p.calls.contains('stop'), 'old error unloaded newer seek');
    p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    await c.pause(isInterrupt: true);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(!p.calls.contains('stop') && !p.state.playing, 'pause did not cancel pending recovery');
    final d = Subject()..wire(); await d.seek(const Duration(seconds: 40));
    d._videoPlayerController!.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    d._btrOpenGeneration++; d._btrPlayback = Session(d._videoPlayerController!);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(!d._videoPlayerController!.calls.contains('stop'), 'old source recovery survived');
  }));
  await scenario('independent interruptions recover and fourth confirmed fault waits for user', () => fast(() async {
    final c = Subject()..wire(); final p = c._videoPlayerController!; final s = c._btrPlayback!;
    p.state.position = const Duration(seconds: 20);
    for (var attempt = 1; attempt <= 4; attempt++) {
      p.state.buffering = c.isBuffering.value = true;
      p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      check(p.calls.where((x) => x.startsWith('open:')).length == (attempt > 3 ? 3 : attempt), 'wrong reopen count');
      if (attempt == 4) break;
      p.state.buffering = c.isBuffering.value = false;
      for (var i = 0; i <= 60; i++) {
        s.now += 1000; p.state.position += const Duration(seconds: 1);
        (c as dynamic)._checkBtrPlayback(s);
      }
      check(!c._btrRecovery.spent, 'healthy playback did not rearm');
    }
    check(c.btrRetryPosition.value == p.state.position, 'rolling limit lost position');
    s.now += 1800000;
    (c as dynamic)._checkBtrPlayback(s);
    check(c._retryTimer == null && !p.state.playing, 'time alone restarted stopped playback');
  }));
  await scenario('background recovery resumes only on return with the original pause intent', () async {
    for (final mode in ['resume', 'explicit-pause', 'closed']) {
      final view = BackgroundView(); final player = view.plPlayerController;
      view.didChangeAppLifecycleState(AppLifecycleState.paused);
      view.didChangeAppLifecycleState(AppLifecycleState.hidden);
      check(player.plays == 0 && !player.btrRecoveryPending, 'background resumed pending retry');
      if (mode == 'explicit-pause') player.pause();
      if (mode == 'closed') player.btrPlaybackIntentRevision = null;
      view.didChangeAppLifecycleState(AppLifecycleState.resumed);
      view.didChangeAppLifecycleState(AppLifecycleState.resumed);
      check(player.plays == (mode == 'resume' ? 1 : 0), 'stale background resume');
    }
  });
  await scenario('failed automatic open preserves position lost by native stop', () async {
    final c = Subject(); final p = c._videoPlayerController!;
    p.state.position = const Duration(minutes: 14);
    p.onOpen = () async => throw StateError('read failed');
    await c.refreshPlayer(automatic: true);
    check(c.btrRetryPosition.value == const Duration(minutes: 14), 'failed reopen lost resume target');
    check(!p.state.playing && c._btrFailedGeneration == c._btrOpenGeneration, 'failed recovery did not stop');
  });
  await scenario('failed same-source reopen silently renews once and preserves position', () async {
    final d = RetryDetail(); final c = d.plPlayerController; final p = c._videoPlayerController!;
    const target = Duration(seconds: 47);
    p.state.position = target;
    p.onOpen = () async => throw StateError('read failed');
    c._renewBtrSource = d._renewBtrPlayback;
    await c.refreshPlayer(automatic: true);
    check(d.qualities.length == 1 && c.dataStatus.value == DataStatus.loaded, 'lookup missing or manual button shown');
    d.response.complete(Success([Rendition(80,'avc',7,['fresh'])], [Rendition(3,'aac',0,['audio'])]));
    await Future<void>.delayed(Duration.zero);
    check(d.opens.single == target, 'renewal lost position');
  });
  await scenario('seek during renewal uses latest target and a paused seek stays paused', () async {
    for (final pause in [false, true]) {
      final c = Subject(); final s = c._btrPlayback!;
      final gate = Completer<void>(); final opens = <Duration>[];
      c._renewBtrSource = (at, current) async {
        await gate.future;
        if (current()) { opens.add(at); c.btrRetryPosition.value = null; }
      };
      s.transport.tracks['audio'] = TerminalTrack();
      await c._stopTerminalBtr(s);
      if (pause) await c.pause();
      const target = Duration(seconds: 52);
      await c.seek(target);
      gate.complete(); await Future<void>.delayed(Duration.zero);
      if (pause) {
        check(opens.isEmpty && c.btrRetryPosition.value == target && c.dataStatus.value == DataStatus.error, 'paused seek resumed or lost target');
      } else {
        check(opens.single == target, 'stale lookup overrode seek');
      }
    }
  });
  await scenario('pause and latest seek survive the native source handoff', () async {
    final c = Subject(); final p = c._videoPlayerController!;
    final gate = Completer<void>();
    c._loadingRenewedBtr = true;
    final load = c._sourceSequence.run((_) async {
      await gate.future;
      c._btrOpenGeneration++;
      c._loadingRenewedBtr = false;
    });
    await c.play();
    check(!p.state.playing && c._seekIntent.playRequested, 'started stale player');
    final first = c.seek(const Duration(seconds: 25));
    final last = c.seek(const Duration(seconds: 55));
    await c.pause();
    gate.complete();
    await Future.wait([load, first, last]);
    check(!p.calls.contains('seek:25') && p.state.position.inSeconds == 55 && !p.state.playing, 'handoff lost pause or latest seek');
  });
  await scenario('manual retry accepts only the visible failed video and saved target', () async {
    final d = RetryDetail(); const target = Duration(minutes: 14);
    d.plPlayerController._renewBtrSource = d._renewBtrPlayback;
    d.response.complete(Success([Rendition(80,'avc',7,['fresh-video'])], [Rendition(3,'aac',0,['fresh-audio'])]));
    d.plPlayerController.btrRetryPosition.value = target;
    await d.retryBtrFromHere(Duration.zero);
    d.cid.value = 8; await d.retryBtrFromHere(target);
    d.cid.value = 7; d.isClosed = true; await d.retryBtrFromHere(target);
    check(d.opens.isEmpty, 'stale page or position retried');
    d.isClosed = false;
    await Future.wait([d.retryBtrFromHere(target), d.retryBtrFromHere(target)]);
    check(d.opens.length == 1 && d.opens.single == target, 'manual resume skipped or duplicated');
    check(d.videoUrl == 'fresh-video' && d.audioUrl == 'fresh-audio' && d.qualities.single == 80, 'manual recovery reused stale URLs or switched quality');
  });
  await scenario('plain taps join, reload supersedes, and hidden pages cannot reacquire the player', () async {
    final d = RetryDetail();
    final first = d.queryVideoUrl(), joined = d.queryVideoUrl();
    check(d.queries.length == 1, 'duplicate initial lookup');
    final fresh = d.queryVideoUrl(fromReset: true);
    check(d.queries.length == 2, 'same-cid language reload ignored');
    d.queries.first.complete();
    await Future.wait([first, joined]);
    check(d._videoQuery != null, 'old completion released current request');
    d.suspendVideoPage();
    await d.queryVideoUrl(fromReset: true);
    check(d.queries.length == 2 && d._videoQuery == null, 'hidden lookup stole ownership');
    d.queries.last.complete();
    await fresh;
    check(d.resumeVideoPage() && !d.resumeVideoPage(), 'lost pending resume or repeated it');
    PlPlayerController.playOwner = (tag: 'another',);
    await d.queryVideoUrl();
    check(d.queries.length == 2, 'foreign owner was ignored');
    PlPlayerController.playOwner = (tag: 'current',);
  });
  await scenario('stale renewal cannot replace a new language or selection revision', () async {
    for (final language in [true, false]) {
      final d = RetryDetail();
      final old = d._renewBtrPlayback(const Duration(seconds: 24), () => true);
      if (language) { d.currLang.value = 'en'; } else { d._queryRevision++; }
      d.response.complete(Success([Rendition(80,'avc',7,['new-video'])], [Rendition(3,'aac',0,['new-audio'])]));
      await old;
      check(d.opens.isEmpty && d.videoUrl == 'old-video', 'stale response overwrote selection');
    }
  });
  await scenario('terminal track uses the verified tail, warms once and resumes at the live position', () async {
    final d = RetryDetail(), c = d.plPlayerController;
    final p = c._videoPlayerController!, s = c._btrPlayback!;
    p.state..playing = true..completed = false..position = const Duration(seconds: 25);
    s.metrics.bufferAheadSeconds = 12;
    s.transport.tracks['video'] = TerminalTrack();
    c._renewBtrSource = d._renewBtrPlayback;
    var warms = 0;
    c._primeBtrSource = () {
      warms++;
      d._renewal.prime(d._renewalKey, () => d.response.future);
    };
    await c._stopTerminalBtr(s);
    p.state.position = const Duration(seconds: 32);
    s.now = 7000;
    c._checkBtrPlayback(s);
    check(warms == 1 && p.calls.isEmpty && p.state.playing, 'discarded verified packets');
    d.response.complete(Success([Rendition(80,'avc',7,['new-video'])], [Rendition(3,'aac',0,['new-audio'])]));
    p.state.position = const Duration(seconds: 35);
    s.metrics.bufferAheadSeconds = 1;
    c._checkBtrPlayback(s);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    check(d.qualities.isEmpty && d.opens.single!.inSeconds == 35 && d.data.dash.video.first.playUrls.first == 'new-video',
        'stale manifest, duplicate lookup or rewind');
  });
  await scenario('late terminal callback cannot poison a new source generation', () async {
    final c = Subject(), p = c._videoPlayerController!, s = c._btrPlayback!;
    s.transport.tracks['video'] = TerminalTrack();
    c._btrOpenGeneration++;
    c._btrSourceIsCurrent = () => false;
    await c._stopTerminalBtr(s);
    check(c._btrFailedGeneration == -1 && p.calls.isEmpty, 'late callback affected new player');
  });
  await scenario('silent post-seek stall restores only the latest target and respects pause', () async {
    for (final paused in [false, true]) {
      final c = Subject(), p = c._videoPlayerController!, s = c._btrPlayback!;
      p.lateEof = false;
      p.state..playing = true..completed = false..buffering = true;
      await c.seek(const Duration(seconds: 10));
      for (int i = 0; i < 6; i++) {
        s.now = i * 1000; c._checkBtrPlayback(s);
      }
      await c.seek(const Duration(seconds: 71));
      if (paused) await c.pause();
      for (int i = 6; i <= 14; i++) {
        s.now = i * 1000; c._checkBtrPlayback(s);
      }
      await c._sourceSequence.runCurrent((_) async {});
      check(!p.calls.contains('open:10') && p.calls.contains('open:71') == !paused, 'lost latest seek or pause');
    }
  });
  await scenario('renewal budget exhaustion exposes retry instead of a hidden long timer', () async {
    final c = Subject(), s = c._btrPlayback!;
    c._renewBtrSource = (target,current) async {};
    for (final at in [0,3000,15000]) {
      s.now = at;
      check(c._btrRecovery.trySpend(Duration.zero, freshSource:true), 'unexpected budget');
    }
    s.transport.tracks['audio'] = TerminalTrack();
    await c._stopTerminalBtr(s);
    check(c._retryTimer == null && c.dataStatus.value == DataStatus.error &&
      c.btrRetryPosition.value != null, 'manual retry unavailable');
  });
  await scenario('terminal audio refreshes both selected streams once from the current position', () async {
    final d = RetryDetail(); final c = d.plPlayerController; final s = c._btrPlayback!;
    c._renewBtrSource = d._renewBtrPlayback;
    const target = Duration(minutes: 22);
    c._videoPlayerController!.state.position = target;
    s.transport.tracks['audio'] = TerminalTrack();
    await Future.wait([c._stopTerminalBtr(s), c._stopTerminalBtr(s)]);
    await c.play();
    check(d.qualities.length == 1 && c._btrRecovery.spent, 'duplicate or unbudgeted source refresh');
    d.response.complete(Success([Rendition(80,'hevc',12,['wrong']), Rendition(80,'avc',7,['fresh'])], [Rendition(3,'aac',0,['audio'])]));
    await Future<void>.delayed(Duration.zero);
    check(d.opens.single == target && d.videoUrl == 'fresh' && d.audioUrl == 'audio', 'lost target or selection');
  });
  await scenario('late renewal cannot override pause, source replacement or missing selected audio', () async {
    for (final change in ['pause', 'replace', 'missing audio', 'api failure']) {
      final d = RetryDetail(); final c = d.plPlayerController; final s = c._btrPlayback!;
      c._renewBtrSource = d._renewBtrPlayback;
      s.transport.tracks['video'] = TerminalTrack();
      await c._stopTerminalBtr(s);
      if (change == 'pause') await c.pause();
      if (change == 'replace') c._btrOpenGeneration++;
      if (change == 'api failure') {
        d.response.completeError(StateError('unavailable'));
      } else {
        d.response.complete(Success([Rendition(80,'avc',7,['fresh'])], change == 'missing audio' ? [] : [Rendition(3,'aac',0,['audio'])]));
      }
      await Future<void>.delayed(Duration.zero);
      check(d.opens.isEmpty && d.videoUrl == 'old-video' && c.btrRetryPosition.value != null, 'stale or partial renewal for '+change);
      await c.pause();
    }
  });
  await scenario('two-hour simulated timeline reaches one natural end after independent interruptions', () => fast(() async {
    final c = Subject()..wire(), p = c._videoPlayerController!, s = c._btrPlayback!;
    final toasts = SmartDialog.toasts;
    p.state..duration = const Duration(hours: 2)..playing = true..completed = false;
    for (var second = 1; second < 7200; second++) {
      s.now += 1000;
      final position = Duration(seconds: second);
      p.state.position = position;
      s.readRecovery.position(position, advancing: true);
      c._checkBtrPlayback(s);
      if (second == 1200 || second == 5700) {
        p.state..completed = true..playing = false;
        p.completedController.add(true);
        c._checkBtrPlayback(s);
        s.now += 15000; c._checkBtrPlayback(s);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        check(p.state.position == position && p.state.playing, 'mid-film EOF required user input');
      } else if (second == 3300) {
        p.isPlayingStateChangeAllowed = true;
        p.nativeFlag('core-idle', false);
        p.nativeFlag('pause', true);
        p.nativeFlag('core-idle', true);
        s.metrics.bufferAheadSeconds = 12;
        c._checkBtrPlayback(s); s.now += 1500; c._checkBtrPlayback(s);
        await Future<void>.delayed(Duration.zero);
        check(p.state.playing && p.state.position == position, 'native pause did not resume');
        p.nativeFlag('core-idle', false);
      }
    }
    p.state..position = p.state.duration..completed = true..playing = false;
    p.completedController.add(true);
    check(c.completionCount == 1 && c.btrRetryPosition.value == null && SmartDialog.toasts == toasts, 'early completion or retry prompt');
    check(p.calls.where((x) => x.startsWith('open:')).join(',') == 'open:1200,open:5700', 'unexpected native reloads');
  }));
  await scenario('two-hour film finishes after two frozen textures while sound and position advance', () async {
    final c = Subject()..wire(), p = c._videoPlayerController!, s = c._btrPlayback!;
    final opened = <int>[];
    final faults = [2940, 6300];
    var frozen = false, ticks = 0;
    final toasts = SmartDialog.toasts;
    p.state..duration = const Duration(hours: 2)..playing = true..completed = false;
    p.frameStamp = 1;
    while (p.state.position < p.state.duration && ticks++ < 7250) {
      s.now += 1000;
      p.state.position += const Duration(seconds: 1);
      s.readRecovery.position(p.state.position, advancing: true);
      if (faults.isNotEmpty && p.state.position.inSeconds == faults.first) {
        faults.removeAt(0); frozen = true;
      }
      p.framePending = frozen;
      if (!frozen) p.frameStamp = p.frameStamp! + 1000000000;
      c._checkBtrPlayback(s);
      if (c._reopening) {
        await c._sourceSequence.runCurrent((_) async {});
        check(frozen && p.state.playing && c.btrRetryPosition.value == null, 'unexpected stop or prompt');
        opened.add(p.state.position.inSeconds); frozen = false;
      }
    }
    check(opened.join(',') == '2939,6299', 'did not replay exactly from last moving image: \$opened');
    check(!frozen && p.state.position == p.state.duration && c.completionCount == 0, 'missed end');
    p.state..completed = true..playing = false;
    p.completedController.add(true);
    check(c.completionCount == 1 && SmartDialog.toasts == toasts, 'completion or manual intervention');
    check(s.metrics.events.where((e) => e['reason'] == 'video-stall').length == 2, 'missing freeze evidence');
  });
  await scenario('BTR seek with delayed callbacks or a failed command completes once at the real end', () async {
    for (final mode in ['on-time', 'late', 'failed']) {
      final c = Subject()..wire(), p = c._videoPlayerController!;
      p.state..completed = false..playing = true..position = const Duration(seconds: 12);
      p.lateEof = false;
      p.failSeek = mode == 'failed';
      await c.seek(const Duration(seconds: 40));
      p.failSeek = false;
      final first = mode == 'failed' ? 13 : mode == 'late' ? 43 : 40;
      for (int n = first; n <= 120; n++) {
        c.publishPosition(Duration(seconds: n));
      }
      p.state..playing = false..completed = true;
      p.completedController.add(true);
      await c._sourceSequence.runCurrent((_) async {});
      check(c.completionCount == 1 && p.state.position.inSeconds == 120 &&
          p.calls.where((v) => v == 'seek:40').length == 1, 'stale seek survived: ' + mode);
    }
  });
  await scenario('sparse VFR from 3.9s to 12.1s never restarts, even with a frame briefly pending', () async {
    final c = Subject()..wire(), p = c._videoPlayerController!, s = c._btrPlayback!;
    p.state..completed = false..playing = true..duration = const Duration(seconds: 20);
    for (var ms = 500; ms <= 20000; ms += 500) {
      s.now = ms;
      final hold = ms >= 4000 && ms < 12100;
      p.frameStamp = hold ? 3900 : ms;
      p.framePending = ms == 12000;
      s.metrics.videoPacketSeconds = hold ? 12.1 : ms / 1000;
      s.metrics.nativeAvProbe = {'audio-pts': ms / 1000};
      c.publishPosition(Duration(milliseconds: ms));
      c._checkBtrPlayback(s);
      check(!c._reopening && !c._btrRecovery.spent, 'intentional hold caused a restart');
    }
    p.state..completed = true..playing = false;
    p.completedController.add(true);
    check(c.completionCount == 1 && p.calls.isEmpty, 'VFR did not complete naturally');
  });
  await scenario('two-hour playback survives buffering, missing surface and stale audio without intervention', () async {
    final c = Subject()..wire(), p = c._videoPlayerController!, s = c._btrPlayback!;
    final faults = <int>[1200, 2940, 6300], resumes = <int>[];
    final toasts = SmartDialog.toasts;
    int? fault;
    p.state..duration = const Duration(hours: 2)..completed = false..playing = true;
    for (var tick = 0; p.state.position < p.state.duration && tick < 7300; tick++) {
      final n = p.state.position.inSeconds + 1;
      s.now += 1000;
      if (faults.isNotEmpty && n == faults.first) fault = faults.removeAt(0);
      if (fault == null) p.frameStamp = n;
      if (fault == 2940) p.frameStamp = null;
      p.framePending = fault != null;
      p.nativeFlag('paused-for-cache', fault == 1200);
      s.metrics.nativeAvProbe = {'audio-pts': (fault == 6300 ? 6299 : n).toDouble()};
      c.publishPosition(Duration(seconds: n));
      c._checkBtrPlayback(s);
      if (c._reopening) {
        await c._sourceSequence.runCurrent((_) async {});
        resumes.add(p.state.position.inSeconds);
        check(fault != null && p.state.playing, 'unexpected reload or left paused');
        fault = null;
      }
    }
    check(resumes.join(',') == '1199,2939,6299' && p.state.position == p.state.duration,
        'failed to recover automatically at the last good frame: ' + resumes.toString());
    p.state..completed = true..playing = false;
    p.completedController.add(true);
    check(c.completionCount == 1 && c.btrRetryPosition.value == null && SmartDialog.toasts == toasts,
        'completion or manual intervention');
  });
  await scenario('latest play intent wins during automatic replacement of the same source', () async {
    for (final resume in [true, false]) {
      final c = Subject(), p = c._videoPlayerController!;
      p.state..playing = true..completed = false..position = const Duration(seconds: 30);
      final transport = c._btrPlayback!.transport as Transport;
      final gate = transport.retiring = Completer<void>();
      final reopening = c.refreshPlayer(automatic: true);
      await Future<void>.delayed(Duration.zero);
      check(p.calls.contains('retire'), 'did not reach source retirement');
      await c.pause();
      if (resume) await c.play();
      check(!p.state.playing, 'play was sent to the retired player');
      gate.complete(); await reopening;
      check(p.state.playing == resume && p.state.position.inSeconds == 30, 'lost latest play/pause');
    }
  });
  await scenario('audio PTS detects a frozen video clock and a second freeze silently renews both tracks', () async {
    final c = Subject(), p = c._videoPlayerController!, s = c._btrPlayback!;
    final renewed = <Duration>[];
    c._renewBtrSource = (target, current) async {
      check(current(), 'stale renewal');
      renewed.add(target);
      c.btrRetryPosition.value = null;
    };
    p.state..playing = true..completed = false;
    for (var i = 0; i < 17; i++) {
      s.now += 1000;
      p.state.position = const Duration(seconds: 41);
      p.frameStamp = i == 0 ? 1 : 2;
      p.framePending = i > 1;
      s.metrics.nativeAvProbe = {'audio-pts': 40.0 + i};
      c._checkBtrPlayback(s);
      if (c._reopening) await c._sourceSequence.runCurrent((_) async {});
      if (renewed.isNotEmpty) break;
    }
    check(p.calls.where((x) => x.startsWith('open:')).join() == 'open:41', 'same-source restart');
    check(renewed.single.inSeconds == 41 && c.btrRetryPosition.value == null, 'fresh source required a click');
  });
  await scenario('a queued frame recovery yields to a new frame, pause, seek, background or hidden video', () async {
    for (final mode in ['frame', 'pause', 'seek', 'hidden', 'route', 'audio', 'source']) {
      final c = Subject(), p = c._videoPlayerController!, s = c._btrPlayback!;
      final held = Completer<void>();
      final owner = c._sourceSequence.runCurrent((_) => held.future);
      p.state..playing = true..completed = false;
      for (var i = 0; i <= 8; i++) {
        s.now += 1000; p.state.position = Duration(seconds: 40 + i);
        p.frameStamp = i == 0 ? 1 : 2; p.framePending = i > 1; c._checkBtrPlayback(s);
      }
      check(c._reopening, 'no queued recovery');
      Future<void>? seek;
      switch (mode) {
        case 'frame': p.frameStamp = 3;
        case 'pause': await c.pause();
        case 'seek': seek = c.seek(const Duration(seconds: 70));
        case 'hidden': WidgetsBinding.instance.lifecycleState = AppLifecycleState.hidden;
        case 'route': Subject._isCurrVideoPage = false;
        case 'audio': c.onlyPlayAudio.value = true;
        case 'source': c._btrSourceIsCurrent = () => false;
      }
      held.complete(); await owner; await seek;
      await c._sourceSequence.runCurrent((_) async {});
      WidgetsBinding.instance.lifecycleState = AppLifecycleState.resumed;
      Subject._isCurrVideoPage = true;
      check(!c._btrRecovery.spent && !p.calls.contains('stop'), 'stale video recovery: \$mode');
    }
  });
  await scenario('a native mid-film pause resumes in place only for active play intent', () async {
    for (final mode in ['native', 'user', 'source', 'natural end']) {
      final c = Subject(), p = c._videoPlayerController!, s = c._btrPlayback!;
      const target = Duration(seconds: 50);
      s.readRecovery.position(target, advancing: true);
      p.state..position = target..completed = false..playing = false;
      c._checkBtrPlayback(s);
      if (mode == 'user') await c.pause();
      if (mode == 'source') c._btrSourceIsCurrent = () => false;
      if (mode == 'natural end') p.state..completed = true..position = p.state.duration;
      s.now = 1500; c._checkBtrPlayback(s);
      await Future<void>.delayed(Duration.zero);
      check(p.state.playing == (mode == 'native') && !p.calls.contains('stop') && !p.calls.contains('replay:0'), 'wrong in-place resume: '+mode);
    }
  });
  await scenario('native pause with playable cache resumes in either flag order; cache wait alone stays native', () async {
    for (final flags in [['pause', 'core-idle'], ['core-idle', 'pause'], ['paused-for-cache']]) {
      final c = Subject(), p = c._videoPlayerController!, s = c._btrPlayback!;
      const position = Duration(seconds: 47);
      s.readRecovery.position(position, advancing: true);
      s.metrics.bufferAheadSeconds = 12;
      p.state..position = position..playing = true..completed = false;
      p.isPlayingStateChangeAllowed = true;
      p.nativeFlag('core-idle', false);
      for (final flag in flags) {
        p.nativeFlag(flag, true);
        c._checkBtrPlayback(s);
      }
      final paused = flags.contains('pause');
      check(p.state.buffering && p.state.playing != paused, 'incorrect native state');
      for (final time in [1500, 5000, 16000]) {
        s.now = time;
        c._checkBtrPlayback(s);
        await Future<void>.delayed(Duration.zero);
      }
      check(p.state.playing && p.state.position == position, 'stuck after '+flags.join(','));
      final events = s.metrics.events.where((e) => e['event'] == 'player-unpause');
      check(events.length == (paused ? 1 : 0), 'unexpected unpause count');
      check(p.calls.isEmpty && !c._btrRecovery.spent && c.btrRetryPosition.value == null, 'unneeded reload or prompt');
    }
  });
  await scenario('system pause during native idle cancels pending play intent', () async {
    final c = Subject(), p = c._videoPlayerController!, s = c._btrPlayback!;
    const position = Duration(seconds: 47);
    s.readRecovery.position(position, advancing: true);
    s.metrics.bufferAheadSeconds = 12;
    p.state..position = position..playing = false..completed = false..buffering = true;
    c.playerStatus = Status.paused;
    Subject._instance = c;
    try {
      c._checkBtrPlayback(s);
      await Subject.pauseIfExists();
      s.now = 16000;
      c._checkBtrPlayback(s);
      await Future<void>.delayed(Duration.zero);
      check(!c._seekIntent.playRequested && !p.state.playing, 'system pause was discarded during idle');
    } finally {
      Subject._instance = null;
    }
  });
  await scenario('transient renewal API failure resumes without a click', () async {
    final c = Subject(), attempts = <Duration>[];
    final s = c._btrPlayback!;
    const target = Duration(minutes: 22);
    c._videoPlayerController!.state.position = target;
    s.transport.tracks['audio'] = TerminalTrack();
    c._renewBtrSource = (at, current) async {
      attempts.add(at);
      if (attempts.length == 1) throw const SocketException('fixture');
      if (current()) c.btrRetryPosition.value = null;
    };
    await runZoned(() async {
      await c._stopTerminalBtr(s);
      await Future<void>.delayed(Duration.zero);
      check(c.dataStatus.value == DataStatus.loaded && c._seekIntent.playRequested, 'transient API failure asked for manual retry');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      check(attempts.length == 2 && attempts.every((at) => at == target) && c.btrRetryPosition.value == null, 'fresh lookup never resumed');
    }, zoneSpecification: ZoneSpecification(createTimer: (self, parent, zone, duration, callback) {
      if (duration >= const Duration(seconds: 1)) {
        return parent.createTimer(zone, const Duration(milliseconds: 5), () { s.now += duration.inMilliseconds; callback(); });
      }
      return parent.createTimer(zone, duration, callback);
    }));
  });
  await scenario('mid-file EOF survives a native position and duration reset', () => fast(() async {
    final c = Subject()..wire(), p = c._videoPlayerController!, s = c._btrPlayback!;
    const target = Duration(minutes: 42);
    p.state..playing = true..completed = false..position = target..duration = const Duration(hours: 2);
    s.readRecovery.position(target, advancing: true);
    c._checkBtrPlayback(s);
    p.state..playing = false..completed = true..position = Duration.zero..duration = Duration.zero;
    p.completedController.add(true);
    c._checkBtrPlayback(s); s.now = 15000; c._checkBtrPlayback(s);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(c.completionCount == 0 && p.calls.contains('open:2520'), 'false end switched episode or lost position');
  }));
  await scenario('an exhausted read uses the native deadline only while the same gap remains', () => fast(() async {
    for (final state in ['dead', 'refilling', 'reconnected', 'new-failure', 'healthy', 'paused']) {
      final c = Subject(), p = c._videoPlayerController!, s = c._btrPlayback!;
      final transport = s.transport as Transport;
      p.state..completed = false..playing = true..buffering = true..position = const Duration(seconds: 52);
      s.metrics.bufferAheadSeconds = state == 'healthy' ? 9 : 0;
      c.isBuffering.value = true;
      transport.interruptedRead = ('video', 4);
      c._checkBtrPlayback(s);
      if (state == 'refilling') s.metrics.bufferAheadSeconds = 4;
      if (state == 'reconnected') transport.interruptedRead = null;
      if (state == 'new-failure') transport.interruptedRead = ('video', 5);
      if (state == 'paused') c._seekIntent.requestPlaying(false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      check(p.calls.contains('open:52') == (state == 'dead'), 'unexpected reopen: ' + state);
      check(s.metrics.playerErrors == 0, 'invented a native error');
    }
  }));
  await scenario('mid-film empty cache sustained without a native read error recovers', () => fast(() async {
    final c = Subject(), p = c._videoPlayerController!, s = c._btrPlayback!;
    p.state..completed = false..playing = true..buffering = true..position = const Duration(seconds: 52);
    s.metrics.bufferAheadSeconds = 0; c.isBuffering.value = true;
    c._checkBtrPlayback(s); s.now = 15000; c._checkBtrPlayback(s);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    check(p.calls.contains('open:52'), 'dry buffering required manual refresh');
  }));
  await scenario('manual play can renew after exhaustion while the source queue is owned', () async {
    final c = Subject(); final s = c._btrPlayback!;
    const target = Duration(minutes: 3);
    c._videoPlayerController!.state.position = target;
    final opens = <Duration>[];
    c._renewBtrSource = (at, current) async {
      await c._sourceSequence.runCurrent((valid) async {
        if (!current() || !valid()) return;
        opens.add(at);
        c.btrRetryPosition.value = null;
      });
    };
    c._btrRecovery.trySpend(target, freshSource: true);
    s.transport.tracks['video'] = TerminalTrack();
    await c._stopTerminalBtr(s);
    check(opens.isEmpty && c.btrRetryPosition.value == target, 'terminal event bypassed automatic budget');
    await c._sourceSequence.runCurrent((_) async {
      c._processing = true;
      await c.play();
      c._processing = false;
    }).timeout(const Duration(seconds: 2));
    await c._sourceSequence.runCurrent((_) async {});
    check(opens.length == 1 && opens.single == target, 'manual play waited on its own queue');
  });
  await scenario('pause while automatic stop is in flight prevents playback', () async {
    final c = Subject(); final p = c._videoPlayerController!;
    final stopping = p.stopping = Completer<void>();
    final pending = c.refreshPlayer(automatic: true);
    await Future<void>.delayed(Duration.zero);
    await c.pause();
    stopping.complete(); await pending;
    check(!p.state.playing && p.calls.contains('open:0'), 'recovery ignored pause');
  });
  await scenario('decoder/audio errors and warnings do not trigger transport reopen', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.nativeLog('ad', 'error', 'Could not open codec secret');
    p.nativeLog('ffmpeg', 'warn', 'HTTP error 503 Service Unavailable');
    p.nativeLog('ao', 'error', 'audio output failed');
    check(c._retryTimer == null, 'non-read error retried source');
  });
  await scenario('original path retains existing completed behavior and HTTP error handling', () async {
    final c = Subject()..wire(); c._btrPlayback = null;
    final p = c._videoPlayerController!;
    p.state.position = const Duration(seconds: 37); p.completedController.add(true);
    p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
    check(c.completionCount == 1 && c._retryTimer == null, 'original path changed');
  });

  await scenario('native error listener retires four actual blocked sockets before exact dual-track reload', () => fast(() async {
    final bytes = Uint8List.fromList(List.generate(16 * 1024 * 1024, (i) => i % 251));
    final cdn = FakeCdn(bytes)..audioBytes = Uint8List.fromList(bytes.map((b) => b ^ 0x55).toList());
    await cdn.start();
    final metrics = BtrMetrics(BtrMode.combined), scheduler = BtrScheduler();
    final transport = BtrTransport(mode: BtrMode.combined, metrics: metrics,
      scheduler: scheduler, network: FakeNetwork(scheduler, metrics, cdn));
    final sockets = <Socket>[];
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    c._btrPlayback!.transport = transport;
    try {
      final urls = await transport.start([for (final kind in ['video', 'audio'])
        BtrTrackSpec(kind: kind, urls: ['https://origin.bilivideo.com/\$kind.m4s'])]);
      for (final kind in ['video', 'audio', 'video', 'audio']) {
        final uri = Uri.parse(urls[kind]!);
        final socket = await Socket.connect(uri.host, uri.port); sockets.add(socket);
        socket.write('GET \${uri.path} HTTP/1.1\\r\\nHost: \${uri.host}:\${uri.port}\\r\\nRange: bytes=0-\\r\\n\\r\\n');
        await socket.flush();
      }
      await waitUntil(() => (transport.snapshot()['openProxyResponses'] ?? transport.snapshot()['activeProxyHandlers']) == 4 &&
        (transport.snapshot()['tracks'] as List).every((t) => (t['demands'] as List).any((d) => d['stage'] == 'proxy-write' && d['progressAgeMs'] >= 50)));
      await c.seek(const Duration(seconds: 40));
      check(metrics.cancellations == 0, 'seek cancelled valid GETs');
      final admitted = await fetchLocal(urls['video']!, range: 'bytes=-100');
      check(admitted.length == 100, 'blocked writers prevented new read');
      // Independently inject the classified native error: backpressure alone
      // no longer creates a 503, but the bounded reopen path must still work.
      p.nativeLog('ffmpeg', 'error', 'HTTP error 503 Service Unavailable');
      final opened = Completer<void>();
      p.onOpen = () async {
        check(transport.snapshot()['activeProxyHandlers'] == 0 && scheduler.active == 0 && scheduler.queued == 0, 'reload overtook cleanup');
        for (final t in transport.snapshot()['tracks'] as List) check(t['orderedReservationBytes'] == 0, 'reservation leak');
        final v = await fetchLocal(urls['video']!, range: 'bytes=-100');
        final a = await fetchLocal(urls['audio']!, range: 'bytes=-100');
        check(v.length == 100 && a.length == 100, 'reload byte count');
        for (var i = 0; i < 100; i++) {
          check(v[i] == bytes[bytes.length-100+i] && a[i] == (v[i] ^ 0x55), 'reload mixed or corrupted tracks');
        }
        opened.complete();
      };
      await opened.future.timeout(const Duration(seconds: 4));
      check(transport.snapshot()['peakProxyHandlers'] == 4, 'handler cap changed');
      check(metrics.terminalFailures == 0, 'retirement became terminal failure');
    } finally {
      c._retryTimer?.cancel(); for (final s in sockets) s.destroy();
      await transport.close(); await cdn.close();
    }
  }));
  await scenario('capacity seek stops native consumption before retirement and reloads the exact target', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.state..completed = false..playing = true; p.lateEof = false;
    (c._btrPlayback!.transport as Transport).seekRequiresPlayerRetirement = true;
    await c.seek(const Duration(seconds: 40));
    check(p.calls.contains('stop') && p.calls.contains('retire') && p.calls.contains('open:40'), 'capacity seek did not unload before reload');
    check(p.calls.indexOf('stop') < p.calls.indexOf('retire') && p.calls.indexOf('retire') < p.calls.indexOf('open:40'), 'ownership order violated');
    check(p.state.position.inSeconds == 40 && p.state.playing, 'target or play intent lost');
    check(!p.calls.contains('replay:0') && !p.calls.contains('seek:40'), 'capacity path used stale native seek or replay');
    check(!c._btrRecovery.spent, 'explicit seek spent automatic read retry budget');
  });
  await scenario('capacity reload preserves newer seek and explicit pause while stop is pending', () async {
    for (final pause in [false, true]) {
      final c = Subject()..wire(); final p = c._videoPlayerController!;
      p.state..completed = false..playing = true; p.lateEof = false;
      (c._btrPlayback!.transport as Transport).seekRequiresPlayerRetirement = true;
      final gate = Completer<void>(); p.stopping = gate;
      final first = c.seek(const Duration(seconds: 40));
      await Future<void>.delayed(Duration.zero);
      try {
        check(p.calls.contains('stop') && !p.calls.contains('retire'), 'retired before native stop completed');
        final newer = c.seek(const Duration(seconds: 60));
        if (pause) { c._seekIntent.requestPlaying(false); await p.pause(); }
        gate.complete(); await first; await newer;
        check(p.state.position.inSeconds == 60, 'new target lost during capacity stop');
        check(p.state.playing == !pause, 'explicit play/pause intent lost');
        check(p.calls.contains('open:60') && !p.calls.contains('open:40'), 'opened obsolete target');
        check(p.calls.where((s) => s == 'stop').length == 1, 'unbounded capacity reload');
      } finally { if (!gate.isCompleted) gate.complete(); await first; }
    }
  });
  await scenario('capacity reload cannot reopen a replaced source or a closed task', () async {
    for (final close in [false, true]) {
      final c = Subject()..wire(); final p = c._videoPlayerController!;
      p.state..completed = false..playing = true; p.lateEof = false;
      (c._btrPlayback!.transport as Transport).seekRequiresPlayerRetirement = true;
      final gate = Completer<void>(); p.stopping = gate;
      final seeking = c.seek(const Duration(seconds: 40));
      await Future<void>.delayed(Duration.zero);
      try {
        check(p.calls.contains('stop'), 'capacity stop was not entered');
        if (close) c._taskScope.closed = true;
        else { c._btrOpenGeneration++; c._btrPlayback = Session(p); }
        gate.complete(); await seeking;
        check(!p.calls.any((s) => s.startsWith('open:')), 'stale source reopened');
      } finally { if (!gate.isCompleted) gate.complete(); await seeking; }
    }
  });
  await scenario('failed native stop never retires consumed GETs or opens a second source', () async {
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.state..completed = false..playing = true; p.lateEof = false; p.failStop = true;
    (c._btrPlayback!.transport as Transport).seekRequiresPlayerRetirement = true;
    await c.seek(const Duration(seconds: 40));
    check(p.calls.length == 1 && p.calls.single == 'stop', 'stop failure retired or reopened valid consumers');
    check(c._btrPlayback!.metrics.snapshot()['seekCommandFailures'] == 1, 'stop failure was hidden');
    check(!c._reopening && p.state.playing, 'stop failure corrupted playback ownership');
  });
  await scenario('full eight-response capacity remains owned until stop and reload verifies both tracks', () async {
    final bytes = Uint8List.fromList(List.generate(16 * 1024 * 1024, (i) => i % 251));
    final cdn = FakeCdn(bytes)..audioBytes = Uint8List.fromList(bytes.map((b) => b ^ 0x55).toList());
    await cdn.start();
    final metrics = BtrMetrics(BtrMode.combined), scheduler = BtrScheduler();
    final transport = BtrTransport(mode: BtrMode.combined, metrics: metrics,
      scheduler: scheduler, network: FakeNetwork(scheduler, metrics, cdn));
    final sockets = <Socket>[];
    final c = Subject()..wire(); final p = c._videoPlayerController!;
    p.state..completed = false..playing = true; p.lateEof = false;
    c._btrPlayback!.transport = transport;
    final gate = Completer<void>(); p.stopping = gate;
    Future<void>? seeking;
    try {
      final urls = await transport.start([for (final kind in ['video', 'audio'])
        BtrTrackSpec(kind: kind, urls: ['https://origin.bilivideo.com/\$kind.m4s'])]);
      for (var i = 0; i < 8; i++) {
        final uri = Uri.parse(urls[i.isEven ? 'video' : 'audio']!);
        final socket = await Socket.connect(uri.host, uri.port); sockets.add(socket);
        socket.write('GET \${uri.path} HTTP/1.1\\r\\nHost: \${uri.host}:\${uri.port}\\r\\nRange: bytes=0-\\r\\n\\r\\n');
        await socket.flush();
      }
      await waitUntil(() => transport.snapshot()['openProxyResponses'] == 8);
      var opened = false;
      p.onOpen = () async {
        check(transport.snapshot()['openProxyResponses'] == 0 && scheduler.active == 0 && scheduler.queued == 0, 'reload overtook capacity release');
        for (final t in transport.snapshot()['tracks'] as List) check(t['orderedReservationBytes'] == 0, 'retirement leaked bytes');
        final v = await fetchLocal(urls['video']!, range: 'bytes=-100');
        final a = await fetchLocal(urls['audio']!, range: 'bytes=-100');
        check(v.length == 100 && a.length == 100, 'reload bytes missing');
        for (var i = 0; i < 100; i++) check(v[i] == bytes[bytes.length-100+i] && a[i] == (v[i] ^ 0x55), 'track data changed');
        opened = true;
      };
      seeking = c.seek(const Duration(seconds: 40));
      await Future<void>.delayed(Duration.zero);
      check(p.calls.contains('stop') && metrics.cancellations == 0 && transport.snapshot()['openProxyResponses'] == 8, 'GETs retired before confirmed stop');
      gate.complete(); await seeking;
      check(opened && p.state.playing && p.state.position.inSeconds == 40, 'capacity reload did not resume');
      check(transport.snapshot()['proxyCapacityRejections'] == 0 && metrics.terminalFailures == 0, 'capacity reload emitted rejection or terminal failure');
      check(transport.snapshot()['peakProxyHandlers'] == 4 && scheduler.peak <= 16, 'resource limits changed');
    } finally {
      if (!gate.isCompleted) gate.complete(); await seeking;
      c._retryTimer?.cancel(); for (final s in sockets) s.destroy();
      await transport.close(); await cdn.close();
    }
  });
  if (failures.isNotEmpty) throw StateError(failures.join(', '));
}
''');
    final result = await Process.run(Platform.resolvedExecutable, [
      '--packages=${root.path}/tool/btr_tests/.dart_tool/core_package_config.json',
      fixture.path,
    ]);
    stdout.write(result.stdout);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('PASS: reopen stops'));
  });
}
