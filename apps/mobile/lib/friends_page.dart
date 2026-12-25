import 'package:flutter/material.dart';

import 'design_tokens.dart';
import 'friends.dart';
import 'glass.dart';
import 'reading.dart';
import 'session.dart';

class FriendsPage extends StatefulWidget {
  const FriendsPage({super.key});

  @override
  State<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends State<FriendsPage> {
  List<BilibiliFriend> _friends = const [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (BilibiliSession.isLoggedIn) {
      _load();
    }
  }

  Future<void> _load() async {
    if (!BilibiliSession.isLoggedIn) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final friends = await loadBilibiliFriends();
      if (!mounted) return;
      setState(() {
        _friends = friends;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载失败，请检查网络后重试';
      });
    }
  }

  Future<void> _open(BilibiliFriend friend) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReadingWebPage(
          title: friend.name,
          url: 'https://space.bilibili.com/${friend.mid}',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = BilibiliSession.isLoggedIn;
    return GlassScaffold(
      appBar: AppBar(
        title: const Text('朋友'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading || !loggedIn ? null : _load,
            icon: _loading
                ? const SizedBox(
                    width: AppIconSize.sm,
                    height: AppIconSize.sm,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: !loggedIn
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  '登录 B站后查看互关朋友。\n朋友页当前使用 B站互关数据。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: AppTextSize.body,
                    height: 1.5,
                  ),
                ),
              ),
            )
          : _loading && _friends.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _friends.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppInlineNotice(
                      message: _error!,
                      compact: true,
                      actionLabel: '重试',
                      onAction: _load,
                    ),
                  ],
                ),
              ),
            )
          : _friends.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  '暂无互关朋友',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: AppTextSize.body,
                  ),
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: _friends.length,
              itemBuilder: (context, index) {
                final friend = _friends[index];
                return GlassPanel(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  onTap: () => _open(friend),
                  child: Row(
                    children: [
                      ClipOval(
                        child: SizedBox(
                          width: 46,
                          height: 46,
                          child: friend.face.isEmpty
                              ? const ColoredBox(color: AppColors.surfaceHigh)
                              : Image.network(
                                  friend.face,
                                  fit: BoxFit.cover,
                                  headers: const {
                                    'Referer': 'https://www.bilibili.com/',
                                  },
                                  errorBuilder: (_, _, _) => const ColoredBox(
                                    color: AppColors.surfaceHigh,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              friend.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: AppTextSize.bodyLarge,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (friend.sign.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                friend.sign,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: AppTextSize.label,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: AppColors.white54,
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
