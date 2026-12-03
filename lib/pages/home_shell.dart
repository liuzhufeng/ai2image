import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'history_page.dart';
import 'img2img_page.dart';
import 'my_page.dart';
import 'txt2img_page.dart';
import 'v2/aplus_page.dart';
import 'v2/ecommerce_set_page.dart';
import 'v2/makeover_page.dart';
import 'v2/outfit_page.dart';
import 'v2/promo_page.dart';
import 'v2/replica_page.dart';
import 'v2/wardrobe_page.dart';

/// 主壳：顶部「松果绘图」（「我的」tab 显示「我的」）；
/// 底部 4 tab：AI生图 | 换装写真 | AI工坊 | 我的（历史记录收进「我的」）。
/// - 「AI 生图」内顶部 tab：文生图 | 图生图（默认文生图）。
/// - 「换装写真」内顶部 tab：换装写真 | 服饰库（默认换装写真页）。
/// - 「AI 工坊」直达电商套图页（工坊默认落地页），5 个场景页上方是场景切换条。
/// - 「我的」= 菜单页：生成记录 / 模型配置 / 系统日志（均为二级页，左上返回）。
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  /// 0=AI 生图 1=换装写真 2=AI 工坊 3=我的
  int _tab = 0;

  /// AI 生图内子页：0=文生图 1=图生图
  int _aiSub = 0;

  /// 换装写真内子页：0=换装写真 1=服饰库
  int _makeoverSub = 0;

  /// 场景页索引（AI 工坊内）：0=电商套图 1=A+详情页 2=服饰穿戴 3=爆款复刻 4=带货图文
  int _scene = 0;

  /// ShellNav 是否已压入「生成记录」页（避免重复压栈）。
  bool _recordsPushed = false;

  @override
  void initState() {
    super.initState();
    // 生成页提交成功/任务行点击后经 ShellNav 跳「生成记录」页（#1/#3）：
    // 切到「我的」tab 并压入生成记录二级页（原「历史记录」tab 落点的等价迁移）。
    ShellNav.tick.addListener(_onShellNav);
  }

  void _onShellNav() {
    if (!mounted) return;
    setState(() {
      _tab = ShellNav.target;
      _aiSub = ShellNav.aiSub;
      _makeoverSub = ShellNav.makeoverSub;
      _scene = ShellNav.scene;
    });
    // 仅「提交成功」类跳转需要压入「生成记录」二级页；
    // 「再次生成」跳转不压栈（调用方自己 pop 当前记录页）。
    if (!ShellNav.pushRecords) return;
    if (_recordsPushed) return;
    _recordsPushed = true;
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const HistoryPage()))
        .whenComplete(() => _recordsPushed = false);
  }

  @override
  void dispose() {
    ShellNav.tick.removeListener(_onShellNav);
    super.dispose();
  }

  static const _sceneTitles = ['电商套图', 'A+详情页', '服饰穿戴', '爆款复刻', '带货图文'];

  /// 换装写真页「管理服饰库 >」入口：跳到换装写真 tab 的服饰库子页。
  void _openWardrobe() => setState(() {
        _tab = 1;
        _makeoverSub = 1;
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        toolbarHeight: 44,
        title: Text(_tab == 3 ? '我的' : '松果绘图'),
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(-1, -0.4),
              end: Alignment(1, 0.4),
              colors: [Color(0xFF3988F8), Color(0xFF3478ED)],
            ),
          ),
        ),
      ),
      body: IndexedStack(
        index: _tab,
        children: [
          _buildAiGen(),
          _buildMakeover(),
          _buildWorkshop(),
          const MyPage(),
        ],
      ),
      bottomNavigationBar: _bottomBar(),
    );
  }

  /// 底部 4 tab：选中 #2678FF+底部 3px 短指示条，未选 #9096A0（原型 .bottom-bar/.tab）
  /// 「我的」tab 带角标：未查看的生成成功记录数（第 13 轮；进入生成记录页查看后清零，0 时隐藏）。
  Widget _bottomBar() {
    final app = context.watch<AppState>();
    final unviewed = app.unviewedCount;
    Widget navItem(int i, IconData icon, IconData activeIcon, String label,
        {int badge = 0}) {
      final selected = _tab == i;
      final color = selected ? const Color(0xFF2678FF) : const Color(0xFF9096A0);
      return Expanded(
        child: InkWell(
          onTap: () => setState(() {
            _tab = i;
            // 「AI 工坊」tab 直达电商套图页（工坊默认落地页）
            if (i == 2) _scene = 0;
          }),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(selected ? activeIcon : icon, color: color, size: 24),
                  if (badge > 0)
                    Positioned(
                      right: -7,
                      top: -3,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 1),
                        constraints: const BoxConstraints(minWidth: 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF4D4F),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          badge > 99 ? '99+' : '$badge',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 9,
                              height: 1.2,
                              color: Colors.white,
                              fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(label,
                  style: TextStyle(
                      fontSize: 11,
                      color: color,
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w400)),
              const SizedBox(height: 3),
              Container(
                width: 19,
                height: 3,
                decoration: BoxDecoration(
                  color: selected ? const Color(0xFF2678FF) : Colors.transparent,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE8EBF1))),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              navItem(0, Icons.edit_outlined, Icons.edit, 'AI生图'),
              navItem(1, Icons.checkroom_outlined, Icons.checkroom, '换装写真'),
              navItem(2, Icons.auto_awesome_outlined, Icons.auto_awesome, 'AI工坊'),
              navItem(3, Icons.person_outline, Icons.person, '我的',
                  badge: unviewed),
            ],
          ),
        ),
      ),
    );
  }

  /// AI 生图：顶部 tab「文生图 | 图生图」+ 两个生成页。
  Widget _buildAiGen() {
    return Column(
      children: [
        _topTabBar(const ['文生图', '图生图'], _aiSub,
            (i) => setState(() => _aiSub = i)),
        Expanded(
          child: IndexedStack(
            index: _aiSub,
            children: const [
              Txt2ImgPage(),
              Img2ImgPage(),
            ],
          ),
        ),
      ],
    );
  }

  /// 换装写真：顶部 tab「换装写真 | 服饰库」+ 换装写真页 / 服饰库页。
  Widget _buildMakeover() {
    return Column(
      children: [
        _topTabBar(const ['换装写真', '服饰库'], _makeoverSub,
            (i) => setState(() => _makeoverSub = i)),
        Expanded(
          child: IndexedStack(
            index: _makeoverSub,
            children: [
              MakeoverPage(onManageWardrobe: _openWardrobe),
              const WardrobePage(),
            ],
          ),
        ),
      ],
    );
  }

  /// AI 工坊：场景切换条 + 5 个场景页。
  Widget _buildWorkshop() {
    return Column(
      children: [
        _topTabBar(_sceneTitles, _scene, (i) => setState(() => _scene = i),
            scrollable: true),
        Expanded(
          child: IndexedStack(
            index: _scene,
            children: const [
              EcommerceSetPage(),
              AplusPage(),
              OutfitPage(),
              ReplicaPage(),
              PromoPage(),
            ],
          ),
        ),
      ],
    );
  }

  /// 顶部横向 tab 切换条（参考页 .feature-strip 同款）：
  /// 白底 44px、条目无底色、选中蓝字 #2678ff + 底部 84% 宽 2px 圆角蓝条。
  /// 默认条目均分宽度（文生图/图生图、换装写真/服饰库）；
  /// [scrollable] = true 时条目自然宽度、超出可左右滑动（AI 工坊 5 场景条）。
  Widget _topTabBar(List<String> titles, int active, ValueChanged<int> onTap,
      {bool scrollable = false}) {
    Widget item(String title, bool isActive, VoidCallback onTapItem) => InkWell(
          onTap: onTapItem,
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Center(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: isActive
                        ? const Color(0xFF2678FF)
                        : const Color(0xFF9096A0),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: FractionallySizedBox(
                  widthFactor: 0.84,
                  child: Container(
                    height: 2,
                    decoration: BoxDecoration(
                      color: isActive
                          ? const Color(0xFF2678FF)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

    return Container(
      height: 44,
      decoration: const BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Color(0x09252A4B),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: scrollable
          ? ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: titles.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) =>
                  item(titles[i], i == active, () => onTap(i)),
            )
          : Row(
              children: [
                for (var i = 0; i < titles.length; i++)
                  Expanded(child: item(titles[i], i == active, () => onTap(i))),
              ],
            ),
    );
  }
}

/// 生成记录 / 模型配置 / 系统日志 二级页左上「返回」共用落点：
/// 有路由历史则后退（pop），否则回主壳首页（原型：history.length>1 则 history.back()，
/// 否则回「我的」页）。
void backOrHomeShell(BuildContext context) {
  final nav = Navigator.of(context);
  if (nav.canPop()) {
    nav.pop();
  } else {
    nav.pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const HomeShell()));
  }
}
