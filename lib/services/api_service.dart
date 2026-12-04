import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:http_parser/http_parser.dart';
import 'package:image/image.dart' as img;

import 'storage_service.dart';

/// 一次生成的原始结果
class GenResult {
  final String? url;
  final List<int>? bytes;
  GenResult({this.url, this.bytes});
}

/// API 调用日志（#9）：发起前记请求摘要、返回后记响应摘要。
/// 只记摘要，绝不记录 API 密钥；所有读写 try-catch 静默，日志失败不影响生成主链路。
class ApiCallLog {
  ApiCallLog._();

  static final StorageService _storage = StorageService();

  /// 发起前追加一条日志（response 留空待回填），返回条目 id。
  static Future<String> begin({
    required String channel,
    required String model,
    required String requestSummary,
  }) async {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    try {
      final logs = await _storage.loadLogs();
      logs.add({
        'id': id,
        'time': DateTime.now().toIso8601String(),
        'channel': channel,
        'model': model,
        'requestSummary': requestSummary,
        'statusCode': null,
        'responseSummary': '',
        'ok': false,
      });
      await _storage.saveLogs(logs); // 环形队列最多 30 条
    } catch (_) {}
    return id;
  }

  /// 返回后回填响应摘要（按 id 找到条目更新；找不到/失败静默）。
  static Future<void> finish({
    required String id,
    required int? statusCode,
    required String responseSummary,
    required bool ok,
  }) async {
    try {
      final logs = await _storage.loadLogs();
      for (final e in logs) {
        if (e['id'] == id) {
          e['statusCode'] = statusCode;
          e['responseSummary'] = responseSummary;
          e['ok'] = ok;
        }
      }
      await _storage.saveLogs(logs);
    } catch (_) {}
  }
}

/// OpenAI 兼容图片接口封装（/images/generations、/images/edits）。
class ApiService {
  /// 档位+比例 → 像素尺寸 WxH（长边按档位，短边按比例并 16 对齐）。
  /// 与 newapi.ts 实测映射一致：1K 9:16=576x1024、4:3=1024x768 等。
  static String sizeFor(String tier, String ratio) {
    const longEdge = {'1K': 1024, '2K': 2048, '4K': 3840};
    final L = longEdge[tier] ?? 1024;
    final parts = ratio.split(':');
    double a = 1, b = 1;
    if (parts.length == 2) {
      a = double.tryParse(parts[0]) ?? 1;
      b = double.tryParse(parts[1]) ?? 1;
    }
    final landscape = a >= b;
    final short = (L * (landscape ? b / a : a / b)).round();
    final shortAligned = (short / 16).round() * 16;
    return landscape ? '${L}x$shortAligned' : '${shortAligned}x$L';
  }

  /// 模型名是否像图片模型（检测模型时过滤聊天/嵌入等）
  static bool isLikelyImageModel(String id) {
    final s = id.toLowerCase();
    final bad = [
      'chat', 'llm', 'embed', 'tts', 'whisper', 'rerank', 'audio', 'video',
      'vision', 'vl-', '-vl', 'ocr', 'asr', 'glm-4', 'deepseek', 'qwen-max',
      'qwen-plus', 'qwen-turbo', 'claude', 'gemini-text', 'moderation',
    ];
    final good = [
      'image', 'dall', 'flux', 'seedream', 'seededit', 'banana', 'imagine',
      'draw', 'paint', 'stable-diffusion', 'sd', 'cogview', 'janus', 'mj',
      'midjourney', 'nova-canvas', 'wan', 'hunyuan-image',
    ];
    if (bad.any((e) => s.contains(e))) return false;
    return good.any((e) => s.contains(e));
  }

  static Dio _dio(String baseUrl, String apiKey) {
    var u = baseUrl.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return Dio(BaseOptions(
      baseUrl: u,
      connectTimeout: const Duration(minutes: 1),
      receiveTimeout: const Duration(minutes: 20),
      sendTimeout: const Duration(minutes: 5),
      headers: {
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
      },
    ));
  }

  /// 拉取模型列表（GET /models）
  Future<List<String>> fetchModelIds(String baseUrl, String apiKey) async {
    final dio = _dio(baseUrl, apiKey);
    final resp = await dio.get('/models');
    final data = resp.data;
    List list = const [];
    if (data is Map && data['data'] is List) list = data['data'] as List;
    final ids = <String>[];
    for (final item in list) {
      if (item is Map && item['id'] is String) ids.add(item['id'] as String);
    }
    return ids;
  }

  /// 测试连接：以成功拉取模型列表为判定
  Future<int> testConnection(String baseUrl, String apiKey) async {
    final ids = await fetchModelIds(baseUrl, apiKey);
    return ids.length;
  }

  /// 生成。refPaths 为空 → 文生图 JSON；否则图生图 multipart（逐张 image 字段）。
  /// n>1 时返回多张结果，顺序与接口 data[] 一致。
  Future<List<GenResult>> generate({
    required String baseUrl,
    required String apiKey,
    required String model,
    required String prompt,
    required String size,
    String? quality, // standard / hd / null(不传)
    int n = 1,
    List<String>? refPaths,
    String channelName = '', // 仅用于日志展示
  }) async {
    final dio = _dio(baseUrl, apiKey);
    final hasRef = refPaths != null && refPaths.isNotEmpty;

    // 发起前记请求摘要（#9）：渠道名、模型、prompt 摘要（前 80 字）、参考图张数。
    final brief = prompt.length > 80 ? '${prompt.substring(0, 80)}…' : prompt;
    final logId = await ApiCallLog.begin(
      channel: channelName,
      model: model,
      requestSummary:
          'prompt：$brief｜参考图 ${refPaths?.length ?? 0} 张｜size $size${quality == null || quality.isEmpty ? '' : '｜quality $quality'}',
    );

    Response resp;
    try {
      if (!hasRef) {
        final body = <String, dynamic>{
          'model': model,
          'prompt': prompt,
          'size': size,
          'n': n,
        };
        if (quality != null && quality.isNotEmpty) body['quality'] = quality;
        resp = await dio.post('/images/generations', data: body);
      } else {
        final form = FormData.fromMap({
          'model': model,
          'prompt': prompt,
          'size': size,
          'n': n,
          if (quality != null && quality.isNotEmpty) 'quality': quality,
        });
        // 多图字段名 image[]（OpenAI edits 多图约定），单图 image。
        final field = refPaths.length > 1 ? 'image[]' : 'image';
        for (var i = 0; i < refPaths.length; i++) {
          form.files.add(await _referencePart(field, refPaths[i], i + 1));
        }
        resp = await dio.post('/images/edits', data: form);
      }
    } on DioException catch (e) {
      // 透出网关真实错误文案，而不是 DioException 通用文案。
      final text = _httpErrorText(e);
      await ApiCallLog.finish(
        id: logId,
        statusCode: e.response?.statusCode,
        responseSummary: '失败：$text',
        ok: false,
      );
      throw Exception(text);
    } catch (e) {
      // 非网络异常（参考图文件缺失/为空/损坏、组装请求失败等）：回填日志再抛出，
      // 否则日志条目停留在 statusCode=null / responseSummary=''，导出后无法诊断。
      await ApiCallLog.finish(
        id: logId,
        statusCode: null,
        responseSummary: '失败：$e',
        ok: false,
      );
      rethrow;
    }

    final data = resp.data;
    List<GenResult> results;
    try {
      results = data is String
          // 少数网关返回字符串 JSON
          ? _parseAll(jsonDecode(data) as Map<String, dynamic>)
          : _parseAll(data as Map<String, dynamic>);
    } catch (e) {
      await ApiCallLog.finish(
        id: logId,
        statusCode: resp.statusCode,
        responseSummary: '失败：响应解析错误（$e）',
        ok: false,
      );
      rethrow;
    }
    // 返回后记响应摘要（#9）：状态码 + 成功 + 图片张数/尺寸。
    await ApiCallLog.finish(
      id: logId,
      statusCode: resp.statusCode,
      responseSummary: '成功，图片 ${results.length} 张，尺寸 $size',
      ok: true,
    );
    return results;
  }

  List<GenResult> _parseAll(Map<String, dynamic> data) {
    final list = data['data'];
    if (list is! List || list.isEmpty) {
      throw Exception('接口返回无生成结果：${jsonEncode(data).substring(0, 200)}');
    }
    final results = <GenResult>[];
    for (final item in list) {
      if (item is! Map<String, dynamic>) continue;
      final url = item['url'] as String?;
      final b64 = item['b64_json'] as String?;
      if (url != null && url.isNotEmpty) {
        results.add(GenResult(url: url));
      } else if (b64 != null && b64.isNotEmpty) {
        results.add(GenResult(bytes: base64Decode(b64)));
      }
    }
    if (results.isEmpty) throw Exception('结果缺少 url / b64_json 字段');
    return results;
  }

  /// 魔数嗅探图片真实格式（不信任扩展名），返回 mime 与扩展名；识别不出返回 null。
  static (String, String)? _sniff(Uint8List b) {
    if (b.length < 12) return null;
    if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
      return ('image/png', 'png');
    }
    if (b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return ('image/jpeg', 'jpg');
    }
    if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x38) {
      return ('image/gif', 'gif');
    }
    if (b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return ('image/webp', 'webp');
    }
    if (b[0] == 0x42 && b[1] == 0x4D) return ('image/bmp', 'bmp');
    if ((b[0] == 0x49 && b[1] == 0x49 && b[2] == 0x2A && b[3] == 0x00) ||
        (b[0] == 0x4D && b[1] == 0x4D && b[2] == 0x00 && b[3] == 0x2A)) {
      return ('image/tiff', 'tiff');
    }
    return null;
  }

  /// 规范化图片字节：支持的 6 种格式原样返回，其余（如 HEIC）解码转码。
  /// 返回 (字节, mime, 扩展名)。
  static Future<(Uint8List, String, String)> normalizeBytes(
      Uint8List bytes, String debugPath) async {
    final sniffed = _sniff(bytes);
    if (sniffed != null) return (bytes, sniffed.$1, sniffed.$2);
    return _transcode(bytes, debugPath);
  }

  /// 规范化图片文件并写入应用存储：支持的 6 种格式原样复制（扩展名以内容为准，
  /// 不再信任原文件名），其余格式（如 HEIC）转码为 PNG/JPEG。
  /// 会清理 dstDir 下 `$baseName.*` 旧文件后写入 `$baseName.$ext`。
  static Future<String> normalizeImageFile(
      String srcPath, String dstDir, String baseName) async {
    final bytes = await File(srcPath).readAsBytes();
    if (bytes.isEmpty) throw Exception('图片为空文件：$srcPath');
    final (out, _, ext) = await normalizeBytes(bytes, srcPath);
    final dir = Directory(dstDir);
    if (await dir.exists()) {
      await for (final f in dir.list()) {
        if (f is File &&
            f.path.split(Platform.pathSeparator).last.startsWith('$baseName.')) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
    }
    final dst = File('$dstDir${Platform.pathSeparator}$baseName.$ext');
    await dst.writeAsBytes(out, flush: true);
    return dst.path;
  }

  /// 上传瘦身：长边超过 2048 缩到 2048，体积压到 2MB 以内。
  /// 解码失败/原图已达标（长边 ≤2048 且 ≤2MB）→ 原样返回；
  /// 有 alpha 先 encodePng，仍 >2MB 铺白底转 encodeJpg(quality: 85)；
  /// 无 alpha：原是 JPEG 且 ≤2MB 原样，否则 encodeJpg(quality: 85)。
  static const _slimLongEdge = 2048;
  static const _slimMaxBytes = 2 * 1024 * 1024;

  static Future<Uint8List> slimForUpload(Uint8List bytes) async {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return bytes;
    var image = decoded;
    final longEdge = image.width > image.height ? image.width : image.height;
    if (longEdge <= _slimLongEdge && bytes.length <= _slimMaxBytes) return bytes;
    if (longEdge > _slimLongEdge) {
      image = image.width >= image.height
          ? img.copyResize(image, width: _slimLongEdge)
          : img.copyResize(image, height: _slimLongEdge);
    }
    if (_hasRealAlpha(image)) {
      final png = Uint8List.fromList(img.encodePng(image));
      if (png.length <= _slimMaxBytes) return png;
      // 铺白底再转 JPEG，避免透明区域变黑。
      final flat = img.Image(width: image.width, height: image.height);
      img.fill(flat, color: img.ColorRgb8(255, 255, 255));
      img.compositeImage(flat, image);
      return Uint8List.fromList(img.encodeJpg(flat, quality: 85));
    }
    final isJpeg = bytes.length > 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF;
    if (isJpeg && bytes.length <= _slimMaxBytes) return bytes;
    return Uint8List.fromList(img.encodeJpg(image, quality: 85));
  }

  /// 图片是否带真正透明像素（有 alpha 通道且存在非不透明像素）。
  static bool _hasRealAlpha(img.Image image) {
    if (image.numChannels < 4) return false;
    for (final px in image) {
      if (px.a.toInt() < 255) return true;
    }
    return false;
  }

  /// 构造一张参考图 part：支持的 6 种格式原样透传（带正确 contentType 与文件名），
  /// 其余格式（典型：相册 HEIC/HEIF）解码后转码，避免网关按格式拒收（400）。
  /// 上传前统一瘦身（slimForUpload），格式以瘦身后魔数为准。
  Future<MapEntry<String, MultipartFile>> _referencePart(
      String field, String path, int index) async {
    final file = File(path);
    if (!await file.exists()) {
      throw Exception('参考图不存在或已被清理：$path');
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw Exception('参考图为空文件：$path');
    }
    final (out, mime, ext) = await normalizeBytes(bytes, path);
    final slim = await slimForUpload(out);
    final sniffed = _sniff(slim);
    final (outMime, outExt) = sniffed ?? (mime, ext);
    return MapEntry(
      field,
      MultipartFile.fromBytes(
        slim,
        filename: 'reference-$index.$outExt',
        contentType: MediaType.parse(outMime),
      ),
    );
  }

  /// 不支持的格式（如 HEIC）解码转码：有透明通道存 PNG，否则存 JPEG（质量 92）。
  static Future<(Uint8List, String, String)> _transcode(
      Uint8List bytes, String path) async {
    ui.Image decoded;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      decoded = frame.image;
    } catch (e) {
      throw Exception('参考图格式无法解析（仅支持 PNG/JPEG/GIF/WebP/BMP/TIFF）：$path（$e）');
    }
    try {
      final raw = await decoded.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (raw == null) throw Exception('图片像素数据读取失败：$path');
      final px = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
      final standalone = Uint8List.fromList(px);
      var hasAlpha = false;
      for (var i = 3; i < standalone.length; i += 4) {
        if (standalone[i] < 255) {
          hasAlpha = true;
          break;
        }
      }
      final out = img.Image.fromBytes(
        width: decoded.width,
        height: decoded.height,
        bytes: standalone.buffer,
        numChannels: 4,
        order: img.ChannelOrder.rgba,
      );
      if (hasAlpha) {
        return (img.encodePng(out), 'image/png', 'png');
      }
      return (img.encodeJpg(out, quality: 92), 'image/jpeg', 'jpg');
    } finally {
      decoded.dispose();
    }
  }

  /// 连接类错误（网络切换/切后台/连接被重置等）判定。
  static bool _isConnectionDrop(DioException e) {
    final err = e.error;
    if (err is SocketException || err is HttpException) return true;
    final m = '${e.message ?? ''} $err'.toLowerCase();
    return m.contains('connection reset') ||
        m.contains('connection abort') ||
        m.contains('connection closed') ||
        m.contains('connection ended') ||
        m.contains('socketexception') ||
        m.contains('httpexception');
  }

  /// 提取网关返回的真实错误文案，拼上状态码，方便 UI 直接展示。
  /// 连接类错误统一固定友好文案（不做自动重试，防重复扣费）。
  static String _httpErrorText(DioException e) {
    if (_isConnectionDrop(e)) {
      return '连接被中断（可能是网络切换/切后台或图片过大），请重试';
    }
    final r = e.response;
    if (r == null) return '网络错误：${e.message ?? e.type.name}';
    String? msg;
    final d = r.data;
    if (d is Map) {
      final err = d['error'];
      if (err is Map && err['message'] is String) {
        msg = err['message'] as String;
      }
      msg ??= (d['message'] ?? d['msg'] ?? d['detail'])?.toString();
    } else if (d is String && d.isNotEmpty) {
      msg = d;
    }
    if (msg != null && msg.length > 300) msg = msg.substring(0, 300);
    return '接口返回 ${r.statusCode}${msg == null ? '' : '：$msg'}';
  }

  /// 下载 URL 结果到本地文件
  Future<void> downloadTo(String url, String savePath) async {
    final dio = Dio(BaseOptions(
      receiveTimeout: const Duration(minutes: 30),
      headers: {'User-Agent': 'songguo-huitu/1.0'},
    ));
    await dio.download(url, savePath);
    final f = File(savePath);
    if (!await f.exists() || await f.length() < 1024) {
      throw Exception('结果图下载失败或文件为空');
    }
  }

  /// 下载参考素材（场景库/光影库缩略图等），不限制最小体积。
  Future<void> fetchAsset(String url, String savePath) async {
    final dio = Dio(BaseOptions(
      receiveTimeout: const Duration(minutes: 5),
      headers: {'User-Agent': 'songguo-huitu/1.0'},
    ));
    await dio.download(url, savePath);
    final f = File(savePath);
    if (!await f.exists() || await f.length() == 0) {
      throw Exception('素材下载失败');
    }
    // 拒绝非图片垃圾（如 HTML 错误页）：魔数嗅探不认即删档报错。
    final bytes = await f.readAsBytes();
    if (_sniff(bytes) == null) {
      try {
        await f.delete();
      } catch (_) {}
      throw Exception('素材下载内容不是图片，已丢弃');
    }
  }
}
