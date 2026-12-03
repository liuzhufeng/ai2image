/// 一次生成任务的记录（历史记录）
class GenerationRecord {
  final String id;
  final int mode; // 0=文生图 1=图生图（兼容旧数据；二期以 feature 为准）
  final String feature; // txt/img/ecommerce/aplus/outfit/replica/promo
  final String prompt;
  final String ratio; // 如 9:16
  final String tier; // 自动/1K/2K/4K
  final String detail; // 自动/标准/高清
  final String channelName;
  final String modelName;
  final int createdAt; // 毫秒时间戳
  final int? submittedAt; // 提交时刻（毫秒时间戳；旧记录缺省 null）
  final bool success;
  final String errorMsg;
  final List<String> imagePaths; // 本机结果图
  final List<String> refPaths; // 参考图
  /// 参考图对应的槽位键（与 refPaths 平行，仅换装写真等有槽位的页面写入；
  /// 第 12 轮：修复「再次生成」按顺序回填时空槽位导致的错位——没传鞋子时姿势图会串到鞋子槽）。
  final List<String> refSlotKeys;
  /// 是否已在生成记录页查看过详情（第 13 轮：未查看的生成成功记录计入「我的」tab 角标）。
  final bool viewed;

  // ---- 二期元数据（旧数据缺省为空串） ----
  final String workflow; // '' | 'ecommerce' | 'replica'
  final String refName; // 如 'set-main-anchor'、'outfit-try-on'、'a-plus-module-brand'
  final String projectId; // 电商套图项目 id（同套多图共用）
  final String projectName;
  final String slotKey; // 如 'selling-2'
  final String slotLabel; // 如 '卖点图'

  GenerationRecord({
    required this.id,
    required this.mode,
    this.feature = '',
    required this.prompt,
    required this.ratio,
    required this.tier,
    required this.detail,
    required this.channelName,
    required this.modelName,
    required this.createdAt,
    this.submittedAt,
    required this.success,
    this.errorMsg = '',
    List<String>? imagePaths,
    List<String>? refPaths,
    List<String>? refSlotKeys,
    this.workflow = '',
    this.refName = '',
    this.projectId = '',
    this.projectName = '',
    this.slotKey = '',
    this.slotLabel = '',
    this.viewed = false,
  })  : imagePaths = imagePaths ?? [],
        refPaths = refPaths ?? [],
        refSlotKeys = refSlotKeys ?? [];

  /// 功能显示名（旧数据回退 mode）
  String get featureText {
    switch (feature) {
      case 'txt':
        return '文生图';
      case 'img':
        return '图生图';
      case 'ecommerce':
        return '电商套图';
      case 'aplus':
        return 'A+详情页';
      case 'outfit':
        return '服饰穿戴';
      case 'replica':
        return '爆款复刻';
      case 'promo':
        return '带货图文';
      case 'makeover':
        return '换装写真';
    }
    return mode == 0 ? '文生图' : '图生图';
  }

  String get modeText => featureText;

  /// yyyy/MM/dd HH:mm
  String get timeText {
    final t = DateTime.fromMillisecondsSinceEpoch(createdAt);
    String p(int v) => v.toString().padLeft(2, '0');
    return '${t.year}/${p(t.month)}/${p(t.day)} ${p(t.hour)}:${p(t.minute)}';
  }

  /// 提交时间 yyyy/MM/dd HH:mm:ss；旧记录无 submittedAt 显示「-」
  String get submittedTimeText {
    final ts = submittedAt;
    if (ts == null) return '-';
    final t = DateTime.fromMillisecondsSinceEpoch(ts);
    String p(int v) => v.toString().padLeft(2, '0');
    return '${t.year}/${p(t.month)}/${p(t.day)} '
        '${p(t.hour)}:${p(t.minute)}:${p(t.second)}';
  }

  /// 消耗时长 =（生成时间 − 提交时间）四舍五入到秒，如「12 秒」；无 submittedAt 显示「-」
  String get durationText {
    final ts = submittedAt;
    if (ts == null) return '-';
    final secs = ((createdAt - ts) / 1000).round();
    return '$secs 秒';
  }

  factory GenerationRecord.fromJson(Map<String, dynamic> j) => GenerationRecord(
        id: j['id'] as String,
        mode: j['mode'] as int? ?? 0,
        feature: (j['feature'] ?? '') as String,
        prompt: j['prompt'] as String,
        ratio: j['ratio'] as String,
        tier: j['tier'] as String,
        detail: j['detail'] as String,
        channelName: j['channelName'] as String,
        modelName: j['modelName'] as String,
        createdAt: j['createdAt'] as int,
        submittedAt: j['submittedAt'] as int?,
        success: j['success'] as bool,
        errorMsg: (j['errorMsg'] ?? '') as String,
        imagePaths:
            (j['imagePaths'] as List? ?? []).map((e) => e as String).toList(),
        refPaths: (j['refPaths'] as List? ?? []).map((e) => e as String).toList(),
        refSlotKeys:
            (j['refSlotKeys'] as List? ?? []).map((e) => e as String).toList(),
        workflow: (j['workflow'] ?? '') as String,
        refName: (j['refName'] ?? '') as String,
        projectId: (j['projectId'] ?? '') as String,
        projectName: (j['projectName'] ?? '') as String,
        slotKey: (j['slotKey'] ?? '') as String,
        slotLabel: (j['slotLabel'] ?? '') as String,
        // 第 13 轮：旧数据（无 viewed 字段，v1.5.3 之前生成的记录）视为已查看，
        // 角标只统计升级后新提交的未查看记录；有字段且为 false 才是真未查看。
        viewed: j.containsKey('viewed') ? (j['viewed'] as bool? ?? false) : true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'mode': mode,
        'feature': feature,
        'prompt': prompt,
        'ratio': ratio,
        'tier': tier,
        'detail': detail,
        'channelName': channelName,
        'modelName': modelName,
        'createdAt': createdAt,
        'submittedAt': submittedAt,
        'success': success,
        'errorMsg': errorMsg,
        'imagePaths': imagePaths,
        'refPaths': refPaths,
        'refSlotKeys': refSlotKeys,
        'workflow': workflow,
        'refName': refName,
        'projectId': projectId,
        'projectName': projectName,
        'slotKey': slotKey,
        'slotLabel': slotLabel,
        'viewed': viewed,
      };
}
