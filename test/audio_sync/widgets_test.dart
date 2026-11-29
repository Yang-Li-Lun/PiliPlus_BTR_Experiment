import 'package:PiliPlus/services/audio_sync/controller.dart';
import 'package:PiliPlus/services/audio_sync/settings.dart';
import 'package:PiliPlus/services/audio_sync/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Map<String, int> data;
  late AudioSyncSettingsStore store;
  late AudioSyncController controller;

  setUp(() {
    data = {};
    store = AudioSyncSettingsStore((key) => data[key], (key, value) async {
      data[key] = value;
    });
    controller = AudioSyncController(store)..selectMedia('A');
  });
  tearDown(() => controller.dispose());

  Future<void> controls(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 320,
            child: AudioSyncControls(controller: controller, playback: true),
          ),
        ),
      ),
    ),
  );

  testWidgets(
    'buttons and slider apply live, bounded at 10 ms, without saving',
    (tester) async {
      final writes = <String>[];
      controller.attach((_, value) => writes.add(value));
      await controls(tester);
      await tester.tap(find.byTooltip('增加 10 ms'));
      await tester.pump();
      expect(find.text('+10 ms'), findsOneWidget);
      expect(find.text('聲音延後'), findsOneWidget);
      expect(writes.last, '0.010');
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.divisions, 400);
      expect(slider.min, -2000);
      expect(slider.max, 2000);
      slider.onChanged!(-2000);
      await tester.pump();
      expect(find.text('畫面延後'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('減少 10 ms'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
      );
      slider.onChanged!(2000);
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('增加 10 ms'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('重設為 0 ms'));
      await tester.pump();
      expect(writes.last, '0.000');
      expect(data, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('only explicit save changes displayed default', (tester) async {
    await controls(tester);
    await tester.tap(find.byTooltip('增加 10 ms'));
    await tester.pump();
    expect(find.text('已儲存預設：0 ms'), findsOneWidget);
    await tester.tap(find.text('儲存目前值為預設'));
    await tester.pump();
    expect(find.text('已儲存預設：+10 ms'), findsOneWidget);
    await tester.tap(find.text('重設為 0 ms'));
    await tester.pump();
    expect(data[AudioSyncSettingsStore.key], 10);
  });

  testWidgets('rejected adjustment is visible in controls', (tester) async {
    controller.attach((_, _) => throw StateError('native rejection'));
    await controls(tester);
    expect(find.text('補償未套用，請重新調整或重設。'), findsOneWidget);
  });

  testWidgets('settings page discards unsaved draft when closed', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: AudioSyncSettingsPage(store: store)),
    );
    await tester.tap(find.byTooltip('增加 10 ms'));
    await tester.pump();
    expect(find.text('+10 ms'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(store.defaultMs, 0);
    expect(controller.valueMs, 0);
  });

  for (final size in [const Size(320, 640), const Size(640, 320)]) {
    testWidgets('dialog scrolls without overflow at $size and 1.5 text scale', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showAudioSyncDialog(context, controller),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('音畫同步調整'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('音畫同步調整'), findsNothing);
    });
  }
}
