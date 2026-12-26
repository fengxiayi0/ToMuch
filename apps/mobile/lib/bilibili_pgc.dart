import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:archipelago/src/rust/api/simple.dart';

import 'design_tokens.dart';
import 'glass.dart';
import 'session.dart';
import 'unified_search.dart';
import 'video_player_page.dart';

class BilibiliEpisode {
  const BilibiliEpisode({
    required this.epId,
    required this.bvid,
    required this.cid,
    required this.aid,
    required this.title,
    required this.longTitle,
    required this.cover,
    required this.badge,
    required this.durationMs,
    required this.group,
  });

  final String epId;
  final String bvid;
  final String cid;
  final String aid;
  final String title;
  final String longTitle;
  final String cover;
  final String badge;
  final int durationMs;
  final String group;

  bool get playable => bvid.isNotEmpty;

  String get selectorTitle {
    if (RegExp(r'^\d+$').hasMatch(title.trim())) {
      return '第${title.trim()}话';
    }
    return title.isEmpty ? '正片' : title;
  }

  String get playerTitle => selectorTitle;

  String get subtitle {
    if (longTitle.isEmpty) return '';
    if (longTitle == title) return '';
    return longTitle;
  }

  VideoEpisodeChoice get choice =>
      VideoEpisodeChoice(bvid: bvid, label: selectorTitle, title: subtitle);
}

class BilibiliPgcSection {
  const BilibiliPgcSection({required this.title, required this.episodes});

  final String title;
  final List<BilibiliEpisode> episodes;
}

class BilibiliPgcSeason {
  const BilibiliPgcSeason({
    required this.seasonId,
    required this.title,
    required this.cover,
    required this.description,
    required this.areas,
    required this.styles,
    required this.score,
    required this.ratingCount,
    required this.total,
    required this.statusText,
    required this.episodes,
    required this.sections,
  });

  final String seasonId;
  final String title;
  final String cover;
  final String description;
  final String areas;
  final List<String> styles;
  final double score;
  final int ratingCount;
  final int total;
  final String statusText;
  final List<BilibiliEpisode> episodes;
  final List<BilibiliPgcSection> sections;

  List<BilibiliEpisode> get allEpisodes => [
    ...episodes,
    for (final section in sections) ...section.episodes,
  ];
}

BilibiliEpisode _parseEpisode(
  Map<String, dynamic> raw, {
  required String group,
}) {
  final badge = searchText(raw['badge'] ?? asMap(raw['badge_info'])['text'])
      .trim();
  return BilibiliEpisode(
    epId: searchText(raw['ep_id'] ?? raw['id']),
    bvid: searchText(raw['bvid']),
    cid: searchText(raw['cid']),
    aid: searchText(raw['aid']),
    title: searchTitle(searchText(raw['title'])),
    longTitle: searchTitle(searchText(raw['long_title'])),
    cover: searchUrl(raw['cover']),
    badge: badge,
    durationMs: searchInt(raw['duration']),
    group: group,
  );
}

/// Parses `pgc/view/web/season`. Throws on a platform error so the page can
/// show the Bilibili message and a retry affordance.
BilibiliPgcSeason parseBilibiliPgcSeason(String raw) {
  final decoded = asMap(jsonDecode(raw));
  final code = searchInt(decoded['code']);
  if (code != 0) {
    final message = searchText(decoded['message'] ?? decoded['msg']);
    throw StateError(message.isEmpty ? '番剧/影视详情加载失败（$code）' : message);
  }
  final result = asMap(decoded['result']);
  if (result.isEmpty) throw StateError('番剧/影视详情为空');
  final header = result['new_ep'];
  final newEp = asMap(header);
  final status = searchText(newEp['desc']).trim();
  final rating = asMap(result['rating']);
  final areas = asMapList(result['areas'])
      .map((item) => searchText(item['name']).trim())
      .where((value) => value.isNotEmpty)
      .toList();
  final styles = (result['styles'] as List? ?? const [])
      .map((item) => searchText(item).trim())
      .where((value) => value.isNotEmpty)
      .toList();
  final mainEpisodes = asMapList(result['episodes'])
      .map((item) => _parseEpisode(item, group: '正片'))
      .toList();
  final seen = <String>{};
  final episodes = <BilibiliEpisode>[];
  for (final episode in mainEpisodes) {
    if (episode.epId.isNotEmpty && seen.add(episode.epId)) {
      episodes.add(episode);
    }
  }
  final sections = <BilibiliPgcSection>[];
  for (final rawSection in asMapList(result['section'])) {
    final title = searchTitle(searchText(rawSection['title'])).trim();
    final items = <BilibiliEpisode>[];
    for (final item in asMapList(rawSection['episodes'])) {
      final episode = _parseEpisode(item, group: title.isEmpty ? '花絮' : title);
      if (episode.epId.isNotEmpty && seen.add(episode.epId)) {
        items.add(episode);
      }
    }
    if (items.isNotEmpty) {
      sections.add(
        BilibiliPgcSection(
          title: title.isEmpty ? '花絮' : title,
          episodes: items,
        ),
      );
    }
  }
  return BilibiliPgcSeason(
    seasonId: searchText(result['season_id']),
    title: searchTitle(searchText(result['title'] ?? result['season_title'])),
    cover: searchUrl(result['cover']),
    description: searchText(result['evaluate']).trim(),
    areas: areas.join(' · '),
    styles: styles,
    score: double.tryParse(searchText(rating['score'])) ?? 0,
    ratingCount: searchInt(rating['count']),
    total: searchInt(result['total']),
    statusText: status,
    episodes: episodes,
    sections: sections,
  );
}

class BilibiliPgcPage extends StatefulWidget {
  const BilibiliPgcPage({
    super.key,
    required this.seasonId,
    required this.title,
    required this.kindLabel,
    this.cover = '',
  });

  final String seasonId;
  final String title;
  final String kindLabel;
  final String cover;

  @override
  State<BilibiliPgcPage> createState() => _BilibiliPgcPageState();
}

class _BilibiliPgcPageState extends State<BilibiliPgcPage> {
  BilibiliPgcSeason? _season;
  bool _loading = true;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await bilibiliPgcSeasonJson(
        seasonId: widget.seasonId,
        cookie: BilibiliSession.cookie ?? '',
      );
      final season = parseBilibiliPgcSeason(raw);
      if (!mounted || generation != _generation) return;
      setState(() {
        _season = season;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _play(BilibiliPgcSeason season, BilibiliEpisode episode) async {
    final all = season.allEpisodes;
    final index = all.indexWhere((item) => item.epId == episode.epId);
    if (index < 0 || episode.bvid.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这一集暂时无法播放')));
      return;
    }
    final choices = all
        .where((item) => item.bvid.isNotEmpty)
        .map((item) => item.choice)
        .toList(growable: false);
    final playableIndex =
        all.take(index + 1).where((item) => item.bvid.isNotEmpty).length - 1;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          bvid: episode.bvid,
          title: episode.choice.displayTitle,
          episodes: choices,
          initialEpisodeIndex: playableIndex < 0 ? 0 : playableIndex,
        ),
      ),
    );
  }

  Widget _coverImage(String url, {double width = 104, double height = 140}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: url.isEmpty
          ? Container(
              width: width,
              height: height,
              color: AppColors.white10,
              child: const Icon(Icons.movie_filter_rounded),
            )
          : Image.network(
              url,
              width: width,
              height: height,
              fit: BoxFit.cover,
              headers: const {'Referer': 'https://www.bilibili.com/'},
              errorBuilder: (_, _, _) => Container(
                width: width,
                height: height,
                color: AppColors.white10,
                child: const Icon(Icons.movie_filter_rounded),
              ),
            ),
    );
  }

  Widget _episodeGrid(
    BuildContext context,
    BilibiliPgcSeason season,
    List<BilibiliEpisode> episodes,
  ) {
    final theme = Theme.of(context);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: episodes.length,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 188,
        mainAxisExtent: 66,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemBuilder: (context, index) {
        final episode = episodes[index];
        final selectable = episode.playable;
        return Material(
          color: AppColors.white10,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: selectable ? () => _play(season, episode) : null,
            child: Opacity(
              opacity: selectable ? 1 : 0.55,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            episode.selectorTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (episode.badge.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(left: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFB7299),
                              borderRadius: BorderRadius.circular(
                                AppRadius.badgeSmall,
                              ),
                            ),
                            child: Text(
                              episode.badge,
                              style: const TextStyle(
                                color: AppColors.white,
                                fontSize: AppTextSize.caption,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (episode.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        episode.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final season = _season;
    return GlassScaffold(
      appBar: AppBar(
        title: Text(
          widget.title.isEmpty ? widget.kindLabel : widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '加载失败：$_error',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
              ),
            )
          : season == null
          ? const Center(child: Text('暂无内容'))
          : ListView(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: MediaQuery.paddingOf(context).bottom + 24,
              ),
              children: [
                const SizedBox(height: 8),
                GlassPanel(
                  margin: EdgeInsets.zero,
                  padding: const EdgeInsets.all(12),
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _coverImage(
                        season.cover.isNotEmpty ? season.cover : widget.cover,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: widget.kindLabel == '影视'
                                        ? const Color(0xFF7C5CFF)
                                        : const Color(0xFFFB7299),
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.badge,
                                    ),
                                  ),
                                  child: Text(
                                    widget.kindLabel,
                                    style: const TextStyle(
                                      color: AppColors.white,
                                      fontSize: AppTextSize.caption,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (season.score > 0) ...[
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.star_rounded,
                                    size: 16,
                                    color: Colors.amber.shade400,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    season.score.toStringAsFixed(1),
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 7),
                            Text(
                              season.title.isEmpty
                                  ? widget.title
                                  : season.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              [
                                season.areas,
                                season.statusText,
                                if (season.total > 0 &&
                                    season.statusText.isEmpty)
                                  '全${season.total}话',
                              ].where((e) => e.isNotEmpty).join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            if (season.styles.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 5,
                                runSpacing: 4,
                                children: [
                                  for (final style in season.styles.take(5))
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.white10,
                                        borderRadius: BorderRadius.circular(
                                          AppRadius.badgeSmall,
                                        ),
                                      ),
                                      child: Text(
                                        style,
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (season.description.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    season.description,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      height: 1.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Text(
                      '选集',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${season.episodes.isNotEmpty ? season.episodes.length : season.total} 集',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (season.episodes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      season.sections.isEmpty
                          ? '暂无可用剧集，敬请期待。'
                          : '正片暂未上线，可先查看下方预告/花絮。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  _episodeGrid(context, season, season.episodes),
                for (final section in season.sections) ...[
                  const SizedBox(height: 18),
                  Text(
                    section.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _episodeGrid(context, season, section.episodes),
                ],
              ],
            ),
    );
  }
}
