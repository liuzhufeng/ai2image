import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// 章节序号徽标（1/2/3）
class SectionBadge extends StatelessWidget {
  final int n;
  const SectionBadge({super.key, required this.n});

  @override
  Widget build(BuildContext context) => Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: AppColors.primaryLight,
          borderRadius: BorderRadius.circular(6),
        ),
        alignment: Alignment.center,
        child: Text('$n',
            style: const TextStyle(
                color: AppColors.primary,
                fontSize: 13,
                fontWeight: FontWeight.w600)),
      );
}

/// 选项 chip 组（单选）
class ChipsGroup extends StatelessWidget {
  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;
  final Set<String> disabled;

  /// 紧凑模式（服饰库筛选区）：padding 4x11、字 11
  final bool compact;

  const ChipsGroup({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.disabled = const {},
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: compact ? 6 : 8,
      runSpacing: compact ? 6 : 8,
      children: options.map((o) {
        final selected = o == value;
        final off = disabled.contains(o);
        return InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: off ? null : () => onChanged(o),
          child: Container(
            padding: compact
                ? const EdgeInsets.symmetric(horizontal: 11, vertical: 4)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? AppColors.primaryLight : Colors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: selected ? AppColors.primary : AppColors.border,
                width: selected ? 1.2 : 1,
              ),
            ),
            child: Text(
              o,
              style: TextStyle(
                fontSize: compact ? 11 : 13,
                color: off
                    ? AppColors.textSub
                    : selected
                        ? AppColors.primary
                        : AppColors.text,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

/// 折叠卡片（默认收起，头部显示摘要）
class CollapseCard extends StatefulWidget {
  final Widget leading;
  final String title;
  final String summary;
  final List<Widget> children;

  const CollapseCard({
    super.key,
    required this.leading,
    required this.title,
    required this.summary,
    required this.children,
  });

  @override
  State<CollapseCard> createState() => _CollapseCardState();
}

class _CollapseCardState extends State<CollapseCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(
                children: [
                  widget.leading,
                  const SizedBox(width: 8),
                  Text(widget.title,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  Flexible(
                    child: Text(widget.summary,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textSub)),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: _open ? 0.25 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: const Icon(Icons.chevron_right,
                        size: 20, color: AppColors.textSub),
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: widget.children,
              ),
            ),
        ],
      ),
    );
  }
}

/// 标签行（左侧标题 + 右侧内容）
class FieldLabel extends StatelessWidget {
  final String text;
  final bool required;
  const FieldLabel({super.key, required this.text, this.required = false});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6, top: 8),
        child: Row(
          children: [
            if (required)
              const Text('* ',
                  style: TextStyle(color: AppColors.danger, fontSize: 14)),
            Text(text,
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ],
        ),
      );
}

/// 描边按钮（白底蓝边蓝字）
class OutlineAction extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;
  final bool expanded;
  final bool danger;

  const OutlineAction({
    super.key,
    required this.text,
    this.onPressed,
    this.expanded = true,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = danger ? AppColors.danger : AppColors.primary;
    final btn = OutlinedButton(
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: color,
        side: BorderSide(color: color),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      ),
      onPressed: onPressed,
      child: Text(text, style: const TextStyle(fontSize: 15)),
    );
    return expanded ? SizedBox(width: double.infinity, child: btn) : btn;
  }
}

/// 渐变主按钮（原型 .action-btn / .btn-clear 同款：高 57、圆角 10、字 17 白粗）
class GradientActionButton extends StatelessWidget {
  final String text;
  final List<Color> colors;
  final VoidCallback? onPressed;
  final bool loading;

  const GradientActionButton({
    super.key,
    required this.text,
    required this.colors,
    this.onPressed,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 57,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: const Alignment(-1, -0.4),
          end: const Alignment(1, 0.4),
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onPressed,
          child: Center(
            child: loading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : Text(text,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    );
  }
}

/// 底部主操作行：清除数据(3) + 开始生成(7)
class MainActionRow extends StatelessWidget {
  final VoidCallback onClear;
  final VoidCallback? onGenerate;
  final bool loading;
  final String generateText;
  final EdgeInsetsGeometry padding;

  const MainActionRow({
    super.key,
    required this.onClear,
    this.onGenerate,
    this.loading = false,
    this.generateText = '开始生成',
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: GradientActionButton(
              text: '清除数据',
              colors: const [Color(0xFFFF5151), Color(0xFFF04444)],
              onPressed: loading ? null : onClear,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 7,
            child: GradientActionButton(
              text: generateText,
              colors: const [Color(0xFF5299F7), Color(0xFF386DF0)],
              onPressed: onGenerate,
              loading: loading,
            ),
          ),
        ],
      ),
    );
  }
}

/// 状态标签（生成成功/生成失败）
class StatusTag extends StatelessWidget {
  final bool ok;
  const StatusTag({super.key, required this.ok});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: ok ? const Color(0xFFE7F7F0) : const Color(0xFFFDECEC),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          ok ? '生成成功' : '生成失败',
          style: TextStyle(
              fontSize: 12,
              color: ok ? AppColors.ok : AppColors.danger,
              fontWeight: FontWeight.w500),
        ),
      );
}

OverlayEntry? _lastToast;

/// 居中 toast：屏幕正中间显示，3 秒后自动关闭（新 toast 顶掉旧的）。
void showSnack(BuildContext context, String msg, {bool error = false}) {
  _lastToast?.remove();
  final overlay = Overlay.of(context);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => IgnorePointer(
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 40),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: error ? AppColors.danger : const Color(0xE6252A33),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(msg,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 14)),
          ),
        ),
      ),
    ),
  );
  _lastToast = entry;
  overlay.insert(entry);
  Future.delayed(const Duration(seconds: 3), () {
    try {
      entry.remove();
    } catch (_) {}
    if (_lastToast == entry) _lastToast = null;
  });
}

/// 底部 tab 跳转总线：HomeShell 监听 [ShellNav.tick] 后切到 [ShellNav.target]。
/// 各生成页提交成功后调用 [goToHistoryTab] 统一跳到「历史记录」tab（#1/#3）。
class ShellNav {
  ShellNav._();

  /// 目标 tab 索引（3=历史记录）。
  static int target = 3;

  /// 变更计数器：每次跳转 +1，监听者收到后读取 [target]。
  static final ValueNotifier<int> tick = ValueNotifier<int>(0);

  /// 「再次生成」回填载荷（生成记录页点击后携带参数跳回对应生成页；
  /// 各页监听 tick 后取走并清空，见 [applyRegenPayload]）。
  static RegeneratePayload? regen;

  /// 本次跳转是否要顺带压入「生成记录」二级页（仅提交成功流程需要；
  /// 「再次生成」跳转不压栈，调用方自己 pop 掉当前记录页）。
  static bool pushRecords = false;

  /// 跳转指定 tab（可选携带子 tab 与「再次生成」载荷）。
  static void go(int tab,
          {int? aiSub, int? makeoverSub, int? scene, RegeneratePayload? regenPayload,
          bool pushRecords = false}) {
    target = tab;
    if (aiSub != null) _aiSub = aiSub;
    if (makeoverSub != null) _makeoverSub = makeoverSub;
    if (scene != null) _scene = scene;
    regen = regenPayload;
    ShellNav.pushRecords = pushRecords;
    tick.value++;
  }

  static int _aiSub = 0;
  static int _makeoverSub = 0;
  static int _scene = 0;

  /// 当前 AI 生图子 tab（0=文生图 1=图生图）。
  static int get aiSub => _aiSub;

  /// 当前换装写真子 tab（0=换装写真 1=服饰库）。
  static int get makeoverSub => _makeoverSub;

  /// 当前 AI 工坊场景（0=电商套图 1=A+详情页 2=服饰穿戴 3=爆款复刻 4=带货图文）。
  static int get scene => _scene;
}

/// 「再次生成」回填载荷：生成记录页 → 对应生成页。
class RegeneratePayload {
  const RegeneratePayload({
    required this.pageType,
    required this.prompt,
    this.ratio = '1:1',
    this.tier = '自动',
    this.detail = '自动',
    this.pair = '',
    this.refPaths = const [],
    this.refSlotKeys = const [],
  });

  /// 页面类型（与 _featureOfPage 的 key 一致）。
  final String pageType;
  final String prompt;
  final String ratio;
  final String tier;
  final String detail;

  /// 渠道|模型 对（空=跟随全局默认）。
  final String pair;

  /// 参考图本地路径列表（再次生成时回填槽位/参考图）。
  final List<String> refPaths;

  /// 参考图对应的槽位键（与 refPaths 平行；第 12 轮：空槽位不再导致错位回填）。
  final List<String> refSlotKeys;
}

/// 跳转到「历史记录」tab（8 个生成页提交成功后、任务行点击共用的落点）。
void goToHistoryTab() {
  ShellNav.target = 3;
  ShellNav.pushRecords = true;
  ShellNav.tick.value++;
}

/// 提交成功弹窗（#4）：标题「已提交」/内容含「可在历史记录查看进度」/
/// 「知道了」按钮关闭。弹出即跳转历史记录 tab（#1），
/// 关闭方式（按钮/点外部）不影响跳转。
Future<void> showSubmittedDialog(BuildContext context) async {
  goToHistoryTab();
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('已提交'),
      content: const Text('已提交后台生成，可在生成记录查看进度。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

/// 二次确认弹窗（#1 #2：清除数据 / 清除日志等破坏性操作的统一入口）。
/// 返回 true 才执行后续动作；取消、点外部关闭都返回 false。
/// 第 13 轮：countdown > 0 时确认按钮倒计时 N 秒后才能点击（防误触）。
Future<bool> confirmDanger(
  BuildContext context, {
  String title = '操作确认',
  required String message,
  String okText = '确定',
  int countdown = 0,
}) async {
  if (countdown <= 0) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        content: Text(message,
            style: const TextStyle(fontSize: 13, height: 1.6)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: Text(okText),
          ),
        ],
      ),
    );
    return ok == true;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => _CountdownConfirmDialog(
      title: title,
      message: message,
      okText: okText,
      countdown: countdown,
    ),
  );
  return ok == true;
}

/// 带倒计时的确认弹窗：确认按钮 N 秒内禁用并显示「清除（N 秒）」，到 0 才可点。
class _CountdownConfirmDialog extends StatefulWidget {
  const _CountdownConfirmDialog({
    required this.title,
    required this.message,
    required this.okText,
    required this.countdown,
  });

  final String title;
  final String message;
  final String okText;
  final int countdown;

  @override
  State<_CountdownConfirmDialog> createState() => _CountdownConfirmDialogState();
}

class _CountdownConfirmDialogState extends State<_CountdownConfirmDialog> {
  late int _left = widget.countdown;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_left <= 1) {
        setState(() => _left = 0);
        _timer?.cancel();
      } else {
        setState(() => _left--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      content: Text(widget.message,
          style: const TextStyle(fontSize: 13, height: 1.6)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: _left <= 0 ? () => Navigator.pop(context, true) : null,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.danger,
            disabledForegroundColor: AppColors.danger.withValues(alpha: 0.35),
          ),
          child: Text(_left > 0 ? '${widget.okText}（$_left 秒）' : widget.okText),
        ),
      ],
    );
  }
}

/// 底部悬浮操作栏（#6）：清除数据（红渐变 flex 3）+ 开始生成（蓝渐变 flex 7），
/// 高 48、圆角 10、17px 白字；始终显示在内容区底部（bottomNavigation 上方）。
class BottomActionDock extends StatelessWidget {
  final VoidCallback onClear;
  final VoidCallback onGenerate;
  const BottomActionDock({
    super.key,
    required this.onClear,
    required this.onGenerate,
  });

  static const _redGrad = LinearGradient(
    begin: Alignment(-1, -0.4),
    end: Alignment(1, 0.4),
    colors: [Color(0xFFFF5151), Color(0xFFF04444)],
  );
  static const _blueGrad = LinearGradient(
    begin: Alignment(-1, -0.4),
    end: Alignment(1, 0.4),
    colors: [Color(0xFF5299F7), Color(0xFF386DF0)],
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: SizedBox(
                height: 48,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: _redGrad,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: TextButton(
                    onPressed: onClear,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      shape:
                          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('清除数据',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w700)),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 7,
              child: SizedBox(
                height: 48,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: _blueGrad,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x59386DF0),
                        blurRadius: 18,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: TextButton(
                    onPressed: onGenerate,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      shape:
                          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('开始生成',
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 提示词放大编辑弹层：输入框内放大按钮点击后调用，恢复按钮收起。
Future<void> showPromptExpandDialog(
    BuildContext context, TextEditingController ctrl, String hint) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('提示词（放大编辑）',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const Spacer(),
                IconButton(
                  tooltip: '恢复原状',
                  icon: const Icon(Icons.close_fullscreen, size: 20),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLines: 12,
              maxLength: 5000,
              decoration:
                  InputDecoration(hintText: hint, counterText: ''),
            ),
          ],
        ),
      ),
    ),
  );
}
