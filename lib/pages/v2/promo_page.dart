import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
// Clipboard / TextInputType 仅由 flutter/services 导出（material_ui 不含）
import 'package:flutter/services.dart' show Clipboard, ClipboardData, TextInputType;
import 'package:gal/gal.dart';
// ignore: unused_import
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/gen_record.dart';
import '../../providers/app_state.dart';
import '../../services/api_service.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/page_task_card.dart';

/// 带货图文页（二期）：抓取商品链接 → 生成 3:4 带货图 → 生成可编辑文案。
class PromoPage extends StatefulWidget {
  const PromoPage({super.key});

  @override
  State<PromoPage> createState() => _PromoPageState();
}

/// 商品抓取结果。JSON-LD 的 image / offers 价格同步解析，页面回填商品名与卖点。
class _ProductInfo {
  final String name;
  final List<String> points;
  final String imageUrl;
  final String price;

  const _ProductInfo(this.name, this.points, {this.imageUrl = '', this.price = ''});
}

/// 可编辑文案块。
class _PromoCopy {
  final String title;
  final String body;
  final List<String> tags;

  const _PromoCopy(this.title, this.body, this.tags);
}

class _PromoPageState extends State<PromoPage> {
  final _linkCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _pointsCtrl = TextEditingController();
  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();

  static const _idleStatus = '图片固定 3:4；文案与图各调用一次接口。为平台合规，不会让模型在图里写字。';

  static const _platforms = ['小红书种草', '抖音爆款', '淘宝主图', '得物干净感'];

  /// 平台 → 摄影风格（原型 data-style）
  static const _styles = {
    '小红书种草': '明亮自然光、生活方式场景、轻松种草构图',
    '抖音爆款': '强对比灯光、醒目主体、节奏感爆款视觉',
    '淘宝主图': '纯净棚拍、商品居中、留白充足、商业主图质感',
    '得物干净感': '冷静中性背景、细节清晰、干净高级、潮流编辑感',
  };

  /// 平台 → 文案接口使用的平台英文名
  static const _platformEn = {
    '小红书种草': 'Xiaohongshu',
    '抖音爆款': 'Douyin',
    '淘宝主图': 'Taobao',
    '得物干净感': 'Dewu',
  };

  /// 平台 → 本地文案模板标题里的风格短语
  static const _platformPhrases = {
    '小红书种草': '轻松种草',
    '抖音爆款': '爆款必入',
    '淘宝主图': '品质好物',
    '得物干净感': '干净高级',
  };

  String _platform = '小红书种草';
  List<String> _tags = const [];
  String _status = _idleStatus;
  bool _statusError = false;
  String? _copyForRecordId; // 已生成文案的任务记录 id（防重复请求文案）
  String _copyStatus = '';
  bool _copyStatusError = false;
  AppState? _tasksHost;
  bool _fetching = false;
  GenerationRecord? _result;

  /// 「清除数据」时刻（毫秒）：早于/等于它的任务与结果不再显示在本页（#5/#12）。
  int _clearedAt = 0;

  @override
  void initState() {
    super.initState();
    _nameCtrl.addListener(_onNameChanged);
    // 第 13 轮：「再次生成」回填（生成记录页跳回本页时带入上次参数）。
    ShellNav.tick.addListener(_applyRegen);
  }

  @override
  void dispose() {
    ShellNav.tick.removeListener(_applyRegen);
    _tasksHost?.tasks.removeListener(_syncFromTasks);
    _nameCtrl.removeListener(_onNameChanged);
    _linkCtrl.dispose();
    _nameCtrl.dispose();
    _pointsCtrl.dispose();
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  /// 「再次生成」回填：商品名称（第 13 轮；尺寸/清晰度本页固定，链接需重新填）。
  void _applyRegen() {
    final p = ShellNav.regen;
    if (p == null || p.pageType != 'promo') return;
    ShellNav.regen = null;
    _nameCtrl.text = p.prompt;
    showSnack(context, '已带入上次参数，点「开始生成」再执行');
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

  void _onNameChanged() => setState(() {});

  Future<void> _clearAll() async {
    final ok = await confirmDanger(
      context,
      title: '清除数据',
      message: '将清空全部参考图、提示词、画面参数、生成结果与「本页任务」列表，此操作不可恢复。',
      okText: '清除',
    );
    if (!ok || !mounted) return;
    final app = context.read<AppState>();
    final ts = await app.clearPageData('promo');
    if (!mounted) return;
    setState(() {
      _linkCtrl.clear();
      _nameCtrl.clear();
      _pointsCtrl.clear();
      _titleCtrl.clear();
      _bodyCtrl.clear();
      _platform = '小红书种草';
      _tags = const [];
      _status = _idleStatus;
      _statusError = false;
      // 结果图/文案由任务队列派生（_syncFromTasks），清除数据不冻结任务队列。
      _result = null;
      _clearedAt = ts;
    });
    if (mounted) showSnack(context, '已清除');
  }

  String get _style => _styles[_platform] ?? _styles.values.first;

  List<String> get _points => _pointsCtrl.text
      .split('\n')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  bool get _hasImage =>
      _result != null &&
      _result!.imagePaths.isNotEmpty &&
      File(_result!.imagePaths.first).existsSync();

  static String _reason(Object e) {
    var msg = e.toString();
    if (msg.startsWith('Exception: ')) msg = msg.substring(11);
    return msg;
  }

  // ================= 商品链接抓取 =================
  Future<void> _fetchProduct() async {
    final url = _linkCtrl.text.trim();
    if (url.isEmpty) {
      showSnack(context, '请先粘贴商品链接', error: true);
      return;
    }
    setState(() => _fetching = true);
    try {
      final info = await _scrapeProduct(url);
      if (!mounted) return;
      setState(() {
        if (info.name.isNotEmpty) _nameCtrl.text = info.name;
        if (info.points.isNotEmpty) _pointsCtrl.text = info.points.join('\n');
      });
      showSnack(
        context,
        '已抓取：${info.name.isEmpty ? '未识别商品名' : info.name}，卖点 ${info.points.length} 条',
      );
    } catch (e) {
      if (!mounted) return;
      showSnack(context, '抓取失败（${_reason(e)}），不影响手动填写', error: true);
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  /// 抓取商品页：8s 超时、跟随重定向 ≤3、仅 http/https 非私网、HTML、≤2MB。
  Future<_ProductInfo> _scrapeProduct(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme) throw Exception('链接格式不正确');
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') throw Exception('仅支持 http/https 链接');
    final host = uri.host.toLowerCase();
    if (host.isEmpty ||
        host == 'localhost' ||
        host.endsWith('.localhost') ||
        host == '0.0.0.0' ||
        host.startsWith('127.') ||
        host.startsWith('10.') ||
        host.startsWith('192.168.')) {
      throw Exception('不允许访问本机或内网地址');
    }

    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
    ));
    try {
      final resp = await dio.get<ResponseBody>(
        uri.toString(),
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          maxRedirects: 3,
          headers: const {
            'Accept': 'text/html,application/xhtml+xml',
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 (KHTML, like Gecko) Safari/537.36',
          },
          validateStatus: (s) => s != null && s >= 200 && s < 300,
        ),
      );
      final ct = (resp.headers.map['content-type'] ?? const []).join(';').toLowerCase();
      if (!ct.contains('html')) throw Exception('目标页面不是 HTML');
      final bytes = <int>[];
      await for (final chunk in resp.data!.stream) {
        if (bytes.length + chunk.length > 2 * 1024 * 1024) {
          throw Exception('响应超过 2MB');
        }
        bytes.addAll(chunk);
      }
      return _parseProductHtml(utf8.decode(bytes, allowMalformed: true));
    } on DioException catch (e) {
      throw Exception(_dioReason(e));
    }
  }

  static String _dioReason(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return '请求超时';
      case DioExceptionType.badResponse:
        return 'HTTP ${e.response?.statusCode ?? '错误'}';
      case DioExceptionType.badCertificate:
        return '证书校验失败';
      case DioExceptionType.cancel:
        return '请求已取消';
      default:
        return e.error is RedirectException ? '重定向次数超过 3 次' : '网络错误';
    }
  }

  /// 解析顺序：JSON-LD Product → og:title/og:description → <title>。
  static _ProductInfo _parseProductHtml(String html) {
    // 1) JSON-LD "Product"
    final scripts = RegExp(
      r'''<script[^>]*type\s*=\s*["'']application/ld\+json["''][^>]*>(.*?)</script>''',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(html);
    for (final m in scripts) {
      final raw = m.group(1)?.trim() ?? '';
      if (raw.isEmpty) continue;
      dynamic decoded;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        continue;
      }
      final product = _findProductNode(decoded);
      if (product == null) continue;
      final name = (product['name'] ?? '').toString().trim();
      final image = _firstString(product['image']);
      final description = (product['description'] ?? '').toString();
      var price = '';
      final offers = product['offers'];
      if (offers is Map) {
        price = (offers['lowPrice'] ?? offers['price'] ?? '').toString().trim();
      } else if (offers is List) {
        for (final o in offers) {
          if (o is Map) {
            price = (o['lowPrice'] ?? o['price'] ?? '').toString().trim();
            if (price.isNotEmpty) break;
          }
        }
      }
      final points = _splitPoints(description);
      if (name.isNotEmpty || points.isNotEmpty) {
        return _ProductInfo(name, points, imageUrl: image, price: price);
      }
    }

    // 2) og:title / og:image / og:description
    final ogTitle = _metaContent(html, 'og:title');
    final ogImage = _metaContent(html, 'og:image');
    final ogDesc = _metaContent(html, 'og:description');
    if (ogTitle.isNotEmpty || ogDesc.isNotEmpty) {
      return _ProductInfo(ogTitle, _splitPoints(ogDesc), imageUrl: ogImage);
    }

    // 3) <title>
    final tm = RegExp(r'<title[^>]*>(.*?)</title>', caseSensitive: false, dotAll: true)
        .firstMatch(html);
    final title = _unescapeHtml(tm?.group(1) ?? '').trim();
    if (title.isNotEmpty) return _ProductInfo(title, const []);

    throw Exception('页面中未解析到商品信息');
  }

  static Map<String, dynamic>? _findProductNode(dynamic node) {
    if (node is Map) {
      final t = node['@type'];
      final isProduct =
          t == 'Product' || (t is List && t.any((e) => e.toString() == 'Product'));
      if (isProduct) return Map<String, dynamic>.from(node);
      final graph = node['@graph'];
      if (graph is List) {
        for (final g in graph) {
          final hit = _findProductNode(g);
          if (hit != null) return hit;
        }
      }
    } else if (node is List) {
      for (final e in node) {
        final hit = _findProductNode(e);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  static String _firstString(dynamic v) {
    if (v is String) return v.trim();
    if (v is List) {
      for (final e in v) {
        final s = _firstString(e);
        if (s.isNotEmpty) return s;
      }
    }
    return '';
  }

  static List<String> _splitPoints(String s) => s
      .split(RegExp(r'[\r\n]+'))
      .map(_unescapeHtml)
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  static String _metaContent(String html, String prop) {
    for (final m in RegExp('<meta[^>]*>', caseSensitive: false).allMatches(html)) {
      final tag = m.group(0)!;
      final key = RegExp('''(?:property|name)\\s*=\\s*["']([^"']+)["']''',
              caseSensitive: false)
          .firstMatch(tag);
      if (key == null || key.group(1)!.trim().toLowerCase() != prop.toLowerCase()) {
        continue;
      }
      final content =
          RegExp('''content\\s*=\\s*["']([^"']*)["']''', caseSensitive: false)
              .firstMatch(tag);
      if (content != null) return _unescapeHtml(content.group(1) ?? '').trim();
    }
    return '';
  }

  static String _unescapeHtml(String s) => s
      .replaceAll(RegExp(r'&nbsp;', caseSensitive: false), ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  // ================= 文案生成 =================
  /// 调文本接口生成标题/正文/标签；失败抛异常由调用方降级本地模板。
  ///
  /// 走「默认文字模型」→ 所属渠道 API 地址/密钥 → chat/completions
  ///（与网页版 松果绘图-api.js buildChatRequest 一致）。
  Future<_PromoCopy> _requestCopy(
    AppState app, {
    required String product,
    required List<String> points,
  }) async {
    final pair = app.defaultTextPair;
    if (pair == null) {
      throw Exception('请先在「模型配置」中启用一个文字模型');
    }
    final (ch, model) = pair;
    final key = await app.apiKeyFor(ch.id);
    if (key.isEmpty) throw Exception('渠道「${ch.name}」缺少 API 密钥');
    final platformEn = _platformEn[_platform] ?? _platform;
    final pointsText = points.join('; ');
    final promptText =
        'Return JSON only with title, body, tags (string array) for $platformEn. Product: $product. Selling points: ${pointsText.isEmpty ? 'none' : pointsText}';
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 30),
    ));
    // 发起前记请求摘要（#9）：渠道名、模型、prompt 摘要（前 80 字）；不记密钥。
    final brief =
        promptText.length > 80 ? '${promptText.substring(0, 80)}…' : promptText;
    final logId = await ApiCallLog.begin(
      channel: ch.name,
      model: model.id,
      requestSummary: 'chat 文案生成｜prompt：$brief｜参考图 0 张',
    );
    try {
      final resp = await dio.post(
        '${ch.baseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions',
        data: {
          'model': model.id,
          'messages': [
            {
              'role': 'user',
              'content': promptText,
            },
          ],
          'temperature': 0.4,
        },
        options: Options(
          headers: {'Authorization': 'Bearer $key'},
          contentType: 'application/json',
        ),
      );
      final data = resp.data;
      final choices = data is Map ? data['choices'] : null;
      if (choices is! List || choices.isEmpty) throw Exception('文案接口返回格式不正确');
      final message = choices.first is Map ? (choices.first as Map)['message'] : null;
      final content = message is Map ? (message['content'] ?? '').toString() : '';
      if (content.trim().isEmpty) throw Exception('文案接口返回为空');
      // 返回后记响应摘要（#9）。
      await ApiCallLog.finish(
        id: logId,
        statusCode: resp.statusCode,
        responseSummary: '成功，文案已返回',
        ok: true,
      );
      return _parseCopy(content);
    } on DioException catch (e) {
      final text = _dioReason(e);
      await ApiCallLog.finish(
        id: logId,
        statusCode: e.response?.statusCode,
        responseSummary: '失败：$text',
        ok: false,
      );
      throw Exception(text);
    } catch (e) {
      await ApiCallLog.finish(
        id: logId,
        statusCode: null,
        responseSummary: '失败：$e',
        ok: false,
      );
      rethrow;
    }
  }

  /// 去 ```json 围栏、截首尾大括号、jsonDecode 容错。
  static _PromoCopy _parseCopy(String text) {
    var raw = text.trim();
    raw = raw.replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '');
    raw = raw.replaceFirst(RegExp(r'\s*```$'), '');
    Map<String, dynamic>? obj;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) obj = decoded;
    } catch (_) {
      obj = null; // 整体解析失败，改走截取大括号逻辑
    }
    if (obj == null) {
      final s = raw.indexOf('{');
      final t = raw.lastIndexOf('}');
      if (s >= 0 && t > s) {
        try {
          final decoded = jsonDecode(raw.substring(s, t + 1));
          if (decoded is Map<String, dynamic>) obj = decoded;
        } catch (_) {
          obj = null; // 仍解析失败，由调用方降级本地模板
        }
      }
    }
    if (obj == null) throw Exception('文案接口返回无法解析');
    final title = (obj['title'] ?? '').toString().trim();
    final body = (obj['body'] ?? '').toString().trim();
    final tags = <String>[];
    final rawTags = obj['tags'];
    if (rawTags is List) {
      for (final t in rawTags) {
        final tag = t.toString().trim().replaceFirst(RegExp(r'^#+'), '');
        if (tag.isNotEmpty) tags.add(tag);
      }
    }
    if (title.isEmpty && body.isEmpty) throw Exception('文案接口返回缺少标题与正文');
    return _PromoCopy(title, body, tags);
  }

  /// 本地文案模板（文案接口失败时使用）。
  static _PromoCopy _localCopy(String product, List<String> points, String platform) {
    final phrase = _platformPhrases[platform] ?? platform;
    final body = <String>[
      ...points.map((p) => '· $p'),
      '真实体验，值得入手。',
    ].join('\n');
    return _PromoCopy('$product｜$phrase', body, ['好物推荐', '种草', _categoryWord(product)]);
  }

  /// 商品名 → 类目词：去掉规格数字/单位后的核心词。
  static String _categoryWord(String product) {
    final w = product
        .replaceAll(RegExp(r'[0-9０-９]+[a-zA-Z%％]*'), '')
        .replaceAll(RegExp(r'\s+'), '')
        .trim();
    return w.isEmpty ? '好物' : w;
  }

  // ================= 生成主流程 =================
  Future<void> _generate() async {
    final app = context.read<AppState>();
    final product = _nameCtrl.text.trim();
    if (product.isEmpty) {
      showSnack(context, '请填写商品名称', error: true);
      return;
    }
    final points = _points;
    final pointsText = points.join('；');
    final prompt = '电商带货产品摄影，$_style。商品：$product。'
        '卖点：${pointsText.isEmpty ? '品质出众' : pointsText}。不添加任何文字、Logo 或排版。';

    setState(() {
      _status = '已提交后台生成…';
      _statusError = false;
    });

    // 提交后台任务（参数快照），图片在串行队列执行；
    // 文案在任务完成后补生成（见 _syncFromTasks/_fetchCopyFor）。
    await app.tasks.submit(
      pageType: 'promo',
      prompt: prompt,
      params: {
        'mode': 0,
        'feature': 'promo',
        'ratio': '3:4',
        'tier': '1K',
        'detail': '自动',
        'n': 1,
        'product': product,
        'points': points,
        'platform': _platform,
      },
      refPaths: const [],
    );
    if (!mounted) return;
    showSubmittedDialog(context);
    _syncFromTasks();
  }

  /// 任务队列 → 图片/状态回填；任务完成后补生成可编辑文案（见 _fetchCopyFor）。
  void _syncFromTasks() {
    if (!mounted || _tasksHost == null) return;
    final app = _tasksHost!;
    // 「清除数据」之前的任务不参与本页状态回填（本页维度清空，#12）。
    final list = app.tasks
        .tasksFor('promo')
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
    var status = _status;
    var err = _statusError;
    if (running) {
      status = '正在生成带货图…（后台任务：'
          '${t.status == 'queued' ? '排队中' : '生成中'}）';
      err = false;
    } else if (t.status == 'failed') {
      status = '生成失败：$fail';
      err = true;
    } else if (t.status == 'done') {
      if (_copyForRecordId == t.recordId) {
        status = _copyStatus.isEmpty
            ? '生成完成：1 张 3:4 图片 + 可编辑文案'
            : _copyStatus;
        err = _copyStatusError;
      } else {
        status = '图片已生成，正在生成文案…';
        err = false;
      }
    }
    if (_result != rec || _status != status || _statusError != err) {
      setState(() {
        _result = rec;
        _status = status;
        _statusError = err;
      });
    }
    // 任务完成且文案未生成 → 补生成一次。
    if (t.status == 'done' &&
        t.recordId != null &&
        _copyForRecordId != t.recordId) {
      _fetchCopyFor(t.recordId!, t.params);
    }
  }

  /// 任务完成后生成可编辑文案（接口失败降级本地模板）。
  Future<void> _fetchCopyFor(
      String recordId, Map<String, dynamic> params) async {
    final app = _tasksHost;
    if (app == null) return;
    _copyForRecordId = recordId;
    final product = (params['product'] ?? '') as String;
    final points = <String>[
      ...?((params['points'] as List?)?.whereType<String>()),
    ];
    _PromoCopy copy;
    var degraded = '';
    try {
      copy = await _requestCopy(app, product: product, points: points);
    } catch (e) {
      copy = _localCopy(product, points, _platform);
      degraded = _reason(e);
    }
    if (!mounted) return;
    setState(() {
      _titleCtrl.text = copy.title;
      _bodyCtrl.text = copy.body;
      _tags = copy.tags;
      if (degraded.isEmpty) {
        _copyStatus = '生成完成：1 张 3:4 图片 + 可编辑文案';
        _copyStatusError = false;
      } else {
        _copyStatus = '文案接口失败（$degraded），已使用本地文案模板';
        _copyStatusError = true;
      }
      _status = _copyStatus;
      _statusError = _copyStatusError;
    });
    if (degraded.isEmpty) showSnack(context, '带货图文已生成');
  }

  // ================= 结果操作 =================
  Future<void> _copyText() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    final tags = _tags.map((t) => '#$t').join(' ');
    final text = [title, body, tags].where((s) => s.isNotEmpty).join('\n');
    if (text.isEmpty) {
      showSnack(context, '暂无可复制的文案', error: true);
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      showSnack(context, '文案已复制');
    } catch (_) {
      if (!mounted) return;
      showSnack(context, '复制失败，请长按选择文字', error: true);
    }
  }

  Future<void> _save() async {
    if (!_hasImage) {
      showSnack(context, '请先生成图片', error: true);
      return;
    }
    try {
      await Gal.putImage(_result!.imagePaths.first);
      if (!mounted) return;
      showSnack(context, '已保存到相册');
    } catch (e) {
      if (!mounted) return;
      showSnack(context, '保存失败：${_reason(e)}', error: true);
    }
  }

  void _addToChat() {
    if (!_hasImage) {
      showSnack(context, '请先生成图片', error: true);
      return;
    }
    showSnack(context, '已添加到对话（占位功能，暂未接入对话页）');
  }

  // ================= UI =================
  @override
  Widget build(BuildContext context) {
    final canGenerate = _nameCtrl.text.trim().isNotEmpty;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
        // 商品链接（选填）
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardTitle(title: '商品链接', badge: '选填'),
                const FieldLabel(text: '粘贴商品链接，自动抓取商品名与卖点'),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _linkCtrl,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(hintText: 'https://...'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlineAction(
                      text: _fetching ? '抓取中…' : '抓取商品',
                      expanded: false,
                      onPressed: _fetching ? null : _fetchProduct,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text('抓取依赖目标站点允许跨域访问；失败时不影响手动填写',
                    style: TextStyle(fontSize: 12, color: AppColors.textSub)),
              ],
            ),
          ),
        ),

        // 商品信息
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardTitle(title: '商品信息'),
                const FieldLabel(text: '商品名称', required: true),
                TextField(
                  controller: _nameCtrl,
                  decoration:
                      const InputDecoration(hintText: '例如：便携保温咖啡杯 450ml'),
                ),
                const FieldLabel(text: '卖点（每行一条）'),
                TextField(
                  controller: _pointsCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                      hintText: '12 小时保温\n316 不锈钢内胆\n车载杯架适配'),
                ),
                const SizedBox(height: 6),
                const Text('卖点会同时用于生成图片和文案',
                    style: TextStyle(fontSize: 12, color: AppColors.textSub)),
                const FieldLabel(text: '投放平台'),
                ChipsGroup(
                  options: _platforms,
                  value: _platform,
                  onChanged: (v) => setState(() => _platform = v),
                ),
                const SizedBox(height: 6),
                Text('当前风格：$_style',
                    style: const TextStyle(fontSize: 12, color: AppColors.textSub)),
              ],
            ),
          ),
        ),

        // 生成
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 8),
                Text(_status,
                    style: TextStyle(
                        fontSize: 12,
                        color: _statusError ? AppColors.danger : AppColors.textSub)),
              ],
            ),
          ),
        ),

        // 本页任务（后台队列）
        PageTaskCard(pageType: 'promo', clearedAt: _clearedAt),

        // 带货图文结果（生成后可编辑）
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardTitle(title: '带货图文结果', badge: '生成后可编辑'),
                const SizedBox(height: 6),
                // 当前文案模型（渠道/模型名）：走「默认文字模型」配置
                Text(
                  '当前文案模型：${context.watch<AppState>().defaultTextLabel}',
                  style:
                      const TextStyle(fontSize: 11, color: AppColors.textSub),
                ),
                const SizedBox(height: 10),
                if (_result == null)
                  Container(
                    height: 160,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.bg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text('生成的带货图文将显示在这里',
                        style:
                            TextStyle(fontSize: 13, color: AppColors.textSub)),
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 生成结果图铺满内容区宽度，高度按原比例自适应（#6）
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: _hasImage
                            ? Image.file(File(_result!.imagePaths.first),
                                width: double.infinity, fit: BoxFit.fitWidth)
                            : Container(
                                height: 160,
                                color: AppColors.bg,
                                alignment: Alignment.center,
                                child: const Icon(Icons.image_outlined,
                                    color: AppColors.textSub),
                              ),
                      ),
                      const SizedBox(height: 10),
                      // 可编辑文案块
                      Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('标题（可编辑）',
                                style: TextStyle(
                                    fontSize: 11, color: AppColors.textSub)),
                            const SizedBox(height: 4),
                            TextField(
                              controller: _titleCtrl,
                              style: const TextStyle(fontSize: 13),
                              decoration: const InputDecoration(
                                  hintText: '生成后可编辑', isDense: true),
                            ),
                            const SizedBox(height: 8),
                            const Text('正文（可编辑）',
                                style: TextStyle(
                                    fontSize: 11, color: AppColors.textSub)),
                            const SizedBox(height: 4),
                            TextField(
                              controller: _bodyCtrl,
                              maxLines: 5,
                              style: const TextStyle(fontSize: 13),
                              decoration: const InputDecoration(
                                  hintText: '生成后可编辑', isDense: true),
                            ),
                            const SizedBox(height: 8),
                            const Text('话题标签',
                                style: TextStyle(
                                    fontSize: 11, color: AppColors.textSub)),
                            const SizedBox(height: 4),
                            if (_tags.isEmpty)
                              const Text('（暂无标签）',
                                  style: TextStyle(
                                      fontSize: 12, color: AppColors.textSub))
                            else
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: _tags
                                    .map((t) => Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: AppColors.primaryLight,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text('#$t',
                                              style: const TextStyle(
                                                  fontSize: 12,
                                                  color: AppColors.primary)),
                                        ))
                                    .toList(),
                              ),
                          ],
                        ),
                    ],
                  ),
                const SizedBox(height: 10),
                // 按钮行
                Row(
                  children: [
                    Expanded(child: OutlineAction(text: '复制文案', onPressed: _copyText)),
                    const SizedBox(width: 8),
                    Expanded(child: OutlineAction(text: '保存图片', onPressed: _save)),
                    const SizedBox(width: 8),
                    Expanded(child: OutlineAction(text: '添加到对话', onPressed: _addToChat)),
                  ],
                ),
                const SizedBox(height: 6),
                const Text('复制的是屏幕上当前显示的文案，不是模型原文；改完再复制即可直接发布',
                    style: TextStyle(fontSize: 12, color: AppColors.textSub)),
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
        if (canGenerate) _generate();
      },
    ),
  ],
);
  }
}

/// 卡片标题：左侧 4×16px 蓝竖条 + 标题 + 徽标（选填/生成后可编辑）。
class _CardTitle extends StatelessWidget {
  final String title;
  final String badge;

  const _CardTitle({required this.title, this.badge = ''});

  @override
  Widget build(BuildContext context) => Row(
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
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (badge.isNotEmpty) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(badge,
                  style: const TextStyle(fontSize: 11, color: AppColors.primary)),
            ),
          ],
        ],
      );
}
