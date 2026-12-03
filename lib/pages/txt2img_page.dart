import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/gen_record.dart';
import '../providers/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/image_viewer.dart';
import '../widgets/page_task_card.dart';

/// 文生图页
class Txt2ImgPage extends StatefulWidget {
  const Txt2ImgPage({super.key});

  @override
  State<Txt2ImgPage> createState() => _Txt2ImgPageState();
}

class _Txt2ImgPageState extends State<Txt2ImgPage> {
  final _promptCtrl = TextEditingController();
  int _charCount = 0;

  /// 「清除数据」时刻（毫秒）：早于/等于它的派生结果不再显示在本页（#5）。
  int _clearedAt = 0;

  String _ratio = '9:16';
  String _tier = '自动';
  String _detail = '自动';

  /// 本次生成的服务选择（渠道id|模型id），空=跟随全局默认
  String _pair = '';

  static const _ratios = ['2:3', '3:2', '3:4', '4:3', '9:16', '16:9'];
  static const _tiers = ['自动', '1K', '2K', '4K'];
  static const _details = ['自动', '标准', '高清'];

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

  /// 「再次生成」回填：提示词 / 尺寸 / 清晰度 / 细节 / 渠道模型。
  void _applyRegen() {
    final p = ShellNav.regen;
    if (p == null || p.pageType != 'txt2img') return;
    ShellNav.regen = null;
    final pair = p.pair.isNotEmpty && p.pair.contains('|') ? p.pair : '';
    setState(() {
      _promptCtrl.text = p.prompt;
      _ratio = p.ratio;
      _tier = p.tier;
      _detail = p.detail;
      _pair = pair;
    });
    showSnack(context, '已带入上次参数，点「立即生成」再执行');
  }

  Set<String> get _disabledRatios =>
      _tier == '4K' ? {'2:3', '3:2', '3:4', '4:3'} : <String>{};

  /// 清除数据（原型 clearData）：二次确认后清空提示词、参数回默认、本页结果展示
  /// 也清掉；同时把清空时刻持久化、并移除本页后台任务（#1 #6：杀进程重进不再回显）。
  Future<void> _clearAll() async {
    final ok = await confirmDanger(
      context,
      title: '清除数据',
      message: '将清空提示词、画面参数、生成结果与「本页任务」列表，此操作不可恢复。',
      okText: '清除',
    );
    if (!ok || !mounted) return;
    final app = context.read<AppState>();
    final ts = await app.clearPageData('txt2img');
    if (!mounted) return;
    setState(() {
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

  Future<void> _generate() async {
    final app = context.read<AppState>();
    final prompt = _promptCtrl.text.trim();
    if (prompt.isEmpty) {
      showSnack(context, '请填写提示词', error: true);
      return;
    }
    if (prompt.length > 5000) {
      showSnack(context, '提示词最多 5000 字', error: true);
      return;
    }
    if (app.allPairs.isEmpty) {
      showSnack(context, '请先在「模型配置」中配置渠道与模型', error: true);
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

    // 提交后台任务（参数快照），按钮不禁用，可连续提交多单。
    await app.tasks.submit(
      pageType: 'txt2img',
      prompt: prompt,
      params: {
        'mode': 0,
        'feature': 'txt',
        'ratio': ratio,
        'tier': _tier,
        'detail': _detail,
        'channelId': channelId,
        'modelId': modelId,
        'n': 1,
      },
      refPaths: const [],
    );
    if (mounted) showSubmittedDialog(context);
  }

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
    final persisted = app.clearedAtOf('txt2img');
    final clearedAt = persisted > _clearedAt ? persisted : _clearedAt;
    final done = app.tasks
        .tasksFor('txt2img')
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
                              hintText: '描述你想要的画面，例如：一只戴着宇航员头盔的橘猫，在月球上举起望远镜，水彩风格，柔和光线…',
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
                                  context, _promptCtrl, '描述你想要的画面…'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text('支持中英文描述，最多 5000 字，描述越具体画面越精准',
                          style:
                              TextStyle(fontSize: 12, color: AppColors.textSub)),
                    ],
                  ),
                ),
              ),

              // 画面参数（默认收起）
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

              // 生成服务（默认收起）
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
              PageTaskCard(pageType: 'txt2img', clearedAt: clearedAt),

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
