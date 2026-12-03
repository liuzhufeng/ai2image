import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../theme.dart';
import 'api_config_page.dart';
import 'history_page.dart';
import 'log_page.dart';

/// 「我的」tab：设置/菜单页，3 行入口卡（图标 + 名称 + 副标题 + 右箭头）。
/// 生成记录 / 模型配置 / 系统日志 均为二级页（左上返回）。
/// 服饰库管理留在换装写真模块（评审修订），不在此页。
class MyPage extends StatelessWidget {
  const MyPage({super.key});

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    // 第 13 轮：生成记录菜单行右侧显示未查看的生成成功记录数（0 时隐藏）。
    final unviewed = app.unviewedCount;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      children: [
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              _menuRow(
                context,
                emoji: '🕘',
                title: '生成记录',
                subtitle: '全部生成历史',
                page: const HistoryPage(),
                badge: unviewed,
              ),
              const Divider(height: 1, indent: 60),
              _menuRow(
                context,
                emoji: '⚙️',
                title: '模型配置',
                subtitle: '渠道 · 模型 · 备份',
                page: const ApiConfigPage(),
              ),
              const Divider(height: 1, indent: 60),
              _menuRow(
                context,
                emoji: '📋',
                title: '系统日志',
                subtitle: 'API 调用日志',
                page: const LogPage(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 菜单行：图标 + 名称/副标题 + 右箭头（[badge]>0 时名称右侧显示红点数字徽标）。
  Widget _menuRow(
    BuildContext context, {
    required String emoji,
    required String title,
    required String subtitle,
    required Widget page,
    int badge = 0,
  }) {
    return InkWell(
      onTap: () => _open(context, page),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(emoji, style: const TextStyle(fontSize: 19)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(title,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600))),
                      if (badge > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1),
                          constraints: const BoxConstraints(minWidth: 14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFF4D4F),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            badge > 99 ? '99+' : '$badge',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 9,
                                height: 1.2,
                                color: Colors.white,
                                fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textSub)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 20, color: AppColors.textSub),
          ],
        ),
      ),
    );
  }
}
