import 'package:flutter/material.dart';

import 'design_tokens.dart';

import 'glass.dart';
import 'settings.dart';
import 'video_stats_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassScaffold(
      appBar: AppBar(
        title: const Text('设置'),
        backgroundColor: AppColors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          32 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Text(
            '视频来源',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<String>(
            valueListenable: AppSettings.source,
            builder: (context, value, _) => _OptionPanel(
              options: const [
                ('mix', '综合', 'B站 + 抖音混排，默认'),
                ('douyin', '抖音', '只刷抖音'),
                ('bilibili', 'B站', '只刷 B站'),
              ],
              selected: value,
              onSelected: AppSettings.setSource,
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '抖音视频方向',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<String>(
            valueListenable: AppSettings.douyinOrientation,
            builder: (context, value, _) => _OptionPanel(
              options: const [
                ('portrait', '竖屏', '默认，只刷竖版视频'),
                ('all', '全部', '横竖混合'),
                ('landscape', '横屏', '只刷横版视频'),
              ],
              selected: value,
              onSelected: AppSettings.setDouyinOrientation,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '抖音网页版推荐流横屏中长视频较多；默认使用竖屏推荐并过滤横版。只影响抖音视频（推荐/关注），B站视频不受影响。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '默认画质',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<String>(
            valueListenable: AppSettings.quality,
            builder: (context, value, _) => _OptionPanel(
              options: const [
                ('auto', '自动', '按平台返回的可用清晰度'),
                ('1080p', '1080p', '更清晰，消耗更多流量'),
                ('720p', '720p', '默认，平衡清晰度和流量'),
                ('480p', '480p', '省流量'),
              ],
              selected: value,
              onSelected: AppSettings.setQuality,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '综合是视频和直播的默认视图：视频混合 B站与抖音，直播还包含斗鱼与虎牙。画质会用于 B站/抖音视频和直播的默认请求；进入直播间后还可以在顶部单独切换清晰度。1080p/原画会消耗更多流量和性能，实际可用清晰度取决于平台、视频源和登录态。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '综合流与推荐',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          const _MixRatioPreference(),
          const SizedBox(height: 8),
          ValueListenableBuilder<bool>(
            valueListenable: AppSettings.guestMode,
            builder: (context, value, _) => GlassPanel(
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '陌生模式',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '推荐流使用游客身份，评论、点赞、关注仍用当前账号',
                          style: TextStyle(
                            fontSize: AppTextSize.label,
                            color: AppColors.white60,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(value: value, onChanged: AppSettings.setGuestMode),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '播放行为',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<double>(
            valueListenable: AppSettings.playbackSpeed,
            builder: (context, value, _) => GlassPanel(
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '默认播放速度',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final option in AppSettings.speedValues)
                        ChoiceChip(
                          label: Text('${option}x'),
                          selected: (value - option).abs() < 0.001,
                          onSelected: (selected) {
                            if (selected) AppSettings.setPlaybackSpeed(option);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<int>(
            valueListenable: AppSettings.danmakuFps,
            builder: (context, value, _) => GlassPanel(
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '滚动弹幕帧率',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '横屏/竖屏共用，默认 30fps；更高更流畅，也更耗电。下方聊天列表不受影响。',
                    style: TextStyle(
                      fontSize: AppTextSize.label,
                      color: AppColors.white60,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final option in AppSettings.danmakuFpsValues)
                        ChoiceChip(
                          label: Text('${option}fps'),
                          selected: value == option,
                          onSelected: (selected) {
                            if (selected) AppSettings.setDanmakuFps(option);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<bool>(
            valueListenable: AppSettings.autoplayNext,
            builder: (context, value, _) => GlassPanel(
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '自动播放下一个',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '关闭后当前视频循环播放；播放中长按中间也可修改',
                          style: TextStyle(
                            fontSize: AppTextSize.label,
                            color: AppColors.white60,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(value: value, onChanged: AppSettings.setAutoplayNext),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '视频预加载',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<int>(
            valueListenable: AppSettings.preloadCount,
            builder: (context, value, _) => _PreloadStepper(value: value),
          ),
          const SizedBox(height: 10),
          Text(
            '前后各预加载数量（0–6，0 关闭）。设置 3 即前后各 3 条、共 6 条；越多切换越快，也更占内存和流量。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '观看统计',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          GlassPanel(
            margin: EdgeInsets.zero,
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const VideoStatsPage()),
            ),
            child: Row(
              children: [
                Icon(Icons.insights_rounded, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '观看记录与偏好',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      SizedBox(height: 2),
                      Text('播放时长 · 标签 · 类型'),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.white54,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PreloadStepper extends StatelessWidget {
  const _PreloadStepper({required this.value});

  final int value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canDecrease = value > 0;
    final canIncrease = value < AppSettings.maxPreloadCount;
    return GlassPanel(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: [
          Icon(Icons.playlist_play_rounded, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '预加载数量（前后各）',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value == 0
                      ? '已关闭'
                      : '前 $value 条 + 后 $value 条，共 ${value * 2} 条',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '减少预加载',
            onPressed: canDecrease
                ? () => AppSettings.setPreloadCount(value - 1)
                : null,
            style: IconButton.styleFrom(
              minimumSize: const Size(
                AppLayout.touchTarget,
                AppLayout.touchTarget,
              ),
              padding: EdgeInsets.zero,
              backgroundColor: AppColors.white.withValues(alpha: 0.06),
              disabledBackgroundColor: AppColors.white.withValues(alpha: 0.03),
              foregroundColor: AppColors.white,
              disabledForegroundColor: AppColors.white24,
            ),
            icon: const Icon(Icons.remove, size: AppIconSize.md),
          ),
          SizedBox(
            width: 32,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          IconButton(
            tooltip: '增加预加载',
            onPressed: canIncrease
                ? () => AppSettings.setPreloadCount(value + 1)
                : null,
            style: IconButton.styleFrom(
              minimumSize: const Size(
                AppLayout.touchTarget,
                AppLayout.touchTarget,
              ),
              padding: EdgeInsets.zero,
              backgroundColor: AppColors.white.withValues(alpha: 0.06),
              disabledBackgroundColor: AppColors.white.withValues(alpha: 0.03),
              foregroundColor: AppColors.white,
              disabledForegroundColor: AppColors.white24,
            ),
            icon: const Icon(Icons.add, size: AppIconSize.md),
          ),
        ],
      ),
    );
  }
}

class _OptionPanel extends StatelessWidget {
  const _OptionPanel({
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<(String, String, String)> options;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPanel(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        children: [
          for (var i = 0; i < options.length; i++)
            InkWell(
              onTap: () => onSelected(options[i].$1),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
                child: Row(
                  children: [
                    Icon(
                      selected == options[i].$1
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 20,
                      color: selected == options[i].$1
                          ? theme.colorScheme.primary
                          : AppColors.white54,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            options[i].$2,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            options[i].$3,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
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

class _MixRatioPreference extends StatefulWidget {
  const _MixRatioPreference();

  @override
  State<_MixRatioPreference> createState() => _MixRatioPreferenceState();
}

class _MixRatioPreferenceState extends State<_MixRatioPreference> {
  late double _ratio;

  @override
  void initState() {
    super.initState();
    _ratio = AppSettings.mixBiliRatio.value.clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final bili = (_ratio * 100).round();
    return GlassPanel(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'B站视频比例',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                'B站 $bili% · 抖音 ${100 - bili}%',
                style: const TextStyle(
                  fontSize: AppTextSize.label,
                  color: AppColors.white70,
                ),
              ),
            ],
          ),
          Slider(
            value: _ratio,
            min: 0,
            max: 1,
            divisions: 20,
            label: 'B站 $bili%',
            onChanged: (value) => setState(() => _ratio = value),
            onChangeEnd: AppSettings.setMixBiliRatio,
          ),
          const Row(
            children: [
              Text('B站', style: TextStyle(fontSize: AppTextSize.label)),
              Spacer(),
              Text('抖音', style: TextStyle(fontSize: AppTextSize.label)),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            '仅影响综合流；刷新后重新生成视频队列。',
            style: TextStyle(
              fontSize: AppTextSize.label,
              color: AppColors.white60,
            ),
          ),
        ],
      ),
    );
  }
}
