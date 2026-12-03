import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'home_shell.dart';

/// 系统日志页（按 松果绘图-系统日志.html 原型 #2 改版）：
/// API 调用日志倒序列表（时间 / 渠道·模型 / 请求摘要 / 成功失败徽标 / 响应摘要），
/// 标题栏不再放导出入口；页面下方悬浮「清除日志 / 导出日志」两个按钮：
/// - 清除日志：二次确认后删除全部日志 + 全部生成记录（模型配置/服饰库不受影响）；
/// - 导出日志：导出 JSON（环形最近 30 条，不含图片本体与 API 密钥）。
class LogPage extends StatefulWidget {
  const LogPage({super.key});

  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage> {
  List<Map<String, dynamic>> _logs = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    // 首帧后再取 AppState（initState 里不依赖 InheritedWidget 生命周期）。
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final logs = await context.read<AppState>().storage.loadLogs();
    if (!mounted) return;
    setState(() {
      _logs = logs; // 环形最多 30 条
      _loading = false;
    });
  }

  /// 清除日志（#2）：二次确认（5 秒倒计时）→ 删除全部日志 + 全部生成记录（保留模型配置）。
  Future<void> _clearLogs() async {
    final ok = await confirmDanger(
      context,
      title: '清除日志',
      message: '将删除全部日志与全部生成记录（含任务队列），模型配置与服饰库不受影响。此操作不可恢复。',
      okText: '清除',
      countdown: 5,
    );
    if (!ok || !mounted) return;
    await context.read<AppState>().clearLogsAndRecords();
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    showSnack(context, '日志与生成记录已清除');
  }

  /// 导出日志：存 JSON 到本机（最近 30 条）。
  Future<void> _exportLogs() async {
    try {
      final logs = await context.read<AppState>().storage.loadLogs();
      final json = const JsonEncoder.withIndent('  ').convert(logs);
      String two(int n) => n.toString().padLeft(2, '0');
      final now = DateTime.now();
      final stamp =
          '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}';
      final path = await FilePicker.saveFile(
        dialogTitle: '导出日志',
        fileName: '松果绘图日志-$stamp.json',
        bytes: utf8.encode(json),
      );
      if (path == null) return; // 用户取消
      if (mounted) showSnack(context, '日志已导出（共 ${logs.length} 条）');
    } catch (e) {
      var msg = e.toString();
      if (msg.startsWith('Exception: ')) msg = msg.substring(11);
      if (mounted) showSnack(context, '导出失败：$msg', error: true);
    }
  }

  String _timeText(dynamic iso) {
    final s = (iso ?? '').toString();
    return s.length >= 19 ? s.replaceFirst('T', ' ').substring(0, 19) : s;
  }

  @override
  Widget build(BuildContext context) {
    // 倒序展示（新日志在前）
    final logs = _logs.reversed.toList();
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Text('系统日志'),
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(-1, -0.4),
              end: Alignment(1, 0.4),
              colors: [Color(0xFF3988F8), Color(0xFF3478ED)],
            ),
          ),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => backOrHomeShell(context),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '记录最近 30 次接口调用（不含 API 密钥与图片本体）；「清除日志」会同时清空全部生成记录，不影响模型配置。',
                    style: TextStyle(fontSize: 11, color: AppColors.textSub),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(
                    child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator()))
                : logs.isEmpty
                    ? const Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.description_outlined,
                                size: 48, color: AppColors.textSub),
                            SizedBox(height: 8),
                            Text('暂无日志，生成一张图后就会有记录',
                                style: TextStyle(
                                    fontSize: 13, color: AppColors.textSub)),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                        itemCount: logs.length,
                        itemBuilder: (ctx, i) => _logCard(logs[i]),
                      ),
          ),
          _bottomActions(),
        ],
      ),
    );
  }

  /// 底部两个按钮：清除日志（次要、白底红字）/ 导出日志（主操作、蓝底白字）。
  Widget _bottomActions() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: OutlinedButton(
                  onPressed: _clearLogs,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFFE5484D),
                    side: const BorderSide(color: Color(0xFFFFE1E2)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('清除日志',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 44,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment(-1, -0.4),
                      end: Alignment(1, 0.4),
                      colors: [Color(0xFF5299F7), Color(0xFF386DF0)],
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TextButton(
                    onPressed: _exportLogs,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text('导出日志',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 单条日志卡：时间 + 徽标 / 渠道·模型 / 请求摘要 / 响应摘要。
  Widget _logCard(Map<String, dynamic> e) {
    final ok = e['ok'] == true;
    final status = e['statusCode'];
    final badgeText = ok ? '成功' : '失败 · ${status ?? '超时'}';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(_timeText(e['time']),
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF111827))),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: ok ? const Color(0xFFECFDF5) : const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(badgeText,
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: ok
                            ? const Color(0xFF059669)
                            : const Color(0xFFDC2626))),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('${e['channel'] ?? ''} · ${e['model'] ?? ''}',
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.text),
              overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text('${e['requestSummary'] ?? ''}',
              style:
                  const TextStyle(fontSize: 12, color: AppColors.textSub)),
          if ((e['responseSummary'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('${e['responseSummary']}',
                style:
                    const TextStyle(fontSize: 11, color: AppColors.textSub)),
          ],
        ],
      ),
    );
  }
}
