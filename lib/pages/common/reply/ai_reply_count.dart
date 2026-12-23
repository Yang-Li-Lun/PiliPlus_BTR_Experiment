import 'package:PiliPlus/grpc/ai_reply_filter.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class AiReplyCount extends StatelessWidget {
  const AiReplyCount(this.count, {super.key});

  final RxInt count;

  @override
  Widget build(BuildContext context) => Obx(() {
    final label = aiReplyCountLabel(count.value);
    if (label.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  });
}
