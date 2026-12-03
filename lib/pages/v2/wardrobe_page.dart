// 服饰库页（换装写真 tab 的第二个子页）：把自己的衣服拍照入库，生成时随手调用。
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../models/wardrobe.dart';
import '../../providers/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

class WardrobePage extends StatefulWidget {
  const WardrobePage({super.key});

  @override
  State<WardrobePage> createState() => _WardrobePageState();
}

class _WardrobePageState extends State<WardrobePage> {
  String _cat = '全部';
  String _color = '不限';

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final items = app.wardrobe
        .where((it) =>
            (_cat == '全部' || it.cat == _cat) &&
            (_color == '不限' || it.colors.contains(_color)))
        .toList();

    return Scaffold(
      backgroundColor: AppColors.bg,
      // 筛选栏固定（原型第 12 轮：sticky，滚动时不动）
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            decoration: BoxDecoration(
              color: AppColors.card,
              border: Border(
                bottom: BorderSide(color: AppColors.border),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChipsGroup(
                        options: const ['全部', '上衣', '裤子', '鞋子'],
                        value: _cat,
                        onChanged: (v) => setState(() => _cat = v),
                        compact: true,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _colorChip('不限', null),
                      for (final c in kWardrobeColors)
                        Padding(
                          padding: const EdgeInsets.only(left: 10),
                          child: _colorChip(c.name, c.hex),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 90),
              children: [
                if (app.wardrobe.isEmpty)
                  _empty('还没有服饰，点右下角「＋」把衣服拍进来')
                else if (items.isEmpty)
                  _empty('没有符合条件的服饰')
                else
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: items.length,
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 0.78,
                    ),
                    itemBuilder: (context, i) => _itemCard(items[i]),
                  ),
              ],
            ),
          ),
        ],
      ),
      // 右下角 FAB（原型第 12 轮：替代整条底部操作栏）
      floatingActionButton: FloatingActionButton(
        heroTag: 'wardrobeAdd',
        backgroundColor: Colors.transparent,
        elevation: 0,
        onPressed: () => _openForm(null),
        child: Container(
          width: 52,
          height: 52,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: [Color(0xFF5299F7), Color(0xFF386DF0)],
            ),
            boxShadow: [
              BoxShadow(
                color: Color(0x59FF6E00),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: const Icon(Icons.add, color: Colors.white, size: 28),
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }

  Widget _colorChip(String label, int? hex) {
    final selected = _color == label;
    return GestureDetector(
      onTap: () => setState(() => _color = label),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 2 : 1,
          ),
        ),
        child: hex == null
            ? Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFF3F4F6),
                  border: Border.all(color: const Color(0xFFEDF0F5)),
                ),
                child: const Center(
                    child: Text('全',
                        style: TextStyle(
                            fontSize: 11, color: AppColors.textSub))),
              )
            : Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(hex),
                  border: Border.all(color: const Color(0xFFEDF0F5)),
                ),
              ),
      ),
    );
  }

  Widget _empty(String text) => Container(
        margin: const EdgeInsets.only(top: 24),
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(
            child: Text(text,
                style: const TextStyle(fontSize: 13, color: AppColors.textSub))),
      );

  Widget _itemCard(WardrobeItem item) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _photo(item.img),
                Positioned(
                  top: 4,
                  right: 4,
                  child: PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    color: AppColors.card,
                    icon: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.35),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.more_horiz,
                          size: 15, color: Colors.white),
                    ),
                    onSelected: (v) {
                      if (v == 'edit') {
                        _openForm(item);
                      } else {
                        _confirmDelete(item);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('编辑')),
                      PopupMenuItem(value: 'delete', child: Text('删除')),
                    ],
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
                Text(
                  item.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text),
                ),
                const SizedBox(height: 4),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(item.cat,
                      style: const TextStyle(
                          fontSize: 10, color: AppColors.primary)),
                ),
                if (item.colors.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      for (final c in item.colors.take(3))
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: wardrobeColorOf(c),
                              border: Border.all(
                                  color: Colors.white, width: 1.5),
                              boxShadow: [
                                BoxShadow(
                                  color:
                                      Colors.black.withValues(alpha: 0.12),
                                  blurRadius: 2,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _photo(String path) {
    if (path.isEmpty) {
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFCBD5E1), Color(0xFFE2E8F0)],
          ),
        ),
      );
    }
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFCBD5E1), Color(0xFFE2E8F0)],
          ),
        ),
      ),
    );
  }

  void _confirmDelete(WardrobeItem item) {
    showDialog<void>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('删除服饰',
            style: TextStyle(fontSize: 16, color: AppColors.text)),
        content: const Text('确定删除这件服饰？删除后不可恢复。',
            style: TextStyle(fontSize: 13, color: AppColors.textSub)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx),
              child: const Text('取消',
                  style: TextStyle(color: AppColors.textSub))),
          TextButton(
            onPressed: () async {
              Navigator.pop(dctx);
              final app = context.read<AppState>();
              await app.deleteWardrobeItem(item.id);
              if (!mounted) return;
              showSnack(context, '已删除');
            },
            child: const Text('删除',
                style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
  }

  void _openForm(WardrobeItem? item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _WardrobeFormSheet(item: item),
    );
  }
}

/// 添加 / 编辑服饰弹层。
class _WardrobeFormSheet extends StatefulWidget {
  const _WardrobeFormSheet({required this.item});

  final WardrobeItem? item;

  @override
  State<_WardrobeFormSheet> createState() => _WardrobeFormSheetState();
}

class _WardrobeFormSheetState extends State<_WardrobeFormSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _noteCtrl;
  late String _cat;
  late List<String> _colors;
  String? _photoPath;
  String _photoError = '';
  String _nameError = '';
  bool _saving = false;
  final _picker = ImagePicker();
  static const _maxSingle = 10 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    final it = widget.item;
    _nameCtrl = TextEditingController(text: it?.name ?? '');
    _noteCtrl = TextEditingController(text: it?.note ?? '');
    _cat = it?.cat ?? '上衣';
    _colors = List.of(it?.colors ?? const []);
    _photoPath = (it != null && it.img.isNotEmpty) ? it.img : null;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    final f = await _picker.pickImage(
      source: source,
      preferredCameraDevice: CameraDevice.rear,
    );
    if (f == null) return;
    final size = await f.length();
    if (size > _maxSingle) {
      if (!mounted) return;
      showSnack(context, '单张图片不能超过 10MB', error: true);
      return;
    }
    setState(() {
      _photoPath = f.path;
      _photoError = '';
    });
  }

  /// 上传方式弹层（原型 openUploadSheet）：拍照 / 相册上传，唯一上传入口。
  void _openPhotoSheet() {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(12))),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('选择上传方式',
                  style:
                      TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _photoOption('📷 拍照', primary: true, onTap: () {
                      Navigator.pop(sheetCtx);
                      _pickPhoto(ImageSource.camera);
                    }),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _photoOption('🖼 相册上传', onTap: () {
                      Navigator.pop(sheetCtx);
                      _pickPhoto(ImageSource.gallery);
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text('拍照走后置相机，相册从本地选图',
                  style:
                      TextStyle(fontSize: 11, color: AppColors.textSub)),
            ],
          ),
        ),
      ),
    );
  }

  /// 上传方式选项按钮（原型 .up-option）：高 48、圆角 10。
  Widget _photoOption(String text,
      {bool primary = false, VoidCallback? onTap}) {
    return SizedBox(
      height: 48,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          backgroundColor: primary ? AppColors.primary : Colors.white,
          foregroundColor:
              primary ? Colors.white : const Color(0xFF374151),
          side: BorderSide(
              color:
                  primary ? AppColors.primary : const Color(0xFFD1D5DB)),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10)),
        ),
        onPressed: onTap,
        child: Text(text,
            style: const TextStyle(
                fontSize: 15, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (_photoPath == null) {
      setState(() => _photoError = '请上传服饰照片');
      return;
    }
    if (name.isEmpty) {
      setState(() => _nameError = '请填写服饰名称');
      return;
    }
    final app = context.read<AppState>();
    setState(() => _saving = true);
    try {
      if (widget.item == null) {
        await app.addWardrobeItem(
          name: name,
          cat: _cat,
          colors: List.of(_colors),
          note: _noteCtrl.text.trim(),
          photoPath: _photoPath!,
        );
      } else {
        await app.updateWardrobeItem(
          widget.item!,
          name: name,
          cat: _cat,
          colors: List.of(_colors),
          note: _noteCtrl.text.trim(),
          photoPath:
              widget.item!.img == _photoPath ? '' : _photoPath ?? '',
        );
      }
      if (!mounted) return;
      showSnack(context, '已保存');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showSnack(context, '$e'.replaceFirst('Exception: ', ''), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: const BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(widget.item == null ? '添加服饰' : '编辑服饰',
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.text)),
                ),
                IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close,
                        size: 18, color: AppColors.textSub)),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                  16, 8, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FieldLabel(text: '照片', required: true),
                  const SizedBox(height: 8),
                  GestureDetector(
                    onTap: _openPhotoSheet,
                    child: CustomPaint(
                      painter: _DashedRectPainter(
                          color: _photoError.isEmpty
                              ? const Color(0xFFD1D5DB)
                              : AppColors.danger),
                      child: Container(
                        width: 110,
                        height: 110,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFAFAFA),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: _photoPath == null
                            ? const Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text('＋',
                                      style: TextStyle(
                                          fontSize: 26,
                                          color: AppColors.textSub)),
                                  SizedBox(height: 4),
                                  Text('上传照片',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: AppColors.textSub)),
                                ],
                              )
                            : Image.file(File(_photoPath!),
                                fit: BoxFit.cover),
                      ),
                    ),
                  ),
                  if (_photoError.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(_photoError,
                        style: const TextStyle(
                            fontSize: 11, color: AppColors.danger)),
                  ],
                  const SizedBox(height: 16),
                  FieldLabel(text: '名称', required: true),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _nameCtrl,
                    maxLength: 30,
                    onChanged: (_) =>
                        setState(() => _nameError = ''),
                    decoration: InputDecoration(
                      hintText: '例如：白色衬衫',
                      hintStyle:
                          const TextStyle(color: AppColors.textSub),
                      counterText: '',
                      errorText:
                          _nameError.isEmpty ? null : _nameError,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FieldLabel(text: '分类'),
                  const SizedBox(height: 8),
                  ChipsGroup(
                    options: const ['上衣', '裤子', '鞋子'],
                    value: _cat,
                    onChanged: (v) => setState(() => _cat = v),
                  ),
                  const SizedBox(height: 16),
                  FieldLabel(text: '颜色（可多选）'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final c in kWardrobeColors)
                        GestureDetector(
                          onTap: () => setState(() {
                            if (_colors.contains(c.name)) {
                              _colors.remove(c.name);
                            } else {
                              _colors.add(c.name);
                            }
                          }),
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _colors.contains(c.name)
                                    ? AppColors.primary
                                    : AppColors.border,
                                width:
                                    _colors.contains(c.name) ? 2 : 1,
                              ),
                            ),
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color(c.hex),
                                border: Border.all(
                                    color: const Color(0xFFEDF0F5)),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FieldLabel(text: '备注（选填）'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _noteCtrl,
                    maxLength: 40,
                    decoration: const InputDecoration(
                      hintText: '如：显瘦、春款',
                      hintStyle: TextStyle(color: AppColors.textSub),
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text('单张图片 ≤ 10MB，服饰库上限 500 件',
                      style:
                          TextStyle(fontSize: 11, color: AppColors.textSub)),
                  const SizedBox(height: 16),
                  GradientActionButton(
                    text: _saving ? '保存中…' : '保存',
                    colors: const [Color(0xFF5299F7), Color(0xFF386DF0)],
                    onPressed: _saving ? null : _save,
                    loading: _saving,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

}

/// 虚线圆角边框（照片区空态，原型 .photo-box dashed border）。
class _DashedRectPainter extends CustomPainter {
  _DashedRectPainter({this.color = const Color(0xFFD1D5DB)});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final rrect = RRect.fromRectAndRadius(
        Offset.zero & size, const Radius.circular(6));
    final path = Path()..addRRect(rrect);
    const dashWidth = 4.0, dashSpace = 3.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(
            metric.extractPath(distance, distance + dashWidth), paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRectPainter oldDelegate) =>
      oldDelegate.color != color;
}
