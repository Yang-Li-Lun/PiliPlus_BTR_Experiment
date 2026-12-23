import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/services/audio_sync/controller.dart';
import 'package:PiliPlus/services/audio_sync/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Map<String, Object?> data;
  late AudioSyncSettingsStore store;
  late AudioSyncController controller;
  late List<(String, String)> writes;

  setUp(() {
    data = {};
    store = AudioSyncSettingsStore((key) => data[key], (key, value) async {
      data[key] = value;
    });
    controller = AudioSyncController(store);
    writes = [];
  });
  tearDown(() => controller.dispose());

  test(
    'missing and malformed settings default to zero; values are bounded',
    () {
      expect(store.defaultMs, 0);
      for (final value in [null, '500', 0.5, false, <String, int>{}]) {
        data[AudioSyncSettingsStore.key] = value;
        expect(store.defaultMs, 0);
      }
      for (final pair in [(3000, 2000), (-3000, -2000), (74, 70), (-74, -70)]) {
        data[AudioSyncSettingsStore.key] = pair.$1;
        expect(store.defaultMs, pair.$2);
      }
    },
  );

  test('all 401 steps preserve mpv sign and seconds, including endpoints', () {
    for (var ms = -2000; ms <= 2000; ms += 10) {
      expect(double.parse(AudioSyncValue.seconds(ms)), ms / 1000);
      expect(AudioSyncValue.normalize(ms), ms);
    }
    expect(AudioSyncValue.seconds(50), '0.050');
    expect(AudioSyncValue.seconds(-50), '-0.050');
    expect(AudioSyncValue.direction(50), '聲音延後');
    expect(AudioSyncValue.direction(-50), '畫面延後');
    expect(AudioSyncValue.label(50), '+50 ms');
    expect(AudioSyncValue.label(0), '0 ms');
  });

  test('live edits synchronously set only audio-delay, clamp and reset', () {
    controller
      ..selectMedia('A')
      ..attach((key, value) => writes.add((key, value)))
      ..step(1)
      ..step(-1)
      ..step(-1)
      ..setValue(9000)
      ..step(1)
      ..setValue(-9000)
      ..step(-1)
      ..reset();
    expect(writes.map((e) => e.$1).toSet(), {'audio-delay'});
    expect(writes.map((e) => e.$2), [
      '0.000',
      '0.010',
      '0.000',
      '-0.010',
      '2.000',
      '2.000',
      '-2.000',
      '-2.000',
      '0.000',
    ]);
    expect(data, isEmpty);
  });

  test(
    'quality/CDN changes keep cid; parts/episodes have distinct identities',
    () {
      final a = audioSyncMediaKey(
        source: 'https://cdn-a/720?token=old',
        cid: 12,
        bvid: 'BV1',
      );
      final quality = audioSyncMediaKey(
        source: 'https://cdn-b/1080?token=new',
        cid: 12,
        bvid: 'BV1',
      );
      final part = audioSyncMediaKey(
        source: 'https://cdn-b/1080',
        cid: 13,
        bvid: 'BV1',
      );
      expect(a, quality);
      expect(a, isNot(part));
      expect(
        audioSyncMediaKey(source: 'one', epid: 2),
        audioSyncMediaKey(source: 'two', epid: 2),
      );
      expect(
        audioSyncMediaKey(source: '/offline/a'),
        isNot(audioSyncMediaKey(source: '/offline/b')),
      );
      expect(
        audioSyncMediaKey(source: 'one', isLive: true),
        isNot(audioSyncMediaKey(source: 'one')),
      );
      controller
        ..selectMedia(a)
        ..setValue(350)
        ..selectMedia(quality);
      expect(controller.valueMs, 350);
      controller.selectMedia(part);
      expect(controller.valueMs, 0);
    },
  );

  test(
    'load hooks and replacing a native player apply latest current value',
    () {
      controller
        ..selectMedia('A')
        ..attach((key, value) => writes.add((key, value)))
        ..setValue(-450)
        ..reapply(); // quality/open/refresh load hook
      expect(writes.last, ('audio-delay', '-0.450'));
      final oldCount = writes.length;
      controller
        ..detach()
        ..setValue(650);
      final replacement = <String>[];
      controller.attach((_, value) => replacement.add(value));
      expect(replacement, ['0.650']);
      expect(writes.length, oldCount);
      controller
        ..dispose()
        ..reapply()
        ..setValue(1000);
      expect(replacement, ['0.650']);
    },
  );

  test('full controller recreation keeps only the same most recent video', () {
    final memory = AudioSyncMemory();
    AudioSyncController(store, memory: memory)
      ..selectMedia('A')
      ..setValue(700)
      ..dispose();
    final second = AudioSyncController(store, memory: memory)..selectMedia('A');
    expect(second.valueMs, 700);
    second.selectMedia('B');
    expect(second.valueMs, 0);
    second.selectMedia('A');
    expect(second.valueMs, 0);
    second.dispose();
  });

  test('late load callbacks cannot write after replacement or disposal', () {
    final oldLoad = controller.attach((key, value) => writes.add((key, value)));
    controller.setValue(200);
    final count = writes.length;
    controller.detach();
    oldLoad();
    expect(writes.length, count);
    final next = <String>[];
    final newLoad = controller.attach((_, value) => next.add(value));
    controller.setValue(-500);
    oldLoad();
    expect(next, ['0.200', '-0.500']);
    newLoad();
    expect(next.last, '-0.500');
    expect(next.length, 3);
    controller.dispose();
    newLoad();
    expect(next.length, 3);
  });

  test(
    'explicit save affects next video; reset and unsaved edits do not persist',
    () async {
      controller
        ..selectMedia('A')
        ..setValue(250);
      expect(await controller.saveDefault(), isTrue);
      controller
        ..setValue(-100)
        ..selectMedia('A');
      expect(controller.valueMs, -100);
      expect(store.defaultMs, 250);
      controller.selectMedia('B');
      expect(controller.valueMs, 250);
      controller.reset();
      expect(store.defaultMs, 250);
      expect(await controller.saveDefault(), isTrue);
      expect(store.defaultMs, 0);
    },
  );

  test('settings draft never changes active compensation', () async {
    controller
      ..selectMedia('A')
      ..setValue(150);
    final draft = AudioSyncController(store)..setValue(-300);
    expect(store.defaultMs, 0);
    await draft.saveDefault();
    expect(controller.valueMs, 150);
    controller.selectMedia('B');
    expect(controller.valueMs, -300);
    draft.dispose();
  });

  test('native rejection is visible and a successful reset recovers', () {
    controller
      ..attach((_, _) => throw StateError('rejected'))
      ..setValue(500);
    expect(controller.applyFailed, isTrue);
    controller
      ..attach((key, value) => writes.add((key, value)))
      ..reset();
    expect(controller.applyFailed, isFalse);
    expect(writes.last, ('audio-delay', '0.000'));
  });

  test('save errors leave default intact and can be retried', () async {
    var fail = true;
    final failing = AudioSyncController(
      AudioSyncSettingsStore((key) => data[key], (key, value) async {
        if (fail) throw StateError('disk');
        data[key] = value;
      }),
    )..setValue(400);
    expect(await failing.saveDefault(), isFalse);
    expect(failing.saveFailed, isTrue);
    expect(store.defaultMs, 0);
    fail = false;
    expect(await failing.saveDefault(), isTrue);
    expect(failing.saveFailed, isFalse);
    expect(store.defaultMs, 400);
    failing.dispose();
  });

  test(
    'pending save captures clicked value and survives controller disposal',
    () async {
      final gate = Completer<void>();
      final pending = AudioSyncController(
        AudioSyncSettingsStore((key) => data[key], (key, value) async {
          await gate.future;
          data[key] = value;
        }),
      )..setValue(350);
      final saved = pending.saveDefault();
      pending.setValue(900);
      expect(await pending.saveDefault(), isFalse);
      pending.dispose();
      gate.complete();
      expect(await saved, isTrue);
      expect(store.defaultMs, 350);
    },
  );

  test('Hive disk reopen preserves only explicitly saved default', () async {
    final parent = Directory('.dart_tool/audio-sync-hive')
      ..createSync(recursive: true);
    final directory = parent.createTempSync('store-');
    final hive = Hive..init(directory.path);
    try {
      var box = await hive.openBox<dynamic>('settings');
      final diskStore = AudioSyncSettingsStore(
        (key) => box.get(key),
        (key, value) => box.put(key, value),
      );
      final session = AudioSyncController(diskStore)
        ..selectMedia('A')
        ..setValue(-850);
      await session.saveDefault();
      session
        ..setValue(1250)
        ..dispose();
      await box.close();
      box = await hive.openBox<dynamic>('settings');
      expect(diskStore.defaultMs, -850);
      expect(box.keys.toList(), [AudioSyncSettingsStore.key]);
      final next = AudioSyncController(diskStore)..selectMedia('B');
      expect(next.valueMs, -850);
      next.dispose();
    } finally {
      await hive.close();
      directory.deleteSync(recursive: true);
    }
  });
}
