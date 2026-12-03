import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../models/api_channel.dart';
import '../models/gen_record.dart';
import '../models/wardrobe.dart';

/// 本地持久化：渠道/记录/设置存 JSON 文件，API 密钥存系统安全存储。
class StorageService {
  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  Directory? _root;

  Future<Directory> _dir() async {
    if (_root != null) return _root!;
    final docs = await getApplicationDocumentsDirectory();
    final d = Directory('${docs.path}/songguo');
    if (!await d.exists()) await d.create(recursive: true);
    final gen = Directory('${d.path}/gen');
    if (!await gen.exists()) await gen.create(recursive: true);
    final wardrobe = Directory('${d.path}/wardrobe');
    if (!await wardrobe.exists()) await wardrobe.create(recursive: true);
    final libimg = Directory('${d.path}/libimg');
    if (!await libimg.exists()) await libimg.create(recursive: true);
    _root = d;
    return d;
  }

  Future<String> genDirPath() async => '${(await _dir()).path}/gen';

  /// 服饰库照片目录（应用内文件存储）。
  Future<String> wardrobeDirPath() async => '${(await _dir()).path}/wardrobe';

  /// 场景库/光影库素材落盘目录。
  Future<String> libDirPath() async => '${(await _dir()).path}/libimg';

  /// 后台生成任务的参考图副本目录（`tasks/<taskId>/`）。
  Future<String> tasksDirPath() async {
    final d = await _dir();
    final t = Directory('${d.path}/tasks');
    if (!await t.exists()) await t.create(recursive: true);
    return t.path;
  }

  /// 后台生成任务状态文件（tasks.json）。
  Future<String> tasksFilePath() async => '${(await _dir()).path}/tasks.json';

  // ---------- 「清除数据」按页清空时间（#1 #6） ----------
  /// 各页清空时间戳文件（page_cleared.json）：`{ "txt2img": 1733…, … }`。
  /// 持久化后刷新/杀进程重进仍生效，旧任务与旧结果不再回显。
  Future<String> pageClearedFilePath() async =>
      '${(await _dir()).path}/page_cleared.json';

  /// 读取各页清空时间（毫秒）；文件缺失/损坏返回空 Map。
  Future<Map<String, int>> loadPageCleared() async {
    final d = await _dir();
    final f = File('${d.path}/page_cleared.json');
    if (!await f.exists()) return {};
    try {
      final raw = jsonDecode(await f.readAsString());
      if (raw is! Map) return {};
      final out = <String, int>{};
      raw.forEach((k, v) {
        final n = v is int ? v : int.tryParse('$v');
        if (n != null && n > 0) out[k.toString()] = n;
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> savePageCleared(Map<String, int> map) async {
    final d = await _dir();
    final f = File('${d.path}/page_cleared.json');
    await f.writeAsString(jsonEncode(map));
  }

  // ---------- 渠道 ----------
  Future<List<ApiChannel>> loadChannels() async {
    final d = await _dir();
    final f = File('${d.path}/channels.json');
    if (!await f.exists()) return [];
    try {
      final list = jsonDecode(await f.readAsString()) as List;
      return list
          .map((e) => ApiChannel.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveChannels(List<ApiChannel> channels) async {
    final d = await _dir();
    final f = File('${d.path}/channels.json');
    await f.writeAsString(
        jsonEncode(channels.map((e) => e.toJson()).toList()));
  }

  // ---------- API 密钥（安全存储） ----------
  Future<String?> readKey(String channelId) =>
      _secure.read(key: 'apikey_$channelId');

  Future<void> writeKey(String channelId, String key) =>
      _secure.write(key: 'apikey_$channelId', value: key);

  Future<void> deleteKey(String channelId) =>
      _secure.delete(key: 'apikey_$channelId');

  // ---------- 生成记录 ----------
  Future<List<GenerationRecord>> loadRecords() async {
    final d = await _dir();
    final f = File('${d.path}/records.json');
    if (!await f.exists()) return [];
    try {
      final list = jsonDecode(await f.readAsString()) as List;
      return list
          .map((e) => GenerationRecord.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveRecords(List<GenerationRecord> records) async {
    final d = await _dir();
    final f = File('${d.path}/records.json');
    await f.writeAsString(
        jsonEncode(records.map((e) => e.toJson()).toList()));
  }

  // ---------- API 调用日志（#9：环形队列最多 30 条） ----------
  /// 日志文件路径（应用文档目录 logs.json）。
  Future<String> logsFilePath() async => '${(await _dir()).path}/logs.json';

  /// 读取 API 调用日志（文件损坏时返回空列表）。
  Future<List<Map<String, dynamic>>> loadLogs() async {
    final d = await _dir();
    final f = File('${d.path}/logs.json');
    if (!await f.exists()) return [];
    try {
      final list = jsonDecode(await f.readAsString()) as List;
      return [for (final e in list) Map<String, dynamic>.from(e as Map)];
    } catch (_) {
      return [];
    }
  }

  /// 保存 API 调用日志：环形队列，超 30 条只留最近 30（新进旧出）。
  Future<void> saveLogs(List<Map<String, dynamic>> logs) async {
    final kept = logs.length > 30 ? logs.sublist(logs.length - 30) : logs;
    final d = await _dir();
    final f = File('${d.path}/logs.json');
    await f.writeAsString(jsonEncode(kept));
  }

  // ---------- 服饰库（换装写真） ----------
  Future<List<WardrobeItem>> loadWardrobe() async {
    final d = await _dir();
    final f = File('${d.path}/wardrobe.json');
    if (!await f.exists()) return [];
    try {
      final list = jsonDecode(await f.readAsString()) as List;
      return list
          .map((e) => WardrobeItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveWardrobe(List<WardrobeItem> items) async {
    final d = await _dir();
    final f = File('${d.path}/wardrobe.json');
    await f.writeAsString(
        jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  // ---------- 设置（默认模型等） ----------
  /// 读取全局设置（settings.json）。
  ///
  /// 返回原始 JSON 值（dynamic）：旧数据里的嵌套对象（如遗留 promptApi）
  /// 不会被拍平成字符串，便于平滑迁移；读取失败一律返回空 Map，不抛错。
  Future<Map<String, dynamic>> loadSettings() async {
    final d = await _dir();
    final f = File('${d.path}/settings.json');
    if (!await f.exists()) return {};
    try {
      final m = jsonDecode(await f.readAsString());
      if (m is Map<String, dynamic>) return m;
      return {};
    } catch (_) {
      return {};
    }
  }

  Future<void> saveSettings(Map<String, dynamic> settings) async {
    final d = await _dir();
    final f = File('${d.path}/settings.json');
    await f.writeAsString(jsonEncode(settings));
  }
}
