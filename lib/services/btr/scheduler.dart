// Scheduling concepts adapted from Bilibili-thread-ripper (MIT).
// Copyright (c) 2026 Bilibili-thread-ripper contributors; see third_party/BTR-LICENSE.txt.
import 'dart:async';
import 'dart:math' as math;

import 'package:PiliPlus/services/btr/buffer_plan.dart';

class BtrCancelled implements Exception {
  const BtrCancelled();
}

class BtrCancel {
  final _done = Completer<void>();
  final Set<void Function()> _listeners = {};
  bool get cancelled => _done.isCompleted;
  Future<void> get done => _done.future;
  void check() {
    if (cancelled) throw const BtrCancelled();
  }

  /// Unlike binding Future.delayed, cancellation also removes the timer itself.
  Future<void> delay(Duration duration) async {
    check();
    final done = Completer<void>();
    final timer = Timer(duration, done.complete);
    final unlink = listen(() {
      timer.cancel();
      if (!done.isCompleted) done.completeError(const BtrCancelled());
    });
    try {
      await done.future;
    } finally {
      timer.cancel();
      unlink();
    }
  }

  void Function() listen(void Function() callback) {
    if (cancelled) {
      callback();
      return () {};
    }
    _listeners.add(callback);
    return () => _listeners.remove(callback);
  }

  void cancel() {
    if (cancelled) return;
    _done.complete();
    for (final callback in _listeners.toList()) {
      callback();
    }
    _listeners.clear();
  }

  Future<T> bind<T>(Future<T> future) async {
    final result = Completer<T>();
    final unlink = listen(() {
      if (!result.isCompleted) result.completeError(const BtrCancelled());
    });
    future.then(
      (value) {
        if (!result.isCompleted) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      },
    );
    try {
      return await result.future;
    } finally {
      unlink();
    }
  }
}

class _Waiter {
  _Waiter(this.token, this.audio, this.priority, this.order);
  final BtrCancel token;
  final bool audio;
  final int Function() priority;
  final int order;
  final completer = Completer<void Function()>();
  void Function()? unlink;
}

/// Shared across both tracks, including discovery, retries and hedge copies.
/// One slot is reserved for audio and one for a demanded head rescue.
class BtrScheduler {
  BtrScheduler({int limit = 8}) : _limit = limit.clamp(2, resourceLimit);
  // Preserve the validated Android connection budget, including probes/hedges.
  static const resourceLimit = 16;
  int _limit;
  int get limit => _limit;
  set limit(int value) {
    _limit = value.clamp(2, resourceLimit);
    _drain();
  }

  int active = 0;
  int videoActive = 0;
  int audioActive = 0;
  int peak = 0;
  int _sequence = 0;
  final _queue = <_Waiter>[];
  int get queued => _queue.length;

  bool hasRoomFor({required bool audio}) =>
      active < _limit &&
      (audio
          ? audioActive < math.max(2, _limit ~/ 4)
          : videoActive < _limit - 1);

  Future<void Function()> acquire(
    BtrCancel token, {
    required bool audio,
    required int Function() priority,
  }) {
    token.check();
    final w = _Waiter(token, audio, priority, _sequence++);
    _queue.add(w);
    w.unlink = token.listen(() {
      if (_queue.remove(w)) w.completer.completeError(const BtrCancelled());
    });
    _drain();
    return w.completer.future;
  }

  void _drain() {
    _queue.sort((a, b) {
      final rank = b.priority().compareTo(a.priority());
      return rank == 0 ? a.order.compareTo(b.order) : rank;
    });
    while (active < _limit && _queue.isNotEmpty) {
      final i = _queue.indexWhere((w) => hasRoomFor(audio: w.audio));
      if (i < 0) return;
      final w = _queue.removeAt(i);
      w.unlink?.call();
      active++;
      if (!w.audio) videoActive++;
      if (w.audio) audioActive++;
      peak = math.max(peak, active);
      var released = false;
      w.completer.complete(() {
        if (released) return;
        released = true;
        active--;
        if (!w.audio) videoActive--;
        if (w.audio) audioActive--;
        _drain();
      });
    }
  }
}

/// Android cap 16, versus the browser's 64. Counts useful ordered delivery,
/// never hedge waste. Only saturated demand may start a ten-second trial.
class BtrAdaptive {
  BtrAdaptive(this.scheduler, {this.automatic = true, int Function()? clock})
    : now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);
  final BtrScheduler scheduler;
  final bool automatic;
  final int Function() now;
  static const ladder = [8, 12, 16];
  final _samples = <(int, int)>[];
  int _changed = 0;
  int _restUntil = 0;
  int? _trialFrom;
  int _trialAt = 0;
  double _baseline = 0;
  double connectionBps = 0;
  double pieceMs = 0;
  // Scheduling deadlines are always wall time, even at non-unit playback rates.
  static const windowBytes = 4 * 1024 * 1024;
  int get videoDepth => math.max(1, scheduler.limit - 2);
  double ahead = 0;
  double _highWater = 0;
  int? _lastDemand;
  double rate = 1;
  double? videoAhead, audioAhead;
  double remaining({required bool audio}) =>
      (audio ? audioAhead : videoAhead) ?? ahead;
  bool _knownAhead = false;
  bool get canAnticipate =>
      playing && !buffering && _knownAhead && now() >= _restUntil;
  bool playing = false;
  bool buffering = false;
  double? durationSeconds;

  double? requiredBps(int total) {
    final seconds = durationSeconds;
    return seconds != null && seconds.isFinite && seconds > 0 && total > 0
        ? total / seconds * rate
        : null;
  }

  // Bound storage even when a full buffer bypasses throughput decisions.
  int get sampleCount => _samples.length;
  void _expire(int at) {
    if (_samples.isNotEmpty && at < _samples.last.$1) _samples.clear();
    if (_samples.isNotEmpty && at - _samples.first.$1 > 5000) {
      _samples.removeWhere((s) => at - s.$1 > 5000);
    }
  }

  double get throughput {
    _expire(now());
    if (_samples.isEmpty) return 0;
    return _samples.fold<int>(0, (sum, s) => sum + s.$2) *
        1000 /
        math.max(1000, _samples.last.$1 - _samples.first.$1 + 250);
  }

  void delivered(int bytes) {
    final at = now();
    _expire(at);
    if (_samples.isNotEmpty && at - _samples.last.$1 < 250) {
      final last = _samples.removeLast();
      _samples.add((last.$1, last.$2 + bytes));
    } else {
      _samples.add((at, bytes));
    }
    if (_trialFrom != null && at - _trialAt >= 10000) {
      if ((scheduler.queued > 0 || ahead < 12) && throughput <= _baseline) {
        scheduler.limit = _trialFrom!;
        _restUntil = at + 90000;
      }
      _trialFrom = null;
    }
  }

  void resetDemand() => _lastDemand = null;

  void demand({
    required bool playing,
    required bool buffering,
    required double? ahead,
    double? videoAhead,
    double? audioAhead,
    double rate = 1,
  }) {
    final at = now();
    final previousRate = this.rate;
    this.rate = BtrBufferPlan.validRate(rate);
    this.videoAhead = videoAhead == null ? null : videoAhead / this.rate;
    this.audioAhead = audioAhead == null ? null : audioAhead / this.rate;
    this.playing = playing;
    this.buffering = buffering;

    // Continuous playback ends at the first exhausted track or range.
    final bounds = [ahead, videoAhead, audioAhead].whereType<double>();
    _knownAhead = bounds.isNotEmpty;
    this.ahead = _knownAhead ? bounds.reduce(math.min) / this.rate : 0;

    // Measure cumulative loss during uninterrupted, saturated demand.
    // Reset the reference when samples are no longer comparable.
    final saturated = scheduler.active >= videoDepth;
    final last = _lastDemand;
    _lastDemand = playing && saturated && _knownAhead ? at : null;
    if (_lastDemand == null ||
        last == null ||
        at < last ||
        at - last > 1500 ||
        previousRate != this.rate) {
      _highWater = this.ahead;
    }
    _highWater = math.max(_highWater, this.ahead);
    final draining =
        this.ahead < BtrBufferPlan.refillSeconds &&
        _highWater - this.ahead > .2;
    final urgent =
        this.ahead < 6 &&
        scheduler.queued > 0 &&
        scheduler.active >= scheduler.limit - 1;
    if (!automatic ||
        !playing ||
        (!urgent && !draining) ||
        at < _restUntil ||
        at - _changed < 2500 ||
        _trialFrom != null ||
        throughput <= 0) {
      return;
    }
    _highWater = this.ahead;
    final next = ladder.where((v) => v > scheduler.limit).firstOrNull;
    if (next == null) return;
    _baseline = throughput;
    _trialFrom = scheduler.limit;
    _trialAt = _changed = at;
    scheduler.limit = next;
  }

  void pushback() {
    if (now() < _restUntil) return; // one refusal batch, one backoff
    scheduler.limit = automatic
        ? ladder.lastWhere((v) => v < scheduler.limit, orElse: () => 8)
        : math.max(2, scheduler.limit ~/ 2);
    _restUntil = now() + 180000;
    _trialFrom = null;
  }

  void sample(int bytes, int ms) {
    if (bytes < 48 * 1024 || ms <= 0) return;
    final bps = bytes * 1000 / ms;
    connectionBps = connectionBps == 0 ? bps : connectionBps * .7 + bps * .3;
    pieceMs = pieceMs == 0 ? ms.toDouble() : pieceMs * .7 + ms * .3;
  }

  int get pieceSize =>
      (connectionBps * .6 ~/ 65536 * 65536).clamp(65536, 1024 * 1024);

  int pieceSizeFor({required bool audio, required int total}) {
    final bulk = pieceSize;
    if (audio) {
      // A large audio write can cover tens of seconds and block the socket.
      final bytes = (requiredBps(total) ?? 32768) * 3;
      final blocks = (bytes / 65536).ceil().clamp(1, 4);
      return math.min(bulk, blocks * 65536);
    }
    final seconds = remaining(audio: false);
    if (!buffering && (!playing || seconds >= BtrBufferPlan.refillSeconds)) {
      return bulk;
    }
    // The ordered queue is byte-limited. Fit one whole piece per slot,
    // otherwise a fast earlier sample can leave most connections idle.
    final share = (windowBytes / videoDepth).ceil();
    final urgent = buffering || seconds < 4;
    return math.min(bulk, urgent ? math.min(share, 256 * 1024) : share);
  }

  int rescueDelayMs({required bool audio}) {
    if (!playing || !_knownAhead || now() < _restUntil) return hedgeMs;
    final left = remaining(audio: audio);
    if (buffering || left < 3) return math.min(hedgeMs, 250);
    if (left < 6) return math.min(hedgeMs, 400);
    return hedgeMs;
  }

  int get hedgeMs =>
      pieceMs == 0 ? 900 : (pieceMs * 1.5).round().clamp(250, 900);
}
