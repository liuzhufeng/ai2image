import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// 二期共用图片工具：参考拼图（服饰穿戴）、长图拼接（A+详情页）、参考图实测统计（爆款复刻）。
/// 基于纯 Dart 的 image 包，CPU 处理，不依赖平台纹理尺寸限制。
class V2Image {
  static img.Image decode(Uint8List bytes) {
    final im = img.decodeImage(bytes);
    if (im == null) throw Exception('无法解码图片，请换一张图');
    return im;
  }

  /// 参考拼图（服饰穿戴 sheet 模式）：items=(图片路径, 角色标签)。
  /// 列数 min(n,3)，单元 480x540，底色 #F1F1F3，每格左上角绘「图N 角色」黑字加粗标签。
  /// 返回 JPEG 字节（quality 86）。
  static Uint8List composeSheet(List<(String, String)> items,
      {int cellW = 480, int cellH = 540}) {
    final n = items.length;
    final cols = n < 3 ? n : 3;
    final rows = (n / cols).ceil();
    final out = img.Image(width: cols * cellW, height: rows * cellH);
    img.fill(out, color: img.ColorRgb8(0xF1, 0xF1, 0xF3));
    for (var i = 0; i < n; i++) {
      final path = items[i].$1; // 角色名 $2 只进提示词，不上图（位图字体无中文字形）
      final src = decodeImg(path);
      final c = i % cols, r = i ~/ cols;
      final x0 = c * cellW, y0 = r * cellH;
      // contain 缩放居中
      final scale = (cellW / src.width) < (cellH / src.height)
          ? cellW / src.width
          : cellH / src.height;
      final w = (src.width * scale).round(), h = (src.height * scale).round();
      final resized = img.copyResize(src, width: w, height: h);
      img.compositeImage(out, resized,
          dstX: x0 + (cellW - w) ~/ 2, dstY: y0 + (cellH - h) ~/ 2);
      // 数字角标（位图字体无中文字形，角色名只进提示词不上图）
      img.fillRect(out,
          x1: x0 + 8, y1: y0 + 8, x2: x0 + 72, y2: y0 + 72,
          color: img.ColorRgb8(0, 0, 0));
      img.drawString(out, '${i + 1}',
          font: img.arial48,
          x: x0 + 28,
          y: y0 + 18,
          color: img.ColorRgb8(255, 255, 255));
    }
    return Uint8List.fromList(img.encodeJpg(out, quality: 86));
  }

  static img.Image decodeImg(String path) =>
      decode(Uint8List.fromList(File(path).readAsBytesSync()));

  /// 长图拼接（A+详情页）：blocks 为各块 PNG/JPEG 字节（已按目标宽出图），
  /// 每块等比缩放到 width，顺序竖排，块间 gap 像素，底色白。
  /// 总高超 maxHeight 抛 [V2TooTallException]（不静默截断）。
  static StitchResult stitch(List<Uint8List> blocks,
      {required int width, int gap = 16, int maxHeight = 16000}) {
    final decoded = blocks.map(decode).toList();
    final scaled = <img.Image>[];
    var totalH = 0;
    for (final b in decoded) {
      final h = (b.height * width / b.width).round();
      scaled.add(img.copyResize(b, width: width, height: h));
      totalH += h;
    }
    totalH += gap * (blocks.length - 1).clamp(0, 1 << 20);
    if (totalH > maxHeight) {
      throw V2TooTallException(totalH);
    }
    final out = img.Image(width: width, height: totalH);
    img.fill(out, color: img.ColorRgb8(255, 255, 255));
    var y = 0;
    for (final s in scaled) {
      img.compositeImage(out, s, dstX: 0, dstY: y);
      y += s.height + gap;
    }
    return StitchResult(
        bytes: Uint8List.fromList(img.encodePng(out)),
        width: width,
        height: totalH);
  }

  /// 参考图实测统计（爆款复刻，仅第一张）。测不出的字段为 null，
  /// 展示层显示「未测量」，不得编数字。
  static RefStats measure(Uint8List bytes) {
    var im = decode(bytes);
    if (im.width > 256 || im.height > 256) {
      im = img.copyResize(im,
          width: im.width >= im.height ? 256 : null,
          height: im.height > im.width ? 256 : null);
    }
    final w = im.width, h = im.height;
    final lum = List<double>.filled(w * h, 0);
    // 4bit 分桶配色
    final buckets = <int, int>{};
    double sumL = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final p = im.getPixel(x, y);
        final r = p.r.toInt(), g = p.g.toInt(), b = p.b.toInt();
        final l = 0.299 * r + 0.587 * g + 0.114 * b;
        lum[y * w + x] = l;
        sumL += l;
        final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
        buckets[key] = (buckets[key] ?? 0) + 1;
      }
    }
    final mean = sumL / (w * h);
    // 对比度 p90-p10
    final sorted = List<double>.from(lum)..sort();
    final contrast = sorted[(sorted.length * 0.9).floor()] -
        sorted[(sorted.length * 0.1).floor()];
    // 视觉重心：亮度偏离均值的加权质心（0..1，左上为原点）
    double sx = 0, sy = 0, sw = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final d = (lum[y * w + x] - mean).abs();
        sx += x * d;
        sy += y * d;
        sw += d;
      }
    }
    final gx = sw > 0 ? sx / sw / w : 0.5;
    final gy = sw > 0 ? sy / sw / h : 0.5;
    // 留白带：把画面纵向分 10 段，找亮度方差最小的连续段（>12% 高）
    var quiet = '';
    final bands = 10;
    final bandVar = <double>[];
    for (var bi = 0; bi < bands; bi++) {
      final y0 = h * bi ~/ bands, y1 = h * (bi + 1) ~/ bands;
      double s = 0, s2 = 0;
      final cnt = (y1 - y0) * w;
      for (var y = y0; y < y1; y++) {
        for (var x = 0; x < w; x++) {
          final l = lum[y * w + x];
          s += l;
          s2 += l * l;
        }
      }
      bandVar.add(s2 / cnt - (s / cnt) * (s / cnt));
    }
    var bestIdx = 0;
    for (var i = 1; i < bands; i++) {
      if (bandVar[i] < bandVar[bestIdx]) bestIdx = i;
    }
    if (bandVar[bestIdx] < mean * 2) {
      final posName =
          bestIdx < 3 ? '顶部' : (bestIdx < 7 ? '中部' : '底部');
      quiet = '$posName ${(bestIdx + 1) * 10}%';
    }
    // 配色 top5（还原 4bit 中值）
    final top = buckets.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final palette = <(int, int, int)>[];
    final pcts = <double>[];
    for (final e in top.take(5)) {
      final k = e.key;
      palette.add((((k >> 8) & 0xF) * 17, ((k >> 4) & 0xF) * 17, (k & 0xF) * 17));
      pcts.add(e.value / (w * h));
    }
    return RefStats(
      ratio: nearestRatio(w, h),
      aspect: w / h,
      palette: palette,
      palettePct: pcts,
      brightness: mean,
      contrast: contrast,
      gravityX: gx,
      gravityY: gy,
      quietBand: quiet.isEmpty ? null : quiet,
    );
  }

  /// 最近的常用比例标签
  static String nearestRatio(int w, int h) {
    const cands = {
      '1:1': 1.0,
      '3:4': 0.75,
      '4:3': 4 / 3,
      '9:16': 9 / 16,
      '16:9': 16 / 9,
      '2:3': 2 / 3,
      '3:2': 1.5,
    };
    final a = w / h;
    var best = '1:1';
    var bestD = double.infinity;
    cands.forEach((k, v) {
      final d = (a - v).abs();
      if (d < bestD) {
        bestD = d;
        best = k;
      }
    });
    return best;
  }
}

/// 长图超限（A+ 16000px）
class V2TooTallException implements Exception {
  final int height;
  V2TooTallException(this.height);
  @override
  String toString() =>
      '总高 ${height}px 超过 16000px 上限，已拒绝导出，请减少模块或缩小宽度';
}

class StitchResult {
  final Uint8List bytes;
  final int width;
  final int height;
  StitchResult({required this.bytes, required this.width, required this.height});
}

class RefStats {
  final String ratio;
  final double aspect;
  final List<(int, int, int)> palette;
  final List<double> palettePct;
  final double brightness;
  final double contrast;
  final double gravityX;
  final double gravityY;
  final String? quietBand;
  RefStats({
    required this.ratio,
    required this.aspect,
    required this.palette,
    required this.palettePct,
    required this.brightness,
    required this.contrast,
    required this.gravityX,
    required this.gravityY,
    this.quietBand,
  });
}
