import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/api_channel.dart';
import '../providers/app_state.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'home_shell.dart';

/// 模型配置页（原「API 配置」，收进「我的」）：
///
/// 顺序按 松果绘图-模型配置.html 原型 #3：「全局配置」（默认生图模型 /
/// 默认文字模型 / 配置备份）置顶 →「渠道服务」卡列表（＋ 新增）→ 卡内展开编辑
/// （服务信息 / 模型配置分图片·文字两类 tab）→ 底部「保存配置」。
/// 卡片与模型列表一律不显示「默认」字样；默认只在全局两个下拉里体现。
/// 独立二级页（生成记录 / 模型配置 / 系统日志 同款：左上返回）。
class ApiConfigPage extends StatefulWidget {
  const ApiConfigPage({super.key});

  @override
  State<ApiConfigPage> createState() => _ApiConfigPageState();
}

class _ApiConfigPageState extends State<ApiConfigPage> {
  /// 当前展开编辑的渠道 id（一次只展开一张卡，与原型 openEditId 一致）。
  String? _editId;

  /// 编辑区模型类别 tab：image=图片模型 / text=文字模型。
  String _editCat = 'image';

  bool _showKey = false;
  bool _busy = false;

  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _keyCtrl;

  /// 模型别名输入控制器，key = '渠道id|image|模型id' / '渠道id|text|模型id'。
  final Map<String, TextEditingController> _aliasCtrls = {};

  /// 进入编辑时的渠道快照（json），「取消」用于还原。
  String? _snapshot;

  /// 各渠道已保存的密钥（用于「已配置」tag 与编辑预填）。
  final Map<String, String> _keys = {};

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController();
    _urlCtrl = TextEditingController();
    _keyCtrl = TextEditingController();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadKeys());
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    _resetAliasCtrls();
    super.dispose();
  }

  Future<void> _loadKeys() async {
    final app = context.read<AppState>();
    for (final ch in app.channels) {
      _keys[ch.id] = await app.apiKeyFor(ch.id);
    }
    if (mounted) setState(() {});
  }

  void _resetAliasCtrls() {
    for (final c in _aliasCtrls.values) {
      c.dispose();
    }
    _aliasCtrls.clear();
  }

  TextEditingController _aliasCtrl(ApiChannel ch, bool imageCat, AiModel m) {
    final key = '${ch.id}|${imageCat ? 'image' : 'text'}|${m.id}';
    return _aliasCtrls.putIfAbsent(
        key, () => TextEditingController(text: m.alias));
  }

  String _errText(Object e) {
    var msg = e.toString();
    if (msg.startsWith('Exception: ')) msg = msg.substring(11);
    return msg;
  }

  String _stamp() {
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    return '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}';
  }

  // ================= 渠道卡编辑生命周期 =================
  void _startEdit(AppState app, ApiChannel ch) {
    _resetAliasCtrls();
    _snapshot = jsonEncode(ch.toJson());
    _nameCtrl.text = ch.name;
    _urlCtrl.text = ch.baseUrl;
    _keyCtrl.text = _keys[ch.id] ?? '';
    setState(() {
      _editId = ch.id;
      _editCat = 'image';
      _showKey = false;
    });
  }

  void _cancelEdit(AppState app) {
    final id = _editId;
    final snap = _snapshot;
    if (id != null && snap != null) {
      final restored =
          ApiChannel.fromJson(jsonDecode(snap) as Map<String, dynamic>);
      final idx = app.channels.indexWhere((c) => c.id == id);
      if (idx >= 0) app.channels[idx] = restored;
    }
    _resetAliasCtrls();
    setState(() {
      _editId = null;
      _snapshot = null;
    });
  }

  Future<void> _saveCard(AppState app, ApiChannel ch,
      {bool collapse = true}) async {
    final name = _nameCtrl.text.trim();
    final url = _urlCtrl.text.trim();
    if (name.isEmpty) {
      showSnack(context, '请填写服务名称', error: true);
      return;
    }
    if (!url.startsWith('http')) {
      showSnack(context, 'API 地址需以 http(s):// 开头', error: true);
      return;
    }
    for (final m in ch.models) {
      m.alias = _aliasCtrl(ch, true, m).text.trim();
    }
    for (final m in ch.textModels) {
      m.alias = _aliasCtrl(ch, false, m).text.trim();
    }
    final key = _keyCtrl.text.trim();
    await app.updateChannel(ch,
        name: name, baseUrl: url, apiKey: key.isNotEmpty ? key : null);
    _keys[ch.id] = key.isNotEmpty ? key : (_keys[ch.id] ?? '');
    await app.normalizeDefaults();
    if (!mounted) return;
    if (collapse) {
      setState(() {
        _editId = null;
        _snapshot = null;
      });
    }
    showSnack(context, '「$name」配置已保存');
  }

  Future<void> _addChannel(AppState app) async {
    final ctrl = TextEditingController(text: '未命名服务');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新增渠道'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '服务名称，例如：云雾gpt'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null) return;
    final ch = await app.addChannel(
      name: name.isEmpty ? '未命名服务' : name,
      baseUrl: '',
      apiKey: '',
    );
    if (!mounted) return;
    _keys[ch.id] = '';
    _startEdit(app, ch);
  }

  Future<void> _confirmDelete(AppState app, ApiChannel ch) async {
    if (app.channels.length <= 1) {
      showSnack(context, '至少保留一个渠道', error: true);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除渠道'),
        content:
            Text('删除渠道「${ch.name}」？其模型与密钥将一并移除，此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await app.deleteChannel(ch);
    _keys.remove(ch.id);
    if (!mounted) return;
    setState(() {
      _editId = null;
      _snapshot = null;
    });
    showSnack(context, '已删除渠道「${ch.name}」');
  }

  // ================= 检测模型 / 测试连接 =================
  Future<void> _detectModels(AppState app, ApiChannel ch) async {
    final url = _urlCtrl.text.trim();
    final key = _keyCtrl.text.trim().isEmpty
        ? (_keys[ch.id] ?? '')
        : _keyCtrl.text.trim();
    if (!url.startsWith('http')) {
      showSnack(context, '请先填写 API 地址', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final ids = await ApiService().fetchModelIds(url, key);
      final imageIds =
          ids.where(ApiService.isLikelyImageModel).take(100).toList();
      final textIds = ids
          .where((id) => !ApiService.isLikelyImageModel(id))
          .take(100)
          .toList();
      if (!mounted) return;
      if (imageIds.isEmpty && textIds.isEmpty) {
        showSnack(context, '检测到 0 个图片模型、0 个文字模型（未识别到模型，请手动配置）',
            error: true);
      } else {
        setState(() {
          if (imageIds.isNotEmpty) {
            ch.models = [for (final id in imageIds) AiModel(id: id)];
          }
          if (textIds.isNotEmpty) {
            ch.textModels = [for (final id in textIds) AiModel(id: id)];
          }
          _resetAliasCtrls();
        });
        showSnack(context,
            '检测到 ${imageIds.length} 个图片模型、${textIds.length} 个文字模型，可按类别切换纠错');
      }
    } catch (e) {
      if (mounted) showSnack(context, _errText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testConnection(AppState app, ApiChannel ch) async {
    final editing = _editId == ch.id;
    final url = editing ? _urlCtrl.text.trim() : ch.baseUrl;
    final key = editing && _keyCtrl.text.trim().isNotEmpty
        ? _keyCtrl.text.trim()
        : (_keys[ch.id] ?? '');
    if (!url.startsWith('http')) {
      showSnack(context, '请先填写 API 地址', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final ids = await ApiService().fetchModelIds(url, key);
      final image = ids.where(ApiService.isLikelyImageModel).length;
      if (mounted) {
        showSnack(context, '连接成功，共 ${ids.length} 个模型 / $image 个生图模型');
      }
    } catch (e) {
      if (mounted) showSnack(context, _errText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ================= 模型行操作 =================
  void _toggleModel(ApiChannel ch, bool imageCat, AiModel m, bool? v) {
    setState(() => m.enabled = v ?? false);
    app(context).normalizeDefaults();
  }

  void _moveModel(ApiChannel ch, AiModel m, {required bool toImage}) {
    setState(() {
      if (toImage) {
        ch.textModels.remove(m);
        ch.models.add(m);
        _editCat = 'image';
      } else {
        ch.models.remove(m);
        ch.textModels.add(m);
        _editCat = 'text';
      }
    });
    app(context).normalizeDefaults();
  }

  Future<void> _manualAdd(ApiChannel ch, {required bool imageCat}) async {
    final ctrl = TextEditingController();
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(imageCat ? '手动添加图片模型' : '手动添加文字模型'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '模型名（与接口 model 字段一致）'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (id == null || id.isEmpty) return;
    final exists = ch.models.any((m) => m.id == id) ||
        ch.textModels.any((m) => m.id == id);
    if (exists) {
      if (mounted) showSnack(context, '模型「$id」已存在', error: true);
      return;
    }
    setState(() {
      final m = AiModel(id: id);
      if (imageCat) {
        ch.models.add(m);
      } else {
        ch.textModels.add(m);
      }
    });
  }

  AppState app(BuildContext context) => context.read<AppState>();

  // ================= 构建 =================
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Text('模型配置'),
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
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // #3 全局配置置顶，渠道服务在其下方
                  _globalSection(app),
                  const SizedBox(height: 14),
                  _channelHeader(app),
                  const SizedBox(height: 8),
                  if (app.channels.isEmpty)
                    _empty('暂无渠道，点右上「＋ 新增」创建一个渠道服务'),
                  for (final ch in app.channels) ...[
                    _channelCard(app, ch),
                    const SizedBox(height: 10),
                  ],
                ],
              ),
            ),
          ),
          _saveBar(app),
        ],
      ),
    );
  }

  // ---------- 渠道服务标题行 ----------
  Widget _channelHeader(AppState app) {
    return Row(
      children: [
        const Text('渠道服务',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(width: 8),
        _tag('${app.channels.length} 个渠道'),
        const Spacer(),
        _miniButton(
          '＋ 新增',
          primary: true,
          onPressed: _busy ? null : () => _addChannel(app),
        ),
      ],
    );
  }

  // ---------- 渠道卡片 ----------
  Widget _channelCard(AppState app, ApiChannel ch) {
    final editing = _editId == ch.id;
    final keySet = (_keys[ch.id] ?? '').isNotEmpty;
    final configured = ch.configured && keySet;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 概要行
          Row(
            children: [
              Expanded(
                child: Text(
                  ch.name.isEmpty ? '未命名服务' : ch.name,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _miniButton(
                '测试连接',
                onPressed: _busy ? null : () => _testConnection(app, ch),
              ),
              const SizedBox(width: 8),
              _miniButton(
                editing ? '收起' : '编辑',
                onPressed: () => editing ? _cancelEdit(app) : _startEdit(app, ch),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              configured
                  ? _tag('已配置',
                      bg: const Color(0xFFECFDF5), fg: AppColors.ok)
                  : _tag('未配置'),
              _tag('${ch.models.length} 个图片模型 · ${ch.textModels.length} 个文字模型'),
            ],
          ),
          if (editing) ...[
            const SizedBox(height: 12),
            const _DashedLine(),
            const SizedBox(height: 12),
            _editForm(app, ch),
          ],
        ],
      ),
    );
  }

  // ---------- 卡内展开编辑 ----------
  Widget _editForm(AppState app, ApiChannel ch) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FieldLabel(text: '服务名称'),
        TextField(
          controller: _nameCtrl,
          decoration: _inputDecoration('未命名服务'),
        ),
        const SizedBox(height: 12),
        const FieldLabel(text: 'API 地址', required: true),
        TextField(
          controller: _urlCtrl,
          decoration: _inputDecoration('https://api.example.com/v1'),
        ),
        const SizedBox(height: 12),
        const FieldLabel(text: 'API 密钥', required: true),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _keyCtrl,
                obscureText: !_showKey,
                decoration: _inputDecoration('sk-...'),
              ),
            ),
            const SizedBox(width: 8),
            _miniButton(
              _showKey ? '隐藏密钥' : '显示密钥',
              onPressed: () => setState(() => _showKey = !_showKey),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _miniButton(
              '检测模型',
              primary: true,
              onPressed: _busy ? null : () => _detectModels(app, ch),
            ),
            _miniButton(
              '测试连接',
              onPressed: _busy ? null : () => _testConnection(app, ch),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text('模型配置（可多选）',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            _catTab('image', '图片模型 ${ch.models.length}'),
            _catTab('text', '文字模型 ${ch.textModels.length}'),
          ],
        ),
        const SizedBox(height: 8),
        _modelList(app, ch),
        const SizedBox(height: 16),
        Row(
          children: [
            _miniButton(
              '保存',
              primary: true,
              onPressed: _busy ? null : () => _saveCard(app, ch),
            ),
            const SizedBox(width: 8),
            _miniButton('取消', onPressed: () => _cancelEdit(app)),
            const Spacer(),
            _miniButton(
              '删除渠道',
              danger: true,
              onPressed: () => _confirmDelete(app, ch),
            ),
          ],
        ),
      ],
    );
  }

  // ---------- 模型列表（图片 / 文字两个类别 tab） ----------
  Widget _modelList(AppState app, ApiChannel ch) {
    final imageCat = _editCat == 'image';
    final list = imageCat ? ch.models : ch.textModels;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (list.isEmpty)
          _empty(imageCat ? '暂无图片模型，可点「检测模型」或「＋ 手动添加」' : '暂无文字模型，可点「检测模型」或「＋ 手动添加」'),
        for (final m in list) _modelRow(ch, imageCat, m),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => _manualAdd(ch, imageCat: imageCat),
            child: const Text('＋ 手动添加',
                style: TextStyle(fontSize: 12, color: AppColors.primary)),
          ),
        ),
      ],
    );
  }

  Widget _modelRow(ApiChannel ch, bool imageCat, AiModel m) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            height: 32,
            child: Checkbox(
              value: m.enabled,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              onChanged: (v) => _toggleModel(ch, imageCat, m, v),
            ),
          ),
          Expanded(
            child: Text(
              m.id,
              style: const TextStyle(fontSize: 12),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 96,
            height: 34,
            child: TextField(
              controller: _aliasCtrl(ch, imageCat, m),
              style: const TextStyle(fontSize: 12),
              decoration: const InputDecoration(
                hintText: '别名',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              ),
              onChanged: (v) => m.alias = v.trim(),
            ),
          ),
          const SizedBox(width: 2),
          TextButton(
            onPressed: () => _moveModel(ch, m, toImage: !imageCat),
            child: Text(
              imageCat ? '移到文字' : '移到图片',
              style: const TextStyle(fontSize: 12, color: AppColors.primary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _catTab(String cat, String label) {
    final active = _editCat == cat;
    return InkWell(
      onTap: () => setState(() => _editCat = cat),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? AppColors.primary : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
              color: active ? AppColors.primary : AppColors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: active ? Colors.white : AppColors.text,
          ),
        ),
      ),
    );
  }

  // ---------- 全局配置 ----------
  Widget _globalSection(AppState app) {
    final pairs = app.allPairs;
    final tPairs = app.allTextPairs;

    String keyOf(ApiChannel ch, AiModel m) => '${ch.id}|${m.id}';
    String imgVal = '${app.defaultChannelId}|${app.defaultModelId}';
    if (!pairs.any((p) => keyOf(p.$1, p.$2) == imgVal)) {
      imgVal = pairs.isNotEmpty ? keyOf(pairs.first.$1, pairs.first.$2) : '';
    }
    String txtVal = app.defaultTextModel;
    if (!tPairs.any((p) => keyOf(p.$1, p.$2) == txtVal)) {
      txtVal =
          tPairs.isNotEmpty ? keyOf(tPairs.first.$1, tPairs.first.$2) : '';
    }

    String labelOf(ApiChannel ch, AiModel m) =>
        '${ch.name} / ${m.alias.isEmpty ? m.id : m.alias}';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text('全局配置',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              _tag('跨渠道'),
            ],
          ),
          const SizedBox(height: 12),
          _globalRow(
            '默认生图模型',
            pairs.isEmpty
                ? _empty('请先在渠道卡片中勾选至少一个生图模型')
                : _pairDropdown(
                    [for (final p in pairs) (p.$1, p.$2)],
                    imgVal,
                    (v) {
                      final i = v.indexOf('|');
                      app.setDefault(v.substring(0, i), v.substring(i + 1));
                    },
                    labelOf,
                  ),
          ),
          const SizedBox(height: 12),
          _globalRow(
            '默认文字模型',
            tPairs.isEmpty
                ? _empty('请先在渠道卡片中勾选至少一个文字模型')
                : _pairDropdown(
                    [for (final p in tPairs) (p.$1, p.$2)],
                    txtVal,
                    (v) {
                      final i = v.indexOf('|');
                      app.setDefaultText(v.substring(0, i), v.substring(i + 1));
                    },
                    labelOf,
                  ),
          ),
          const SizedBox(height: 16),
          const Text('配置备份',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlineAction(
                  text: '导出配置',
                  expanded: true,
                  onPressed: () => _exportConfig(app),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlineAction(
                  text: '导入配置',
                  expanded: true,
                  onPressed: () => _importConfig(app),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _globalRow(String label, Widget control) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 84,
          child: Text(label,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
        Expanded(child: control),
      ],
    );
  }

  Widget _pairDropdown(
    List<(ApiChannel, AiModel)> pairs,
    String value,
    ValueChanged<String> onChanged,
    String Function(ApiChannel, AiModel) labelOf,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          style: const TextStyle(fontSize: 13, color: AppColors.text),
          items: [
            for (final p in pairs)
              DropdownMenuItem(
                value: '${p.$1.id}|${p.$2.id}',
                child: Text(labelOf(p.$1, p.$2),
                    overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }

  // ---------- 配置备份 ----------
  Future<void> _exportConfig(AppState app) async {
    try {
      final json = await app.exportConfigJson();
      final path = await FilePicker.saveFile(
        dialogTitle: '导出配置',
        fileName: '松果绘图配置-${_stamp()}.json',
        bytes: utf8.encode(json),
      );
      if (path == null) return; // 用户取消
      if (mounted) {
        showSnack(context, '配置已导出（文件含 API 密钥，请妥善保管、请勿外传）');
      }
    } catch (e) {
      if (mounted) showSnack(context, '导出失败：${_errText(e)}', error: true);
    }
  }

  Future<void> _importConfig(AppState app) async {
    try {
      final res = await FilePicker.pickFiles(withData: true);
      if (res == null || res.files.isEmpty) return;
      final f = res.files.first;
      String text;
      if (f.bytes != null) {
        text = utf8.decode(f.bytes!);
      } else if (f.path != null) {
        text = File(f.path!).readAsStringSync();
      } else {
        return;
      }
      final msg = await app.importConfigJson(text);
      await _loadKeys();
      if (mounted) {
        showSnack(context, '$msg。导入文件含 API 密钥，请注意保管');
      }
    } catch (e) {
      if (mounted) {
        showSnack(context, '导入失败：${_errText(e)}', error: true);
      }
    }
  }

  // ---------- 底部保存条 ----------
  Widget _saveBar(AppState app) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: OutlineAction(
        text: '保存配置',
        onPressed: _busy
            ? null
            : () async {
                final ch = app.channels
                    .where((c) => c.id == _editId)
                    .firstOrNull;
                if (ch != null) {
                  await _saveCard(app, ch, collapse: true);
                  if (_editId != null) return; // 校验失败未保存
                }
                await app.normalizeDefaults();
                await app.persistModels();
                if (mounted) showSnack(context, '配置已保存到本机');
              },
      ),
    );
  }

  // ---------- 小组件 ----------
  Widget _tag(String text, {Color bg = const Color(0xFFF3F4F6), Color? fg}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
            fontSize: 11, color: fg ?? AppColors.textSub),
      ),
    );
  }

  Widget _miniButton(
    String text, {
    bool primary = false,
    bool danger = false,
    VoidCallback? onPressed,
  }) {
    final fg = danger
        ? AppColors.danger
        : (primary ? Colors.white : AppColors.primary);
    final bg = primary ? AppColors.primary : Colors.white;
    return SizedBox(
      height: 30,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          disabledForegroundColor: AppColors.textSub,
          side: primary ? null : const BorderSide(color: AppColors.border),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimumSize: Size.zero,
          textStyle: const TextStyle(
              fontSize: 12, fontWeight: FontWeight.w600),
        ),
        child: Text(text),
      ),
    );
  }

  Widget _empty(String text) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(text,
          style: const TextStyle(fontSize: 12, color: AppColors.textSub)),
    );
  }

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: AppColors.primary),
      ),
    );
  }
}

/// 虚线分隔（原型编辑区 border-top dashed 的等价实现）。
class _DashedLine extends StatelessWidget {
  const _DashedLine();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 1,
      width: double.infinity,
      child: CustomPaint(painter: _DashedLinePainter()),
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFD1D5DB)
      ..strokeWidth = 1;
    const dash = 4.0, gap = 4.0;
    double x = 0;
    while (x < size.width) {
      canvas.drawLine(Offset(x, 0), Offset(x + dash, 0), paint);
      x += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
