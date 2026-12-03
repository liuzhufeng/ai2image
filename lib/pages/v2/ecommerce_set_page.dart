import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/gen_task.dart';
import '../../providers/app_state.dart';
import '../../services/api_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/page_task_card.dart';
import 'v2_image_tools.dart';

/// 电商套图（二期）：六槽位商品套图生成页。
///
/// 两段式交互：先「生成套图预览」（纯模板拼提示词、不调接口），
/// 弹出「生成前预览」可逐条修改，再「确认生成整套图片」走锚定生成流程
/// （先出主图，其余图片自动参考主图，保证整套同款）。
class EcommerceSetPage extends StatefulWidget {
  const EcommerceSetPage({super.key});

  @override
  State<EcommerceSetPage> createState() => _EcommerceSetPageState();
}

/// 六槽位定义（key / slotKey 基名 / 名称 / 默认张数 / 默认启用 / 描述 / 内置视觉简报）。
///
/// slotKey 基名用于拼 GenerationRecord.slotKey（如 'selling-2'，见 gen_record.dart 注释），
/// 卖点图的 key 为 'selling-point'、slotKey 基名按契约示例取 'selling'。
class _SlotSpec {
  final String key;
  final String slotKeyBase;
  final String label;
  final int defaultCount;
  final bool defaultEnabled;
  final String desc;
  final String brief;

  const _SlotSpec(this.key, this.slotKeyBase, this.label, this.defaultCount,
      this.defaultEnabled, this.desc, this.brief);
}

const _slotSpecs = <_SlotSpec>[
  _SlotSpec('main', 'main', '主图', 1, true, '干净背景，突出商品主体',
      '干净背景，突出商品主体'),
  _SlotSpec('selling-point', 'selling', '卖点图', 2, true, '用画面展示商品核心卖点',
      '用画面展示商品核心卖点'),
  _SlotSpec('scene', 'scene', '场景图', 2, true, '真实生活或使用场景', '真实生活或使用场景'),
  _SlotSpec('detail', 'detail', '细节图', 1, true, '材质、结构或工艺特写', '材质、结构或工艺特写'),
  _SlotSpec('spec', 'spec', '规格图', 1, false, '尺寸、容量或参数展示', '尺寸、容量或参数展示'),
  _SlotSpec('model', 'model', '使用图', 1, false, '人物上手或穿戴效果', '人物上手或穿戴效果'),
];

const _refRoles = ['商品主体', '包装', '细节', '角度', '版式参考'];
const _platforms = ['通用', '淘宝 / 京东', '亚马逊'];
const _languages = [
  '中文',
  'English',
  'Русский',
  '日本語',
  '한국어',
  'Français',
  'Deutsch',
  'Español',
  'Português',
  '自定义…',
];
const _categories = ['通用商品', '食品饮料', '美妆个护', '服装配饰', '家居用品', '3C 数码'];
const _ratios = ['2:3', '3:2', '3:4', '4:3', '9:16', '16:9'];
const _tiers = ['自动', '1K', '2K', '4K'];

const _maxProductRefs = 4;
const _maxSingleBytes = 10 * 1024 * 1024; // 10MB
const _maxTotalBytes = 16 * 1024 * 1024; // 16MB

/// 锚定生成提示词前缀（非主图、带主图参考时附加）。
const _anchorPrefix = '商品套图一致性约束：附件是本套商品的主图，图中商品（外形、颜色、'
    '材质、Logo、包装文字）必须与附件完全一致，不得重新发明商品。';

/// 主图白底合规硬约束（whiteBackground 开启时替换模板中的白底约束位）。
const _whiteBgRule = '主图平台合规硬约束：背景必须是纯白 #FFFFFF，严禁出现任何文字、水印、'
    'Logo 叠加、边框、投影、道具、场景或其他颜色；商品正面平铺居中，商品占画面至少 85%，'
    '主体边缘完整、不被裁切，不留多余负空间。';

const _anchorTip = '锚定生成：先出主图，其余图片自动参考主图，保证整套同款；'
    '参考图总量超模型容量时优先保留商品主体与主图。';

enum _ItemStatus { pending, running, success, failed, paused }

/// 预览/生成流水线中的单张图（一个槽位一张）。
class _RunItem {
  final _SlotSpec slot;
  final int index; // 1-based 槽内序号
  final String ratio;
  final String defaultPrompt;
  final TextEditingController ctrl;
  _ItemStatus status = _ItemStatus.pending;
  String imagePath = '';
  String error = '';

  _RunItem(this.slot, this.index, this.ratio, this.defaultPrompt)
      : ctrl = TextEditingController(text: defaultPrompt);

  String get slotKey => '${slot.slotKeyBase}-$index';

  String get label => slot.label;

  bool get isMain => slot.slotKeyBase == 'main';
}

class _EcommerceSetPageState extends State<EcommerceSetPage> {
  final _picker = ImagePicker();
  final _scrollCtrl = ScrollController();
  final _previewKey = GlobalKey();

  // ---- 主图参考图（≤4 张，每张下挂角色）/ 风格参考图（≤1 张）----
  final List<String> _productRefs = [];
  final List<String> _productRoles = [];
  String? _styleRef;

  // ---- 商品信息 / 参数选择 ----
  final _nameCtrl = TextEditingController();
  final _infoCtrl = TextEditingController();
  final _langCtrl = TextEditingController();
  String _platform = _platforms.first;
  String _lang = _languages.first;
  String _category = _categories.first;
  String _ratio = '9:16';
  bool _whiteBg = false;

  // ---- 套图结构 ----
  late List<bool> _enabled;
  late List<int> _counts;

  // ---- 生成设置 ----
  String _tier = '自动';
  String _pair = '';

  // ---- 两段式流程 ----
  final List<_RunItem> _items = [];
  bool _showPreview = false;
  bool _started = false;
  bool _running = false;

  /// 提交后台任务时的批次 id（任务 params.projectId），用于把任务状态回填 _items。
  String? _projectId;

  /// 「清除数据」时刻（毫秒）：早于/等于它的任务与结果不再显示在本页（#5/#12）。
  int _clearedAt = 0;

  /// 仅保护提交循环本身，防重复点击连投；提交后不锁按钮（可连续提交多单）。
  bool _submitting = false;

  /// 任务队列监听（回填 _items 状态用）。
  AppState? _tasksHost;
  String _progressText = '';
  String _runStatus = '';
  bool _runStatusError = false;

  @override
  void initState() {
    super.initState();
    _enabled = [for (final s in _slotSpecs) s.defaultEnabled];
    _counts = [for (final s in _slotSpecs) s.defaultCount];
    // 第 13 轮：「再次生成」回填（生成记录页跳回本页时带入上次参数）。
    ShellNav.tick.addListener(_applyRegen);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tasksHost == null) {
      _tasksHost = context.read<AppState>();
      _tasksHost!.tasks.addListener(_syncFromTasks);
      // attach 后立即按任务队列回填一次状态（页面重开时同步历史进度）。
      _syncFromTasks();
    }
  }

  @override
  void dispose() {
    ShellNav.tick.removeListener(_applyRegen);
    _tasksHost?.tasks.removeListener(_syncFromTasks);
    for (final it in _items) {
      it.ctrl.dispose();
    }
    _nameCtrl.dispose();
    _infoCtrl.dispose();
    _langCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// 「再次生成」回填：尺寸 / 清晰度 / 渠道模型 / 参考图（第 13 轮修复）。
  void _applyRegen() {
    final p = ShellNav.regen;
    if (p == null || p.pageType != 'ecommerce') return;
    ShellNav.regen = null;
    final pair = p.pair.isNotEmpty && p.pair.contains('|') ? p.pair : '';
    final hasRefs = p.refPaths.isNotEmpty;
    setState(() {
      _ratio = p.ratio;
      _tier = p.tier;
      _pair = pair;
      if (hasRefs) {
        _productRefs
          ..clear()
          ..addAll(p.refPaths);
        _productRoles.clear();
      }
    });
    showSnack(context,
        hasRefs ? '已带入上次参数与参考图，点「开始生成」再执行' : '已带入上次参数，点「开始生成」再执行');
  }

  /// 本批次（_projectId）中该槽位最新一条任务。
  GenTask? _taskForItem(AppState app, _RunItem it) {
    final pid = _projectId;
    if (pid == null) return null;
    for (final t in app.tasks.tasksFor('ecommerce')) {
      // 「清除数据」之前的任务不参与本页状态回填（本页维度清空，#12）。
      if (t.createdAt.millisecondsSinceEpoch <= _clearedAt) continue;
      if (t.params['projectId'] == pid && t.params['slotKey'] == it.slotKey) {
        return t;
      }
    }
    return null;
  }

  /// 任务状态回填 _items（任务在 Service 队列里跑，本页只读展示）。
  void _syncFromTasks() {
    if (!mounted) return;
    final app = _tasksHost;
    if (app == null || _projectId == null || _items.isEmpty) return;
    var changed = false;
    for (final it in _items) {
      final t = _taskForItem(app, it);
      if (t == null) continue;
      if (t.status == 'done') {
        final rec = t.recordId == null
            ? null
            : app.records.where((r) => r.id == t.recordId).firstOrNull;
        final img = (rec != null && rec.imagePaths.isNotEmpty)
            ? rec.imagePaths.first
            : '';
        if (it.status != _ItemStatus.success ||
            it.imagePath != img ||
            it.error.isNotEmpty) {
          it.status = _ItemStatus.success;
          it.imagePath = img;
          it.error = '';
          changed = true;
        }
      } else if (t.status == 'running') {
        if (it.status != _ItemStatus.running) {
          it.status = _ItemStatus.running;
          changed = true;
        }
      } else if (t.status == 'queued') {
        if (it.status != _ItemStatus.pending) {
          it.status = _ItemStatus.pending;
          changed = true;
        }
      } else if (t.status == 'failed') {
        final err = t.errorText ?? '';
        if (it.status != _ItemStatus.failed || it.error != err) {
          it.status = _ItemStatus.failed;
          it.error = err;
          changed = true;
        }
      }
    }
    // 全部落定后写总结行（与原批跑逻辑同款文案）。
    final mine =
        _items.map((it) => _taskForItem(app, it)).whereType<GenTask>().toList();
    if (mine.length == _items.length &&
        mine.every((t) => t.status == 'done' || t.status == 'failed')) {
      final okCount = mine.where((t) => t.status == 'done').length;
      final String text;
      if (okCount == _items.length) {
        text = '套图生成结束：$okCount/${_items.length} 张成功';
      } else if (okCount == 0) {
        text = '没有成功生成的图片。可在「本页任务」或生成记录中重试。';
      } else {
        text = '套图生成结束：$okCount/${_items.length} 张成功，失败可重试';
      }
      if (_runStatus != text) {
        _runStatus = text;
        _runStatusError = okCount != _items.length;
        _progressText = '';
        changed = true;
      }
    }
    if (changed) setState(() {});
  }

  // ------------------------------------------------------------------
  // 槽位
  // ------------------------------------------------------------------

  void _toggleSlot(int i) => setState(() => _enabled[i] = !_enabled[i]);

  void _cycleCount(int i) =>
      setState(() => _counts[i] = _counts[i] % 4 + 1); // 1→2→3→4→1

  int get _totalCount {
    var n = 0;
    for (var i = 0; i < _slotSpecs.length; i++) {
      if (_enabled[i]) n += _counts[i];
    }
    return n;
  }

  // ------------------------------------------------------------------
  // 上传（校验：最多 4/1 张、单张 ≤ 10MB、合计 ≤ 16MB）
  // ------------------------------------------------------------------

  Future<int> _currentRefBytes() async {
    var total = 0;
    for (final p in _productRefs) {
      total += await File(p).length();
    }
    final style = _styleRef;
    if (style != null) total += await File(style).length();
    return total;
  }

  Future<void> _pickProductRefs() async {
    if (_productRefs.length >= _maxProductRefs) {
      showSnack(context, '最多 $_maxProductRefs 张', error: true);
      return;
    }
    final files = await _picker.pickMultiImage();
    if (!mounted) return;
    if (files.isEmpty) return;

    final left = _maxProductRefs - _productRefs.length;
    var added = 0;
    for (final f in files) {
      if (added >= left) break;
      final len = await f.length();
      if (!mounted) return;
      if (len > _maxSingleBytes) {
        showSnack(context, '单张超过 10MB', error: true);
        continue;
      }
      final total = await _currentRefBytes() + len;
      if (!mounted) return;
      if (total > _maxTotalBytes) {
        showSnack(context, '参考图合计超过 16MB', error: true);
        continue;
      }
      setState(() {
        _productRefs.add(f.path);
        _productRoles.add(_productRefs.length == 1 ? '商品主体' : '细节');
      });
      added++;
    }
    if (files.length > added) {
      showSnack(context, '超出上限，只添加了前 $added 张', error: true);
    }
  }

  void _removeProductRef(int i) => setState(() {
        _productRefs.removeAt(i);
        _productRoles.removeAt(i);
      });

  Future<void> _pickStyleRef() async {
    final f = await _picker.pickImage(source: ImageSource.gallery);
    if (!mounted) return;
    if (f == null) return;
    final len = await f.length();
    if (!mounted) return;
    if (len > _maxSingleBytes) {
      showSnack(context, '单张超过 10MB', error: true);
      return;
    }
    final old = _styleRef;
    final oldLen = old != null ? await File(old).length() : 0;
    if (!mounted) return;
    final total = await _currentRefBytes() - oldLen + len;
    if (!mounted) return;
    if (total > _maxTotalBytes) {
      showSnack(context, '参考图合计超过 16MB', error: true);
      return;
    }
    setState(() => _styleRef = f.path);
    showSnack(context, old == null ? '已添加风格参考图' : '已替换风格参考图');
  }

  // ------------------------------------------------------------------
  // 提示词模板
  // ------------------------------------------------------------------

  String get _langLabel {
    if (_lang != '自定义…') return _lang;
    final custom = _langCtrl.text.trim();
    return custom.isEmpty ? '中文' : custom;
  }

  /// 单张提示词模板（任务契约逐段拼装）。
  String _buildPrompt(_SlotSpec slot, int index,
      {required bool willAnchor, required bool isAnchorSubmission}) {
    final name = _nameCtrl.text.trim();
    final rawInfo = _infoCtrl.text.trim();
    // 参数信息为空时回退用商品名，避免「商品信息与要求：。」空句。
    final info = rawInfo.isEmpty ? name : rawInfo;
    final hasUserRef = _productRefs.isNotEmpty || _styleRef != null;
    final identity = (willAnchor || hasUserRef) ? '参考图' : '文字描述';
    final white = _whiteBg && slot.slotKeyBase == 'main';
    final whiteRule = white ? _whiteBgRule : '';

    String refNote;
    if (willAnchor) {
      refNote = '参考图说明：参考图为本套主图 1 张（商品身份锚点），'
          '商品一致性以主图为准。';
    } else if (hasUserRef) {
      final parts = <String>[
        for (var i = 0; i < _productRefs.length; i++)
          '第 ${i + 1} 张：${_productRoles[i]}',
        if (_styleRef != null)
          '风格参考图：仅作风格、光影、构图、氛围参考，不得更换商品主体',
      ];
      refNote = '参考图说明：参考图共 ${_productRefs.length + (_styleRef != null ? 1 : 0)}'
          ' 张（${parts.join('；')}）。';
    } else {
      refNote = '参考图说明：本次无参考图，商品一致性以文字描述为准。';
    }

    return '生成一张电商${slot.label}。'
        '视觉目标：${slot.brief}${index > 1 ? '（与同套其他图区分）' : ''}。'
        '商品身份与一致性约束：$name的外形、比例、颜色、材质、镜头模组、'
        'Logo 与核心结构必须与$identity保持一致，只允许改变场景、视角、构图和光效，'
        '不得重新发明或替换商品。'
        '商品品类：$_category；平台：$_platform；语言：$_langLabel。'
        '$whiteRule$refNote'
        '商品信息与要求：$info。'
        '整体要求：商品主体清晰、比例真实、光线自然、细节真实、适合电商发布。';
  }

  // ------------------------------------------------------------------
  // 两段式流程
  // ------------------------------------------------------------------

  void _onPreview() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || _totalCount == 0) return;
    for (final it in _items) {
      it.ctrl.dispose();
    }
    _items.clear();

    final hasMain = _enabled[0];
    for (var si = 0; si < _slotSpecs.length; si++) {
      if (!_enabled[si]) continue;
      final slot = _slotSpecs[si];
      for (var k = 1; k <= _counts[si]; k++) {
        final isAnchorSubmission = hasMain && si == 0 && k == 1;
        final willAnchor = hasMain && !isAnchorSubmission;
        final ratio = (slot.slotKeyBase == 'main' && _whiteBg) ? '1:1' : _ratio;
        _items.add(_RunItem(
          slot,
          k,
          ratio,
          _buildPrompt(slot, k,
              willAnchor: willAnchor, isAnchorSubmission: isAnchorSubmission),
        ));
      }
    }

    setState(() {
      _showPreview = true;
      _started = false;
      _running = false;
      _runStatus = '';
      _runStatusError = false;
      _progressText = '已生成 ${_items.length} 条提示词，可逐条修改后确认生成；'
          '本页不会自动调用接口。';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _previewKey.currentContext;
      if (ctx != null && mounted) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 300), alignment: 0);
      }
    });
  }

  void _cancelPreview() {
    setState(() {
      _showPreview = false;
      for (final it in _items) {
        it.ctrl.dispose();
      }
      _items.clear();
      _progressText = '';
    });
  }

  Future<void> _runGeneration() async {
    if (_items.isEmpty || _submitting) return;
    final app = context.read<AppState>();
    final name = _nameCtrl.text.trim();
    final projectId = DateTime.now().millisecondsSinceEpoch.toString();
    final userRefs = <String>[
      ..._productRefs,
      ?_styleRef,
    ];

    // 锚定流程：main 槽启用时，第一张主图先用用户参考图提交，
    // 其余图片（含同槽其余张）以该结果图为参考生成
    //（主图尚未产出时记 refFromSlotKey，运行时由引擎按 projectId+slotKey 解析）。
    final hasMain = _items.any((it) => it.isMain);
    _RunItem? anchorItem;
    if (hasMain) {
      for (final it in _items) {
        if (it.isMain) {
          anchorItem = it;
          break;
        }
      }
    }
    String? anchorPath;
    if (anchorItem != null && anchorItem.status == _ItemStatus.success) {
      anchorPath = anchorItem.imagePath;
    }

    setState(() {
      _submitting = true;
      _started = true;
      _projectId = projectId;
      _runStatus = '';
      _runStatusError = false;
      for (final it in _items) {
        if (it.status != _ItemStatus.success) it.status = _ItemStatus.pending;
      }
    });

    var submitted = 0;
    try {
      for (final it in _items) {
        if (it.status == _ItemStatus.success) continue;
        final isAnchorSubmission =
            anchorItem != null && identical(it, anchorItem);
        final useAnchor = anchorItem != null && !isAnchorSubmission;
        // 已有排队/进行中的同槽任务 → 不重复提交（防重复扣费）。
        final prev = _taskForItem(app, it);
        if (prev != null &&
            (prev.status == 'queued' || prev.status == 'running')) {
          continue;
        }

        // anchorKey 为局部值：useAnchor 隐含 anchorItem 非空，直接比较会触发
        // unnecessary_null_comparison，取成 String? 再判空最稳妥。
        final anchorKey = anchorItem?.slotKey;
        final refs = useAnchor
            ? (anchorPath == null ? <String>[] : <String>[anchorPath])
            : userRefs;
        final prompt =
            useAnchor ? '$_anchorPrefix\n${it.ctrl.text}' : it.ctrl.text;

        await app.tasks.submit(
          pageType: 'ecommerce',
          prompt: prompt,
          params: {
            'mode': refs.isEmpty ? 0 : 1,
            'feature': 'ecommerce',
            'ratio': it.ratio,
            'tier': _tier,
            'detail': '自动',
            'n': 1,
            'workflow': 'ecommerce',
            'refName': useAnchor ? 'set-main-anchor' : '',
            'projectId': projectId,
            'projectName': name,
            'slotKey': it.slotKey,
            'slotLabel': it.label,
            if (useAnchor && refs.isEmpty && anchorKey != null)
              'refFromSlotKey': anchorKey,
          },
          refPaths: refs,
        );
        submitted++;
      }
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
          _progressText = submitted == 0
              ? '没有需要提交的图片（已成功或已在排队/生成中）'
              : '已提交后台生成：$submitted 张进入任务队列，可离开本页，任务会继续执行';
        });
      }
    }
    if (mounted) {
      if (submitted == 0) {
        showSnack(context, '没有需要提交的图片');
      } else {
        showSubmittedDialog(context);
      }
      _syncFromTasks();
    }
  }

  void _retry() {
    if (_submitting) return;
    _runGeneration();
  }

  Future<void> _download(String path) async {
    try {
      await Gal.putImage(path);
      if (mounted) showSnack(context, '已保存到相册');
    } catch (e) {
      if (mounted) showSnack(context, '保存失败：$e', error: true);
    }
  }

  Future<void> _exportManifest() async {
    final name = _nameCtrl.text.trim();
    final images = <Map<String, dynamic>>[];
    for (final it in _items) {
      final entry = <String, dynamic>{
        'slot': it.label,
        'slotKey': it.slotKey,
        'index': it.index,
        'ratio': it.ratio,
        'size': ApiService.sizeFor(_tier, it.ratio),
        'status': switch (it.status) {
          _ItemStatus.success => 'success',
          _ItemStatus.failed => 'failed',
          _ItemStatus.paused => 'paused',
          _ItemStatus.running => 'running',
          _ItemStatus.pending => 'pending',
        },
        'imagePath': it.imagePath,
        'error': it.error,
        'prompt': it.ctrl.text,
      };
      if (it.status == _ItemStatus.success && it.imagePath.isNotEmpty) {
        try {
          final im = V2Image.decodeImg(it.imagePath);
          entry['width'] = im.width;
          entry['height'] = im.height;
        } catch (_) {}
      }
      images.add(entry);
    }
    final data = <String, dynamic>{
      'productName': name,
      'platform': _platform,
      'language': _langLabel,
      'category': _category,
      'size': ApiService.sizeFor(_tier, _ratio),
      'clarity': _tier,
      'whiteBackground': _whiteBg,
      'params': _infoCtrl.text.trim(),
      'refs': [
        for (var i = 0; i < _productRefs.length; i++)
          {'role': _productRoles[i], 'path': _productRefs[i]},
      ],
      'hasStyleRef': _styleRef != null,
      'generatedAt': DateTime.now().toString(),
      'images': images,
    };
    final jsonStr = const JsonEncoder.withIndent('  ').convert(data);
    final bytes = Uint8List.fromList(utf8.encode(jsonStr));
    final path = await FilePicker.saveFile(
      dialogTitle: '导出清单',
      fileName: 'dsh-product-set-$name.json',
      bytes: bytes,
    );
    if (!mounted) return;
    if (path != null) {
      showSnack(context, '清单已导出');
    }
  }

  void _resetAll() {
    setState(() {
      _nameCtrl.clear();
      _infoCtrl.clear();
      _langCtrl.clear();
      _productRefs.clear();
      _productRoles.clear();
      _styleRef = null;
      for (final it in _items) {
        it.ctrl.dispose();
      }
      _items.clear();
      _enabled = [for (final s in _slotSpecs) s.defaultEnabled];
      _counts = [for (final s in _slotSpecs) s.defaultCount];
      _platform = _platforms.first;
      _lang = _languages.first;
      _category = _categories.first;
      _ratio = '9:16';
      _whiteBg = false;
      _tier = '自动';
      _pair = '';
      _showPreview = false;
      _started = false;
      _running = false;
      _progressText = '';
      _runStatus = '';
      _runStatusError = false;
      _clearedAt = DateTime.now().millisecondsSinceEpoch;
    });
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.animateTo(0,
          duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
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
    final ts = await app.clearPageData('ecommerce');
    if (!mounted) return;
    _resetAll();
    setState(() => _clearedAt = ts);
    if (mounted) showSnack(context, '已清除');
  }

  // ------------------------------------------------------------------
  // UI 片段
  // ------------------------------------------------------------------

  Widget _cardTitle(String title, String badge) => Row(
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
          Text(title,
              style:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const Spacer(),
          if (badge.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(badge,
                  style:
                      const TextStyle(fontSize: 11, color: AppColors.primary)),
            ),
        ],
      );

  Widget _tip(String text) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(text,
            style: const TextStyle(fontSize: 12, color: AppColors.textSub)),
      );

  Widget _refTile(String path, {required VoidCallback onRemove}) => Stack(
        clipBehavior: Clip.none,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(File(path),
                width: 72, height: 72, fit: BoxFit.cover),
          ),
          Positioned(
            top: -8,
            right: -8,
            child: IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: const Icon(Icons.cancel,
                  size: 20, color: AppColors.danger),
              onPressed: onRemove,
            ),
          ),
        ],
      );

  Widget _addTile(String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: const Color(0xFFFAFAFA),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFD1D5DB)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.add_photo_alternate_outlined,
                  size: 20, color: AppColors.textSub),
              const SizedBox(height: 2),
              Text(label,
                  style:
                      const TextStyle(fontSize: 11, color: AppColors.textSub)),
            ],
          ),
        ),
      );

  Widget _productRefCell(int i) => Column(
        children: [
          _refTile(_productRefs[i], onRemove: () => _removeProductRef(i)),
          const SizedBox(height: 4),
          SizedBox(
            width: 80,
            child: DropdownButton<String>(
              value: _productRoles[i],
              isDense: true,
              isExpanded: true,
              style: const TextStyle(fontSize: 12, color: AppColors.text),
              underline: const SizedBox.shrink(),
              items: [
                for (final r in _refRoles)
                  DropdownMenuItem(value: r, child: Text(r)),
              ],
              onChanged: (v) => setState(() {
                if (v != null) _productRoles[i] = v;
              }),
            ),
          ),
        ],
      );

  Widget _slotRow(int i) {
    final slot = _slotSpecs[i];
    return InkWell(
      onTap: () => _toggleSlot(i),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(
              _enabled[i]
                  ? Icons.check_circle
                  : Icons.radio_button_unchecked,
              size: 20,
              color: _enabled[i] ? AppColors.primary : AppColors.textSub,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(slot.label,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                  Text(slot.desc,
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textSub)),
                ],
              ),
            ),
            InkWell(
              onTap: () => _cycleCount(i),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.primary),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text('×${_counts[i]}',
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewItemCard(_RunItem it) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${it.label} · 第 ${it.index} 张（${it.ratio}）',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                OutlineAction(
                  text: '重置',
                  expanded: false,
                  onPressed: _running
                      ? null
                      : () => setState(() {
                            it.ctrl.text = it.defaultPrompt;
                          }),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: it.ctrl,
              maxLines: 4,
              maxLength: 2000,
              decoration: const InputDecoration(counterText: ''),
            ),
          ],
        ),
      );

  Widget _resultGroup(_SlotSpec slot) {
    final group = _items.where((it) => it.slot.key == slot.key).toList();
    if (group.isEmpty) return const SizedBox.shrink();
    final okCount =
        group.where((it) => it.status == _ItemStatus.success).length;
    final allOk = okCount == group.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('${slot.label}（$okCount/${group.length}）',
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(width: 8),
              StatusTag(ok: allOk),
            ],
          ),
          const SizedBox(height: 8),
          // 结果图铺满内容区宽度纵向排布（#6）。
          Column(
            children: [
              for (final it in group) ...[
                _resultCell(it),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _resultCell(_RunItem it) {
    if (it.status == _ItemStatus.success && it.imagePath.isNotEmpty) {
      return Column(
        children: [
          // 结果图铺满宽度，高度按图片原比例自适应（#6）。
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(File(it.imagePath),
                width: double.infinity, fit: BoxFit.fitWidth),
          ),
          const SizedBox(height: 4),
          Text('第 ${it.index} 张（${it.ratio}）',
              style:
                  const TextStyle(fontSize: 11, color: AppColors.textSub)),
          const SizedBox(height: 4),
          OutlineAction(
            text: '下载',
            expanded: false,
            onPressed: () => _download(it.imagePath),
          ),
        ],
      );
    }
    final String text = switch (it.status) {
      _ItemStatus.failed => '生成失败：${it.error}',
      _ItemStatus.paused => '已暂停（待重试）',
      _ItemStatus.running => '生成中…',
      _ => '待生成',
    };
    return Container(
      width: 150,
      height: 150,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        '第 ${it.index} 张（${it.ratio}）\n$text',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12,
          color:
              it.status == _ItemStatus.failed ? AppColors.danger : AppColors.textSub,
        ),
      ),
    );
  }

  // ------------------------------------------------------------------
  // build
  // ------------------------------------------------------------------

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

    final nameFilled = _nameCtrl.text.trim().isNotEmpty;
    final successCount =
        _items.where((it) => it.status == _ItemStatus.success).length;
    final hasFailures = _items.any((it) =>
        it.status == _ItemStatus.failed || it.status == _ItemStatus.paused);

    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: _scrollCtrl,
            padding: const EdgeInsets.only(bottom: 16),
            children: [
        // ---------- 主图参考图 ----------
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('主图参考图', '非风格 ${_productRefs.length}/$_maxProductRefs'),
                _tip('商品主体图必选，最多 4 张（主体 / 包装 / 细节 / 版式），'
                    '单张 ≤ 10MB、合计 ≤ 16MB；超过模型参考容量会按提示丢弃并说明。'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (var i = 0; i < _productRefs.length; i++)
                      _productRefCell(i),
                    if (_productRefs.length < _maxProductRefs)
                      _addTile('上传素材', _pickProductRefs),
                  ],
                ),
              ],
            ),
          ),
        ),

        // ---------- 风格参考图 ----------
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('风格参考图', '可选 · 最多 1 张'),
                _tip('只传风格、光影、构图、氛围，不能更换商品主体；再上传会替换本图。'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    if (_styleRef != null)
                      _refTile(_styleRef!,
                          onRemove: () => setState(() => _styleRef = null))
                    else
                      _addTile('上传素材', _pickStyleRef),
                  ],
                ),
              ],
            ),
          ),
        ),

        // ---------- 商品信息 ----------
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('商品信息', ''),
                const SizedBox(height: 8),
                const FieldLabel(text: '商品名称', required: true),
                TextField(
                  controller: _nameCtrl,
                  maxLength: 60,
                  decoration: const InputDecoration(
                    hintText: '例如：便携保温咖啡杯 450ml',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const FieldLabel(text: '参数信息'),
                    const Spacer(),
                    OutlineAction(
                      text: 'AI 帮写',
                      expanded: false,
                      onPressed: () => showSnack(context,
                          'AI 帮写暂未接入，可参考示例填写：品牌型号、规格（容量/尺寸/克重）、'
                          '材质工艺、核心卖点、安全认证、配件清单、画面要求。'),
                    ),
                  ],
                ),
                TextField(
                  controller: _infoCtrl,
                  maxLines: 4,
                  maxLength: 2000,
                  decoration: const InputDecoration(
                    hintText: '选填：品牌型号、规格（容量/尺寸/克重）、材质工艺、'
                        '核心卖点、安全认证、配件清单、画面要求等',
                    counterText: '',
                  ),
                ),
              ],
            ),
          ),
        ),

        // ---------- 参数选择 ----------
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('参数选择', ''),
                const SizedBox(height: 8),
                const FieldLabel(text: '平台'),
                DropdownButtonFormField<String>(
                  initialValue: _platform,
                  decoration: const InputDecoration(),
                  items: [
                    for (final p in _platforms)
                      DropdownMenuItem(
                        value: p,
                        child: Text(p,
                            style: const TextStyle(fontSize: 13),
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) =>
                      setState(() => _platform = v ?? _platforms.first),
                ),
                const FieldLabel(text: '文案语言'),
                DropdownButtonFormField<String>(
                  initialValue: _lang,
                  decoration: const InputDecoration(),
                  items: [
                    for (final l in _languages)
                      DropdownMenuItem(
                        value: l,
                        child: Text(l,
                            style: const TextStyle(fontSize: 13),
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) =>
                      setState(() => _lang = v ?? _languages.first),
                ),
                if (_lang == '自定义…')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextField(
                      controller: _langCtrl,
                      maxLength: 40,
                      decoration: const InputDecoration(
                        hintText: '输入语言名称，例如：Русский / 日本語',
                        counterText: '',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                const FieldLabel(text: '类目'),
                DropdownButtonFormField<String>(
                  initialValue: _category,
                  decoration: const InputDecoration(),
                  items: [
                    for (final c in _categories)
                      DropdownMenuItem(
                        value: c,
                        child: Text(c,
                            style: const TextStyle(fontSize: 13),
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) =>
                      setState(() => _category = v ?? _categories.first),
                ),
                const FieldLabel(text: '比例'),
                ChipsGroup(
                  options: _ratios,
                  value: _ratio,
                  onChanged: (v) => setState(() => _ratio = v),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Expanded(
                      child: Text('主图白底合规',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                    Switch(
                      value: _whiteBg,
                      onChanged: (v) => setState(() => _whiteBg = v),
                    ),
                  ],
                ),
                _tip('开启后主图按纯白 #FFFFFF 背景生成，无文字、水印、边框与道具；'
                    '主图强制 1:1。'),
              ],
            ),
          ),
        ),

        // ---------- 套图结构 ----------
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('套图结构', '可多选 · 点击角标调数量 1-4'),
                const SizedBox(height: 4),
                for (var i = 0; i < _slotSpecs.length; i++) ...[
                  if (i > 0) const Divider(height: 1, color: AppColors.border),
                  _slotRow(i),
                ],
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text('当前共 $_totalCount 张套图',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ),

        // ---------- 生成设置 ----------
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('生成设置', ''),
                const SizedBox(height: 8),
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
                const FieldLabel(text: '清晰度'),
                ChipsGroup(
                  options: _tiers,
                  value: _tier,
                  onChanged: (v) => setState(() => _tier = v),
                ),
                const SizedBox(height: 12),
                _tip(_anchorTip),
              ],
            ),
          ),
        ),

        // ---------- 生成前预览 ----------
        if (_showPreview)
          Card(
            key: _previewKey,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cardTitle('生成前预览', '每张提示词可改'),
                  _tip('已生成 ${_items.length} 条提示词，可逐条修改后确认生成；'
                      '本页不会自动调用接口。'),
                  const SizedBox(height: 10),
                  for (final it in _items) _previewItemCard(it),
                  Row(
                    children: [
                      Expanded(
                        child: GradientActionButton(
                          text: '确认生成整套图片',
                          colors: const [Color(0xFF5299F7), Color(0xFF386DF0)],
                          onPressed: _submitting ? null : _runGeneration,
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlineAction(
                        text: '取消',
                        expanded: false,
                        onPressed:
                            (_running || _started) ? null : _cancelPreview,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

        // ---------- 本页任务（后台队列） ----------
        PageTaskCard(pageType: 'ecommerce', clearedAt: _clearedAt),

        // ---------- 套图结果 ----------
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _cardTitle('套图结果', '$successCount 张'),
                if (_progressText.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_progressText,
                      style: TextStyle(
                          fontSize: 12,
                          color: _runStatusError
                              ? AppColors.danger
                              : AppColors.primary)),
                ],
                if (_runStatus.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(_runStatus,
                            style: TextStyle(
                                fontSize: 12,
                                color: _runStatusError
                                    ? AppColors.danger
                                    : AppColors.ok,
                                fontWeight: FontWeight.w500)),
                      ),
                      if (hasFailures && !_submitting)
                        OutlineAction(
                          text: '重试',
                          expanded: false,
                          onPressed: _retry,
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                if (_items.isEmpty)
                  _tip('生成后按用途分组显示在这里。')
                else
                  for (final s in _slotSpecs) _resultGroup(s),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlineAction(
                        text: '导出清单',
                        onPressed:
                            _items.isEmpty ? null : _exportManifest,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlineAction(
                        text: '新商品',
                        onPressed: _resetAll,
                      ),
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
        if (nameFilled && _totalCount > 0) _onPreview();
      },
    ),
  ],
);
}
}
