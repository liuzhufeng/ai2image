/// 后台生成任务：提交后进入串行队列逐个执行，应用退出/重启不丢任务。
class GenTask {
  String id;
  String pageType; // 'txt2img'|'img2img'|'makeover'|'ecommerce'|'aplus'|'outfit'|'replica'|'promo'
  String prompt;
  Map<String, dynamic> params; // 该页生成所需全部参数快照（比例/档位/数量等，页面自己定义结构）
  List<String> refPaths; // 参考图路径快照（已 copy 进任务目录，不受「清除数据」影响）
  String status; // 'queued'|'running'|'done'|'failed'
  String? errorText;
  DateTime createdAt;
  DateTime? startedAt;
  DateTime? finishedAt;
  String? recordId; // 成功后写入的历史记录 id

  GenTask({
    required this.id,
    required this.pageType,
    required this.prompt,
    required this.params,
    required this.refPaths,
    required this.status,
    this.errorText,
    required this.createdAt,
    this.startedAt,
    this.finishedAt,
    this.recordId,
  });

  factory GenTask.fromJson(Map<String, dynamic> j) => GenTask(
        id: j['id'] as String,
        pageType: j['pageType'] as String,
        prompt: (j['prompt'] ?? '') as String,
        params: (j['params'] as Map? ?? {})
            .map((k, v) => MapEntry(k.toString(), v)),
        refPaths:
            (j['refPaths'] as List? ?? []).map((e) => e as String).toList(),
        status: (j['status'] ?? 'queued') as String,
        errorText: j['errorText'] as String?,
        createdAt: DateTime.parse(j['createdAt'] as String),
        startedAt: j['startedAt'] == null
            ? null
            : DateTime.parse(j['startedAt'] as String),
        finishedAt: j['finishedAt'] == null
            ? null
            : DateTime.parse(j['finishedAt'] as String),
        recordId: j['recordId'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'pageType': pageType,
        'prompt': prompt,
        'params': params,
        'refPaths': refPaths,
        'status': status,
        'errorText': errorText,
        'createdAt': createdAt.toIso8601String(),
        'startedAt': startedAt?.toIso8601String(),
        'finishedAt': finishedAt?.toIso8601String(),
        'recordId': recordId,
      };
}
