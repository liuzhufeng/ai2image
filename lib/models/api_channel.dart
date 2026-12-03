/// 渠道 / 模型数据结构。
///
/// [ApiChannel.models]   = 图片模型（用于生图）
/// [ApiChannel.textModels] = 文字模型（用于文案 / 提示词增强等 chat 接口）
/// 两者同构，均为 [AiModel]：{id, alias, enabled}。
class AiModel {
  final String id;
  String alias;

  /// 是否启用（勾选后才出现在各生成页下拉框 / 文字模型下拉框）。
  bool enabled;

  AiModel({required this.id, this.alias = '', this.enabled = true});

  factory AiModel.fromJson(Map<String, dynamic> j) => AiModel(
        id: j['id'] as String,
        alias: (j['alias'] ?? '') as String,
        enabled: j['enabled'] as bool? ?? true,
      );

  Map<String, dynamic> toJson() => {'id': id, 'alias': alias, 'enabled': enabled};

  String get label => alias.isEmpty ? id : '$alias（$id）';
}

class ApiChannel {
  String id;
  String name;
  String baseUrl;
  List<AiModel> models;

  /// 文字模型列表（与 [models] 同构）。旧数据无此字段时迁移为空列表。
  List<AiModel> textModels;

  ApiChannel({
    required this.id,
    required this.name,
    required this.baseUrl,
    List<AiModel>? models,
    List<AiModel>? textModels,
  })  : models = models ?? [],
        textModels = textModels ?? [];

  factory ApiChannel.fromJson(Map<String, dynamic> j) => ApiChannel(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        baseUrl: (j['baseUrl'] ?? '') as String,
        models: ((j['models'] as List?) ?? [])
            .map((e) => AiModel.fromJson(e as Map<String, dynamic>))
            .toList(),
        textModels: ((j['textModels'] as List?) ?? [])
            .map((e) => AiModel.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'models': models.map((e) => e.toJson()).toList(),
        'textModels': textModels.map((e) => e.toJson()).toList(),
      };

  /// 该渠道当前是否已配置（有地址 + 密钥在外部校验）。
  bool get configured => baseUrl.trim().isNotEmpty;

  /// 已启用的图片 / 文字模型数量。
  int get enabledImageCount => models.where((m) => m.enabled).length;
  int get enabledTextCount => textModels.where((m) => m.enabled).length;
}
