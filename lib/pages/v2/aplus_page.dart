import 'dart:io';
import 'dart:typed_data';

import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../models/gen_task.dart';
import '../../providers/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/page_task_card.dart';
import 'v2_image_tools.dart';

/// A+ 详情模块定义：key 名称 比例 内置版式导引（guide 只进提示词，指导版式留白）
class _ModuleDef {
  final String key;
  final String name;
  final String ratio;
  final String guide;
  const _ModuleDef(this.key, this.name, this.ratio, this.guide);
}

const _moduleDefs = <_ModuleDef>[
  _ModuleDef('brand', '品牌海报', '16:9', '顶部留白带放品牌信息，主视觉居中'),
  _ModuleDef('selling-point', '核心卖点', '4:3', '主体商品居中偏左，右侧留出卖点文案排版区'),
  _ModuleDef('scene', '场景共鸣', '4:3', '商品置于真实使用场景中，营造生活氛围与代入感'),
  _ModuleDef('detail', '细节特写', '1:1', '商品局部特写，突出材质、做工与纹理细节'),
  _ModuleDef('comparison', '参数对比', '4:3', '左右分栏对比构图，两侧留出参数文案排版区'),
  _ModuleDef('steps', '使用步骤', '4:3', '横向三段式分步构图，等距留出步骤说明区'),
  _ModuleDef('model', '模特上身', '3:4', '模特展示商品上身效果，背景简洁不抢主体'),
  _ModuleDef('trust', '信任背书', '4:3', '主体居中，四周留出资质、检测与口碑文案区'),
  _ModuleDef('bundle', '套装清单', '4:3', '套装内各件平铺展开构图，留出清单标注区'),
  _ModuleDef('spec', '规格表', '4:3', '商品居一侧，另一侧留出规格表格排版区'),
  _ModuleDef('faq', '常见问题', '4:3', '上下分区构图，留出问答排版区'),
  _ModuleDef('closing', '结尾海报', '16:9', '大面积品牌色背景，居中留出标语与行动引导区'),
];

/// 默认勾选：品牌海报 / 核心卖点 / 场景共鸣 / 细节特写 / 参数对比
const _defaultSelected = {'brand', 'selling-point', 'scene', 'detail', 'comparison'};

enum _BlockStatus { idle, generating, done, failed }

/// 单个模块的运行时状态（勾选、3 个输入、块状态、结果图）
class _ModuleState {
  final _ModuleDef def;
  bool selected;
  final captionCtrl = TextEditingController();
  final titleCtrl = TextEditingController();
  final bodyCtrl = TextEditingController();
  _BlockStatus status = _BlockStatus.idle;
  String errorMsg = '';
  String? imagePath;

  _ModuleState(this.def, this.selected);

  String get statusText {
    switch (status) {
      case _BlockStatus.idle:
        return '待生成';
      case _BlockStatus.generating:
        return '生成中…';
      case _BlockStatus.done:
        return '完成';
      case _BlockStatus.failed:
        return '失败：$errorMsg';
    }
  }

  void dispose() {
    captionCtrl.dispose();
    titleCtrl.dispose();
    bodyCtrl.dispose();
  }
}

/// A+ 详情页：勾选 12 个详情模块 → 逐块生成图 → 拼长图导出 PNG。
/// 每块独立生成，单块失败不影响其它块；并发 3 块。
class AplusPage extends StatefulWidget {
  const AplusPage({super.key});

  @override
  State<AplusPage> createState() => _AplusPageState();
}

class _AplusPageState extends State<AplusPage> {
  static const _maxSingle = 10 * 1024 * 1024; // 商品图 10MB
  static const _widths = ['750', '970', '1200'];
  static const _gaps = ['0', '16', '32'];

  final _picker = ImagePicker();
  late final List<_ModuleState> _mods = _moduleDefs
      .map((d) => _ModuleState(d, _defaultSelected.contains(d.key)))
      .toList();

  /// 本次生成的服务选择（渠道id|模型id），空=跟随全局默认
  String _pair = '';
  String? _refPath; // 商品参考图（可选 1 张，所有模块共用）
  AppState? _tasksHost;
  String _width = '970';
  String _gap = '16';

  bool _batchRunning = false;
  String _batchStatus = '';

  bool _stitching = false;
  StitchResult? _stitched;
  String _stitchError = '';

  @override
  void initState() {
    super.initState();
    // 第 13 轮：「再次生成」回填（生成记录页跳回本页时带入上次参数）。
    ShellNav.tick.addListener(_applyRegen);
  }

  @override
  void dispose() {
    ShellNav.tick.removeListener(_applyRegen);
    _tasksHost?.tasks.removeListener(_syncFromTasks);
    for (final m in _mods) {
      m.dispose();
    }
    super.dispose();
  }

  /// 「再次生成」回填：渠道模型 / 商品图（第 13 轮修复；模块勾选需重新选择）。
  void _applyRegen() {
    final p = ShellNav.regen;
    if (p == null || p.pageType != 'aplus') return;
    ShellNav.regen = null;
    final pair = p.pair.isNotEmpty && p.pair.contains('|') ? p.pair : '';
    final hasRefs = p.refPaths.isNotEmpty;
    setState(() {
      _pair = pair;
      _refPath = hasRefs ? p.refPaths.first : null;
    });
    showSnack(context,
        hasRefs ? '已带入上次参数与商品图，点「开始生成」再执行' : '已带入上次参数，点「开始生成」再执行');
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

  /// 「清除数据」时刻（毫秒）：早于/等于它的任务与结果不再显示在本页（#5/#12）。
  int _clearedAt = 0;

  /// 任务队列 → 各模块块状态回填（queued/running=生成中、done=完成+结果图、
  /// failed=失败+错误文案）。页面 dispose 不取消任务，回来时重新同步。
  void _syncFromTasks() {
    if (!mounted || _tasksHost == null) return;
    final app = _tasksHost!;
    var changed = false;
    for (final m in _mods) {
      GenTask? task;
      for (final t in app.tasks.tasksFor('aplus')) {
        // 「清除数据」之前的任务不参与本页状态回填（本页维度清空，#12）。
        if (t.createdAt.millisecondsSinceEpoch <= _clearedAt) continue;
        if (t.params['moduleKey'] == m.def.key) {
          task = t;
          break;
        }
      }
      if (task == null) continue;
      final st = switch (task.status) {
        'done' => _BlockStatus.done,
        'failed' => _BlockStatus.failed,
        _ => _BlockStatus.generating,
      };
      String? img;
      if (task.status == 'done' && task.recordId != null) {
        // 先取到局部 final：闭包内 task 因循环赋值不再保持非空提升。
        final rid = task.recordId;
        final rec = app.records.where((r) => r.id == rid).firstOrNull;
        img = (rec != null && rec.imagePaths.isNotEmpty)
            ? rec.imagePaths.first
            : null;
      }
      final err = task.status == 'failed' ? (task.errorText ?? '') : '';
      if (m.status != st ||
          m.errorMsg != err ||
          (task.status == 'done' && m.imagePath != img)) {
        m.status = st;
        m.errorMsg = err;
        if (task.status == 'done') m.imagePath = img;
        changed = true;
      }
    }
    if (changed) {
      _invalidateStitch();
      setState(() {});
    }
  }

  void _invalidateStitch() {
    _stitched = null;
    _stitchError = '';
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
    final ts = await app.clearPageData('aplus');
    if (!mounted) return;
    setState(() {
      _refPath = null;
      for (final m in _mods) {
        m.selected = _defaultSelected.contains(m.def.key);
        m.captionCtrl.clear();
        m.titleCtrl.clear();
        m.bodyCtrl.clear();
        m.status = _BlockStatus.idle;
        m.errorMsg = '';
        m.imagePath = null;
      }
      _width = '970';
      _gap = '16';
      _pair = '';
      _batchStatus = '';
      _invalidateStitch();
      _clearedAt = ts;
    });
    if (mounted) showSnack(context, '已清除');
  }

  Color _statusColor(_BlockStatus s) {
    switch (s) {
      case _BlockStatus.done:
        return AppColors.ok;
      case _BlockStatus.failed:
        return AppColors.danger;
      case _BlockStatus.generating:
        return AppColors.primary;
      case _BlockStatus.idle:
        return AppColors.textSub;
    }
  }

  // ================= 基础设置 =================

  Future<void> _pickRef() async {
    final f = await _picker.pickImage(source: ImageSource.gallery);
    if (f == null) return;
    final size = await f.length();
    if (size > _maxSingle) {
      if (mounted) showSnack(context, '商品图超过 10MB', error: true);
      return;
    }
    if (!mounted) return;
    setState(() => _refPath = f.path);
  }

  // ================= 逐块生成 =================

  /// 提示词 = 「模块名。内置guide。补充说明」；图上标题/正文绝不进提示词。
  String _promptOf(_ModuleState m) {
    final caption = m.captionCtrl.text.trim();
    final parts = <String>[m.def.name, m.def.guide];
    if (caption.isNotEmpty) parts.add(caption);
    return parts.join('。');
  }

  /// 提交单块后台任务。每块独立任务，失败只影响本块，可单独重试；
  /// 串行队列由 GenTaskService 统一调度（防并发重复扣费）。
  /// 块状态/结果图由 [_syncFromTasks] 按任务队列回填。
  Future<void> _submitOne(_ModuleState m, {bool notify = true}) async {
    final app = context.read<AppState>();

    String? channelId;
    String? modelId;
    if (_pair.isNotEmpty && _pair.contains('|')) {
      final parts = _pair.split('|');
      channelId = parts[0];
      modelId = parts[1];
    }

    await app.tasks.submit(
      pageType: 'aplus',
      prompt: _promptOf(m),
      params: {
        'mode': _refPath == null ? 0 : 1,
        'feature': 'aplus',
        'ratio': m.def.ratio,
        'tier': '1K',
        'detail': '自动',
        'n': 1,
        'refName': 'a-plus-module-${m.def.key}',
        'moduleKey': m.def.key,
        'channelId': channelId,
        'modelId': modelId,
      },
      refPaths: _refPath == null ? <String>[] : [_refPath!],
    );
    if (!mounted) return;
    setState(() {
      m.status = _BlockStatus.generating;
      m.errorMsg = '';
      _invalidateStitch();
    });
    if (notify) showSubmittedDialog(context);
  }

  /// 提交所选模块的后台任务（生成由 GenTaskService 串行队列统一执行，
  /// 原「并发 3 块」由队列接管，防并发重复扣费）。
  Future<void> _generateSelected() async {
    if (_batchRunning) return;
    final targets = _mods.where((m) => m.selected).toList();
    if (targets.isEmpty) {
      showSnack(context, '请至少选择一个模块', error: true);
      return;
    }
    if (context.read<AppState>().allPairs.isEmpty) {
      showSnack(context, '请先在「模型配置」中配置渠道与模型', error: true);
      return;
    }

    setState(() {
      _batchRunning = true;
      _batchStatus = '正在提交 ${targets.length} 块…';
    });

    var submitted = 0;
    for (final m in targets) {
      await _submitOne(m, notify: false);
      submitted++;
    }
    if (!mounted) return;
    setState(() {
      _batchRunning = false;
      _batchStatus = '已提交后台生成：$submitted 块进入任务队列，可离开本页，任务会继续执行';
    });
    showSubmittedDialog(context);
  }

  // ================= 长图拼接与导出 =================

  /// 给有图上标题/正文的块在图下方追加白色文案带。
  /// 诚实降级：文案带只留白不写字——image 包的位图字体无中文字形，
  /// 中文会渲染成方框，所以不画字，文字请后续用相册编辑添加。
  Uint8List _withCaptionBand(Uint8List bytes, _ModuleState m) {
    final src = V2Image.decode(bytes);
    final chars =
        m.titleCtrl.text.trim().length + m.bodyCtrl.text.trim().length;
    final lines = (chars / 16).ceil().clamp(1, 6).toInt();
    final lineH = (src.width * 0.06).round();
    final pad = (src.width * 0.03).round();
    final bandH = pad * 2 + lineH * lines;
    final out = img.Image(width: src.width, height: src.height + bandH);
    img.fill(out, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(out, src, dstX: 0, dstY: 0);
    // 文案带顶端一条浅灰分隔线，方便辨认留白区域（不代表文字已画出）
    img.fillRect(out,
        x1: 0,
        y1: src.height,
        x2: src.width,
        y2: src.height + 2,
        color: img.ColorRgb8(0xE5, 0xE7, 0xEB));
    return Uint8List.fromList(img.encodePng(out));
  }

  /// 拼长图导出：所有成功块按模块顺序交给 V2Image.stitch。
  Future<void> _stitchNow() async {
    if (_stitching) return;
    final blocks = <Uint8List>[];
    for (final m in _mods) {
      final p = m.imagePath;
      if (p == null || m.status != _BlockStatus.done) continue;
      var bytes = Uint8List.fromList(File(p).readAsBytesSync());
      if (m.titleCtrl.text.trim().isNotEmpty ||
          m.bodyCtrl.text.trim().isNotEmpty) {
        bytes = _withCaptionBand(bytes, m);
      }
      blocks.add(bytes);
    }
    if (blocks.isEmpty) {
      showSnack(context, '请先生成模块', error: true);
      return;
    }

    setState(() {
      _stitching = true;
      _stitchError = '';
    });
    try {
      final res = V2Image.stitch(
        blocks,
        width: int.parse(_width),
        gap: int.parse(_gap),
      );
      if (!mounted) return;
      setState(() {
        _stitched = res;
        _stitching = false;
      });
      showSnack(context, '长图已拼好：${res.width}×${res.height}，可导出 PNG');
    } on V2TooTallException catch (e) {
      if (!mounted) return;
      setState(() {
        _stitching = false;
        _stitchError = e.toString();
      });
      showSnack(context, e.toString(), error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stitching = false;
        _stitchError = '拼接失败：$e';
      });
      showSnack(context, '拼接失败：$e', error: true);
    }
  }

  /// 导出 PNG：先写临时文件再存相册（gal）。
  Future<void> _exportPng() async {
    final s = _stitched;
    if (s == null) {
      showSnack(context, '请先生成并拼好长图', error: true);
      return;
    }
    try {
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}${Platform.pathSeparator}a-plus-${DateTime.now().millisecondsSinceEpoch}.png';
      await File(path).writeAsBytes(s.bytes);
      await Gal.putImage(path);
      if (mounted) showSnack(context, '已保存到相册');
    } catch (e) {
      if (mounted) showSnack(context, '导出失败：$e', error: true);
    }
  }

  // ================= 小组件 =================

  Widget _badge(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.primaryLight,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text,
            style: const TextStyle(
                fontSize: 11,
                color: AppColors.primary,
                fontWeight: FontWeight.w500)),
      );

  Widget _cardTitle(int n, String title, String badge) => Row(
        children: [
          SectionBadge(n: n),
          const SizedBox(width: 8),
          Text(title,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const Spacer(),
          _badge(badge),
        ],
      );

  Widget _moduleTile(_ModuleState m) => CollapseCard(
        leading: Checkbox(
          value: m.selected,
          onChanged: (v) => setState(() => m.selected = v ?? false),
        ),
        title: '${m.def.name}（${m.def.ratio}）',
        summary: m.statusText,
        children: [
          if (m.imagePath != null && File(m.imagePath!).existsSync()) ...[
            // 结果图铺满内容区宽度，高度按图片原比例自适应（#6）。
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.file(File(m.imagePath!),
                  width: double.infinity, fit: BoxFit.fitWidth),
            ),
            const SizedBox(height: 8),
          ],
          const FieldLabel(text: '补充一句说明（可空）'),
          TextField(
            controller: m.captionCtrl,
            decoration:
                const InputDecoration(hintText: '补充一句说明，会追加进提示词'),
          ),
          const FieldLabel(text: '图上标题（可空）'),
          TextField(
            controller: m.titleCtrl,
            decoration:
                const InputDecoration(hintText: '仅出现在导出长图，不进提示词'),
          ),
          const FieldLabel(text: '图上正文，可多行（可空）'),
          TextField(
            controller: m.bodyCtrl,
            maxLines: 3,
            decoration:
                const InputDecoration(hintText: '仅出现在导出长图，不进提示词'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              OutlineAction(
                text: m.status == _BlockStatus.done ? '重新生成' : '生成',
                expanded: false,
                onPressed: () => _submitOne(m),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(m.statusText,
                    style:
                        TextStyle(fontSize: 12, color: _statusColor(m.status))),
              ),
            ],
          ),
        ],
      );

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

    final selectedCount = _mods.where((m) => m.selected).length;
    final successCount =
        _mods.where((m) => m.status == _BlockStatus.done && m.imagePath != null).length;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
        // 说明卡
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(
                  child: Text(
                    '勾选模块 → 逐块生成图 → 在浏览器里拼成长图导出 PNG。每块独立生成，单块失败不影响其它块。',
                    style: TextStyle(
                        fontSize: 13, color: AppColors.text, height: 1.5),
                  ),
                ),
                const SizedBox(width: 8),
                _badge('同时最多 3 块'),
              ],
            ),
          ),
        ),

        // 基础设置
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle(1, '基础设置', '全部模块共用'),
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
                const SizedBox(height: 6),
                const Text('本次手动更改只对本次生成生效，不影响全局默认',
                    style: TextStyle(fontSize: 12, color: AppColors.textSub)),
                const FieldLabel(text: '商品参考图（可选，一张，所有模块共用）'),
                Row(
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: AppColors.bg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppColors.border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _refPath == null
                          ? const Center(
                              child: Text('未选',
                                  style: TextStyle(
                                      fontSize: 12, color: AppColors.textSub)))
                          : Image.file(File(_refPath!), fit: BoxFit.cover),
                    ),
                    const SizedBox(width: 12),
                    OutlineAction(
                        text: '上传', expanded: false, onPressed: _pickRef),
                    const SizedBox(width: 8),
                    OutlineAction(
                      text: '移除',
                      expanded: false,
                      danger: true,
                      onPressed: _refPath == null
                          ? null
                          : () => setState(() => _refPath = null),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text('单张 ≤ 10MB；有商品图时按图生图发送，无则按文生图发送',
                    style: TextStyle(fontSize: 12, color: AppColors.textSub)),
                const FieldLabel(text: '宽度'),
                DropdownButtonFormField<String>(
                  initialValue: _width,
                  decoration: const InputDecoration(),
                  items: _widths
                      .map((e) => DropdownMenuItem(
                          value: e,
                          child: Text('$e px',
                              style: const TextStyle(fontSize: 13))))
                      .toList(),
                  onChanged: (v) => setState(() {
                    _width = v ?? '970';
                    _invalidateStitch();
                  }),
                ),
                const FieldLabel(text: '间距'),
                DropdownButtonFormField<String>(
                  initialValue: _gap,
                  decoration: const InputDecoration(),
                  items: _gaps
                      .map((e) => DropdownMenuItem(
                          value: e,
                          child: Text('$e px',
                              style: const TextStyle(fontSize: 13))))
                      .toList(),
                  onChanged: (v) => setState(() {
                    _gap = v ?? '16';
                    _invalidateStitch();
                  }),
                ),
              ],
            ),
          ),
        ),

        // 详情模块
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle(2, '详情模块', '已选 $selectedCount / 12'),
                const SizedBox(height: 10),
                Row(
                  children: [
                    OutlineAction(
                      text: '全选',
                      expanded: false,
                      onPressed: () => setState(() {
                        for (final m in _mods) {
                          m.selected = true;
                        }
                      }),
                    ),
                    const SizedBox(width: 8),
                    OutlineAction(
                      text: '全不选',
                      expanded: false,
                      onPressed: () => setState(() {
                        for (final m in _mods) {
                          m.selected = false;
                        }
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ..._mods.map(_moduleTile),
              ],
            ),
          ),
        ),

        // 生成所选模块
        if (_batchStatus.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text(_batchStatus,
                style:
                    const TextStyle(fontSize: 12, color: AppColors.textSub)),
          ),

        // 本页任务（后台队列）
        PageTaskCard(pageType: 'aplus', clearedAt: _clearedAt),

        // 长图预览与导出
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle(3, '长图预览与导出', 'PNG'),
                const SizedBox(height: 10),
                Row(
                  children: [
                    OutlineAction(
                      text: '拼长图导出',
                      expanded: false,
                      onPressed: successCount > 0 && !_stitching && !_batchRunning
                          ? _stitchNow
                          : null,
                    ),
                    const SizedBox(width: 12),
                    if (_stitching)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  '标题正文仅在导出长图上出现；本版以白色文案带留白呈现，文字请后续用相册编辑添加',
                  style: TextStyle(
                      fontSize: 12, color: AppColors.textSub, height: 1.5),
                ),
                const SizedBox(height: 10),
                if (_stitchError.isNotEmpty) ...[
                  Text(_stitchError,
                      style:
                          const TextStyle(fontSize: 12, color: AppColors.danger)),
                  const SizedBox(height: 10),
                ],
                if (_stitched != null) ...[
                  Text(
                    '长图已拼好：${_stitched!.width}×${_stitched!.height}，可导出 PNG',
                    style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.ok,
                        fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(_stitched!.bytes,
                        width: double.infinity, fit: BoxFit.fitWidth),
                  ),
                  const SizedBox(height: 10),
                  OutlineAction(
                      text: '导出 PNG', expanded: false, onPressed: _exportPng),
                ] else
                  Container(
                    height: 180,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.bg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text('生成模块后预览长图',
                        style: TextStyle(
                            fontSize: 13, color: AppColors.textSub)),
                  ),
              ],
            ),
          ),
        ),

        // 边界提示区
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('边界说明',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                const Text(
                  '· 图上标题与正文只在导出长图上出现，不进入提示词。',
                  style: TextStyle(
                      fontSize: 12, color: AppColors.textSub, height: 1.6),
                ),
                const Text(
                  '· 总高超过 16000px 时拒绝导出，不会静默截断；缩略图不叠字，只有导出的长图叠字。仅输出长图，不宣称符合亚马逊官方规范。',
                  style: TextStyle(
                      fontSize: 12, color: AppColors.textSub, height: 1.6),
                ),
                const Text(
                  '· 每块独立生成，单块失败不影响其它块，可单独重试。',
                  style: TextStyle(
                      fontSize: 12, color: AppColors.textSub, height: 1.6),
                ),
                const Text(
                  '· 导出的长图为本机拼接 PNG，保存到相册后可自行编辑补上标题与正文文字。',
                  style: TextStyle(
                      fontSize: 12, color: AppColors.textSub, height: 1.6),
                ),
              ],
            ),
          ),
        ),
        ],
      ),
    ),
    BottomActionDock(
      onClear: _clearAll,
      onGenerate: _generateSelected,
    ),
  ],
);
}
}
