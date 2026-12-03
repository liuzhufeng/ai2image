import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/gen_task.dart';
import '../providers/app_state.dart';
import '../theme.dart';
import 'common.dart';

/// 「本页任务」卡：展示某生成页的后台任务（最新在上），只读 GenTaskService。
/// - 状态徽标：排队中 / 生成中(简转圈) / 完成√ / 失败✗(红字)
/// - 提示词前 20 字；排队行附「前面还有 N 个」
/// - 失败行：错误文案(红) + 「重试」按钮
class PageTaskCard extends StatelessWidget {
  final String pageType;

  /// 「清除数据」时刻（毫秒）：早于/等于它的任务行不再显示（#12：本页维度展示清空；
  /// 后台任务本身与历史记录不受影响）。
  final int clearedAt;

  const PageTaskCard({super.key, required this.pageType, this.clearedAt = 0});

  @override
  Widget build(BuildContext context) {
    // 直接监听 GenTaskService（AppState 持有），任务变更即时刷新。
    final service = context.watch<AppState>().tasks;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final tasks = service
            .tasksFor(pageType)
            .where((t) => t.createdAt.millisecondsSinceEpoch > clearedAt)
            .toList();
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('本页任务',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text('${tasks.length} 单',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textSub)),
                  ],
                ),
                const SizedBox(height: 8),
                if (tasks.isEmpty)
                  const Text('暂无任务：点击「开始生成」提交后台生成，可连续提交多单',
                      style:
                          TextStyle(fontSize: 12, color: AppColors.textSub))
                else
                  ...tasks.map((t) => _TaskRow(
                        task: t,
                        ahead: service.queuedAheadOf(t),
                        onRetry: () => service.retry(t.id),
                      )),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TaskRow extends StatelessWidget {
  final GenTask task;
  final int ahead;
  final VoidCallback onRetry;

  const _TaskRow({required this.task, required this.ahead, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final prompt = task.prompt.length > 20
        ? '${task.prompt.substring(0, 20)}…'
        : task.prompt;
    final failed = task.status == 'failed';
    // 任务行点击跳「历史记录」tab（#3，落点与 #1 一致）；
    // 失败行的「重试」按钮自身消费点击，不影响跳转。
    return InkWell(
      onTap: goToHistoryTab,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _statusBadge(),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(prompt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13)),
                if (task.status == 'queued' && ahead > 0)
                  Text('前面还有 $ahead 个',
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.textSub)),
                if (failed && (task.errorText ?? '').isNotEmpty)
                  Text(task.errorText!,
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.danger)),
              ],
            ),
          ),
          if (failed)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                  minimumSize: const Size(48, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: const Text('重试', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusBadge() {
    switch (task.status) {
      case 'queued':
        return const _Badge(
            text: '排队中', color: AppColors.textSub, bg: Color(0xFFF0F1F3));
      case 'running':
        return const _Badge(
            text: '生成中',
            color: AppColors.primary,
            bg: Color(0xFFEAF2FE),
            spinner: true);
      case 'done':
        return const _Badge(
            text: '完成 √', color: AppColors.ok, bg: Color(0xFFE7F7F0));
      default:
        return const _Badge(
            text: '失败 ✗', color: AppColors.danger, bg: Color(0xFFFDECEC));
    }
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color color;
  final Color bg;
  final bool spinner;

  const _Badge({
    required this.text,
    required this.color,
    required this.bg,
    this.spinner = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (spinner)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(strokeWidth: 1.5, color: color),
              ),
            ),
          Text(text,
              style: TextStyle(
                  fontSize: 11, color: color, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}
