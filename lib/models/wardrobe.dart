import 'dart:ui';

/// 换装写真 · 服饰库数据模型与颜色/分类常量（与原型松果绘图-换装写真.html / 服饰库.html 一致）。

/// 12 色标签定义。
const kWardrobeColors = <WardrobeColor>[
  WardrobeColor('白', 0xFFFFFFFF),
  WardrobeColor('灰', 0xFF9CA3AF),
  WardrobeColor('黑', 0xFF1F2937),
  WardrobeColor('红', 0xFFEF4444),
  WardrobeColor('粉', 0xFFEC4899),
  WardrobeColor('橙', 0xFFF97316),
  WardrobeColor('黄', 0xFFFACC15),
  WardrobeColor('绿', 0xFF22C55E),
  WardrobeColor('蓝', 0xFF3B82F6),
  WardrobeColor('紫', 0xFF8B5CF6),
  WardrobeColor('棕', 0xFF92400E),
  WardrobeColor('米', 0xFFF5E6CC),
];

class WardrobeColor {
  final String name;
  final int hex;
  const WardrobeColor(this.name, this.hex);
}

/// 颜色名 → 色值（未命中返回浅灰 #E5E7EB）。
Color wardrobeColorOf(String name) {
  for (final c in kWardrobeColors) {
    if (c.name == name) return Color(c.hex);
  }
  return const Color(0xFFE5E7EB);
}

/// 服饰分类（只有这三类）。
const kWardrobeCats = ['上衣', '裤子', '鞋子'];

/// 无照片时的渐变占位色（135deg，前两个颜色名映射；无颜色时 #CBD5E1 → #E2E8F0）。
List<Color> wardrobeGradColors(List<String> colors) {
  var a = const Color(0xFFCBD5E1);
  var b = const Color(0xFFE2E8F0);
  if (colors.isNotEmpty) a = wardrobeColorOf(colors.first);
  if (colors.length > 1) b = wardrobeColorOf(colors[1]);
  return [a, b];
}

/// 一件服饰。名称保持入库原样、展示不改写；色点只是补充。
class WardrobeItem {
  final String id;
  String name;
  String cat; // 上衣 / 裤子 / 鞋子
  List<String> colors; // 颜色标签名
  String note;
  String img; // 应用内照片文件路径（空 = 渐变占位）
  final int createdAt;

  WardrobeItem({
    required this.id,
    required this.name,
    required this.cat,
    required this.colors,
    required this.note,
    required this.img,
    required this.createdAt,
  });

  /// 服饰卡槽位名签 / 选服饰弹层卡 / 服饰库网格卡 / 参考图小结四处同源同串。
  String get displayName => name.isEmpty ? '未命名服饰' : name;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'cat': cat,
        'colors': colors,
        'note': note,
        'img': img,
        'createdAt': createdAt,
      };

  factory WardrobeItem.fromJson(Map<String, dynamic> j) => WardrobeItem(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        cat: j['cat'] as String? ?? '上衣',
        colors: (j['colors'] as List? ?? []).map((e) => e as String).toList(),
        note: j['note'] as String? ?? '',
        img: j['img'] as String? ?? '',
        createdAt: j['createdAt'] as int? ?? 0,
      );
}
