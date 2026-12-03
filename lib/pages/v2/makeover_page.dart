import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/api_channel.dart';
import '../../models/wardrobe.dart';
import '../../providers/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/image_viewer.dart';
import '../../widgets/page_task_card.dart';

/// 换装写真（按 松果绘图-换装写真.html 第 1 轮改版重做）：
///
/// 步骤化信息架构：① 人物形象（人脸 3:4 槽位）→ ② 穿搭组合（上衣/裤子/鞋子三列
/// 方形槽位）→ ③ 拍摄参考（姿势/场景/光影三列 4:3，姿势走内置白模库）→ ④ 补充描述；
/// 画面参数 / 生成服务折叠卡在下方；「清除数据 / 开始生成」常驻底部操作栏；
/// 点任意槽位统一弹「从相册 / 拍照 / 从服饰库（白模库、场景库、光影库）选」。
/// 参考图按槽位发送顺序拼装，与自动拼装提示词里的「第 N 张图」对应。
class MakeoverPage extends StatefulWidget {
  /// 「管理服饰库 >」「去服饰库添加」入口：切换到换装写真 tab 的服饰库子页。
  final VoidCallback? onManageWardrobe;
  const MakeoverPage({super.key, this.onManageWardrobe});

  @override
  State<MakeoverPage> createState() => _MakeoverPageState();
}

/// 内置精选库条目（场景/光影）。
class LibEntry {
  final String id;
  final String name;
  final String cat;
  final String thumb;
  const LibEntry(this.id, this.name, this.cat, this.thumb);
}

/// 白模库条目（姿势参考）：name/src/gender/posture，src 为 assets/白模/ 下的 webp。
class _PoseEntry {
  final String name;
  final String src;
  final String gender;
  final String posture;
  const _PoseEntry(this.name, this.src, this.gender, this.posture);
}

class _MakeoverPageState extends State<MakeoverPage> {
  /// 自动拼装参考说明（与原型 AUTO_ASSEMBLE_TEXT 完全一致）。
  static const _promptPrefix =
      '以第1张图为人物脸部身份参考，生成的人物须与其保持一致;以第2张图为上衣参考，服装以上衣为准;以第3张图为裤子参考;以第4张图为鞋子参考;以第5张图为姿势参考，仅用于身体动作与镜头角度(如有);以第6张图为场景参考(如有);以第7张图为光影参考(如有)';

  static const _imgHost = 'https://pwimg.0vo.pro/';
  static const _slotOrder = ['face', 'top', 'pants', 'shoes', 'pose', 'scene', 'light'];
  static const _slotCats = {'top': '上衣', 'pants': '裤子', 'shoes': '鞋子'};
  static const _slotLabels = {
    'face': '人脸',
    'top': '上衣',
    'pants': '裤子',
    'shoes': '鞋子',
    'pose': '姿势',
    'scene': '场景',
    'light': '光影',
  };
  static const _maxSingle = 10 * 1024 * 1024;

  /// 品牌渐变（主操作按钮共用）。
  static const _brandGrad = LinearGradient(
    begin: Alignment(-1, -0.4),
    end: Alignment(1, 0.4),
    colors: [Color(0xFF5299F7), Color(0xFF386DF0)],
  );

  /// 画面参数（默认 9:16 / 自动 / 自动）：与文生图/图生图一致（#10）；
  /// 一次生成 1 张，无「数量」项。
  static const _ratios = ['2:3', '3:2', '3:4', '4:3', '9:16', '16:9'];
  static const _tiers = ['自动', '1K', '2K', '4K'];
  static const _details = ['自动', '标准', '高清'];

  /// 内置精选场景库（posewear CC0）。
  static const _sceneLib = [
    LibEntry('E001', '现代客厅（白天）', '室内', 's/t/E001_above.webp'),
    LibEntry('E002', '现代客厅（夜晚）', '室内', 's/t/E002_above.webp'),
    LibEntry('E003', '新中式客厅（白天）', '室内', 's/t/E003_above.webp'),
    LibEntry('E017', '十字路口斑马线（白天）', '城市', 's/t/E017_above.webp'),
    LibEntry('E018', '十字路口斑马线（雨夜）', '城市', 's/t/E018_above.webp'),
    LibEntry('E019', '后巷（夜晚）', '城市', 's/t/E019_above.webp'),
    LibEntry('E029', '林间小路（夏日）', '自然', 's/t/E029_above.webp'),
    LibEntry('E030', '竹林（白天）', '自然', 's/t/E030_above.webp'),
    LibEntry('E031', '樱花林（春日）', '自然', 's/t/E031_above.webp'),
    LibEntry('E048', '四合院（白天）', '历史奇幻', 's/t/E048_above.webp'),
    LibEntry('E049', '江南水乡（白天）', '历史奇幻', 's/t/E049_above.webp'),
    LibEntry('E065', '黑色背景（低调）', '影棚', 's/t/E065_above.webp'),
  ];

  /// 内置精选光影库（Shisei CC0）。
  static const _lightLib = [
    LibEntry('L001', '黎明前蓝调（标准）', '时段', 'l/t/L001_front.webp'),
    LibEntry('L002', '日出侧光（标准）', '时段', 'l/t/L002_front.webp'),
    LibEntry('L003', '上午斜光（标准）', '时段', 'l/t/L003_front.webp'),
    LibEntry('L035', '正面平光（标准）', '人像光位', 'l/t/L035_front.webp'),
    LibEntry('L036', '蝴蝶光（派拉蒙光）（标准）', '人像光位', 'l/t/L036_front.webp'),
    LibEntry('L037', '环形光（标准）', '人像光位', 'l/t/L037_front.webp'),
    LibEntry('L013', '北窗柔光（标准）', '空间', 'l/t/L013_front.webp'),
    LibEntry('L015', '百叶窗条纹光（标准）', '空间', 'l/t/L015_front.webp'),
    LibEntry('L048', '青橙双色（标准）', '特效', 'l/t/L048_front.webp'),
    LibEntry('L051', '丁达尔光束（标准）', '特效', 'l/t/L051_front.webp'),
    LibEntry('L024', '台灯暖光（标准）', '艺术', 'l/t/L024_front.webp'),
    LibEntry('L026', '烛光（标准）', '艺术', 'l/t/L026_front.webp'),
  ];
  static const _libCats = {
    'scene': ['全部', '室内', '城市', '自然', '历史奇幻', '影棚'],
    'light': ['全部', '时段', '人像光位', '空间', '特效', '艺术'],
  };

  /// 内置白模库（assets/白模/ 下 40 张 webp，rootBundle 加载）：
  /// 姿势参考，仅用于身体动作与镜头角度（女 8 坐姿 + 12 站姿，男 8 坐姿 + 12 站姿）。
  static const _poseLib = [
    // 女性 · 坐姿 8
    _PoseEntry('交叠腿', 'assets/白模/女性-坐姿-交叠腿.webp', '女', '坐姿'),
    _PoseEntry('台阶后靠', 'assets/白模/女性-坐姿-台阶后靠.webp', '女', '坐姿'),
    _PoseEntry('抱膝', 'assets/白模/女性-坐姿-抱膝.webp', '女', '坐姿'),
    _PoseEntry('椅前缘侧坐', 'assets/白模/女性-坐姿-椅前缘侧坐.webp', '女', '坐姿'),
    _PoseEntry('椅子正坐', 'assets/白模/女性-坐姿-椅子正坐.webp', '女', '坐姿'),
    _PoseEntry('转体扶椅背', 'assets/白模/女性-坐姿-转体扶椅背.webp', '女', '坐姿'),
    _PoseEntry('长椅通勤', 'assets/白模/女性-坐姿-长椅通勤.webp', '女', '坐姿'),
    _PoseEntry('高脚凳', 'assets/白模/女性-坐姿-高脚凳.webp', '女', '坐姿'),
    // 女性 · 站姿 12
    _PoseEntry('侧身扶腰', 'assets/白模/女性-站姿-侧身扶腰.webp', '女', '站姿'),
    _PoseEntry('四十五度侧身', 'assets/白模/女性-站姿-四十五度侧身.webp', '女', '站姿'),
    _PoseEntry('回望侧身', 'assets/白模/女性-站姿-回望侧身.webp', '女', '站姿'),
    _PoseEntry('弓步走姿', 'assets/白模/女性-站姿-弓步走姿.webp', '女', '站姿'),
    _PoseEntry('拎包', 'assets/白模/女性-站姿-拎包.webp', '女', '站姿'),
    _PoseEntry('插袋敞衣', 'assets/白模/女性-站姿-插袋敞衣.webp', '女', '站姿'),
    _PoseEntry('整理头发', 'assets/白模/女性-站姿-整理头发.webp', '女', '站姿'),
    _PoseEntry('整理衣摆', 'assets/白模/女性-站姿-整理衣摆.webp', '女', '站姿'),
    _PoseEntry('正面站立', 'assets/白模/女性-站姿-正面站立.webp', '女', '站姿'),
    _PoseEntry('点地前倾', 'assets/白模/女性-站姿-点地前倾.webp', '女', '站姿'),
    _PoseEntry('背后握手', 'assets/白模/女性-站姿-背后握手.webp', '女', '站姿'),
    _PoseEntry('靠墙', 'assets/白模/女性-站姿-靠墙.webp', '女', '站姿'),
    // 男性 · 坐姿 8
    _PoseEntry('交叠腿', 'assets/白模/男性-坐姿-交叠腿.webp', '男', '坐姿'),
    _PoseEntry('台阶后靠', 'assets/白模/男性-坐姿-台阶后靠.webp', '男', '坐姿'),
    _PoseEntry('抱膝', 'assets/白模/男性-坐姿-抱膝.webp', '男', '坐姿'),
    _PoseEntry('椅前缘侧坐', 'assets/白模/男性-坐姿-椅前缘侧坐.webp', '男', '坐姿'),
    _PoseEntry('椅子正坐', 'assets/白模/男性-坐姿-椅子正坐.webp', '男', '坐姿'),
    _PoseEntry('转体扶椅背', 'assets/白模/男性-坐姿-转体扶椅背.webp', '男', '坐姿'),
    _PoseEntry('长椅通勤', 'assets/白模/男性-坐姿-长椅通勤.webp', '男', '坐姿'),
    _PoseEntry('高脚凳', 'assets/白模/男性-坐姿-高脚凳.webp', '男', '坐姿'),
    // 男性 · 站姿 12
    _PoseEntry('侧身扶腰', 'assets/白模/男性-站姿-侧身扶腰.webp', '男', '站姿'),
    _PoseEntry('四十五度侧身', 'assets/白模/男性-站姿-四十五度侧身.webp', '男', '站姿'),
    _PoseEntry('回望侧身', 'assets/白模/男性-站姿-回望侧身.webp', '男', '站姿'),
    _PoseEntry('弓步走姿', 'assets/白模/男性-站姿-弓步走姿.webp', '男', '站姿'),
    _PoseEntry('拎包', 'assets/白模/男性-站姿-拎包.webp', '男', '站姿'),
    _PoseEntry('插袋敞衣', 'assets/白模/男性-站姿-插袋敞衣.webp', '男', '站姿'),
    _PoseEntry('整理头发', 'assets/白模/男性-站姿-整理头发.webp', '男', '站姿'),
    _PoseEntry('整理衣摆', 'assets/白模/男性-站姿-整理衣摆.webp', '男', '站姿'),
    _PoseEntry('正面站立', 'assets/白模/男性-站姿-正面站立.webp', '男', '站姿'),
    _PoseEntry('点地前倾', 'assets/白模/男性-站姿-点地前倾.webp', '男', '站姿'),
    _PoseEntry('背后握手', 'assets/白模/男性-站姿-背后握手.webp', '男', '站姿'),
    _PoseEntry('靠墙', 'assets/白模/男性-站姿-靠墙.webp', '男', '站姿'),
  ];

  final _picker = ImagePicker();
  final Map<String, String?> _slots = {
    for (final k in _slotOrder) k: null,
  };
  final Map<String, String> _slotNames = {
    for (final k in _slotOrder) k: '',
  };

  final _promptCtrl = TextEditingController();
  bool _autoAssemble = true;
  String _ratio = '9:16';
  String _tier = '自动';
  String _detail = '自动';
  String _pair = ''; // '渠道id|模型id'，空 = 跟随默认
  String _refSummary = '';

  /// 「清除数据」时刻（毫秒，本次会话内即时生效；持久值见 AppState.pageCleared）。
  int _clearedAt = 0;

  @override
  void initState() {
    super.initState();
    // 页面打开默认勾选 + 默认预填自动拼装参考说明（与原型 onAutoAssembleToggle 初始调用一致）
    _promptCtrl.text = _promptPrefix;
    // 第 13 轮：「再次生成」回填（生成记录页跳回本页时带入上次参数）。
    ShellNav.tick.addListener(_applyRegen);
  }

  @override
  void dispose() {
    ShellNav.tick.removeListener(_applyRegen);
    _promptCtrl.dispose();
    super.dispose();
  }

  /// 「再次生成」回填：提示词 / 尺寸 / 清晰度 / 细节 / 渠道模型；
  /// 参考图按槽位顺序回填（refPaths 为空时槽位图需重新选择）。
  void _applyRegen() {
    final p = ShellNav.regen;
    if (p == null || p.pageType != 'makeover') return;
    ShellNav.regen = null;
    final pair = p.pair.isNotEmpty && p.pair.contains('|') ? p.pair : '';
    final hasRefs = p.refPaths.isNotEmpty;
    setState(() {
      _promptCtrl.text = p.prompt;
      _ratio = p.ratio;
      _tier = p.tier;
      _detail = p.detail;
      _pair = pair;
      if (hasRefs) {
        // 第 12 轮：优先按槽位键归位（空槽位不再错位）；旧记录无槽位键时按槽位顺序兜底。
        if (p.refSlotKeys.isNotEmpty) {
          for (var i = 0;
              i < p.refSlotKeys.length && i < p.refPaths.length;
              i++) {
            _slots[p.refSlotKeys[i]] = p.refPaths[i];
          }
        } else {
          for (var i = 0; i < p.refPaths.length && i < _slotOrder.length; i++) {
            _slots[_slotOrder[i]] = p.refPaths[i];
          }
        }
      }
    });
    showSnack(context, hasRefs
        ? '已带入上次参数与参考图，点「立即生成」再执行'
        : '已带入上次参数，点「立即生成」再执行');
  }

  /// 生成以输入框实际内容为准（与原型 finalPrompt 一致，所见即所得）。
  String get _finalPrompt => _promptCtrl.text;

  /// 槽位发送序号（第 N 张）：按 _slotOrder 中已上传槽位排位；未上传槽位返回按现有已传推算的下一位置（与原型 slotSendIndex 一致）。
  int _slotSendIndex(String key) {
    var n = 0, res = 1;
    for (final k in _slotOrder) {
      if (_slots[k] != null) n++;
      if (k == key) res = _slots[key] != null ? n : n + 1;
    }
    return res;
  }

  /// 4K 档位仅支持 16:9 / 9:16（与文生图/图生图一致）。
  Set<String> get _disabledRatios =>
      _tier == '4K' ? {'2:3', '3:2', '3:4', '4:3'} : <String>{};

  String _summary() {
    var ratio = _ratio;
    if (_disabledRatios.contains(ratio)) ratio = '9:16';
    return '$ratio · $_tier · $_detail';
  }

  /// 当前「渠道 / 模型」：显式选择 > 默认对 > 第一对。
  (ApiChannel, AiModel)? _selectedPair(AppState app) {
    for (final (c, m) in app.allPairs) {
      if ('${c.id}|${m.id}' == _pair) return (c, m);
    }
    for (final (c, m) in app.allPairs) {
      if (c.id == app.defaultChannelId && m.id == app.defaultModelId) {
        return (c, m);
      }
    }
    return app.allPairs.isEmpty ? null : app.allPairs.first;
  }

  // ---------- 图片选择 ----------
  Future<void> _pickImage(String key, ImageSource source) async {
    try {
      final XFile? f = source == ImageSource.camera
          ? await _picker.pickImage(
              source: source,
              preferredCameraDevice: key == 'face'
                  ? CameraDevice.front
                  : CameraDevice.rear,
            )
          : await _picker.pickImage(source: ImageSource.gallery);
      if (f == null) return;
      final len = await f.length();
      if (len > _maxSingle) {
        if (!mounted) return;
        showSnack(context, '单张图片不能超过 10MB', error: true);
        return;
      }
      setState(() {
        _slots[key] = f.path;
        _slotNames[key] = _slotCats.containsKey(key) ? '未命名服饰' : '';
      });
    } catch (e) {
      if (!mounted) return;
      showSnack(context, '$e', error: true);
    }
  }

  void _clearSlot(String key) {
    setState(() {
      _slots[key] = null;
      _slotNames[key] = '';
    });
  }

  // ---------- 服饰库弹层 ----------
  Future<void> _openWardrobeSheet(String key) async {
    final app = context.read<AppState>();
    String colorFilter = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final cat = _slotCats[key]!;
          final items = app.wardrobe
              .where((it) =>
                  it.cat == cat &&
                  (colorFilter.isEmpty || it.colors.contains(colorFilter)))
              .toList();
          return ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.78),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _sheetHead(ctx, '从服饰库选择'),
                // 筛选区固定（不随内容滚动）：品类标签 + 颜色筛选。
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Column(
                    children: [
                      _fixedChipRow(cat),
                      const SizedBox(height: 6),
                      _colorFilterRow(colorFilter,
                          (v) => setSheetState(() => colorFilter = v)),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      if (items.isEmpty)
                        _sheetEmpty(ctx, key)
                      else
                        _wardrobeGrid(ctx, items, key),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _sheetHead(BuildContext ctx, String title) => Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            Text(title,
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700)),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.close, size: 18, color: AppColors.textSub),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
      );

  Widget _fixedChipRow(String cat) => Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Text(cat,
                style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.primary,
                    fontWeight: FontWeight.w600)),
          ),
        ],
      );

  Widget _colorFilterRow(String value, ValueChanged<String> onChanged) {
    return SizedBox(
      height: 30,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onChanged(''),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: value.isEmpty
                    ? AppColors.primaryLight
                    : const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: value.isEmpty
                        ? const Color(0xFFBFDBFE)
                        : Colors.transparent),
              ),
              child: Text('不限',
                  style: TextStyle(
                      fontSize: 12,
                      color:
                          value.isEmpty ? AppColors.primary : AppColors.textSub,
                      fontWeight:
                          value.isEmpty ? FontWeight.w600 : FontWeight.w400)),
            ),
          ),
          const SizedBox(width: 10),
          for (final c in kWardrobeColors)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: _colorDot(c, value == c.name, () {
                onChanged(value == c.name ? '' : c.name);
              }),
            ),
        ],
      ),
    );
  }

  Widget _colorDot(WardrobeColor c, bool active, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: Color(c.hex),
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.border),
            boxShadow: active
                ? [
                    const BoxShadow(
                        color: AppColors.primary,
                        spreadRadius: 2,
                        blurRadius: 0)
                  ]
                : null,
          ),
        ),
      );

  Widget _sheetEmpty(BuildContext ctx, String key) {
    final cat = _slotCats[key]!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        children: [
          Text('还没有$cat，去服饰库添加',
              style:
                  const TextStyle(fontSize: 13, color: AppColors.textSub)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _miniBtn('去服饰库添加', primary: true, onPressed: () {
                  Navigator.pop(ctx);
                  widget.onManageWardrobe?.call();
                }),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniBtn('改为直接上传', onPressed: () {
                  Navigator.pop(ctx);
                  _pickImage(key, ImageSource.gallery);
                }),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _wardrobeGrid(
      BuildContext ctx, List<WardrobeItem> items, String key) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 0.72,
      children: [
        for (final it in items)
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              final img = it.img;
              if (img.isEmpty || !File(img).existsSync()) {
                showSnack(ctx, '该服饰没有可用照片，请先编辑补充', error: true);
                return;
              }
              Navigator.pop(ctx);
              setState(() {
                _slots[key] = img;
                _slotNames[key] = it.displayName;
              });
              showSnack(context, '已选择「${it.displayName}」');
            },
            child: _wardrobeCard(it),
          ),
      ],
    );
  }

  Widget _wardrobeCard(WardrobeItem it) => Container(
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _thumb(it),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(it.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF374151),
                          fontWeight: FontWeight.w500)),
                  const SizedBox(height: 5),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(it.cat,
                        style: const TextStyle(
                            fontSize: 10, color: AppColors.textSub)),
                  ),
                  const SizedBox(height: 6),
                  _colorDots(it.colors),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _thumb(WardrobeItem it) {
    if (it.img.isNotEmpty && File(it.img).existsSync()) {
      return AspectRatio(
        aspectRatio: 1,
        child: Image.file(File(it.img), fit: BoxFit.cover),
      );
    }
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: wardrobeGradColors(it.colors),
          ),
        ),
      ),
    );
  }

  /// 色点行：≤3 个、1.5px 白描边（名称保持入库原样，色点只是补充）。
  Widget _colorDots(List<String> colors) => Row(
        children: [
          for (final n in colors.take(3))
            Container(
              width: 10,
              height: 10,
              margin: const EdgeInsets.only(right: 4),
              decoration: BoxDecoration(
                color: wardrobeColorOf(n),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
                boxShadow: const [
                  BoxShadow(color: AppColors.border, spreadRadius: 1)
                ],
              ),
            ),
        ],
      );

  // ---------- 场景库 / 光影库弹层 ----------
  Future<void> _openLibSheet(String kind) async {
    String libCat = '全部';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final list = kind == 'scene' ? _sceneLib : _lightLib;
          final cats = _libCats[kind]!;
          return ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.78),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _sheetHead(
                    ctx, kind == 'scene' ? '从场景库选择' : '从光影库选择'),
                // 分类筛选行固定（不随内容滚动）。
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: SizedBox(
                    height: 30,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final c in cats)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: _filterChip(c, libCat == c,
                                () => setSheetState(() => libCat = c)),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  // 网格占满剩余高度并支持上下滑动查看全部（同白模库弹层）。
                  child: GridView.count(
                    crossAxisCount: 2,
                    physics: const AlwaysScrollableScrollPhysics(),
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.72,
                    children: [
                      for (final e in list)
                        if (libCat == '全部' || e.cat == libCat)
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              Navigator.pop(ctx);
                              _pickFromLib(kind, e);
                            },
                            child: _libCard(e),
                          ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Text('精选自 CC0 图库（posewear / Shisei），可自由商用',
                      style:
                          TextStyle(fontSize: 12, color: AppColors.textSub)),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _filterChip(String text, bool active, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: active ? AppColors.primaryLight : const Color(0xFFF3F4F6),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
                color:
                    active ? const Color(0xFFBFDBFE) : Colors.transparent),
          ),
          child: Text(text,
              style: TextStyle(
                  fontSize: 12,
                  color: active ? AppColors.primary : AppColors.textSub,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400)),
        ),
      );

  Widget _libCard(LibEntry e) => Container(
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                // 加载失败降级为渐变占位
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFCBD5E1), Color(0xFFE2E8F0)],
                  ),
                ),
                child: Image.network(
                  '$_imgHost${e.thumb}',
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.expand(),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF374151),
                          fontWeight: FontWeight.w500)),
                  const SizedBox(height: 5),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(e.cat,
                        style: const TextStyle(
                            fontSize: 10, color: AppColors.textSub)),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  /// 选中场景/光影：缩略图下载为本地参考图（生成按本地文件发送）。
  Future<void> _pickFromLib(String kind, LibEntry e) async {
    final app = context.read<AppState>();
    try {
      final dir = await app.storage.libDirPath();
      final dot = e.thumb.lastIndexOf('.');
      final ext = dot >= 0 ? e.thumb.substring(dot) : '.webp';
      final path = '$dir${Platform.pathSeparator}${e.id}$ext';
      final f = File(path);
      if (!f.existsSync() || await f.length() == 0) {
        await app.api.fetchAsset('$_imgHost${e.thumb}', path);
      }
      if (!mounted) return;
      setState(() {
        _slots[kind] = path;
        _slotNames[kind] = e.name;
      });
      showSnack(context, '已选择「${e.name}」（${_slotSendIndex(kind)} 号参考）');
    } catch (_) {
      if (!mounted) return;
      showSnack(context, '缩略图下载失败，请改用拍照/相册上传', error: true);
    }
  }

  // ---------- 白模库弹层（姿势参考） ----------
  Future<void> _openPoseLibSheet() async {
    String gender = '全部性别';
    String posture = '全部姿态';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final list = _poseLib
              .where((e) =>
                  (gender == '全部性别' || e.gender == gender) &&
                  (posture == '全部姿态' || e.posture == posture))
              .toList();
          return ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.78),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _sheetHead(ctx, '从白模库选择'),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Column(
                    children: [
                      _filterRow(['全部性别', '女', '男'], gender,
                          (v) => setSheetState(() => gender = v)),
                      const SizedBox(height: 6),
                      _filterRow(['全部姿态', '站姿', '坐姿'], posture,
                          (v) => setSheetState(() => posture = v)),
                    ],
                  ),
                ),
                Flexible(
                  child: list.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 18),
                          child: Text('没有符合条件的姿势',
                              style: TextStyle(
                                  fontSize: 13, color: AppColors.textSub)),
                        )
                      : GridView.count(
                          // 第 13 轮修复：去掉 shrinkWrap/NeverScrollable，
                          // 让网格占满剩余高度并支持上下滑动查看全部白模。
                          crossAxisCount: 2,
                          physics: const AlwaysScrollableScrollPhysics(),
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.72,
                          children: [
                            for (final e in list) _poseCard(e, ctx),
                          ],
                        ),
                ),
                const SizedBox(height: 8),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Text('白模仅用于身体动作与镜头角度参考',
                      style:
                          TextStyle(fontSize: 12, color: AppColors.textSub)),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (mounted) setState(() {});
  }

  /// 筛选行（性别 / 姿态）：横向 chip 排。
  Widget _filterRow(
      List<String> options, String value, ValueChanged<String> onChanged) {
    return SizedBox(
      height: 30,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final o in options)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _filterChip(o, value == o, () => onChanged(o)),
            ),
        ],
      ),
    );
  }

  /// 白模库卡片：缩略图（Image.asset）+ 右下角放大预览按钮 + 名称 + 性别·姿态。
  /// 点卡片选中姿势槽位；点右下角放大按钮仅全屏预览（#4）。
  Widget _poseCard(_PoseEntry e, BuildContext ctx) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () async {
        Navigator.pop(ctx);
        final app = context.read<AppState>();
        try {
          // 内置白模资产落盘为本地文件（生成任务按文件路径快照发送）
          final dir = await app.storage.libDirPath();
          final path = '$dir${Platform.pathSeparator}${e.name}.webp';
          final f = File(path);
          if (!f.existsSync() || await f.length() == 0) {
            final data = await rootBundle.load(e.src);
            await f.writeAsBytes(data.buffer.asUint8List());
          }
          if (!mounted) return;
          setState(() {
            _slots['pose'] = path;
            _slotNames['pose'] = e.name;
          });
          showSnack(context, '已选择「${e.name}」');
        } catch (_) {
          if (!mounted) return;
          showSnack(context, '姿势图加载失败，请重试', error: true);
        }
      },
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.asset(
                    e.src,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const ColoredBox(
                        color: Color(0xFFE2E8F0), child: SizedBox.expand()),
                  ),
                  // 右下角放大预览按钮（纯预览，点图关闭）
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: GestureDetector(
                      onTap: () => showImageViewer(
                          context, [e.src], index: 0, previewOnly: true),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.45),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.center_focus_strong,
                            size: 15, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF374151),
                          fontWeight: FontWeight.w500)),
                  const SizedBox(height: 5),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text('${e.gender}·${e.posture}',
                        style: const TextStyle(
                            fontSize: 10, color: AppColors.textSub)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- 生成 ----------
  String _buildRefSummary() {
    final refs = <String>[];
    for (final key in _slotOrder) {
      if (_slots[key] == null) continue;
      final name = _slotNames[key] ?? '';
      final label = _slotCats.containsKey(key) ? '未命名服饰' : _slotLabels[key]!;
      refs.add('${_slotSendIndex(key)} ${name.isEmpty ? label : name}');
    }
    return refs.join(' · ');
  }

  Future<void> _generate() async {
    if (_slots['face'] == null) {
      showSnack(context, '请先上传人脸照片', error: true);
      return;
    }
    if (_slots['top'] == null) {
      showSnack(context, '请先选择或上传上衣图', error: true);
      return;
    }
    if (_slots['pants'] == null) {
      showSnack(context, '请先选择或上传裤子图', error: true);
      return;
    }
    final app = context.read<AppState>();
    if (app.allPairs.isEmpty) {
      showSnack(context, '请先在「模型配置」中配置渠道与模型', error: true);
      return;
    }
    final pair = _selectedPair(app);
    // 参考图按槽位发送顺序收集（_slotSendIndex 与列表顺序一致），
    // 任务服务会把文件复制进任务目录形成快照，不受「清除数据」影响。
    final refs = <String>[
      for (final key in _slotOrder)
        if (_slots[key] != null) _slots[key]!,
    ];
    await app.tasks.submit(
      pageType: 'makeover',
      prompt: _finalPrompt,
      params: {
        'mode': 1,
        'feature': 'makeover',
        'ratio': _disabledRatios.contains(_ratio) ? '9:16' : _ratio,
        'tier': _tier,
        'detail': _detail,
        // 一次生成 1 张，不传 n（#10）
        'channelId': pair?.$1.id,
        'modelId': pair?.$2.id,
        // 第 12 轮：记录槽位键，避免「再次生成」按顺序回填时空槽位错位
        'refSlotKeys': [
          for (final key in _slotOrder)
            if (_slots[key] != null) key,
        ],
      },
      refPaths: refs,
    );
    if (!mounted) return;
    setState(() => _refSummary = _buildRefSummary());
    showSubmittedDialog(context);
  }

  /// 清除数据（原型 clearData）：二次确认后清空全部槽位与提示词并恢复默认参数；
  /// 同时移除本页后台任务、持久化清空时刻（#1 #6：杀进程重进不再回显）。
  Future<void> _clearAll() async {
    final ok = await confirmDanger(
      context,
      title: '清除数据',
      message: '将清空人脸 / 服饰 / 场景 / 光影等全部参考图、提示词、画面参数、生成结果与「本页任务」列表，此操作不可恢复。',
      okText: '清除',
    );
    if (!ok || !mounted) return;
    final app = context.read<AppState>();
    final ts = await app.clearPageData('makeover');
    if (!mounted) return;
    setState(() {
      for (final key in _slotOrder) {
        _slots[key] = null;
        _slotNames[key] = '';
      }
      _autoAssemble = true;
      _promptCtrl.text = _promptPrefix;
      _ratio = '9:16';
      _tier = '自动';
      _detail = '自动';
      _refSummary = '';
      _clearedAt = ts;
    });
    if (mounted) showSnack(context, '已清除');
  }

  // ================= UI =================
  /// 白色圆角块（原型 .block：圆角 14、外距 10/12、轻阴影）。
  Widget _block(Widget child) => Container(
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0D142346),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: child,
      );

  /// 区块标题行：标题 + 需求标签 +（右侧额外信息/入口）。
  Widget _blockHead({
    required String title,
    String? tag,
    Widget? trailing,
  }) {
    return Row(
      children: [
        Text(title,
            style:
                const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        if (tag != null) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF4FF),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(tag,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF2F6EEA))),
            ),
          ),
        ],
        const Spacer(),
        ?trailing,
      ],
    );
  }

  /// 槽位标签胶囊：label 在左、note 胶囊在右（间距 4px）；
  /// note 为「必选」时红底白字，其余（选填 / 默认姿势 / 自动构景 / 默认布光）灰底深灰字。
  Widget _caption(String label, String note) {
    final required = note == '必选';
    return Row(
      children: [
        Text(label,
            style: const TextStyle(fontSize: 12, color: Color(0xFF5B6474))),
        const SizedBox(width: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: required ? const Color(0xFFF04444) : const Color(0xFFF2F4F8),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(note,
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: required ? Colors.white : const Color(0xFF4B5563))),
        ),
      ],
    );
  }

  /// 槽位格子：空态虚线 + 「＋」；有图显示缩略图 / 名称 / 删除。
  Widget _slotTile(String key) {
    final path = _slots[key];
    final name = _slotNames[key] ?? '';
    final filled = path != null;
    return GestureDetector(
      onTap: () => _openUploadSheet(key),
      child: Stack(
        children: [
          if (!filled)
            Positioned.fill(
              child: CustomPaint(
                painter: _DashedRectPainter(radius: 11),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('＋',
                          style: TextStyle(
                              fontSize: 20, color: Color(0xFF9FBCF0))),
                      const SizedBox(height: 2),
                      Text(key == 'face' ? '上传人脸' : '添加',
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFFA6AEBC))),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: Image.file(File(path), fit: BoxFit.cover),
              ),
            ),
            if (name.isNotEmpty)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ClipRRect(
                  borderRadius:
                      const BorderRadius.vertical(bottom: Radius.circular(11)),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x00111827), Color(0xB8111827)],
                      ),
                    ),
                    child: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 10, color: Colors.white)),
                  ),
                ),
              ),
            Positioned(
              top: 4,
              right: 4,
              child: GestureDetector(
                onTap: () => _clearSlot(key),
                child: Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withValues(alpha: 0.18),
                          blurRadius: 6,
                          offset: const Offset(0, 2)),
                    ],
                  ),
                  child: const Icon(Icons.close,
                      size: 12, color: Color(0xFF8D95A4)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bullet(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              margin: const EdgeInsets.only(top: 5),
              width: 5,
              height: 5,
              decoration: const BoxDecoration(
                color: Color(0xFFC3CCDB),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(text,
                  style: const TextStyle(
                      fontSize: 12, height: 1.45, color: Color(0xFF8A92A1))),
            ),
          ],
        ),
      );

  Widget _personBlock() {
    return _block(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _blockHead(
            title: '人物形象',
            tag: '必填',
          ),
          const SizedBox(height: 12),
          Column(
            children: [
              Align(
                alignment: Alignment.center,
                child: _caption('人脸', '必选'),
              ),
              const SizedBox(height: 6),
              // 人脸槽位：3:4、限宽 150、居中（#8：去重复入口后的唯一上传入口）。
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: AspectRatio(
                    aspectRatio: 3 / 4,
                    child: _slotTile('face'),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text('上传一张清晰的正脸照',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                      color: Color(0xFF3B4453))),
              const SizedBox(height: 8),
              _bullet('正脸、五官完整、无遮挡'),
              _bullet('单人照，避免合影与远景'),
              _bullet('光线均匀，避免逆光与重滤镜'),
              const SizedBox(height: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF8ED),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: const Color(0xFFFBE3BF)),
                ),
                child: const Text(
                  '人脸照片仅保存在本机；点击生成时会随请求发送至所选 API 服务，请知悉。',
                  style: TextStyle(
                      fontSize: 11, height: 1.6, color: Color(0xFFB45309)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _outfitBlock() {
    final n = ['top', 'pants', 'shoes'].where((k) => _slots[k] != null).length;
    return _block(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _blockHead(
            title: '穿搭组合',
            tag: '上衣·裤子必选',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$n/3',
                    style: const TextStyle(
                        fontSize: 11, color: AppColors.textSub)),
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: () => widget.onManageWardrobe?.call(),
                  child: const Text('管理服饰库 ›',
                      style: TextStyle(
                          fontSize: 12, color: AppColors.primary)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _caption('上衣', '必选'),
                    const SizedBox(height: 6),
                    AspectRatio(aspectRatio: 1, child: _slotTile('top')),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _caption('裤子', '必选'),
                    const SizedBox(height: 6),
                    AspectRatio(aspectRatio: 1, child: _slotTile('pants')),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _caption('鞋子', '选填'),
                    const SizedBox(height: 6),
                    AspectRatio(aspectRatio: 1, child: _slotTile('shoes')),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            '点缩略图可「相册 / 拍照 / 服饰库」替换；鞋子选填',
            style: TextStyle(fontSize: 11, height: 1.6, color: Color(0xFF9AA3B2)),
          ),
        ],
      ),
    );
  }

  /// 拍摄参考（#2）：姿势 / 场景 / 光影三列 4:3；姿势走内置白模库。
  Widget _shootBlock() {
    final n = ['pose', 'scene', 'light'].where((k) => _slots[k] != null).length;
    return _block(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _blockHead(
            title: '拍摄参考',
            tag: '选填',
            trailing: Text('$n/3',
                style:
                    const TextStyle(fontSize: 11, color: AppColors.textSub)),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _caption('姿势', '默认姿势'),
                    const SizedBox(height: 6),
                    AspectRatio(aspectRatio: 4 / 3, child: _slotTile('pose')),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _caption('场景', '自动构景'),
                    const SizedBox(height: 6),
                    AspectRatio(aspectRatio: 4 / 3, child: _slotTile('scene')),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _caption('光影', '默认布光'),
                    const SizedBox(height: 6),
                    AspectRatio(aspectRatio: 4 / 3, child: _slotTile('light')),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            '姿势不选则使用默认姿势；场景 / 光影不选则自动构景 / 默认布光；可从内置白模库、场景库、光影库快速套用。',
            style: TextStyle(fontSize: 11, height: 1.6, color: Color(0xFF9AA3B2)),
          ),
        ],
      ),
    );
  }

  Widget _promptBlock() {
    final len = _promptCtrl.text.length;
    return _block(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _blockHead(title: '补充描述', tag: '选填'),
          const SizedBox(height: 10),
          Row(
            children: [
              const Expanded(
                child: Text('自动拼装参考图说明',
                    style: TextStyle(fontSize: 13, color: Color(0xFF4B5563))),
              ),
              Switch(
                value: _autoAssemble,
                onChanged: (v) => setState(() {
                  _autoAssemble = v;
                  _promptCtrl.text = v ? _promptPrefix : '';
                }),
              ),
            ],
          ),
          Stack(
            children: [
              TextField(
                controller: _promptCtrl,
                maxLength: 5000,
                maxLines: 5,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: '补充动作、表情、氛围、构图等要求',
                  counterText: '',
                  contentPadding:
                      EdgeInsets.fromLTRB(12, 11, 44, 11),
                ),
              ),
              Positioned(
                right: 6,
                top: 6,
                child: IconButton(
                  tooltip: '放大输入',
                  icon: const Icon(Icons.open_in_full, size: 17),
                  color: AppColors.primary,
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFEEF4FF),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    minimumSize: const Size(26, 26),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: () => showPromptExpandDialog(context, _promptCtrl,
                      '补充动作、表情、氛围、构图等要求'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(
                child: Text(
                  '勾选后按槽位顺序自动写入参考说明，可自行改写；生成以此处内容为准。',
                  style: TextStyle(
                      fontSize: 11, height: 1.6, color: Color(0xFF9AA3B2)),
                ),
              ),
              const SizedBox(width: 10),
              Text('$len/5000',
                  style: const TextStyle(
                      fontSize: 11, color: Color(0xFFA6AEBC))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _paramsCard() => CollapseCard(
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
                  style: TextStyle(fontSize: 12, color: AppColors.danger)),
            ),
          const FieldLabel(text: '细节'),
          ChipsGroup(
            options: _details,
            value: _detail,
            onChanged: (v) => setState(() => _detail = v),
          ),
        ],
      );

  Widget _serviceCard(AppState app) => CollapseCard(
        leading: const Text('🔌', style: TextStyle(fontSize: 15)),
        title: '生成服务',
        summary: '默认：${app.defaultLabel}',
        children: [
          const FieldLabel(text: '渠道 / 模型'),
          DropdownButtonFormField<String>(
            initialValue: _selectedPair(app) == null
                ? null
                : '${_selectedPair(app)!.$1.id}|${_selectedPair(app)!.$2.id}',
            items: [
              for (final (c, m) in app.allPairs)
                DropdownMenuItem(
                  value: '${c.id}|${m.id}',
                  child: Text(
                    '${c.name} / ${m.id}${'${c.id}|${m.id}' == '${app.defaultChannelId}|${app.defaultModelId}' ? '（默认）' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => setState(() => _pair = v ?? ''),
          ),
          const SizedBox(height: 6),
          const Text('本次手动更改只对本次生成生效，不影响全局默认',
              style: TextStyle(fontSize: 12, color: AppColors.textSub)),
        ],
      );

  /// 底部常驻操作栏（#6）：统一使用 BottomActionDock（红渐变清除 flex 3 + 蓝渐变生成 flex 7）。
  Widget _actionDock() {
    return BottomActionDock(onClear: _clearAll, onGenerate: _generate);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    // 清空时刻取「本次操作」与「持久化记录」的较大值（#6：重启后依然生效）。
    final persisted = app.clearedAtOf('makeover');
    final clearedAt = persisted > _clearedAt ? persisted : _clearedAt;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              _personBlock(),
              _outfitBlock(),
              _shootBlock(),
              _promptBlock(),
              _paramsCard(),
              _serviceCard(app),
              // 本页任务（后台队列）
              PageTaskCard(pageType: 'makeover', clearedAt: clearedAt),
              _resultCardOrEmpty(clearedAt),
            ],
          ),
        ),
        _actionDock(),
      ],
    );
  }

  /// 最近完成任务的生成结果；无结果（或清除数据后）常显占位卡（#10）。
  Widget _resultCardOrEmpty(int clearedAt) {
    final app = context.read<AppState>();
    final done = app.tasks
        .tasksFor('makeover')
        .where((t) => t.status == 'done' && t.recordId != null)
        .firstOrNull;
    final rec = done == null
        ? null
        : app.records.where((r) => r.id == done.recordId).firstOrNull;
    // 「清除数据」后本页结果区回到初始态（历史记录不受影响）。
    if (rec == null ||
        rec.createdAt <= clearedAt ||
        rec.imagePaths.isEmpty) {
      return _resultPlaceholder();
    }
    return _resultCard(rec.imagePaths);
  }

  /// 生成结果占位卡（#10）：「生成结果」标题 + 高 180、居中文字、圆角 8、浅灰背景。
  Widget _resultPlaceholder() => _block(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const FieldLabel(text: '生成结果'),
            const SizedBox(height: 10),
            Container(
              height: 180,
              decoration: BoxDecoration(
                color: const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Center(
                child: const Text('生成的图片将显示在这里',
                    style: TextStyle(fontSize: 13, color: AppColors.textSub)),
              ),
            ),
          ],
        ),
      );

  Widget _resultCard(List<String> images) {
    return _block(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('生成结果',
                  style:
                      TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              _Badge(text: '${images.length} 张'),
            ],
          ),
          const SizedBox(height: 12),
          // 结果图铺满内容区宽度，高度按图片原比例自适应（#6）；
          // 点图仍进全屏查看器。
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < images.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GestureDetector(
                    onTap: () => showImageViewer(context, images, index: i),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(File(images[i]),
                          width: double.infinity, fit: BoxFit.fitWidth),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text('参考图小结：$_refSummary',
              style:
                  const TextStyle(fontSize: 12, color: AppColors.textSub)),
        ],
      ),
    );
  }

  // ---------- 上传方式弹层（唯一上传入口） ----------
  void _openUploadSheet(String key) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('添加${_slotLabels[key]}',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close,
                        size: 18, color: AppColors.textSub),
                    onPressed: () => Navigator.pop(sheetCtx),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // 首个主操作（#3）：face=从相册选择；服饰槽=从服饰库选；
              // 姿势/场景/光影=对应内置库。
              if (key == 'face')
                _upOption(Icons.photo_library_outlined, '从相册选择',
                    primary: true, onTap: () {
                  Navigator.pop(sheetCtx);
                  _pickImage(key, ImageSource.gallery);
                })
              else if (_slotCats.containsKey(key))
                _upOption(Icons.checkroom_outlined, '从服饰库选',
                    primary: true, onTap: () {
                  Navigator.pop(sheetCtx);
                  _openWardrobeSheet(key);
                })
              else if (key == 'pose')
                _upOption(Icons.accessibility_new_outlined, '从白模库选',
                    primary: true, onTap: () {
                  Navigator.pop(sheetCtx);
                  _openPoseLibSheet();
                })
              else if (key == 'scene')
                _upOption(Icons.landscape_outlined, '从场景库选',
                    primary: true, onTap: () {
                  Navigator.pop(sheetCtx);
                  _openLibSheet('scene');
                })
              else
                _upOption(Icons.light_mode_outlined, '从光影库选',
                    primary: true, onTap: () {
                  Navigator.pop(sheetCtx);
                  _openLibSheet('light');
                }),
              const SizedBox(height: 10),
              _upOption(Icons.photo_camera_outlined, '拍照', onTap: () {
                Navigator.pop(sheetCtx);
                _pickImage(key, ImageSource.camera);
              }),
              const SizedBox(height: 10),
              if (key != 'face')
                _upOption(Icons.photo_library_outlined, '从相册选择', onTap: () {
                  Navigator.pop(sheetCtx);
                  _pickImage(key, ImageSource.gallery);
                }),
              const SizedBox(height: 12),
              const Text('选择后可再次点击缩略图替换',
                  style: TextStyle(fontSize: 11, color: AppColors.textSub)),
            ],
          ),
        ),
      ),
    );
  }

  /// 上传方式选项按钮（原型 .up-option）：高 48、圆角 12、图标 + 文案；
  /// 首个（从相册选择）为主操作，用品牌渐变。
  Widget _upOption(IconData icon, String text,
      {bool primary = false, required VoidCallback onTap}) {
    final inner = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon,
            size: 19,
            color: primary ? Colors.white : const Color(0xFF6B7D99)),
        const SizedBox(width: 9),
        Text(text,
            style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color:
                    primary ? Colors.white : const Color(0xFF374151))),
      ],
    );
    if (primary) {
      return SizedBox(
        width: double.infinity,
        height: 48,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: _brandGrad,
            borderRadius: BorderRadius.circular(12),
            boxShadow: const [
              BoxShadow(
                color: Color(0x59386DF0),
                blurRadius: 18,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: inner,
          ),
        ),
      );
    }
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          backgroundColor: const Color(0xFFFBFcff),
          side: const BorderSide(color: Color(0xFFE3E9F3)),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: inner,
      ),
    );
  }

  Widget _miniBtn(String text,
      {bool primary = false, bool gray = false, VoidCallback? onPressed}) {
    final color = primary
        ? AppColors.primary
        : gray
            ? AppColors.textSub
            : AppColors.primary;
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: color,
        side: BorderSide(
            color: gray ? const Color(0xFFD1D5DB) : AppColors.primary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: onPressed,
      child: Text(text, style: const TextStyle(fontSize: 12)),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  const _Badge({required this.text});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.primaryLight,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text,
            style: const TextStyle(fontSize: 11, color: AppColors.primary)),
      );
}

/// 虚线圆角矩形（空槽位边框）。
class _DashedRectPainter extends CustomPainter {
  /// 圆角半径（与卡片圆角一致，默认 11）。
  final double radius;
  const _DashedRectPainter({this.radius = 11});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFD8DFEA)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    const dash = 4.0, gap = 3.0;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          Offset.zero & size, Radius.circular(radius)));
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final end = dist + dash > metric.length ? metric.length : dist + dash;
        canvas.drawPath(metric.extractPath(dist, end), paint);
        dist += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRectPainter oldDelegate) =>
      oldDelegate.radius != radius;
}
