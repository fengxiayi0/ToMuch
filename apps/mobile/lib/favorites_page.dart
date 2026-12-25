import 'package:flutter/material.dart';

import 'design_tokens.dart';
import 'favorites.dart';
import 'feed.dart';
import 'glass.dart';

class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      appBar: AppBar(title: const Text('我的收藏')),
      body: ValueListenableBuilder<List<Map<String, dynamic>>>(
        valueListenable: FavoriteStore.items,
        builder: (context, favorites, _) {
          final entries = <ReelEntry>[];
          for (final raw in favorites) {
            final entry = ReelEntry.fromNormalized(raw);
            if (entry.id.isNotEmpty) entries.add(entry);
          }
          if (entries.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  '还没有本地收藏的视频。\n在视频右侧点击“收藏”即可保存到这里。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: AppTextSize.body,
                    height: 1.5,
                  ),
                ),
              ),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              return GlassPanel(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        ReelPagerPage(items: entries, initialIndex: index),
                  ),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.xs),
                      child: SizedBox(
                        width: 76,
                        height: 48,
                        child: entry.cover.isEmpty
                            ? const ColoredBox(color: AppColors.surfaceHigh)
                            : Image.network(
                                entry.cover,
                                fit: BoxFit.cover,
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
                            entry.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: AppTextSize.body,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              PlatformBadge(
                                platform: entry.platform,
                                compact: true,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  '@${entry.authorName}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: AppTextSize.label,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '取消收藏',
                      onPressed: () =>
                          FavoriteStore.remove(entry.platform, entry.id),
                      icon: const Icon(
                        Icons.star_rounded,
                        color: AppColors.warningOrange,
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
