import 'dart:io';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../models/gen_record.dart';
import '../../providers/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/page_task_card.dart';
import 'v2_image_tools.dart';

/// 服饰穿戴页（二期）：商品试穿 / 角色搭配。
/// 两段式流程：「准备参考图预览」冻结参考图与提示词 →「确认生成（使用以上预览）」提交，
/// 任何编辑 / 换渠道 / 换模型都会使预览失效并禁用确认按钮。
/// 多图默认合并为编号参考拼图（V2Image.composeSheet），兼容只收 1 张图的模型；
/// 拼图上只画数字角标，角色名只进提示词。
class OutfitPage extends StatefulWidget {
  const OutfitPage({super.key});

  @override
  State<OutfitPage> createState() => _OutfitPageState();
}

class _OutfitPageState extends State<OutfitPage> {
  static const _maxSingle = 10 * 1024 * 1024; // 单张 ≤ 10MB

  static const _scenes = [
    '纯色棚拍',
    '都市街头',
    '街角咖啡',
    '自然草坪',
    '度假海滩',
    '温馨居家',
    '艺术展馆',
    'AI 推荐',
    '自定义',
  ];
  static const _ratios = ['2:3', '3:4', '9:16'];
  static const _tiers = ['1K', '2K'];

  final _picker = ImagePicker();
  final _sceneCustomCtrl = TextEditingController();
  final _extraCtrl = TextEditingController();

  // ---- 搭配模式 ----
  String _mode = '商品试穿'; // 商品试穿 | 角色搭配

  // ---- 素材 ----
  String? _personPath;
  final List<String> _clothes = [];
  String? _posePath;

  // ---- 画面设置 ----
  bool _useDepth = true;
  String _scene = '纯色棚拍';
  String _pair = ''; // 渠道id|模型id，空=跟随全局默认
  String _ratio = '3:4';
  String _tier = '1K';
  bool _mergeSheet = true;

  // ---- 两段式预览 ----
  _PreviewSnapshot? _snapshot;
  bool _stale = false; // 参数或素材已变更，需重新准备
  bool _preparing = false;

  // ---- 生成任务 ----
  bool _generating = false;
  bool _attempted = false;
  String _failMsg = '';
  String _resultMode = '';
  GenerationRecord? _record;
  AppState? _tasksHost;

  /// 「清除数据」时刻（毫秒）：早于/等于它的任务与结果不再显示在本页（#5/#12）。
  int _clearedAt = 0;

  @override
  void initState() {
    super.initState();
    _sceneCustomCtrl.addListener(_onTextChanged);
    _extraCtrl.addListener(_onTextChanged);
    // 第 13 轮：「再次生成」回填（生成记录页跳回本页时带入上次参数）。
    ShellNav.tick.addListener(_applyRegen);
  }

  @override
  void dispose() {
    ShellNav.tick.removeListener(_applyRegen);
    _tasksHost?.tasks.removeListener(_syncFromTasks);
    _sceneCustomCtrl.dispose();
    _extraCtrl.dispose();
    super.dispose();
  }

  /// 「再次生成」回填：尺寸 / 清晰度 / 渠道模型 / 素材图（第 13 轮修复）。
  void _applyRegen() {
    final p = ShellNav.regen;
    if (p == null || p.pageType != 'outfit') return;
    ShellNav.regen = null;
    final pair = p.pair.isNotEmpty && p.pair.contains('|') ? p.pair : '';
    final hasRefs = p.refPaths.isNotEmpty;
    setState(() {
      _ratio = p.ratio;
      _tier = p.tier;
      _pair = pair;
      if (hasRefs) {
        _clothes
          ..clear()
          ..addAll(p.refPaths);
        // 素材已变更：预览快照作废，需重新拼装。
        _stale = true;
      }
    });
    showSnack(context,
        hasRefs ? '已带入上次参数与素材图，点「开始生成」再执行' : '已带入上次参数，点「开始生成」再执行');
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

  /// 任务队列 → 「生成任务」卡状态回填（页面 dispose 不取消任务，回来时重新同步）。
  void _syncFromTasks() {
    if (!mounted || _tasksHost == null) return;
    final app = _tasksHost!;
    // 「清除数据」之前的任务不参与本页状态回填（本页维度清空，#12）。
    final list = app.tasks
        .tasksFor('outfit')
        .where((t) => t.createdAt.millisecondsSinceEpoch > _clearedAt)
        .toList();
    if (list.isEmpty) return;
    final t = list.first; // 最新在上
    final running = t.status == 'queued' || t.status == 'running';
    GenerationRecord? rec;
    if (t.status == 'done' && t.recordId != null) {
      rec = app.records.where((r) => r.id == t.recordId).firstOrNull;
    }
    final fail = t.status == 'failed' ? (t.errorText ?? '') : '';
    final mode = (t.params['resultMode'] ?? '') as String;
    if (!_attempted ||
        _generating != running ||
        _record != rec ||
        _failMsg != fail ||
        (mode.isNotEmpty && _resultMode != mode)) {
      setState(() {
        _attempted = true;
        _generating = running;
        _record = rec;
        _failMsg = fail;
        if (mode.isNotEmpty) _resultMode = mode;
      });
    }
  }

  void _onTextChanged() => setState(() => _touch());

  /// 任何编辑 / 换渠道 / 换模型 → 预览失效（提示条变更 + 确认按钮禁用）
  void _touch() {
    if (_snapshot != null) _stale = true;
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
    final ts = await app.clearPageData('outfit');
    if (!mounted) return;
    setState(() {
      _mode = '商品试穿';
      _personPath = null;
      _clothes.clear();
      _posePath = null;
      _useDepth = true;
      _scene = '纯色棚拍';
      _sceneCustomCtrl.clear();
      _extraCtrl.clear();
      _pair = '';
      _ratio = '3:4';
      _tier = '1K';
      _mergeSheet = true;
      _snapshot = null;
      _stale = false;
      _attempted = false;
      _failMsg = '';
      _resultMode = '';
      _record = null;
      _clearedAt = ts;
    });
    if (mounted) showSnack(context, '已清除');
  }

  // ================= 素材列表（人物 → 服装1..N → 姿势） =================
  List<_RefItem> _items() {
    final items = <_RefItem>[];
    final person = _personPath;
    if (person != null) {
      items.add(_RefItem(person, '人物面容与身份', '人物参考'));
    }
    for (var i = 0; i < _clothes.length; i++) {
      items.add(
          _RefItem(_clothes[i], '服装${i + 1}的款式、颜色和材质', '服装${i + 1}'));
    }
    final pose = _posePath;
    if (pose != null) {
      items.add(_RefItem(pose, '仅用于身体动作和镜头角度', '姿势参考'));
    }
    return items;
  }

  // ================= 提示词（展示与提交一致） =================
  String _buildPrompt(List<_RefItem> items, {required bool merged}) {
    final lines = <String>[];
    if (_mode == '商品试穿') {
      lines.add('生成一张完整的商品试穿照片。严格保留参考服装的版型、颜色、图案、商标和材质，'
          '不臆造不存在的文字、标志或细节；人物外观参考人物图。');
    } else {
      lines.add('生成一张完整的角色搭配图片。将参考服装设计穿到人物身上，'
          '保持明确的人物外观及服装设计细节，不生成拼图或设定板。');
    }
    if (merged) {
      lines.add('唯一输入图片是带编号的参考拼图；每格只用于标注的角色，'
          '不要把编号文字或拼图边框画进最终成片。');
    } else {
      lines.add('以下编号依次对应输入的独立参考图；只借用各图所标注的用途。');
    }
    for (var i = 0; i < items.length; i++) {
      lines.add('图${i + 1}：${items[i].role}；${items[i].title}。');
    }
    if (_posePath != null && _useDepth) {
      lines.add('姿势图使用深度视图，仅作视觉参考，不保证精确的深度或骨骼控制。');
    }
    final scene = _scene == '自定义'
        ? (_sceneCustomCtrl.text.trim().isEmpty
            ? '自定义场景'
            : _sceneCustomCtrl.text.trim())
        : _scene;
    final extra = _extraCtrl.text.trim();
    lines.add('场景：$scene。补充要求：${extra.isEmpty ? '无' : extra}。');
    return lines.join('\n');
  }

  // ================= 渠道/模型（同 txt2img 的回退逻辑） =================
  String _resolvePair(AppState app) {
    final pairs = app.allPairs;
    if (_pair.isNotEmpty &&
        pairs.any((p) => '${p.$1.id}|${p.$2.id}' == _pair)) {
      return _pair;
    }
    if (pairs.isEmpty) return '';
    final def = '${app.defaultChannelId}|${app.defaultModelId}';
    return pairs.any((p) => '${p.$1.id}|${p.$2.id}' == def)
        ? def
        : '${pairs.first.$1.id}|${pairs.first.$2.id}';
  }

  // ================= 上传 =================
  Future<void> _pickPerson() async {
    final f = await _picker.pickImage(source: ImageSource.gallery);
    if (f == null) return;
    final size = await f.length();
    if (!mounted) return;
    if (size > _maxSingle) {
      showSnack(context, '${f.name} 超过 10MB，已跳过', error: true);
      return;
    }
    setState(() {
      _personPath = f.path;
      _touch();
    });
  }

  Future<void> _pickClothes() async {
    if (_clothes.length >= 4) {
      showSnack(context, '服装图最多 4 张', error: true);
      return;
    }
    final picked = await _picker.pickMultiImage();
    for (final f in picked) {
      if (_clothes.length >= 4) break;
      final size = await f.length();
      if (!mounted) return;
      if (size > _maxSingle) {
        showSnack(context, '${f.name} 超过 10MB，已跳过', error: true);
        continue;
      }
      _clothes.add(f.path);
    }
    if (!mounted) return;
    setState(() => _touch());
  }

  Future<void> _pickPose() async {
    final f = await _picker.pickImage(source: ImageSource.gallery);
    if (f == null) return;
    final size = await f.length();
    if (!mounted) return;
    if (size > _maxSingle) {
      showSnack(context, '${f.name} 超过 10MB，已跳过', error: true);
      return;
    }
    setState(() {
      _posePath = f.path;
      _touch();
    });
  }

  // ================= 第一段：准备参考图预览 =================
  Future<void> _prepare() async {
    final items = _items();
    if (items.isEmpty) {
      showSnack(context, '请至少上传一张参考图', error: true);
      return;
    }
    if (_mode == '商品试穿' && _personPath == null) {
      showSnack(context, '商品试穿需要人物参考图', error: true);
      return;
    }
    if (_clothes.isEmpty) {
      showSnack(context, '请至少上传一张服装图', error: true);
      return;
    }
    final pair = _resolvePair(context.read<AppState>());

    setState(() => _preparing = true);
    try {
      final merged = _mergeSheet && items.length > 1;
      List<String> sendPaths;
      if (merged) {
        final Uint8List bytes =
            V2Image.composeSheet(items.map((e) => (e.path, e.role)).toList());
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/outfit_sheet.jpg');
        await file.writeAsBytes(bytes, flush: true);
        sendPaths = [file.path];
      } else {
        sendPaths = items.map((e) => e.path).toList();
      }
      final prompt = _buildPrompt(items, merged: merged);
      if (!mounted) return;
      setState(() {
        _snapshot = _PreviewSnapshot(
          prompt: prompt,
          sendPaths: sendPaths,
          total: items.length,
          merged: merged,
          mode: _mode,
          ratio: _ratio,
          tier: _tier,
          pair: pair,
        );
        _stale = false;
        _preparing = false;
      });
      showSnack(context, '参考图已准备好');
    } catch (e) {
      if (!mounted) return;
      setState(() => _preparing = false);
      var msg = e.toString();
      if (msg.startsWith('Exception: ')) msg = msg.substring(11);
      showSnack(context, '准备参考图失败：$msg', error: true);
    }
  }

  // ================= 第二段：确认生成（重放预览定稿） =================
  Future<void> _submit() async {
    final snap = _snapshot;
    if (snap == null) return;
    final app = context.read<AppState>();
    if (app.allPairs.isEmpty) {
      showSnack(context, '请先在「模型配置」中配置渠道与模型', error: true);
      return;
    }
    String? channelId;
    String? modelId;
    if (snap.pair.contains('|')) {
      final parts = snap.pair.split('|');
      channelId = parts[0];
      modelId = parts[1];
    }

    setState(() {
      _generating = true;
      _attempted = true;
    });
    // 提交后台任务（参数快照+参考图快照），可连续提交多单。
    await app.tasks.submit(
      pageType: 'outfit',
      prompt: snap.prompt,
      params: {
        'mode': 1,
        'feature': 'outfit',
        'ratio': snap.ratio,
        'tier': snap.tier,
        'detail': '自动',
        'channelId': channelId,
        'modelId': modelId,
        'n': 1,
        'refName': snap.mode == '商品试穿' ? 'outfit-try-on' : 'outfit-character',
        'resultMode': snap.mode,
      },
      refPaths: List.of(snap.sendPaths),
    );
    if (!mounted) return;
    setState(() {
      _resultMode = snap.mode;
      _failMsg = '';
    });
    showSubmittedDialog(context);
  }

  // ================= 状态与提示条 =================
  bool get _canConfirm => _snapshot != null && !_stale;
  bool get _canRetry =>
      _snapshot != null && _attempted; // 失败或有结果后可用（不锁按钮，可连续提交）

  String get _statusText {
    if (_generating) return '正在生成…';
    if (!_attempted) return '等待生成';
    if (_failMsg.isNotEmpty) return '生成失败：$_failMsg';
    return '生成完成 · $_resultMode · ${_record?.timeText ?? ''}';
  }

  String get _previewTip {
    final snap = _snapshot;
    if (snap != null && _stale) {
      return '参数或素材已变更，请重新准备参考图预览。';
    }
    if (snap == null) {
      return '尚未准备参考图。点击上方「准备参考图预览」后才会调用模型。';
    }
    return '本次共 ${snap.total} 张素材，实际发送 ${snap.sendPaths.length} 张参考图'
        '${snap.merged ? '（已合并为编号拼图）' : ''}。点击「确认生成」才会调用模型。';
  }

  // ================= 组件片段 =================
  Widget _cardTitle(String title, {int? n, String? badge}) => Row(
        children: [
          if (n != null) ...[SectionBadge(n: n), const SizedBox(width: 8)],
          Text(title,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (badge != null) ...[
            const SizedBox(width: 8),
            _tag(badge),
          ],
        ],
      );

  Widget _tag(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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

  Widget _tip(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(text,
            style: const TextStyle(fontSize: 12, color: AppColors.textSub)),
      );

  Widget _tipBar(String text) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFEFF6FF),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFBFDBFE)),
        ),
        child: Text(text,
            style: const TextStyle(
                fontSize: 12, color: AppColors.text, height: 1.5)),
      );

  Widget _preBox(String text) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        child: Text(text,
            style: const TextStyle(
                fontSize: 12, color: Color(0xFF4B5563), height: 1.6)),
      );

  Widget _thumb(String path, VoidCallback onDelete) => Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.file(File(path),
                width: 72, height: 72, fit: BoxFit.cover),
          ),
          Positioned(
            top: -6,
            right: -6,
            child: IconButton(
              iconSize: 18,
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.cancel, color: AppColors.danger),
              onPressed: onDelete,
            ),
          ),
        ],
      );

  // ================= 页面 =================
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final pairs = app.allPairs;
    final selectedPair = _resolvePair(app);
    final snap = _snapshot;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
        // 1. 搭配模式
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('搭配模式', n: 1),
                const SizedBox(height: 8),
                ChipsGroup(
                  options: const ['商品试穿', '角色搭配'],
                  value: _mode,
                  onChanged: (v) => setState(() {
                    _mode = v;
                    _touch();
                  }),
                ),
                _tip(_mode == '商品试穿'
                    ? '保留真实商品图的款式、图案与配色；人物和服装为必选。'
                    : '从图库挑人物、服装与姿势，也可混合自己的图片。'),
              ],
            ),
          ),
        ),

        // 2. 人物参考
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('人物参考', n: 2,
                    badge: _mode == '商品试穿' ? '必选 1 张' : '可选'),
                const SizedBox(height: 8),
                if (_personPath == null)
                  const Text('未添加',
                      style:
                          TextStyle(fontSize: 12, color: AppColors.textSub))
                else
                  _thumb(_personPath!, () => setState(() {
                        _personPath = null;
                        _touch();
                      })),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _MiniAction(
                        text: '浏览人物图库',
                        onPressed: () => showSnack(
                            context, '原型阶段暂未内置人物图库，请用「上传」添加图片')),
                    _MiniAction(text: '上传', onPressed: _pickPerson),
                    _MiniAction(
                        text: 'AI 生成',
                        onPressed: () =>
                            showSnack(context, '正在生成模特参考图…')),
                  ],
                ),
                _tip('AI 生成的模特每次外观可能不同，不保证跨生成一致'),
              ],
            ),
          ),
        ),

        // 3. 服装图
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('服装图', n: 3, badge: '${_clothes.length}/4'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ..._clothes.asMap().entries.map((e) => _thumb(e.value, () {
                          setState(() {
                            _clothes.removeAt(e.key);
                            _touch();
                          });
                        })),
                    if (_clothes.length < 4)
                      InkWell(
                        onTap: _pickClothes,
                        child: Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: AppColors.bg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.add, color: AppColors.textSub),
                              Text('添加',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: AppColors.textSub)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _MiniAction(
                        text: '浏览服装图库',
                        onPressed: () => showSnack(
                            context, '原型阶段暂未内置服装图库，请用「上传」添加图片')),
                    _MiniAction(text: '上传服装', onPressed: _pickClothes),
                  ],
                ),
                _tip('商品试穿请上传真实商品图；最多 4 张，单张 ≤ 10MB'),
              ],
            ),
          ),
        ),

        // 4. 姿势参考（可选）
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('姿势参考', n: 4, badge: '可选'),
                const SizedBox(height: 8),
                if (_posePath == null)
                  const Text('未添加',
                      style:
                          TextStyle(fontSize: 12, color: AppColors.textSub))
                else
                  _thumb(_posePath!, () => setState(() {
                        _posePath = null;
                        _touch();
                      })),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _MiniAction(
                        text: '浏览姿势图库',
                        onPressed: () => showSnack(
                            context, '原型阶段暂未内置姿势图库，请用「上传」添加图片')),
                    _MiniAction(text: '上传', onPressed: _pickPose),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Expanded(
                      child: Text('使用深度图参考（非 ControlNet 控制）',
                          style: TextStyle(fontSize: 13)),
                    ),
                    Switch(
                      value: _useDepth,
                      onChanged: (v) => setState(() {
                        _useDepth = v;
                        _touch();
                      }),
                    ),
                  ],
                ),
                _tip('深度图仅作视觉参考，不保证精确控制'),
              ],
            ),
          ),
        ),

        // 5. 画面设置
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('画面设置', n: 5),
                const FieldLabel(text: '场景'),
                DropdownButtonFormField<String>(
                  initialValue: _scene,
                  decoration: const InputDecoration(),
                  items: _scenes
                      .map((s) => DropdownMenuItem(
                            value: s,
                            child: Text(s, style: const TextStyle(fontSize: 13)),
                          ))
                      .toList(),
                  onChanged: (v) => setState(() {
                    _scene = v ?? '纯色棚拍';
                    _touch();
                  }),
                ),
                if (_scene == '自定义') ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _sceneCustomCtrl,
                    decoration: const InputDecoration(hintText: '描述场景'),
                  ),
                ],
                const FieldLabel(text: '补充要求'),
                TextField(
                  controller: _extraCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                      hintText: '如光线、背景、画风与要保留的细节'),
                ),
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
                  onChanged: (v) => setState(() {
                    _pair = v ?? '';
                    _touch();
                  }),
                ),
                const FieldLabel(text: '比例'),
                ChipsGroup(
                  options: _ratios,
                  value: _ratio,
                  onChanged: (v) => setState(() {
                    _ratio = v;
                    _touch();
                  }),
                ),
                const FieldLabel(text: '分辨率'),
                ChipsGroup(
                  options: _tiers,
                  value: _tier,
                  onChanged: (v) => setState(() {
                    _tier = v;
                    _touch();
                  }),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Expanded(
                      child: Text('多图合并为编号参考拼图（兼容只收 1 张图的模型）',
                          style: TextStyle(fontSize: 13)),
                    ),
                    Switch(
                      value: _mergeSheet,
                      onChanged: (v) => setState(() {
                        _mergeSheet = v;
                        _touch();
                      }),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // 6. 提交前预览（两段式）
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('提交前预览', n: 6),
                const SizedBox(height: 10),
                _tipBar(_previewTip),
                if (snap != null) ...[
                  const SizedBox(height: 10),
                  if (snap.merged)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.file(File(snap.sendPaths.first),
                          width: double.infinity, fit: BoxFit.fitWidth),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: snap.sendPaths
                          .map((p) => ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.file(File(p),
                                    width: 72, height: 72, fit: BoxFit.cover),
                              ))
                          .toList(),
                    ),
                ],
                const SizedBox(height: 6),
                _FoldBox(
                  title: '查看实际发送的提示词',
                  child: _preBox(snap?.prompt ?? '（尚未生成）'),
                ),
                const SizedBox(height: 10),
                const SizedBox(height: 8),
                GradientActionButton(
                  text: '确认生成（使用以上预览）',
                  colors: const [Color(0xFF5299F7), Color(0xFF386DF0)],
                  onPressed: _canConfirm ? _submit : null,
                ),
                const SizedBox(height: 8),
                OutlineAction(
                  text: '重新预览',
                  onPressed: (_generating || snap == null) ? null : _prepare,
                ),
              ],
            ),
          ),
        ),

        // 本页任务（后台队列）
        PageTaskCard(pageType: 'outfit', clearedAt: _clearedAt),

        // 7. 生成任务
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const SectionBadge(n: 7),
                    const SizedBox(width: 8),
                    const Text('生成任务',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    _tag('最近一次'),
                    const Spacer(),
                    if (_attempted && !_generating)
                      StatusTag(ok: _failMsg.isEmpty),
                  ],
                ),
                const SizedBox(height: 10),
                // 生成结果图铺满内容区宽度，高度按原比例自适应（#6）。
                (_record != null &&
                        _record!.imagePaths.isNotEmpty &&
                        File(_record!.imagePaths.first).existsSync())
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(File(_record!.imagePaths.first),
                            width: double.infinity, fit: BoxFit.fitWidth),
                      )
                    : AspectRatio(
                        aspectRatio: 3 / 4,
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.bg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text('暂无生成结果',
                              style: TextStyle(
                                  fontSize: 13, color: AppColors.textSub)),
                        ),
                      ),
                const SizedBox(height: 10),
                Text(_statusText,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSub)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    OutlineAction(
                      text: '重试',
                      expanded: false,
                      onPressed: _canRetry ? _submit : null,
                    ),
                    const SizedBox(width: 8),
                    OutlineAction(
                      text: '添加到对话',
                      expanded: false,
                      onPressed: () => showSnack(context, '原型阶段暂未接入对话功能'),
                    ),
                  ],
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
      onGenerate: () {
        if (!(_generating || _preparing)) _prepare();
      },
    ),
  ],
);
  }
}

/// 一条参考图：(路径, 提示词角色, 提示词标题)
class _RefItem {
  final String path;
  final String role;
  final String title;
  _RefItem(this.path, this.role, this.title);
}

/// 「准备参考图预览」的定稿快照：确认生成 / 重试均按此重放，不受后续编辑影响。
class _PreviewSnapshot {
  final String prompt;
  final List<String> sendPaths; // 实际发送的参考图（拼图模式为 1 张）
  final int total; // 素材总张数
  final bool merged;
  final String mode; // 商品试穿 | 角色搭配
  final String ratio;
  final String tier;
  final String pair; // 渠道id|模型id（准备时刻的解析结果）

  _PreviewSnapshot({
    required this.prompt,
    required this.sendPaths,
    required this.total,
    required this.merged,
    required this.mode,
    required this.ratio,
    required this.tier,
    required this.pair,
  });
}

/// mini 描边按钮（蓝描边白底 12px）
class _MiniAction extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;
  const _MiniAction({required this.text, this.onPressed});

  @override
  Widget build(BuildContext context) => OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: AppColors.primary,
          side: const BorderSide(color: AppColors.primary),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: onPressed,
        child: Text(text, style: const TextStyle(fontSize: 12)),
      );
}

/// 折叠区（默认收起）：「查看实际发送的提示词」
class _FoldBox extends StatefulWidget {
  final String title;
  final Widget child;
  const _FoldBox({required this.title, required this.child});

  @override
  State<_FoldBox> createState() => _FoldBoxState();
}

class _FoldBoxState extends State<_FoldBox> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Text(widget.title,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: AppColors.primary)),
                const Spacer(),
                AnimatedRotation(
                  turns: _open ? 0.25 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: const Icon(Icons.chevron_right,
                      size: 18, color: AppColors.textSub),
                ),
              ],
            ),
          ),
        ),
        if (_open) widget.child,
      ],
    );
  }
}
