import 'dart:io';

import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/gen_record.dart';
import '../models/gen_task.dart';
import '../providers/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'home_shell.dart';

/// 生成记录页（原「历史记录」，收进「我的」）：
/// 独立二级页（生成记录 / 模型配置 / 系统日志 同款：左上返回 + AppBar 标题），
/// 「清空全部」在「共 N 条记录」统计行右侧。
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final _searchCtrl = TextEditingController();
  String _keyword = '';
  String _filter = '全部'; // 见 _filters（与原型 9 个 tab 对齐，#5）

  /// 筛选 tab（顺序与 松果绘图-生成记录.html 的 .filter-chip 一致）。
  static const _filters = [
    '全部',
    '文生图',
    '图生图',
    '换装写真',
    '带货图文',
    '服饰穿戴',
    '爆款复刻',
    'A+详情页',
    '电商套图',
  ];

  /// 筛选名 → 记录 feature 值（旧记录没有 feature 时按 mode 兜底）。
  static const _featureOfFilter = {
    '文生图': 'txt',
    '图生图': 'img',
    '带货图文': 'promo',
    '服饰穿戴': 'outfit',
    '爆款复刻': 'replica',
    'A+详情页': 'aplus',
    '电商套图': 'ecommerce',
    '换装写真': 'makeover',
  };

  /// 生成页 pageType → 记录 feature 值（任务行与记录共用同一套筛选口径）。
  static const _featureOfPage = {
    'txt2img': 'txt',
    'img2img': 'img',
    'makeover': 'makeover',
    'ecommerce': 'ecommerce',
    'aplus': 'aplus',
    'outfit': 'outfit',
    'replica': 'replica',
    'promo': 'promo',
  };

  /// 记录是否命中当前筛选（#5）。
  bool _matchFeature(String feature, int mode) {
    if (_filter == '全部') return true;
    final want = _featureOfFilter[_filter];
    if (want == null) return true;
    if (feature.isEmpty) {
      // 旧记录没有 feature：按 mode 兜底（0=文生图 / 1=图生图）
      return want == (mode == 0 ? 'txt' : 'img');
    }
    return feature == want;
  }

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(() {
      setState(() => _keyword = _searchCtrl.text.trim());
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// 页面名映射（生成中任务区显示所属页面）。
  static const _pageNames = {
    'txt2img': '文生图',
    'img2img': '图生图',
    'makeover': '换装写真',
    'ecommerce': '电商套图',
    'aplus': 'A+详情页',
    'outfit': '服饰穿戴',
    'replica': '爆款复刻',
    'promo': '带货图文',
  };

  /// 任务行状态标签：排队中 / 生成中 / 失败（就地标识，#13）。
  Widget _taskStatusTag(GenTask t) {
    final String label;
    final Color fg;
    final Color bg;
    switch (t.status) {
      case 'queued':
        label = '排队中';
        fg = AppColors.textSub;
        bg = const Color(0xFFF3F4F6);
      case 'running':
        label = '生成中';
        fg = AppColors.primary;
        bg = AppColors.primaryLight;
      case 'done':
        label = '成功';
        fg = AppColors.ok;
        bg = const Color(0xFFE7F7F0);
      default:
        label = '失败';
        fg = AppColors.danger;
        bg = const Color(0xFFFDECEC);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 12, color: fg, fontWeight: FontWeight.w500)),
    );
  }

  /// 未完成任务（无 recordId：排队/生成中/失败）与记录共用筛选口径（#13 #5）。
  bool _taskVisible(GenTask t) {
    if (_filter != '全部') {
      final want = _featureOfFilter[_filter];
      final pageFeature = _featureOfPage[t.pageType] ?? '';
      if (want != null && pageFeature != want) return false;
    }
    if (_keyword.isNotEmpty && !t.prompt.contains(_keyword)) return false;
    return true;
  }

  /// 任务内联行：未完成任务混排进列表（有 recordId 的任务由真实记录行展示，
  /// 不重复出现）。用任务自身 prompt/时间展示，生成完成换成真实记录（#13）。
  Widget _taskCard(AppState app, GenTask t) {
    final name = _pageNames[t.pageType] ?? t.pageType;
    final failed = t.status == 'failed';
    final time = DateTime.fromMillisecondsSinceEpoch(
        t.createdAt.millisecondsSinceEpoch);
    String p(int v) => v.toString().padLeft(2, '0');
    final timeText =
        '${time.year}/${p(time.month)}/${p(time.day)} ${p(time.hour)}:${p(time.minute)}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 缩略图：任务参考图快照，无图用占位
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: t.refPaths.isNotEmpty &&
                      File(t.refPaths.first).existsSync()
                  ? Image.file(
                      File(t.refPaths.first),
                      width: 84,
                      height: 112,
                      fit: BoxFit.cover,
                    )
                  : Container(
                      width: 84,
                      height: 112,
                      color: AppColors.bg,
                      child: const Icon(Icons.schedule,
                          color: AppColors.textSub),
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(name,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(width: 8),
                      _taskStatusTag(t),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    t.prompt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '提交时间：$timeText',
                    style: const TextStyle(
                        fontSize: 11, color: AppColors.textSub),
                  ),
                  if (failed && (t.errorText ?? '').isNotEmpty)
                    Text(
                      '失败原因：${t.errorText}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.danger),
                    ),
                  if (failed)
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => app.tasks.retry(t.id),
                          style: TextButton.styleFrom(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 28),
                          ),
                          child: const Text('重试',
                              style: TextStyle(
                                  fontSize: 12, color: AppColors.danger)),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<GenerationRecord> _filtered(AppState app) {
    return app.records.where((r) {
      if (!_matchFeature(r.feature, r.mode)) return false;
      if (_keyword.isNotEmpty && !r.prompt.contains(_keyword)) return false;
      return true;
    }).toList();
  }

  void _showDetail(GenerationRecord r) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: Container(
          constraints: const BoxConstraints(maxHeight: 620),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Row(
                children: [
                  Text('生成详情',
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (r.imagePaths.isNotEmpty &&
                          File(r.imagePaths.first).existsSync())
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.file(File(r.imagePaths.first),
                              width: double.infinity, fit: BoxFit.fitWidth),
                        )
                      else if (!r.success)
                        Container(
                          height: 100,
                          width: double.infinity,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.bg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(r.errorMsg,
                              style: const TextStyle(
                                  fontSize: 12, color: AppColors.danger)),
                        ),
                      const SizedBox(height: 10),
                      _kv('提示词', r.prompt),
                      _kv('尺寸 / 清晰度 / 细节',
                          '${r.ratio} / ${r.tier} / ${r.detail}'),
                      _kv('渠道 / 模型', '${r.channelName} / ${r.modelName}'),
                      _kv('状态', r.success ? '生成成功' : '生成失败'),
                      _kv('提交时间', r.submittedTimeText),
                      _kv('生成时间', r.timeText),
                      _kv('消耗时长', r.durationText),
                      if (!r.success && r.errorMsg.isNotEmpty)
                        _kv('失败原因', r.errorMsg),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlineAction(
                    text: '保存',
                    expanded: false,
                    onPressed: () async {
                      if (r.imagePaths.isEmpty) {
                        showSnack(ctx, '没有可保存的图片', error: true);
                        return;
                      }
                      try {
                        await Gal.putImage(r.imagePaths.first);
                        if (ctx.mounted) showSnack(ctx, '已保存到相册');
                      } catch (e) {
                        if (ctx.mounted) {
                          showSnack(ctx, '保存失败：$e', error: true);
                        }
                      }
                    },
                  ),
                  const SizedBox(width: 10),
                  OutlineAction(
                    text: '关闭',
                    expanded: false,
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 第 13 轮：「再次生成」——携带上次参数跳回对应生成页（不自动生成）。
  /// 落点 tab：文生图/图生图→AI生图(0)，换装写真→换装写真(1)，
  /// 电商套图/A+/服饰穿戴/爆款复刻/带货图文→AI工坊(2) 对应场景。
  void _regen(GenerationRecord r) {
    final feature = r.feature.isEmpty
        ? (r.mode == 0 ? 'txt' : 'img')
        : r.feature;
    final pageType = _pageTypeOfFeature[feature];
    if (pageType == null) return;
    final app = context.read<AppState>();
    final pair = app.pairOf(r.channelName, r.modelName) ?? '';
    ShellNav.go(_tabIndexOf(pageType),
        aiSub: pageType == 'txt2img' ? 0 : (pageType == 'img2img' ? 1 : null),
        makeoverSub: pageType == 'makeover' ? 0 : null,
        scene: _sceneIndexOf(pageType),
        regenPayload: RegeneratePayload(
          pageType: pageType,
          prompt: r.prompt,
          ratio: r.ratio,
          tier: r.tier,
          detail: r.detail,
          pair: pair,
          refPaths: r.refPaths,
          refSlotKeys: r.refSlotKeys,
        ));
    app.markRecordViewed(r.id);
    Navigator.of(context).pop();
  }

  /// feature → 页面类型（第 13 轮「再次生成」落点）。
  static const _pageTypeOfFeature = {
    'txt': 'txt2img',
    'img': 'img2img',
    'ecommerce': 'ecommerce',
    'aplus': 'aplus',
    'outfit': 'outfit',
    'replica': 'replica',
    'promo': 'promo',
    'makeover': 'makeover',
  };

  int _tabIndexOf(String pageType) =>
      (pageType == 'txt2img' || pageType == 'img2img')
          ? 0
          : (pageType == 'makeover' ? 1 : 2);

  int _sceneIndexOf(String pageType) => switch (pageType) {
        'ecommerce' => 0,
        'aplus' => 1,
        'outfit' => 2,
        'replica' => 3,
        'promo' => 4,
        _ => 0,
      };

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 110,
              child: Text(k,
                  style:
                      const TextStyle(fontSize: 13, color: AppColors.textSub)),
            ),
            Expanded(
              child: Text(v, style: const TextStyle(fontSize: 13)),
            ),
          ],
        ),
      );

  /// 「清空全部」二次确认（文案不变）→ 清空记录。
  Future<void> _confirmClearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空全部'),
        content: const Text(
            '确定清空全部本地生成记录？记录与应用内的图片文件（含缓存副本）将一并彻底删除，已保存到手机相册的照片不受影响。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清空',
                  style: TextStyle(color: AppColors.danger))),
        ],
      ),
    );
    if (ok == true && mounted) {
      context.read<AppState>().clearRecords();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    // 记录 + 未完成任务（无 recordId）混排成一个列表（#13）：
    // 任务不再有独立顶部区块，行上就地标排队中/生成中/失败。
    final list = <Object>[
      ..._filtered(app),
      ...app.tasks.allTasks.where((t) => t.recordId == null && _taskVisible(t)),
    ];
    int key(Object e) => e is GenerationRecord
        ? e.createdAt
        : (e as GenTask).createdAt.millisecondsSinceEpoch;
    list.sort((a, b) => key(b).compareTo(key(a)));

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Text('生成记录'),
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
          // 搜索
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: TextField(
              controller: _searchCtrl,
              decoration: const InputDecoration(
                hintText: '按提示词关键词搜索',
                prefixIcon: Icon(Icons.search, size: 20),
                isDense: true,
              ),
            ),
          ),
          // 筛选（#5：与原型 9 个 tab 对齐，横向可滑动）
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _filters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final f = _filters[i];
                final active = f == _filter;
                return Center(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => setState(() => _filter = f),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: active
                            ? AppColors.primaryLight
                            : const Color(0xFFF3F4F6),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: active
                              ? const Color(0xFF2678FF)
                              : Colors.transparent,
                        ),
                      ),
                      child: Text(
                        f,
                        style: TextStyle(
                          fontSize: 13,
                          color:
                              active ? AppColors.primary : AppColors.textSub,
                          fontWeight:
                              active ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          // 统计行：「共 N 条记录」+ 右侧「清空全部」小胶囊
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text('共 ${list.length} 条记录 · 按生成时间倒序',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textSub)),
                ),
                SizedBox(
                  height: 24,
                  child: app.records.isEmpty
                      ? const SizedBox.shrink()
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0xFFF04444),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: TextButton(
                            onPressed: () => _confirmClearAll(),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 2),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                            ),
                            child: const Text('清空全部',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600)),
                          ),
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
        // 列表
        Expanded(
          child: list.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.inbox_outlined,
                          size: 48, color: AppColors.textSub),
                      SizedBox(height: 8),
                      Text('暂无生成记录',
                          style:
                              TextStyle(fontSize: 13, color: AppColors.textSub)),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: list.length,
                  itemBuilder: (ctx, i) {
                    final it = list[i];
                    // 未完成任务内联行（#13）；生成完成换成真实记录行。
                    if (it is GenTask) return _taskCard(app, it);
                    final r = it as GenerationRecord;
                    return Card(
                      // 第 13 轮：点卡片本体展开详情（与原型一致）。
                      child: InkWell(
                        onTap: () {
                          _showDetail(r);
                          context.read<AppState>().markRecordViewed(r.id);
                        },
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 缩略图
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: r.imagePaths.isNotEmpty &&
                                      File(r.imagePaths.first).existsSync()
                                  ? Image.file(
                                      File(r.imagePaths.first),
                                      width: 84,
                                      height: 112,
                                      fit: BoxFit.cover,
                                    )
                                  : Container(
                                      width: 84,
                                      height: 112,
                                      color: AppColors.bg,
                                      child: const Icon(Icons.broken_image,
                                          color: AppColors.textSub),
                                    ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(r.modeText,
                                          style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600)),
                                      const SizedBox(width: 8),
                                      StatusTag(ok: r.success),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    r.prompt,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '尺寸：${r.ratio} · 清晰度：${r.tier} · 细节：${r.detail}',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSub),
                                  ),
                                  Text(
                                    '模型：${r.channelName} / ${r.modelName}',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSub),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    '时间：${r.timeText}',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSub),
                                  ),
                                  if (!r.success && r.errorMsg.isNotEmpty)
                                    Text(
                                      '失败原因：${r.errorMsg}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: AppColors.danger),
                                    ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      // 第 13 轮：「查看详情」→「再次生成」：
                                      // 携带上次参数跳回对应生成页（不自动生成）。
                                      TextButton(
                                        onPressed: () => _regen(r),
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8),
                                          minimumSize: const Size(0, 28),
                                        ),
                                        child: const Text('再次生成',
                                            style: TextStyle(fontSize: 12)),
                                      ),
                                      TextButton(
                                        onPressed: () async {
                                          final ok = await showDialog<bool>(
                                            context: context,
                                            builder: (dctx) => AlertDialog(
                                              title: const Text('删除记录'),
                                              content: const Text(
                                                  '确定删除这条生成记录？本地记录与图片文件将一并删除。'),
                                              actions: [
                                                TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(
                                                          dctx, false),
                                                  child: const Text('取消'),
                                                ),
                                                TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(
                                                          dctx, true),
                                                  child: const Text('删除',
                                                      style: TextStyle(
                                                          color: AppColors
                                                              .danger)),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (ok != true) return;
                                          if (!context.mounted) return;
                                          await context
                                              .read<AppState>()
                                              .deleteRecord(r.id);
                                        },
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8),
                                          minimumSize: const Size(0, 28),
                                        ),
                                        child: const Text('删除',
                                            style: TextStyle(
                                                fontSize: 12,
                                                color: AppColors.danger)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      ),
                    );
                  },
                ),
        ),
        ],
      ),
    );
  }
}
