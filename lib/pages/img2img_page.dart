import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/gen_record.dart';
import '../providers/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/image_viewer.dart';
import '../widgets/page_task_card.dart';

/// 图生图页
class Img2ImgPage extends StatefulWidget {
  const Img2ImgPage({super.key});

  @override
  State<Img2ImgPage> createState() => _Img2ImgPageState();
}

class _Img2ImgPageState extends State<Img2ImgPage> {
  final _promptCtrl = TextEditingController();
  final _picker = ImagePicker();
  int _charCount = 0;

  /// 「清除数据」时刻（毫秒）：早于/等于它的派生结果不再显示在本页（#5）。
  int _clearedAt = 0;

  final List<String> _refs = [];

  String _ratio = '9:16';
  String _tier = '自动';
  String _detail = '自动';
  String _pair = '';

  static const _ratios = ['2:3', '3:2', '3:4', '4:3', '9:16', '16:9'];
  static const _tiers = ['自动', '1K', '2K', '4K'];
  static const _details = ['自动', '标准', '高清'];
  static const _maxCount = 10;
  static const _maxSingle = 10 * 1024 * 1024;
  static const _maxTotal = 16 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _promptCtrl.addListener(() {
      setState(() => _charCount = _promptCtrl.text.length);
    });
    // 第 13 轮：「再次生成」回填（生成记录页跳回本页时带入上次参数）。
    ShellNav.tick.addListener(_applyRegen);
  }

  @override
  void dispose() {
    ShellNav.tick.removeListener(_applyRegen);
    _promptCtrl.dispose();
    super.dispose();
  }

  /// 「再次生成」回填：提示词 / 尺寸 / 清晰度 / 细节 / 渠道模型 / 参考图。
  void _applyRegen() {
    final p = ShellNav.regen;
    if (p == null || p.pageType != 'img2img') return;
    ShellNav.regen = null;
    final pair = p.pair.isNotEmpty && p.pair.contains('|') ? p.pair : '';
    setState(() {
      _promptCtrl.text = p.prompt;
      _ratio = p.ratio;
      _tier = p.tier;
      _detail = p.detail;
      _pair = pair;
      if (p.refPaths.isNotEmpty) {
        _refs
          ..clear()
          ..addAll(p.refPaths);
      }
    });
    showSnack(context, '已带入上次参数与参考图，点「立即生成」再执行');
  }

  Set<String> get _disabledRatios =>
      _tier == '4K' ? {'2:3', '3:2', '3:4', '4:3'} : <String>{};

  /// 清除数据（原型 clearData）：二次确认后清参考图+提示词、参数回默认、
  /// 本页结果展示也清掉；同时持久化清空时刻并移除本页任务（#1 #6）。
  Future<void> _clearAll() async {
    final ok = await confirmDanger(
      context,
      title: '清除数据',
      message: '将清空参考图、提示词、画面参数、生成结果与「本页任务」列表，此操作不可恢复。',
      okText: '清除',
    );
    if (!ok || !mounted) return;
    final app = context.read<AppState>();
    final ts = await app.clearPageData('img2img');
    if (!mounted) return;
    setState(() {
      _refs.clear();
      _promptCtrl.clear();
      _ratio = '9:16';
      _tier = '自动';
      _detail = '自动';
      _pair = '';
      _clearedAt = ts;
    });
    if (mounted) showSnack(context, '已清除');
  }

  String _summary() {
    var ratio = _ratio;
    if (_disabledRatios.contains(ratio)) ratio = '9:16';
    return '$ratio · $_tier · $_detail';
  }

  Future<void> _addFrom(ImageSource source) async {
    if (_refs.length >= _maxCount) {
      showSnack(context, '参考图最多 $_maxCount 张', error: true);
      return;
    }
    List<XFile> picked = [];
    if (source == ImageSource.camera) {
      final f = await _picker.pickImage(source: source);
      if (f != null) picked = [f];
    } else {
      picked = await _picker.pickMultiImage();
    }
    for (final f in picked) {
      if (_refs.length >= _maxCount) break;
      final size = await f.length();
      if (size > _maxSingle) {
        if (mounted) {
          showSnack(context, '${f.name} 超过 10MB，已跳过', error: true);
        }
        continue;
      }
      _refs.add(f.path);
    }
    setState(() {});
  }

  void _showAddSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera,
                  color: AppColors.primary),
              title: const Text('拍照'),
              onTap: () {
                Navigator.pop(ctx);
                _addFrom(ImageSource.camera);
              },
            ),
            ListTile(
              leading:
                  const Icon(Icons.photo_library, color: AppColors.primary),
              title: const Text('从相册选择'),
              onTap: () {
                Navigator.pop(ctx);
                _addFrom(ImageSource.gallery);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _generate() async {
    final app = context.read<AppState>();
    final prompt = _promptCtrl.text.trim();
    if (_refs.isEmpty) {
      showSnockError('请添加参考图片');
      return;
    }
    if (prompt.isEmpty) {
      showSnockError('请填写提示词');
      return;
    }
    if (prompt.length > 5000) {
      showSnockError('提示词最多 5000 字');
      return;
    }
    var total = 0;
    for (final p in _refs) {
      total += await File(p).length();
    }
    if (total > _maxTotal) {
      showSnockError('参考图合计超过 16MB');
      return;
    }
    if (app.allPairs.isEmpty) {
      showSnockError('请先在「模型配置」中配置渠道与模型');
      return;
    }

    var ratio = _ratio;
    if (_disabledRatios.contains(ratio)) ratio = '9:16';

    String? channelId;
    String? modelId;
    if (_pair.isNotEmpty && _pair.contains('|')) {
      final parts = _pair.split('|');
      channelId = parts[0];
      modelId = parts[1];
    }

    // 提交后台任务（参数快照+参考图快照），按钮不禁用，可连续提交多单。
    await app.tasks.submit(
      pageType: 'img2img',
      prompt: prompt,
      params: {
        'mode': 1,
        'feature': 'img',
        'ratio': ratio,
        'tier': _tier,
        'detail': _detail,
        'channelId': channelId,
        'modelId': modelId,
        'n': 1,
      },
      refPaths: List.of(_refs),
    );
    if (mounted) showSubmittedDialog(context);
  }

  void showSnockError(String msg) => showSnack(context, msg, error: true);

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

    // 生成结果卡：显示最近完成任务的结果。
    GenerationRecord? result;
    // 清空时刻取「本次操作」与「持久化记录」的较大值（#6：重启后依然生效）。
    final persisted = app.clearedAtOf('img2img');
    final clearedAt = persisted > _clearedAt ? persisted : _clearedAt;
    final done = app.tasks
        .tasksFor('img2img')
        .where((t) => t.status == 'done' && t.recordId != null)
        .firstOrNull;
    if (done != null) {
      result = app.records.where((r) => r.id == done.recordId).firstOrNull;
    }
    // 「清除数据」后本页结果区回到初始态（历史记录不受影响）。
    if (result != null && result.createdAt <= clearedAt) result = null;
    final paths = result?.imagePaths ?? const <String>[];

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              // 参考图片
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const FieldLabel(text: '参考图片（最多 10 张）', required: true),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ..._refs.map((p) => Stack(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.file(File(p),
                                        width: 72,
                                        height: 72,
                                        fit: BoxFit.cover),
                                  ),
                                  Positioned(
                                    top: -6,
                                    right: -6,
                                    child: IconButton(
                                      iconSize: 18,
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(Icons.cancel,
                                          color: AppColors.danger),
                                      onPressed: () =>
                                          setState(() => _refs.remove(p)),
                                    ),
                                  ),
                                ],
                              )),
                          InkWell(
                            onTap: _showAddSheet,
                            child: Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: AppColors.bg,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                    color: AppColors.border,
                                    style: BorderStyle.solid),
                              ),
                              child: const Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.add, color: AppColors.textSub),
                                  Text('添加',
                                      style: TextStyle(
                                          fontSize: 11, color: AppColors.textSub)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text('点击「添加」选择拍照或从相册选取；最多 10 张，单张 ≤ 10MB，合计 ≤ 16MB；支持多选',
                          style:
                              TextStyle(fontSize: 12, color: AppColors.textSub)),
                    ],
                  ),
                ),
              ),

              // 创作描述
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('创作描述',
                          style:
                              TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      Row(
                        children: [
                          const FieldLabel(text: '提示词', required: true),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: () {
                              _promptCtrl.clear();
                              setState(() {});
                            },
                            icon: const Icon(Icons.clear_all, size: 16),
                            label: const Text('清空提示词',
                                style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                      Stack(
                        children: [
                          TextField(
                            controller: _promptCtrl,
                            maxLines: 5,
                            maxLength: 5000,
                            decoration: const InputDecoration(
                              hintText: '描述你想要基于参考图生成的画面，例如：保持人物主体一致，改为水彩风格，柔和光线…',
                              counterText: '',
                            ),
                          ),
                          Positioned(
                            right: 10,
                            bottom: 8,
                            child: Text('$_charCount / 5000',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: _charCount > 5000
                                        ? AppColors.danger
                                        : AppColors.textSub)),
                          ),
                          Positioned(
                            right: 4,
                            top: 4,
                            child: IconButton(
                              tooltip: '放大输入',
                              icon: const Icon(Icons.open_in_full, size: 18),
                              onPressed: () => showPromptExpandDialog(
                                  context, _promptCtrl,
                                  '描述你想要基于参考图生成的画面…'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text('描述越具体，生成效果越贴近预期，最多 5000 字',
                          style:
                              TextStyle(fontSize: 12, color: AppColors.textSub)),
                    ],
                  ),
                ),
              ),

              // 画面参数
              CollapseCard(
                leading: const Text('⚙', style: TextStyle(fontSize: 15)),
                title: '画面参数',
                summary: _summary(),
                children: [
                  const FieldLabel(text: '尺寸'),
                  ChipsGroup(
                    options: _ratios,
                    value: _disabledRatios.contains(_ratio) ? '9:16' : _ratio,
                    disabled: _disabledRatios,
                    onChanged: (v) => setState(() => _ratio = v),
                  ),
                  const FieldLabel(text: '清晰度'),
                  ChipsGroup(
                    options: _tiers,
                    value: _tier,
                    onChanged: (v) => setState(() {
                      _tier = v;
                      if (_disabledRatios.contains(_ratio)) _ratio = '9:16';
                    }),
                  ),
                  if (_tier == '4K')
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text('4K 档位仅支持 16:9 / 9:16',
                          style:
                              TextStyle(fontSize: 12, color: AppColors.danger)),
                    ),
                  const FieldLabel(text: '细节'),
                  ChipsGroup(
                    options: _details,
                    value: _detail,
                    onChanged: (v) => setState(() => _detail = v),
                  ),
                ],
              ),

              // 生成服务
              CollapseCard(
                leading: const Text('🔌', style: TextStyle(fontSize: 15)),
                title: '生成服务',
                summary: '默认：${app.defaultLabel}',
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: selectedPair.isEmpty ? null : selectedPair,
                    decoration: const InputDecoration(),
                    items: pairs
                        .map((p) => DropdownMenuItem(
                              value: '${p.$1.id}|${p.$2.id}',
                              child: Text(
                                '${p.$1.name} / ${p.$2.id}'
                                '${'${p.$1.id}|${p.$2.id}' == '${app.defaultChannelId}|${app.defaultModelId}' ? '（默认）' : ''}',
                                style: const TextStyle(fontSize: 13),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ))
                        .toList(),
                    onChanged: (v) => setState(() => _pair = v ?? ''),
                  ),
                  const SizedBox(height: 6),
                  const Text('本次手动更改只对本次生成生效，不影响全局默认',
                      style:
                          TextStyle(fontSize: 12, color: AppColors.textSub)),
                ],
              ),

              // 本页任务（后台队列）
              PageTaskCard(pageType: 'img2img', clearedAt: clearedAt),

              // 生成结果
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('生成结果',
                          style:
                              TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 10),
                      if (result == null)
                        Container(
                          height: 180,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.bg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text('生成的图片将显示在这里',
                              style: TextStyle(
                                  fontSize: 13, color: AppColors.textSub)),
                        )
                      else if (paths.isNotEmpty &&
                          File(paths.first).existsSync())
                        GestureDetector(
                          onTap: () => showImageViewer(
                              context, paths,
                              index: 0),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(
                              File(paths.first),
                              width: double.infinity,
                              fit: BoxFit.fitWidth,
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      const Text('点击结果图可全屏查看并保存到图册，不会自动保存',
                          style:
                              TextStyle(fontSize: 12, color: AppColors.textSub)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        BottomActionDock(onClear: _clearAll, onGenerate: _generate),
      ],
    );
  }
}
