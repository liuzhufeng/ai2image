import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/gen_record.dart';
import '../models/gen_task.dart';
import 'storage_service.dart';

/// 生成引擎：参数快照 + 参考图 → 调用生成并写历史记录，返回记录。
typedef GenEngine = Future<GenerationRecord> Function(
  String pageType,
  String prompt,
  Map<String, dynamic> params,
  List<String> refPaths,
);

/// 后台生成任务队列：串行执行（同一时刻只跑一个任务，防并发重复扣费）。
/// 由 AppState 持有；每次变更存盘 tasks.json，应用重启后遗留的
/// queued/running 任务一律标 failed（可重试）。
class GenTaskService extends ChangeNotifier {
  GenTaskService(this._storage, this._engine, [this._onChange]);

  final StorageService _storage;
  final GenEngine _engine;
  final VoidCallback? _onChange;

  final List<GenTask> _tasks = []; // 旧 → 新（队列按此顺序取队首）
  bool _running = false;
  bool _loaded = false;

  // ================= 对外查询 =================
  /// 该页任务列表（最新在上）。
  List<GenTask> tasksFor(String pageType) =>
      _tasks.where((t) => t.pageType == pageType).toList().reversed.toList();

  /// 全部任务（最新在上），历史页/徽标用。
  List<GenTask> get allTasks => _tasks.reversed.toList();

  int get runningCount => _tasks.where((t) => t.status == 'running').length;

  int get queuedCount => _tasks.where((t) => t.status == 'queued').length;

  int get failedCount => _tasks.where((t) => t.status == 'failed').length;

  /// 活动任务（queued/running/failed，最新在上）：
  /// 历史页「生成中的任务」区与底部角标共用的同一数据源。
  List<GenTask> get activeTasks => _tasks
      .where((t) =>
          t.status == 'queued' ||
          t.status == 'running' ||
          t.status == 'failed')
      .toList()
      .reversed
      .toList();

  /// 角标计数 = queued + running + failed，与历史页活动任务区同源派生。
  int get activeCount => activeTasks.length;

  /// 排在该任务前面的排队数量（「前面还有 N 个」）。
  int queuedAheadOf(GenTask task) {
    var n = 0;
    for (final t in _tasks) {
      if (t.id == task.id) break;
      if (t.status == 'queued') n++;
    }
    return n;
  }

  // ================= 提交 / 重试 / 删除 =================
  /// 提交一个后台生成任务：参考图先复制进任务目录（不受「清除数据」影响），
  /// 入队后立即触发串行执行。允许连续提交多单。
  Future<GenTask> submit({
    required String pageType,
    required String prompt,
    required Map<String, dynamic> params,
    required List<String> refPaths,
  }) async {
    final id = '${DateTime.now().millisecondsSinceEpoch}'
        '-${Random().nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    // 参考图复制进 tasks/<id>/ref_<n>.<ext>，失败兜底沿用原路径。
    final copied = <String>[];
    if (refPaths.isNotEmpty) {
      try {
        final root = await _storage.tasksDirPath();
        final dir = Directory('$root${Platform.pathSeparator}$id');
        await dir.create(recursive: true);
        for (var i = 0; i < refPaths.length; i++) {
          final src = File(refPaths[i]);
          if (!await src.exists()) {
            copied.add(refPaths[i]);
            continue;
          }
          final dot = refPaths[i].lastIndexOf('.');
          final ext = dot >= 0 ? refPaths[i].substring(dot + 1) : 'img';
          final dst = '$dir${Platform.pathSeparator}ref_${i + 1}.$ext';
          try {
            await src.copy(dst);
            copied.add(dst);
          } catch (_) {
            copied.add(refPaths[i]);
          }
        }
      } catch (_) {
        copied
          ..clear()
          ..addAll(refPaths);
      }
    }
    final task = GenTask(
      id: id,
      pageType: pageType,
      prompt: prompt,
      params: params,
      refPaths: copied,
      status: 'queued',
      createdAt: DateTime.now(),
    );
    _tasks.add(task);
    _notify();
    await _save();
    _kick();
    return task;
  }

  /// 失败任务重试：重新入队。
  void retry(String taskId) {
    final t = _tasks.where((e) => e.id == taskId).firstOrNull;
    if (t == null || t.status != 'failed') return;
    t.status = 'queued';
    t.errorText = null;
    t.startedAt = null;
    t.finishedAt = null;
    _notify();
    unawaited(_save());
    _kick();
  }

  /// 删除任务（running 的不给删）。
  void remove(String taskId) {
    final i = _tasks.indexWhere((e) => e.id == taskId);
    if (i < 0) return;
    if (_tasks[i].status == 'running') return;
    final t = _tasks.removeAt(i);
    _notify();
    unawaited(_save());
    unawaited(_cleanupRefs(t));
  }

  Future<void> _cleanupRefs(GenTask t) async {
    try {
      final root = await _storage.tasksFilePath();
      final dir = Directory(
          '${root.substring(0, root.lastIndexOf(Platform.pathSeparator))}'
          '${Platform.pathSeparator}tasks${Platform.pathSeparator}${t.id}');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  /// 清理与某历史记录关联任务的参考图快照目录（记录删除后不再需要，#14）。
  Future<void> cleanupRefsOfRecord(String recordId) async {
    for (final t in _tasks.where((t) => t.recordId == recordId)) {
      await _cleanupRefs(t);
    }
  }

  /// 清理全部已完结（done）任务的参考图快照目录（「清空全部」彻底删图，#14）。
  /// queued/running/failed 任务的快照保留（failed 重试还要用）。
  Future<void> cleanupFinishedRefs() async {
    for (final t in _tasks.where((t) => t.status == 'done')) {
      await _cleanupRefs(t);
    }
  }

  /// 清空某一页的任务（「清除数据」#1 #6）：把该页任务从持久化队列中真正移除，
  /// 并删掉参考图快照目录，避免刷新/重启后「本页任务」又出现。
  /// 运行中的任务不打断（请求已发出），完成后不再回到列表。
  Future<void> clearTasksOf(String pageType) async {
    final removed = _tasks
        .where((t) => t.pageType == pageType && t.status != 'running')
        .toList();
    if (removed.isEmpty) return;
    _tasks.removeWhere(
        (t) => t.pageType == pageType && t.status != 'running');
    _notify();
    await _save();
    for (final t in removed) {
      await _cleanupRefs(t);
    }
  }

  /// 清空全部任务（系统日志「清除日志」#2：与生成记录一起删）。
  Future<void> clearAllTasks() async {
    final removed = _tasks.where((t) => t.status != 'running').toList();
    if (removed.isEmpty) return;
    _tasks.removeWhere((t) => t.status != 'running');
    _notify();
    await _save();
    for (final t in removed) {
      await _cleanupRefs(t);
    }
  }

  // ================= 串行执行 =================
  void _kick() {
    if (_running) return;
    _running = true;
    Future.microtask(_runLoop);
  }

  Future<void> _runLoop() async {
    try {
      while (true) {
        final next = _tasks.where((t) => t.status == 'queued').firstOrNull;
        if (next == null) break;
        next.status = 'running';
        next.startedAt = DateTime.now();
        _notify();
        await _save();
        try {
          final record =
              await _engine(next.pageType, next.prompt, next.params, next.refPaths);
          next.recordId = record.id;
          next.status = 'done';
          next.errorText = null;
        } catch (e) {
          next.status = 'failed';
          next.errorText = e.toString().replaceFirst('Exception: ', '');
        }
        next.finishedAt = DateTime.now();
        _notify();
        await _save();
      }
    } finally {
      _running = false;
    }
  }

  // ================= 持久化 =================
  /// 启动时读取 tasks.json；遗留的 queued/running 一律标 failed（应用退出导致中断）。
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final path = await _storage.tasksFilePath();
      final f = File(path);
      if (!await f.exists()) return;
      final list = jsonDecode(await f.readAsString()) as List;
      _tasks
        ..clear()
        ..addAll(list
            .map((e) => GenTask.fromJson(e as Map<String, dynamic>))
            .toList());
      var changed = false;
      for (final t in _tasks) {
        if (t.status == 'queued' || t.status == 'running') {
          t.status = 'failed';
          t.errorText = '应用退出导致任务中断，可重试';
          t.finishedAt = DateTime.now();
          changed = true;
        }
      }
      if (changed) await _save();
    } catch (_) {
      // 任务文件损坏不阻断启动
    }
    _notify();
  }

  Future<void> _save() async {
    try {
      final path = await _storage.tasksFilePath();
      await File(path)
          .writeAsString(jsonEncode(_tasks.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  void _notify() {
    notifyListeners();
    _onChange?.call();
  }
}
