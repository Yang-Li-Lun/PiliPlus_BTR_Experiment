import 'package:PiliPlus/services/audio_sync/controller.dart';
import 'package:PiliPlus/services/audio_sync/settings.dart';
import 'package:material_ui/material_ui.dart';

Future<void> showAudioSyncDialog(
  BuildContext context,
  AudioSyncController controller,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('音畫同步調整'),
    content: SizedBox(
      width: 360,
      child: SingleChildScrollView(
        child: AudioSyncControls(controller: controller, playback: true),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('完成'),
      ),
    ],
  ),
);

class AudioSyncSettingsPage extends StatefulWidget {
  const AudioSyncSettingsPage({super.key, required this.store});
  final AudioSyncSettingsStore store;

  @override
  State<AudioSyncSettingsPage> createState() => _AudioSyncSettingsPageState();
}

class _AudioSyncSettingsPageState extends State<AudioSyncSettingsPage> {
  late final controller = AudioSyncController(widget.store);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('音畫同步調整')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: AudioSyncControls(controller: controller, playback: false),
            ),
          ),
        ],
      ),
    ),
  );
}

class AudioSyncControls extends StatelessWidget {
  const AudioSyncControls({
    super.key,
    required this.controller,
    required this.playback,
  });
  final AudioSyncController controller;
  final bool playback;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final value = controller.valueMs;
      final enabled = !controller.closed;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AudioSyncValue.label(value),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          Text(AudioSyncValue.direction(value), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          const Text('− 延後畫面　／　＋ 延後聲音', textAlign: TextAlign.center),
          Slider(
            value: value.toDouble(),
            min: AudioSyncValue.minMs.toDouble(),
            max: AudioSyncValue.maxMs.toDouble(),
            divisions:
                (AudioSyncValue.maxMs - AudioSyncValue.minMs) ~/
                AudioSyncValue.stepMs,
            label: AudioSyncValue.label(value),
            onChanged: enabled
                ? (value) => controller.setValue(value.round())
                : null,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: '減少 50 ms',
                onPressed: enabled && value > AudioSyncValue.minMs
                    ? () => controller.step(-1)
                    : null,
                icon: const Icon(Icons.remove),
              ),
              Flexible(
                child: TextButton(
                  onPressed: enabled ? controller.reset : null,
                  child: const Text('重設為 0 ms', textAlign: TextAlign.center),
                ),
              ),
              IconButton(
                tooltip: '增加 50 ms',
                onPressed: enabled && value < AudioSyncValue.maxMs
                    ? () => controller.step(1)
                    : null,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          if (controller.applyFailed)
            Text(
              '補償未套用，請重新調整或重設。',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          const SizedBox(height: 12),
          Text('已儲存預設：${AudioSyncValue.label(controller.defaultMs)}'),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: enabled && !controller.saving
                ? () async {
                    await controller.saveDefault();
                  }
                : null,
            child: Text(controller.saving ? '儲存中…' : '儲存目前值為預設'),
          ),
          if (controller.saveFailed)
            Text(
              '儲存失敗，預設值未更新。',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          const SizedBox(height: 8),
          Text(
            playback ? '調整即時套用；切換影片使用已儲存預設。' : '儲存後於下一部影片套用；不改變目前播放中的補償。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
    },
  );
}

/// Always visible for nonzero compensation, even with player controls hidden.
class AudioSyncIndicator extends StatelessWidget {
  const AudioSyncIndicator({super.key, required this.controller});
  final AudioSyncController controller;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.closed ||
            (controller.valueMs == 0 && !controller.applyFailed)) {
          return const SizedBox.shrink();
        }
        final label =
            '音畫 ${AudioSyncValue.label(controller.valueMs)}'
            '${controller.applyFailed ? ' · 未套用' : ''}';
        return Semantics(
          label: '$label，${AudioSyncValue.direction(controller.valueMs)}',
          child: DecoratedBox(
            decoration: const BoxDecoration(
              color: Color(0xB3000000),
              borderRadius: BorderRadius.all(Radius.circular(6)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                label,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ),
        );
      },
    ),
  );
}
