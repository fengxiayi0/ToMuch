import 'dart:async';
import 'dart:convert';

import 'package:archipelago/src/rust/api/simple.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'design_tokens.dart';
import 'session.dart';
import 'settings.dart';
import 'video_view_type.dart';

/// A playable episode option used by the Bilibili PGC season picker.
class VideoEpisodeChoice {
  const VideoEpisodeChoice({
    required this.bvid,
    required this.title,
    this.label = '',
  });

  final String bvid;
  final String title;
  final String label;

  String get displayTitle {
    if (title.isEmpty) return label;
    if (label.isEmpty || title.startsWith(label)) return title;
    return '$label $title';
  }
}

class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.bvid,
    required this.title,
    this.episodes = const [],
    this.initialEpisodeIndex = 0,
  });

  final String bvid;
  final String title;
  final List<VideoEpisodeChoice> episodes;
  final int initialEpisodeIndex;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  VideoPlayerController? _controller;
  bool _loading = true;
  String? _error;
  int _generation = 0;
  late String _bvid;
  late String _title;
  late int _episodeIndex;

  @override
  void initState() {
    super.initState();
    _bvid = widget.bvid;
    _title = widget.title;
    _episodeIndex = widget.initialEpisodeIndex;
    unawaited(_init());
  }

  Future<void> _init() async {
    final generation = ++_generation;
    final previous = _controller;
    _controller = null;
    if (previous != null) {
      await previous.dispose();
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    VideoPlayerController? controller;
    try {
      final raw = await bilibiliVideoPlayJson(
        bvid: _bvid,
        qn: AppSettings.qualityQn,
        cookie: BilibiliSession.cookie ?? '',
      );
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final url = (decoded['video_url'] ?? '').toString();
      if (url.isEmpty) {
        throw StateError('empty video url: $raw');
      }
      controller = VideoPlayerController.networkUrl(
        Uri.parse(url),
        httpHeaders: const {
          'Referer': 'https://www.bilibili.com/',
          'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        },
        viewType: preferredVideoViewType,
      );
      await controller.initialize();
      if (!mounted || generation != _generation) {
        await controller.dispose();
        return;
      }
      final loaded = controller;
      setState(() {
        _controller = loaded;
        _loading = false;
      });
      await loaded.play();
    } catch (e) {
      final failed = controller;
      if (failed != null) {
        await failed.dispose();
        if (identical(_controller, failed)) _controller = null;
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _switchEpisode(int index) async {
    if (index < 0 || index >= widget.episodes.length) return;
    final episode = widget.episodes[index];
    if (episode.bvid.isEmpty || episode.bvid == _bvid) {
      if (episode.bvid == _bvid) {
        setState(() => _episodeIndex = index);
      }
      return;
    }
    setState(() {
      _episodeIndex = index;
      _bvid = episode.bvid;
      _title = episode.displayTitle;
    });
    await _init();
  }

  Future<void> _showEpisodePicker() async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.black,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.72,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '选集 · ${widget.episodes.length}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: AppTextSize.titleSmall,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                    shrinkWrap: true,
                    itemCount: widget.episodes.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final episode = widget.episodes[index];
                      final active = index == _episodeIndex;
                      final enabled = episode.bvid.isNotEmpty;
                      return Material(
                        color: active
                            ? theme.colorScheme.primary.withValues(alpha: 0.18)
                            : AppColors.white10,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          onTap: enabled
                              ? () => Navigator.of(context).pop(index)
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    episode.displayTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: active
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: enabled
                                          ? null
                                          : theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                if (active)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: Icon(
                                      Icons.equalizer_rounded,
                                      size: 18,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (selected != null && mounted) {
      await _switchEpisode(selected);
    }
  }

  @override
  void dispose() {
    _generation++;
    _controller?.dispose();
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasPicker = widget.episodes.length > 1;
    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (hasPicker)
            TextButton.icon(
              onPressed: _showEpisodePicker,
              icon: const Icon(Icons.playlist_play_rounded),
              label: const Text('选集'),
            ),
        ],
      ),
      backgroundColor: AppColors.black,
      body: Center(
        child: _loading
            ? const CircularProgressIndicator()
            : _error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '播放失败：$_error',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.white),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _init,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.white,
                        side: const BorderSide(color: AppColors.white38),
                      ),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              )
            : _controller == null
            ? const Text('无播放器', style: TextStyle(color: AppColors.white))
            : AspectRatio(
                aspectRatio: _controller!.value.aspectRatio,
                child: VideoPlayer(_controller!),
              ),
      ),
    );
  }
}
