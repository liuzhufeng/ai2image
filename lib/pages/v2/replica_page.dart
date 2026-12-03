
import 'dart:io';
import 'dart:typed_data';

import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/gen_record.dart';
import '../../providers/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/page_task_card.dart';
import 'v2_image_tools.dart';

/// 爆款复刻页（二期 v2）：上传爆款参考图 + 商品信息，按「参考风格 / 高度复刻」
/// 两档复刻出新图。参考图实测统计仅来自第一张图的像素测量，测不出的一律
/// 明写「未测量」，不编数字。
class ReplicaPage extends StatefulWidget {
  const ReplicaPage({super.key});

  @override
  State<ReplicaPage> createState() => _ReplicaPageState();
}

class _ReplicaPageState extends State<ReplicaPage> {
  // —— 素材 ——
  final List<String> _refPaths = [];
  String? _productPath;
  final _descCtrl = TextEditingController();
  final _extraCtrl = TextEditingController();

  // —— 复刻设置 ——
  String _kind = '电商商品图';
  String _level = '参考风格';

  // —— 生成设置 ——
  /// 本次生成的服务选择（渠道id|模型id），空=跟随全局默认
  String _pair = '';
  String _tier = '2K';
  int _count = 1;

  // —— 参考图实测（仅第一张，测不出为 null） ——
  RefStats? _stats;

  // —— 生成状态 ——
  String _status = _idleStatus;
  bool _statusError = false;
  String _promptText = '（尚未生成）';
  final List<GenerationRecord> _results = [];
  AppState? _tasksHost;

  /// 「清除数据」时刻（毫秒）：早于/等于它的任务与结果不再显示在本页（#5/#12）。
  int _clearedAt = 0;

  static const _idleStatus = '高度复刻会锁定参考图实测画幅；测不到的参数会明写「未测量」，不编数字。';
  static const _unmeasuredLayout =
      '未能读取参考图像素，版式要素未测量。请严格按参考图的可见版式复刻，不要自行重排。';
  static const _forbidLine =
      '照搬参考图里的文字、品牌名、Logo、水印、可识别商标；禁止把参考图当成底图直接叠加或局部擦改。';

  static const _kinds = ['电商商品图', '服饰电商图', '营销海报', '社媒图文', '创意海报', '其他'];
  static const _levels = ['参考风格', '高度复刻'];
  static const _tiers = ['1K', '2K'];
  static const _countOptions = ['1', '2', '3', '4'];

  static const _maxRefs = 20;
  static const _modelCapacity = 5;
  static const _maxSingleBytes = 10 * 1024 * 1024;
  static const _maxTotalBytes = 16 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _descCtrl.addListener(() => setState(() {}));
    // 第 13 轮：「再次生成」回填（生成记录页跳回本页时带入上次参数）。
    ShellNav.tick.addListener(_applyRegen);
  }

  @override
  void dispose() {
    ShellNav.tick.removeListener(_applyRegen);
    _tasksHost?.tasks.removeListener(_syncFromTasks);
    _descCtrl.dispose();
    _extraCtrl.dispose();
    super.dispose();
  }

  /// 「再次生成」回填：清晰度 / 渠道模型 / 参考图（第 13 轮修复）。
  void _applyRegen() {
    final p = ShellNav.regen;
    if (p == null || p.pageType != 'replica') return;
    ShellNav.regen = null;
    final pair = p.pair.isNotEmpty && p.pair.contains('|') ? p.pair : '';
    final hasRefs = p.refPaths.isNotEmpty;
    setState(() {
      _tier = p.tier;
      _pair = pair;
      if (hasRefs) {
        _refPaths
          ..clear()
          ..addAll(p.refPaths);
      }
    });
    showSnack(context,
        hasRefs ? '已带入上次参数与参考图，点「开始生成」再执行' : '已带入上次参数，点「开始生成」再执行');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.read<AppState>();
    if (!identical(_tasksHost, app)) {
      _tasksHost?.tasks.removeListener(_syncFromTasks);
      _tasksHost = app;
      app.tasks.addListener(_syncFromTasks);
      // attach 后立即按任务队列回填一次状态（页面重开时同步历史进度）。
      _syncFromTasks();
    }
  }

  /// 任务队列 → 复刻结果列表与状态回填（页面 dispose 不取消任务）。
  void _syncFromTasks() {
    if (!mounted || _tasksHost == null) return;
    final app = _tasksHost!;
    // 「清除数据」之前的任务不参与本页状态回填（本页维度清空，#12）。
    final all = app.tasks
        .tasksFor('replica') // 最新在上
        .where((t) => t.createdAt.millisecondsSinceEpoch > _clearedAt)
        .toList();
    final recs = <GenerationRecord>[];
    for (final t in all) {
      if (t.status == 'done' && t.recordId != null) {
        final r = app.records.where((x) => x.id == t.recordId).firstOrNull;
        if (r != null) recs.add(r);
      }
    }
    final q = all.where((t) => t.status == 'queued').length;
    final running = all.where((t) => t.status == 'running').length;
    final doneN = all.where((t) => t.status == 'done').length;
    final failed = all.where((t) => t.status == 'failed').toList();
    var status = _status;
    var err = _statusError;
    if (q + running > 0) {
      status = '正在生成…（后台队列：$q 个排队 / $running 个生成中）';
      err = false;
    } else if (all.isNotEmpty) {
      if (doneN == 0 && failed.isNotEmpty) {
        status = '生成失败：${failed.first.errorText ?? ''}';
        err = true;
      } else {
        status = '生成完成：$doneN 张'
            '${failed.isNotEmpty ? '；另有 ${failed.length} 张失败：${failed.first.errorText ?? ''}' : ''}';
        err = failed.isNotEmpty;
      }
    }
    if (_results.length != recs.length ||
        _status != status ||
        _statusError != err) {
      setState(() {
        _results
          ..clear()
          ..addAll(recs);
        _status = status;
        _statusError = err;
      });
    }
  }

  Future<void> _clearAll() async {
    final ok = await confirmDanger(
      context,
      title: '清除数据',
      message: '将清空全部参考图、提示词、画面参数、生成结果与「本页任务」列表，此操作不可恢复。',
      okText: '清除',
    );
    if (!ok || !mounted) return;
    final app = context.read<AppState>();
    final ts = await app.clearPageData('replica');
    if (!mounted) return;
    setState(() {
      _refPaths.clear();
      _productPath = null;
      _descCtrl.clear();
      _extraCtrl.clear();
      _kind = '电商商品图';
      _level = '参考风格';
      _pair = '';
      _tier = '2K';
      _count = 1;
      _stats = null;
      _status = _idleStatus;
      _statusError = false;
      _promptText = '（尚未生成）';
      _results.clear();
      _clearedAt = ts;
    });
    if (mounted) showSnack(context, '已清除');
  }

  // ================= 素材选择 =================

  Future<void> _pickRefs() async {
    final xs = await ImagePicker().pickMultiImage();
    if (!mounted || xs.isEmpty) return;
    final next = List<String>.from(_refPaths);
    int total = await _totalBytes(next);
    var overflow20 = false;
    for (final x in xs) {
      if (next.length >= _maxRefs) {
        overflow20 = true;
        break;
      }
      final len = await File(x.path).length();
      if (len > _maxSingleBytes) {
        if (mounted) showSnack(context, '单张超过 10MB', error: true);
        continue;
      }
      if (total + len > _maxTotalBytes) {
        if (mounted) showSnack(context, '参考图合计超过 16MB', error: true);
        continue;
      }
      next.add(x.path);
      total += len;
    }
    if (!mounted) return;
    if (overflow20) showSnack(context, '参考图最多 20 张，超出部分未添加');
    setState(() => _refPaths
      ..clear()
      ..addAll(next));
    await _remeasure();
  }

  Future<void> _removeRef(int i) async {
    setState(() => _refPaths.removeAt(i));
    await _remeasure();
  }

  Future<void> _pickProduct() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (!mounted || x == null) return;
    final len = await File(x.path).length();
    if (!mounted) return;
    if (len > _maxSingleBytes) {
      showSnack(context, '单张超过 10MB', error: true);
      return;
    }
    final total = await _totalBytes(_refPaths) + len;
    if (!mounted) return;
    if (total > _maxTotalBytes) {
      showSnack(context, '参考图合计超过 16MB', error: true);
      return;
    }
    setState(() => _productPath = x.path);
  }

  Future<int> _totalBytes(List<String> paths) async {
    var total = 0;
    for (final p in paths) {
      try {
        total += await File(p).length();
      } catch (_) {
        // 文件读不到时按 0 计，不阻塞选择流程
      }
    }
    return total;
  }

  /// 仅对第一张爆款参考图实测；测不出保持「未测量」，不编数字。
  Future<void> _remeasure() async {
    RefStats? stats;
    if (_refPaths.isNotEmpty) {
      try {
        final Uint8List bytes = await File(_refPaths.first).readAsBytes();
        stats = V2Image.measure(bytes);
      } catch (_) {
        stats = null;
      }
    }
    if (!mounted) return;
    setState(() => _stats = stats);
  }

  // ================= 实测展示 =================

  String _gravityLabel() {
    final s = _stats;
    if (s == null) return '未测量';
    final h = s.gravityX < 0.45 ? '左' : (s.gravityX > 0.55 ? '右' : '');
    final v = s.gravityY < 0.45 ? '上' : (s.gravityY > 0.55 ? '下' : '');
    if (h.isEmpty && v.isEmpty) return '正中';
    return '中偏$h$v';
  }

  String _hexOf((int, int, int) c) =>
      '#${c.$1.toRadixString(16).padLeft(2, '0')}${c.$2.toRadixString(16).padLeft(2, '0')}${c.$3.toRadixString(16).padLeft(2, '0')}'
          .toUpperCase();

  /// palette 前 3 色：hex + 百分比
  String _paletteLine() {
    final s = _stats;
    if (s == null || s.palette.isEmpty) return '未测量';
    final n = s.palette.length < 3 ? s.palette.length : 3;
    final parts = <String>[];
    for (var i = 0; i < n; i++) {
      final pct = (s.palettePct[i] * 100).toStringAsFixed(1);
      parts.add('${_hexOf(s.palette[i])} $pct%');
    }
    return parts.join('、');
  }

  // ================= 提示词 =================

  String _productLine() {
    final desc = _descCtrl.text.trim();
    final hasImg = _productPath != null;
    if (hasImg && desc.isNotEmpty) return '产品原图（详见参考图）；补充描述：$desc';
    if (hasImg) return '产品原图（详见参考图）';
    if (desc.isNotEmpty) return desc;
    return '未提供';
  }

  String _buildPrompt() {
    final s = _stats;
    final product = _productLine();
    final extra = _extraCtrl.text.trim();
    final extraSeg = extra.isEmpty ? '无' : extra;
    final paletteLine = _paletteLine();

    if (_level == '高度复刻') {
      final f = _unmeasuredLayout;
      final ratioSeg = s == null ? f : '实测画幅 ${s.ratio}，生成尺寸已按此画幅锁定。';
      final gravitySeg =
          s == null ? f : '主体重心${_gravityLabel()}（实测）；只替换商品主体，不重排参考图元素。';
      final quietSeg = (s == null || s.quietBand == null)
          ? f
          : '实测留白带 ${s.quietBand}；保留参考图的留白关系。';
      final colorSeg =
          (s == null || s.palette.isEmpty) ? f : '实测主色 $paletteLine。';
      return [
        '【版式】$f',
        '【画幅】$ratioSeg',
        '【构图骨架】$gravitySeg',
        '【留白带】$quietSeg',
        '【配色关系】$colorSeg',
        '【光影】$f',
        '【画面类型】$_kind。',
        '【替换内容】主体商品：$product。',
        '【必须保留的结构】参考图的构图骨架、留白带与配色关系。',
        '【禁止】$_forbidLine',
        '【附加要求】$extraSeg',
      ].join('\n');
    }

    final tone = (s != null && s.palette.isNotEmpty)
        ? '${_hexOf(s.palette.first)}（占比 ${(s.palettePct.first * 100).toStringAsFixed(1)}%）'
        : '未测量';
    return '以参考图的视觉语言重新设计一张新图，而不是照搬它的版式。'
        '可沿用的调性：$tone；主色倾向 $paletteLine。'
        '需要转译的：光质与光影方向、色彩关系、材质质感、镜头语言与渲染风格。'
        '不要照搬的：参考图的具体版式、元素摆放位置、文字内容与品牌标识。'
        '画面类型：$_kind。主体商品：$product。附加要求：$extraSeg。';
  }

  // ================= 生成 =================

  bool get _submitDisabled =>
      _refPaths.isEmpty && _productPath == null && _descCtrl.text.trim().isEmpty;

  Future<void> _generate() async {
    final app = context.read<AppState>();
    if (_submitDisabled) {
      showSnack(context, '请上传参考图，或填写商品信息', error: true);
      return;
    }

    // 容量硬校验（上传时已拦，这里兜底）
    int total = 0;
    for (final p in [..._refPaths, ?_productPath]) {
      int len = 0;
      try {
        len = await File(p).length();
      } catch (_) {}
      if (len > _maxSingleBytes) {
        if (mounted) showSnack(context, '单张超过 10MB', error: true);
        return;
      }
      total += len;
    }
    if (total > _maxTotalBytes) {
      if (mounted) showSnack(context, '参考图合计超过 16MB', error: true);
      return;
    }

    // 容量裁剪：产品原图占 1 个名额，爆款参考图至少保留 1 张（若有）
    final productCount = _productPath == null ? 0 : 1;
    var keepN = _modelCapacity - productCount;
    if (keepN < 1) keepN = 1;
    if (keepN > _refPaths.length) keepN = _refPaths.length;
    final dropped = _refPaths.length - keepN;
    final refPaths = <String>[
      ?_productPath,
      ..._refPaths.take(keepN),
    ];

    final prompt = _buildPrompt();

    String? channelId;
    String? modelId;
    if (_pair.isNotEmpty && _pair.contains('|')) {
      final parts = _pair.split('|');
      channelId = parts[0];
      modelId = parts[1];
    }

    // 高度复刻锁实测画幅（sizeFor 不认 auto，直接传实测档位如 3:4）；
    // 参考风格/测不到时用 3:4 默认画幅
    final ratio = (_level == '高度复刻' && _stats != null) ? _stats!.ratio : '3:4';

    setState(() {
      _promptText = prompt;
      _statusError = false;
      _status =
          '正在提交…${dropped > 0 ? '（模型容量限制，丢弃 $dropped 张参考图）' : ''}';
    });

    // 提交 N 张后台任务（串行队列统一执行，防并发重复扣费），可离开本页。
    for (var i = 0; i < _count; i++) {
      await app.tasks.submit(
        pageType: 'replica',
        prompt: prompt,
        params: {
          'mode': refPaths.isEmpty ? 0 : 1,
          'feature': 'replica',
          'ratio': ratio,
          'tier': _tier,
          'detail': '自动',
          'channelId': channelId,
          'modelId': modelId,
          'n': 1,
          'workflow': 'replica',
        },
        refPaths: refPaths,
      );
    }

    if (!mounted) return;
    setState(() {
      _status = '已提交后台生成：$_count 张进入任务队列'
          '${dropped > 0 ? '；因容量限制丢弃 $dropped 张参考图' : ''}';
    });
    showSubmittedDialog(context);
    _syncFromTasks();
  }

  Future<void> _download(String path) async {
    try {
      await Gal.putImage(path);
      if (mounted) showSnack(context, '已保存到相册');
    } catch (e) {
      if (mounted) showSnack(context, '保存失败：$e', error: true);
    }
  }

  // ================= 通用组件 =================

  Widget _cardTitle(String text, {String? badge}) => Row(
        children: [
          Container(
            width: 4,
            height: 16,
            decoration: BoxDecoration(
              color: AppColors.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(text,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (badge != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(badge,
                  style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.primary,
                      fontWeight: FontWeight.w500)),
            ),
          ],
        ],
      );

  Widget _tip(String text) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child:
            Text(text, style: const TextStyle(fontSize: 12, color: AppColors.textSub)),
      );

  Widget _addTile(VoidCallback onTap, {String label = '上传'}) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            color: const Color(0xFFFAFAFA),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFD1D5DB)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.add, size: 22, color: AppColors.textSub),
              Text(label,
                  style: const TextStyle(fontSize: 11, color: AppColors.textSub)),
            ],
          ),
        ),
      );

  Widget _thumb(String path, VoidCallback onRemove) => SizedBox(
        width: 76,
        height: 76,
        child: Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                File(path),
                width: 76,
                height: 76,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  width: 76,
                  height: 76,
                  color: AppColors.bg,
                  child: const Icon(Icons.broken_image_outlined,
                      size: 22, color: AppColors.textSub),
                ),
              ),
            ),
            Positioned(
              top: -6,
              right: -6,
              child: GestureDetector(
                onTap: onRemove,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(
                    color: Color(0x99000000),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close, size: 12, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _statCell(String label, Widget value) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFFAFAFA),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: const TextStyle(fontSize: 12, color: AppColors.textSub)),
            const SizedBox(height: 4),
            value,
          ],
        ),
      );

  Widget _statValue(String text) => Text(text,
      style: const TextStyle(fontSize: 13, color: AppColors.text, fontWeight: FontWeight.w500));

  Widget _paletteBar() {
    final s = _stats;
    if (s == null || s.palette.isEmpty) return const SizedBox.shrink();
    final n = s.palette.length < 3 ? s.palette.length : 3;
    final segs = <Widget>[];
    double used = 0;
    for (var i = 0; i < n; i++) {
      final c = s.palette[i];
      used += s.palettePct[i];
      final flex = (s.palettePct[i] * 1000).round();
      segs.add(Expanded(
        flex: flex < 1 ? 1 : flex,
        child:
            Container(height: 8, color: Color.fromARGB(255, c.$1, c.$2, c.$3)),
      ));
    }
    final rest = 1000 - (used * 1000).round();
    if (rest > 0) {
      segs.add(Expanded(
        flex: rest,
        child: Container(height: 8, color: const Color(0xFFEDF0F5)),
      ));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Row(children: segs),
    );
  }

  /// 主色调占比：前 3 色 hex + 百分比 + 色块条；未测量时只显示文字。
  Widget _paletteCell() {
    final s = _stats;
    if (s == null || s.palette.isEmpty) return _statValue('未测量');
    final n = s.palette.length < 3 ? s.palette.length : 3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _paletteBar(),
        const SizedBox(height: 6),
        for (var i = 0; i < n; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: Color.fromARGB(255, s.palette[i].$1, s.palette[i].$2,
                        s.palette[i].$3),
                    borderRadius: BorderRadius.circular(2),
                    border: Border.all(color: AppColors.border),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${_hexOf(s.palette[i])} ${(s.palettePct[i] * 100).toStringAsFixed(1)}%',
                  style: const TextStyle(fontSize: 11, color: AppColors.text),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ================= 页面 =================

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final pairs = app.allPairs;
    final selectedPair =
        _pair.isNotEmpty && pairs.any((p) => '${p.$1.id}|${p.$2.id}' == _pair)
            ? _pair
            : (pairs.isEmpty
                ? ''
                : (pairs.any((p) =>
                            '${p.$1.id}|${p.$2.id}' ==
                            '${app.defaultChannelId}|${app.defaultModelId}')
                        ? '${app.defaultChannelId}|${app.defaultModelId}'
                        : '${pairs.first.$1.id}|${pairs.first.$2.id}'));

    const cellGap = 8.0;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
        // 1. 爆款参考图
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('爆款参考图', badge: '${_refPaths.length}/$_maxRefs'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < _refPaths.length; i++)
                      _thumb(_refPaths[i], () => _removeRef(i)),
                    if (_refPaths.length < _maxRefs) _addTile(_pickRefs),
                  ],
                ),
                _tip('最多 20 张，单张 ≤ 10MB、合计 ≤ 16MB；实际发送张数由模型容量决定，界面会提示丢弃几张'),
              ],
            ),
          ),
        ),

        // 2. 你的商品（二选一）
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('你的商品', badge: '二选一'),
                const FieldLabel(text: '产品原图（可选，1 张）'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_productPath != null)
                      _thumb(_productPath!, () => setState(() => _productPath = null))
                    else
                      _addTile(_pickProduct, label: '选择图片'),
                  ],
                ),
                const FieldLabel(text: '商品文字描述'),
                TextField(
                  controller: _descCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: '例如：陶瓷马克杯，奶油白，哑光釉面，350ml，无把手设计',
                  ),
                ),
                _tip('有产品原图时优先用原图；没有原图请写清商品外观'),
              ],
            ),
          ),
        ),

        // 3. 复刻设置
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('复刻设置'),
                const FieldLabel(text: '复刻类型'),
                ChipsGroup(
                  options: _kinds,
                  value: _kind,
                  onChanged: (v) => setState(() => _kind = v),
                ),
                const FieldLabel(text: '复刻程度'),
                ChipsGroup(
                  options: _levels,
                  value: _level,
                  onChanged: (v) => setState(() => _level = v),
                ),
                _tip(_level == '高度复刻'
                    ? '高度复刻：逐项锁定画幅、构图、留白与配色，只替换商品主体'
                    : '参考风格：沿用色彩、光感与材质，不照搬版式与文字'),
                const FieldLabel(text: '统一复刻要求'),
                TextField(
                  controller: _extraCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: '选填：例如保留原图留白比例、换成暖色调、背景加浅灰桌面...',
                  ),
                ),
              ],
            ),
          ),
        ),

        // 4. 生成设置
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('生成设置'),
                const FieldLabel(text: '渠道 / 模型'),
                DropdownButtonFormField<String>(
                  initialValue: selectedPair.isEmpty ? null : selectedPair,
                  decoration: const InputDecoration(),
                  items: pairs
                      .map((p) => DropdownMenuItem(
                            value: '${p.$1.id}|${p.$2.id}',
                            child: Text(
                              '${p.$1.name} / ${p.$2.id}${'${p.$1.id}|${p.$2.id}' == '${app.defaultChannelId}|${app.defaultModelId}' ? '（默认）' : ''}',
                              style: const TextStyle(fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ))
                      .toList(),
                  onChanged: (v) => setState(() => _pair = v ?? ''),
                ),
                _tip('本次手动更改只对本次生成生效，不影响全局默认'),
                const FieldLabel(text: '分辨率'),
                ChipsGroup(
                  options: _tiers,
                  value: _tier,
                  onChanged: (v) => setState(() => _tier = v),
                ),
                const FieldLabel(text: '生成张数'),
                ChipsGroup(
                  options: _countOptions,
                  value: '$_count',
                  onChanged: (v) => setState(() => _count = int.tryParse(v) ?? 1),
                ),
              ],
            ),
          ),
        ),

        // 5. 参考图实测
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('参考图实测', badge: '不是猜测'),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _statCell('画幅比例',
                          _statValue(_stats?.ratio ?? '未测量')),
                    ),
                    const SizedBox(width: cellGap),
                    Expanded(
                      child:
                          _statCell('主体重心', _statValue(_gravityLabel())),
                    ),
                  ],
                ),
                const SizedBox(height: cellGap),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _statCell('留白带',
                          _statValue(_stats?.quietBand ?? '未测量')),
                    ),
                    const SizedBox(width: cellGap),
                    Expanded(child: _statCell('主色调占比', _paletteCell())),
                  ],
                ),
                const SizedBox(height: cellGap),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child:
                          _statCell('光影方向', _statValue('未测量')),
                    ),
                    const SizedBox(width: cellGap),
                    Expanded(
                      child:
                          _statCell('材质质感', _statValue('未测量')),
                    ),
                  ],
                ),
                const SizedBox(height: cellGap),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child:
                          _statCell('镜头语言', _statValue('未测量')),
                    ),
                    const SizedBox(width: cellGap),
                    Expanded(
                      child: _statCell('背景', _statValue('未测量')),
                    ),
                  ],
                ),
                _tip('模型参考图容量：$_modelCapacity 张；当前 ${_refPaths.length} 张爆款图 + ${_productPath == null ? 0 : 1} 张产品图'),
              ],
            ),
          ),
        ),

        // 6. 实际发给模型的提示词
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('实际发给模型的提示词'),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    _promptText,
                    style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF4B5563),
                        height: 1.6),
                  ),
                ),
                _tip('「高度复刻」档会改为带【画幅】【构图骨架】【留白带】【配色关系】【光影】【替换内容】【必须保留的结构】【禁止】分段的提示词'),
              ],
            ),
          ),
        ),

        // 7. 生成按钮 + 状态
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text(
            _status,
            style: TextStyle(
                fontSize: 12,
                color: _statusError ? AppColors.danger : AppColors.textSub),
          ),
        ),

        // 本页任务（后台队列）
        PageTaskCard(pageType: 'replica', clearedAt: _clearedAt),

        // 8. 复刻结果
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('复刻结果', badge: '可下载'),
                const SizedBox(height: 10),
                if (_results.isEmpty)
                  Container(
                    height: 120,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.bg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text('暂无生成结果',
                        style:
                            TextStyle(fontSize: 13, color: AppColors.textSub)),
                  )
                else ...[
                  // 结果图铺满内容区宽度纵向排布，高度按原比例自适应（#6）。
                  for (var i = 0; i < _results.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: _results[i].imagePaths.isEmpty
                                ? Container(
                                    width: double.infinity,
                                    height: 160,
                                    color: AppColors.bg,
                                    child: const Icon(
                                        Icons.broken_image_outlined,
                                        color: AppColors.textSub),
                                  )
                                : Image.file(
                                    File(_results[i].imagePaths.first),
                                    width: double.infinity,
                                    fit: BoxFit.fitWidth,
                                  ),
                          ),
                          const SizedBox(height: 6),
                          OutlineAction(
                            text: '下载 dsh-replica-${i + 1}.png',
                            expanded: false,
                            onPressed: _results[i].imagePaths.isEmpty
                                ? null
                                : () =>
                                    _download(_results[i].imagePaths.first),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      OutlineAction(
                        text: '加入素材库',
                        expanded: false,
                        onPressed: () => showSnack(context, '原型未接入'),
                      ),
                      const SizedBox(width: 8),
                      OutlineAction(
                        text: '添加到对话',
                        expanded: false,
                        onPressed: () => showSnack(context, '原型未接入'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        ],
      ),
    ),
    BottomActionDock(
      onClear: _clearAll,
      onGenerate: () {
        if (!_submitDisabled) _generate();
      },
    ),
  ],
);
  }
}
