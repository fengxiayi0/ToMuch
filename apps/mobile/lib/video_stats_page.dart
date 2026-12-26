import 'package:flutter/material.dart';

import 'design_tokens.dart';

import 'glass.dart';
import 'video_stats.dart';

class VideoStatsPage extends StatelessWidget {
  const VideoStatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassScaffold(
      appBar: AppBar(
        title: const Text('观看统计'),
        backgroundColor: AppColors.transparent,
        elevation: 0,
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: VideoStats.revision,
        builder: (context, _, _) {
          final totalDwell = VideoStats.totalDwellMs;
          final hasData = VideoStats.videoCount > 0 || totalDwell > 0;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              32 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              GlassPanel(
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: _Metric(
                        label: '前台播放时长',
                        value: VideoStats.formatDuration(totalDwell),
                      ),
                    ),
                    Expanded(
                      child: _Metric(
                        label: '播放段数',
                        value: '${VideoStats.totalSessions}',
                      ),
                    ),
                    Expanded(
                      child: _Metric(
                        label: '视频数',
                        value: '${VideoStats.videoCount}',
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  '播放时长只统计 App 在前台且视频正在播放的时间，暂停和进入后台不计；播放段数按每次连续播放计数。视频类型只记录平台提供的真实分类，来源平台单独统计。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ),
              if (!hasData)
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: Text(
                    '还没有观看统计，去视频页刷几条视频吧。播放时长、标签和视频类型会自动记录在本机。',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ),
              if (hasData) ...[
                const SizedBox(height: 22),
                Text(
                  '常看标签',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                _RankingPanel(
                  rows: VideoStats.ranking('tags', limit: 12),
                  emptyText: '还没有解析到标签',
                ),
                const SizedBox(height: 22),
                Text(
                  '视频类型',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                _RankingPanel(
                  rows: VideoStats.ranking('categories', limit: 12),
                  emptyText: '还没有平台提供的真实视频类型',
                ),
                const SizedBox(height: 22),
                Text(
                  '来源平台',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                _RankingPanel(
                  rows: VideoStats.ranking('platforms', limit: 6)
                      .map(
                        (row) => {
                          ...row,
                          'name': switch (row['name']?.toString() ?? '') {
                            'bilibili' => 'B站',
                            'douyin' => '抖音',
                            'douyu' => '斗鱼',
                            final raw => raw,
                          },
                        },
                      )
                      .toList(),
                  emptyText: '还没有来源平台数据',
                ),
                const SizedBox(height: 22),
                Text(
                  '最近观看',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                GlassPanel(
                  margin: EdgeInsets.zero,
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                  child: Column(
                    children: [
                      for (final video in VideoStats.recentVideos(limit: 12))
                        _RecentVideoRow(video: video),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text(
                '数据只保存在本机视频统计文件，不会上传。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _RankingPanel extends StatelessWidget {
  const _RankingPanel({required this.rows, required this.emptyText});

  final List<Map<String, dynamic>> rows;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (rows.isEmpty) {
      return GlassPanel(
        margin: EdgeInsets.zero,
        padding: const EdgeInsets.all(14),
        child: Text(
          emptyText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final maxDwell = rows
        .map((row) => (row['dwellMs'] as num?)?.toInt() ?? 0)
        .fold<int>(0, (a, b) => a > b ? a : b);
    return GlassPanel(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          row['name']?.toString() ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(
                            AppRadius.progress,
                          ),
                          child: LinearProgressIndicator(
                            minHeight: 3,
                            value: maxDwell <= 0
                                ? 0
                                : ((row['dwellMs'] as num?)?.toInt() ?? 0) /
                                      maxDwell,
                            backgroundColor: AppColors.white12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    VideoStats.formatDuration(
                      (row['dwellMs'] as num?)?.toInt() ?? 0,
                    ),
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _relativeTime(int millis) {
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  final now = DateTime.now();
  final diff = now.difference(time);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  if (diff.inDays == 1) return '昨天';
  if (diff.inDays < 7) return '${diff.inDays} 天前';
  return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
}

class _RecentVideoRow extends StatelessWidget {
  const _RecentVideoRow({required this.video});

  final Map<String, dynamic> video;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final platform = video['platform']?.toString() ?? '';
    final lastWatchedAt = (video['lastWatchedAt'] as num?)?.toInt() ?? 0;
    final tags = (video['tags'] as List? ?? const [])
        .whereType<Object>()
        .map((value) => value.toString())
        .take(3)
        .join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PlatformBadge(platform: platform, compact: true),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        video['title']?.toString() ?? '无标题',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      tags,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                VideoStats.formatDuration(
                  (video['dwellMs'] as num?)?.toInt() ?? 0,
                ),
                style: theme.textTheme.labelSmall,
              ),
              if (lastWatchedAt > 0) ...[
                const SizedBox(height: 2),
                Text(
                  _relativeTime(lastWatchedAt),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
