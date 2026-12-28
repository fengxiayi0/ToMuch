import 'dart:async';
import 'dart:convert';

import 'package:archipelago/src/rust/api/simple.dart';
import 'package:archipelago/src/rust/frb_generated.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';

import 'app_page_route_tracker.dart';

import 'package:flutter/services.dart';

import 'bilibili_pgc.dart';
import 'design_tokens.dart';

import 'package:qr_flutter/qr_flutter.dart';

import 'dm_cache.dart';
import 'dm_widgets.dart';
import 'favorites.dart';
import 'favorites_page.dart';
import 'friends_page.dart';
import 'feed.dart';
import 'glass.dart';
import 'comment_prefetch.dart';
import 'login_errors.dart';
import 'douyu_sms_login_page.dart';
import 'huya_sms_login_page.dart';
import 'platform_web_login.dart';
import 'douyin_sms_login_page.dart';
import 'sms_login_page.dart';
import 'video_player_page.dart';
import 'reading.dart';
import 'live.dart';
import 'session.dart';
import 'page_route_observer.dart';
import 'search_discovery.dart';
import 'settings.dart';
import 'unified_search.dart';
import 'video_cache_service.dart';
import 'settings_page.dart';
import 'video_stats.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  await BilibiliSession.load();
  await DouyinSession.load();
  await DouyuSession.load();
  await HuyaSession.load();
  await AppSettings.load();
  await ReadingCache.load();
  await FavoriteStore.load();
  unawaited(VideoCacheService.instance.ensureReady());
  await VideoStats.load();
  if (defaultTargetPlatform == TargetPlatform.android) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(kAppOverlayStyle);
  }
  runApp(const ArchipelagoApp());
}

class ArchipelagoApp extends StatelessWidget {
  const ArchipelagoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ToMuch',
      debugShowCheckedModeBanner: false,
      theme: buildArchipelagoTheme(),
      darkTheme: buildArchipelagoTheme(),
      themeMode: ThemeMode.dark,
      navigatorObservers: [
        appRouteObserver,
        pageRouteObserver,
        appPageRouteTracker,
      ],
      onGenerateRoute: (settings) {
        if (settings.name == '/search') {
          final query = settings.arguments is String
              ? settings.arguments as String
              : null;
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => SearchScreen(initialQuery: query),
          );
        }
        return null;
      },
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = AppSettings.lastTab.value.clamp(0, AppSettings.maxTabIndex);
  int _homeRefreshToken = 0;
  int _inboxUnread = 0;
  bool _quickPanelOpen = false;
  final _navHidden = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    sessionRevision.addListener(_handleSessionRevision);
  }

  void _handleSessionRevision() {
    CommentPrefetch.instance.clear();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    sessionRevision.removeListener(_handleSessionRevision);
    _navHidden.dispose();
    super.dispose();
  }

  void _selectTab(int navIndex) {
    final pageIndex = _pageByNavIndex[navIndex];
    if (pageIndex == null) return;
    if (pageIndex == _index) {
      if (pageIndex == 0) setState(() => _homeRefreshToken++);
      return;
    }
    if (_navHidden.value) _navHidden.value = false;
    setState(() => _index = pageIndex);
    AppSettings.setLastTab(pageIndex);
  }

  Future<void> _openQuickPanel() async {
    if (_quickPanelOpen) return;
    _quickPanelOpen = true;
    final _QuickAction? action;
    try {
      action = await showModalBottomSheet<_QuickAction>(
        context: context,
        backgroundColor: AppColors.transparent,
        barrierColor: AppColors.black.withValues(alpha: 0.5),
        isScrollControlled: true,
        builder: (_) => const _QuickPanel(),
      );
    } finally {
      _quickPanelOpen = false;
    }
    if (!mounted || action == null) return;
    switch (action) {
      case _QuickAction.search:
        await _openSearch();
      case _QuickAction.favorites:
        await _openFavorites();
      case _QuickAction.account:
        _selectTab(4);
      case _QuickAction.settings:
        await Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage()));
    }
  }

  Future<void> _openSearch() {
    if (ModalRoute.of(context)?.isCurrent != true) return Future.value();
    return Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const SearchScreen()));
  }

  Future<void> _openFavorites() {
    if (ModalRoute.of(context)?.isCurrent != true) return Future.value();
    return Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const FavoritesPage()));
  }

  void _openLoginFromComments() {
    Navigator.of(context).popUntil((route) => route.isFirst);
    _selectTab(4);
  }

  void _openLiveFromFeed(Map<String, dynamic> data) {
    final room = LiveRoom.fromMap(data);
    if (room.roomId.isEmpty) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => LiveRoomPage(room: room)));
  }

  @override
  Widget build(BuildContext context) {
    final sessionVersion = sessionRevision.value;
    final pages = <Widget>[
      FeedPage(
        active: _index == 0,
        refreshToken: _homeRefreshToken,
        onImmersiveChanged: (hidden) => _navHidden.value = hidden,
        onSearch: _openSearch,
        onMenu: () => unawaited(_openQuickPanel()),
        onOpenLogin: _openLoginFromComments,
        onOpenLive: _openLiveFromFeed,
      ),
      SafeArea(
        bottom: false,
        child: LivePage(
          key: ValueKey('live-$sessionVersion'),
          active: _index == 1,
        ),
      ),
      SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: _navHeight + _navBottomMargin),
          child: const ReadingPage(),
        ),
      ),
      SafeArea(
        bottom: false,
        child: InboxPage(
          key: ValueKey('inbox-$sessionVersion'),
          active: _index == 3,
          prefetchUnread: true,
          onOpenMe: () => _selectTab(4),
          onUnreadChanged: (value) {
            if (mounted && value != _inboxUnread) {
              setState(() => _inboxUnread = value);
            }
          },
        ),
      ),
      SafeArea(
        bottom: false,
        child: MePage(key: ValueKey('me-$sessionVersion')),
      ),
    ];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: kAppOverlayStyle,
      child: AppBackdrop(
        child: Scaffold(
          backgroundColor: AppColors.transparent,
          extendBody: true,
          body: IndexedStack(
            index: _index,
            children: [
              for (var i = 0; i < pages.length; i++)
                TickerMode(enabled: i == _index, child: pages[i]),
            ],
          ),
          bottomNavigationBar: ValueListenableBuilder<bool>(
            valueListenable: _navHidden,
            builder: (context, hidden, _) {
              if (hidden) {
                // Collapse the bar instead of only sliding it off-screen:
                // otherwise Scaffold still reserves its height and comment
                // sheets/clean mode retain an empty band at the bottom.
                return const SizedBox.shrink();
              }
              return RepaintBoundary(
                child: _GlassBottomBar(
                  selectedIndex: _navByPageIndex[_index],
                  dark: true,
                  unreadCount: _inboxUnread,
                  onSelected: _selectTab,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

enum _QuickAction { search, favorites, account, settings }

class _CenterActionButton extends StatelessWidget {
  const _CenterActionButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '快捷入口',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: AppLayout.touchTarget,
          height: AppLayout.touchTarget,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.primary, AppColors.accentViolet],
            ),
            border: Border.all(
              color: AppColors.white.withValues(alpha: 0.28),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.primary.withValues(alpha: 0.28),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Icon(
            Icons.add_rounded,
            color: AppColors.white,
            size: AppIconSize.xxl,
          ),
        ),
      ),
    );
  }
}

class _QuickPanel extends StatelessWidget {
  const _QuickPanel();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md,
        ),
        child: GlassPanel(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.white24,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '快捷入口',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: AppTextSize.title,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              _QuickTile(
                icon: Icons.search_rounded,
                title: '搜索',
                subtitle: '人物 / 视频 / 番剧 / 影视 / 直播',
                action: _QuickAction.search,
              ),
              _QuickTile(
                icon: Icons.star_outline_rounded,
                title: '我的收藏',
                subtitle: '本地收藏的视频',
                action: _QuickAction.favorites,
              ),
              _QuickTile(
                icon: Icons.manage_accounts_outlined,
                title: '账号与登录',
                subtitle: 'B站 / 抖音 / 斗鱼 / 虎牙账号状态',
                action: _QuickAction.account,
              ),
              _QuickTile(
                icon: Icons.tune_rounded,
                title: '设置',
                subtitle: '来源、画质、预加载、观看统计',
                action: _QuickAction.settings,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickTile extends StatelessWidget {
  const _QuickTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.action,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final _QuickAction action;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minLeadingWidth: AppLayout.touchTarget,
      leading: Container(
        width: AppLayout.touchTarget,
        height: AppLayout.touchTarget,
        decoration: BoxDecoration(
          color: AppColors.white.withValues(alpha: 0.08),
          shape: BoxShape.circle,
          border: Border.all(
            color: AppColors.white.withValues(alpha: 0.14),
            width: 0.8,
          ),
        ),
        child: Icon(icon, color: AppColors.primarySoft, size: AppIconSize.lg),
      ),
      title: Text(
        title,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: AppTextSize.bodyLarge,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: AppTextSize.label,
        ),
      ),
      trailing: const Icon(
        Icons.chevron_right_rounded,
        color: AppColors.textTertiary,
        size: AppIconSize.md,
      ),
      onTap: () => Navigator.of(context).pop(action),
    );
  }
}

const double _navHeight = AppLayout.navHeight;
const double _navBottomMargin = AppLayout.navBottomMargin;

class _NavItem {
  const _NavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.centerAction = false,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool centerAction;
}

const _navItems = <_NavItem>[
  _NavItem(
    icon: Icons.play_circle_outline,
    selectedIcon: Icons.play_circle_fill,
    label: '视频',
  ),
  _NavItem(
    icon: Icons.live_tv_outlined,
    selectedIcon: Icons.live_tv,
    label: '直播',
  ),
  _NavItem(
    icon: Icons.menu_book_outlined,
    selectedIcon: Icons.menu_book_rounded,
    label: '阅读',
  ),
  _NavItem(
    icon: Icons.chat_bubble_outline,
    selectedIcon: Icons.chat_bubble,
    label: '消息',
  ),
  _NavItem(icon: Icons.person_outline, selectedIcon: Icons.person, label: '我的'),
];

/// Bottom-nav index -> IndexedStack page index.
const List<int?> _pageByNavIndex = [0, 1, 2, 3, 4];

/// IndexedStack page index -> bottom-nav index.
const List<int> _navByPageIndex = [0, 1, 2, 3, 4];

class _GlassBottomBar extends StatelessWidget {
  const _GlassBottomBar({
    required this.selectedIndex,
    required this.dark,
    required this.onSelected,
    this.unreadCount = 0,
  });

  final int selectedIndex;
  final bool dark;
  final int unreadCount;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final activeColor = dark ? AppColors.white : AppColors.navLightActive;
    final idleColor = dark ? AppColors.white60 : AppColors.black54;
    final selectedFill = dark
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppColors.primary.withValues(alpha: 0.34),
              AppColors.accentViolet.withValues(alpha: 0.16),
            ],
          )
        : LinearGradient(
            colors: [
              AppColors.primary.withValues(alpha: 0.18),
              AppColors.accentViolet.withValues(alpha: 0.08),
            ],
          );
    final selectedBorder = dark
        ? AppColors.primary.withValues(alpha: 0.38)
        : AppColors.primary.withValues(alpha: 0.30);
    final glassColors = dark
        ? const [AppColors.navGlassTop, AppColors.navGlassBottom]
        : [AppColors.navGlassLightTop, AppColors.navGlassLightBottom];
    final border = dark
        ? AppColors.white.withValues(alpha: 0.14)
        : AppColors.white.withValues(alpha: 0.9);
    final shadow = dark
        ? AppColors.black.withValues(alpha: 0.34)
        : AppColors.black.withValues(alpha: 0.12);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: _navBottomMargin),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(_navHeight / 2),
              boxShadow: [
                BoxShadow(
                  color: shadow,
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(_navHeight / 2),
              child: GlassBlur(
                blur: 22,
                tier: GlassSurfaceTier.navigation,
                child: Container(
                  height: _navHeight,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: glassColors,
                    ),
                    borderRadius: BorderRadius.circular(_navHeight / 2),
                    border: Border.all(color: border, width: 0.8),
                  ),
                  child: Row(
                    children: [
                      for (var i = 0; i < _navItems.length; i++)
                        Expanded(
                          child: _navItems[i].centerAction
                              ? Center(
                                  child: _CenterActionButton(
                                    onTap: () => onSelected(i),
                                  ),
                                )
                              : Semantics(
                                  button: true,
                                  selected: i == selectedIndex,
                                  label:
                                      _navItems[i].label +
                                      (i == 3 && unreadCount > 0
                                          ? '，$unreadCount 条未读'
                                          : ''),
                                  excludeSemantics: true,
                                  onTap: () => onSelected(i),
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => onSelected(i),
                                    child: AnimatedContainer(
                                      duration: AppMotion.normal,
                                      curve: AppMotion.curveStandard,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        gradient: i == selectedIndex
                                            ? selectedFill
                                            : null,
                                        border: Border.all(
                                          color: i == selectedIndex
                                              ? selectedBorder
                                              : AppColors.transparent,
                                          width: 0.8,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          AppRadius.chip,
                                        ),
                                      ),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Stack(
                                            clipBehavior: Clip.none,
                                            children: [
                                              Icon(
                                                i == selectedIndex
                                                    ? _navItems[i].selectedIcon
                                                    : _navItems[i].icon,
                                                size: 20,
                                                color: i == selectedIndex
                                                    ? activeColor
                                                    : idleColor,
                                              ),
                                              if (i == 3 && unreadCount > 0)
                                                Positioned(
                                                  right: -10,
                                                  top: -6,
                                                  child: Container(
                                                    constraints:
                                                        const BoxConstraints(
                                                          minWidth: 16,
                                                          minHeight: 16,
                                                        ),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 3,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: AppColors.like,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            AppRadius.pill,
                                                          ),
                                                      border: Border.all(
                                                        color: AppColors
                                                            .background,
                                                        width: 1,
                                                      ),
                                                    ),
                                                    alignment: Alignment.center,
                                                    child: Text(
                                                      unreadCount > 99
                                                          ? '99+'
                                                          : '$unreadCount',
                                                      style: const TextStyle(
                                                        color: AppColors.white,
                                                        fontSize:
                                                            AppTextSize.caption,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        height: 1,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            _navItems[i].label,
                                            style: TextStyle(
                                              fontSize: AppTextSize.label,
                                              height: 1,
                                              fontWeight: i == selectedIndex
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                              color: i == selectedIndex
                                                  ? activeColor
                                                  : idleColor,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlatformCard extends StatelessWidget {
  const _PlatformCard({
    required this.platform,
    required this.status,
    required this.color,
  });

  final String platform;
  final String status;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.12),
          child: Text(
            platform.substring(0, 1),
            style: TextStyle(color: color, fontWeight: FontWeight.bold),
          ),
        ),
        title: Text(
          platform,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: const Text('信息流 · 搜索 · 私信'),
        trailing: Text(
          status,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class BilibiliPopularSection extends StatefulWidget {
  const BilibiliPopularSection({super.key});

  @override
  State<BilibiliPopularSection> createState() => _BilibiliPopularSectionState();
}

class _BilibiliPopularSectionState extends State<BilibiliPopularSection> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await bilibiliPopularJson(ps: 5);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final list = (decoded['data']?['list'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'B站热门',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: AppTextSize.titleSmall,
                  ),
                ),
              ),
              IconButton(
                tooltip: '刷新',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: AppInlineNotice(message: '加载失败：$_error'),
            ),
          if (!_loading && _error == null && _items.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('暂无数据'),
            ),
          for (final item in _items) _BilibiliVideoTile(item: item),
        ],
      ),
    );
  }
}

class _BilibiliVideoTile extends StatelessWidget {
  const _BilibiliVideoTile({required this.item});

  final Map<String, dynamic> item;

  String _text(String key, [String fallback = '']) =>
      (item[key] ?? fallback).toString();

  @override
  Widget build(BuildContext context) {
    final title = _text('title');
    final bvid = _text('bvid');
    final owner = (item['owner'] as Map?)?.cast<String, dynamic>() ?? const {};
    final author = (owner['name'] ?? '').toString();
    final stat = (item['stat'] as Map?)?.cast<String, dynamic>() ?? const {};
    final views = stat['view'] ?? 0;
    var pic = _text('pic');
    if (pic.startsWith('//')) pic = 'https:$pic';
    if (pic.startsWith('http://'))
      pic = pic.replaceFirst('http://', 'https://');

    return InkWell(
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => VideoPlayerPage(bvid: bvid, title: title),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.only(top: 8, right: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.xs),
              child: pic.isEmpty
                  ? const _CoverPlaceholder()
                  : Image.network(
                      pic,
                      width: 120,
                      height: 78,
                      fit: BoxFit.cover,
                      headers: const {'Referer': 'https://www.bilibili.com/'},
                      errorBuilder: (_, __, ___) => const _CoverPlaceholder(),
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(
                    '$bvid · 播放 $views',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 120,
      height: 78,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Icon(Icons.video_library_outlined),
    );
  }
}

class _SpikeStatusCard extends StatelessWidget {
  const _SpikeStatusCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: const Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Phase 0 Spike',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: AppTextSize.titleSmall,
              ),
            ),
            SizedBox(height: 8),
            Text('Flutter-OH 3.47.7-ohos-1.0.1 已跑通真机。'),
            Text('Rust core + B站推荐流/搜索/播放已接入；下一步：抖音。'),
          ],
        ),
      ),
    );
  }
}

class RustProbeCard extends StatefulWidget {
  const RustProbeCard({super.key});

  @override
  State<RustProbeCard> createState() => _RustProbeCardState();
}

class _RustProbeCardState extends State<RustProbeCard> {
  String _result = '尚未调用 Rust';

  void _run() {
    try {
      final info = coreInfoJson();
      final pong = ping(input: 'HarmonyOS');
      setState(() => _result = '$info\n$pong');
    } catch (e) {
      setState(() => _result = 'Rust call failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Rust core probe',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: AppTextSize.titleSmall,
              ),
            ),
            const SizedBox(height: 8),
            Text(_result),
            const SizedBox(height: 12),
            FilledButton(onPressed: _run, child: const Text('调用 Rust')),
          ],
        ),
      ),
    );
  }
}

class SearchScreen extends StatelessWidget {
  const SearchScreen({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      appBar: AppBar(title: const Text('搜索')),
      body: SearchPage(initialQuery: initialQuery),
    );
  }
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

enum _SearchKindFilter { all, user, video, bangumi, media, live }

enum _SearchSort { relevance, latest, heat }

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  _SearchKindFilter _kindFilter = _SearchKindFilter.all;
  _SearchSort _sort = _SearchSort.relevance;
  final _expandedPlatforms = <String>{};
  int _requestId = 0;
  bool _started = false;
  String _keyword = '';
  String _hotPlatform = 'bilibili';
  SearchDiscovery? _discovery;
  final Map<String, SearchSectionState> _sections = {
    'bilibili': SearchSectionState(),
    'douyin': SearchSectionState(),
    'douyu': SearchSectionState(),
    'huya': SearchSectionState(),
  };

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleQueryChanged);
    unawaited(_loadDiscovery());
    final initial = widget.initialQuery?.trim() ?? '';
    if (initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _searchTerm(initial);
      });
    }
  }

  @override
  void dispose() {
    _requestId++;
    _controller.removeListener(_handleQueryChanged);
    _controller.dispose();
    super.dispose();
  }

  void _handleQueryChanged() {
    final empty = _controller.text.trim().isEmpty;
    if (empty && _started) {
      setState(() {
        _started = false;
        _keyword = '';
        _requestId++;
      });
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadDiscovery() async {
    final data = await SearchDiscoveryService.load();
    if (mounted) setState(() => _discovery = data);
  }

  void _searchTerm(String term) {
    _controller.text = term;
    _controller.selection = TextSelection.collapsed(offset: term.length);
    unawaited(_search());
  }

  Future<void> _search() async {
    final keyword = _controller.text.trim();
    if (keyword.isEmpty) return;
    AppSettings.rememberSearch(keyword);
    final id = ++_requestId;
    setState(() {
      _started = true;
      _keyword = keyword;
      _expandedPlatforms.clear();
      for (final section in _sections.values) {
        section
          ..loading = true
          ..completed = false
          ..error = null
          ..users.clear()
          ..videos.clear()
          ..bangumis.clear()
          ..medias.clear()
          ..lives.clear();
      }
    });
    unawaited(_loadBilibili(id, keyword));
    unawaited(_loadDouyin(id, keyword));
    unawaited(_loadDouyu(id, keyword));
    unawaited(_loadHuya(id, keyword));
  }

  void _retryPlatform(String platform) {
    if (_keyword.isEmpty) return;
    final section = _sections[platform]!;
    setState(() {
      section
        ..loading = true
        ..completed = false
        ..error = null
        ..users.clear()
        ..videos.clear()
        ..bangumis.clear()
        ..medias.clear()
        ..lives.clear();
    });
    switch (platform) {
      case 'bilibili':
        unawaited(_loadBilibili(_requestId, _keyword));
      case 'douyin':
        unawaited(_loadDouyin(_requestId, _keyword));
      case 'douyu':
        unawaited(_loadDouyu(_requestId, _keyword));
      case 'huya':
        unawaited(_loadHuya(_requestId, _keyword));
    }
  }

  Future<void> _loadBilibili(int id, String keyword) async {
    final section = _sections['bilibili']!;
    final errors = <String>[];
    final users = <UnifiedSearchItem>[];
    final videos = <UnifiedSearchItem>[];
    final bangumis = <UnifiedSearchItem>[];
    final medias = <UnifiedSearchItem>[];
    final lives = <UnifiedSearchItem>[];
    try {
      videos.addAll(
        parseBilibiliVideos(
          await bilibiliSearchJson(keyword: keyword, page: 1, pageSize: 20),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('视频');
    }
    try {
      users.addAll(
        parseBilibiliUsers(
          await bilibiliSearchUsersJson(
            keyword: keyword,
            page: 1,
            pageSize: 20,
          ),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('人物');
    }
    try {
      bangumis.addAll(
        parseBilibiliBangumis(
          await bilibiliSearchBangumiJson(
            keyword: keyword,
            page: 1,
            pageSize: 20,
          ),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('番剧');
    }
    try {
      medias.addAll(
        parseBilibiliMedias(
          await bilibiliSearchMediaJson(
            keyword: keyword,
            page: 1,
            pageSize: 20,
          ),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('影视');
    }
    try {
      lives.addAll(
        parseBilibiliLives(
          await bilibiliSearchLiveJson(keyword: keyword, page: 1, pageSize: 20),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('直播');
    }
    if (!mounted || id != _requestId) return;
    setState(() {
      section
        ..users.addAll(_uniqueSearchItems(users))
        ..videos.addAll(_uniqueSearchItems(videos))
        ..bangumis.addAll(_uniqueSearchItems(bangumis))
        ..medias.addAll(_uniqueSearchItems(medias))
        ..lives.addAll(_uniqueSearchItems(lives))
        ..error = errors.isEmpty ? null : '${errors.join('、')}请求失败'
        ..loading = false
        ..completed = true;
    });
  }

  Future<void> _loadDouyin(int id, String keyword) async {
    final section = _sections['douyin']!;
    final errors = <String>[];
    final users = <UnifiedSearchItem>[];
    final videos = <UnifiedSearchItem>[];
    final lives = <UnifiedSearchItem>[];
    if (!DouyinSession.isLoggedIn) {
      if (!mounted || id != _requestId) return;
      setState(() {
        section
          ..error = '抖音搜索需要登录抖音账号'
          ..loading = false
          ..completed = true;
      });
      return;
    }
    try {
      videos.addAll(
        parseDouyinGeneral(
          await douyinSearchGeneralJson(keyword: keyword, offset: 0, count: 10),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('视频');
    }
    try {
      users.addAll(
        parseDouyinUsers(
          await douyinSearchUserJson(keyword: keyword, offset: 0, count: 10),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('人物');
    }
    try {
      lives.addAll(
        parseDouyinLives(
          await douyinSearchLiveJson(keyword: keyword, offset: 0, count: 10),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('直播');
    }
    if (!mounted || id != _requestId) return;
    setState(() {
      section
        ..users.addAll(_uniqueSearchItems(users))
        ..videos.addAll(_uniqueSearchItems(videos))
        ..lives.addAll(_uniqueSearchItems(lives))
        ..error = errors.isEmpty ? null : '${errors.join('、')}请求失败'
        ..loading = false
        ..completed = true;
    });
  }

  Future<void> _loadDouyu(int id, String keyword) async {
    final section = _sections['douyu']!;
    final errors = <String>[];
    final users = <UnifiedSearchItem>[];
    final videos = <UnifiedSearchItem>[];
    final lives = <UnifiedSearchItem>[];
    try {
      lives.addAll(
        parseDouyuShows(
          await douyuSearchShowJson(keyword: keyword, page: 1),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('直播');
    }
    try {
      users.addAll(
        parseDouyuUsers(
          await douyuSearchUserJson(keyword: keyword, page: 1),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('人物');
    }
    try {
      videos.addAll(
        parseDouyuVideos(
          await douyuSearchVideoJson(keyword: keyword, page: 1),
          keyword,
        ),
      );
    } catch (_) {
      errors.add('视频');
    }
    if (lives.isEmpty && users.isEmpty) {
      // Search is IP rate-limited on some networks. The homepage live list is
      // a lighter endpoint and can still supply live/user results.
      final fallbackLives = <UnifiedSearchItem>[];
      try {
        for (var page = 1; page <= 2; page++) {
          final raw = await douyuLiveListJson(page: page);
          final items = parseDouyuLiveList(raw, keyword);
          if (items.isNotEmpty) fallbackLives.addAll(items);
        }
      } catch (_) {}
      if (fallbackLives.isNotEmpty) {
        lives.addAll(_uniqueSearchItems(fallbackLives));
        users.addAll(douyuUsersFromLiveItems(lives, keyword));
        errors.removeWhere((item) => item == '直播' || item == '人物');
      }
    }
    if (!mounted || id != _requestId) return;
    setState(() {
      section
        ..users.addAll(_uniqueSearchItems(users))
        ..videos.addAll(_uniqueSearchItems(videos))
        ..lives.addAll(_uniqueSearchItems(lives))
        ..error = errors.isEmpty ? null : '${errors.join('、')}请求失败'
        ..loading = false
        ..completed = true;
    });
  }

  Future<void> _loadHuya(int id, String keyword) async {
    final section = _sections['huya']!;
    final errors = <String>[];
    final users = <UnifiedSearchItem>[];
    final lives = <UnifiedSearchItem>[];
    try {
      final parsed = parseHuyaSearch(
        await huyaSearchJson(keyword: keyword),
        keyword,
      );
      users.addAll(parsed.where((item) => item.kind == 'user'));
      lives.addAll(parsed.where((item) => item.kind == 'live'));
    } catch (_) {
      errors.add('搜索');
    }
    if (lives.isEmpty && users.isEmpty) {
      // The search index occasionally rate-limits; the public live list still
      // lets a matching Huya room show up in search.
      try {
        for (var page = 1; page <= 3; page++) {
          final parsed = parseHuyaLiveList(
            await huyaLiveListJson(page: page),
            keyword,
          );
          lives.addAll(parsed);
        }
        for (final live in lives) {
          users.add(
            UnifiedSearchItem(
              kind: 'user',
              platform: 'huya',
              id: live.authorId,
              title: live.authorName,
              cover: live.authorAvatar,
              authorName: live.authorName,
              authorAvatar: live.authorAvatar,
              authorId: live.authorId,
              authorUid: live.authorUid,
              live: true,
              roomId: live.roomId,
              online: live.online,
              relevance: live.relevance,
            ),
          );
        }
        if (lives.isNotEmpty) errors.clear();
      } catch (_) {}
    }
    if (!mounted || id != _requestId) return;
    setState(() {
      section
        ..users.addAll(_uniqueSearchItems(users))
        ..lives.addAll(_uniqueSearchItems(lives))
        ..error = errors.isEmpty ? null : '${errors.join('、')}请求失败'
        ..loading = false
        ..completed = true;
    });
  }

  String _sortLabel(_SearchSort sort) {
    switch (sort) {
      case _SearchSort.relevance:
        return '综合';
      case _SearchSort.latest:
        return '最新';
      case _SearchSort.heat:
        return '热度';
    }
  }

  void _sortContent(List<UnifiedSearchItem> entries) {
    switch (_sort) {
      case _SearchSort.relevance:
        sortUnifiedContent(entries);
      case _SearchSort.latest:
        entries.sort((a, b) {
          final byTime = b.publishTime.compareTo(a.publishTime);
          if (byTime != 0) return byTime;
          return b.relevance.compareTo(a.relevance);
        });
      case _SearchSort.heat:
        entries.sort((a, b) {
          final aHeat = a.kind == 'live' ? a.online : a.playCount;
          final bHeat = b.kind == 'live' ? b.online : b.playCount;
          final byHeat = bHeat.compareTo(aHeat);
          if (byHeat != 0) return byHeat;
          return b.relevance.compareTo(a.relevance);
        });
    }
  }

  List<UnifiedSearchItem> _uniqueSearchItems(List<UnifiedSearchItem> items) {
    final seen = <String>{};
    return items
        .where((item) => seen.add('${item.platform}:${item.kind}:${item.id}'))
        .toList();
  }

  List<UnifiedSearchItem> get _people {
    final all = <UnifiedSearchItem>[];
    for (final section in _sections.values) {
      all.addAll(section.users);
    }
    final people = _uniqueSearchItems(all);
    sortUnifiedPeople(people);
    return people;
  }

  Future<void> _openPerson(UnifiedSearchItem item) async {
    if (item.live && item.roomId.isNotEmpty) {
      final matched = _findLiveForUser(item);
      await _openLive(matched ?? item);
      return;
    }
    if (item.platform == 'huya') {
      if (item.roomId.isNotEmpty) {
        await _openLive(item);
      } else {
        _searchNotice('虎牙主播暂不支持主页');
      }
      return;
    }
    if (item.platform == 'bilibili' || item.platform == 'douyin') {
      final seed = ReelEntry(
        platform: item.platform,
        id: '',
        aid: 0,
        title: item.title,
        authorName: item.authorName,
        authorAvatar: item.authorAvatar,
        authorId: item.authorId,
        authorUid: item.authorUid,
        authorFollowed: false,
        cover: item.authorAvatar,
        directVideoUrl: null,
        likeCount: 0,
        commentCount: 0,
        shareCount: 0,
        liked: false,
        likeStateKnown: true,
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => AuthorProfilePage(seed: seed)),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => _DouyuProfilePage(item: item)),
    );
  }

  UnifiedSearchItem? _findLiveForUser(UnifiedSearchItem user) {
    for (final section in _sections.values) {
      for (final live in section.lives) {
        if (live.platform == user.platform &&
            (live.roomId == user.roomId || live.authorId == user.authorId)) {
          return live;
        }
      }
    }
    return null;
  }

  Future<void> _openLive(UnifiedSearchItem item) async {
    final room = LiveRoom(
      platform: item.platform,
      roomId: item.roomId.isEmpty ? item.id : item.roomId,
      title: item.title,
      anchor: item.authorName,
      avatar: item.authorAvatar,
      cover: item.cover,
      online: item.online,
      videoUrl: item.videoUrl,
      orientation: 1,
    );
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => LiveRoomPage(room: room)));
  }

  Future<void> _openContent(UnifiedSearchItem item) async {
    if (item.kind == 'live') {
      await _openLive(item);
      return;
    }
    if (item.platform == 'bilibili' &&
        (item.kind == 'bangumi' || item.kind == 'media')) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BilibiliPgcPage(
            seasonId: item.id,
            title: item.title,
            kindLabel: item.kind == 'bangumi' ? '番剧' : '影视',
            cover: item.cover,
          ),
        ),
      );
      return;
    }
    if (item.platform == 'bilibili') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(bvid: item.id, title: item.title),
        ),
      );
      return;
    }
    if (item.platform == 'douyin') {
      if (item.videoUrl.isEmpty) {
        _searchNotice('这条抖音视频没有可用播放地址');
        return;
      }
      final entry = ReelEntry(
        platform: 'douyin',
        id: item.id,
        aid: 0,
        title: item.title,
        authorName: item.authorName,
        authorAvatar: item.authorAvatar,
        authorId: item.authorId,
        authorUid: item.authorUid,
        authorFollowed: false,
        cover: item.cover,
        directVideoUrl: item.videoUrl,
        likeCount: item.likeCount,
        commentCount: item.commentCount,
        shareCount: 0,
        liked: false,
        likeStateKnown: true,
        durationMs: item.durationMs,
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ReelPagerPage(items: [entry], initialIndex: 0),
        ),
      );
      return;
    }
    _searchNotice('斗鱼视频暂未接入站内播放');
  }

  void _searchNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  bool get _allCompleted =>
      _sections.values.every((section) => section.completed);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final people = _people;
    final allDone = _allCompleted;
    final anyContent = switch (_kindFilter) {
      _SearchKindFilter.user => people.isNotEmpty,
      _SearchKindFilter.video => _sections.values.any(
        (section) => section.videos.isNotEmpty,
      ),
      _SearchKindFilter.bangumi => _sections.values.any(
        (section) => section.bangumis.isNotEmpty,
      ),
      _SearchKindFilter.media => _sections.values.any(
        (section) => section.medias.isNotEmpty,
      ),
      _SearchKindFilter.live => _sections.values.any(
        (section) => section.lives.isNotEmpty,
      ),
      _SearchKindFilter.all =>
        people.isNotEmpty ||
            _sections.values.any((section) => section.hasContent),
    };
    return ListView(
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 16,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            '聚合搜索 · B站 / 抖音 / 斗鱼 / 虎牙',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  autofocus: false,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    hintText: '搜索人物、视频、番剧、影视或直播',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _controller.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空搜索',
                            onPressed: _controller.clear,
                            icon: const Icon(Icons.close),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _search, child: const Text('搜索')),
            ],
          ),
        ),
        if (_started)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final option in const [
                  (_SearchKindFilter.all, '全部'),
                  (_SearchKindFilter.user, '人物'),
                  (_SearchKindFilter.video, '视频'),
                  (_SearchKindFilter.bangumi, '番剧'),
                  (_SearchKindFilter.media, '影视'),
                  (_SearchKindFilter.live, '直播'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(option.$2),
                      selected: _kindFilter == option.$1,
                      onSelected: (_) =>
                          setState(() => _kindFilter = option.$1),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: PopupMenuButton<_SearchSort>(
                    tooltip: '排序方式',
                    initialValue: _sort,
                    onSelected: (value) => setState(() => _sort = value),
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: _SearchSort.relevance,
                        child: Text('综合排序'),
                      ),
                      PopupMenuItem(
                        value: _SearchSort.latest,
                        child: Text('最新发布'),
                      ),
                      PopupMenuItem(
                        value: _SearchSort.heat,
                        child: Text('热度优先'),
                      ),
                    ],
                    child: Chip(
                      label: Text('排序：${_sortLabel(_sort)}'),
                      avatar: const Icon(Icons.sort, size: AppIconSize.xs),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (!_started && _controller.text.trim().isEmpty)
          _buildDiscovery(theme),
        if (!_started)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: ValueListenableBuilder<List<String>>(
              valueListenable: AppSettings.searchHistory,
              builder: (context, history, _) {
                if (history.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '最近搜索',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: AppSettings.clearSearchHistory,
                          child: const Text('清空'),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final item in history)
                          ActionChip(
                            label: Text(item),
                            onPressed: () {
                              _controller.text = item;
                              _search();
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                );
              },
            ),
          ),
        if (!_started)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              '输入关键词后同时搜索 B站 / 抖音 / 斗鱼 / 虎牙；B站支持视频、番剧、影视与直播，虎牙支持直播与主播，各平台独立加载，单个平台失败不影响其他结果。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        if (_started &&
            people.isNotEmpty &&
            (_kindFilter == _SearchKindFilter.all ||
                _kindFilter == _SearchKindFilter.user)) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Text(
              '人物',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          SizedBox(
            height: 154,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: people.length > 30 ? 30 : people.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) => _PersonSearchCard(
                item: people[index],
                onTap: () => _openPerson(people[index]),
              ),
            ),
          ),
        ],
        if (_kindFilter != _SearchKindFilter.user)
          for (final platform in const ['bilibili', 'douyin', 'douyu', 'huya'])
            _buildPlatformSection(platform),
        if (_started && allDone && !anyContent)
          Padding(
            padding: const EdgeInsets.all(28),
            child: Center(
              child: Text(
                _kindFilter == _SearchKindFilter.all
                    ? '四个平台暂时都没有找到相关内容，换个关键词试试。'
                    : '当前筛选下没有结果，换个分类或关键词试试。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildDiscovery(ThemeData theme) {
    final related = CurrentDouyinVideo.relatedTerms;
    final discovery = _discovery;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (related.isNotEmpty) ...[
            Text(
              '大家都在搜',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (final term in related)
                  ActionChip(
                    label: Text(term),
                    onPressed: () => _searchTerm(term),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          if (discovery == null)
            const LinearProgressIndicator(minHeight: 2)
          else ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final section in discovery.sections) ...[
                    ChoiceChip(
                      label: Text(section.label.replaceAll('热搜', '')),
                      selected: _hotPlatform == section.platform,
                      showCheckmark: false,
                      labelStyle: TextStyle(
                        fontSize: AppTextSize.label,
                        fontWeight: _hotPlatform == section.platform
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                      labelPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xxs,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: AppSpacing.xxs,
                      ),
                      onSelected: (selected) {
                        if (!selected) return;
                        setState(() => _hotPlatform = section.platform);
                      },
                    ),
                    if (section != discovery.sections.last)
                      const SizedBox(width: AppSpacing.xs),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            _buildHotSection(
              theme,
              discovery.sections.firstWhere(
                (section) => section.platform == _hotPlatform,
                orElse: () => discovery.sections.first,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHotSection(ThemeData theme, SearchHotSection section) {
    final words = section.keywords;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  section.label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (section.error != null)
                Text(
                  section.error!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: AppColors.textTertiary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          if (words.isNotEmpty)
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (var i = 0; i < words.length; i++)
                  ActionChip(
                    avatar: i < 3
                        ? Text(
                            '${i + 1}',
                            style: TextStyle(
                              color: i == 0
                                  ? AppColors.like
                                  : AppColors.textSecondary,
                              fontSize: AppTextSize.caption,
                              fontWeight: FontWeight.w800,
                            ),
                          )
                        : null,
                    label: Text(words[i]),
                    onPressed: () => _searchTerm(words[i]),
                  ),
              ],
            )
          else if (section.error == null)
            Text(
              '暂无热搜',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textTertiary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPlatformSection(String platform) {
    if (platform != 'bilibili' &&
        (_kindFilter == _SearchKindFilter.bangumi ||
            _kindFilter == _SearchKindFilter.media)) {
      // PGC results are a Bilibili-only category; do not show unrelated
      // platform errors under the 番剧/影视 filters.
      return const SizedBox.shrink();
    }
    final section = _sections[platform]!;
    if (!section.loading && !section.completed) return const SizedBox.shrink();
    final entries = switch (_kindFilter) {
      _SearchKindFilter.video => <UnifiedSearchItem>[...section.videos],
      _SearchKindFilter.bangumi => <UnifiedSearchItem>[...section.bangumis],
      _SearchKindFilter.media => <UnifiedSearchItem>[...section.medias],
      _SearchKindFilter.live => <UnifiedSearchItem>[...section.lives],
      _SearchKindFilter.all => <UnifiedSearchItem>[
        ...section.videos,
        ...section.bangumis,
        ...section.medias,
        ...section.lives,
      ],
      _SearchKindFilter.user => <UnifiedSearchItem>[],
    };
    _sortContent(entries);
    final hasContent = entries.isNotEmpty;
    if (!section.loading && !hasContent && section.error == null) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PlatformBadge(platform: platform),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  switch (platform) {
                    'bilibili' => 'B站结果',
                    'douyin' => '抖音结果',
                    'douyu' => '斗鱼结果',
                    'huya' => '虎牙结果',
                    _ => '搜索结果',
                  },
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (section.loading)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (section.loading && !hasContent)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (section.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      section.error!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: section.loading
                        ? null
                        : () => _retryPlatform(platform),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          if (hasContent)
            for (final item
                in (_expandedPlatforms.contains(platform)
                    ? entries
                    : entries.take(4)))
              _UnifiedResultCard(item: item, onTap: () => _openContent(item)),
          if (entries.length > 4)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() {
                  if (_expandedPlatforms.contains(platform)) {
                    _expandedPlatforms.remove(platform);
                  } else {
                    _expandedPlatforms.add(platform);
                  }
                }),
                child: Text(
                  _expandedPlatforms.contains(platform)
                      ? '收起'
                      : '查看更多（${entries.length - 4}）',
                ),
              ),
            ),
          if (!section.loading && !hasContent && section.error == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '未找到结果',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PersonSearchCard extends StatelessWidget {
  const _PersonSearchCard({required this.item, required this.onTap});

  final UnifiedSearchItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 122,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(
            color: item.live
                ? AppColors.like.withValues(alpha: 0.75)
                : AppColors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: item.live ? AppColors.like : AppColors.transparent,
                      width: 2,
                    ),
                  ),
                  child: _SearchAvatar(
                    url: item.authorAvatar,
                    platform: item.platform,
                    size: 52,
                  ),
                ),
                if (item.live)
                  Positioned(
                    left: -6,
                    right: -6,
                    bottom: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.like,
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                      ),
                      child: const Text(
                        '直播中',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppColors.white,
                          fontSize: AppTextSize.label,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              item.title.isEmpty ? item.authorName : item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                PlatformBadge(platform: item.platform, compact: true),
                if (item.followers > 0) ...[
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${_searchCount(item.followers)}粉丝',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _UnifiedResultCard extends StatelessWidget {
  const _UnifiedResultCard({required this.item, required this.onTap});

  final UnifiedSearchItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLive = item.kind == 'live';
    final isBangumi = item.kind == 'bangumi';
    final isPgc = isBangumi || item.kind == 'media';
    final kindLabel = isLive
        ? '直播'
        : isPgc
        ? (isBangumi ? '番剧' : '影视')
        : '视频';
    final subtitle = isLive
        ? '${_searchCount(item.online)} 人气'
        : isPgc
        ? (item.subtitle.isEmpty ? kindLabel : item.subtitle)
        : '${_searchCount(item.likeCount)} 播放 · ${_searchDuration(item.durationMs)}';
    return GlassPanel(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(10),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.xs),
                child: item.cover.isEmpty
                    ? Container(
                        width: 112,
                        height: 74,
                        color: AppColors.white10,
                        child: const Icon(Icons.image_outlined),
                      )
                    : Image.network(
                        item.cover,
                        width: 112,
                        height: 74,
                        fit: BoxFit.cover,
                        headers: _searchImageHeaders(item.platform),
                        errorBuilder: (_, _, _) => Container(
                          width: 112,
                          height: 74,
                          color: AppColors.white10,
                          child: const Icon(Icons.image_outlined),
                        ),
                      ),
              ),
              if (isLive)
                Positioned(
                  left: 6,
                  top: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.like,
                      borderRadius: BorderRadius.circular(AppRadius.badge),
                    ),
                    child: const Text(
                      '直播',
                      style: TextStyle(
                        color: AppColors.white,
                        fontSize: AppTextSize.label,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              if (isPgc)
                Positioned(
                  left: 6,
                  top: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isBangumi
                          ? const Color(0xFFFB7299)
                          : const Color(0xFF7C5CFF),
                      borderRadius: BorderRadius.circular(AppRadius.badge),
                    ),
                    child: Text(
                      kindLabel,
                      style: const TextStyle(
                        color: AppColors.white,
                        fontSize: AppTextSize.caption,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title.isEmpty ? item.authorName : item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                if (item.authorName.isNotEmpty)
                  Text(
                    item.authorName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PlatformBadge(platform: item.platform, compact: true),
                    Text(kindLabel, style: theme.textTheme.labelSmall),
                    Text(
                      subtitle,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (isPgc)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Icon(
                Icons.playlist_play_rounded,
                size: 22,
                color: theme.colorScheme.primary,
              ),
            ),
        ],
      ),
    );
  }
}

class _SearchAvatar extends StatelessWidget {
  const _SearchAvatar({
    required this.url,
    required this.platform,
    required this.size,
  });

  final String url;
  final String platform;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) {
      return CircleAvatar(radius: size / 2, child: const Icon(Icons.person));
    }
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * 2).round(),
        headers: _searchImageHeaders(platform),
        errorBuilder: (_, _, _) =>
            CircleAvatar(radius: size / 2, child: const Icon(Icons.person)),
      ),
    );
  }
}

class _DouyuProfilePage extends StatelessWidget {
  const _DouyuProfilePage({required this.item});

  final UnifiedSearchItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassScaffold(
      appBar: AppBar(title: const Text('斗鱼主播')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          GlassPanel(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                _SearchAvatar(
                  url: item.authorAvatar,
                  platform: 'douyu',
                  size: 92,
                ),
                const SizedBox(height: 12),
                Text(
                  item.authorName.isEmpty ? item.title : item.authorName,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const PlatformBadge(platform: 'douyu'),
                    if (item.followers > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        '${_searchCount(item.followers)} 粉丝',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
                if (item.live) ...[
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => LiveRoomPage(
                          room: LiveRoom(
                            platform: 'douyu',
                            roomId: item.roomId.isEmpty ? item.id : item.roomId,
                            title: item.title,
                            anchor: item.authorName,
                            avatar: item.authorAvatar,
                            cover: item.cover,
                            online: item.online,
                            videoUrl: item.videoUrl,
                            orientation: 1,
                          ),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.live_tv_rounded),
                    label: const Text('进入直播间'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '当前版本提供斗鱼主播资料与直播入口；斗鱼视频播放与完整作品列表将在后续版本补齐。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

String _searchCount(int value) {
  if (value >= 100000000) return '${(value / 100000000).toStringAsFixed(1)}亿';
  if (value >= 10000) return '${(value / 10000).toStringAsFixed(1)}万';
  return value.toString();
}

String _searchDuration(int milliseconds) {
  if (milliseconds <= 0) return '--:--';
  final seconds = milliseconds ~/ 1000;
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}';
}

Map<String, String> _searchImageHeaders(String platform) {
  if (platform == 'bilibili') {
    return const {'Referer': 'https://www.bilibili.com/'};
  }
  if (platform == 'douyu') {
    return const {'Referer': 'https://www.douyu.com/'};
  }
  return const {'Referer': 'https://www.douyin.com/'};
}

bool _isAccountError(String raw) {
  final lower = raw.toLowerCase();
  return raw.contains('登录') ||
      raw.contains('会话校验') ||
      raw.contains('失效') ||
      lower.contains('cookie') ||
      lower.contains('auth') ||
      lower.contains('token');
}

String _friendlyAccountError(String raw) {
  if (_isAccountError(raw)) {
    return '部分平台登录已失效，请重新登录后重试';
  }
  if (raw.contains('超时') || raw.toLowerCase().contains('timeout')) {
    return '加载超时，请检查网络后重试';
  }
  return '加载失败，请稍后重试';
}

class InboxPage extends StatefulWidget {
  const InboxPage({
    super.key,
    this.active = false,
    this.prefetchUnread = false,
    this.onUnreadChanged,
    this.onOpenMe,
  });

  final bool active;
  final bool prefetchUnread;
  final ValueChanged<int>? onUnreadChanged;
  final VoidCallback? onOpenMe;

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  @override
  Widget build(BuildContext context) {
    return UnifiedInboxSection(
      active: widget.active || widget.prefetchUnread,
      onUnreadChanged: widget.onUnreadChanged,
      onOpenMe: widget.onOpenMe,
      bottomPadding:
          MediaQuery.paddingOf(context).bottom +
          _navHeight +
          _navBottomMargin +
          16,
    );
  }
}

String _normalizeNotificationAvatar(String value) {
  final v = value.trim();
  if (v.startsWith('//')) return 'https:$v';
  if (v.startsWith('http://')) return 'https://${v.substring(7)}';
  return v;
}

class _InteractionNotice {
  const _InteractionNotice({
    required this.id,
    required this.platform,
    required this.type,
    required this.userName,
    required this.userAvatar,
    required this.text,
    required this.content,
    required this.targetTitle,
    required this.targetUrl,
    required this.timestampMs,
    required this.userCount,
  });

  final String id;
  final String platform;
  final String type;
  final String userName;
  final String userAvatar;
  final String text;
  final String content;
  final String targetTitle;
  final String targetUrl;
  final int timestampMs;
  final int userCount;

  factory _InteractionNotice.fromJson(Map<String, dynamic> json) {
    int intValue(Object? value) =>
        value is num ? value.toInt() : int.tryParse('${value ?? ''}') ?? 0;
    return _InteractionNotice(
      id: '${json['id'] ?? ''}',
      platform: '${json['platform'] ?? ''}',
      type: '${json['type'] ?? ''}',
      userName: '${json['userName'] ?? ''}',
      userAvatar: _normalizeNotificationAvatar('${json['userAvatar'] ?? ''}'),
      text: '${json['text'] ?? ''}',
      content: '${json['content'] ?? ''}',
      targetTitle: '${json['targetTitle'] ?? ''}',
      targetUrl: '${json['targetUrl'] ?? ''}',
      timestampMs: intValue(json['timestampMs']),
      userCount: intValue(json['userCount']).clamp(1, 9999),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'platform': platform,
    'type': type,
    'userName': userName,
    'userAvatar': userAvatar,
    'text': text,
    'content': content,
    'targetTitle': targetTitle,
    'targetUrl': targetUrl,
    'timestampMs': timestampMs,
    'userCount': userCount,
  };
}

class NotificationsSection extends StatefulWidget {
  const NotificationsSection({
    super.key,
    this.active = false,
    this.initialFilter = 'all',
    this.showHeader = true,
  });

  final bool active;
  final String initialFilter;
  final bool showHeader;

  @override
  State<NotificationsSection> createState() => _NotificationsSectionState();
}

class _NotificationsSectionState extends State<NotificationsSection> {
  bool _loading = false;
  bool _loaded = false;
  String? _error;
  String _filter = 'all';
  bool _expanded = false;
  int _requestVersion = 0;
  List<_InteractionNotice> _items = [];

  @override
  void initState() {
    super.initState();
    if (const {
      'all',
      'like',
      'reply',
      'follow',
      'interaction',
    }.contains(widget.initialFilter)) {
      _filter = widget.initialFilter;
    }
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(covariant NotificationsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    final version = ++_requestVersion;
    final errors = <String>[];
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final cached = await DmCache.loadInteractionNotices();
    if (cached != null && mounted) {
      final cachedItems = cached
          .whereType<Map>()
          .map(
            (item) => _InteractionNotice.fromJson(item.cast<String, dynamic>()),
          )
          .toList();
      if (cachedItems.isNotEmpty) {
        setState(() {
          _items = cachedItems;
          _loaded = true;
        });
      }
    }
    Future<List<_InteractionNotice>> fetch(
      String label,
      Future<String> Function() request,
    ) async {
      try {
        final raw = await request();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final nested = decoded['errors'];
        if (nested is List) {
          errors.addAll(nested.map((value) => '$label：$value'));
        }
        return (decoded['notifications'] as List? ?? const [])
            .whereType<Map>()
            .map(
              (item) =>
                  _InteractionNotice.fromJson(item.cast<String, dynamic>()),
            )
            .toList();
      } catch (e) {
        errors.add('$label：$e');
        return const <_InteractionNotice>[];
      }
    }

    final futures = <Future<List<_InteractionNotice>>>[];
    if (BilibiliSession.isLoggedIn) {
      final cookie = BilibiliSession.cookie!;
      final uid = BilibiliSession.uid;
      if (uid != null) {
        futures.add(
          fetch(
            'B站',
            () => bilibiliNotificationsJson(
              cookie: cookie,
              uid: BigInt.from(uid),
            ),
          ),
        );
      }
    }
    if (DouyinSession.isLoggedIn) {
      futures.add(fetch('抖音', douyinNotificationsJson));
    }
    final lists = await Future.wait(futures);
    final biliLogged = BilibiliSession.isLoggedIn;
    final douyinLogged = DouyinSession.isLoggedIn;
    final merged = <String, _InteractionNotice>{};
    for (final item in _items) {
      if ((item.platform == 'bilibili' && biliLogged) ||
          (item.platform == 'douyin' && douyinLogged)) {
        merged['${item.platform}:${item.id}'] = item;
      }
    }
    for (final item in lists.expand((list) => list)) {
      merged['${item.platform}:${item.id}'] = item;
    }
    final notifications = merged.values.toList()
      ..sort((a, b) => b.timestampMs.compareTo(a.timestampMs));
    if (!mounted || version != _requestVersion) return;
    setState(() {
      _items = notifications;
      _loading = false;
      _loaded = true;
      _expanded = false;
      _error = notifications.isEmpty && errors.isNotEmpty ? errors.first : null;
      if (errors.isNotEmpty) {
        debugPrint('[notifications] load errors: $errors');
      }
    });
    await DmCache.saveInteractionNotices(
      notifications.map((item) => item.toJson()).toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filtered = _items.where((item) {
      if (_filter == 'all') return true;
      if (_filter == 'interaction') {
        return item.type == 'like' || item.type == 'reply';
      }
      return item.type == _filter;
    }).toList();
    final noLogin = !BilibiliSession.isLoggedIn && !DouyinSession.isLoggedIn;
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.showHeader)
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '互动提醒',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: AppTextSize.titleSmall,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '刷新互动提醒',
                  onPressed: _loading ? null : _load,
                  icon: _loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
              ],
            ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (!_loading && noLogin)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 8),
              child: Text('登录后查看点赞、回复和关注提醒', style: theme.textTheme.bodySmall),
            ),
          if (!noLogin && _items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 2, right: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _filterChip('全部 ${_items.length}', 'all'),
                  _filterChip(
                    '互动 ${_items.where((item) => item.type == 'like' || item.type == 'reply').length}',
                    'interaction',
                  ),
                  _filterChip(
                    '点赞 ${_items.where((item) => item.type == 'like').length}',
                    'like',
                  ),
                  _filterChip(
                    '回复 ${_items.where((item) => item.type == 'reply').length}',
                    'reply',
                  ),
                  _filterChip(
                    '关注 ${_items.where((item) => item.type == 'follow').length}',
                    'follow',
                  ),
                ],
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: AppInlineNotice(
                message: '部分提醒加载失败，请检查网络或登录后重试',
                compact: true,
                actionLabel: '重试',
                onAction: _load,
              ),
            ),
          if (_loaded && !noLogin && filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2),
              child: Text(
                '暂无${_filter == 'all' ? '' : _filterLabel(_filter)}提醒',
                style: theme.textTheme.bodySmall,
              ),
            ),
          for (final item in filtered.take(_expanded ? 20 : 2))
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _openNotification(item),
              child: _NotificationTile(item: item),
            ),
          if (filtered.length > 2)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(_expanded ? '收起' : '展开更多（${filtered.length}）'),
              ),
            ),
          if (_expanded && filtered.length > 20)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 8),
              child: Text('仅显示最近 20 条', style: theme.textTheme.labelSmall),
            ),
        ],
      ),
    );
  }

  Future<void> _openNotification(_InteractionNotice item) async {
    final url = item.targetUrl.trim();
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('这条提醒没有可打开的链接'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('提醒链接已复制'), duration: Duration(seconds: 2)),
    );
  }

  Widget _filterChip(String label, String value) {
    final selected = _filter == value;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: selected
          ? null
          : () => setState(() {
              _filter = value;
              _expanded = false;
            }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.white
              : AppColors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(
            color: selected
                ? AppColors.transparent
                : AppColors.white.withValues(alpha: 0.10),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.black : AppColors.white70,
            fontSize: AppTextSize.label,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  String _filterLabel(String value) {
    switch (value) {
      case 'like':
        return '点赞';
      case 'reply':
        return '回复';
      case 'follow':
        return '关注';
      case 'interaction':
        return '互动';
      default:
        return '';
    }
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({required this.item});

  final _InteractionNotice item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (item.type) {
      'like' => AppColors.likeSoft,
      'reply' => AppColors.interactionBlue,
      _ => AppColors.interactionCyan,
    };
    final icon = switch (item.type) {
      'like' => Icons.favorite_rounded,
      'reply' => Icons.chat_bubble_rounded,
      _ => Icons.person_add_alt_1_rounded,
    };
    final name = item.userName.isEmpty
        ? (item.platform == 'bilibili' ? 'B站用户' : '抖音用户')
        : item.userName;
    final who = item.userCount > 1 ? '$name 等 ${item.userCount} 人' : name;
    final subtitle = item.content.isNotEmpty ? item.content : item.targetTitle;
    final time = _formatDmTime(item.timestampMs);
    return Padding(
      padding: const EdgeInsets.only(top: 7, bottom: 7, right: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              CircleAvatar(
                radius: 21,
                backgroundImage: item.userAvatar.isEmpty
                    ? null
                    : NetworkImage(item.userAvatar),
                child: item.userAvatar.isEmpty
                    ? const Icon(Icons.person)
                    : null,
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: 17,
                  height: 17,
                  decoration: BoxDecoration(
                    color: AppColors.iconChipBg,
                    shape: BoxShape.circle,
                    border: Border.all(color: color, width: 1),
                  ),
                  child: Icon(icon, size: AppIconSize.micro, color: color),
                ),
              ),
            ],
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: who,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: ' ${item.text}'),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                if (subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    PlatformBadge(platform: item.platform, compact: true),
                    if (time.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(time, style: theme.textTheme.labelSmall),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum _InboxFilter { all, bilibili, douyin }

enum _InboxMenuAction { all, bilibili, douyin, biliMutual, biliAll }

class _UnifiedInboxEntry {
  const _UnifiedInboxEntry({
    required this.platform,
    required this.name,
    required this.avatar,
    required this.preview,
    required this.timestampMs,
    required this.unread,
    required this.data,
    this.ownerUid = '',
    this.sparkDays = 0,
    this.sparkState = '',
  });

  final String platform;
  final String name;
  final String avatar;
  final String preview;
  final int timestampMs;
  final int unread;
  final Map<String, dynamic> data;
  final String ownerUid;
  final int sparkDays;
  final String sparkState;
}

void _openInboxEntry(
  BuildContext context,
  _UnifiedInboxEntry entry,
  VoidCallback? onRead,
) {
  if (entry.platform == 'bilibili') {
    final raw = entry.data['talker_id'];
    final talkerId = raw is int ? BigInt.from(raw) : BigInt.tryParse('$raw');
    if (talkerId == null) return;
    final type = entry.data['session_type'];
    final sessionType = type is int ? type : int.tryParse('$type') ?? 1;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BilibiliChatPage(
          talkerId: talkerId,
          sessionType: sessionType,
          title: entry.name,
          onRead: onRead,
        ),
      ),
    );
    return;
  }
  final id = '${entry.data['conversationId'] ?? ''}';
  if (id.isEmpty) return;
  final type = entry.data['conversationType'];
  final conversationType = type is int ? type : int.tryParse('$type') ?? 1;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DouyinChatPage(
        conversationId: id,
        conversationShortId: '${entry.data['conversationShortId'] ?? ''}',
        conversationType: conversationType,
        title: entry.name,
        ticket: '${entry.data['ticket'] ?? ''}',
        ownUid: entry.ownerUid,
        sparkDays: entry.sparkDays,
        sparkState: entry.sparkState,
        unreadCount: entry.unread,
        onRead: onRead,
      ),
    ),
  );
}

class _InboxContactRail extends StatelessWidget {
  const _InboxContactRail({required this.entries, required this.onOpen});

  final List<_UnifiedInboxEntry> entries;
  final ValueChanged<_UnifiedInboxEntry> onOpen;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 98,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final entry = entries[index];
          final ringColor = entry.platform == 'bilibili'
              ? AppColors.livePaleBlue
              : AppColors.livePink;
          final fallback = ColoredBox(
            color: AppColors.white12,
            child: Icon(
              entry.platform == 'bilibili'
                  ? Icons.live_tv_rounded
                  : Icons.person_rounded,
              color: AppColors.white70,
              size: 24,
            ),
          );
          return SizedBox(
            width: 66,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: () => onOpen(entry),
              child: Column(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 58,
                        height: 58,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: ringColor.withValues(alpha: 0.8),
                            width: 3,
                          ),
                          color: AppColors.black.withValues(alpha: 0.25),
                        ),
                        child: ClipOval(
                          child: entry.avatar.isEmpty
                              ? fallback
                              : Image.network(
                                  entry.avatar,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => fallback,
                                ),
                        ),
                      ),
                      if (entry.unread > 0)
                        Positioned(
                          right: -1,
                          top: -1,
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: AppColors.likeSoft,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppColors.black,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.white70,
                      fontSize: AppTextSize.caption,
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _InboxCategoryPanel extends StatelessWidget {
  const _InboxCategoryPanel({
    required this.onOpenFollowers,
    required this.onOpenInteractions,
  });

  final VoidCallback onOpenFollowers;
  final VoidCallback onOpenInteractions;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        children: [
          _InboxCategoryRow(
            icon: Icons.people_alt_rounded,
            color: AppColors.interactionBlue,
            title: '新关注我的',
            subtitle: '查看新增关注',
            onTap: onOpenFollowers,
          ),
          _InboxCategoryRow(
            icon: Icons.forum_rounded,
            color: AppColors.likeSoft,
            title: '互动消息',
            subtitle: '查看点赞、评论与回复',
            onTap: onOpenInteractions,
          ),
        ],
      ),
    );
  }
}

class _InboxCategoryRow extends StatelessWidget {
  const _InboxCategoryRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 72,
        child: Row(
          children: [
            const SizedBox(width: 14),
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.20),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: AppIconSize.lg),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(
                Icons.chevron_right_rounded,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class InboxNotificationsPage extends StatelessWidget {
  const InboxNotificationsPage({
    super.key,
    required this.title,
    required this.initialFilter,
  });

  final String title;
  final String initialFilter;

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          NotificationsSection(
            active: true,
            initialFilter: initialFilter,
            showHeader: false,
          ),
        ],
      ),
    );
  }
}

class UnifiedInboxSection extends StatefulWidget {
  const UnifiedInboxSection({
    super.key,
    this.active = false,
    this.onUnreadChanged,
    this.onOpenMe,
    this.bottomPadding = 0,
  });

  final bool active;
  final ValueChanged<int>? onUnreadChanged;
  final VoidCallback? onOpenMe;
  final double bottomPadding;

  @override
  State<UnifiedInboxSection> createState() => _UnifiedInboxSectionState();
}

class _UnifiedInboxSectionState extends State<UnifiedInboxSection> {
  bool _loading = true;
  bool _refreshing = false;
  bool _biliMutualOnly = true;
  _InboxFilter _filter = _InboxFilter.all;
  String? _error;
  List<Map<String, dynamic>> _biliSessions = [];
  Map<String, dynamic> _biliProfiles = {};
  bool _biliProfilesLoading = false;
  List<Map<String, dynamic>> _douyinConversations = [];
  String _douyinOwnUid = '';
  Map<String, dynamic> _douyinReadState = {};
  int _requestVersion = 0;
  int _lastUnread = -1;

  @override
  void initState() {
    super.initState();
    if (widget.active) _bootstrap();
  }

  @override
  void didUpdateWidget(covariant UnifiedInboxSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _bootstrap();
  }

  Future<void> _bootstrap() async {
    final version = ++_requestVersion;
    if (BilibiliSession.isLoggedIn) {
      final profiles = await DmCache.loadProfiles();
      final cached = await DmCache.loadSessions(mutual: _biliMutualOnly);
      if (!mounted || version != _requestVersion) return;
      if (profiles != null) _biliProfiles = profiles;
      if (cached != null) {
        _rememberBiliProfiles(cached);
        final merged = _applyBiliProfiles(cached);
        setState(() {
          _biliSessions = merged;
          _loading = false;
        });
      }
    }
    if (DouyinSession.isLoggedIn) {
      final readState = await DmCache.loadDouyinReadState();
      if (!mounted || version != _requestVersion) return;
      _douyinReadState = readState;
    }
    if (!mounted || version != _requestVersion) return;
    await _refresh(
      version: version,
      showSpinner: _biliSessions.isEmpty && _douyinConversations.isEmpty,
    );
  }

  Future<void> _refresh({int? version, bool showSpinner = false}) async {
    if (version == null && _refreshing) return;
    final currentVersion = version ?? ++_requestVersion;
    final biliLogged = BilibiliSession.isLoggedIn;
    final douyinLogged = DouyinSession.isLoggedIn;
    final cookie = BilibiliSession.cookie;
    final mutual = _biliMutualOnly;
    if (mounted) {
      setState(() {
        _refreshing = true;
        _error = null;
        if (showSpinner) _loading = true;
      });
    }
    if (!biliLogged && !douyinLogged) {
      if (mounted && currentVersion == _requestVersion) {
        setState(() {
          _loading = false;
          _refreshing = false;
          _biliSessions = [];
          _douyinConversations = [];
          _error = null;
        });
      }
      return;
    }
    final errors = <String>[];
    List<Map<String, dynamic>>? biliList;
    List<Map<String, dynamic>>? douyinList;
    String? newOwnUid;
    if (biliLogged && cookie != null) {
      try {
        final raw = mutual
            ? await bilibiliDmMutualSessionsJson(cookie: cookie)
            : await bilibiliDmSessionsJson(cookie: cookie, sessionType: 4);
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final code = decoded['code'];
        if (code != null && code != 0) {
          throw StateError('code=$code ${decoded['message'] ?? ''}');
        }
        final data =
            (decoded['data'] as Map?)?.cast<String, dynamic>() ?? const {};
        final sessions = (data['session_list'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
        _rememberBiliProfiles(sessions);
        biliList = _applyBiliProfiles(sessions);
      } catch (e) {
        errors.add('B站私信：$e');
      }
    }
    if (douyinLogged) {
      try {
        final raw = await douyinDmConversationsJson();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        douyinList = (decoded['conversations'] as List? ?? const [])
            .whereType<Map>()
            .map((item) => item.cast<String, dynamic>())
            .toList();
        newOwnUid = (decoded['ownUid'] ?? '').toString();
      } catch (e) {
        errors.add('抖音私信：$e');
      }
    }
    if (!mounted || currentVersion != _requestVersion) return;
    setState(() {
      if (biliList != null) _biliSessions = biliList!;
      if (douyinList != null) {
        _applyDouyinReadState(douyinList);
        _douyinConversations = douyinList!;
        if (newOwnUid != null && newOwnUid.isNotEmpty) {
          _douyinOwnUid = newOwnUid;
        }
      }
      _error = errors.isEmpty ? null : errors.join('\n');
      if (errors.isNotEmpty) {
        debugPrint('[inbox] load errors: $errors');
      }
      _loading = false;
      _refreshing = false;
    });
    if (biliList != null) {
      try {
        await DmCache.saveSessions(mutual: mutual, sessions: biliList);
        await DmCache.saveProfiles(profiles: _biliProfiles);
      } catch (_) {}
      unawaited(_refreshBiliProfiles());
    }
  }

  void _setFilter(_InboxFilter filter) {
    if (_filter == filter) return;
    setState(() => _filter = filter);
  }

  void _setBiliMutual(bool mutual) {
    if (_biliMutualOnly == mutual) return;
    setState(() {
      _biliMutualOnly = mutual;
      _biliSessions = [];
      _loading = true;
      _error = null;
    });
    _bootstrap();
  }

  void _onMenu(_InboxMenuAction action) {
    switch (action) {
      case _InboxMenuAction.all:
        _setFilter(_InboxFilter.all);
      case _InboxMenuAction.bilibili:
        _setFilter(_InboxFilter.bilibili);
      case _InboxMenuAction.douyin:
        _setFilter(_InboxFilter.douyin);
      case _InboxMenuAction.biliMutual:
        _setBiliMutual(true);
      case _InboxMenuAction.biliAll:
        _setBiliMutual(false);
    }
  }

  String get _filterLabel {
    switch (_filter) {
      case _InboxFilter.all:
        return '全部';
      case _InboxFilter.bilibili:
        return 'B站';
      case _InboxFilter.douyin:
        return '抖音';
    }
  }

  String _inboxUrl(String raw) {
    if (raw.startsWith('//')) return 'https:$raw';
    if (raw.startsWith('http://')) {
      return raw.replaceFirst('http://', 'https://');
    }
    return raw;
  }

  String _inboxText(Object? value) => (value ?? '').toString();

  void _rememberBiliProfiles(Iterable<Map<String, dynamic>> sessions) {
    for (final session in sessions) {
      final id = _inboxText(session['talker_id']);
      if (id.isEmpty) continue;
      final account =
          (session['account_info'] as Map?)?.cast<String, dynamic>() ??
          const {};
      final name = _inboxText(account['name']).trim();
      if (name.isEmpty) continue;
      final avatar = _inboxUrl(_inboxText(account['pic_url']));
      _biliProfiles[id] = {
        'name': name,
        'avatar': avatar.isEmpty
            ? _inboxText((_biliProfiles[id] as Map?)?['avatar'])
            : avatar,
      };
    }
  }

  List<Map<String, dynamic>> _applyBiliProfiles(
    List<Map<String, dynamic>> sessions,
  ) {
    for (final session in sessions) {
      final id = _inboxText(session['talker_id']);
      final profile = _biliProfiles[id];
      if (id.isEmpty || profile is! Map) continue;
      final existing =
          (session['account_info'] as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      final existingName = _inboxText(existing['name']);
      final existingAvatar = _inboxUrl(_inboxText(existing['pic_url']));
      final cachedName = _inboxText(profile['name']);
      final cachedAvatar = _inboxText(profile['avatar']);
      if (existingName.isEmpty || existingAvatar.isEmpty) {
        session['account_info'] = {
          ...existing,
          if (existingName.isEmpty && cachedName.isNotEmpty) 'name': cachedName,
          if (existingAvatar.isEmpty && cachedAvatar.isNotEmpty)
            'pic_url': cachedAvatar,
        };
      }
    }
    return sessions;
  }

  Map<String, dynamic> _parseBiliProfiles(Object? data) {
    final result = <String, dynamic>{};
    void add(Object? key, Object? value) {
      if (value is! Map) return;
      final map = value.cast<String, dynamic>();
      final mid = _inboxText(map['mid']).isNotEmpty
          ? _inboxText(map['mid'])
          : _inboxText(key);
      final name = _inboxText(map['name']).trim();
      final avatar = _inboxUrl(_inboxText(map['face']));
      if (mid.isEmpty || name.isEmpty) return;
      result[mid] = {'name': name, 'avatar': avatar};
    }

    if (data is List) {
      for (final item in data) {
        add(null, item);
      }
    } else if (data is Map) {
      for (final entry in data.entries) {
        add(entry.key, entry.value);
      }
    }
    return result;
  }

  Future<void> _refreshBiliProfiles() async {
    if (_biliProfilesLoading) return;
    final cookie = BilibiliSession.cookie;
    final uid = BilibiliSession.uid;
    if (cookie == null || cookie.isEmpty) return;
    final ids = _biliSessions
        .map((session) => _inboxText(session['talker_id']))
        .where((id) => id.isNotEmpty)
        .toSet()
        .take(50)
        .toList();
    if (ids.isEmpty) return;
    _biliProfilesLoading = true;
    try {
      final raw = await bilibiliUserCardsJson(
        cookie: cookie,
        uids: ids.join(','),
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final code = decoded['code'];
      if (code != null && code != 0) return;
      final parsed = _parseBiliProfiles(decoded['data']);
      if (parsed.isEmpty || !mounted || BilibiliSession.uid != uid) return;
      setState(() {
        _biliProfiles = {..._biliProfiles, ...parsed};
        _biliSessions = _applyBiliProfiles(_biliSessions);
      });
      await DmCache.saveProfiles(profiles: _biliProfiles);
      await DmCache.saveSessions(
        mutual: _biliMutualOnly,
        sessions: _biliSessions,
      );
    } catch (_) {
      // Keep the local cache when the card batch request fails.
    } finally {
      _biliProfilesLoading = false;
    }
  }

  _UnifiedInboxEntry _biliEntry(Map<String, dynamic> session) {
    final talkerRaw = session['talker_id'];
    final account =
        (session['account_info'] as Map?)?.cast<String, dynamic>() ?? const {};
    final profile = _biliProfiles[_inboxText(talkerRaw)];
    var name = _inboxText(account['name']);
    if (name.isEmpty) name = _inboxText(profile?['name']);
    if (name.isEmpty) name = _inboxText(session['group_name']);
    if (name.isEmpty) name = 'UID ${talkerRaw ?? ''}';
    var avatar = _inboxUrl(
      _inboxText(account['pic_url'] ?? session['group_cover']),
    );
    if (avatar.isEmpty) avatar = _inboxUrl(_inboxText(profile?['avatar']));
    final last = (session['last_msg'] as Map?)?.cast<String, dynamic>();
    final previewRaw = biliDmPreview(last);
    final tsRaw = last?['timestamp'];
    final seconds = tsRaw is num
        ? tsRaw.toInt()
        : int.tryParse(_inboxText(tsRaw)) ?? 0;
    final timestampMs = seconds > 100000000000 ? seconds : seconds * 1000;
    final unread = session['unread_count'];
    return _UnifiedInboxEntry(
      platform: 'bilibili',
      name: name,
      avatar: avatar,
      preview: previewRaw.isEmpty ? '暂无消息' : previewRaw,
      timestampMs: timestampMs,
      unread: unread is int ? unread : int.tryParse('$unread') ?? 0,
      data: session,
    );
  }

  _UnifiedInboxEntry _douyinEntry(Map<String, dynamic> conversation) {
    final remarkName = _inboxText(conversation['remarkName']).trim();
    final nameRaw = _inboxText(conversation['name']).trim();
    final nickname = _inboxText(conversation['nickname']).trim();
    final displayName = remarkName.isNotEmpty
        ? remarkName
        : (nameRaw.isNotEmpty ? nameRaw : nickname);
    final last = (conversation['lastMessage'] as Map?)?.cast<String, dynamic>();
    final lastText = _inboxText(last?['displayText']);
    final sender = _inboxText(last?['senderUid']);
    final mine = _douyinOwnUid.isNotEmpty && sender == _douyinOwnUid;
    final preview = lastText.isEmpty ? '暂无消息' : '${mine ? '我: ' : ''}$lastText';
    final tsRaw = conversation['lastMessageTimestamp'] ?? last?['timestampMs'];
    final timestampMs = tsRaw is num ? tsRaw.toInt() : 0;
    final sparkDays = int.tryParse(_inboxText(conversation['sparkDays'])) ?? 0;
    final unreadRaw =
        conversation['unreadCount'] ?? conversation['unread_count'];
    final unread = unreadRaw is num
        ? unreadRaw.toInt()
        : int.tryParse('${unreadRaw ?? ''}') ?? 0;
    return _UnifiedInboxEntry(
      platform: 'douyin',
      name: displayName.isEmpty ? '抖音用户' : displayName,
      avatar: _inboxText(conversation['avatar']),
      preview: preview,
      timestampMs: timestampMs,
      unread: unread,
      data: conversation,
      ownerUid: _douyinOwnUid,
      sparkDays: sparkDays,
      sparkState: _inboxText(conversation['sparkState']),
    );
  }

  String _douyinConversationKey(Map<String, dynamic> conversation) {
    final last = (conversation['lastMessage'] as Map?)?.cast<String, dynamic>();
    return [
      _inboxText(last?['id']),
      _inboxText(last?['timestampMs']),
      _inboxText(last?['displayText']),
    ].join('|');
  }

  int _unreadValue(Map<String, dynamic> conversation) {
    final raw = conversation['unreadCount'] ?? conversation['unread_count'];
    if (raw is num) return raw.toInt();
    return int.tryParse('${raw ?? ''}') ?? 0;
  }

  void _applyDouyinReadState(List<Map<String, dynamic>> conversations) {
    if (_douyinReadState.isEmpty) return;
    for (final conversation in conversations) {
      final id = _inboxText(conversation['conversationId']);
      final state = _douyinReadState[id];
      if (id.isEmpty || state is! Map) continue;
      final baseline = int.tryParse('${state['baseline'] ?? ''}') ?? 0;
      final lastKey = _inboxText(state['lastMessageKey']);
      final serverUnread = _unreadValue(conversation);
      int unread;
      if (lastKey.isNotEmpty &&
          lastKey == _douyinConversationKey(conversation)) {
        unread = 0;
      } else if (baseline > 0) {
        unread = serverUnread - baseline;
        if (unread < 1) unread = 1;
      } else {
        continue;
      }
      conversation['unreadCount'] = unread;
      conversation['unread_count'] = unread;
    }
  }

  void _markEntryRead(_UnifiedInboxEntry entry) {
    if (entry.platform == 'bilibili') {
      entry.data['unread_count'] = 0;
    } else {
      final before = _unreadValue(entry.data);
      entry.data['unreadCount'] = 0;
      entry.data['unread_count'] = 0;
      final id = _inboxText(entry.data['conversationId']);
      if (before > 0 && id.isNotEmpty) {
        _douyinReadState[id] = {
          'baseline': before,
          'lastMessageKey': _douyinConversationKey(entry.data),
        };
        unawaited(DmCache.saveDouyinReadState(_douyinReadState));
      }
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final biliLogged = BilibiliSession.isLoggedIn;
    final douyinLogged = DouyinSession.isLoggedIn;
    final entries = <_UnifiedInboxEntry>[];
    if (biliLogged &&
        (_filter == _InboxFilter.all || _filter == _InboxFilter.bilibili)) {
      entries.addAll(_biliSessions.map(_biliEntry));
    }
    if (douyinLogged &&
        (_filter == _InboxFilter.all || _filter == _InboxFilter.douyin)) {
      entries.addAll(_douyinConversations.map(_douyinEntry));
    }
    entries.sort((a, b) {
      final byTime = b.timestampMs.compareTo(a.timestampMs);
      if (byTime != 0) return byTime;
      return a.name.compareTo(b.name);
    });
    final totalUnread = entries.fold<int>(
      0,
      (sum, entry) => sum + entry.unread,
    );
    if (totalUnread != _lastUnread) {
      _lastUnread = totalUnread;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onUnreadChanged?.call(totalUnread);
      });
    }
    final noLogin = !biliLogged && !douyinLogged;
    final inboxError = _error;
    final canOpenMe =
        inboxError != null &&
        _isAccountError(inboxError) &&
        widget.onOpenMe != null;
    final mutualEmptyText =
        _biliMutualOnly && biliLogged && _filter != _InboxFilter.douyin;
    final emptyText = noLogin
        ? '请先到「我的」登录 B站或抖音'
        : (mutualEmptyText ? '暂无互关私信' : '暂无私信会话');
    return Column(
      children: [
        _buildInboxHeader(context),
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(bottom: widget.bottomPadding),
            children: [
              if (entries.isNotEmpty)
                _InboxContactRail(
                  entries: entries.take(8).toList(growable: false),
                  onOpen: (entry) => _openInboxEntry(
                    context,
                    entry,
                    () => _markEntryRead(entry),
                  ),
                ),
              _InboxCategoryPanel(
                onOpenFollowers: () => _openInboxNotifications(
                  context,
                  title: '新关注我的',
                  initialFilter: 'follow',
                ),
                onOpenInteractions: () => _openInboxNotifications(
                  context,
                  title: '互动消息',
                  initialFilter: 'interaction',
                ),
              ),
              GlassPanel(
                margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_loading) const LinearProgressIndicator(minHeight: 2),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.sm),
                        child: AppInlineNotice(
                          message: _friendlyAccountError(_error!),
                          compact: true,
                          actionLabel: canOpenMe ? '去我的' : '重试',
                          onAction: canOpenMe ? widget.onOpenMe : _refresh,
                        ),
                      ),
                    if (!_loading && _error == null && entries.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                        child: Text(
                          emptyText,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    if (!_loading && (biliLogged || douyinLogged))
                      for (final entry in entries)
                        _UnifiedInboxTile(
                          entry: entry,
                          onRead: () => _markEntryRead(entry),
                        ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildInboxHeader(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: SizedBox(
        height: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: PopupMenuButton<_InboxMenuAction>(
                tooltip: '筛选私信',
                onSelected: _onMenu,
                itemBuilder: (context) => [
                  _menuItem(
                    _InboxMenuAction.all,
                    '全部来源',
                    _filter == _InboxFilter.all,
                  ),
                  _menuItem(
                    _InboxMenuAction.bilibili,
                    '只看 B站',
                    _filter == _InboxFilter.bilibili,
                  ),
                  _menuItem(
                    _InboxMenuAction.douyin,
                    '只看抖音',
                    _filter == _InboxFilter.douyin,
                  ),
                  const PopupMenuDivider(),
                  _menuItem(
                    _InboxMenuAction.biliMutual,
                    'B站会话：只看互关',
                    _biliMutualOnly,
                  ),
                  _menuItem(
                    _InboxMenuAction.biliAll,
                    'B站会话：全部',
                    !_biliMutualOnly,
                  ),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.tune_rounded, size: AppIconSize.label),
                      const SizedBox(width: 4),
                      Text(
                        _filterLabel,
                        style: const TextStyle(fontSize: AppTextSize.label),
                      ),
                      const Icon(Icons.arrow_drop_down, size: AppIconSize.xs),
                    ],
                  ),
                ),
              ),
            ),
            Text(
              '消息',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                tooltip: '刷新',
                onPressed: _refreshing ? null : () => _refresh(),
                icon: _refreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openInboxNotifications(
    BuildContext context, {
    required String title,
    required String initialFilter,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            InboxNotificationsPage(title: title, initialFilter: initialFilter),
      ),
    );
  }

  PopupMenuItem<_InboxMenuAction> _menuItem(
    _InboxMenuAction value,
    String label,
    bool selected,
  ) {
    return PopupMenuItem<_InboxMenuAction>(
      value: value,
      child: Row(
        children: [
          SizedBox(
            width: 20,
            child: selected
                ? const Icon(Icons.check, size: AppIconSize.xs)
                : null,
          ),
          Text(label),
        ],
      ),
    );
  }
}

class _UnifiedInboxTile extends StatelessWidget {
  const _UnifiedInboxTile({required this.entry, this.onRead});

  final _UnifiedInboxEntry entry;
  final VoidCallback? onRead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final time = _formatDmTime(entry.timestampMs);
    final unread = entry.unread > 0
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: theme.colorScheme.error,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              '${entry.unread}',
              style: const TextStyle(
                color: AppColors.white,
                fontSize: AppTextSize.label,
              ),
            ),
          )
        : null;
    final trailing = (time.isNotEmpty || unread != null)
        ? Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (time.isNotEmpty)
                Text(
                  time,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (time.isNotEmpty && unread != null) const SizedBox(height: 6),
              if (unread != null) unread,
            ],
          )
        : null;
    return ListTile(
      contentPadding: const EdgeInsets.only(right: 10),
      leading: CircleAvatar(
        radius: 24,
        backgroundImage: entry.avatar.isEmpty
            ? null
            : NetworkImage(entry.avatar),
        child: entry.avatar.isEmpty ? const Icon(Icons.person) : null,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 6),
          PlatformBadge(platform: entry.platform, compact: true),
        ],
      ),
      subtitle: Row(
        children: [
          if (entry.sparkDays > 0)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _SparkBadge(
                days: entry.sparkDays,
                state: entry.sparkState,
              ),
            ),
          Expanded(
            child: Text(
              entry.preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      trailing: trailing,
      onTap: () => _openInboxEntry(context, entry, onRead),
    );
  }
}

class BilibiliInboxSection extends StatefulWidget {
  const BilibiliInboxSection({super.key});

  @override
  State<BilibiliInboxSection> createState() => _BilibiliInboxSectionState();
}

class _BilibiliInboxSectionState extends State<BilibiliInboxSection> {
  bool _loading = true;
  bool _refreshing = false;
  bool _mutualOnly = true;
  String? _error;
  List<Map<String, dynamic>> _sessions = [];
  int _requestVersion = 0;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final version = ++_requestVersion;
    final mutual = _mutualOnly;
    final cached = await DmCache.loadSessions(mutual: mutual);
    if (!mounted || version != _requestVersion) return;
    if (cached != null) {
      setState(() {
        _sessions = cached;
        _loading = false;
      });
    }
    await _refresh(version: version, showSpinner: cached == null);
  }

  Future<void> _refresh({int? version, bool showSpinner = false}) async {
    final cookie = BilibiliSession.cookie;
    if (cookie == null) return;
    if (version == null && _refreshing) return;
    final mutual = _mutualOnly;
    final currentVersion = version ?? ++_requestVersion;
    if (mounted) {
      setState(() {
        _refreshing = true;
        _error = null;
        if (showSpinner) _loading = true;
      });
    }
    try {
      final raw = mutual
          ? await bilibiliDmMutualSessionsJson(cookie: cookie)
          : await bilibiliDmSessionsJson(cookie: cookie, sessionType: 4);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final code = decoded['code'];
      if (code != null && code != 0) {
        throw StateError('code=$code ${decoded['message'] ?? ''}');
      }
      final data =
          (decoded['data'] as Map?)?.cast<String, dynamic>() ?? const {};
      final list = (data['session_list'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (!mounted || currentVersion != _requestVersion) return;
      setState(() {
        _sessions = list;
        _loading = false;
        _refreshing = false;
      });
      await DmCache.saveSessions(mutual: mutual, sessions: list);
    } catch (e) {
      if (!mounted || currentVersion != _requestVersion) return;
      setState(() {
        _error = '$e';
        _loading = false;
        _refreshing = false;
      });
    }
  }

  void _setFilter(bool mutual) {
    if (_mutualOnly == mutual) return;
    setState(() {
      _mutualOnly = mutual;
      _sessions = [];
      _error = null;
      _loading = true;
      _refreshing = false;
    });
    _bootstrap();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'B站私信',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: AppTextSize.titleSmall,
                  ),
                ),
              ),
              IconButton(
                tooltip: '刷新',
                onPressed: _refreshing ? null : () => _refresh(),
                icon: _refreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
          Row(
            children: [
              ChoiceChip(
                label: const Text('互关'),
                selected: _mutualOnly,
                onSelected: (selected) {
                  if (selected) _setFilter(true);
                },
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('全部'),
                selected: !_mutualOnly,
                onSelected: (selected) {
                  if (selected) _setFilter(false);
                },
              ),
            ],
          ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: AppInlineNotice(message: '加载失败：$_error'),
            ),
          if (!_loading && _error == null && _sessions.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_mutualOnly ? '暂无互关私信' : '暂无私信会话'),
            ),
          for (final session in _sessions)
            _BilibiliSessionTile(session: session),
        ],
      ),
    );
  }
}

class _BilibiliSessionTile extends StatelessWidget {
  const _BilibiliSessionTile({required this.session});

  final Map<String, dynamic> session;

  @override
  Widget build(BuildContext context) {
    final talkerIdRaw = session['talker_id'];
    final talkerId = talkerIdRaw is int
        ? BigInt.from(talkerIdRaw)
        : BigInt.tryParse('$talkerIdRaw');
    final sessionType = session['session_type'] ?? 1;
    final account =
        (session['account_info'] as Map?)?.cast<String, dynamic>() ?? const {};
    var name = (account['name'] ?? '').toString();
    if (name.isEmpty) name = (session['group_name'] ?? '').toString();
    if (name.isEmpty) name = 'UID ${talkerIdRaw ?? ''}';
    var avatar = (account['pic_url'] ?? session['group_cover'] ?? '')
        .toString();
    if (avatar.startsWith('//')) avatar = 'https:$avatar';
    if (avatar.startsWith('http://'))
      avatar = avatar.replaceFirst('http://', 'https://');
    final unread = session['unread_count'] ?? 0;
    final lastMsg = (session['last_msg'] as Map?)?.cast<String, dynamic>();
    final lastText = _preview(lastMsg);

    return ListTile(
      contentPadding: const EdgeInsets.only(right: 8),
      leading: CircleAvatar(
        backgroundImage: avatar.isEmpty ? null : NetworkImage(avatar),
        child: avatar.isEmpty ? const Icon(Icons.person) : null,
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (unread is int && unread > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.error,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Text(
                '$unread',
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: AppTextSize.label,
                ),
              ),
            ),
        ],
      ),
      subtitle: Text(lastText, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: talkerId == null
          ? null
          : () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => BilibiliChatPage(
                    talkerId: talkerId,
                    sessionType: sessionType is int
                        ? sessionType
                        : int.parse('$sessionType'),
                    title: name,
                  ),
                ),
              );
            },
    );
  }

  static String _preview(Map<String, dynamic>? msg) {
    return biliDmPreview(msg);
  }
}

class BilibiliChatPage extends StatefulWidget {
  const BilibiliChatPage({
    super.key,
    required this.talkerId,
    required this.sessionType,
    required this.title,
    this.onRead,
  });

  final BigInt talkerId;
  final int sessionType;
  final String title;
  final VoidCallback? onRead;

  @override
  State<BilibiliChatPage> createState() => _BilibiliChatPageState();
}

class _BilibiliChatPageState extends State<BilibiliChatPage> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  bool _loading = true;
  bool _refreshing = false;
  bool _sending = false;
  bool _loadingOlder = false;
  bool _hasMoreOlder = false;
  String? _error;
  List<Map<String, dynamic>> _messages = [];
  Map<String, String> _emojis = {};
  int _requestVersion = 0;

  int get _myUid =>
      int.tryParse(
        cookieField(BilibiliSession.cookie ?? '', 'DedeUserID') ?? '',
      ) ??
      0;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  Future<void> _bootstrap() async {
    final version = ++_requestVersion;
    final cached = await DmCache.loadMessages(
      talkerId: widget.talkerId,
      sessionType: widget.sessionType,
    );
    if (!mounted || version != _requestVersion) return;
    if (cached != null) {
      setState(() {
        _messages = cached;
        _loading = false;
        _hasMoreOlder = cached.isNotEmpty;
      });
      _jumpToBottom();
    }
    await _refresh(version: version, showSpinner: cached == null);
  }

  Future<void> _refresh({
    int? version,
    bool showSpinner = false,
    bool force = false,
  }) async {
    final cookie = BilibiliSession.cookie;
    if (cookie == null) return;
    if (version == null && _refreshing && !force) return;
    final currentVersion = version ?? ++_requestVersion;
    if (mounted) {
      setState(() {
        _refreshing = true;
        _error = null;
        if (showSpinner) _loading = true;
      });
    }
    try {
      final raw = await bilibiliDmMessagesJson(
        cookie: cookie,
        talkerId: widget.talkerId,
        sessionType: widget.sessionType,
        size: 50,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final code = decoded['code'];
      if (code != null && code != 0) {
        throw StateError('code=$code ${decoded['message'] ?? ''}');
      }
      final data =
          (decoded['data'] as Map?)?.cast<String, dynamic>() ?? const {};
      final incoming = (data['messages'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList()
          .reversed
          .toList();
      final rawEmojis = decoded['emojis'];
      final incomingEmojis = rawEmojis is Map
          ? rawEmojis.map((key, value) => MapEntry('$key', '$value'))
          : null;
      final merged = _mergeMessages(_messages, incoming);
      if (!mounted || currentVersion != _requestVersion) return;
      setState(() {
        _messages = merged;
        if (incomingEmojis != null) _emojis = incomingEmojis;
        _loading = false;
        _refreshing = false;
        _hasMoreOlder = merged.isNotEmpty;
      });
      _jumpToBottom();
      await DmCache.saveMessages(
        talkerId: widget.talkerId,
        sessionType: widget.sessionType,
        messages: merged,
      );
      unawaited(_ackRead(merged));
    } catch (e) {
      if (!mounted || currentVersion != _requestVersion) return;
      setState(() {
        _error = '$e';
        _loading = false;
        _refreshing = false;
      });
    }
  }

  Future<void> _ackRead(List<Map<String, dynamic>> messages) async {
    final cookie = BilibiliSession.cookie;
    final csrf = BilibiliSession.csrf;
    if (cookie == null || csrf == null) return;
    var newest = 0;
    for (final message in messages) {
      final seqno = _intValue(message['msg_seqno']);
      if (seqno > newest) newest = seqno;
    }
    if (newest <= 0) return;
    try {
      await bilibiliDmAckJson(
        cookie: cookie,
        talkerId: widget.talkerId,
        sessionType: widget.sessionType,
        ackSeqno: BigInt.from(newest),
        csrf: csrf,
      );
      widget.onRead?.call();
      debugPrint('[bili-ack] ok talker=${widget.talkerId} seq=$newest');
    } catch (e) {
      debugPrint('[bili-ack] failed: $e');
      // Read receipts are best-effort; the message list stays usable.
    }
  }

  Future<void> _loadOlder() async {
    if (_loadingOlder || !_hasMoreOlder) return;
    final cookie = BilibiliSession.cookie;
    if (cookie == null) return;
    var oldest = 0;
    for (final message in _messages) {
      final seqno = _intValue(message['msg_seqno']);
      if (seqno > 0 && (oldest == 0 || seqno < oldest)) oldest = seqno;
    }
    if (oldest <= 0) {
      setState(() => _hasMoreOlder = false);
      return;
    }
    final oldMax = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : 0.0;
    setState(() => _loadingOlder = true);
    try {
      final raw = await bilibiliDmMessagesPageJson(
        cookie: cookie,
        talkerId: widget.talkerId,
        sessionType: widget.sessionType,
        size: 50,
        endSeqno: BigInt.from(oldest),
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final code = decoded['code'];
      if (code != null && code != 0) {
        throw StateError('code=$code ${decoded['message'] ?? ''}');
      }
      final data =
          (decoded['data'] as Map?)?.cast<String, dynamic>() ?? const {};
      final incoming = (data['messages'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList()
          .reversed
          .toList();
      final merged = _mergeMessages(_messages, incoming);
      if (!mounted) return;
      setState(() {
        _messages = merged;
        _hasMoreOlder = incoming.isNotEmpty;
        _loadingOlder = false;
      });
      await DmCache.saveMessages(
        talkerId: widget.talkerId,
        sessionType: widget.sessionType,
        messages: merged,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        final added = _scrollController.position.maxScrollExtent - oldMax;
        if (added > 0) _scrollController.jumpTo(added);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingOlder = false;
        _hasMoreOlder = false;
        _error = '$e';
      });
    }
  }

  String _chatDayLabel(int timestampMs) {
    final date = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    if (day == today) return '今天';
    if (day == today.subtract(const Duration(days: 1))) return '昨天';
    if (date.year == now.year) return '${date.month}月${date.day}日';
    return '${date.year}年${date.month}月${date.day}日';
  }

  int _messageTimeMs(Map<String, dynamic> message) {
    final raw = _intValue(message['timestamp']);
    return raw > 0 && raw < 100000000000 ? raw * 1000 : raw;
  }

  Widget _dateDivider(String label) {
    final style = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Divider(color: AppColors.white.withValues(alpha: 0.12)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(label, style: style),
          ),
          Expanded(
            child: Divider(color: AppColors.white.withValues(alpha: 0.12)),
          ),
        ],
      ),
    );
  }

  int _intValue(Object? value) {
    return value is int ? value : int.tryParse('$value') ?? 0;
  }

  String _messageKey(Map<String, dynamic> message) {
    final key = message['msg_key'];
    if (key != null) return '$key';
    return '${message['sender_uid']}:${message['timestamp']}:${message['msg_seqno']}';
  }

  List<Map<String, dynamic>> _mergeMessages(
    List<Map<String, dynamic>> current,
    List<Map<String, dynamic>> incoming,
  ) {
    final byKey = <String, Map<String, dynamic>>{};
    for (final message in current) {
      byKey[_messageKey(message)] = message;
    }
    for (final message in incoming) {
      byKey[_messageKey(message)] = message;
    }
    final merged = byKey.values.toList();
    merged.sort((a, b) {
      final byTime = _intValue(a['timestamp'])
          .compareTo(_intValue(b['timestamp']));
      if (byTime != 0) return byTime;
      return _intValue(a['msg_seqno']).compareTo(_intValue(b['msg_seqno']));
    });
    return merged;
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    final cookie = BilibiliSession.cookie;
    if (text.isEmpty || cookie == null || _sending) return;
    setState(() => _sending = true);
    try {
      final raw = await bilibiliDmSendJson(
        cookie: cookie,
        receiverId: widget.talkerId,
        text: text,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final code = decoded['code'];
      if (code != 0) {
        throw StateError('send failed: $raw');
      }
      if (!mounted) return;
      _controller.clear();
      await _refresh(force: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassScaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Flexible(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            const PlatformBadge(platform: 'bilibili', compact: true),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '刷新消息',
            onPressed: _refreshing ? null : () => _refresh(),
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: AppInlineNotice(message: '加载失败：$_error'),
            ),
          Expanded(
            child: _messages.isEmpty
                ? Center(
                    child: Text(
                      _loading ? '' : '暂无私信内容',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(12),
                    itemCount: _messages.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        if (!_hasMoreOlder) return const SizedBox.shrink();
                        return Center(
                          child: _loadingOlder
                              ? const Padding(
                                  padding: EdgeInsets.all(8),
                                  child: SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                )
                              : TextButton(
                                  onPressed: _loadOlder,
                                  child: const Text('加载更早的消息'),
                                ),
                        );
                      }
                      final messageIndex = index - 1;
                      final msg = _messages[messageIndex];
                      final sender = msg['sender_uid'];
                      final mine = sender is int
                          ? sender == _myUid
                          : '$sender' == '$_myUid';
                      final isGroup = widget.sessionType != 1;
                      final showSender =
                          !mine && (isGroup || biliDmMessageIsShare(msg));
                      final rawName = (msg['sender_name'] ?? '').toString();
                      final senderName = rawName.isNotEmpty
                          ? rawName
                          : (isGroup ? '群成员' : widget.title);
                      final senderAvatar = (msg['sender_avatar'] ?? '')
                          .toString();
                      final content = buildBiliDmMessage(
                        context: context,
                        message: msg,
                        mine: mine,
                        emojis: _emojis,
                        onOpenVideo: (bvid, title) {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  VideoPlayerPage(bvid: bvid, title: title),
                            ),
                          );
                        },
                      );
                      final previous = messageIndex > 0
                          ? _messages[messageIndex - 1]
                          : null;
                      final showDate =
                          previous == null ||
                          _chatDayLabel(_messageTimeMs(msg)) !=
                              _chatDayLabel(_messageTimeMs(previous));
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (showDate)
                            _dateDivider(_chatDayLabel(_messageTimeMs(msg))),
                          wrapDmSender(
                            child: content,
                            show: showSender,
                            name: senderName,
                            avatarUrl: senderAvatar,
                          ),
                        ],
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: GlassPanel(
              margin: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              padding: const EdgeInsets.fromLTRB(14, 2, 6, 2),
              borderRadius: BorderRadius.circular(AppRadius.sheet),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      style: const TextStyle(color: AppColors.white),
                      decoration: const InputDecoration(
                        hintText: '发送私信',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: '发送',
                    onPressed: _sending ? null : _send,
                    style: IconButton.styleFrom(
                      backgroundColor: theme.colorScheme.primary,
                      foregroundColor: theme.colorScheme.onPrimary,
                      disabledBackgroundColor: AppColors.white12,
                      shape: const CircleBorder(),
                    ),
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DouyinInboxSection extends StatefulWidget {
  const DouyinInboxSection({super.key});

  @override
  State<DouyinInboxSection> createState() => _DouyinInboxSectionState();
}

class _DouyinInboxSectionState extends State<DouyinInboxSection> {
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  String _ownUid = '';
  List<Map<String, dynamic>> _conversations = [];
  int _requestVersion = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh({bool initial = false}) async {
    if (!initial && _refreshing) return;
    final version = ++_requestVersion;
    if (mounted) {
      setState(() {
        _refreshing = true;
        _error = null;
        if (initial) _loading = true;
      });
    }
    try {
      final raw = await douyinDmConversationsJson();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final list = (decoded['conversations'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => item.cast<String, dynamic>())
          .toList();
      if (!mounted || version != _requestVersion) return;
      setState(() {
        _ownUid = (decoded['ownUid'] ?? '').toString();
        _conversations = list;
        _loading = false;
        _refreshing = false;
      });
    } catch (e) {
      if (!mounted || version != _requestVersion) return;
      setState(() {
        _error = '$e';
        _loading = false;
        _refreshing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '抖音私信',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: AppTextSize.titleSmall,
                  ),
                ),
              ),
              IconButton(
                tooltip: '刷新',
                onPressed: _refreshing ? null : () => _refresh(),
                icon: _refreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: AppInlineNotice(
                message: '加载失败：$_error\n若提示登录态异常，请到“我的”点抖音“重新登录”',
              ),
            ),
          if (!_loading && _error == null && _conversations.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('暂无私信会话'),
            ),
          for (final conversation in _conversations)
            _DouyinConversationTile(
              conversation: conversation,
              ownUid: _ownUid,
            ),
        ],
      ),
    );
  }
}

class _DouyinConversationTile extends StatelessWidget {
  const _DouyinConversationTile({
    required this.conversation,
    required this.ownUid,
  });

  final Map<String, dynamic> conversation;
  final String ownUid;

  String _text(Object? value) => (value ?? '').toString();

  @override
  Widget build(BuildContext context) {
    final name = _text(conversation['name']);
    final avatar = _text(conversation['avatar']);
    final last = (conversation['lastMessage'] as Map?)?.cast<String, dynamic>();
    final lastText = _text(last?['displayText']);
    final sender = _text(last?['senderUid']);
    final mine = ownUid.isNotEmpty && sender == ownUid;
    final preview = lastText.isEmpty ? '暂无消息' : '${mine ? '我: ' : ''}$lastText';
    final timestamp = last?['timestampMs'];
    final time = timestamp is num ? _formatDmTime(timestamp.toInt()) : '';
    final id = _text(conversation['conversationId']);
    final shortId = _text(conversation['conversationShortId']);
    final type = conversation['conversationType'];
    final conversationType = type is int ? type : int.tryParse('$type') ?? 1;

    return ListTile(
      contentPadding: const EdgeInsets.only(right: 8),
      leading: CircleAvatar(
        backgroundImage: avatar.isEmpty ? null : NetworkImage(avatar),
        child: avatar.isEmpty ? const Icon(Icons.person) : null,
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              name.isEmpty ? '抖音用户' : name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (time.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(time, style: Theme.of(context).textTheme.labelSmall),
            ),
        ],
      ),
      subtitle: Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: id.isEmpty
          ? null
          : () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DouyinChatPage(
                    conversationId: id,
                    conversationShortId: shortId,
                    conversationType: conversationType,
                    title: name.isEmpty ? '抖音私信' : name,
                    ticket: _text(conversation['ticket']),
                    ownUid: ownUid,
                    sparkDays:
                        int.tryParse(_text(conversation['sparkDays'])) ?? 0,
                    sparkState: _text(conversation['sparkState']),
                    unreadCount:
                        int.tryParse(_text(conversation['unreadCount'])) ?? 0,
                  ),
                ),
              );
            },
    );
  }
}

class _SparkBadge extends StatelessWidget {
  const _SparkBadge({required this.days, required this.state});

  final int days;
  final String state;

  @override
  Widget build(BuildContext context) {
    final color = state == 'to_recover'
        ? AppColors.white38
        : state == 'gray'
        ? AppColors.white60
        : AppColors.warningOrange;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.local_fire_department_rounded,
            size: AppIconSize.tiny,
            color: color,
          ),
          const SizedBox(width: 2),
          Text(
            '$days天',
            style: TextStyle(
              color: color,
              fontSize: AppTextSize.label,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

String _formatDmTime(int milliseconds) {
  if (milliseconds <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final now = DateTime.now();
  final two = (int value) => value.toString().padLeft(2, '0');
  final clock = '${two(date.hour)}:${two(date.minute)}';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(date.year, date.month, date.day);
  final dayDiff = today.difference(day).inDays;
  if (dayDiff == 0) {
    final diff = now.difference(date);
    if (diff.inSeconds < 60) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    return clock;
  }
  if (dayDiff == 1) return '昨天 $clock';
  if (date.year == now.year) return '${date.month}-${date.day}';
  return '${date.year}-${date.month}-${date.day}';
}

class DouyinChatPage extends StatefulWidget {
  const DouyinChatPage({
    super.key,
    required this.conversationId,
    required this.conversationShortId,
    required this.conversationType,
    required this.title,
    required this.ticket,
    this.ownUid = '',
    this.sparkDays = 0,
    this.sparkState = '',
    this.unreadCount = 0,
    this.onRead,
  });

  final String conversationId;
  final String conversationShortId;
  final int conversationType;
  final String title;
  final String ticket;
  final String ownUid;
  final int sparkDays;
  final String sparkState;
  final int unreadCount;
  final VoidCallback? onRead;

  @override
  State<DouyinChatPage> createState() => _DouyinChatPageState();
}

class _DouyinChatPageState extends State<DouyinChatPage> {
  final _scrollController = ScrollController();
  final _controller = TextEditingController();
  final _inputFocus = FocusNode();
  bool _loading = true;
  bool _sending = false;
  String? _sendError;
  bool _refreshing = false;
  bool _didInitialScroll = false;
  bool _userScrolled = false;
  String? _error;
  String _ownUid = '';
  String _nextCursor = '0';
  List<Map<String, dynamic>> _messages = [];
  int _requestVersion = 0;
  int _lastMarkedMessageId = 0;

  @override
  void initState() {
    super.initState();
    _ownUid = widget.ownUid;
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final cached = await DmCache.loadDouyinMessages(
      ownerUid: _ownUid,
      conversationId: widget.conversationId,
      conversationType: widget.conversationType,
    );
    if (!mounted) return;
    if (cached != null) {
      setState(() {
        _messages = cached;
        _loading = false;
        _didInitialScroll = true;
      });
      _jumpToBottom();
    }
    await _refresh(initial: cached == null);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _controller.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool initial = false}) async {
    if (!initial && _refreshing) return;
    final version = ++_requestVersion;
    if (mounted) {
      setState(() {
        _refreshing = true;
        _error = null;
        if (initial) _loading = true;
      });
    }
    try {
      final raw = await douyinDmMessagesJson(
        conversationId: widget.conversationId,
        conversationShortId: widget.conversationShortId,
        conversationType: widget.conversationType,
        cursor: '0',
        count: 50,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final incoming = (decoded['messages'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => item.cast<String, dynamic>())
          .toList();
      final ownUid = (decoded['ownUid'] ?? _ownUid).toString();
      if (!mounted || version != _requestVersion) return;
      setState(() {
        _ownUid = ownUid;
        _nextCursor = (decoded['nextCursor'] ?? '0').toString();
        final withoutMatchedLocal = _messages.where((local) {
          if (local['local'] != true) return true;
          final localText = (local['displayText'] ?? '').toString();
          final localTime = (local['timestampMs'] as num?)?.toInt() ?? 0;
          final matched = incoming.any((server) {
            final type = (server['type'] as num?)?.toInt() ?? 0;
            final text = (server['displayText'] ?? '').toString();
            final sender = (server['senderUid'] ?? '').toString();
            final time = (server['timestampMs'] as num?)?.toInt() ?? 0;
            return type == 7 &&
                sender == ownUid &&
                text == localText &&
                (time - localTime).abs() < 120000;
          });
          return !matched;
        }).toList();
        _messages = _mergeMessages(withoutMatchedLocal, incoming);
        _loading = false;
        _refreshing = false;
      });
      await DmCache.saveDouyinMessages(
        ownerUid: _ownUid,
        conversationId: widget.conversationId,
        conversationType: widget.conversationType,
        messages: _messages,
      );
      unawaited(_markRead(_messages));
      if (!_didInitialScroll) {
        _didInitialScroll = true;
        _jumpToBottom();
        for (final delay in const [650, 1400]) {
          Future<void>.delayed(Duration(milliseconds: delay), () {
            if (!mounted || _userScrolled) return;
            _jumpToBottom();
          });
        }
      }
    } catch (e) {
      if (!mounted || version != _requestVersion) return;
      setState(() {
        _error = '$e';
        _loading = false;
        _refreshing = false;
      });
    }
  }

  Future<void> _markRead(List<Map<String, dynamic>> messages) async {
    if (!DouyinSession.isLoggedIn) return;
    Map<String, dynamic>? latest;
    for (final message in messages) {
      if (message['local'] == true) continue;
      final id = int.tryParse('${message['id'] ?? ''}') ?? 0;
      if (id <= 0) continue;
      final sender = '${message['senderUid'] ?? ''}';
      if (_ownUid.isNotEmpty && sender == _ownUid) continue;
      latest = message;
    }
    if (latest == null) return;
    final serverId = int.tryParse('${latest['id'] ?? ''}') ?? 0;
    final readIndex = (latest['index'] as num?)?.toInt() ?? 0;
    final readIndexV2 =
        int.tryParse('${latest['indexV2'] ?? latest['index'] ?? '0'}') ?? 0;
    final shortId = widget.conversationShortId.trim();
    if (serverId <= 0 || shortId.isEmpty) return;
    if (serverId == _lastMarkedMessageId) return;
    try {
      await douyinDmMarkReadJson(
        conversationId: widget.conversationId,
        conversationShortId: shortId,
        conversationType: widget.conversationType,
        readIndex: BigInt.from(readIndex),
        readIndexV2: BigInt.from(readIndexV2),
        serverMessageId: BigInt.from(serverId),
        ticket: widget.ticket,
        readBadgeCount: widget.unreadCount > 0 ? widget.unreadCount : 1,
      );
      _lastMarkedMessageId = serverId;
      widget.onRead?.call();
      debugPrint(
        '[douyin-read] ok conv=${widget.conversationId} id=$serverId index=$readIndex indexV2=$readIndexV2 badge=${widget.unreadCount}',
      );
    } catch (e) {
      debugPrint('[douyin-read] failed: $e');
      // Read receipts are best-effort; keep the local conversation usable.
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    if (!DouyinSession.isLoggedIn) {
      setState(() => _sendError = '请先在「我的」登录抖音');
      return;
    }
    if (!DouyinSession.hasTicketGuard) {
      setState(() => _sendError = DouyinSession.ticketGuardMissingMessage);
      return;
    }
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      final raw = await douyinDmSendTextJson(
        conversationId: widget.conversationId,
        conversationShortId: widget.conversationShortId,
        conversationType: widget.conversationType,
        ticket: widget.ticket,
        text: text,
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final ownUid = (decoded['ownUid'] ?? _ownUid).toString();
      final local = <String, dynamic>{
        'id': 'local-$now',
        'index': 0,
        'type': 7,
        'senderUid': ownUid,
        'timestampMs': now,
        'content': {'text': text},
        'contentRaw': jsonEncode({'text': text}),
        'displayText': text,
        'local': true,
      };
      _controller.clear();
      FocusScope.of(context).unfocus();
      setState(() {
        _ownUid = ownUid;
        _messages.add(local);
      });
      unawaited(
        DmCache.saveDouyinMessages(
          ownerUid: _ownUid,
          conversationId: widget.conversationId,
          conversationType: widget.conversationType,
          messages: _messages,
        ),
      );
      _jumpToBottom();
      Future<void>.delayed(const Duration(milliseconds: 900), () {
        if (mounted) _refresh();
      });
    } catch (e) {
      if (mounted) {
        setState(() => _sendError = '发送失败：$e');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  String _key(Map<String, dynamic> message) {
    final id = (message['id'] ?? '').toString();
    final index = (message['index'] ?? '').toString();
    if (id.isNotEmpty && id != '0') return id;
    return '${message['timestampMs']}:$index';
  }

  List<Map<String, dynamic>> _mergeMessages(
    List<Map<String, dynamic>> current,
    List<Map<String, dynamic>> incoming,
  ) {
    final byKey = <String, Map<String, dynamic>>{};
    for (final message in current) {
      byKey[_key(message)] = message;
    }
    for (final message in incoming) {
      byKey[_key(message)] = message;
    }
    final merged = byKey.values.toList();
    merged.sort((a, b) {
      final aTime = (a['timestampMs'] as num?)?.toInt() ?? 0;
      final bTime = (b['timestampMs'] as num?)?.toInt() ?? 0;
      final byTime = aTime.compareTo(bTime);
      if (byTime != 0) return byTime;
      final aIndex = (a['index'] as num?)?.toInt() ?? 0;
      final bIndex = (b['index'] as num?)?.toInt() ?? 0;
      return aIndex.compareTo(bIndex);
    });
    return merged;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassScaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                const PlatformBadge(platform: 'douyin', compact: true),
              ],
            ),
            if (widget.sparkDays > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      '连续聊天',
                      style: TextStyle(
                        fontSize: AppTextSize.label,
                        color: AppColors.white60,
                      ),
                    ),
                    const SizedBox(width: 4),
                    _SparkBadge(
                      days: widget.sparkDays,
                      state: widget.sparkState,
                    ),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '刷新消息',
            onPressed: _refreshing ? null : () => _refresh(),
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: AppInlineNotice(message: '加载失败：$_error'),
            ),
          Expanded(
            child: _messages.isEmpty
                ? Center(
                    child: Text(
                      _loading ? '' : '暂无私信内容',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : NotificationListener<Notification>(
                    onNotification: (notification) {
                      if (notification is ScrollStartNotification &&
                          notification.dragDetails != null) {
                        _userScrolled = true;
                      }
                      if (notification is ScrollMetricsNotification &&
                          _didInitialScroll &&
                          !_userScrolled &&
                          notification.metrics.extentAfter > 1) {
                        _jumpToBottom();
                      }
                      return false;
                    },
                    child: ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(12),
                      itemCount: _messages.length,
                      itemBuilder: (context, index) {
                        final message = _messages[index];
                        final sender = (message['senderUid'] ?? '').toString();
                        final mine = _ownUid.isNotEmpty && sender == _ownUid;
                        final isGroup = widget.conversationType != 1;
                        final showSender =
                            !mine &&
                            (isGroup || douyinDmMessageIsShare(message));
                        final rawName = (message['senderName'] ?? '')
                            .toString();
                        final senderName = rawName.isNotEmpty
                            ? rawName
                            : (isGroup ? '群成员' : widget.title);
                        final senderAvatar = (message['senderAvatar'] ?? '')
                            .toString();
                        final content = buildDouyinDmMessage(
                          context: context,
                          message: message,
                          mine: mine,
                        );
                        return wrapDmSender(
                          child: content,
                          show: showSender,
                          name: senderName,
                          avatarUrl: senderAvatar,
                        );
                      },
                    ),
                  ),
          ),
          if (_nextCursor != '0' && _nextCursor.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('仅显示最近 50 条', style: theme.textTheme.labelSmall),
              ),
            ),
          if (_sendError != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                _sendError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
          SafeArea(
            top: false,
            child: GlassPanel(
              margin: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              padding: const EdgeInsets.fromLTRB(14, 2, 8, 2),
              borderRadius: BorderRadius.circular(AppRadius.sheet),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _inputFocus,
                      enabled: DouyinSession.isLoggedIn,
                      style: const TextStyle(color: AppColors.white),
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        hintText: DouyinSession.isLoggedIn ? '发送私信' : '请先登录抖音',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 11,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '发送',
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DouyuLoginCard extends StatefulWidget {
  const DouyuLoginCard({super.key});

  @override
  State<DouyuLoginCard> createState() => _DouyuLoginCardState();
}

class _DouyuLoginCardState extends State<DouyuLoginCard> {
  bool _busy = false;

  Future<void> _login() async {
    if (!await _confirmAccountSwitch(context, DouyuSession.isLoggedIn) ||
        !mounted) {
      return;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const DouyuLoginPage()),
    );
    if (mounted) setState(() {});
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() => _busy = true);
    await DouyuSession.logout();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已退出斗鱼登录'), duration: Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = DouyuSession.isLoggedIn;
    final nickname = DouyuSession.nickname;
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: AppColors.warningBg,
                child: Text(
                  '鱼',
                  style: TextStyle(
                    color: AppColors.warningText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '斗鱼账号',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: AppTextSize.bodyLarge,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      loggedIn
                          ? (nickname.isEmpty ? '已登录' : '已登录 · $nickname')
                          : '扫码 / 手机号 / 网页',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!loggedIn)
                FilledButton(
                  onPressed: _busy ? null : _login,
                  child: const Text('登录'),
                ),
            ],
          ),
          if (loggedIn)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : _login,
                  child: const Text('重新登录'),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : _logout,
                  child: const Text('退出登录'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class HuyaLoginCard extends StatefulWidget {
  const HuyaLoginCard({super.key});

  @override
  State<HuyaLoginCard> createState() => _HuyaLoginCardState();
}

class _HuyaLoginCardState extends State<HuyaLoginCard> {
  bool _busy = false;

  Future<void> _login() async {
    if (_busy) return;
    if (!await _confirmAccountSwitch(context, HuyaSession.isLoggedIn) ||
        !mounted) {
      return;
    }
    setState(() => _busy = true);
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const HuyaSmsLoginPage()),
    );
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() => _busy = true);
    await HuyaSession.logout();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已退出虎牙登录'), duration: Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = HuyaSession.isLoggedIn;
    final nickname = HuyaSession.nickname;
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: AppColors.warningBg,
                child: Text(
                  '虎',
                  style: TextStyle(
                    color: AppColors.warningText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '虎牙账号',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: AppTextSize.bodyLarge,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      loggedIn
                          ? (HuyaSession.canChat
                                ? '已登录${nickname.isEmpty ? '' : ' · $nickname'}'
                                : '已登录 · 发言凭据缺失，请重新登录')
                          : '手机号原生登录 / 网页兜底',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!loggedIn)
                FilledButton(
                  onPressed: _busy ? null : _login,
                  child: const Text('登录'),
                ),
            ],
          ),
          if (loggedIn && !HuyaSession.canChat)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '需要在虎牙网页完成登录后再发弹幕；登录后的 Cookie 会保存在本机。',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
              ),
            ),
          if (loggedIn)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : _login,
                  child: const Text('重新登录'),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : _logout,
                  child: const Text('退出登录'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class MePage extends StatelessWidget {
  const MePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.only(
        bottom:
            MediaQuery.paddingOf(context).bottom +
            _navHeight +
            _navBottomMargin +
            16,
      ),
      children: [
        const PageHeader(title: '我的', subtitle: '账号与登录'),
        const _AccountSummaryCard(),
        const BilibiliLoginCard(),
        const DouyinLoginCard(),
        const DouyuLoginCard(),
        const HuyaLoginCard(),
        const _FriendsEntryCard(),
        const _SettingsEntryCard(),
      ],
    );
  }
}

class _AccountSummaryCard extends StatefulWidget {
  const _AccountSummaryCard();

  @override
  State<_AccountSummaryCard> createState() => _AccountSummaryCardState();
}

class _AccountSummaryCardState extends State<_AccountSummaryCard> {
  Future<void> _openLogin(String platform) async {
    if (platform == 'bilibili') {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const BilibiliLoginPage()),
      );
    } else if (platform == 'douyin') {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const DouyinLoginPage()),
      );
    } else if (platform == 'huya') {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const HuyaSmsLoginPage()),
      );
    } else {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const DouyuLoginPage()),
      );
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = <_AccountSummaryEntry>[
      _AccountSummaryEntry(
        platform: 'bilibili',
        label: 'B站',
        loggedIn: BilibiliSession.isLoggedIn,
        writable: BilibiliSession.canWrite,
      ),
      _AccountSummaryEntry(
        platform: 'douyin',
        label: '抖音',
        loggedIn: DouyinSession.isLoggedIn,
        writable: DouyinSession.hasTicketGuard,
      ),
      _AccountSummaryEntry(
        platform: 'douyu',
        label: '斗鱼',
        loggedIn: DouyuSession.isLoggedIn,
        writable: DouyuSession.canChat,
      ),
      _AccountSummaryEntry(
        platform: 'huya',
        label: '虎牙',
        loggedIn: HuyaSession.isLoggedIn,
        writable: HuyaSession.canChat,
      ),
    ];
    final connected = entries.where((entry) => entry.loggedIn).length;
    final abnormal = entries
        .where((entry) => entry.loggedIn && !entry.writable)
        .toList();
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.account_circle_outlined,
                color: AppColors.primarySoft,
                size: AppIconSize.xl,
              ),
              const SizedBox(width: AppSpacing.sm),
              const Expanded(
                child: Text(
                  '账号中心',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: AppTextSize.titleSmall,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                '已连接 $connected / 4',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final entry in entries)
            _AccountSummaryRow(
              entry: entry,
              onLogin: () => _openLogin(entry.platform),
            ),
          if (abnormal.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            AppInlineNotice(
              message:
                  '${abnormal.map((entry) => entry.label).join('、')} 写操作凭据缺失，请重新登录',
              compact: true,
            ),
          ],
          const SizedBox(height: AppSpacing.xxs),
          Text(
            'ToMuch 专注账号与多平台连接，不展示获赞 / 粉丝 / 作品等不存在的资料。',
            style: theme.textTheme.labelSmall?.copyWith(
              color: AppColors.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountSummaryEntry {
  const _AccountSummaryEntry({
    required this.platform,
    required this.label,
    required this.loggedIn,
    required this.writable,
  });

  final String platform;
  final String label;
  final bool loggedIn;
  final bool writable;

  String get status {
    if (!loggedIn) return '未登录';
    if (!writable) return '写操作受限';
    return '已连接';
  }

  bool get needsLogin => !loggedIn || !writable;

  Color get color {
    if (!loggedIn) return AppColors.textTertiary;
    if (!writable) return AppColors.warningOrange;
    return AppColors.success;
  }
}

class _AccountSummaryRow extends StatelessWidget {
  const _AccountSummaryRow({required this.entry, required this.onLogin});

  final _AccountSummaryEntry entry;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: entry.color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            entry.label,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: AppTextSize.body,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              entry.status,
              style: TextStyle(color: entry.color, fontSize: AppTextSize.label),
            ),
          ),
          if (entry.needsLogin)
            TextButton(
              onPressed: onLogin,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                textStyle: const TextStyle(
                  fontSize: AppTextSize.label,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(entry.loggedIn ? '重新登录' : '去登录'),
            ),
        ],
      ),
    );
  }
}

class _FriendsEntryCard extends StatelessWidget {
  const _FriendsEntryCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const FriendsPage())),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Row(
        children: [
          Icon(Icons.people_alt_outlined, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '朋友',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'B站互关好友 · 点击查看资料',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.white54),
        ],
      ),
    );
  }
}

class _SettingsEntryCard extends StatelessWidget {
  const _SettingsEntryCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const SettingsPage())),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Row(
        children: [
          Icon(Icons.tune_rounded, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '设置',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '来源 · 画质 · 预加载 · 观看统计',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.white54),
        ],
      ),
    );
  }
}

Future<bool> _confirmAccountSwitch(BuildContext context, bool loggedIn) async {
  if (!loggedIn) return true;
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('切换账号'),
      content: const Text('切换账号将退出当前账号；新的登录成功前不会清除现有登录态。是否继续？'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('继续'),
        ),
      ],
    ),
  );
  return result == true;
}

class BilibiliLoginCard extends StatefulWidget {
  const BilibiliLoginCard({super.key});

  @override
  State<BilibiliLoginCard> createState() => _BilibiliLoginCardState();
}

class _BilibiliLoginCardState extends State<BilibiliLoginCard> {
  bool _busy = false;

  Future<void> _login() async {
    if (!await _confirmAccountSwitch(context, BilibiliSession.isLoggedIn) ||
        !mounted) {
      return;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const BilibiliLoginPage()),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() => _busy = true);
    await BilibiliSession.logout();
    await DmCache.clearPlatformCache(platform: 'bilibili');
    await DmCache.clearInteractionNotices(platform: 'bilibili');
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已退出 B站登录'), duration: Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = BilibiliSession.isLoggedIn;
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: AppColors.noticeBg,
                child: Text(
                  'B',
                  style: TextStyle(
                    color: AppColors.noticeText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'B站账号',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: AppTextSize.bodyLarge,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      loggedIn
                          ? (BilibiliSession.canWrite
                                ? '已登录'
                                : '已登录 · 写操作凭据缺失，请重新登录')
                          : '扫码 / 网页登录',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!loggedIn) ...[
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : _login,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: AppTextSize.label,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('登录'),
                ),
              ],
            ],
          ),
          if (loggedIn) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : _login,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: AppTextSize.label,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('重新登录'),
                ),
                const SizedBox(width: 2),
                OutlinedButton(
                  onPressed: _busy ? null : _logout,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: AppTextSize.label,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('退出登录'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class DouyinLoginCard extends StatefulWidget {
  const DouyinLoginCard({super.key});

  @override
  State<DouyinLoginCard> createState() => _DouyinLoginCardState();
}

class _DouyinLoginCardState extends State<DouyinLoginCard> {
  bool _busy = false;

  Future<void> _login() async {
    if (!await _confirmAccountSwitch(context, DouyinSession.isLoggedIn) ||
        !mounted) {
      return;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const DouyinLoginPage()),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() => _busy = true);
    await DouyinSession.logout();
    await DmCache.clearPlatformCache(platform: 'douyin');
    await DmCache.clearInteractionNotices(platform: 'douyin');
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已退出抖音登录'), duration: Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = DouyinSession.isLoggedIn;
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: AppColors.mediaBg,
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: AppColors.likePlay,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '抖音账号',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: AppTextSize.bodyLarge,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      loggedIn
                          ? (DouyinSession.hasTicketGuard
                                ? '已登录'
                                : '已登录 · 写操作证书缺失，请使用手机号或扫码重新登录')
                          : '扫码 / 手机号登录',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!loggedIn) ...[
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _login,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: AppTextSize.label,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('登录'),
                ),
              ],
            ],
          ),
          if (loggedIn) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : _login,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: AppTextSize.label,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('重新登录'),
                ),
                const SizedBox(width: 2),
                OutlinedButton(
                  onPressed: _busy ? null : _logout,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: AppTextSize.label,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('退出登录'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LoginMethodsNotice extends StatelessWidget {
  const _LoginMethodsNotice({
    required this.platform,
    this.onWebLogin,
    this.onSmsLogin,
  });

  final String platform;
  final VoidCallback? onWebLogin;
  final VoidCallback? onSmsLogin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '登录方式',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            const Chip(
              avatar: Icon(Icons.qr_code_2_rounded, size: AppIconSize.xs),
              label: Text('扫码登录'),
            ),
            if (onWebLogin != null)
              ActionChip(
                label: Text(platform == 'douyin' ? '网页登录' : '账号密码'),
                onPressed: onWebLogin,
              ),
            ActionChip(
              label: const Text('手机号'),
              onPressed: onSmsLogin ?? onWebLogin,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          platform == 'bilibili' && onSmsLogin != null
              ? '手机号短信登录在 ToMuch 内完成：短信由 B站官方接口发送，极验在应用内完成；账号密码仍由平台网页处理。'
              : platform == 'douyin' && onSmsLogin != null
              ? '手机号短信登录在 ToMuch 内完成；账号密码仍由抖音官方网页处理，但网页会话无法取得写操作证书，评论/私信等写操作请使用手机号或扫码登录。若平台要求二次验证，会提示改用扫码登录。'
              : platform == 'douyin'
              ? '账号密码 / 手机号在抖音官方网页内完成安全验证后保存网页会话；互动写操作仍可能受平台票据/风控限制。'
              : platform == 'douyu' && onSmsLogin != null
              ? '手机号短信登录在 ToMuch 内完成：极验在应用内完成，短信由斗鱼官方接口发送；账号密码/风控兜底使用网页登录。'
              : '账号密码 / 手机号在平台网页内完成安全验证后，会自动保存登录会话。',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
    );
  }
}

class DouyinLoginPage extends StatefulWidget {
  const DouyinLoginPage({super.key});

  @override
  State<DouyinLoginPage> createState() => _DouyinLoginPageState();
}

class _DouyinLoginPageState extends State<DouyinLoginPage>
    with WidgetsBindingObserver {
  String? _qrUrl;
  String _status = '正在准备二维码…';
  bool _starting = false;
  bool _polling = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_qrUrl != null && _timer == null) {
        _timer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
      }
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _openWebLogin() async {
    _timer?.cancel();
    _timer = null;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PlatformWebLoginPage(platform: 'douyin'),
      ),
    );
    if (!mounted) return;
    if (ok == true) {
      Navigator.of(context).pop(true);
      return;
    }
    if (_qrUrl != null && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
    }
  }

  Future<void> _openSmsLogin() async {
    _timer?.cancel();
    _timer = null;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const DouyinSmsLoginPage()),
    );
    if (!mounted) return;
    if (ok == true) {
      Navigator.of(context).pop(true);
      return;
    }
    if (_qrUrl != null && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
    }
  }

  Future<void> _start() async {
    if (_starting) return;
    _timer?.cancel();
    _starting = true;
    if (mounted) {
      setState(() {
        _qrUrl = null;
        _status = '正在准备二维码…';
      });
    }
    try {
      final raw = await douyinLoginStartJson();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final url = (decoded['url'] ?? '').toString();
      if (url.isEmpty) throw StateError('未返回二维码地址');
      if (!mounted) return;
      setState(() {
        _qrUrl = url;
        _status = '请用抖音 App 扫码';
      });
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '生成二维码失败：$e');
    } finally {
      _starting = false;
    }
  }

  Future<void> _poll() async {
    if (_polling || _qrUrl == null) return;
    _polling = true;
    try {
      final raw = await douyinLoginPollJson();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final status = (decoded['status'] ?? '').toString();
      if (!mounted) return;
      if (status == 'new') {
        setState(() => _status = '等待扫码…');
      } else if (status == 'scanned') {
        setState(() => _status = '已扫码，请在手机上确认');
      } else if (status == 'expired') {
        _timer?.cancel();
        setState(() => _status = '二维码已过期，请刷新');
      } else if (status == 'error') {
        final code = decoded['errorCode'];
        final message = (decoded['message'] ?? '').toString();
        if (douyinNeedsAppMfa(code)) {
          setState(() => _status = '抖音要求二次安全验证：请打开抖音 App 完成验证，本页会继续等待，无需重新扫码');
          return;
        }
        _timer?.cancel();
        setState(() => _status = douyinQrErrorText(code, message));
      } else if (status == 'confirmed') {
        _timer?.cancel();
        final loggedIn = decoded['loggedIn'] == true;
        if (!loggedIn) {
          setState(() => _status = '登录确认但未取得会话，请重试');
          return;
        }
        await DouyinSession.saveFromRust();
        if (!mounted) return;
        if (!DouyinSession.hasTicketGuard) {
          setState(
            () => _status = '扫码已确认，但平台未下发完整写操作证书，未完成登录；请刷新二维码重试或使用手机号登录',
          );
          return;
        }
        setState(() => _status = '登录成功');
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (mounted) Navigator.of(context).pop(true);
      }
    } catch (e) {
      _timer?.cancel();
      if (!mounted) return;
      setState(() => _status = '轮询失败：$e');
    } finally {
      _polling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _qrUrl;
    return GlassScaffold(
      appBar: AppBar(title: const Text('抖音扫码登录')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _LoginMethodsNotice(
                platform: 'douyin',
                onWebLogin: _openWebLogin,
                onSmsLogin: _openSmsLogin,
              ),
              const SizedBox(height: 18),
              if (url != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.white,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    boxShadow: const [
                      BoxShadow(
                        color: AppColors.scrimFaint,
                        blurRadius: 20,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: QrImageView(
                    data: url,
                    version: QrVersions.auto,
                    size: 260,
                  ),
                )
              else
                const SizedBox(
                  width: 260,
                  height: 260,
                  child: Center(child: CircularProgressIndicator()),
                ),
              const SizedBox(height: 20),
              Text(_status, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text('二维码约 1 分钟有效', style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _starting || _polling ? null : _start,
                child: const Text('刷新二维码'),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _openWebLogin,
                icon: const Icon(Icons.public, size: 18),
                label: const Text('扫码 / 手机号都失败？使用网页登录'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class BilibiliLoginPage extends StatefulWidget {
  const BilibiliLoginPage({super.key});

  @override
  State<BilibiliLoginPage> createState() => _BilibiliLoginPageState();
}

class _BilibiliLoginPageState extends State<BilibiliLoginPage>
    with WidgetsBindingObserver {
  String? _qrcodeKey;
  String? _qrcodeUrl;
  String _status = '正在生成二维码…';
  bool _polling = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _generate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_qrcodeKey != null && _timer == null) {
        _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
      }
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _openWebLogin() async {
    _timer?.cancel();
    _timer = null;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PlatformWebLoginPage(platform: 'bilibili'),
      ),
    );
    if (!mounted) return;
    if (ok == true) {
      Navigator.of(context).pop(true);
      return;
    }
    if (_qrcodeKey != null && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    }
  }

  Future<void> _openSmsLogin() async {
    _timer?.cancel();
    _timer = null;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const BilibiliSmsLoginPage()),
    );
    if (!mounted) return;
    if (ok == true) {
      Navigator.of(context).pop(true);
      return;
    }
    if (_qrcodeKey != null && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    }
  }

  Future<void> _generate() async {
    _timer?.cancel();
    setState(() {
      _qrcodeKey = null;
      _qrcodeUrl = null;
      _status = '正在生成二维码…';
    });
    try {
      final raw = await bilibiliQrcodeGenerateJson();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final data =
          (decoded['data'] as Map?)?.cast<String, dynamic>() ?? const {};
      final key = (data['qrcode_key'] ?? '').toString();
      final url = (data['url'] ?? '').toString();
      if (key.isEmpty || url.isEmpty) {
        throw StateError('QR generate failed: $raw');
      }
      if (!mounted) return;
      setState(() {
        _qrcodeKey = key;
        _qrcodeUrl = url;
        _status = '请用 B站 App 扫码';
      });
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '生成失败：$e');
    }
  }

  Future<void> _poll() async {
    if (_polling || _qrcodeKey == null) return;
    _polling = true;
    try {
      final raw = await bilibiliQrcodePollJson(qrcodeKey: _qrcodeKey!);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final data =
          (decoded['data'] as Map?)?.cast<String, dynamic>() ?? const {};
      final code = data['code'] is int
          ? data['code'] as int
          : int.tryParse('${data['code']}') ?? -1;
      final message = (data['message'] ?? '').toString();
      if (!mounted) return;
      if (code == 0) {
        final headerCookie = (data['cookie'] ?? '').toString();
        final cookie = headerCookie.isNotEmpty
            ? headerCookie
            : _cookieFromUrl((data['url'] ?? '').toString());
        if (cookie.isEmpty) {
          setState(() => _status = '登录成功但未解析到 Cookie');
        } else {
          final csrf = _cookieValue(cookie, 'bili_jct');
          await BilibiliSession.save(cookie: cookie, csrf: csrf);
          _timer?.cancel();
          if (!mounted) return;
          setState(() => _status = '登录成功，已保存 Cookie');
          Navigator.of(context).pop();
        }
      } else if (code == 86101) {
        setState(() => _status = '等待扫码…');
      } else if (code == 86090) {
        setState(() => _status = '已扫码，请在手机上确认');
      } else if (code == 86038) {
        _timer?.cancel();
        setState(() => _status = '二维码已过期，请刷新');
      } else {
        setState(() => _status = '状态 $code：$message');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '轮询失败：$e');
    } finally {
      _polling = false;
    }
  }

  String _cookieFromUrl(String url) {
    if (url.isEmpty) return '';
    final rawQuery = Uri.parse(url).query;
    final keep = <String>[
      'SESSDATA',
      'bili_jct',
      'DedeUserID',
      'DedeUserID__ckMd5',
      'sid',
    ];
    final out = <String>[];
    for (final part in rawQuery.split('&')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final key = part.substring(0, idx);
      if (keep.contains(key)) out.add(part);
    }
    return out.join('; ');
  }

  String? _cookieValue(String cookie, String key) {
    for (final part in cookie.split(';')) {
      final idx = part.indexOf('=');
      if (idx > 0 && part.substring(0, idx).trim() == key) {
        return part.substring(idx + 1).trim();
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final url = _qrcodeUrl;
    return GlassScaffold(
      appBar: AppBar(title: const Text('B站扫码登录')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: _LoginMethodsNotice(
                  platform: 'bilibili',
                  onWebLogin: _openWebLogin,
                  onSmsLogin: _openSmsLogin,
                ),
              ),
              const SizedBox(height: 18),
              if (url != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.white,
                    borderRadius: BorderRadius.circular(AppRadius.chip),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.black.withValues(alpha: 0.35),
                        blurRadius: 28,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: QrImageView(
                    data: url,
                    version: QrVersions.auto,
                    size: 240,
                  ),
                )
              else
                const SizedBox(
                  width: 240,
                  height: 240,
                  child: Center(child: CircularProgressIndicator()),
                ),
              const SizedBox(height: 20),
              Text(_status, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: _generate, child: const Text('刷新二维码')),
            ],
          ),
        ),
      ),
    );
  }
}

class DouyuLoginPage extends StatefulWidget {
  const DouyuLoginPage({super.key});

  @override
  State<DouyuLoginPage> createState() => _DouyuLoginPageState();
}

class _DouyuLoginPageState extends State<DouyuLoginPage>
    with WidgetsBindingObserver {
  String? _code;
  String? _qrUrl;
  String _status = '正在生成二维码…';
  bool _starting = false;
  bool _polling = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_code != null && _timer == null) {
        _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
      }
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _openWebLogin() async {
    _timer?.cancel();
    _timer = null;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PlatformWebLoginPage(platform: 'douyu'),
      ),
    );
    if (!mounted) return;
    if (ok == true) {
      Navigator.of(context).pop(true);
      return;
    }
    if (_code != null && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    }
  }

  Future<void> _openSmsLogin() async {
    _timer?.cancel();
    _timer = null;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const DouyuSmsLoginPage()),
    );
    if (!mounted) return;
    if (ok == true) {
      Navigator.of(context).pop(true);
      return;
    }
    if (_code != null && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    }
  }

  int _intValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }

  Future<void> _start() async {
    if (_starting) return;
    _timer?.cancel();
    _starting = true;
    if (mounted) {
      setState(() {
        _qrUrl = null;
        _code = null;
        _status = '正在生成二维码…';
      });
    }
    try {
      final raw = await douyuQrcodeGenerateJson();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final data = (decoded['data'] as Map?)?.cast<String, dynamic>() ?? {};
      final url = '${data['url'] ?? ''}';
      final code = '${data['code'] ?? ''}';
      if (url.isEmpty || code.isEmpty) {
        throw StateError('未返回二维码');
      }
      if (!mounted) return;
      setState(() {
        _qrUrl = url;
        _code = code;
        _status = '请用斗鱼 App 扫码';
      });
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '生成失败：$e');
    } finally {
      _starting = false;
    }
  }

  Future<void> _poll() async {
    if (_polling || _code == null) return;
    _polling = true;
    try {
      final raw = await douyuQrcodePollJson(code: _code!);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted) return;
      if (decoded['loggedIn'] == true) {
        final cookie = '${decoded['cookie'] ?? ''}';
        if (cookie.isEmpty) {
          _timer?.cancel();
          setState(() => _status = '登录确认但未取得会话，请刷新二维码');
          return;
        }
        final rawProfile = decoded['profile'];
        await DouyuSession.save(
          cookie,
          profile: rawProfile is Map
              ? rawProfile.cast<String, dynamic>()
              : null,
        );
        _timer?.cancel();
        if (!mounted) return;
        setState(() => _status = '登录成功');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
      final error = _intValue(decoded['error']);
      if (error == -1) {
        _timer?.cancel();
        setState(() => _status = '二维码已过期，请刷新');
      } else if (error == -2) {
        setState(() => _status = '等待扫码…');
      } else if (error == 1) {
        setState(() => _status = '已扫码，请在手机上确认');
      } else if (error == 0) {
        setState(() => _status = '等待扫码确认…');
      } else {
        final message = '${decoded['msg'] ?? decoded['message'] ?? ''}';
        setState(
          () => _status = '状态 $error${message.isEmpty ? '' : '：$message'}',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _status = '轮询失败：$e');
    } finally {
      _polling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _qrUrl;
    final styles = Theme.of(context).textTheme;
    return GlassScaffold(
      appBar: AppBar(title: const Text('斗鱼登录')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: _LoginMethodsNotice(
                  platform: 'douyu',
                  onWebLogin: _openWebLogin,
                  onSmsLogin: _openSmsLogin,
                ),
              ),
              const SizedBox(height: 18),
              if (url != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.white,
                    borderRadius: BorderRadius.circular(AppRadius.cardSmall),
                  ),
                  child: QrImageView(
                    data: url,
                    version: QrVersions.auto,
                    size: 250,
                  ),
                )
              else
                const SizedBox(
                  width: 250,
                  height: 250,
                  child: Center(child: CircularProgressIndicator()),
                ),
              const SizedBox(height: 20),
              Text(_status, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(
                '二维码约 5 分钟有效；授权成功后自动保存登录态。',
                style: styles.bodySmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _starting || _polling ? null : _start,
                child: const Text('刷新二维码'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaceholderCard extends StatelessWidget {
  const _PlaceholderCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          const Icon(Icons.construction, size: AppIconSize.md),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
