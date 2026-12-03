import 'dart:io';

import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';

import 'common.dart';

/// 全屏图片查看器（对齐原型 openImageViewer）：
/// 暗色遮罩 + 大图 + 顶部计数「N / M」（多图）+ 右上 ✕ + 左右翻页（多图）
/// + 底部「保存」「关闭」。点击遮罩/✕/关闭均可退出。
/// previewOnly=true 时隐藏底部按钮、点图即关闭（白模库纯预览，#4）。
void showImageViewer(BuildContext context, List<String> paths,
    {int index = 0, bool previewOnly = false}) {
  if (paths.isEmpty) return;
  showDialog(
    context: context,
    barrierColor: Colors.black87,
    builder: (_) => _ImageViewer(
        paths: paths, initialIndex: index, previewOnly: previewOnly),
  );
}

class _ImageViewer extends StatefulWidget {
  const _ImageViewer(
      {required this.paths, required this.initialIndex, this.previewOnly = false});

  final List<String> paths;
  final int initialIndex;
  final bool previewOnly;

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  late int _index = widget.initialIndex;

  bool get _multi => widget.paths.length > 1;

  void _go(int delta) {
    if (!_multi) return;
    setState(() {
      _index = (_index + delta) % widget.paths.length;
      if (_index < 0) _index += widget.paths.length;
    });
  }

  Future<void> _save() async {
    final path = widget.paths[_index];
    try {
      await Gal.putImage(path);
      if (mounted) showSnack(context, '已保存到相册');
    } catch (e) {
      if (mounted) showSnack(context, '保存失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.paths[_index];
    final isAsset = path.startsWith('assets/');
    return GestureDetector(
      onTap: () => Navigator.pop(context),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            // 大图（previewOnly 时点图即关闭，#4 白模纯预览）
            Center(
              child: GestureDetector(
                onTap: widget.previewOnly ? () => Navigator.pop(context) : () {},
                child: InteractiveViewer(
                  maxScale: 4,
                  child: isAsset
                      ? Image.asset(
                          path,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Icon(
                              Icons.broken_image,
                              size: 48,
                              color: Colors.white54),
                        )
                      : Image.file(
                          File(path),
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Icon(
                              Icons.broken_image,
                              size: 48,
                              color: Colors.white54),
                        ),
                ),
              ),
            ),

            // 计数「N / M」
            if (_multi)
              Positioned(
                top: 16,
                left: 16,
                child: Text('${_index + 1} / ${widget.paths.length}',
                    style: const TextStyle(color: Colors.white, fontSize: 14)),
              ),

            // 右上 ✕
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white, size: 26),
                onPressed: () => Navigator.pop(context),
              ),
            ),

            // 左右翻页（多图）
            if (_multi)
              Positioned(
                left: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: IconButton(
                    icon: const Icon(Icons.chevron_left,
                        color: Colors.white, size: 36),
                    onPressed: () => _go(-1),
                  ),
                ),
              ),
            if (_multi)
              Positioned(
                right: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: IconButton(
                    icon: const Icon(Icons.chevron_right,
                        color: Colors.white, size: 36),
                    onPressed: () => _go(1),
                  ),
                ),
              ),

            // 底部 保存 / 关闭（previewOnly 时不显示，#4）
            if (!widget.previewOnly)
              Positioned(
                left: 0,
                right: 0,
                bottom: 24,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _BottomBtn(text: '保存', onTap: _save),
                    const SizedBox(width: 14),
                    _BottomBtn(
                        text: '关闭',
                        onTap: () => Navigator.pop(context)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BottomBtn extends StatelessWidget {
  const _BottomBtn({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text,
            style: const TextStyle(fontSize: 13, color: Color(0xFF252A33))),
      ),
    );
  }
}
