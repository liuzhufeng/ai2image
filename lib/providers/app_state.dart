import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/api_channel.dart';
import '../models/gen_record.dart';
import '../models/wardrobe.dart';
import '../services/api_service.dart';
import '../services/gen_task_service.dart';
import '../services/storage_service.dart';

/// 全局状态：渠道配置、API 密钥、全局默认模型、生成记录。
class AppState extends ChangeNotifier {
  final StorageService storage = StorageService();
  final ApiService api = ApiService();

  /// 后台生成任务队列（串行执行；任务变更时联动 notifyListeners）。
  late final GenTaskService tasks =
      GenTaskService(storage, runGenerate, notifyListeners);

  List<ApiChannel> channels = [];
  List<GenerationRecord> records = [];

  /// 服饰库（换装写真）。
  List<WardrobeItem> wardrobe = [];
  String defaultChannelId = '';
  String defaultModelId = '';

  /// 全局默认文字模型，格式 '渠道id|模型id'（带货图文的文案生成用）。
  String defaultTextModel = '';

  /// 各生成页「清除数据」的时刻（毫秒），按 pageType 持久化（#1 #6：
  /// 清除后刷新/杀进程重进，本页任务与生成结果都不再回显）。
  Map<String, int> pageCleared = {};

  bool loaded = false;

  // ================= 初始化 =================
  Future<void> init() async {
    channels = await storage.loadChannels();
    records = await storage.loadRecords();
    records.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    wardrobe = await storage.loadWardrobe();
    pageCleared = await storage.loadPageCleared();
    final settings = await storage.loadSettings();
    defaultChannelId = (settings['defaultChannelId'] ?? '').toString();
    defaultModelId = (settings['defaultModelId'] ?? '').toString();
    defaultTextModel = (settings['defaultTextModel'] ?? '').toString();
    if (defaultChannelId.isEmpty && channels.isNotEmpty) {
      final first = channels.first;
      if (first.models.isNotEmpty) {
        defaultChannelId = first.id;
        defaultModelId = first.models.first.id;
      }
    }
    final migrated = await _migrateLegacyPromptApi(settings);
    await tasks.load(); // 遗留 queued/running 任务标 failed（可重试）
    loaded = true;
    if (migrated) {
      await storage.saveChannels(channels);
      await _persistDefault();
    }
    notifyListeners();
  }

  /// 旧版「文案模型」（settings.promptApi：接口地址/密钥/模型名）平滑迁移：
  /// 转为一个文字模型条目（isImageModel=false 的启发式不适用，直接按文字模型登记），
  /// 迁移后删除 promptApi 字段；任何解析失败都静默忽略，绝不抛错。
  ///
  /// 迁移规则与网页版 松果绘图-api.js normalizeSettings 保持一致：
  /// - 全渠道均无文字模型且 promptApi.model 有值时才迁移；
  /// - 有 promptApi.apiUrl → 独立渠道 {id:'prompt-legacy', name:'文案接口'}；
  /// - 否则挂到默认渠道（或第一个渠道）的 textModels 上。
  Future<bool> _migrateLegacyPromptApi(Map<String, dynamic> settings) async {
    if (!settings.containsKey('promptApi')) return false;
    var changed = false;
    try {
      final raw = settings['promptApi'];
      Map<String, dynamic>? legacy;
      if (raw is Map) {
        legacy = raw.map((k, v) => MapEntry(k.toString(), v));
      } else if (raw is String && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          legacy = decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      }
      final hasText = channels.any((c) => c.textModels.isNotEmpty);
      final model = (legacy?['model'] ?? '').toString().trim();
      if (!hasText && legacy != null && model.isNotEmpty) {
        final apiUrl = (legacy['apiUrl'] ?? '').toString().trim();
        final apiKey = (legacy['apiKey'] ?? '').toString();
        final entry = AiModel(id: model, alias: '文案模型', enabled: true);
        if (apiUrl.isNotEmpty) {
          channels.add(ApiChannel(
            id: 'prompt-legacy',
            name: '文案接口',
            baseUrl: apiUrl,
            textModels: [entry],
          ));
          await storage.writeKey('prompt-legacy', apiKey);
          defaultTextModel = 'prompt-legacy|$model';
        } else {
          ApiChannel? host;
          for (final c in channels) {
            if (c.id == defaultChannelId) host = c;
          }
          host ??= channels.isNotEmpty ? channels.first : null;
          if (host != null) {
            host.textModels.add(entry);
            defaultTextModel = '${host.id}|$model';
          }
        }
        changed = true;
      }
      settings.remove('promptApi');
      changed = true;
    } catch (_) {
      // 迁移失败不阻断启动
    }
    return changed;
  }

  // ================= 渠道 CRUD =================
  Future<String> apiKeyFor(String channelId) async =>
      await storage.readKey(channelId) ?? '';

  Future<ApiChannel> addChannel({
    required String name,
    required String baseUrl,
    required String apiKey,
  }) async {
    final ch = ApiChannel(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: name,
      baseUrl: baseUrl,
    );
    channels.add(ch);
    await storage.writeKey(ch.id, apiKey);
    await storage.saveChannels(channels);
    if (defaultChannelId.isEmpty) {
      defaultChannelId = ch.id;
      await _persistDefault();
    }
    notifyListeners();
    return ch;
  }

  Future<void> updateChannel(
    ApiChannel ch, {
    required String name,
    required String baseUrl,
    String? apiKey, // null=不改
  }) async {
    ch.name = name;
    ch.baseUrl = baseUrl;
    if (apiKey != null && apiKey.isNotEmpty) {
      await storage.writeKey(ch.id, apiKey);
    }
    await storage.saveChannels(channels);
    notifyListeners();
  }

  Future<void> deleteChannel(ApiChannel ch) async {
    channels.removeWhere((e) => e.id == ch.id);
    await storage.deleteKey(ch.id);
    await storage.saveChannels(channels);
    await normalizeDefaults();
    notifyListeners();
  }

  Future<void> persistModels() async {
    await storage.saveChannels(channels);
    notifyListeners();
  }

  // ================= 默认模型（全局） =================
  void setDefault(String channelId, String modelId) {
    defaultChannelId = channelId;
    defaultModelId = modelId;
    _persistDefault();
    notifyListeners();
  }

  /// 设置全局默认文字模型（'渠道id|模型id'）。
  void setDefaultText(String channelId, String modelId) {
    defaultTextModel = '$channelId|$modelId';
    _persistDefault();
    notifyListeners();
  }

  /// 校正全局默认：渠道/模型被删除或取消勾选后自动回退到第一个可用组合。
  Future<void> normalizeDefaults() async {
    final pairs = allPairs;
    if (!pairs
        .any((p) => p.$1.id == defaultChannelId && p.$2.id == defaultModelId)) {
      if (pairs.isNotEmpty) {
        defaultChannelId = pairs.first.$1.id;
        defaultModelId = pairs.first.$2.id;
      } else {
        defaultChannelId = '';
        defaultModelId = '';
      }
    }
    final tp = allTextPairs;
    if (!tp.any((p) => '${p.$1.id}|${p.$2.id}' == defaultTextModel)) {
      defaultTextModel =
          tp.isNotEmpty ? '${tp.first.$1.id}|${tp.first.$2.id}' : '';
    }
    await _persistDefault();
    notifyListeners();
  }

  Future<void> _persistDefault() => storage.saveSettings({
        'defaultChannelId': defaultChannelId,
        'defaultModelId': defaultModelId,
        'defaultTextModel': defaultTextModel,
      });

  // ================= 配置导出/导入（换机迁移） =================
  /// 导出配置 JSON：渠道、图片/文字模型、别名、默认模型与 API 密钥。
  Future<String> exportConfigJson() async {
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final chans = <Map<String, dynamic>>[];
    for (final ch in channels) {
      final m = ch.toJson();
      m['apiKey'] = await storage.readKey(ch.id) ?? '';
      chans.add(m);
    }
    return jsonEncode({
      'app': 'songguo_huitu',
      'kind': 'api-config',
      'version': 2,
      'exportedAt':
          '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}',
      'defaultChannelId': defaultChannelId,
      'defaultModelId': defaultModelId,
      'defaultTextModel': defaultTextModel,
      'channels': chans,
    });
  }

  /// 导入配置（按渠道 id 合并：同 id 覆盖，其他保留）。返回结果摘要。
  Future<String> importConfigJson(String text) async {
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic> || decoded['channels'] is! List) {
      throw Exception('配置文件格式不正确');
    }
    var added = 0, updated = 0, keys = 0;
    for (final e in decoded['channels'] as List) {
      if (e is! Map<String, dynamic>) continue;
      try {
        final ch = ApiChannel.fromJson(e);
        if (ch.name.isEmpty ||
            ch.baseUrl.isEmpty ||
            (ch.models.isEmpty && ch.textModels.isEmpty)) {
          continue;
        }
        final old = channels.where((x) => x.id == ch.id).firstOrNull;
        if (old != null) {
          old.name = ch.name;
          old.baseUrl = ch.baseUrl;
          old.models = ch.models;
          old.textModels = ch.textModels;
          updated++;
        } else {
          channels.add(ch);
          added++;
        }
        final key = (e['apiKey'] ?? '') as String;
        if (key.isNotEmpty) {
          await storage.writeKey(ch.id, key);
          keys++;
        }
      } catch (_) {
        continue;
      }
    }
    if (added + updated == 0) {
      throw Exception('文件中没有有效的渠道配置');
    }

    // 旧版「文案模型」字段随文件导入时同样平滑迁移为文字模型条目。
    await _migrateLegacyPromptApi(decoded);
    await storage.saveChannels(channels);

    // 默认模型：导入文件的默认有效则采用；否则当前默认失效时取第一个组合
    final dc = (decoded['defaultChannelId'] ?? '') as String;
    final dm = (decoded['defaultModelId'] ?? '') as String;
    final dt = (decoded['defaultTextModel'] ?? '').toString();
    final pairs = allPairs;
    bool validPair(String c, String m) =>
        pairs.any((p) => p.$1.id == c && p.$2.id == m);
    if (validPair(dc, dm)) {
      defaultChannelId = dc;
      defaultModelId = dm;
    } else if (!validPair(defaultChannelId, defaultModelId) &&
        pairs.isNotEmpty) {
      defaultChannelId = pairs.first.$1.id;
      defaultModelId = pairs.first.$2.id;
    }

    // 默认文字模型：同上校验；迁移产生的 defaultTextModel 优先保留
    final tPairs = allTextPairs;
    bool validTextPair(String v) => tPairs
        .any((p) => p.$1.id == v.split('|').first && p.$2.id == v.split('|').last);
    if (defaultTextModel.isEmpty && dt.isNotEmpty) defaultTextModel = dt;
    if (!validTextPair(defaultTextModel)) {
      defaultTextModel =
          tPairs.isNotEmpty ? '${tPairs.first.$1.id}|${tPairs.first.$2.id}' : '';
    }
    await _persistDefault();
    notifyListeners();
    return '导入完成：新增 $added 个渠道、更新 $updated 个，写入密钥 $keys 个';
  }

  /// (渠道, 模型) 展示列表：渠道名 / 模型名（仅已勾选启用的图片模型）。
  List<(ApiChannel, AiModel)> get allPairs {
    final out = <(ApiChannel, AiModel)>[];
    for (final ch in channels) {
      for (final m in ch.models) {
        if (m.enabled) out.add((ch, m));
      }
    }
    return out;
  }

  /// 已启用的文字 (渠道, 模型) 列表（全局默认文字模型下拉框用）。
  List<(ApiChannel, AiModel)> get allTextPairs => [
        for (final ch in channels)
          for (final m in ch.textModels)
            if (m.enabled) (ch, m),
      ];

  /// 当前解析出的文字模型：优先 defaultTextModel 精确命中，
  /// 失效则回退第一个已启用的文字模型；全部没有返回 null。
  (ApiChannel, AiModel)? get defaultTextPair {
    final pairs = allTextPairs;
    for (final p in pairs) {
      if ('${p.$1.id}|${p.$2.id}' == defaultTextModel) return p;
    }
    return pairs.isNotEmpty ? pairs.first : null;
  }

  /// 当前文案模型展示名：「渠道名 / 模型名」，未配置为 '未配置'。
  String get defaultTextLabel {
    final p = defaultTextPair;
    if (p == null) return '未配置';
    return '${p.$1.name} / ${p.$2.label}';
  }

  String get defaultLabel {
    final ch = channels.where((e) => e.id == defaultChannelId).firstOrNull;
    if (ch == null || defaultModelId.isEmpty) return '未配置';
    final m = ch.models.where((e) => e.id == defaultModelId).firstOrNull;
    if (m == null) return '${ch.name} / 未选模型';
    return '${ch.name} / ${m.id}';
  }

  // ================= 生成 =================
  /// 生成一张图。成功返回记录；失败也落一条失败记录并抛出异常文案。
  /// 二期元数据（feature/workflow/refName/project*/slot*）可选，旧调用不传即为空。
  Future<GenerationRecord> generate({
    required int mode, // 0=文生图 1=图生图（兼容旧调用）
    String feature = '', // txt/img/ecommerce/aplus/outfit/replica/promo
    required String prompt,
    required String ratio,
    required String tier,
    required String detail,
    String? channelId,
    String? modelId,
    List<String>? refPaths,
    List<String>? refSlotKeys, // 第 12 轮：与 refPaths 平行的槽位键（换装写真回填用）
    int n = 1,
    String workflow = '', // '' | 'ecommerce' | 'replica'
    String refName = '',
    String projectId = '',
    String projectName = '',
    String slotKey = '',
    String slotLabel = '',
  }) async {
    final submittedAt = DateTime.now().millisecondsSinceEpoch;
    channelId ??= defaultChannelId;
    modelId ??= defaultModelId;
    final ch = channels.where((e) => e.id == channelId).firstOrNull;
    final model = ch?.models.where((e) => e.id == modelId).firstOrNull;
    if (ch == null || model == null) {
      throw Exception('请先在「模型配置」中配置渠道与模型');
    }

    final apiKey = await storage.readKey(ch.id) ?? '';
    if (apiKey.isEmpty) {
      throw Exception('渠道「${ch.name}」缺少 API 密钥，请到「模型配置」填写');
    }

    String? quality;
    if (detail == '标准') quality = 'standard';
    if (detail == '高清') quality = 'hd';

    final size = ApiService.sizeFor(tier, ratio);
    final id = DateTime.now().millisecondsSinceEpoch.toString();

    GenerationRecord rec({
      required bool success,
      String errorMsg = '',
      List<String> imagePaths = const [],
    }) =>
        GenerationRecord(
          id: id,
          mode: mode,
          feature: feature,
          prompt: prompt,
          ratio: ratio,
          tier: tier,
          detail: detail,
          channelName: ch.name,
          modelName: model.id,
          createdAt: DateTime.now().millisecondsSinceEpoch,
          submittedAt: submittedAt,
          success: success,
          errorMsg: errorMsg,
          imagePaths: imagePaths,
          refPaths: refPaths ?? [],
          refSlotKeys: refSlotKeys ?? [],
          workflow: workflow,
          refName: refName,
          projectId: projectId,
          projectName: projectName,
          slotKey: slotKey,
          slotLabel: slotLabel,
        );

    try {
      final results = await api.generate(
        baseUrl: ch.baseUrl,
        apiKey: apiKey,
        model: model.id,
        prompt: prompt,
        size: size,
        quality: quality,
        n: n,
        refPaths: refPaths,
        channelName: ch.name,
      );

      // 结果落盘（n>1 时多张逐张保存：首张 id.png，其余 id_2.png、id_3.png…）
      final genDir = await storage.genDirPath();
      final imagePaths = <String>[];
      for (var i = 0; i < results.length; i++) {
        final result = results[i];
        final savePath = i == 0
            ? '$genDir${Platform.pathSeparator}$id.png'
            : '$genDir${Platform.pathSeparator}${id}_${i + 1}.png';
        if (result.bytes != null) {
          await File(savePath).writeAsBytes(result.bytes!);
        } else {
          await api.downloadTo(result.url!, savePath);
        }
        imagePaths.add(savePath);
      }

      final record = rec(success: true, imagePaths: imagePaths);
      records.insert(0, record);
      await storage.saveRecords(records);
      notifyListeners();
      return record;
    } catch (e) {
      var msg = e.toString();
      if (msg.startsWith('Exception: ')) msg = msg.substring(11);
      final record = rec(success: false, errorMsg: msg);
      records.insert(0, record);
      await storage.saveRecords(records);
      notifyListeners();
      throw Exception(msg);
    }
  }

  /// 生成引擎（后台任务队列 GenTaskService 调用；页面不再直接调 api.generate）：
  /// 参数快照 → 调用生成，历史记录复用 generate 现有写入逻辑（含失败记录）。
  /// params 约定键：mode/feature/ratio/tier/detail/channelId/modelId/n/
  /// workflow/refName/projectId/projectName/slotKey/slotLabel。
  /// 锚定解析：refPaths 为空且 params['refFromSlotKey'] 非空时
  ///（电商套图同批次主图任务的结果），取该 slotKey 最新成功任务的首图作参考。
  /// 注意：返回 GenerationRecord（设计稿为 `List<String>`），以便任务拿到 recordId。
  Future<GenerationRecord> runGenerate(
    String pageType,
    String prompt,
    Map<String, dynamic> params,
    List<String> refPaths,
  ) async {
    String str(String key, [String fallback = '']) =>
        (params[key] ?? fallback).toString();
    var refs = refPaths;
    if (refs.isEmpty) {
      final fromSlot = params['refFromSlotKey'];
      if (fromSlot is String && fromSlot.isNotEmpty) {
        final projectId = str('projectId');
        final anchor = tasks.allTasks
            .where((t) =>
                t.status == 'done' &&
                t.recordId != null &&
                (t.params['slotKey'] ?? '') == fromSlot &&
                (t.params['projectId'] ?? '') == projectId)
            .lastOrNull;
        final imgPath = anchor == null
            ? null
            : records
                .where((r) => r.id == anchor.recordId)
                .lastOrNull
                ?.imagePaths
                .firstOrNull;
        if (imgPath == null || !File(imgPath).existsSync()) {
          throw Exception('主图任务未完成，无法生成该图，请先生成主图');
        }
        refs = [imgPath];
      }
    }
    return generate(
      mode: (params['mode'] as int?) ?? 0,
      feature: str('feature', pageType),
      prompt: prompt,
      ratio: str('ratio', '1:1'),
      tier: str('tier', '自动'),
      detail: str('detail', '自动'),
      channelId: params['channelId'] as String?,
      modelId: params['modelId'] as String?,
      refPaths: refs.isEmpty ? null : refs,
      // 第 12 轮：槽位键快照（params['refSlotKeys']），「再次生成」按槽位回填
      refSlotKeys: (params['refSlotKeys'] as List?)
          ?.map((e) => e.toString())
          .toList(),
      n: (params['n'] as int?) ?? 1,
      workflow: str('workflow'),
      refName: str('refName'),
      projectId: str('projectId'),
      projectName: str('projectName'),
      slotKey: str('slotKey'),
      slotLabel: str('slotLabel'),
    );
  }

  // ================= 服饰库（换装写真） =================
  /// 服饰库上限 500 件；单图 > 10MB 拒绝。
  static const wardrobeLimit = 500;
  static const wardrobeMaxImageBytes = 10 * 1024 * 1024;

  /// 把照片复制为应用内文件存储（image_picker 的临时文件会被系统清理）。
  /// 统一规范化：非支持格式（如 HEIC）自动转码为 PNG/JPEG，扩展名以内容为准。
  Future<String> _importWardrobePhoto(String srcPath, String id) async {
    final src = File(srcPath);
    final len = await src.length();
    if (len > wardrobeMaxImageBytes) throw Exception('单张图片不能超过 10MB');
    final dir = await storage.wardrobeDirPath();
    return ApiService.normalizeImageFile(srcPath, dir, id);
  }

  Future<void> _deleteWardrobePhoto(String path) async {
    if (path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 新增服饰：名称必填（空名拒绝）、照片必填、上限 500 件。
  Future<WardrobeItem> addWardrobeItem({
    required String name,
    required String cat,
    required List<String> colors,
    required String note,
    required String photoPath,
  }) async {
    if (wardrobe.length >= wardrobeLimit) {
      throw Exception('服饰库已满 500 件，请先删除部分再添加');
    }
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw Exception('请填写服饰名称');
    if (photoPath.isEmpty) throw Exception('请上传服饰照片');
    final id = 'wd-${DateTime.now().millisecondsSinceEpoch}';
    final img = await _importWardrobePhoto(photoPath, id);
    final item = WardrobeItem(
      id: id,
      name: trimmed,
      cat: cat,
      colors: List.of(colors),
      note: note,
      img: img,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    wardrobe.add(item);
    await storage.saveWardrobe(wardrobe);
    notifyListeners();
    return item;
  }

  /// 编辑服饰：photoPath 为空表示沿用原照片。
  Future<void> updateWardrobeItem(
    WardrobeItem item, {
    required String name,
    required String cat,
    required List<String> colors,
    required String note,
    String photoPath = '',
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw Exception('请填写服饰名称');
    item.name = trimmed;
    item.cat = cat;
    item.colors = List.of(colors);
    item.note = note;
    if (photoPath.isNotEmpty) {
      final old = item.img;
      item.img = await _importWardrobePhoto(photoPath, item.id);
      if (old != item.img) await _deleteWardrobePhoto(old);
    }
    await storage.saveWardrobe(wardrobe);
    notifyListeners();
  }

  /// 删除服饰（含照片文件）。
  Future<void> deleteWardrobeItem(String id) async {
    final i = wardrobe.indexWhere((e) => e.id == id);
    if (i < 0) return;
    final img = wardrobe[i].img;
    wardrobe.removeAt(i);
    await storage.saveWardrobe(wardrobe);
    notifyListeners();
    await _deleteWardrobePhoto(img);
  }

  // ================= 清除数据 / 清除日志 =================
  /// 某页「清除数据」时刻（毫秒；0 = 从未清除）。
  int clearedAtOf(String pageType) => pageCleared[pageType] ?? 0;

  /// 清除某页数据（#1 #6）：移除该页后台任务及其参考图快照，并持久化清空时间。
  /// 历史记录与模型配置不受影响（生成记录页仍可查看/删除作品）。
  Future<int> clearPageData(String pageType) async {
    await tasks.clearTasksOf(pageType);
    final ts = DateTime.now().millisecondsSinceEpoch;
    pageCleared[pageType] = ts;
    await storage.savePageCleared(pageCleared);
    notifyListeners();
    return ts;
  }

  /// 清除全部 API 调用日志（#2：只清日志）。
  Future<void> clearLogs() async {
    await storage.saveLogs(const []);
    notifyListeners();
  }

  /// 清除日志 + 全部生成记录（#2：系统日志页「清除日志」）。
  /// 一并清空任务队列与各页清空时间；模型配置、服饰库不受影响。
  Future<void> clearLogsAndRecords() async {
    await clearLogs();
    pageCleared.clear();
    await storage.savePageCleared(pageCleared);
    await tasks.clearAllTasks();
    await clearRecords();
    notifyListeners();
  }

  // ================= 记录管理 =================
  /// 删除记录并清除其本地图片数据（生成结果图 + 参考图副本 + 任务参考图快照；
  /// 若某文件仍被其它记录作为结果图引用则保留）。
  Future<void> deleteRecord(String id) async {
    final recs = records.where((e) => e.id == id).toList();
    records.removeWhere((e) => e.id == id);
    await storage.saveRecords(records);
    final keep = <String>{for (final r in records) ...r.imagePaths};
    for (final r in recs) {
      for (final p in {...r.imagePaths, ...r.refPaths}) {
        if (keep.contains(p)) continue;
        try {
          final f = File(p);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    // 任务参考图快照目录一并清理（#14：记录删 + 应用内图片文件删）。
    await tasks.cleanupRefsOfRecord(id);
    notifyListeners();
  }

  /// 未查看的生成成功记录数（第 13 轮：「我的」tab 与「生成记录」菜单行角标数据源）。
  int get unviewedCount =>
      records.where((r) => r.success && !r.viewed).length;

  /// 标记某条记录已查看（生成记录页点开详情后调用），角标随之减少。
  Future<void> markRecordViewed(String id) async {
    final r = records.where((e) => e.id == id).firstOrNull;
    if (r == null || r.viewed) return;
    final idx = records.indexOf(r);
    records[idx] = GenerationRecord(
      id: r.id,
      mode: r.mode,
      feature: r.feature,
      prompt: r.prompt,
      ratio: r.ratio,
      tier: r.tier,
      detail: r.detail,
      channelName: r.channelName,
      modelName: r.modelName,
      createdAt: r.createdAt,
      submittedAt: r.submittedAt,
      success: r.success,
      errorMsg: r.errorMsg,
      imagePaths: r.imagePaths,
      refPaths: r.refPaths,
      workflow: r.workflow,
      refName: r.refName,
      projectId: r.projectId,
      projectName: r.projectName,
      slotKey: r.slotKey,
      slotLabel: r.slotLabel,
      viewed: true,
    );
    await storage.saveRecords(records);
    notifyListeners();
  }

  /// 「再次生成」回填：按渠道名 + 模型 id 找渠道|模型对（找不到返回 null，回退默认）。
  String? pairOf(String channelName, String modelName) {
    for (final p in allPairs) {
      if (p.$1.name == channelName && p.$2.id == modelName) {
        return '${p.$1.id}|${p.$2.id}';
      }
    }
    return null;
  }

  /// 清空全部：删除全部本地记录与应用内图片文件（含 gen 目录残留、
  /// 已完结任务的参考图快照、系统缓存里的图片副本）；
  /// 已保存到手机相册的照片不受影响（#14）。
  Future<void> clearRecords() async {
    for (final r in records) {
      for (final p in {...r.imagePaths, ...r.refPaths}) {
        try {
          final f = File(p);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    records.clear();
    await storage.saveRecords(records);
    // 生成图目录残留（孤儿文件）一并清空。
    try {
      final gen = Directory(await storage.genDirPath());
      if (await gen.exists()) {
        await for (final e in gen.list()) {
          try {
            await e.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
    // 已完结任务的参考图快照目录清理（进行中/排队/失败任务保留，供续跑与重试）。
    await tasks.cleanupFinishedRefs();
    // 系统缓存中的图片副本（导出/拼图临时文件）一并物理删除。
    try {
      final tmp = await getTemporaryDirectory();
      await for (final e in tmp.list()) {
        if (e is! File) continue;
        final lower = e.path.toLowerCase();
        if (lower.endsWith('.png') ||
            lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.webp')) {
          try {
            await e.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
    notifyListeners();
  }
}
